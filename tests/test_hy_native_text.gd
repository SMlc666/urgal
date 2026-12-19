extends SceneTree
## Fabricated SR10 records, no game resources or user profile.
class Player extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass


class Source extends "res://tests/test_hy_map_resume.gd".Source:
	func read_entry(path: String) -> PackedByteArray:
		# Keep the native slot's PC28 at a real EMIT boundary. The first
		# WAIT still gives fresh games a non-dialogue entry checkpoint.
		var raw := super.read_entry(path).slice(0, 52 + 28)
		raw.encode_u16(66, 0x49)
		raw.append_array(PackedByteArray([0x40, 0, 0x49, 0]))
		var end := raw.size()
		var text := ("new\n" + "a".repeat(70)).to_ascii_buffer()
		text.append(0)
		raw.encode_u32(32, end - 52)
		raw.encode_u32(40, end)
		raw.encode_u32(44, text.size() + 2)
		raw.encode_u32(48, 1)
		raw.encode_u32(52, end - 52)
		raw.encode_u32(60, end - 66)
		raw.resize(end + 2)
		raw.encode_u16(end, text.size() + 2)
		raw.append_array(text)
		return raw


class FontProbe extends HyBitmapFont:
	var drawn := PackedStringArray()

	func draw_text_wrapped(_dst: UrgalSurface, text: String, _rect: Rect2i, _color: Color = Color.WHITE,
			_shadow: Color = Color.BLACK, _height: int = 23, _limit: int = -1) -> int:
		drawn.append(text)
		return text.length()


var p := Player.new()
var failures := 0
var expected := PackedStringArray(["old ", "あい", "", "row-3"])


func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1


func stamp(raw: PackedByteArray, offset: int, row: PackedByteArray) -> void:
	for i in range(row.size()):
		raw[offset + i] = row[i]


func load_raw(raw: PackedByteArray) -> bool:
	var blob := "SR10".to_ascii_buffer()
	blob.append_array(p.engine.codec.call("range_encode", raw))
	return p.saves.write_bytes_atomic("SR00.sav", blob) == OK and p.load_slot(0)


func companion() -> void:
	check(p.save_slot(1) == OK and p.load_slot(1) and p.engine.vm.native_history == expected
		and p.engine.vm.dialogue_log.is_empty(), "embedded state preserves imported rows")
	var slot := p.saves.read_bytes("SR01.sav")
	var parsed := HySaveFormat.parse_slot(p.engine.codec, slot, true)
	check(parsed.ok and parsed.native_text.message.is_empty() and parsed.native_text.history.is_empty(),
		"no native text export")
	# Reconstruct a legacy pair to test compatibility with and without history.
	var checkpoint := HySaveFormat.unpack_checkpoint(slot)
	var path := p._companion_name("SR01.sav", checkpoint.native_slot)
	check(p.saves.write_bytes_atomic("SR01.sav", checkpoint.native_slot) == OK, "legacy native slot")
	var data: Dictionary = bytes_to_var(checkpoint.state)
	var before := p.engine.vm
	var many := PackedStringArray()
	many.resize(1001)
	for invalid in [["bad type"], many, PackedStringArray(["x".repeat(53)]), PackedStringArray(["😀".repeat(40)])]:
		data.native_history = invalid
		check(p.saves.write_bytes_atomic(path, var_to_bytes(data)) == OK and not p.load_slot(1)
			and p.engine.vm == before and before.native_history == expected, "invalid prefix rejected atomically")
	data.erase("native_history")
	for invalid in [{"session_history": ["untyped"]}, {"session_history": many},
			{"dialogue_offset": -1}, {"dialogue_offset": "0"}, {"dialogue_offset": 0x80000000}]:
		check(p.saves.write_bytes_atomic(path, var_to_bytes(data.merged(invalid))) == OK and not p.load_slot(1)
			and p.engine.vm == before, "invalid carried history rejected atomically")
	check(p.saves.write_bytes_atomic(path, var_to_bytes(data)) == OK and p.load_slot(1)
		and p.engine.vm.native_history.is_empty() and p.engine.vm.message_buffer == "あい\n\nrow-3",
		"old companion without prefix remains authoritative")


