extends Node
## Update-Logik des Launchers: Manifest laden und prüfen, Paket herunterladen,
## SHA-256 prüfen, entpacken, umschalten, aufräumen und das Spiel starten.
## Keine Oberfläche: launcher.gd zeigt nur an, was hier passiert.
##
## Ablage im Benutzerdatenordner (Linux ~/.local/share/MongoPartyLauncher,
## Windows %APPDATA%\MongoPartyLauncher):
##   launcher.cfg            Serveradresse, installierte und vorherige Version, Startdatei
##   versions/<version>/     entpacktes Spiel
##   downloads/              halb fertige Downloads (werden aufgeräumt)

signal status_changed(text: String)
signal progress_changed(done: int, total: int)

const MANIFEST_FORMAT := 1
const STATE_PATH := "user://launcher.cfg"
const VERSIONS_DIR := "user://versions"
const DOWNLOADS_DIR := "user://downloads"
const MANIFEST_TIMEOUT_SEC := 15.0
## Mehr braucht ein Manifest nie; schützt vor einem Server, der endlos Daten schickt.
const MANIFEST_MAX_BYTES := 256 * 1024
const DEFAULT_GAME_PORT := 7777

## Ergebnis von check(): Manifest-Inhalt (Dictionary) oder leer.
var manifest: Dictionary = {}
## Letzte Fehlermeldung (Deutsch, für Spieler verständlich).
var last_error := ""

var _http: HTTPRequest
var _cancelled := false


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.download_chunk_size = 256 * 1024
	add_child(_http)


func _process(_delta: float) -> void:
	if _http.get_http_client_status() == HTTPClient.STATUS_BODY:
		progress_changed.emit(_http.get_downloaded_bytes(), _http.get_body_size())


# --- Einstellungen -------------------------------------------------------------

static func launcher_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))


## Manifest-Adresse: --manifest-url (Test) schlägt die gespeicherte Serveradresse.
func manifest_url() -> String:
	var url := _cmdline_value("manifest-url")
	if not url.is_empty():
		return url.strip_edges()
	var parsed := parse_server_address(server_address())
	return str(parsed.get("manifest_url", ""))


# --- Serveradresse -------------------------------------------------------------
# Die Spieler tragen die Adresse von Joshs Server selbst ein (IP oder Domain, optional
# mit Port). Im Launcher-Build steht keine Adresse. Vertraut wird trotzdem nur Paketen,
# deren Manifest mit dem eingebauten öffentlichen Schlüssel signiert ist.

## Gespeicherte Serveradresse, so wie der Spieler sie eingegeben hat (oder leer).
func server_address() -> String:
	return str(_load_state().get_value("server", "address", ""))


## Prüft und speichert eine neue Serveradresse. Leerer String = in Ordnung,
## sonst eine Fehlermeldung für den Spieler.
func set_server_address(text: String) -> String:
	var parsed := parse_server_address(text)
	if parsed.has("error"):
		return str(parsed["error"])
	var state := _load_state()
	state.set_value("server", "address", str(parsed["input"]))
	state.save(STATE_PATH)
	manifest = {}
	return ""


