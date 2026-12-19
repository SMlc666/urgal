extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
## Asset-free native MAP import: fabricated SR10 bytes, no Urgal companion.
class Player extends KogadoHyMainPlayer:
	var draws := 0
	func _ready() -> void:
		# Keep the fixture's fabricated engine; attach only for real input visibility.
		pass
	func _render_current_state() -> void:
		if app_state == AppState.MAP_SELECT:
			draws += 1
			super._render_current_state()


class Source extends RefCounted:
	var has_pin := false
	var has_foreign_exit_art := false

	func has_entry(path: String) -> bool:
		return path == "scr0001" or (has_pin and path == "MapPoint") \
			or (has_foreign_exit_art and path in ["ExitFrame", "ExitYes", "ExitNo"])

	func read_entry(path: String) -> PackedByteArray:
		if path == "MapPoint":
			return UrgalSurface.new(30, 120, Color.RED).image.save_png_to_buffer()
		if has_foreign_exit_art and path == "ExitFrame":
			return UrgalSurface.new(208, 108, Color.YELLOW).image.save_png_to_buffer()
		if has_foreign_exit_art and path in ["ExitYes", "ExitNo"]:
			return UrgalSurface.new(46, 66, Color.RED).image.save_png_to_buffer()
		var data := PackedByteArray()
		data.resize(66)
		data.encode_u32(0, 0x31305253)
		data.encode_u32(8, 1)
		data.encode_u32(12, 0x13579bdf)
		data.encode_u32(28, 52)
		data.encode_u32(36, 1)
		data.encode_u16(56, 2)
		data[64] = 65
		# MAP, DUP, SET_RET, POP, GET_RET, GET_PLACE, WAIT.
		# An immediate ending in 80 00 is not another MAP.
		var ops := PackedByteArray([0x80, 0, 8, 0, 0x2a, 0, 2, 0, 0x2b, 0, 0x77, 0, 0x49, 0,
			1, 0, 0, 0, 0x80, 0, 0x49, 0])
		data.encode_u32(32, 14 + ops.size())
		data.encode_u32(52, 14 + ops.size())
		data.encode_u32(60, ops.size())
		data.append_array(ops)
		return data


var failures := 0
var p := Player.new()


func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1


func encode(raw: PackedByteArray) -> PackedByteArray:
	var blob := "SR10".to_ascii_buffer()
	blob.append_array(p.engine.codec.call("range_encode", raw))
	return blob


