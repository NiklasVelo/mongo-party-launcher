#!/usr/bin/env python3
"""Prüft den Launcher gegen ein nachgestelltes GitHub.   GODOT=/pfad/zu/godot tests/run_tests.py

Gebaut und getestet wird eine Kopie des Repos mit zwei Änderungen: dem Wegwerf-Zertifikat
und dem Proxy des nachgestellten GitHub. Alles andere ist der echte Code.
"""
import base64
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tests"))
from fake_github import FakeGitHub  # noqa: E402

GODOT = os.environ.get("GODOT", "godot")
T = tempfile.mkdtemp(prefix="launcher-test-")
passed = failed = 0


def check(name, ok, detail=""):
    global passed, failed
    print("%s  %s" % ("PASS" if ok else "FAIL", name), flush=True)
    if ok:
        passed += 1
    else:
        failed += 1
        print("      " + str(detail).strip().replace("\n", "\n      "))


def sh(*cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def openssl(*args):
    subprocess.run(["openssl", *args], check=True, capture_output=True)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def patch(path, old, new):
    text = read(path)
    assert old in text, (path, old)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text.replace(old, new))


# --- Vorbereitung ----------------------------------------------------------------
def make_keys():
    for name in ("key", "evil"):
        openssl("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072", "-out", "%s/%s.pem" % (T, name))
    openssl("pkey", "-in", T + "/key.pem", "-pubout", "-out", T + "/pub.pem")
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=Test-CA",
            "-keyout", T + "/ca.key", "-out", T + "/ca.crt")
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=github.com", "-keyout", T + "/tls.key", "-out", T + "/tls.csr")
    with open(T + "/san", "w") as f:
        f.write("subjectAltName=DNS:github.com,DNS:release-assets.githubusercontent.com,DNS:evil.example.org")
    openssl("x509", "-req", "-days", "2", "-in", T + "/tls.csr", "-CA", T + "/ca.crt", "-CAkey", T + "/ca.key",
            "-CAcreateserial", "-extfile", T + "/san", "-out", T + "/tls.crt")


GAME = b'#!/bin/sh\nprintf "%s" "$*" > "$GAME_ARGS_FILE"\n'


def release(gh, version, tag=None, key="key", entry=None, meta=None, tamper=None, drop=(), zip_names=None):
    """Legt ein Release im nachgestellten GitHub an und macht es zum neuesten."""
    files, platforms = {}, {}
    for name, exe in (("linux", "MongoParty.x86_64"), ("windows", "MongoParty.exe")):
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as z:
            z.writestr(exe, GAME + version.encode())
            z.writestr("daten.bin", os.urandom(200000))
            for extra in zip_names or ():
                z.writestr(extra, b"x")
        data = buf.getvalue()
        file = "MongoParty-%s-%s.zip" % (version, name)
        files[file] = data
        platforms[name] = {"file": file, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                           "executable": exe, **(entry or {})}
    data = json.dumps({"format": 2, "game": "mongo-party", "version": version, "notes": "Grüße",
                       "min_launcher_version": "1.1.0", "game_port": 7777, "platforms": platforms, **(meta or {})})
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", "%s/%s.pem" % (T, key), "-binary"],
                         input=data.encode(), capture_output=True, check=True).stdout
    files["manifest.json"] = json.dumps({"format": 2, "data": data, "signature": base64.b64encode(sig).decode()}).encode()
    if tamper:
        tamper(files)
    for name in drop:
        del files[name]
    tag = tag or "v" + version
    gh.releases[tag] = files
    gh.latest = tag


