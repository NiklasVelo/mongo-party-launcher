#!/usr/bin/env bash
# Baut den Mongo-Party-Launcher (Linux und Windows) und lädt ihn samt Downloadseite hoch.
#
#   tools/release_launcher.sh --conf ../mongo-party/tools/release.conf
#
# Schalter:
#   --conf DATEI       Konfiguration (Standard: tools/launcher.conf, oder $LAUNCHER_CONF).
#                      Empfohlen: direkt die tools/release.conf des Spiel-Repos, dann stimmen
#                      Adresse und Signierschlüssel garantiert mit den Spiel-Releases überein.
#   --dry-run          nur bauen (Ergebnis in build/), nichts hochladen
#   --local-dir DIR    statt per SSH in einen lokalen Ordner veröffentlichen (Test)
#   --public-key DATEI nur den öffentlichen Schlüssel (PEM) verwenden, kein privater nötig.
#                      Mit --dry-run geht das auch ohne Konfiguration (GitHub-Workflow).
#
# Gebraucht werden aus der Konfiguration: GODOT, SIGNING_KEY und zum Hochladen
# SSH_TARGET, SSH_PORT, REMOTE_WWW_DIR, SERVER_ADDRESS. Vorlage: tools/launcher.conf.example.
# Eingebaut wird nur der öffentliche Schlüssel; die Serveradresse tragen die Spieler
# selbst im Launcher ein. Anleitung: README.md.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
GODOT_VERSION_NEEDED="4.7.2"

die() { echo "FEHLER: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

CONF="${LAUNCHER_CONF:-$ROOT/tools/launcher.conf}"
DRY_RUN=0; LOCAL_DIR=""; PUBLIC_KEY_FILE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--conf) CONF="${2:?--conf braucht eine Datei}"; shift ;;
		--dry-run) DRY_RUN=1 ;;
		--local-dir) LOCAL_DIR="${2:?--local-dir braucht einen Ordner}"; shift ;;
		--public-key) PUBLIC_KEY_FILE="${2:?--public-key braucht eine Datei}"; shift ;;
		-h|--help) sed -n '2,19p' "$0"; exit 0 ;;
		*) die "Unbekannter Schalter: $1 (Hilfe: tools/release_launcher.sh --help)" ;;
	esac
	shift
done

if [ -f "$CONF" ]; then
	CONF="$(cd "$(dirname "$CONF")" && pwd)/$(basename "$CONF")"
	# shellcheck disable=SC1090
	source "$CONF"
elif [ -n "$PUBLIC_KEY_FILE" ] && [ "$DRY_RUN" = 1 ]; then
	CONF="(keine Konfiguration)"   # nur bauen, z. B. im GitHub-Workflow; GODOT aus der Umgebung
else
	die "$CONF fehlt.
  Am einfachsten die Konfiguration des Spiel-Repos verwenden:
    tools/release_launcher.sh --conf ../mongo-party/tools/release.conf
  oder eine eigene anlegen: cp tools/launcher.conf.example tools/launcher.conf"
fi
SERVER_ADDRESS="${SERVER_ADDRESS:-${DOMAIN:-}}"
SSH_TARGET="${SSH_TARGET:-}"
SSH_PORT="${SSH_PORT:-22}"
REMOTE_WWW_DIR="${REMOTE_WWW_DIR:-/var/www/mongo-party}"
GODOT="${GODOT:-godot}"
SIGNING_KEY="${SIGNING_KEY:-$HOME/.config/mongo-party/release_key.pem}"
if [ -z "$LOCAL_DIR" ] && [ "$DRY_RUN" = 0 ]; then
	[ -n "$SSH_TARGET" ] || die "SSH_TARGET fehlt in $CONF."
	[[ "$SERVER_ADDRESS$SSH_TARGET" != *example* && "$SERVER_ADDRESS$SSH_TARGET" != *203.0.113.* ]] \
		|| die "In $CONF stehen noch die Platzhalter (example.org / 203.0.113.x). Bitte echte Werte eintragen."
fi

PYTHON="$(command -v python3 || command -v python || true)"
[ -n "$PYTHON" ] || die "python3 wird gebraucht (Linux: sudo apt install python3)."
helper() { "$PYTHON" "$ROOT/tools/launcher_helper.py" "$@"; }
command -v openssl >/dev/null || die "openssl wird gebraucht (Linux: sudo apt install openssl)."
command -v "$GODOT" >/dev/null 2>&1 || [ -x "$GODOT" ] || die "Godot nicht gefunden ($GODOT). GODOT in $CONF setzen."
GODOT_FOUND="$("$GODOT" --version 2>/dev/null | tail -n 1)"
[[ "$GODOT_FOUND" == "$GODOT_VERSION_NEEDED".* ]] || die "Godot $GODOT_VERSION_NEEDED nötig, gefunden: $GODOT_FOUND"
SSH_OPTS=(-p "$SSH_PORT" -o ConnectTimeout=15)
SCP_OPTS=(-P "$SSH_PORT" -o ConnectTimeout=15)
remote() { ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "$@"; }
upload() { scp "${SCP_OPTS[@]}" -q "$@"; }

