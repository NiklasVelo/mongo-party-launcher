# Sicherheit

Der Launcher lädt Programme aus dem Internet (das Spiel und neuere Fassungen von sich selbst)
und startet sie. Deshalb vertraut er nicht der
Quelle, sondern nur der **Unterschrift** des Herausgebers (Josh).

## Was geprüft wird

- **Unterschrift:** Der öffentliche Schlüssel ist beim Bauen fest eingebaut. Ein Manifest ohne
  gültige Signatur (RSA, SHA-256) wird verworfen. Der private Schlüssel liegt auf Joshs
  Rechner und als Secret `RELEASE_KEY` im Spiel-Repo und im Launcher-Repo (nur für Releases vom
  Branch `main`), nie in einem Repo selbst.
- **Quelle:** Das Spiel kommt immer aus den Releases von `devjosh8/mongo-party` (`GAME_REPO` in
  `updater.gd`). Nur `https`. Jedes Ziel einer Weiterleitung wird geprüft: erlaubt sind die
  Releases dieses Repos und GitHubs Ablage `*.githubusercontent.com`. Der Launcher selbst kommt
  genauso nur aus den Releases von `devjosh8/mongo-party-launcher`.
- **Verbindung:** Zertifikat und Servername werden immer geprüft, zuerst mit den Zertifikaten des
  Systems. Nur wenn das scheitert, folgt ein einziger zweiter Versuch mit Mozillas Zertifikaten
  (`assets/ca-bundle.crt`; half er, in dieser Sitzung zuerst). Scheitert auch der, wird nichts
  geladen. Eine Wurzel, die jemand nur im eigenen System gesperrt hat, gilt mit dem Paket wieder;
  die Unterschrift schützt weiter.
- **Zweck:** Das Manifest sagt, wofür es gilt (`game`). Ein Spiel-Manifest geht nie als
  Launcher-Update durch und umgekehrt.
- **Paket:** Das Manifest nennt nur einen Dateinamen; geladen wird er aus dem Release
  `v<version>` (Launcher: `latest`). Adressen oder Pfade im Manifest werden abgelehnt. Größe und SHA-256 müssen zum
  signierten Manifest passen, mehr Bytes als angekündigt brechen den Download ab.
- **Kein Downgrade:** Installiert wird nur eine höhere Version als die vorhandene.
- **Entpacken:** Zip-Einträge mit `..` oder absoluten Pfaden werden abgelehnt, die Startdatei muss
  ein schlichter Dateiname sein. Umgeschaltet wird erst, wenn alles geprüft ist.
- **Selbst-Update:** Erst nach allen Prüfungen und einem Probelauf werden die Dateien des Launchers
  getauscht; die alte Fassung bleibt, bis die neue läuft.
- **Ausfall:** Ist GitHub nicht erreichbar, drosselt oder fehlt etwas, bleibt die installierte
  Version spielbar.

## Restrisiken

| Risiko | Folge |
|---|---|
| Joshs GitHub-Konto wird übernommen | Der Angreifer könnte ein fremdes, gültig signiertes Spiel oder einen solchen Launcher veröffentlichen. Schutz: Zwei-Faktor-Anmeldung. |
| Joshs privater Schlüssel wird gestohlen **und** jemand kann in einem seiner Repos Releases anlegen | Fremdes Spiel oder fremder Launcher könnte verteilt werden. Abhilfe: neuer Schlüssel, neuer Launcher für alle. |
| Joshs privater Schlüssel geht verloren | Keine Updates mehr, bis alle einen neuen Launcher haben. Deshalb sichern. |
| Das GitHub-Konto, aus dem der **Launcher** kommt, wird übernommen | Neue Downloads des Launchers von Hand wären betroffen, denn die Zips prüft dabei niemand (Selbst-Updates prüft der Launcher). Schutz: Zwei-Faktor-Anmeldung. |
| Jemand mit Zugriff auf Joshs Repo stellt ein altes, echt signiertes Release wieder ein | Wer das Spiel schon hat, behält seine Version. Neue Spieler bekämen die alte. |
| Windows warnt beim ersten Start (SmartScreen) | Der Launcher hat kein gekauftes Zertifikat. |
