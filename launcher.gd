extends Control
## Oberfläche des Launchers: zeigt installierte und neueste Version, installiert Updates
## (Logik in updater.gd) und startet das Spiel als eigenen Prozess.
##
## Die Serveradresse trägt der Spieler beim ersten Start ein (IP oder Domain, optional
## mit Port); sie wird gespeichert und lässt sich mit „Server ändern“ wechseln.
##
## Schalter: --server ADRESSE setzt und speichert die Serveradresse (wie die Eingabe).
## Testmodus ohne Fenster: --auto-update prüft, installiert bei Bedarf und beendet sich
## (Exit-Code 0 = alles gut, 1 = Fehler). Zum Testen außerdem --manifest-url URL und
## --public-key-file DATEI.

const Updater := preload("res://updater.gd")
const TITLE_FONT := preload("res://assets/LuckiestGuy-Regular.ttf")
const BACKGROUND := preload("res://assets/party.png")
const GOLD := Color(1.0, 0.82, 0.2)
const ERROR_COLOR := Color(1.0, 0.55, 0.5)
const OK_COLOR := Color(0.6, 1.0, 0.6)

var _updater: Updater
var _installed_label: Label
var _latest_label: Label
var _notes_label: Label
var _status_label: Label
var _progress: ProgressBar
var _progress_label: Label
var _play_button: Button
var _update_button: Button
var _retry_button: Button
var _cancel_button: Button
var _launcher_button: Button
var _server_label: Label
var _server_change_button: Button
var _server_box: VBoxContainer
var _server_edit: LineEdit
var _server_cancel_button: Button
var _busy := false


func _ready() -> void:
	_updater = Updater.new()
	add_child(_updater)
	_updater.status_changed.connect(_set_status)
	_updater.progress_changed.connect(_on_progress)
	_build_ui()
	get_window().title = "Mongo Party Launcher " + Updater.launcher_version()
	var cmd_server := Updater._cmdline_value("server")
	if not cmd_server.is_empty():
		var error := _updater.set_server_address(cmd_server)
		if not error.is_empty():
			push_warning("--server: " + error)
	_refresh_server()
	if "--auto-update" in OS.get_cmdline_user_args():
		_run_auto_update.call_deferred()
	elif _updater.manifest_url().is_empty():
		_show_server_input(true)
	else:
		_check_for_updates.call_deferred()


# --- Ablauf --------------------------------------------------------------------

func _check_for_updates() -> void:
	if _updater.manifest_url().is_empty():
		_show_server_input(true)
		return
	_set_busy(true)
	_launcher_button.visible = false
	var ok: bool = await _updater.check()
	_set_busy(false)
	_refresh_versions()
	if not ok:
		_show_offline_error()
		return
	var needed := _updater.required_launcher_version()
	if not needed.is_empty():
		_launcher_button.visible = true
		_set_status("Dein Launcher ist zu alt (%s, nötig: %s). Lade bitte den neuen Launcher herunter."
				% [Updater.launcher_version(), needed], ERROR_COLOR)
		if not _updater.installed_version().is_empty():
			_status_label.text += " Die installierte Version kannst du trotzdem starten."
		return
	if _updater.update_available():
		_install_update()
	else:
		_set_status("Du hast die neueste Version. Viel Spaß!", OK_COLOR)


func _install_update() -> void:
	_set_busy(true)
	_cancel_button.visible = true
	_progress.visible = true
	var ok: bool = await _updater.install()
	_cancel_button.visible = false
	_progress.visible = false
	_progress_label.text = ""
	_set_busy(false)
	_refresh_versions()
	if ok:
		_set_status("Version %s ist installiert. Viel Spaß!" % _updater.installed_version(), OK_COLOR)
	else:
		_show_offline_error()


func _show_offline_error() -> void:
	var text := _updater.last_error
	if _updater.installed_version().is_empty():
		text += "\nEs ist noch keine Spielversion installiert. Versuche es später noch einmal."
	else:
		text += "\nDu kannst die installierte Version %s trotzdem spielen." % _updater.installed_version()
	_set_status(text, ERROR_COLOR)


func _on_play_pressed() -> void:
	var pid := _updater.launch()
	if pid <= 0:
		_set_status(_updater.last_error, ERROR_COLOR)
		return
	_set_status("Mongo Party startet ...", OK_COLOR)
	_play_button.disabled = true
	await get_tree().create_timer(1.5).timeout
	get_tree().quit()


