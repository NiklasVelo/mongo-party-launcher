# Mongo Party Launcher

Launcher für das Partyspiel **Mongo Party** (Linux und Windows). Er holt das Spiel aus den
GitHub-Releases von [devjosh8/mongo-party](https://github.com/devjosh8/mongo-party), hält es
aktuell und startet es.

## Download

**[Neueste Version auf der Releases-Seite](https://github.com/devjosh8/mongo-party-launcher/releases/latest)**
(direkt: [Windows](https://github.com/devjosh8/mongo-party-launcher/releases/download/latest/MongoPartyLauncher-Windows.zip),
[Linux](https://github.com/devjosh8/mongo-party-launcher/releases/download/latest/MongoPartyLauncher-Linux.zip)).
Zip entpacken und starten. In den Release-Notizen steht der Fingerabdruck des eingebauten
Prüfschlüssels.

## Was er tut

1. Er lädt `manifest.json` aus dem neuesten Release des Spiels und prüft die **Signatur** mit
   dem eingebauten öffentlichen Schlüssel.
2. Gibt es eine neuere Version, lädt er das Paket für Windows oder Linux aus demselben Release,
   prüft Größe und **SHA-256**, entpackt es und schaltet erst danach um. Die vorherige Version
   bleibt als Rückfall liegen.
3. „Spielen“ startet das Spiel.
4. Ohne Internet oder bei Fehlern lässt sich die installierte Version trotzdem starten.

Die **Adresse des Spielservers** (IP oder Domain, optional mit Port, z. B. `203.0.113.5` oder
`spiel.example.org:7777`) gilt nur fürs Spielen und ist freiwillig. Der Launcher gibt sie ans
Spiel weiter (`-- --address HOST --port PORT`), damit sie im Hauptmenü schon eingetragen ist.
Ohne Portangabe gilt der Port aus dem Manifest, sonst 7777. Installieren und aktualisieren geht
auch ohne Adresse. Eine Adresse aus Launcher 1.0 bleibt erhalten; ein Port darin gehörte zum
früheren Download-Server und entfällt.

Ablage im Benutzerordner: Linux `~/.local/share/MongoPartyLauncher/`, Windows
`%APPDATA%\MongoPartyLauncher\` (`launcher.cfg`, `versions/`, `downloads/`).

Der Launcher aktualisiert sich **nicht selbst**. Braucht ein Spiel-Release einen neueren
Launcher, steht im Manifest `min_launcher_version`; alte Launcher zeigen dann „Dein Launcher ist
zu alt“ und einen Knopf zur Releases-Seite.

Sicherheit und Restrisiken: [SECURITY.md](SECURITY.md).

## Spiel-Release: Dateien und Manifest

Bei jedem Push auf `main` legt das Spiel-Repo (`tools/release.sh` im GitHub-Workflow) ein
Release mit dem Tag `v<version>` an, mit drei Dateien:

| Datei | Inhalt |
|---|---|
| `manifest.json` | signiertes Manifest (Inhalt und Unterschrift in einer Datei) |
| `MongoParty-<version>-linux.zip` | Spiel für Linux |
| `MongoParty-<version>-windows.zip` | Spiel für Windows |

`manifest.json` ist ein Umschlag:

```json
{ "format": 2, "data": "<Manifest als JSON-Text>", "signature": "<Base64>" }
```

`signature` = RSA-Signatur (PKCS#1 v1.5, SHA-256) über genau die Bytes von `data` (reines ASCII).
`data` enthält:

| Feld | Bedeutung |
|---|---|
| `format` | `2` (`MANIFEST_FORMAT` in `updater.gd`); größer = neuerer Launcher nötig |
| `game` | `"mongo-party"` |
| `version` | Spielversion `Zahl.Zahl.Zahl`; das Tag muss `v<version>` heißen |
| `released` | Zeitpunkt (UTC, ISO 8601) |
| `notes` | Änderungsnotizen (werden angezeigt) |
| `min_launcher_version` | ältester Launcher, der dieses Release installieren darf |
| `game_port` | UDP-Port des Spielservers (optional, sonst 7777) |
| `platforms` | `linux` und `windows`, je `file` (Dateiname im Release), `size` (Bytes), `sha256` (hex), `executable` (Startdatei im Zip) |

Neue optionale Felder sind jederzeit möglich. Wer ein Feld ändert oder entfernt, erhöht
`format` **und** bringt vorher einen neuen Launcher heraus.

## Bauen

Veröffentlicht wird automatisch: `.github/workflows/release.yml` baut bei jedem Push auf `main`
(oder von Hand über „Run workflow“) mit Godot 4.7.2 und hängt beide Zips an das Release
**`latest`**.

Einmalig nötig: Repository-Variable `LAUNCHER_PUBLIC_KEY` (Settings → Secrets and variables →
Actions → Variables) mit dem **öffentlichen** Schlüssel. Josh gibt ihn im Spiel-Repo mit
`tools/release.sh --public-key` aus. Ohne die Variable bricht der Workflow ab. Der private
Schlüssel gehört nicht hierher, auch nicht als Secret.

Lokal (Godot 4.7.2 mit Export-Vorlagen, `python3`, `openssl`):

```bash
tools/build_launcher.sh --public-key public_key.pem
```

Nach einer Änderung die Version in `project.godot` (`application/config/version`) erhöhen.

## Testen

```bash
GODOT=/pfad/zu/godot tests/run_tests.py
```

Baut den Launcher und prüft ihn gegen ein nachgestelltes GitHub (`tests/fake_github.py`: HTTPS
mit Wegwerf-Zertifikat, Weiterleitungen wie beim echten GitHub). Schalter des Launchers:
`--auto-update` (ohne Fenster prüfen und installieren, Exit-Code 0/1), `--server ADRESSE`
(Adresse des Spielservers speichern).

## Aufbau

| Datei | Inhalt |
|---|---|
| `updater.gd` | Logik: Manifest laden und prüfen, Download, Entpacken, Umschalten, Start |
| `launcher.gd` | Oberfläche (aus Code gebaut) |
| `tools/` | Bauen (`build_launcher.sh`, `launcher_helper.py`) |
| `tests/` | Prüfungen |
| `assets/` | Schrift Luckiest Guy (Apache-2.0), Hintergrundbild |

## Lizenz

[MIT](LICENSE), Copyright Josh (devjosh8) und Niklas Mennigen. Die Schrift Luckiest Guy steht
unter Apache-2.0 (`assets/LuckiestGuy-LICENSE.txt`).
