extends SceneTree
## Optional exact authored-data port route. Do not run as asset-free CI.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")

var p: KogadoHyMainPlayer
var source_rows: Array[PackedByteArray] = []
var texts := {}
var timers := {}
var valid := true

func _initialize() -> void:
	call_deferred("_run")

func _finish(code: int) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.2).timeout
	p.free()
	quit(code)

func _on_text(_speaker: String, _translated: String) -> void:
	var vm := p.engine.vm
	var pc := vm.pc
	if pc < 8 or vm.code.decode_u16(pc - 2) != 0x40 or vm.code.decode_u16(pc - 8) != 1:
		valid = false
		return
	var id := vm.code.decode_s32(pc - 6)
	if id < 1 or id >= source_rows.size() or texts.has(pc) or vm.text_speed not in [60,200]:
		valid = false
		return
	# Independent corpus oracle: each charged A01 operand here consists
	# wholly of wide CP932 cells, no inline separators or dynamic syntax.
	var raw := source_rows[id]
	if raw.size() % 2 != 0:
		valid = false
		return
	for i in range(0,raw.size(),2):
		var b := raw[i]
		if not ((b >= 0x81 and b <= 0x9f) or (b >= 0xe0 and b <= 0xfc)):
			valid = false
			return
	var instant := raw.size() >= 2 and raw[0] == 0x81 and raw[1] == 0x79
	texts[pc] = Vector3i(raw.size() >> 1,vm.text_speed,int(instant))

func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty() or FileAccess.get_sha256(game.path_join("Script.pak")) != Isolation.A01_SCRIPT_PAK:
		quit(2)
		return
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root,p) or p.boot_game(game) != OK:
		quit(2)
		return
	p.set_process(false)
	var raw := p.vfs.read_bytes("Script/scr0001")
	if HySaveFormat.slot_digest(raw).hex_encode() != Isolation.A01_IMAGE:
		await _finish(2)
		return
	var pos := raw.decode_u32(40)
	var limit := pos + raw.decode_u32(44)
	source_rows.append(PackedByteArray())
	for _i in range(raw.decode_u32(48)):
		if pos+2 > limit or pos+2 > raw.size():
			await _finish(2)
			return
		var size := raw.decode_u16(pos)
		if size < 3 or pos+size > limit or raw[pos+size-1] != 0:
			await _finish(2)
			return
		var text := raw.slice(pos+2,pos+size)
		source_rows.append(text.slice(0,text.find(0)))
		pos += size
	var scene := p.engine.scene_table.resolve("a01")
	if (scene.month != 11 or scene.day != 27 or scene.hour != 18 or scene.minute != 0
			or scene.calendar_limit != Vector4i.ZERO or not p.surface_renderer._avg_panels().authored):
		await _finish(2)
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640,480)
	p.framebuffer.position = Vector2.ZERO
	p.engine.vm.dialogue_emitted.connect(_on_text)
	await process_frame
	var reached: Vector2i = await Isolation.advance_a01_room_wait(p, _observe_timer)
	if reached.x < 0:
		printerr("Authored calendar target not reached by ordinary inputs")
		await _finish(1)
		return
	var v := p.engine.vm
	var units := {60:0,200:0}
	var timer_ms := 0
	for value in texts.values():
		if not value.z:
			units[value.y] += value.x
	for value in timers.values():
		timer_ms += value
	var independent_ms: int = units[60]*500 + units[200]*150 + timer_ms
	var hud := p.build_avg_render_state()
	var ok: bool = (units == {60:560,200:515} and timer_ms == 17500
		and independent_ms == 374750 and v.calendar_remainder_ms == 14750
		and v.date_month == 11 and v.date_day == 27 and v.time_hour == 18 and v.time_minute == 6
		and hud.time_minute == 6 and reached.x == 38 and v.active_bg == 1260
		and v.active_chars == [-1,90,-1])
	print("AUTHORED_CALENDAR pc=",v.pc," hour=",v.time_hour," minute=",v.time_minute,
		" remainder_ms=",v.calendar_remainder_ms," units=",units," timer_ms=",timer_ms,
		" confirms=",reached.x," deliveries=",reached.y)
	await _finish(0 if ok else 1)

func _observe_timer(v: SR01ScriptVM) -> bool:
	if not valid:
		return false
	if v.pause_phase == v.Pause.TIMER and not timers.has(v.pc):
		if v.pc < 8 or v.code.decode_u16(v.pc-2) != 0x48 or v.code.decode_u16(v.pc-8) != 1:
			return false
		timers[v.pc] = v.code.decode_s32(v.pc-6)
	return true
