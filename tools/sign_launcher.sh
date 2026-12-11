#!/usr/bin/env bash
# Erzeugt das signierte Launcher-Manifest build/manifest.json zu den Zips in build/.
#
#   MONGO_PARTY_KEY=DATEI tools/sign_launcher.sh      (nach tools/build_launcher.sh)
#
# DATEI ist der private Signierschlüssel der Spiel-Releases. Er muss zum eingebauten
# öffentlichen Schlüssel passen, sonst bricht das Skript ab: Ein Launcher nimmt nur Updates
# an, die dazu passen.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build"
KEY="${MONGO_PARTY_KEY:-$HOME/.config/mongo-party/release_key.pem}"

die() { echo "FEHLER: $*" >&2; exit 1; }

[ -f "$KEY" ] || die "Kein Schlüssel ($KEY)."
rm -f "$OUT/manifest.json"
PUBLIC="$(openssl pkey -in "$KEY" -passin pass: -pubout 2>/dev/null)" || die "Der private Schlüssel ist nicht lesbar (PEM)."
[ "$PUBLIC" = "$(openssl pkey -pubin -in "$OUT/public_key.pem")" ] \
	|| die "Der private Schlüssel passt nicht zum eingebauten öffentlichen (LAUNCHER_PUBLIC_KEY)."

# Format: README, Abschnitt „Spiel-Release: Dateien und Manifest“.
python3 - "$OUT" "$(python3 "$ROOT/tools/launcher_helper.py" get-setting "$ROOT/project.godot" application config/version)" "$KEY" <<'PY'
import base64, datetime, hashlib, json, os, subprocess, sys

out, version, key = sys.argv[1:]
platforms = {}
for name, file, where in (
        ("linux", "MongoPartyLauncher-Linux.zip", {"executable": "MongoPartyLauncher.x86_64"}),
        ("windows", "MongoPartyLauncher-Windows.zip", {"executable": "MongoPartyLauncher.exe", "folder": "MongoPartyLauncher"})):
    with open(os.path.join(out, file), "rb") as f:
        zip_data = f.read()
    platforms[name] = {"file": file, "size": len(zip_data), "sha256": hashlib.sha256(zip_data).hexdigest(), **where}

data = json.dumps({
    "format": 2, "game": "mongo-party-launcher", "version": version,
    "released": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "platforms": platforms,
})  # ensure_ascii: signiert werden genau diese Bytes
sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key, "-binary"],
                     input=data.encode("ascii"), capture_output=True, check=True).stdout
with open(os.path.join(out, "manifest.json"), "w", encoding="ascii") as f:
    json.dump({"format": 2, "data": data, "signature": base64.b64encode(sig).decode()}, f)
PY
echo "==> Signiert: build/manifest.json"