## Zerlegt eine Eingabe wie "203.0.113.5", "spiel.example.org:8080" oder
## "https://spiel.example.org" in Manifest-Adresse und Rechnernamen für das Spiel.
## Ohne Angabe gilt http:// (die Sicherheit kommt von der Signatur, nicht von HTTPS;
## ein Server mit Domain leitet selbst auf https:// um).
static func parse_server_address(text: String) -> Dictionary:
	var input := text.strip_edges()
	if input.is_empty():
		return {"error": "Bitte die Serveradresse eingeben (IP oder Domain)."}
	if input.length() > 253 or " " in input:
		return {"error": "Die Serveradresse ist ungültig."}
	var scheme := "http"
	var rest := input
	var lower := input.to_lower()
	if lower.begins_with("http://"):
		rest = input.substr(7)
	elif lower.begins_with("https://"):
		scheme = "https"
		rest = input.substr(8)
	elif "://" in input:
		return {"error": "Nur http:// oder https:// ist erlaubt."}
	var path := ""
	var slash := rest.find("/")
	if slash >= 0:
		path = rest.substr(slash)
		rest = rest.substr(0, slash)
	var host := rest
	var port := -1
	if rest.begins_with("["):
		# IPv6 in Klammern, optional mit Port: [2001:db8::1]:8080
		var close := rest.find("]")
		if close < 0:
			return {"error": "Die Serveradresse ist ungültig."}
		host = rest.substr(1, close - 1)
		var after := rest.substr(close + 1)
		if after.begins_with(":"):
			if not after.substr(1).is_valid_int():
				return {"error": "Der Port ist ungültig."}
			port = after.substr(1).to_int()
		elif not after.is_empty():
			return {"error": "Die Serveradresse ist ungültig."}
		if not host.is_valid_ip_address():
			return {"error": "Die Serveradresse ist ungültig."}
	else:
		if rest.count(":") == 1:
			host = rest.get_slice(":", 0)
			var port_text := rest.get_slice(":", 1)
			if not port_text.is_valid_int():
				return {"error": "Der Port ist ungültig."}
			port = port_text.to_int()
		elif rest.count(":") > 1:
			return {"error": "IPv6-Adressen bitte in eckigen Klammern angeben, z. B. [2001:db8::1]."}
		var regex := RegEx.create_from_string("^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$")
		if regex.search(host) == null:
			return {"error": "Die Serveradresse ist ungültig. Beispiel: 203.0.113.5 oder spiel.example.org"}
	if port != -1 and (port < 1 or port > 65535):
		return {"error": "Der Port muss zwischen 1 und 65535 liegen."}
	var authority := ("[%s]" % host) if ":" in host else host
	if port != -1:
		authority += ":%d" % port
	var base := "%s://%s" % [scheme, authority]
	var manifest_path := path if path.ends_with(".json") else path.trim_suffix("/") + "/manifest.json"
	return {"input": input, "host": host, "manifest_url": base + manifest_path}


## Adresse des Spielservers für das Spiel: Rechnername der Serveradresse, Port aus
## dem signierten Manifest (game_port, sonst 7777).
func game_server_host() -> String:
	return str(parse_server_address(server_address()).get("host", ""))


func game_server_port() -> int:
	var port := int(manifest.get("game_port", 0)) if not manifest.is_empty() else 0
	if port < 1 or port > 65535:
		port = int(_load_state().get_value("server", "game_port", DEFAULT_GAME_PORT))
	return port


## Öffentlicher Schlüssel (PEM): --public-key-file schlägt die eingebaute Einstellung.
func public_key_pem() -> String:
	var path := _cmdline_value("public-key-file")
	if not path.is_empty():
		return FileAccess.get_file_as_string(path)
	return str(ProjectSettings.get_setting("mongo_party/update/public_key", ""))


static func platform_key() -> String:
	match OS.get_name():
		"Linux", "FreeBSD":
			return "linux"
		"Windows":
			return "windows"
	return ""


# --- Installierter Zustand -----------------------------------------------------

func installed_version() -> String:
	var version: String = _load_state().get_value("install", "current", "")
	if version.is_empty() or not FileAccess.file_exists(_executable_of(version)):
		return ""
	return version


func previous_version() -> String:
	var version: String = _load_state().get_value("install", "previous", "")
	if version.is_empty() or not FileAccess.file_exists(_executable_of(version)):
		return ""
	return version


func _executable_of(version: String) -> String:
	var exe: String = _load_state().get_value("executables", version, "")
	if exe.is_empty():
		return ""
	return VERSIONS_DIR.path_join(version).path_join(exe)


func _load_state() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.load(STATE_PATH)
	return cfg


# --- Manifest ------------------------------------------------------------------

## Lädt und prüft das Manifest. true = manifest ist gültig.
func check() -> bool:
	manifest = {}
	last_error = ""
	var url := manifest_url()
	if url.is_empty():
		return _fail("Noch keine Serveradresse eingetragen.")
	if platform_key().is_empty():
		return _fail("Dieses Betriebssystem (%s) wird nicht unterstützt." % OS.get_name())
	status_changed.emit("Suche nach Updates ...")
	_http.download_file = ""
	_http.timeout = MANIFEST_TIMEOUT_SEC
	_http.body_size_limit = MANIFEST_MAX_BYTES
	# Zufallsparameter gegen Zwischenspeicher, damit ein neues Release sofort sichtbar ist.
	var sep := "&" if "?" in url else "?"
	var err := _http.request(url + sep + "t=" + str(Time.get_unix_time_from_system()))
	if err != OK:
		return _fail("Update-Server nicht erreichbar (%s)." % error_string(err))
	var result: Array = await _http.request_completed
	var http_error := _describe_http_result(result[0], result[1])
	if not http_error.is_empty():
		return _fail(http_error)
	var body: PackedByteArray = result[3]
	return _parse_signed_manifest(body.get_string_from_utf8())


