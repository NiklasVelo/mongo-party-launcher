# Sicherheit

Der Launcher lädt ein Programm aus dem Internet und startet es. Deshalb vertraut er nicht der
Quelle, sondern nur der **Unterschrift** des Herausgebers (Josh).

## Was geprüft wird

- **Unterschrift:** Der öffentliche Schlüssel ist beim Bauen fest eingebaut. Ein Manifest ohne
  gültige Signatur (RSA, SHA-256) wird verworfen. Der private Schlüssel liegt auf Joshs
  Rechner und als Secret `RELEASE_KEY` im Spiel-Repo (nur für Releases vom Branch `main`),
  nie in einem Repo selbst.
- **Quelle:** Das Spiel kommt immer aus den Releases von `devjosh8/mongo-party` (`GAME_REPO` in
  `updater.gd`). Nur `https`. Jedes Ziel einer Weiterleitung wird geprüft: erlaubt sind die
  Releases dieses Repos und GitHubs Ablage `*.githubusercontent.com`.
- **Paket:** Das Manifest nennt nur einen Dateinamen; geladen wird er aus dem Release
  `v<version>`. Adressen oder Pfade im Manifest werden abgelehnt. Größe und SHA-256 müssen zum
  signierten Manifest passen, mehr Bytes als angekündigt brechen den Download ab.
- **Kein Downgrade:** Installiert wird nur eine höhere Version als die vorhandene.
- **Entpacken:** Zip-Einträge mit `..` oder absoluten Pfaden werden abgelehnt, die Startdatei muss
  ein schlichter Dateiname sein. Umgeschaltet wird erst, wenn alles geprüft ist.
- **Ausfall:** Ist GitHub nicht erreichbar, drosselt oder fehlt etwas, bleibt die installierte
  Version spielbar.

Die Adresse des Spielservers hat mit Updates nichts zu tun. Sie wird geprüft (IP oder Domain,
Port) und nur ans Spiel übergeben.

## Restrisiken

| Risiko | Folge |
|---|---|
| Joshs GitHub-Konto wird übernommen | Der Angreifer könnte ein fremdes, gültig signiertes Spiel veröffentlichen. Schutz: Zwei-Faktor-Anmeldung. |
| Joshs privater Schlüssel wird gestohlen **und** jemand kann in seinem Repo Releases anlegen | Fremdes Spiel könnte verteilt werden. Abhilfe: neuer Schlüssel, neuer Launcher für alle. |
| Joshs privater Schlüssel geht verloren | Keine Updates mehr, bis alle einen neuen Launcher haben. Deshalb sichern. |
| Das GitHub-Konto, aus dem der **Launcher** kommt, wird übernommen | Neue Downloads des Launchers wären betroffen, denn der Launcher selbst ist nicht signiert. Schutz: Zwei-Faktor-Anmeldung. |
| Jemand mit Zugriff auf Joshs Repo stellt ein altes, echt signiertes Release wieder ein | Wer das Spiel schon hat, behält seine Version. Neue Spieler bekämen die alte. |
| Windows warnt beim ersten Start (SmartScreen) | Der Launcher hat kein gekauftes Zertifikat. |