# --- Signierschlüssel ----------------------------------------------------------
# Derselbe Schlüssel signiert im Spiel-Repo (tools/release.sh) jedes Manifest. Der Launcher
# bekommt nur den öffentlichen Teil. Fehlt der Schlüssel, wird er hier einmalig erzeugt.
if [ -z "$PUBLIC_KEY_FILE" ] && [ ! -f "$SIGNING_KEY" ]; then
	step "Erzeuge neuen Signierschlüssel: $SIGNING_KEY"
	mkdir -p "$(dirname "$SIGNING_KEY")"
	(umask 077 && openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$SIGNING_KEY" 2>/dev/null) \
		|| die "Schlüssel konnte nicht erzeugt werden."
	chmod 600 "$SIGNING_KEY"
	cat <<EOT

  !!! WICHTIG: Sichere diese Datei jetzt (z. B. Passwortmanager oder USB-Stick):
  !!!   $SIGNING_KEY
  !!! Sie gehört in KEIN Repo. tools/release.sh im Spiel-Repo braucht genau diese Datei.
  !!! Geht sie verloren, muss jeder Spieler den Launcher neu herunterladen.
EOT
fi
[ -n "$PUBLIC_KEY_FILE" ] || case "$(cd "$(dirname "$SIGNING_KEY")" && pwd)/" in
	"$ROOT"/*) die "Der Signierschlüssel liegt im Launcher-Repo ($SIGNING_KEY). Bitte außerhalb ablegen, z. B. ~/.config/mongo-party/." ;;
esac

# --- Bauen ---------------------------------------------------------------------
LAUNCHER_VERSION="$(helper get-setting project.godot application config/version)"
OUT="$ROOT/build"
SRC="$OUT/src"
step "Baue Launcher $LAUNCHER_VERSION"
mkdir -p "$OUT" && touch "$OUT/.gdignore"
rm -rf "$SRC" "$OUT/linux" "$OUT/windows" && mkdir -p "$SRC"
# Bau-Kopie ohne Importcache und ohne build/: Nur dort wird der öffentliche Schlüssel
# eingetragen, die project.godot im Repo bleibt leer.
tar --exclude=./.godot --exclude=./build --exclude=./.git -cf - . | (cd "$SRC" && tar -xf -)
if [ -n "$PUBLIC_KEY_FILE" ]; then
	openssl pkey -pubin -in "$PUBLIC_KEY_FILE" -out "$OUT/public_key.pem.tmp" 2>/dev/null \
		|| { rm -f "$OUT/public_key.pem.tmp"; die "$PUBLIC_KEY_FILE ist kein öffentlicher Schlüssel (PEM, -----BEGIN PUBLIC KEY-----)."; }
else
	openssl pkey -in "$SIGNING_KEY" -pubout -out "$OUT/public_key.pem.tmp" 2>/dev/null \
		|| { rm -f "$OUT/public_key.pem.tmp"; die "Öffentlicher Schlüssel aus $SIGNING_KEY nicht lesbar."; }
fi
mv -f "$OUT/public_key.pem.tmp" "$OUT/public_key.pem"
helper set-setting-file "$SRC/project.godot" mongo_party update/public_key "$OUT/public_key.pem"
echo "  Schlüssel-Fingerabdruck: $(openssl pkey -pubin -in "$OUT/public_key.pem" -outform DER | openssl dgst -sha256 | sed 's/.*= //')"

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
helper index --launcher-version "$LAUNCHER_VERSION" --out "$OUT/index.html"

if [ "$DRY_RUN" = 1 ]; then
	step "Probelauf fertig, nichts hochgeladen. Ergebnis in build/"
	exit 0
fi

# --- Hochladen -----------------------------------------------------------------
step "Lade Launcher und Downloadseite hoch"
if [ -n "$LOCAL_DIR" ]; then
	mkdir -p "$LOCAL_DIR/launcher"
	cp "$OUT/MongoPartyLauncher-Linux.zip" "$OUT/MongoPartyLauncher-Windows.zip" "$LOCAL_DIR/launcher/"
	cp "$OUT/index.html" "$LOCAL_DIR/index.html.new" && mv -f "$LOCAL_DIR/index.html.new" "$LOCAL_DIR/index.html"
else
	command -v ssh >/dev/null && command -v scp >/dev/null || die "ssh und scp werden gebraucht."
	remote "mkdir -p '$REMOTE_WWW_DIR/launcher'"
	# Erst unter .new hochladen, dann umbenennen: Niemand lädt ein halbes Zip.
	upload "$OUT/MongoPartyLauncher-Linux.zip" "$SSH_TARGET:$REMOTE_WWW_DIR/launcher/MongoPartyLauncher-Linux.zip.new"
	upload "$OUT/MongoPartyLauncher-Windows.zip" "$SSH_TARGET:$REMOTE_WWW_DIR/launcher/MongoPartyLauncher-Windows.zip.new"
	upload "$OUT/index.html" "$SSH_TARGET:$REMOTE_WWW_DIR/index.html.new"
	remote "cd '$REMOTE_WWW_DIR' && chmod 644 launcher/*.zip.new index.html.new \
		&& mv -f launcher/MongoPartyLauncher-Linux.zip.new launcher/MongoPartyLauncher-Linux.zip \
		&& mv -f launcher/MongoPartyLauncher-Windows.zip.new launcher/MongoPartyLauncher-Windows.zip \
		&& mv -f index.html.new index.html"
fi
if [ -n "$LOCAL_DIR" ]; then
	step "Fertig: Launcher liegt in $LOCAL_DIR/launcher/"
else
	step "Fertig. Spieler laden den Launcher hier: http://${SERVER_ADDRESS:-DEIN-SERVER}/"
	echo "  Im Launcher tragen sie dann die Serveradresse ein: ${SERVER_ADDRESS:-(IP oder Domain des Servers)}"
fi