## Die Datei manifest.json ist ein Umschlag: {"format", "data", "signature"}.
## "data" ist das eigentliche Manifest als JSON-Text, "signature" die Base64-Signatur
## (RSA, SHA-256) genau dieser Bytes, erstellt mit dem privaten Signierschlüssel von
## tools/release.sh im Spiel-Repo. Format: README.md, Abschnitt „Manifest-Format“.
func _parse_signed_manifest(text: String) -> bool:
	var envelope: Variant = JSON.parse_string(text)
	if not envelope is Dictionary or not envelope.has("data") or not envelope.has("signature"):
		return _fail("Die Update-Informationen vom Server sind beschädigt.")
	var data := str(envelope["data"])
	var pem := public_key_pem()
	if pem.strip_edges().is_empty():
		return _fail("In diesem Launcher ist kein Schlüssel zum Prüfen der Updates eingetragen.")
	var key := CryptoKey.new()
	if key.load_from_string(pem, true) != OK:
		return _fail("Der eingebaute Prüfschlüssel des Launchers ist ungültig.")
	var signature := Marshalls.base64_to_raw(str(envelope["signature"]))
	if signature.is_empty() or not Crypto.new().verify(
			HashingContext.HASH_SHA256, data.sha256_buffer(), signature, key):
		return _fail("Die Update-Informationen sind nicht korrekt signiert. Das Update wird aus Sicherheitsgründen nicht installiert.")
	var parsed: Variant = JSON.parse_string(data)
	if not parsed is Dictionary:
		return _fail("Die Update-Informationen vom Server sind beschädigt.")
	var m: Dictionary = parsed
	if int(m.get("format", 0)) > MANIFEST_FORMAT:
		return _fail("Die Update-Informationen sind zu neu für diesen Launcher. Bitte lade den neuen Launcher herunter.")
	var platforms: Dictionary = m.get("platforms", {})
	var entry: Variant = platforms.get(platform_key())
	if not is_valid_version(str(m.get("version", ""))) or not entry is Dictionary \
			or str(entry.get("sha256", "")).length() != 64 or str(entry.get("url", "")).is_empty() \
			or not _is_plain_file_name(str(entry.get("executable", ""))):
		return _fail("Für %s gibt es auf dem Server noch keine Spielversion." % OS.get_name())
	manifest = m
	# Spielport merken, damit "Spielen" auch offline die richtige Adresse übergibt.
	var game_port := int(m.get("game_port", 0))
	if game_port >= 1 and game_port <= 65535:
		var state := _load_state()
		state.set_value("server", "game_port", game_port)
		state.save(STATE_PATH)
	return true


func latest_version() -> String:
	return str(manifest.get("version", ""))


func release_notes() -> String:
	return str(manifest.get("notes", ""))


## Leer = dieser Launcher ist neu genug, sonst die verlangte Mindestversion.
func required_launcher_version() -> String:
	var needed := str(manifest.get("min_launcher_version", ""))
	if is_valid_version(needed) and compare_versions(launcher_version(), needed) < 0:
		return needed
	return ""


## Seite, auf der es den neuen Launcher gibt (aus dem Manifest, sonst Ordner des Manifests).
func launcher_download_page() -> String:
	var page := str(manifest.get("launcher_page", ""))
	if not (page.begins_with("http://") or page.begins_with("https://")):
		page = _resolve_url("./")
	return page


func update_available() -> bool:
	if manifest.is_empty():
		return false
	var installed := installed_version()
	return installed.is_empty() or compare_versions(latest_version(), installed) > 0


# --- Installation --------------------------------------------------------------

