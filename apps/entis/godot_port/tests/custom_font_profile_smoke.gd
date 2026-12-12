extends SceneTree
## Asset-free single-face selection, settings reload, input validation and reset.
## Can also run in separate processes using -- seed / reload / missing / reset.
const Profile = preload("res://scripts/custom_font_profile.gd")
const FontSettings = preload("res://scripts/platform_font_settings.gd")
const Style = preload("res://scripts/native_text_style.gd")
const FIXTURE := "res://tests/fixtures/font/profile_fixture.ttc"
const MISSING := "user://entis-font-smoke-missing.ttc"
var failures: Array[String] = []
var closed_panels := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, note: String) -> void:
	if not condition:
		failures.append(note)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var fixture := ProjectSettings.globalize_path(FIXTURE)
	var catalog := Profile.read_font(fixture)
	var names: Array = catalog.get("faces", [])
	var a := Profile.font_at(catalog, 0)
	var b := Profile.font_at(catalog, 1)
	_check(a != null and b != null and names == ["Test Profile A · Regular", "Test Profile B · Regular"], "distinct TTC face names: %s" % [names])
	_check(Profile.font_at(catalog, -1) == null and Profile.font_at(catalog, 2) == null, "reject out-of-range TTC indices")
	if a != null and b != null:
		_check(a.has_char(0xff12) and b.has_char(0xff12) and not b.has_char(0xff14), "selected faces report their own coverage")
		var a_width := roundi(a.get_char_size(0xff12, 20).x)
		var b_width := roundi(b.get_char_size(0xff12, 20).x)
		_check(a_width == 10 and b_width == 20, "face indices change glyph metrics (%d / %d)" % [a_width, b_width])
	_check(Profile.is_document_uri("content://sample/document/a%2Fb.ttf"), "plain SAF document")
	_check(Profile.is_document_uri("content://sample/tree/a/document/a%2Fb.ttf"), "SAF document below a tree")
	for invalid: String in ["file:///a.ttf", "content://sample/tree/a", "content:///document/a", "content://sample/document/", "content://sample/document/a?x=y", "content://sample/document/a#z"]:
		_check(not Profile.is_document_uri(invalid), "restrict grant to a single SAF document: %s" % invalid)
	_check(Profile.read_font(fixture.get_base_dir().path_join("no_font.ttf")).has("error"), "missing font is not loaded")

	var action: String = args[0] if not args.is_empty() else "single"
	var current := Profile.settings()
	# Never overwrite real preferences when someone runs this outside CI.
	if action in ["single", "seed"] and FileAccess.file_exists(Profile.PREFS):
		printerr("FAIL use an isolated Godot user-data directory for the custom font smoke")
		quit(2)
		return
	if action in ["reload", "missing", "reset"] and str(current.get("location", "")) not in [fixture, ProjectSettings.globalize_path(MISSING)]:
		printerr("FAIL test profile not found; leave existing settings untouched")
		quit(2)
		return
	var before := Profile.revision()
	match action:
		"seed", "single":
			_check(not Profile.save_font(catalog, 2, Profile.MODE_REPLACE, Profile.FACE_MINCHO).is_empty(), "reject invalid choice")
			_check(Profile.revision() == before and Profile.read_settings().is_empty(), "invalid choice does not persist")
			_check(Profile.save_font(catalog, 1, Profile.MODE_REPLACE, Profile.FACE_MINCHO).is_empty(), "save selected face")
			_check(Profile.read_settings().get("face", -1) == 1 and Profile.revision() == before + 1, "save revision and metadata")
			_check(Profile.fallback_font() == null and Profile.replacement_font(Profile.FACE_GOTHIC) == null, "replacement stays isolated to selected family")
			var selected := Profile.replacement_font(Profile.FACE_MINCHO)
			_check(selected != null and selected.get_font_name() == "Test Profile B", "replacement uses chosen face")
			if action == "single":
				_check(Profile.save_font(catalog, 0, Profile.MODE_MISSING, Profile.FACE_GOTHIC).is_empty(), "save missing-only mode")
				var fallback := Profile.fallback_font()
				_check(fallback != null and fallback.get_font_name() == "Test Profile A" and Profile.replacement_font(Profile.FACE_GOTHIC) == null, "missing-only mode does not replace primary font")
				_check(Profile.reset_font().is_empty() and not FileAccess.file_exists(Profile.PREFS) and Profile.fallback_font() == null, "reset returns to defaults")
				await _ui_smoke(fixture)
		"reload":
			var selected := Profile.replacement_font(Profile.FACE_MINCHO)
			_check(selected != null and selected.get_font_name() == "Test Profile B", "face and family survive process restart")
			_check(Profile.warning().is_empty(), "no warning for valid reloaded file")
			# Point test metadata at a file that doesn't exist; the next process
			# must boot successfully and fall back without touching any asset.
			current["location"] = ProjectSettings.globalize_path(MISSING)
			_check(Profile._store(current), "create missing-file test preference")
		"missing":
			_check(Profile.replacement_font(Profile.FACE_MINCHO) == null and Profile.fallback_font() == null, "missing file gracefully falls back")
			_check(not Profile.warning().is_empty(), "missing file is reported on settings page")
		"reset":
			_check(Profile.reset_font().is_empty() and not FileAccess.file_exists(Profile.PREFS), "reset missing preference")
		_:
			_check(false, "unrecognized test action")
	for failure: String in failures:
		printerr("FAIL ", failure)
	if failures.is_empty():
		print("PASS custom font profile (%s): document scope, size/metadata validation and TTC selection" % action)
	quit(0 if failures.is_empty() else 1)