def static_checks():
    workflow = read(ROOT + "/.github/workflows/release.yml")
    check("Bash-Syntax build_launcher.sh", sh("bash", "-n", ROOT + "/tools/build_launcher.sh").returncode == 0)
    check("Workflow ruft build_launcher.sh, Schlüssel nur aus Variable",
          "tools/build_launcher.sh --public-key" in workflow and "vars.LAUNCHER_PUBLIC_KEY" in workflow
          and "secrets." not in workflow)
    check("LICENSE ist MIT mit beiden Namen", "Josh (devjosh8) und Niklas Mennigen" in read(ROOT + "/LICENSE"))
    check("project.godot im Repo ohne Schlüssel", "BEGIN" not in read(ROOT + "/project.godot"))
    files = sh("git", "ls-files", "-co", "--exclude-standard", cwd=ROOT).stdout.split("\n")
    bad = re.compile(r"-----BEGIN [A-Z ]*PRIVATE|ghp_|github_pat_|@gmail|\b(?!203\.0\.113\.|127\.0\.0\.1\b)(?:\d{1,3}\.){3}\d{1,3}\b")
    hits = []
    for f in files:
        if f and f.endswith((".gd", ".sh", ".py", ".md", ".yml", ".cfg", ".godot", ".tscn", ".gitignore")) \
                and os.path.isfile(os.path.join(ROOT, f)) and f not in ("tests/run_tests.py", "tests/ui_test.gd"):
            hits += ["%s: %s" % (f, m) for m in bad.findall(read(os.path.join(ROOT, f)))]
    check("keine Schlüssel, Zugangsdaten oder echten Adressen im Repo", not hits, hits)


def build(gh):
    src = T + "/repo"
    for f in sh("git", "ls-files", "-co", "--exclude-standard", cwd=ROOT).stdout.split("\n"):
        if f and os.path.isfile(os.path.join(ROOT, f)):
            os.makedirs(os.path.dirname(os.path.join(src, f)), exist_ok=True)
            shutil.copy2(os.path.join(ROOT, f), os.path.join(src, f))
    shutil.copy(T + "/ca.crt", src + "/test_ca.crt")
    patch(src + "/updater.gd", "	add_child(_http)\n",
          "	add_child(_http)\n	_http.set_https_proxy(\"127.0.0.1\", %d)\n" % gh.port)
    patch(src + "/project.godot", "[rendering]",
          '[network]\n\ntls/certificate_bundle_override="res://test_ca.crt"\n\n[rendering]')
    patch(src + "/export_presets.cfg", 'include_filter=""', 'include_filter="*.crt"')
    tool = src + "/tools/build_launcher.sh"
    r = sh(tool, "--public-key", T + "/key.pem")
    check("privater Schlüssel beim Bauen abgelehnt", r.returncode != 0 and "kein öffentlicher Schlüssel" in r.stderr, r.stderr)
    r = sh(tool)
    check("Bauen ohne Schlüssel abgelehnt", r.returncode != 0, r.stdout)
    r = sh(tool, "--public-key", T + "/pub.pem")
    zips = [src + "/build/MongoPartyLauncher-%s.zip" % p for p in ("Linux", "Windows")]
    check("Launcher gebaut (Linux und Windows)", r.returncode == 0 and all(map(os.path.isfile, zips)), r.stdout + r.stderr)
    with zipfile.ZipFile(zips[0]) as z:
        z.extractall(T + "/L")
    os.chmod(T + "/L/MongoPartyLauncher.x86_64", 0o755)
    with zipfile.ZipFile(zips[1]) as z:
        check("Windows-Zip: Exe und Pck", sorted(map(os.path.basename, z.namelist())) == ["MongoPartyLauncher.exe", "MongoPartyLauncher.pck"])
    check("project.godot der Quelle bleibt ohne Schlüssel", "BEGIN" not in read(src + "/project.godot"))


