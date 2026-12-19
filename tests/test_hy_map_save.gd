extends SceneTree
## Port-owned MAP checkpoint. Native import cases are in test_hy_map_resume.
const Fixture := preload("res://tests/test_hy_map_resume.gd")

class Player extends KogadoHyMainPlayer:
	var failing_writer := preload("res://tests/failing_save_sandbox.gd").new()

	func _init() -> void:
		saves = failing_writer


var errors := 0
var game := "hy_port_map_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]


func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		errors += 1


func player() -> Player:
	var p := Player.new()
	var src := Fixture.Source.new()
	src.has_pin = true
	p.vfs.mount_provider("Script", src)
	p.vfs.mount_provider("SR", src)
	p.saves.configure(game, "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	p.framebuffer = UrgalFramebuffer.new()
	p.framebuffer.configure(640, 480)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p.extra_ui_renderer.bind_forms(preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form)
	p._connect_vm_signals()
	return p


func dispose(p: Player) -> void:
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()


func _initialize() -> void:
	var p := player()
	var vm := p.engine.vm
	check(vm.load_script(p.vfs.read_bytes("Script/scr0001")), "synthetic image")
	vm.active_bg = 42
	vm.pending_bg = 55
	vm.active_chars.assign([1, 2, 3])
	vm.pending_chars.assign([4, 5, 6])
	vm.place_id = 4
	vm.flags[2] = 17
	vm.vars[110] = -76
	vm.str_vars[3] = "test"
	vm.message_buffer = "paused"
	vm.ret_reg = 73
	vm.stack.assign([37])
	vm.map_enabled[9] = true
	vm.map_enabled[15] = true
	vm.date_month = 11
	vm.date_day = 28
	vm.time_hour = 18
	vm.time_minute = 15
	vm.run_steps(1, false, false)
	var pt := Vector2i(539, 117)
	p.handle_logical_move(pt)
	p._process(1.0 / 30)
	p._process(1.5 / 30)
	check(vm.waiting_map and vm.pc == 16 and p._map_preview.x == -144, "real MAP dispatch and partial preview")
	check(p.save_slot(-1) != OK and p.save_slot(100) != OK and not p.saves.has_file("SR00.sav") and not p.saves.has_file("SR99.sav"), "invalid index never clamps to 0 or 99")
	p._map_button(pt, true)
	check(p.save_slot(2) != OK, "no pointer capture checkpoint")
	p._map_button(Vector2i.ZERO, false)
	p.handle_logical_move(pt)
	vm.pc = 34
	check(p.save_slot(2) != OK, "not a post-MAP boundary")
	vm.pc = 16
	vm.script_checksum += 1
	check(p.save_slot(2) != OK, "mismatched script")
	vm.script_checksum -= 1
	var saved := p.save_slot(2) == OK
	check(saved, "save stable port-owned map")
	if saved:
		probe(p)
	for name in DirAccess.get_files_at(ProjectSettings.globalize_path(p.saves.get_game_dir())):
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	dispose(p)
	quit(1 if errors else 0)


func probe(p: Player) -> void:
	var file := "SR02.sav"
	var slot := p.saves.read_bytes(file)
	var checkpoint := HySaveFormat.unpack_checkpoint(slot)
	var raw: PackedByteArray = checkpoint.native_slot
	var original: PackedByteArray = checkpoint.state
	var bytes: PackedByteArray = p.engine.codec.call("range_decode", raw.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	check(bytes[0] == 3 and bytes[0xdb1] == 1 and bytes.decode_s32(0xdac) == 16
		and bytes.decode_s32(0x13b8) == 4 and bytes.decode_s32(0x950) == 1
		and bytes[0xe870] == 0 and bytes[0xe879] == 1 and bytes[0xe87f] == 1, "kind, pending, PC, place, day period and raw mask")
	p.refresh_save_slots_meta()
	var meta := p.save_slots_meta[2]
	check(meta.exists and meta.month == 11 and meta.day == 28 and meta.hour == 18 and meta.minute == 15 and meta.script_id == 1, "slot metadata")
	p.engine.vm.ret_reg = 81
	p.failing_writer.fail_suffix = ".sav"
	check(p.save_slot(2) != OK and p.saves.read_bytes(file) == slot
		and DirAccess.get_files_at(ProjectSettings.globalize_path(p.saves.get_game_dir())).size() == 1, "failed write preserves single checkpoint")
	p.failing_writer.fail_suffix = ""
	var q := player()
	var prior := q.engine.vm
	for pair in [["version", 1], ["kind", 2], ["digest", PackedByteArray()], ["hover", 8], ["tick", NAN],
			["unset_bg", true], ["version", 2.0], ["str_vars", {0: 7}], ["place_id", 2], ["waiting_click", true], ["map_enabled", [false]], ["preview_visible", 1]]:
		var invalid: Dictionary = bytes_to_var(original)
		invalid[pair[0]] = pair[1]
		check(q.saves.write_bytes_atomic(file, HySaveFormat.pack_checkpoint(raw, var_to_bytes(invalid))) == OK and not q.load_slot(2)
			and q.engine.vm == prior and q.app_state == q.AppState.TITLE, "reject invalid embedded state %s transactionally" % pair[0])
	var loaded := q.saves.write_bytes_atomic(file, slot) == OK and q.load_slot(2)
	check(loaded, "fresh player loads map checkpoint")
	if loaded:
		var vm := q.engine.vm
		check(q.map_hovered_place == 9 and q._map_pressed == -1 and q._map_preview.visible and q._map_preview.tag == 9
			and q._map_preview.x == -144 and is_equal_approx(q._map_tick_accum, 0.5), "restore preview and fractional tick but never capture")
		q._process(0.5 / 30)
		check(q._map_preview.x == -112, "continue next preview tick")
		check(vm.pc == 16 and vm.event_log.is_empty() and vm.ret_reg == 73 and vm.stack == [37] and vm.waiting_map
			and vm.flags[2] == 17 and vm.vars[110] == -76 and vm.str_vars[3] == "test" and vm.message_buffer == "paused", "native and port state without replay")
		check(vm.active_bg == 42 and vm.pending_bg == 55 and vm.active_chars == [1, 2, 3] and vm.pending_chars == [4, 5, 6], "caller layers remain independent")
		q.failing_writer.fail_suffix = ".sav"
		check(q.save_slot(2) != OK and q.saves.read_bytes(file) == slot, "failed refresh with identical raw bytes preserves checkpoint")
		q.failing_writer.fail_suffix = ""
		check(q.save_slot(2) == OK and HySaveFormat.unpack_checkpoint(q.saves.read_bytes(file)).native_slot == raw and q.saves.read_bytes(file) != slot, "same native bytes refresh presentation atomically")
		check(q.handle_logical_click(Vector2i(539, 117)) == "map_place_9" and vm.stack == [37, 9, 4]
			and not vm.submit_map_choice(9), "caller consumes exactly one raw answer")
	# Recreate the legacy v2 pair. It carries ownership and the fractional
	# preview tick, unlike a bare native MAP (which remains read-only).
	var legacy := "SR05.sav"
	var side := q._companion_name(legacy, raw)
	check(q.saves.write_bytes_atomic(legacy, raw) == OK and q.saves.write_bytes_atomic(side, original) == OK
		and q.load_slot(5) and q._map_preview.x == -144 and is_equal_approx(q._map_tick_accum, 0.5)
		and q.saves.read_bytes(legacy) == raw and q.saves.read_bytes(side) == original, "legacy MAP read without migration")
	check(q.save_slot(5) == OK and not q.saves.has_file(side) and q.load_slot(5)
		and q._map_preview.x == -144 and is_equal_approx(q._map_tick_accum, 0.5), "legacy MAP becomes a portable checkpoint on save")
	p.open_map_select()
	check(p.save_slot(4) == ERR_UNAVAILABLE, "manually reopening a panel cannot authorize a checkpoint")
	p.engine.vm.reset_execution()
	p.engine.vm.map_enabled[15] = true
	p.engine.vm.run_steps(1, false, false)
	check(p.save_slot(4) == OK and q.load_slot(4) and q.engine.vm.map_enabled[15]
		and not q.engine.vm.map_enabled[0] and q.engine.vm.effective_map_mask() == 1,
		"reserve-only port checkpoint preserves raw flags and fallback")
	check(q.saves.write_bytes_atomic("SR03.sav", raw) == OK and q.load_slot(3)
		and q.engine.vm.waiting_map and q.map_hovered_place == -1 and q.save_slot(3) == ERR_UNAVAILABLE, "bare native import remains read-only")
	dispose(q)