func _ui_smoke(fixture: String) -> void:
	var panel := FontSettings.new()
	panel.size = Vector2(720, 620)
	panel.closed.connect(func() -> void: closed_panels += 1)
	root.add_child(panel)
	await process_frame
	panel._picked_font(true, PackedStringArray([fixture]), 0)
	panel._faces.select(1)
	panel._mode.select(1)
	panel._family.select(1)
	panel._changed(1)
	_check(panel._faces.visible and panel._family.visible, "TTC face and replacement family controls are shown")
	_check(panel._mincho.layout.get("font") != null and panel._mincho.layout.font.get_font_name() == "Test Profile B", "selected family and TTC face reflected in game-style preview")
	_check(panel._gothic.layout.get("font") is SystemFont, "unselected authored family unaffected")
	_check(Profile.settings().is_empty(), "preview does not store unconfirmed settings")
	panel._save.pressed.emit()
	await process_frame
	_check(closed_panels == 1 and not is_instance_valid(panel), "save applies and closes setup")
	var mincho := Style.layout_run("２４", 200, {"font": {"face": "ＭＳ 明朝", "size": -20}})
	var gothic := Style.layout_run("２４", 200, {"font": {"face": "ＭＳ Ｐゴシック", "size": -20}})
	_check(mincho.get("font") is FontFile and mincho.font.get_font_name() == "Test Profile B", "actual Mincho layout owns selected TTC face")
	_check(gothic.get("font") is SystemFont, "actual PGothic layout stays authored")
	panel = FontSettings.new()
	panel.size = Vector2(720, 620)
	panel.closed.connect(func() -> void: closed_panels += 1)
	root.add_child(panel)
	await process_frame
	_check(panel._mode.selected == 1 and panel._family.selected == 1 and panel._faces.selected == 1, "saved mode, family and face appear in reopened setup")
	panel._reset.pressed.emit()
	_check(Profile.settings().is_empty() and panel._save.disabled and not panel._faces.visible, "reset restores default preview and drops user metadata")
	_check(panel.request_cancel(), "Back is handled")
	await process_frame
	_check(closed_panels == 2 and not is_instance_valid(panel), "Back closes settings")