func rejected(blob: PackedByteArray, label: String) -> void:
	var old := p.engine.vm
	var state := p.app_state
	var draws := p.draws
	var pos := old.pc
	check(p.saves.write_bytes_atomic("SR01.sav", blob) == OK and not p.load_slot(1)
		and p.engine.vm == old and old.pc == pos and p.app_state == state and p.draws == draws, label)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var source := Source.new()
	p.vfs.mount_provider("Script", source)
	p.vfs.mount_provider("SR", source)
	p.saves.configure("hy_native_map_%d" % OS.get_process_id(), "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	p.framebuffer = UrgalFramebuffer.new()
	p.framebuffer.configure(640, 480)
	p.framebuffer.size = Vector2(640, 480)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p.system_ui_renderer.configure(p.surface_renderer)
	root.add_child(p)
	Forms.bind_map_and_system(p)
	var base := HySaveFormat.build_slot(p.engine.codec, 11, 1, 10, 0, 100, 1, 16, {}, {
		"script_checksum": 0x13579bdf, "stack": [37], "ret_reg": 73,
		"bg_id": 42, "pending_bg": 55, "chars": [1, 2, 3], "pending_chars": [4, 5, 6],
		"novel_mode": true, "message_visible": true})
	var raw: PackedByteArray = p.engine.codec.call("range_decode", base.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	raw[0] = 3
	raw[0xdb1] = 1
	raw.encode_s32(0x13b8, 4)
	raw[0xe879] = 1
	raw[0xe87f] = 1
	var blob := encode(raw)
	rejected(blob, "missing MapPoint refuses unusable panel")
	source.has_pin = true
	source.has_foreign_exit_art = true
	var bad := blob.duplicate()
	bad[0] = 0
	rejected(bad, "wrong magic")
	rejected(blob.slice(0, blob.size() - 1), "truncated payload")
	for pair in [[0xdb1, 0], [0xdb1, 2], [0xdb0, 1], [0xda8, 1], [0xdac, 18], [0xdac, 34],
			[0xe87f, 2], [0x13b8, 6], [0, 4]]:
		bad = raw.duplicate()
		bad[pair[0]] = pair[1]
		rejected(encode(bad), "reject %04x=%d" % pair)
	bad = raw.duplicate()
	bad.encode_s32(0xda0, 256)
	rejected(encode(bad), "no answer cell")
	p.map_hovered_place = 5
	p.map_selected_place = 6
	var loaded := p.saves.write_bytes_atomic("SR00.sav", blob) == OK and p.load_slot(0)
	check(loaded, "restore pending native map")
	if loaded:
		var vm := p.engine.vm
		check(p.draws == 1 and p.app_state == p.AppState.MAP_SELECT and p.map_hovered_place == -1
			and p.map_selected_place == -1 and vm.waiting_map and not vm.waiting_click and not vm.waiting_choice, "enter map once with no stale cursor")
		check(vm.pc == 16 and vm.event_log.is_empty() and vm.stack == [37] and vm.ret_reg == 73, "no opcode replay")
		check(vm.map_enabled.size() == 16 and vm.map_enabled.count(true) == 2 and vm.map_enabled[9] and vm.map_enabled[15]
			and vm.effective_map_mask() == 512, "raw reserved bytes preserved separately from effective mask")
		check(vm.active_bg == 42 and vm.pending_bg == 55 and vm.active_chars == [1, 2, 3]
			and vm.pending_chars == [4, 5, 6] and vm.message_visible and vm.novel_mode and vm.place_id == 4, "preserve caller stage and text mode")
		check(p.save_slot(0) == ERR_UNAVAILABLE and p.saves.read_bytes("SR00.sav") == blob, "map writing still blocked")
		_foreign_menu(vm, blob)
		var center := Vector2i(539, 117)
		p.handle_logical_move(center)
		p._process(1.0 / 30)
		p._process(1.5 / 30)
		p._map_button(center, true)
		rejected(encode(bad), "bad slot leaves loaded map pending")
		check(p._map_pressed == 9 and p._map_preview.visible and p._map_preview.x == -144
			and p._map_owner_id == 0 and p._map_menu_owner_id == vm.get_instance_id(),
			"failed load preserves capture, animation and provenance")
		check(p.load_slot(0) and p.engine.vm != vm, "replace active capture with native map")
		vm = p.engine.vm
		check(p._map_owner_id == 0 and p._map_menu_owner_id == vm.get_instance_id(),
			"replacement native map gets fresh display-only capability")
		check(p._map_pressed == -1 and not p._map_preview.visible and p._map_preview.tag == -1
			and p._map_tick_accum == 0.0 and p.map_hovered_place == -1 and p.map_selected_place == -1,
			"successful reload resets capture, preview and fractional tick")
		check(p._map_button(center, false) == "map_none" and vm.waiting_map and vm.stack == [37],
			"pre-load release cannot answer restored MAP")
		check(p.handle_logical_click(Vector2i(112, 434)) == "map_none" and vm.waiting_map, "reject disabled zero")
		check(p.handle_logical_click(Vector2i(539, 117)) == "map_place_9" and vm.waiting_click and vm.stack == [37, 9, 4]
			and vm.ret_reg == 9 and not vm.waiting_map and p.app_state == p.AppState.AVG, "raw tag consumed once; GET_PLACE reads caller")
		vm.submit_map_choice(9)
		check(vm.stack == [37, 9, 4] and vm.active_bg == 42 and vm.pending_bg == 55, "stale answer cannot affect stage")
		raw[0xe879] = 0
		check(p.saves.write_bytes_atomic("SR00.sav", encode(raw)) == OK and p.load_slot(0)
			and p.engine.vm.map_enabled[15] and not p.engine.vm.map_enabled[0] and p.engine.vm.effective_map_mask() == 1, "reserved-only native mask projects fallback zero")
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	quit(1 if failures else 0)


func _mouse(pos: Vector2, button: int, pressed: bool = true) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.button_index = button
	event.pressed = pressed
	p._input(event)


func _escape() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	p._input(event)


func _menu_ticks() -> void:
	for _i in range(13):
		p._process(1.0 / 30.0)


func _foreign_menu(vm: SR01ScriptVM, original: PackedByteArray) -> void:
	var pin := Vector2(539, 117)
	var identity := vm.get_instance_id()
	var pc := vm.pc
	var mask := vm.map_enabled.duplicate()
	var entry_files := p.saves.list_files()
	check(p._map_owner_id == 0 and p._map_menu_owner_id == identity, "foreign bare load has presentation but no writer authority")
	check(p.surface_renderer.prepare_map_exit(p.engine.get_dfm_form("TExitUnit")), "foreign Exit test has usable art")
	_mouse(pin, MOUSE_BUTTON_RIGHT)
	check(p.avg_menu_open, "validated foreign MAP can open read-only MenuWin")
	if not p.avg_menu_open:
		return # Keep testing independent native map behavior below.
	_menu_ticks()
	var menu := p.system_ui_renderer.menu_win
	check(menu.get_focus_ids() == PackedStringArray(["load", "config", "title"]), "foreign map never offers Save or unsupported Exit")
	var save_center := Vector2(300, 237)
	check(menu.hit_test(Vector2i(save_center)).is_empty() and menu.get_paint_rows()[4].frame == 4
		and menu.get_paint_rows()[8].frame == 4, "foreign Save and Exit are visually disabled")
	_mouse(Vector2(300, 365), MOUSE_BUTTON_LEFT)
	_mouse(Vector2(300, 365), MOUSE_BUTTON_LEFT, false)
	check(menu.is_ready() and p.app_state == p.AppState.MAP_SELECT, "foreign Exit denies even with usable art")
	_mouse(save_center, MOUSE_BUTTON_LEFT)
	_mouse(save_center, MOUSE_BUTTON_LEFT, false)
	check(menu.is_ready() and p.app_state == p.AppState.MAP_SELECT, "disabled Save cannot dispatch")
	_mouse(Vector2(300, 301), MOUSE_BUTTON_LEFT)
	check(menu.is_ready() and p.app_state == p.AppState.MAP_SELECT, "foreign Config waits for release")
	_mouse(Vector2(300, 301), MOUSE_BUTTON_LEFT, false)
	_menu_ticks()
	check(p.app_state == p.AppState.CONFIG_MENU and p.sys_return_state == p.AppState.MAP_SELECT, "foreign opens Config")
	_escape()
	check(p.app_state == p.AppState.MAP_SELECT and p.engine.vm == vm and vm.pc == pc, "Config cancel keeps original MAP")
	_escape()
	_menu_ticks()
	_mouse(Vector2(300, 269), MOUSE_BUTTON_LEFT)
	check(menu.is_ready() and p.app_state == p.AppState.MAP_SELECT, "foreign Load waits for release")
	_mouse(Vector2(300, 269), MOUSE_BUTTON_LEFT, false)
	_menu_ticks()
	check(p.app_state == p.AppState.LOAD_MENU and p.save_selected_slot == -1, "foreign opens unselected Load")
	_mouse(Vector2(340, 340), MOUSE_BUTTON_LEFT)
	_escape()
	_mouse(pin, MOUSE_BUTTON_LEFT, false)
	check(p.app_state == p.AppState.MAP_SELECT and p.engine.vm.get_instance_id() == identity
		and p._map_owner_id == 0 and p._map_menu_owner_id == identity and vm.waiting_map and vm.pc == pc and vm.stack == [37]
		and vm.ret_reg == 73 and vm.map_enabled == mask and vm.event_log.is_empty(),
		"foreign modal cancel and stale release cannot advance or grant writer authority")
	check(p.save_slot(0) == ERR_UNAVAILABLE and p.save_slot(3) == ERR_UNAVAILABLE
		and p.saves.read_bytes("SR00.sav") == original and p.saves.list_files() == entry_files,
		"foreign source and slot directory remain byte-for-byte unchanged")
