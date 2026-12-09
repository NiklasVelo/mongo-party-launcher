extends SceneTree
## Bedient die Oberfläche des Launchers ohne Fenster. Aufgerufen von run_tests.py.

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var U = load("res://updater.gd")
	for s in ["203.0.113.5", "203.0.113.5:7000", "spiel.example.org", "https://spiel.example.org/", "[2001:db8::1]:81"]:
		if U.parse_server_address(s).has("error"):
			print("FALSCH gültige Adresse abgelehnt: ", s)
	for s in ["", "a b", "ftp://x", "x.org:99999", "x.org:0", "-bad.org", "2001:db8::1", "host:abc", "host:", "--join"]:
		if not U.parse_server_address(s).has("error"):
			print("FALSCH ungültige Adresse angenommen: ", s)
	var base := "https://github.com/" + str(U.GAME_REPO) + "/releases/"
	for s in [base + "latest/download/manifest.json", base + "download/v1.0.0/a-b_1.zip",
			"https://release-assets.githubusercontent.com/x/y?sig=a%2Fb", "https://objects.githubusercontent.com/x"]:
		if not U.is_allowed_url(s):
			print("FALSCH erlaubte Adresse abgelehnt: ", s)
	for s in ["", "http://github.com/" + str(U.GAME_REPO) + "/releases/latest/download/manifest.json",
			"https://github.com/evil/mongo-party/releases/latest/download/manifest.json",
			"https://github.com.evil.example.org/" + str(U.GAME_REPO) + "/releases/latest/download/x",
			"https://github.com@evil.example.org/x", "https://evil.example.org/x?https://github.com/",
			"https://evilgithubusercontent.com/x", "https://a.githubusercontent.com.evil.example.org/x",
			"https://a.githubusercontent.com:444/x", "https://a.githubusercontent.com@evil.example.org/x",
			base + "download/../../../evil/x", base + "download/v1/a/b.zip", "/relativ", "file:///etc/passwd"]:
		if U.is_allowed_url(s):
			print("FALSCH fremde Adresse erlaubt: ", s)
	for s in ["1.2", "1.2.3.4", "+1.0.0", "1.0.0/..", "v1.0.0", ""]:
		if U.is_valid_version(s):
			print("FALSCH ungültige Version angenommen: ", s)
	print("REGELN geprüft")

	var scene: Node = load("res://launcher.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	print("START feld=", scene._server_box.visible, " anzeige=", scene._server_label.text)
	await create_timer(0.5).timeout
	while scene._busy:
		await create_timer(0.1).timeout
	print("OHNE-ADRESSE installiert=", scene._updater.installed_version(), " spielbar=", not scene._play_button.disabled)
	print("STATUS ", scene._status_label.text.replace("\n", " | "))
	await _play(scene)
	scene._server_edit.text = "ftp://boese"
	scene._on_server_save()
	print("FALSCHE-ADRESSE gespeichert='", scene._updater.server_address(), "'")
	scene._server_edit.text = "203.0.113.5:7000"
	scene._on_server_save()
	print("ADRESSE gespeichert='", scene._updater.server_address(), "' busy=", scene._busy, " neueste=", scene._updater.latest_version())
	await _play(scene)
	print("ENDE")
	quit()


## Startet das (Test-)Spiel und wartet, bis es seine Argumente aufgeschrieben hat.
func _play(scene: Node) -> void:
	var file := OS.get_environment("GAME_ARGS_FILE")
	DirAccess.remove_absolute(file)
	var pid: int = scene._updater.launch()
	for i in 50:
		await create_timer(0.1).timeout
		if FileAccess.file_exists(file):
			break
	print("SPIEL pid=", pid > 0, " argumente=[", FileAccess.get_file_as_string(file).strip_edges(), "]")
