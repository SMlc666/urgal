extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		_failures += 1


func _key(p: KogadoHyMainPlayer, code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	p._input(event)


func _run() -> void:
	# An embedded entry never auto-boots a real game from KOGADO_SR_DIR.
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		quit(1)
		return
	p.engine.profile = SrTitleProfile.new()
	p.surface_renderer._surface_cache["SR/ExitFrame"] = UrgalSurface.new(208, 108, Color.BLUE)
	p.surface_renderer.set_title_form(Forms.title())
	p.enter_title()
	_check(p.title_hovered.is_empty(), "Fresh title focus must start unassigned")
	_key(p, KEY_ENTER)
	_check(p.title_modal.is_empty(), "Enter with no focus cannot open the Start modal")
	_key(p, KEY_UP)
	_check(p.title_hovered == "start", "First arrow focuses the first visible action")
	_key(p, KEY_UP)
	_check(p.title_hovered == "start", "Up does not wrap above Start")
	_key(p, KEY_DOWN)
	_check(p.title_hovered == "load", "Down from Start focuses Load")
	_key(p, KEY_SPACE)
	_check(p.app_state == KogadoHyMainPlayer.AppState.LOAD_MENU, "Space dispatches focused Load")
	p.enter_title()
	for expected in ["start", "load", "album", "free_play", "ranking", "net_rank"]:
		_key(p, KEY_DOWN)
		_check(p.title_hovered == expected, "Expected focus " + expected + "; got " + p.title_hovered)
	_key(p, KEY_ENTER)
	_check(p.app_state == KogadoHyMainPlayer.AppState.TITLE and p.title_modal.is_empty(),
		"Unimplemented Internet Ranking remains inactive")
	_key(p, KEY_DOWN)
	_check(p.title_hovered == "config", "Down from Internet Ranking focuses Config")
	_key(p, KEY_ENTER)
	_check(p.app_state == KogadoHyMainPlayer.AppState.CONFIG_MENU, "Enter dispatches focused Config")

	p.system_data.set_global_flag(0x3C)
	p.enter_title()
	for expected in ["start", "load", "album", "music"]:
		_key(p, KEY_DOWN)
		_check(p.title_hovered == expected, "Music visibility must affect focus order")
	_key(p, KEY_ENTER)
	_check(p.app_state == KogadoHyMainPlayer.AppState.MUSIC_MODE, "Enter dispatches unlocked Music")

	p.enter_title()
	for i in range(20):
		_key(p, KEY_DOWN)
	_check(p.title_hovered == "exit", "Down does not wrap below Exit")
	_key(p, KEY_ENTER)
	_check(p.title_modal == "exit", "Enter dispatches the focused Exit action")
	p.free()
	await _load_modal("")
	var real := OS.get_environment("URGAL_SR_DIR")
	if not real.is_empty():
		await _load_modal(real)
	if _failures == 0:
		print("[PASS] Root title keyboard shares visible action order and pointer dispatch")
	quit(1 if _failures > 0 else 0)


class LoadArt extends RefCounted:
	const SELECTED := Color8(208, 28, 57)
	const LOAD_READY := Color8(24, 141, 57)
	const LOAD_DISABLED := Color8(142, 151, 173)

	func has_entry(path: String) -> bool:
		return path in ["TitleBack", "TitleLoad", "SaveLoadScreen", "SaveSelect", "SaveLoadBtn", "Cursor"]

	func read_entry(path: String) -> PackedByteArray:
		var img: Image
		match path:
			"TitleBack":
				img = UrgalSurface.new(640, 480, Color8(12, 78, 194)).image
				img.fill_rect(Rect2i(530, 0, 110, 480), Color8(204, 44, 31))
			"TitleLoad":
				img = UrgalSurface.new(120, 72, Color.WHITE).image
				img.fill_rect(Rect2i(0, 24, 120, 48), Color.YELLOW)
			"Cursor":
				img = UrgalSurface.new(32, 32, Color.GREEN).image
			"SaveLoadScreen":
				img = UrgalSurface.new(640, 480, Color8(161, 173, 211, 128)).image
				img.fill_rect(Rect2i(118, 62, 400, 300), Color.WHITE)
			"SaveSelect":
				img = UrgalSurface.new(282, 20, SELECTED).image
			"SaveLoadBtn":
				img = UrgalSurface.new(60, 56, LOAD_READY).image
				img.fill_rect(Rect2i(0, 42, 60, 14), LOAD_DISABLED)
			_:
				return PackedByteArray()
		return img.save_png_to_buffer()


func _pointer(pos: Vector2i, button: MouseButton, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = Vector2(pos)
	event.pressed = down
	root.push_input(event, true)


class LoadScript extends RefCounted:
	var script_bytes: PackedByteArray

	func has_entry(path: String) -> bool:
		return path == "scr9998"

	func read_entry(path: String) -> PackedByteArray:
		return script_bytes if has_entry(path) else PackedByteArray()


func _load_modal(game_dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		_check(false, "Isolated Title Load player")
		p.free()
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	if game_dir.is_empty():
		p.vfs.mount_provider("SR", LoadArt.new())
		p.surface_renderer._surface_cache.erase("SR/SaveLoadBtn")
		p.system_ui_renderer.set_save_form(Forms.save())
		p.surface_renderer.set_title_form(Forms.title())
		p.engine.profile = SrTitleProfile.new()
		p.enter_title()
	elif p.boot_game(game_dir) != OK:
		_check(false, "Title Load needs the authorized game folder")
		p.free()
		return
	if p.engine.codec == null:
		p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	# Seed a genuinely resumable synthetic slot, even with the real UI pack.
	# Use a distinct script ID so the optional native-disk witness stays native.
	var fixture := preload("res://tests/test_hy_vm_resume.gd").new()
	var source := LoadScript.new()
	source.script_bytes = fixture.make_script()
	fixture.free()
	source.script_bytes.encode_u32(8, 9998)
	p.vfs.mount_provider("Script", source, 100)
	# The next PC after the first click wait needs no companion-stack data.
	const SAVE_PC := 16
	var seeded := HySaveFormat.build_slot(p.engine.codec, 11, 27, 18, 0, 0, 9998, SAVE_PC, {},
		{"script_checksum": source.script_bytes.decode_u32(12)})
	_check(p.saves.write_bytes_atomic("SR00.sav", seeded) == OK
		and p.saves.write_bytes_atomic("SR02.sav", seeded) == OK,
		"Seed isolated occupied first and third slots, leaving the second empty")
	var title: Image = p.framebuffer.surface.image.duplicate()
	var screen := p.surface_renderer.load_surface("SR/SaveLoadScreen")
	if screen == null:
		_check(false, "Load overlay present")
		p.free()
		return
	var load_pos := p.surface_renderer.title_rect("load").get_center()
	_pointer(load_pos, MOUSE_BUTTON_LEFT, true)
	var updates := [0]
	p.framebuffer.texture.changed.connect(func(): updates[0] += 1)
	_pointer(load_pos, MOUSE_BUTTON_LEFT, false)
	_check(updates[0] == 1, "Opening Data Load presents only the final composite: %d" % updates[0])
	_check(p.app_state == p.AppState.LOAD_MENU, "Click Data Load through viewport")
	var img := p.framebuffer.surface.image
	for sample in [Vector2i(8, 8), Vector2i(585, 200), load_pos, Vector2i(130, 80)]:
		var overlay := screen.image.get_pixelv(sample)
		var expected := title.get_pixelv(sample).blend(overlay)
		var actual := img.get_pixelv(sample)
		_check(actual.a8 == 255 and absf(expected.r - actual.r) <= 0.008
			and absf(expected.g - actual.g) <= 0.008 and absf(expected.b - actual.b) <= 0.008,
			"Data Load blends its own alpha over the neutral title at %s" % sample)
	var edge := Rect2i(0, 0, 100, 480)
	var first := img.get_region(edge).get_data()
	var tree := p.system_ui_renderer.save_layout.tree
	if game_dir.is_empty():
		_blank_load_row(p, img)
	for attempt in 2:
		_check(p.save_slots_meta[0].get("loadable", false) and p.save_selected_slot == -1
			and not tree.visible("MenuLight") and tree.node("LoadButton").state.get("draw_disabled", false),
			"Title Load must not arm a valid first slot before selection (open %d)" % (attempt + 1))
		var first_row := tree.rect("SaveData1").get_center()
		_pointer(first_row, MOUSE_BUTTON_LEFT, true)
		_pointer(first_row, MOUSE_BUTTON_LEFT, false)
		_check(p.save_selected_slot == 0 and tree.visible("MenuLight")
			and not tree.node("LoadButton").state.get("draw_disabled", true), "Selecting slot enables Load")
		if game_dir.is_empty():
			_check(_solid_roi(img, _row_marker_roi(tree.rect("SaveData1")), LoadArt.SELECTED)
				and _solid_roi(img, _load_button_roi(tree.rect("LoadButton")), LoadArt.LOAD_READY),
				"Selecting the occupied row paints its marker and the enabled Load button")
		if attempt == 0:
			var dismiss := tree.rect("CloseButton").get_center()
			_pointer(dismiss, MOUSE_BUTTON_LEFT, true)
			_pointer(dismiss, MOUSE_BUTTON_LEFT, false)
			_check(p.app_state == p.AppState.TITLE, "Dismiss without loading")
			_pointer(load_pos, MOUSE_BUTTON_LEFT, true)
			_pointer(load_pos, MOUSE_BUTTON_LEFT, false)
			_check(p.app_state == p.AppState.LOAD_MENU, "Reopen Title Load")
	_check(p.saves.read_bytes("SR00.sav") == seeded, "Title selection and reopen preserve slot bytes")
	var row := tree.rect("SaveData2").get_center()
	_pointer(row, MOUSE_BUTTON_WHEEL_DOWN, true)
	_check(p.save_scroll_top == 1 and img.get_region(edge).get_data() == first, "Scroll must not accumulate dimming")
	_pointer(row, MOUSE_BUTTON_LEFT, true)
	_pointer(row, MOUSE_BUTTON_LEFT, false)
	_check(p.save_selected_slot == 2 and img.get_region(edge).get_data() == first, "Row selection preserves title")
	if game_dir.is_empty():
		_pointer(row, MOUSE_BUTTON_WHEEL_UP, true)
		_check(p.save_scroll_top == 0, "Return to the first slot by scrolling back")
	var close := tree.rect("CloseButton").get_center()
	_pointer(close, MOUSE_BUTTON_LEFT, true)
	_pointer(close, MOUSE_BUTTON_LEFT, false)
	_check(p.app_state == p.AppState.TITLE and img.get_pixel(8, 8) == title.get_pixel(8, 8),
		"Close restores the undimmed title")
	if game_dir.is_empty():
		_cold_synthetic_load(p, load_pos, SAVE_PC, seeded)
	# Optional unmodified native SR10 click supplied privately. Only copies enter
	# this player's disposable sandbox. The kind-4 variant below is synthetic.
	var sample := OS.get_environment("URGAL_SR_CLICK_SLOT")
	if not game_dir.is_empty() and not sample.is_empty():
		_native_load(p, FileAccess.get_file_as_bytes(sample))
		# Allow the dummy mixer to consume its start/stop commands before exit.
		await create_timer(0.15).timeout
		p.audio_mgr.stop_all()
		await create_timer(0.15).timeout
	p.free()


func _click(pos: Vector2i) -> void:
	_pointer(pos, MOUSE_BUTTON_LEFT, true)
	_pointer(pos, MOUSE_BUTTON_LEFT, false)


# Probe small opaque regions clear of the test pointer and fallback row text.
func _row_marker_roi(row: Rect2i) -> Rect2i:
	return Rect2i(row.position + Vector2i(1, 5), Vector2i(2, 3))


func _load_button_roi(button: Rect2i) -> Rect2i:
	return Rect2i(button.position + Vector2i(1, 1), Vector2i(3, 3))


func _solid_roi(img: Image, roi: Rect2i, color: Color) -> bool:
	for y in range(roi.position.y, roi.end.y):
		for x in range(roi.position.x, roi.end.x):
			if img.get_pixel(x, y) != color:
				return false
	return true


func _blank_load_row(p: KogadoHyMainPlayer, img: Image) -> void:
	var tree := p.system_ui_renderer.save_layout.tree
	var blank := tree.rect("SaveData2")
	var row_roi := _row_marker_roi(blank)
	var button_roi := _load_button_roi(tree.rect("LoadButton"))
	var vm := p.engine.vm
	_check(not p.save_slots_meta[1].get("exists", false) and not p.saves.has_file("SR01.sav"),
		"Blank Load witness uses a genuinely empty second slot")
	_check(_solid_roi(img, row_roi, Color.WHITE) and _solid_roi(img, button_roi, LoadArt.LOAD_DISABLED),
		"Blank Load fixture starts with the unmarked row and the disabled button atlas")
	for down in [true, false]:
		_pointer(blank.get_center(), MOUSE_BUTTON_LEFT, down)
		_check(_solid_roi(img, row_roi, Color.WHITE) and _solid_roi(img, button_roi, LoadArt.LOAD_DISABLED),
			"Blank row must not paint a selection or enabled Load at %s" % ("press" if down else "release"))
		_check(p.save_selected_slot == -1 and not tree.visible("MenuLight")
			and tree.node("LoadButton").state.draw_disabled, "Blank Load row must not arm a target")
	_click(tree.rect("LoadButton").get_center())
	_check(p.app_state == p.AppState.LOAD_MENU and p.engine.vm == vm and p.save_selected_slot == -1,
		"Disabled Load cannot swap the player VM after a blank row click")


func _cold_synthetic_load(p: KogadoHyMainPlayer, load_pos: Vector2i, save_pc: int, seeded: PackedByteArray) -> void:
	# Before the title Load commit this player has never started the fixture script.
	var vm := p.engine.vm
	_check(vm == null or vm.script_id != 9998, "The title reader has never run the generated script")
	_click(load_pos)
	var tree := p.system_ui_renderer.save_layout.tree
	_check(p.app_state == p.AppState.LOAD_MENU and p.save_scroll_top == 0 and p.save_selected_slot == -1,
		"Cold title Load reopens at the first slot without arming it")
	_click(tree.rect("SaveData1").get_center())
	var button := tree.rect("LoadButton").get_center()
	_pointer(button, MOUSE_BUTTON_LEFT, true)
	_check(p.app_state == p.AppState.LOAD_MENU and p.engine.vm == vm, "Load press does not commit")
	_pointer(button, MOUSE_BUTTON_LEFT, false)
	var loaded := p.engine.vm
	_check(p.app_state == p.AppState.AVG and loaded != null and loaded != vm
		and loaded.script_id == 9998 and loaded.pc == save_pc
		and loaded.waiting_click and not loaded.waiting_choice and loaded.executed_insns == 0
		and p.saves.read_bytes("SR00.sav") == seeded,
		"Load release cold-restores the genuine generated script wait without replaying or rewriting it")


func _native_load(p: KogadoHyMainPlayer, slot: PackedByteArray) -> void:
	var parsed := HySaveFormat.parse_slot(p.engine.codec, slot, true)
	if not parsed.get("ok", false) or parsed.resume_kind != HySaveFormat.ResumeKind.CLICK:
		_check(false, "Need an original bare SR10 click")
		return
	var raw: PackedByteArray = p.engine.codec.call("range_decode", slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	raw[0] = HySaveFormat.ResumeKind.RHYTHM_RETURN
	var blocked := "SR10".to_ascii_buffer()
	blocked.append_array(p.engine.codec.call("range_encode", raw))
	_check(p.saves.write_bytes_atomic("SR00.sav", slot) == OK and p.saves.write_bytes_atomic("SR01.sav", blocked) == OK
		and p.saves.write_bytes_atomic("SR02.sav", slot) == OK, "Isolated slot copies")
	var vm := p.engine.vm
	var generation := p.audio_mgr._async_generation
	p.save_scroll_top = 0
	p.save_selected_slot = -1
	_click(p.surface_renderer.title_rect("load").get_center())
	var tree := p.system_ui_renderer.save_layout.tree
	var action := tree.rect("LoadButton").get_center()
	_click(tree.rect("SaveData2").get_center())
	_click(action)
	_check(p.app_state == p.AppState.LOAD_MENU and p.save_selected_slot == -1 and not tree.visible("MenuLight")
		and tree.node("LoadButton").state.draw_disabled and tree.visible("FileInfo2")
		and tree.node("FileInfo2").state.text == "Type 4 N/A", "Synthetic unsupported row cannot dispatch")
	_click(tree.rect("SaveData1").get_center())
	_pointer(action, MOUSE_BUTTON_LEFT, true)
	_check(p.save_selected_slot == 0 and p.saves.write_bytes_atomic("SR00.sav", blocked) == OK,
		"Replace selected native copy during Load press")
	_pointer(action, MOUSE_BUTTON_LEFT, false)
	_check(p.app_state == p.AppState.LOAD_MENU and p.save_selected_slot == -1 and not tree.visible("MenuLight")
		and tree.node("FileInfo1").state.text == "Type 4 N/A" and p.engine.vm == vm
		and p.audio_mgr._async_generation == generation and p.saves.read_bytes("SR00.sav") == blocked,
		"Recheck changed row on release and show the reason without side effects")
	_click(tree.rect("SaveData3").get_center())
	_click(action)
	_check(p.app_state == p.AppState.AVG and p.engine.vm != vm and p.engine.vm.waiting_click
		and p.engine.vm.script_id == parsed.script_id and p.engine.vm.pc == parsed.pc
		and p.saves.read_bytes("SR02.sav") == slot, "Unmodified native click loads through Data Load")
	print("SR10 window witness: ", parsed.script_id, "/", parsed.pc)
