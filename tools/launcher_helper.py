#!/usr/bin/env python3
"""Hilfsbefehle für tools/release_launcher.sh (Einstellung setzen, zippen, Downloadseite).

Wird nur von release_launcher.sh aufgerufen. Braucht nur die Python-Standardbibliothek.
"""
import argparse
import html
import json
import os
import re
import zipfile


def _read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def _write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def _section_bounds(text, section):
    m = re.search(r"^\[%s\][ \t]*$" % re.escape(section), text, re.M)
    if not m:
        return None
    nxt = re.compile(r"^\[", re.M).search(text, m.end())
    return m.end(), (nxt.start() if nxt else len(text))


def set_setting(project_file, section, key, value):
    """Setzt key=value (als Godot-String) in [section] einer project.godot."""
    text = _read(project_file)
    line = "%s=%s" % (key, json.dumps(value))
    bounds = _section_bounds(text, section)
    if not bounds:
        _write(project_file, text.rstrip("\n") + "\n\n[%s]\n\n%s\n" % (section, line))
        return
    start, end = bounds
    body = text[start:end]
    key_re = re.compile(r"^%s=.*$" % re.escape(key), re.M)
    if key_re.search(body):
        body = key_re.sub(lambda _: line, body, count=1)
    else:
        body = "\n" + line + body
    _write(project_file, text[:start] + body + text[end:])


def get_setting(project_file, section, key):
    text = _read(project_file)
    bounds = _section_bounds(text, section)
    if not bounds:
        return ""
    km = re.search(r"^%s=(.*)$" % re.escape(key), text[bounds[0]:bounds[1]], re.M)
    return json.loads(km.group(1)) if km else ""


def make_zip(out, prefix, files):
    """Packt Dateien flach (optional unter prefix/) in ein Zip. Ausführbare Dateien behalten +x."""
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for path in files:
            name = os.path.basename(path)
            arcname = (prefix + "/" + name) if prefix else name
            info = zipfile.ZipInfo.from_file(path, arcname)
            info.compress_type = zipfile.ZIP_DEFLATED
            mode = 0o755 if name.endswith((".x86_64", ".exe")) else 0o644
            info.external_attr = (0o100000 | mode) << 16
            with open(path, "rb") as f:
                z.writestr(info, f.read(), compresslevel=9)


def write_index(launcher_version, out):
    """Einfache Downloadseite für den Launcher (index.html im Downloadbereich)."""
    def link(file, label):
        return '<a class="btn" href="launcher/%s">%s</a>' % (html.escape(file), html.escape(label))
    page = """<!doctype html>
<html lang="de"><head><meta charset="utf-8"><title>Mongo Party</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;
font-family:system-ui,sans-serif;background:linear-gradient(160deg,#2a1050,#120828);color:#eee}
main{background:#1a0f2ee6;border:2px solid #ffd13380;border-radius:14px;padding:32px 40px;max-width:520px}
h1{color:#ffd133;margin:0 0 8px;font-size:44px;letter-spacing:1px}
.btn{display:inline-block;margin:8px 8px 0 0;padding:12px 20px;border-radius:8px;background:#ffd133;
color:#2a1050;font-weight:700;text-decoration:none}
small{color:#aaa}
</style></head><body><main>
<h1>Mongo Party</h1>
<p>Lade den Launcher herunter, entpacke ihn und starte ihn. Er installiert das Spiel
und hält es automatisch aktuell.</p>
<p>%s %s</p>
<p><small>Launcher %s. Linux: nach dem Entpacken einmal <code>chmod +x MongoPartyLauncher.x86_64</code>,
falls er nicht startet. Windows: Wenn SmartScreen warnt, auf &bdquo;Weitere Informationen&ldquo;
und &bdquo;Trotzdem ausf&uuml;hren&ldquo; klicken.</small></p>
</main></body></html>
""" % (link("MongoPartyLauncher-Windows.zip", "Windows"), link("MongoPartyLauncher-Linux.zip", "Linux"),
       html.escape(launcher_version))
    _write(out, page)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("set-setting")
    p.add_argument("file"); p.add_argument("section"); p.add_argument("key"); p.add_argument("value")
    p = sub.add_parser("set-setting-file")
    p.add_argument("file"); p.add_argument("section"); p.add_argument("key"); p.add_argument("value_file")
    p = sub.add_parser("get-setting")
    p.add_argument("file"); p.add_argument("section"); p.add_argument("key")
    p = sub.add_parser("zip")
    p.add_argument("out"); p.add_argument("--prefix", default=""); p.add_argument("files", nargs="+")
    p = sub.add_parser("index")
    p.add_argument("--launcher-version", required=True)
    p.add_argument("--out", required=True)
    args = parser.parse_args()

    if args.cmd == "set-setting":
        set_setting(args.file, args.section, args.key, args.value)
    elif args.cmd == "set-setting-file":
        set_setting(args.file, args.section, args.key, _read(args.value_file))
    elif args.cmd == "get-setting":
        print(get_setting(args.file, args.section, args.key))
    elif args.cmd == "zip":
        make_zip(args.out, args.prefix, args.files)
    elif args.cmd == "index":
        write_index(args.launcher_version, args.out)


if __name__ == "__main__":
    main()