class Player:
    """Ein Spieler mit eigenem Datenordner."""
    def __init__(self, name):
        self.home = "%s/%s" % (T, name)
        self.dir = self.home + "/MongoPartyLauncher"
        os.makedirs(self.dir)

    def env(self):
        return {**os.environ, "XDG_DATA_HOME": self.home, "XDG_CONFIG_HOME": T + "/config",
                "GAME_ARGS_FILE": self.home + "/args"}

    def run(self, *args):
        r = sh(T + "/L/MongoPartyLauncher.x86_64", "--headless", "--", *args, "--auto-update", env=self.env(), timeout=120)
        self.out, self.code = r.stdout + r.stderr, r.returncode
        return self

    def cfg(self, key):
        path = self.dir + "/launcher.cfg"
        m = re.search(r'^%s="?([^"\n]*)"?$' % re.escape(key), read(path), re.M) if os.path.exists(path) else None
        return m.group(1) if m else ""

    def ok(self, text):
        return self.code == 0 and "AUTO-UPDATE OK: " + text in self.out

    def error(self, text, still):
        """Fehler mit dieser Meldung, installiert bleibt still, keine Reste."""
        line = [x for x in self.out.split("\n") if x.startswith("AUTO-UPDATE FEHLER")]
        rest = [f for f in os.listdir(self.dir + "/downloads")] if os.path.isdir(self.dir + "/downloads") else []
        tmp = [d for d in os.listdir(self.dir + "/versions") if d.endswith(".tmp")] if os.path.isdir(self.dir + "/versions") else []
        return self.code == 1 and bool(line) and text in line[0] and self.cfg("current") == still and not rest and not tmp \
            and (not still or os.path.isfile("%s/versions/%s/MongoParty.x86_64" % (self.dir, still)))