func _initialize() -> void:
	var temp := DirAccess.create_temp("hy-native-text")
	var src := Source.new()
	p.vfs.mount_provider("Script", src)
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.saves.configure("hy-test", temp.get_current_dir())
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	var slot := HySaveFormat.build_slot(p.engine.codec, 11, 1, 10, 0, 100, 1, 28, {72: 1},
		{"script_checksum": 0x13579bdf, "message_visible": true})
	var raw: PackedByteArray = p.engine.codec.call("range_decode", slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	check(load_raw(raw) and p.engine.vm.message_buffer.is_empty() and p._backlog_count() == 0, "initial empty cursors")
	var ja := PackedByteArray([0x82, 0xA0, 0x82, 0xA2])
	raw[0x13EC] = 65 # pending reveal, not displayed
	raw.encode_s32(0x14EC, 58)
	raw[0x14F0] = 1 # read marker, not a row
	raw.encode_s32(0x1844, 2)
	stamp(raw, 0x14F1, ja)
	stamp(raw, 0x14F1 + 2 * 53, "row-3".to_ascii_buffer())
	raw.encode_s32(0xE754, 998)
	raw.encode_s32(0xE758, 1)
	stamp(raw, 0x184C + 998 * 53, "old ".to_ascii_buffer())
	stamp(raw, 0x184C + 999 * 53, ja)
	stamp(raw, 0x184C + 53, "row-3".to_ascii_buffer())
	raw[0x184C + 2 * 53] = 0x82 # dormant malformed row
	var loaded := load_raw(raw)
	var vm := p.engine.vm
	check(loaded and vm.message_buffer == "あい\n\nrow-3" and p.avg_visible_chars == 9.0
		and vm.native_history == expected and p._backlog_count() == 4, "active rows and wrapped CP932 history")
	check(vm.pc == 28 and vm.waiting_click and vm.flags[72] == 1 and vm.pending_voice_id == -1
		and vm.dialogue_log.is_empty() and vm.event_log.is_empty(), "click, flags, no replay or fake voice")
	for pair in [[0x1844, -1], [0x1844, 16], [0xE754, -1], [0xE754, 1000], [0xE758, -1], [0xE758, 1000]]:
		var bad := raw.duplicate()
		bad.encode_s32(pair[0], pair[1])
		check(not load_raw(bad) and p.engine.vm == vm, "invalid cursor %x=%d" % pair)
	for start in [0x14F1, 0x184C]:
		for bytes in [PackedByteArray([0x82, 0]), "x".repeat(53).to_ascii_buffer()]:
			var bad := raw.duplicate()
			stamp(bad, start, bytes)
			check(not load_raw(bad) and p.engine.vm == vm, "malformed referenced CP932 row %x" % start)
	if loaded:
		companion()
		var probe := FontProbe.new()
		p.framebuffer = UrgalFramebuffer.new()
		p.surface_renderer.configure(p.vfs, p.framebuffer)
		p.surface_renderer.font = probe
		p.system_ui_renderer.configure(p.surface_renderer)
		p.system_ui_renderer.set_subwin_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").subwin())
		var log_rows: Array[Dictionary] = [{"speaker": "X", "text": "new"}]
		check(p.system_ui_renderer.render_backlog(log_rows, 1, 4, vm.native_history)
			and probe.drawn == PackedStringArray(["あい", "", "row-3", "【X】new"]), "render prefix before live dialogue")
		p.framebuffer.free()
		p.framebuffer = null
	raw[0x13E1] = 0
	raw.encode_s32(0x1844, 15)
	raw.encode_s32(0xE758, 997)
	stamp(raw, 0x184C + 2 * 53, "x".repeat(52).to_ascii_buffer())
	check(load_raw(raw) and not p.engine.vm.message_visible and p.engine.vm.message_buffer.count("\n") == 15
		and p._backlog_count() == 1000 and p.engine.vm.native_history[4].length() == 52, "hidden, maximum cursors and width")
	var recovered := p.engine.vm.native_history.slice(1)
	vm = p.engine.vm
	vm.resume_click()
	vm.speaker = "X"
	vm.pending_voice_id = 89
	vm.stack.append(1)
	check(vm.pc == 28 and vm.step(), "append dialogue to full ring from the saved function")
	p.open_backlog()
	check(p.backlog_scroll == 992, "prefix and subsequent dialogue share scroll bounds")
	p._on_vm_scene("scr0001")
	check(p.engine.vm.native_history == recovered and p.engine.vm.dialogue_log.is_empty(),
		"authored scene transition preserves display-only history, not dialogue events")
	check(p._backlog_count() == 1000 and p.save_slot(2) == OK and p.load_slot(2)
		and p._backlog_count() == 1000, "one shared bounded ring survives portable checkpoint")
	check(p.engine.vm.session_history == PackedStringArray(["【X】new " + "a".repeat(70)])
		and p.engine.vm.pending_voice_id == -1, "formatted long line without replaying voice")
	p._on_vm_scene("scr0001")
	check(p._backlog_count() == 1000 and p.engine.vm.session_history.size() == 1,
		"another scene without dialogue does not duplicate history")
	check(p.start_new_game("scr0001") and p._backlog_count() == 0,
		"fresh game clears imported history")
	vm = p.engine.vm
	for i in 1003:
		vm.dialogue_log.append({"text": str(i)})
	vm.trim_backlog()
	check(p.save_slot(3) == OK and p.load_slot(3) and p.engine.vm.dialogue_offset == 3
		and p.engine.vm.dialogue_log.size() == 1000 and p.engine.vm.dialogue_log.front().text == "3",
		"evicted event count survives a long single-script checkpoint")
	p.engine.vm.reset_execution()
	check(p._backlog_count() == 0, "reset clears display history")
	p.audio_mgr.free()
	p.free()
	quit(1 if failures else 0)
