extends SceneTree
## Opt-in real-resource port behavior; not native keyboard or display timing.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const DT := 1.0 / 30.0

var p: KogadoHyMainPlayer
var vm: SR01ScriptVM
var events: Array[Array] = []
var a01: String


func _initialize() -> void:
	call_deferred("_run")


func _end(failure: String) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.2).timeout
	p.free()
	if failure.is_empty():
		print("HY_A01_AUTHORED_SKIP=ctrl_release_and_unread")
	else:
		printerr("HY_A01_AUTHORED_SKIP_FAIL=", failure)
	quit(0 if failure.is_empty() else 1)


func _read(operand: int) -> bool:
	# Independent encoding of SHA256 + little-endian (script 1, raw operand).
	return p.system_data.authored_reads.has_key(a01 + ("%02x%02x0100" % [operand & 0xff, operand >> 8]))


func _text(_speaker: String, _line: String) -> void:
	if vm.pc < 8 or vm.code.decode_u16(vm.pc - 8) != 1 or vm.code.decode_u16(vm.pc - 2) != 0x40:
		events.append([])
		return
	var raw := vm.code.decode_s32(vm.pc - 6)
	events.append([vm.pc, raw, vm.authored_text_was_read, _read(raw), p.avg_skip_mode,
		p._forms.ctrl_skip_held(), int(p.avg_visible_chars), vm.message_buffer.length()])


func _settled(pc: int) -> bool:
	return vm.pc == pc and vm.waiting_click and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE


func _room() -> bool:
	await process_frame
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	var reached: Vector2i = await Isolation.advance_a01_room_wait(p)
	vm = p.engine.vm
	if reached.x != 38 or not _settled(1162) or not vm.message_visible or vm.novel_mode \
			or p.avg_skip_mode or p.avg_auto_mode or vm.active_bg != 1260 or vm.current_scene_alias != "a01" \
			or vm.date_month != 11 or vm.date_day != 27 or vm.time_hour != 18 or vm.time_minute != 6:
		return false
	events.clear()
	if not vm.dialogue_emitted.is_connected(_text):
		vm.dialogue_emitted.connect(_text)
	return true


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty() \
			or FileAccess.get_sha256(game.path_join("Script.pak")) != Isolation.A01_SCRIPT_PAK:
		quit(2)
		return
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK:
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	a01 = HySaveFormat.slot_digest(p.vfs.read_bytes("Script/scr0001")).hex_encode()
	if a01 != Isolation.A01_IMAGE or not p.surface_renderer._avg_panels().authored or not await _room():
		await _end("fresh_room")
		return
	var skip := Vector2(p.surface_renderer.subwin_rect("MesSkip").get_center())
	Isolation.authored_click(p, skip)
	if not p.avg_skip_mode or not _settled(1162):
		await _end("fresh_toggle")
		return
	for i in 12:
		p._process(DT)
		if not events.is_empty():
			break
	if events != [[1172, 63, false, false, false, false, 0, 25]] or not vm.revealing_text:
		await _end("first_unread")
		return
	for i in 4:
		p._process(DT)
	if events.size() != 1 or not vm.revealing_text or _read(63) or p.avg_skip_mode:
		await _end("partial_is_unread")
		return

	Isolation.authored_key(p, KEY_CTRL, true)
	for i in 16:
		p._process(DT)
		if _settled(1184):
			break
	if not _settled(1184) or not _read(63) or not _read(64) or _read(65) \
			or events.size() != 2 or events[1] != [1182, 64, false, false, false, true, 26, 39]:
		await _end("held_skips_without_toggle")
		return
	p._process(DT) # Partly charge the next wait before releasing Ctrl.
	if not _settled(1184) or p.avg_skip_accum <= 0 or p.avg_skip_accum >= p.SKIP_ADVANCE_DELAY:
		await _end("release_setup")
		return
	Isolation.authored_key(p, KEY_CTRL, false)
	if p._forms.ctrl_skip_held() or p.avg_skip_mode or not is_zero_approx(p.avg_skip_accum):
		await _end("release_timer")
		return
	for i in 30:
		p._process(DT)
	if not _settled(1184) or events.size() != 2:
		await _end("release_wait")
		return

	if p.flush_authored_reads() != OK or not p.saves.has_file("SRAuthoredRead-v1.dat") \
			or p.boot_game(game) != OK or not await _room():
		await _end("replay_room")
		return
	Isolation.authored_click(p, skip)
	if not p.avg_skip_mode:
		await _end("replay_toggle")
		return
	for i in 30:
		p._process(DT)
		if not p.avg_skip_mode:
			break
	var expected := [[1172, 63, true, true, true, false, 0, 25],
		[1182, 64, true, true, true, false, 26, 39], [1194, 65, false, false, false, false, 0, 25]]
	for i in 4:
		p._process(DT)
	if events != expected or not vm.revealing_text or _read(65) or p.avg_skip_mode:
		await _end("replay_first_unread")
		return
	await _end("")