def online(gh):
    p = Player("p1")
    check("kein Release: verständliche Meldung", p.run().error("noch kein veröffentlichtes Spiel", ""), p.out)

    release(gh, "1.0.0")
    gh.log.clear()
    p.run()
    check("Erstinstallation ohne Spielserver-Adresse", p.ok("installiert 1.0.0, neueste 1.0.0") and p.out.split("Spielargumente:")[1].split("\n")[0].strip() == "", p.out)
    check("geladen über GitHub und dessen Ablage (Weiterleitungen)",
          any(x.startswith("github.com") and "latest/download/manifest.json" in x for x in gh.log)
          and any(x.startswith("release-assets.githubusercontent.com") and x.split("?")[0].endswith("MongoParty-1.0.0-linux.zip") for x in gh.log), gh.log)
    check("nur das Paket für dieses System geladen", not any("windows" in x for x in gh.log), gh.log)
    gh.log.clear()
    p.run("--server", "203.0.113.5")
    check("Adresse gilt fürs Spielen, kein unnötiger Download",
          p.ok("installiert 1.0.0") and "Spielargumente: -- --address 203.0.113.5 --port 7777" in p.out and not any(".zip" in x for x in gh.log), p.out)
    check("Spielserver-Adresse wird für Updates nie angefragt", not any("203.0.113" in x for x in gh.log), gh.log)
    p.run("--server", "203.0.113.5:7000")
    check("Port aus der Adresse geht ans Spiel", "--address 203.0.113.5 --port 7000" in p.out, p.out)

    release(gh, "1.1.0")
    p.run()
    check("Update 1.0.0 -> 1.1.0, vorherige bleibt", p.ok("installiert 1.1.0") and p.cfg("previous") == "1.0.0"
          and sorted(os.listdir(p.dir + "/versions")) == ["1.0.0", "1.1.0"], p.out)
    gh.latest = "v1.0.0"
    p.run()
    check("älteres Release: kein Downgrade", p.ok("installiert 1.1.0, neueste 1.0.0") and p.cfg("current") == "1.1.0", p.out)

    # Störungen: jedes Mal bleibt 1.1.0 installiert
    release(gh, "1.2.0")
    for mode, text in (("403", "keine weiteren Anfragen"), ("429", "keine weiteren Anfragen"), ("503", "Störung"),
                       ("http", "unerwartete Adresse"), ("fremd", "unerwartete Adresse"), ("anderes-repo", "unerwartete Adresse"),
                       ("schleife", "leitet zu oft weiter"), ("paket-429", "keine weiteren Anfragen"),
                       ("paket-fremd", "unerwartete Adresse"), ("paket-abbruch", "Keine Verbindung zu GitHub")):
        gh.mode = mode
        gh.log.clear()
        p.run()
        check("Störung „%s“: Meldung, 1.1.0 bleibt" % mode, p.error(text, "1.1.0"), p.out)
        if mode in ("http", "fremd", "paket-fremd"):
            check("  fremde/unverschlüsselte Adresse nie angefragt (%s)" % mode,
                  not any("evil" in x or x.startswith("KLARTEXT") for x in gh.log), gh.log)
    gh.mode = ""

    release(gh, "1.2.0", drop=["manifest.json"])
    check("Release ohne manifest.json", p.run().error("unvollständig (manifest.json fehlt)", "1.1.0"), p.out)
    release(gh, "1.2.0", drop=["MongoParty-1.2.0-linux.zip"])
    check("Release ohne Linux-Paket", p.run().error("unvollständig (MongoParty-1.2.0-linux.zip fehlt)", "1.1.0"), p.out)
    release(gh, "1.2.0", tag="v9.9.9")
    check("Tag passt nicht zur signierten Version", p.run().error("unvollständig", "1.1.0"), p.out)
    release(gh, "1.2.0", meta={"platforms": {}})
    check("Manifest ohne Linux", p.run().error("keine Spielversion für Linux", "1.1.0"), p.out)

    release(gh, "1.2.0", key="evil")
    check("falsche Unterschrift abgelehnt", p.run().error("nicht korrekt signiert", "1.1.0"), p.out)

    def edit(files):
        files["manifest.json"] = files["manifest.json"].replace(b"1.2.0", b"1.3.0")
    release(gh, "1.2.0", tamper=edit)
    check("nachträglich verändertes Manifest abgelehnt", p.run().error("nicht korrekt signiert", "1.1.0"), p.out)

    def garbage(files):
        files["manifest.json"] = b"<html>"
    release(gh, "1.2.0", tamper=garbage)
    check("unlesbares Manifest abgelehnt", p.run().error("beschädigt", "1.1.0"), p.out)

    def big(files):
        files["manifest.json"] = b" " * (300 * 1024)
    release(gh, "1.2.0", tamper=big)
    check("riesiges Manifest abgebrochen", p.run().error("mehr Daten als angekündigt", "1.1.0"), p.out)

    def flip(files):
        b = bytearray(files["MongoParty-1.2.0-linux.zip"])
        b[len(b) // 2] ^= 0xFF
        files["MongoParty-1.2.0-linux.zip"] = bytes(b)
    release(gh, "1.2.0", tamper=flip)
    check("verändertes Paket: SHA-256 abgelehnt", p.run().error("Prüfsumme stimmt nicht", "1.1.0"), p.out)

    def grow(files):
        files["MongoParty-1.2.0-linux.zip"] += b"x"
    release(gh, "1.2.0", tamper=grow)
    check("zu großes Paket abgebrochen", p.run().error("mehr Daten als angekündigt", "1.1.0"), p.out)

    for file in ("https://evil.example.org/x.zip", "../../../../evil/x/releases/download/v1/x.zip", "//evil.example.org/x.zip",
                 "v1.0.0/MongoParty-1.0.0-linux.zip", "x.zip?y"):
        release(gh, "1.2.0", entry={"file": file})
        gh.log.clear()
        check("Paket-Adresse außerhalb des Releases abgelehnt: " + file,
              p.run().error("außerhalb des Releases", "1.1.0") and not any(".zip" in x for x in gh.log), p.out)
    release(gh, "1.2.0", entry={"size": 0})
    check("Paket ohne Größe abgelehnt", p.run().error("beschädigt", "1.1.0"), p.out)
    release(gh, "1.2.0", entry={"executable": "../MongoParty.x86_64"})
    check("Startdatei mit Pfad abgelehnt", p.run().error("beschädigt", "1.1.0"), p.out)
    release(gh, "1.2.0", zip_names=["../../boese"])
    check("Zip-Eintrag außerhalb des Zielordners abgelehnt", p.run().error("ungültigen Dateipfad", "1.1.0"), p.out)
    release(gh, "1.2.0", meta={"game": "anderes"})
    check("Manifest eines anderen Spiels abgelehnt", p.run().error("passen nicht", "1.1.0"), p.out)
    release(gh, "1.2.0", meta={"format": 3})
    check("neueres Manifest-Format: neuer Launcher verlangt", p.run().error("zu neu für diesen Launcher", "1.1.0"), p.out)
    release(gh, "1.2.0", meta={"min_launcher_version": "9.0.0"})
    check("Launcher zu alt: Meldung", p.run().error("Launcher zu alt", "1.1.0"), p.out)

    release(gh, "1.2.0")
    check("danach normales Update auf 1.2.0", p.run().ok("installiert 1.2.0"), p.out)

    # Bestehende Installation des alten Launchers (Download-Server) wechselt
    q = Player("alt")
    os.makedirs(q.dir + "/versions/1.0.0")
    with open(q.dir + "/versions/1.0.0/MongoParty.x86_64", "wb") as f:
        f.write(GAME)
    with open(q.dir + "/launcher.cfg", "w") as f:
        f.write('[server]\n\naddress="203.0.113.9:8765"\ngame_port=7777\n\n[install]\n\ncurrent="1.0.0"\n\n[executables]\n\n1.0.0="MongoParty.x86_64"\n')
    gh.log.clear()
    q.run()
    check("alte Installation wechselt auf GitHub und aktualisiert", q.ok("installiert 1.2.0") and q.cfg("previous") == "1.0.0", q.out)
    check("alte Adresse bleibt (Rechner; Web-Port entfällt), alter Server nie angefragt",
          "--address 203.0.113.9 --port 7777" in q.out and q.cfg("address") == "203.0.113.9:8765" and not any("203.0" in x for x in gh.log), q.out)
    return p


def user_interface(gh):
    release(gh, "1.3.0")
    u = Player("ui")
    gh.log.clear()
    r = sh(GODOT, "--headless", "--path", T + "/repo/build/src", "--script", ROOT + "/tests/ui_test.gd", env=u.env(), timeout=180)
    out = r.stdout + r.stderr
    check("Regeln: Adressen, erlaubte Quellen, Versionen", "REGELN geprüft" in out and "FALSCH " not in out, out)
    check("erster Start: Adressfeld sichtbar, aber nicht nötig", "START feld=true anzeige=Spielserver: nicht eingetragen" in out
          and "OHNE-ADRESSE installiert=1.3.0 spielbar=true" in out, out)
    games = [x for x in out.split("\n") if x.startswith("SPIEL")]
    check("Spiel startet ohne Adresse (keine Argumente)", games[:1] == ["SPIEL pid=true argumente=[]"], out)
    check("falsche Adresse nicht gespeichert", "FALSCHE-ADRESSE gespeichert=''" in out, out)
    check("Adresse speichern löst keine Update-Suche aus", "ADRESSE gespeichert='203.0.113.5:7000' busy=false neueste=1.3.0" in out
          and sum("latest/download" in x for x in gh.log) == 1, out)
    check("Spiel startet mit Adresse", games[1:2] == ["SPIEL pid=true argumente=[-- --address 203.0.113.5 --port 7000]"], out)
    check("keine Skriptfehler in der Oberfläche", "SCRIPT ERROR" not in out and "ENDE" in out, out)


def main():
    make_keys()
    gh = FakeGitHub(T + "/tls.crt", T + "/tls.key")
    static_checks()
    build(gh)
    player = online(gh)
    user_interface(gh)
    gh.stop()
    check("offline: Meldung, installierte Version bleibt", player.run().error("Keine Verbindung zu GitHub", "1.2.0"), player.out)
    print("\nERGEBNIS: %d bestanden, %d fehlgeschlagen" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    finally:
        shutil.rmtree(T)