## Lädt die Version aus dem Manifest herunter und installiert sie. true = erfolgreich.
func install() -> bool:
	last_error = ""
	_cancelled = false
	if manifest.is_empty():
		return _fail("Keine Update-Informationen geladen.")
	if not required_launcher_version().is_empty():
		return _fail("Für dieses Update brauchst du einen neueren Launcher (mindestens %s)." % required_launcher_version())
	var version := latest_version()
	var entry: Dictionary = manifest["platforms"][platform_key()]
	var expected_sha := str(entry["sha256"]).to_lower()
	var expected_size := int(entry.get("size", 0))
	DirAccess.make_dir_recursive_absolute(DOWNLOADS_DIR)
	DirAccess.make_dir_recursive_absolute(VERSIONS_DIR)
	var archive := DOWNLOADS_DIR.path_join("mongo-party-%s-%s.zip" % [version, platform_key()])
	DirAccess.remove_absolute(archive)

	status_changed.emit("Lade Version %s herunter ..." % version)
	_http.download_file = archive
	_http.timeout = 0.0
	# Nie mehr annehmen, als das signierte Manifest ankündigt (Platte volllaufen lassen).
	_http.body_size_limit = expected_size if expected_size > 0 else -1
	var err := _http.request(_resolve_url(str(entry["url"])))
	if err != OK:
		return _fail("Download konnte nicht gestartet werden (%s)." % error_string(err))
	var result: Array = await _http.request_completed
	_http.download_file = ""
	if _cancelled:
		DirAccess.remove_absolute(archive)
		return _fail("Download abgebrochen.")
	var http_error := _describe_http_result(result[0], result[1])
	if not http_error.is_empty():
		DirAccess.remove_absolute(archive)
		return _fail(http_error)

	status_changed.emit("Prüfe Download ...")
	await get_tree().process_frame
	var size := FileAccess.open(archive, FileAccess.READ).get_length() if FileAccess.file_exists(archive) else -1
	var actual_sha := FileAccess.get_sha256(archive).to_lower()
	if (expected_size > 0 and size != expected_size) or actual_sha != expected_sha:
		DirAccess.remove_absolute(archive)
		push_warning("SHA-256 falsch: erwartet %s, bekommen %s (Größe %d/%d)" % [expected_sha, actual_sha, size, expected_size])
		return _fail("Der Download ist beschädigt (Prüfsumme stimmt nicht) und wurde verworfen. Bitte versuche es noch einmal.")

	status_changed.emit("Entpacke Version %s ..." % version)
	var exe := str(entry["executable"])
	var ok: bool = await _extract(archive, version, exe)
	DirAccess.remove_absolute(archive)
	if not ok:
		return false

	# Erst jetzt umschalten: Die bisherige Version wird zur "vorherigen".
	var state := _load_state()
	var current: String = state.get_value("install", "current", "")
	if current != version and not current.is_empty():
		state.set_value("install", "previous", current)
	state.set_value("install", "current", version)
	state.set_value("executables", version, exe)
	state.save(STATE_PATH)
	_cleanup()
	status_changed.emit("Version %s ist installiert." % version)
	return true


func cancel() -> void:
	_cancelled = true
	_http.cancel_request()
	_http.request_completed.emit(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())


func _extract(archive: String, version: String, exe: String) -> bool:
	var zip := ZIPReader.new()
	if zip.open(archive) != OK:
		return _fail("Das heruntergeladene Paket lässt sich nicht öffnen.")
	var target := VERSIONS_DIR.path_join(version)
	var temp := target + ".tmp"
	_remove_tree(temp)
	DirAccess.make_dir_recursive_absolute(temp)
	var files := zip.get_files()
	var index := 0
	for name: String in files:
		index += 1
		progress_changed.emit(index, files.size())
		if not _is_safe_zip_path(name):
			zip.close()
			_remove_tree(temp)
			return _fail("Das Paket enthält einen ungültigen Dateipfad und wurde verworfen.")
		if name.ends_with("/"):
			DirAccess.make_dir_recursive_absolute(temp.path_join(name))
			continue
		var out_path := temp.path_join(name)
		DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
		var file := FileAccess.open(out_path, FileAccess.WRITE)
		if file == null:
			zip.close()
			_remove_tree(temp)
			return _fail("Konnte nicht entpacken (%s). Ist die Festplatte voll?" % error_string(FileAccess.get_open_error()))
		file.store_buffer(zip.read_file(name))
		file.close()
		await get_tree().process_frame
	zip.close()
	var exe_path := temp.path_join(exe)
	if not FileAccess.file_exists(exe_path):
		_remove_tree(temp)
		return _fail("Im Paket fehlt die Spieldatei %s." % exe)
	if OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(exe_path,
				FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER | FileAccess.UNIX_EXECUTE_OWNER
				| FileAccess.UNIX_READ_GROUP | FileAccess.UNIX_EXECUTE_GROUP
				| FileAccess.UNIX_READ_OTHER | FileAccess.UNIX_EXECUTE_OTHER)
	_remove_tree(target)
	if DirAccess.rename_absolute(temp, target) != OK:
		_remove_tree(temp)
		return _fail("Die neue Version konnte nicht eingerichtet werden.")
	return true


static func _is_safe_zip_path(name: String) -> bool:
	if name.is_empty() or name.begins_with("/") or name.begins_with("\\") or ":" in name:
		return false
	for part in name.replace("\\", "/").split("/"):
		if part == "..":
			return false
	return true