func _run_auto_update() -> void:
	print("Launcher %s, Server: '%s', Manifest: %s" % [Updater.launcher_version(), _updater.server_address(), _updater.manifest_url()])
	print("Installiert: '%s'" % _updater.installed_version())
	var ok: bool = await _updater.check()
	if ok and not _updater.required_launcher_version().is_empty():
		_updater.last_error = "Launcher zu alt, nötig: " + _updater.required_launcher_version()
		ok = false
	if ok and _updater.update_available():
		ok = await _updater.install()
	if ok:
		print("AUTO-UPDATE OK: installiert %s, neueste %s, ausführbar: %s, Spielargumente: %s" % [
				_updater.installed_version(), _updater.latest_version(),
				ProjectSettings.globalize_path(_updater._executable_of(_updater.installed_version())),
				" ".join(_updater.game_arguments())])
	else:
		print("AUTO-UPDATE FEHLER: " + _updater.last_error)
	get_tree().quit(0 if ok else 1)


# --- Serveradresse -------------------------------------------------------------

func _refresh_server() -> void:
	var address := _updater.server_address()
	_server_label.text = "Server: " + (address if not address.is_empty() else "nicht eingetragen")


func _show_server_input(first_time: bool = false) -> void:
	_server_box.visible = true
	_server_change_button.visible = false
	_server_cancel_button.visible = not _updater.server_address().is_empty()
	_server_edit.text = _updater.server_address()
	_server_edit.grab_focus()
	if first_time:
		_set_status("Trag die Adresse des Servers ein (IP oder Domain). Du bekommst sie von dem, der den Server betreibt.")


func _hide_server_input() -> void:
	_server_box.visible = false
	_server_change_button.visible = true


func _on_server_save() -> void:
	var error := _updater.set_server_address(_server_edit.text)
	if not error.is_empty():
		_set_status(error, ERROR_COLOR)
		return
	_hide_server_input()
	_refresh_server()
	_refresh_versions()
	_check_for_updates()


# --- Anzeige -------------------------------------------------------------------

func _refresh_versions() -> void:
	var installed := _updater.installed_version()
	_installed_label.text = "Installiert: " + (installed if not installed.is_empty() else "–")
	var latest := _updater.latest_version()
	_latest_label.text = "Neueste: " + (latest if not latest.is_empty() else "unbekannt")
	var notes := _updater.release_notes()
	_notes_label.text = notes
	_notes_label.get_parent().visible = not notes.is_empty()
	_play_button.disabled = _busy or installed.is_empty()
	_update_button.visible = not _busy and _updater.update_available() \
			and _updater.required_launcher_version().is_empty()


func _set_busy(busy: bool) -> void:
	_busy = busy
	_play_button.disabled = busy or _updater.installed_version().is_empty()
	_retry_button.disabled = busy
	if busy:
		_update_button.visible = false


func _set_status(text: String, color: Color = Color.WHITE) -> void:
	_status_label.text = text
	_status_label.add_theme_color_override("font_color", color)


func _on_progress(done: int, total: int) -> void:
	if total <= 0:
		_progress.max_value = 1.0
		_progress.value = 0.0
		_progress_label.text = "%.1f MB" % (done / 1048576.0)
		return
	_progress.max_value = total
	_progress.value = done
	if total > 100000:
		_progress_label.text = "%.1f / %.1f MB" % [done / 1048576.0, total / 1048576.0]
	else:
		_progress_label.text = "%d / %d Dateien" % [done, total]


