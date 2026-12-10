#!/usr/bin/env bash
# Baut den Mongo-Party-Launcher für Linux und Windows (Ergebnis in build/).
#
#   tools/build_launcher.sh --public-key DATEI
#
# DATEI ist der ÖFFENTLICHE Prüfschlüssel (PEM) des Herausgebers der Spiel-Releases. Der
# Launcher nimmt nur Updates an, die mit dem passenden privaten Schlüssel signiert sind.
# Godot 4.7.2 kommt aus $GODOT (Standard: godot). Veröffentlicht wird der Launcher vom
# GitHub-Workflow (.github/workflows/release.yml), der genau dieses Skript aufruft.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_VERSION_NEEDED="4.7.2"
GODOT="${GODOT:-godot}"

die() { echo "FEHLER: $*" >&2; exit 1; }

PUBLIC_KEY_FILE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--public-key) PUBLIC_KEY_FILE="$(realpath -m "${2:?--public-key braucht eine Datei}")"; shift ;;
		-h|--help) sed -n '2,9p' "${BASH_SOURCE[0]}"; exit 0 ;;
		*) die "Unbekannter Schalter: $1 (Hilfe: tools/build_launcher.sh --help)" ;;
	esac
	shift
done
[ -n "$PUBLIC_KEY_FILE" ] || die "--public-key DATEI fehlt (Hilfe: tools/build_launcher.sh --help)"
cd "$ROOT"

command -v python3 >/dev/null || die "python3 wird gebraucht."
command -v openssl >/dev/null || die "openssl wird gebraucht."
command -v "$GODOT" >/dev/null 2>&1 || die "Godot nicht gefunden ($GODOT). Umgebungsvariable GODOT setzen."
GODOT_FOUND="$("$GODOT" --version 2>/dev/null | tail -n 1)"
[[ "$GODOT_FOUND" == "$GODOT_VERSION_NEEDED".* ]] || die "Godot $GODOT_VERSION_NEEDED nötig, gefunden: $GODOT_FOUND"
helper() { python3 "$ROOT/tools/launcher_helper.py" "$@"; }

OUT="$ROOT/build"
SRC="$OUT/src"
mkdir -p "$OUT" && touch "$OUT/.gdignore"
# Schlüssel zuerst prüfen, dann erst bauen. Ein privater Schlüssel wird hier abgelehnt.
# (Neues OpenSSL nimmt mit -pubin auch private Schlüssel an, daher die Prüfung mit grep.)
{ ! grep -q "PRIVATE KEY" "$PUBLIC_KEY_FILE" && openssl pkey -pubin -in "$PUBLIC_KEY_FILE" -out "$OUT/public_key.pem.tmp" 2>/dev/null; } \
	|| { rm -f "${OUT:?}/public_key.pem.tmp"; die "$PUBLIC_KEY_FILE ist kein öffentlicher Schlüssel (PEM, -----BEGIN PUBLIC KEY-----)."; }
mv -f "$OUT/public_key.pem.tmp" "$OUT/public_key.pem"

echo "==> Baue Launcher $(helper get-setting project.godot application config/version)"
echo "  Schlüssel-Fingerabdruck: $(openssl pkey -pubin -in "$OUT/public_key.pem" -outform DER | openssl dgst -sha256 | sed 's/.*= //')"
rm -rf "${OUT:?}/src" "${OUT:?}/linux" "${OUT:?}/windows"
rm -f "${OUT:?}/MongoPartyLauncher-Linux.zip" "${OUT:?}/MongoPartyLauncher-Windows.zip"
mkdir -p "$SRC"
# Bau-Kopie: Nur dort wird der Schlüssel eingetragen, project.godot im Repo bleibt leer.
tar --exclude=./.godot --exclude=./build --exclude=./.git -cf - . | tar -xf - -C "$SRC"
helper set-setting-file "$SRC/project.godot" mongo_party update/public_key "$OUT/public_key.pem"

"$GODOT" --headless --path "$SRC" --import >"$OUT/import.log" 2>&1 || true
export_preset() {
	mkdir -p "$(dirname "$2")"
	if ! "$GODOT" --headless --path "$SRC" --export-release "$1" "$2" >"$OUT/export.log" 2>&1 || [ ! -s "$2" ]; then
		tail -n 30 "$OUT/export.log" >&2
		die "Export \"$1\" fehlgeschlagen (Log: $OUT/export.log). Sind die Export-Vorlagen für $GODOT_VERSION_NEEDED installiert?"
	fi
	echo "  $1 -> ${2#"$ROOT"/}"
}
export_preset Linux "$OUT/linux/MongoPartyLauncher.x86_64"
export_preset Windows "$OUT/windows/MongoPartyLauncher.exe"
helper zip "$OUT/MongoPartyLauncher-Linux.zip" "$OUT/linux/MongoPartyLauncher.x86_64"
helper zip "$OUT/MongoPartyLauncher-Windows.zip" --prefix MongoPartyLauncher \
	"$OUT/windows/MongoPartyLauncher.exe" "$OUT/windows/MongoPartyLauncher.pck"
echo "==> Fertig: build/MongoPartyLauncher-Linux.zip, build/MongoPartyLauncher-Windows.zip"