## Löscht alles außer der aktuellen und der vorherigen Version.
func _cleanup() -> void:
	var keep := [installed_version(), previous_version()]
	var dir := DirAccess.open(VERSIONS_DIR)
	if dir != null:
		for name in dir.get_directories():
			if not name in keep:
				_remove_tree(VERSIONS_DIR.path_join(name))
	_remove_tree(DOWNLOADS_DIR)
	var state := _load_state()
	if state.has_section("executables"):
		for version: String in state.get_section_keys("executables"):
			if not version in keep:
				state.erase_section_key("executables", version)
		state.save(STATE_PATH)


static func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for name in dir.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	for name in dir.get_directories():
		_remove_tree(path.path_join(name))
	DirAccess.remove_absolute(path)


# --- Spiel starten -------------------------------------------------------------

## Startet die installierte Version (bei Problemen die vorherige). Rückgabe: Prozess-ID oder -1.
func launch() -> int:
	for version in [installed_version(), previous_version()]:
		if version.is_empty():
			continue
		var exe := ProjectSettings.globalize_path(_executable_of(version))
		var pid := OS.create_process(exe, game_arguments())
		if pid > 0:
			return pid
		push_warning("Start fehlgeschlagen: " + exe)
	last_error = "Das Spiel konnte nicht gestartet werden. Lass den Launcher die Version neu herunterladen."
	return -1


## Startargumente fürs Spiel: Das Hauptmenü übernimmt Serveradresse und Port
## (--address, --port), damit niemand die Adresse zweimal eintippen muss.
func game_arguments() -> PackedStringArray:
	var host := game_server_host()
	if host.is_empty():
		return PackedStringArray()
	return PackedStringArray(["--", "--address", host, "--port", str(game_server_port())])


# --- Hilfsfunktionen -----------------------------------------------------------

## Nur ein schlichter Dateiname ohne Ordner (Startdatei aus dem Manifest).
static func _is_plain_file_name(name: String) -> bool:
	return not name.is_empty() and name.is_valid_filename() and not name.begins_with(".") \
			and not name.contains("/") and not name.contains("\\")


## Versionen der Form 1.2.3 (beliebig viele Zahlen).
static func is_valid_version(version: String) -> bool:
	if version.is_empty():
		return false
	for part in version.split("."):
		if not part.is_valid_int() or int(part) < 0:
			return false
	return true


## -1, wenn a < b; 0 bei Gleichheit; 1, wenn a > b.
static func compare_versions(a: String, b: String) -> int:
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := int(pa[i]) if i < pa.size() else 0
		var y := int(pb[i]) if i < pb.size() else 0
		if x != y:
			return -1 if x < y else 1
	return 0


## Relative Adressen im Manifest gelten relativ zum Ordner des Manifests.
func _resolve_url(url: String) -> String:
	if url.begins_with("http://") or url.begins_with("https://"):
		return url
	var base := manifest_url()
	base = base.substr(0, base.rfind("/") + 1)
	if url.begins_with("./"):
		url = url.substr(2)
	return base + url


func _describe_http_result(result: int, code: int) -> String:
	match result:
		HTTPRequest.RESULT_SUCCESS:
			if code == 200:
				return ""
			if code == 404:
				return "Auf dem Update-Server wurde nichts gefunden (Fehler 404)."
			return "Der Update-Server meldet einen Fehler (HTTP %d)." % code
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "Keine Internetverbindung oder Update-Server unbekannt."
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CONNECTION_ERROR:
			return "Keine Verbindung zum Update-Server. Bist du online?"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "Sichere Verbindung zum Update-Server fehlgeschlagen (Zertifikat)."
		HTTPRequest.RESULT_TIMEOUT:
			return "Der Update-Server antwortet nicht (Zeitüberschreitung)."
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			return "Der Server hat mehr Daten geschickt als angekündigt. Der Download wurde aus Sicherheitsgründen verworfen."
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN, HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return "Die Datei konnte nicht gespeichert werden. Ist die Festplatte voll?"
	return "Fehler beim Laden vom Update-Server (Code %d)." % result


func _fail(message: String) -> bool:
	last_error = message
	push_warning(message)
	return false


static func _cmdline_value(key: String) -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--" + key and i + 1 < args.size():
			return args[i + 1]
		if args[i].begins_with("--" + key + "="):
			return args[i].substr(args[i].find("=") + 1)
	return ""