func _build_ui() -> void:
	var bg := TextureRect.new()
	bg.texture = BACKGROUND
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.modulate = Color(0.6, 0.6, 0.68)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(520, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.06, 0.18, 0.9)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(26)
	style.border_color = Color(1.0, 0.82, 0.2, 0.5)
	style.set_border_width_all(2)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	var title := Label.new()
	title.text = "Mongo Party"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", TITLE_FONT)
	title.add_theme_font_size_override("font_size", 56)
	title.add_theme_color_override("font_color", GOLD)
	title.add_theme_color_override("font_outline_color", Color(0.16, 0.05, 0.3))
	title.add_theme_constant_override("outline_size", 14)
	box.add_child(title)

	var versions := HBoxContainer.new()
	versions.alignment = BoxContainer.ALIGNMENT_CENTER
	versions.add_theme_constant_override("separation", 40)
	box.add_child(versions)

	var server_row := HBoxContainer.new()
	server_row.alignment = BoxContainer.ALIGNMENT_CENTER
	server_row.add_theme_constant_override("separation", 12)
	box.add_child(server_row)
	_server_label = Label.new()
	_server_label.add_theme_color_override("font_color", Color(0.85, 0.85, 0.95))
	server_row.add_child(_server_label)
	_server_change_button = Button.new()
	_server_change_button.text = "Server ändern"
	_server_change_button.pressed.connect(_show_server_input)
	server_row.add_child(_server_change_button)

	_server_box = VBoxContainer.new()
	_server_box.visible = false
	box.add_child(_server_box)
	var edit_row := HBoxContainer.new()
	edit_row.add_theme_constant_override("separation", 8)
	_server_box.add_child(edit_row)
	_server_edit = LineEdit.new()
	_server_edit.placeholder_text = "z. B. 203.0.113.5 oder spiel.example.org"
	_server_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_server_edit.max_length = 253
	_server_edit.text_submitted.connect(func(_t: String) -> void: _on_server_save())
	edit_row.add_child(_server_edit)
	var save := Button.new()
	save.text = "Speichern"
	save.pressed.connect(_on_server_save)
	edit_row.add_child(save)
	_server_cancel_button = Button.new()
	_server_cancel_button.text = "Abbrechen"
	_server_cancel_button.pressed.connect(_hide_server_input)
	edit_row.add_child(_server_cancel_button)
	var hint := Label.new()
	hint.text = "Updates werden nur installiert, wenn sie echt signiert sind, egal welcher Server sie liefert."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	_server_box.add_child(hint)

	_installed_label = Label.new()
	_latest_label = Label.new()
	versions.add_child(_installed_label)
	versions.add_child(_latest_label)

	var notes_scroll := ScrollContainer.new()
	notes_scroll.custom_minimum_size = Vector2(0, 90)
	notes_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	notes_scroll.visible = false
	box.add_child(notes_scroll)
	_notes_label = Label.new()
	_notes_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notes_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notes_label.add_theme_color_override("font_color", Color(0.85, 0.85, 0.95))
	notes_scroll.add_child(_notes_label)

	_progress = ProgressBar.new()
	_progress.show_percentage = true
	_progress.custom_minimum_size = Vector2(0, 22)
	_progress.visible = false
	box.add_child(_progress)
	_progress_label = Label.new()
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress_label.add_theme_font_size_override("font_size", 13)
	box.add_child(_progress_label)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.custom_minimum_size = Vector2(0, 48)
	box.add_child(_status_label)

	_play_button = Button.new()
	_play_button.text = "Spielen"
	_play_button.custom_minimum_size = Vector2(0, 58)
	_play_button.add_theme_font_override("font", TITLE_FONT)
	_play_button.add_theme_font_size_override("font_size", 30)
	_play_button.pressed.connect(_on_play_pressed)
	box.add_child(_play_button)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	_update_button = Button.new()
	_update_button.text = "Aktualisieren"
	_update_button.visible = false
	_update_button.pressed.connect(_install_update)
	row.add_child(_update_button)
	_retry_button = Button.new()
	_retry_button.text = "Erneut prüfen"
	_retry_button.pressed.connect(_check_for_updates)
	row.add_child(_retry_button)
	_cancel_button = Button.new()
	_cancel_button.text = "Abbrechen"
	_cancel_button.visible = false
	_cancel_button.pressed.connect(func() -> void: _updater.cancel())
	row.add_child(_cancel_button)
	_launcher_button = Button.new()
	_launcher_button.text = "Neuen Launcher herunterladen"
	_launcher_button.visible = false
	_launcher_button.pressed.connect(func() -> void: OS.shell_open(_updater.launcher_download_page()))
	row.add_child(_launcher_button)
	var quit := Button.new()
	quit.text = "Beenden"
	quit.pressed.connect(func() -> void: get_tree().quit())
	row.add_child(quit)

	var footer := Label.new()
	footer.text = "Launcher " + Updater.launcher_version()
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	footer.add_theme_font_size_override("font_size", 12)
	footer.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	box.add_child(footer)
	_refresh_versions()
