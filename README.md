# Mongo Party Launcher

Launcher für das Partyspiel **Mongo Party** (Linux und Windows). Er installiert das Spiel,
hält es aktuell und startet es. Das Spiel selbst liegt in einem eigenen Repo
([devjosh8/mongo-party](https://github.com/devjosh8/mongo-party)); dort stehen auch das
Release-Skript für Spiel-Updates und die Server-Einrichtung.

## Download

**[Neueste Version auf der Releases-Seite](https://github.com/NiklasVelo/mongo-party-launcher/releases/latest)**
(direkt: [Windows](https://github.com/NiklasVelo/mongo-party-launcher/releases/download/latest/MongoPartyLauncher-Windows.zip),
[Linux](https://github.com/NiklasVelo/mongo-party-launcher/releases/download/latest/MongoPartyLauncher-Linux.zip)).
Zip entpacken, starten, die Serveradresse eintragen. Der Download über GitHub läuft per HTTPS;
in den Release-Notizen steht der Fingerabdruck des eingebauten Prüfschlüssels.

## Was er tut

1. Beim ersten Start fragt er nach der **Serveradresse** (IP oder Domain, optional mit Port,
   z. B. `203.0.113.5`, `spiel.example.org` oder `spiel.example.org:8080`). Die Adresse bekommt
   man von dem, der den Server betreibt. Sie wird gespeichert und lässt sich mit „Server ändern“
   wechseln. Im Launcher-Build steht keine Adresse.
2. Er lädt `http://ADRESSE/manifest.json` (oder `https://`, wenn so eingegeben; ein Server mit
   Domain leitet selbst auf HTTPS um) und prüft dessen **Signatur** mit dem eingebauten
   öffentlichen Schlüssel.
3. Gibt es eine neuere Version, lädt er das Paket mit Fortschrittsbalken, prüft Größe und
   **SHA-256** aus dem signierten Manifest, entpackt nach `versions/<version>/` und schaltet erst
   danach um. Die vorherige Version bleibt als Rückfall liegen.
4. „Spielen“ startet das Spiel als eigenen Prozess und übergibt die Serveradresse
   (`-- --address HOST --port SPIELPORT`), sodass sie im Hauptmenü schon eingetragen ist.
5. Ohne Internet oder bei Fehlern lässt sich die installierte Version trotzdem starten.

Ablage im Benutzerordner: Linux `~/.local/share/MongoPartyLauncher/`, Windows
`%APPDATA%\MongoPartyLauncher\` (`launcher.cfg` = Serveradresse und installierte Versionen,
`versions/`, `downloads/`).

Der Launcher aktualisiert sich **nicht selbst** (eine laufende Exe unter Windows zu ersetzen ist
fehleranfällig). Braucht ein Spiel-Release einen neueren Launcher, steht im Manifest
`min_launcher_version`; alte Launcher zeigen dann „Dein Launcher ist zu alt“ und einen Knopf zur
Downloadseite.

## Sicherheit in Kürze

Weil jeder eine beliebige Adresse eintragen kann, vertraut der Launcher **nicht dem Server**,
sondern nur der **Signatur**:

- Der öffentliche Schlüssel wird beim Bauen fest eingebaut, nie vom Server geholt. Der private
  Schlüssel liegt nur beim Herausgeber (nie auf dem Server, nie in einem Repo).
- Ein Manifest ohne gültige Signatur wird verworfen. Ein Paket wird nur installiert, wenn
  Größe und SHA-256 zum signierten Manifest passen. Ein falscher oder böser Server kann deshalb
  kein fremdes Programm unterschieben, auch über reines HTTP nicht.
- Kein Downgrade: Installiert wird nur eine **höhere** Version als die vorhandene. Ein Server, der
  ein altes (echt signiertes) Manifest wieder ausliefert, kann höchstens ein Update verzögern.
- Zusätzlich: Manifest höchstens 256 KB, Download höchstens so groß wie angekündigt, Startdatei
  nur ein schlichter Dateiname, Zip-Einträge mit `..` oder absoluten Pfaden werden abgelehnt.

Restrisiken und das Konzept für den Server: `docs/SECURITY.md` im Spiel-Repo.

## Manifest-Format

Muss zu `tools/release_helper.py` im Spiel-Repo passen (dort ebenfalls beschrieben).
`manifest.json` ist ein Umschlag:

```json
{ "format": 1, "data": "<Manifest als JSON-Text>", "signature": "<Base64>" }
```

`signature` = RSA-Signatur (PKCS#1 v1.5, SHA-256) über genau die Bytes von `data` (reines ASCII).
`data` enthält:

| Feld | Bedeutung |
|---|---|
| `format` | `1`. Ist es größer als `MANIFEST_FORMAT` in `updater.gd`, verlangt der Launcher einen neueren Launcher. |
| `game` | `"mongo-party"` |
| `version` | Spielversion `Zahl.Zahl.Zahl` |
| `released` | Zeitpunkt (UTC, ISO 8601) |
| `notes` | Änderungsnotizen (Text, wird angezeigt) |
| `min_launcher_version` | Ältester Launcher (`application/config/version` in `project.godot`), der dieses Release installieren darf |
| `launcher_page` | Adresse der Downloadseite für einen neuen Launcher |
| `game_port` | UDP-Port des Spielservers (wird ans Spiel übergeben; fehlt er, gilt 7777) |
| `platforms` | `{"linux": {...}, "windows": {...}}`, je `url` (relativ zum Manifest), `size` (Bytes), `sha256` (hex), `executable` (Dateiname im Zip) |

Neue optionale Felder darf das Spiel-Repo jederzeit ergänzen (alte Launcher ignorieren sie).
Wer ein Feld ändert oder entfernt, erhöht `format` **und** baut vorher einen neuen Launcher.

## Bauen und hochladen

Voraussetzungen: Godot **4.7.2** mit Export-Vorlagen, `python3`, `openssl`, für den Upload
`ssh`/`scp`. Am einfachsten mit der Konfiguration des Spiel-Repos (dann stimmen Server und
Schlüssel garantiert überein):

```bash
git clone https://github.com/NiklasVelo/mongo-party-launcher
cd mongo-party-launcher
tools/release_launcher.sh --conf ../mongo-party/tools/release.conf
```

Das Skript

- erzeugt beim allerersten Lauf den **Signierschlüssel** (Standard
  `~/.config/mongo-party/release_key.pem`, außerhalb aller Repos), falls er noch fehlt. Diese Datei
  sichern und nie weitergeben; `tools/release.sh` im Spiel-Repo signiert mit genau dieser Datei,
- baut eine Kopie des Projekts unter `build/src/`, trägt dort den **öffentlichen** Schlüssel ein
  (die `project.godot` im Repo bleibt leer) und gibt dessen Fingerabdruck aus,
- exportiert Linux und Windows, packt `MongoPartyLauncher-Linux.zip` / `-Windows.zip`,
- lädt sie samt Downloadseite (`index.html`) in den Downloadordner des Servers.

Schalter: `--dry-run` (nur bauen, Ergebnis in `build/`), `--local-dir DIR` (statt per SSH in
einen Ordner veröffentlichen, zum Testen), `--public-key DATEI` (nur mit öffentlichem Schlüssel
bauen, wie im GitHub-Workflow). Eigene Konfiguration statt der des Spiel-Repos:
`cp tools/launcher.conf.example tools/launcher.conf` (steht in `.gitignore`).

Nach einer Änderung am Launcher: Version in `project.godot` (`application/config/version`)
erhöhen und das Skript erneut ausführen. Nur wenn alte Launcher mit neuen Releases nicht mehr
zurechtkommen, im Spiel-Repo `MIN_LAUNCHER_VERSION` in `tools/release.conf` anheben.

## Aufbau

| Datei | Inhalt |
|---|---|
| `updater.gd` | Logik: Serveradresse, Manifest laden und prüfen, Download, SHA-256, Entpacken, Umschalten, Start |
| `launcher.gd` | Oberfläche (aus Code gebaut) |
| `tools/release_launcher.sh` | Bauen und Hochladen |
| `tools/launcher_helper.py` | Hilfsbefehle (Einstellung setzen, zippen, Downloadseite) |
| `assets/` | Schrift Luckiest Guy (Apache-2.0, siehe `assets/LuckiestGuy-LICENSE.txt`), Hintergrundbild |

## Testen ohne Server

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out /tmp/test_key.pem
printf 'SERVER_ADDRESS="127.0.0.1:8765"\nSIGNING_KEY="/tmp/test_key.pem"\nGODOT="godot"\n' > /tmp/test.conf
tools/release_launcher.sh --conf /tmp/test.conf --local-dir /tmp/www
# Spiel-Release aus dem Spiel-Repo in denselben Ordner (siehe dort docs/RELEASE.md), dann:
(cd /tmp/www && python3 -m http.server 8765) &
unzip /tmp/www/launcher/MongoPartyLauncher-Linux.zip -d /tmp/launcher
/tmp/launcher/MongoPartyLauncher.x86_64 --headless -- --server 127.0.0.1:8765 --auto-update
```

Schalter des Launchers: `--server ADRESSE` (setzt und speichert die Adresse wie die Eingabe),
`--auto-update` (ohne Fenster prüfen und installieren, Exit-Code 0/1), `--manifest-url URL`,
`--public-key-file DATEI`.

## GitHub-Release (automatisch)

`.github/workflows/release.yml` baut bei jedem Push auf `main` (oder von Hand über „Run
workflow“) den Launcher für Linux und Windows mit Godot 4.7.2 headless (Godot und
Export-Vorlagen werden mit fester SHA-512 geprüft) und hängt beide Zips an das Release
**`latest`**. Das Tag `latest` setzt der Workflow selbst auf den gebauten Commit.

Einmalig nötig: Repository-Variable `LAUNCHER_PUBLIC_KEY` (Settings → Secrets and variables →
Actions → Variables) mit dem **öffentlichen** Schlüssel, auf Joshs Rechner ausgegeben mit
`openssl pkey -in ~/.config/mongo-party/release_key.pem -pubout`. Der private Schlüssel kommt
nie zu GitHub. Ohne die Variable bricht der Workflow mit einer Meldung ab.

Lokal dasselbe bauen: `tools/release_launcher.sh --public-key public_key.pem --dry-run`.

## Lizenz

[MIT](LICENSE), Copyright Josh (devjosh8) und Niklas Mennigen. Die Schrift Luckiest Guy steht
unter Apache-2.0 (`assets/LuckiestGuy-LICENSE.txt`).
