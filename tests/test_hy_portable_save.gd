extends SceneTree
## No game files. A fresh Godot process gets one numbered slot, not its writer's sandbox.
const Fixture := preload("res://tests/test_hy_vm_resume.gd")
const SLOT := "SR00.sav"
const CHILD_OK := "COLD_RESTORE_OK"
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func player(profile: String) -> KogadoHyMainPlayer:
	var p := Fixture.TestPlayer.new()
	var src := Fixture.Source.new()
	var fixture := Fixture.new()
	src.script_bytes = fixture.make_script()
	fixture.free()
	p.vfs.mount_provider("Script", src)
	p.saves.configure(profile, "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	return p


func dispose(p: KogadoHyMainPlayer) -> void:
	p.audio_mgr.free()
	p.free()


func files(saves: UrgalSaveSandbox) -> PackedStringArray:
	return DirAccess.get_files_at(ProjectSettings.globalize_path(saves.get_game_dir()))


func clean(saves: UrgalSaveSandbox) -> void:
	for name in files(saves):
		DirAccess.remove_absolute(saves.get_file_path(name))
	DirAccess.remove_absolute(saves.get_game_dir())


func verify_wait(p: KogadoHyMainPlayer) -> void:
	var vm := p.engine.vm
	check(vm.waiting_click and not vm.waiting_choice and vm.pc == 32, "nested wait, not first click")
	check(vm.call_stack == [22] and vm.stack == [37], "nested call and operand")
	check(vm.message_buffer == "portable" and p.avg_visible_chars == 3.25, "text and fractional reveal")
	check(vm.flags[5] == 19 and vm.vars[96] == -57 and vm.str_vars.get(3) == "abc", "non-SR10 fields")


func resume(p: KogadoHyMainPlayer) -> void:
	var vm := p.engine.vm
	vm.resume_click()
	vm.run_steps(2, false, false)
	check(vm.pc == 22 and vm.ret_reg == 37 and vm.stack.is_empty() and vm.call_stack.is_empty() \
		and not vm.halted, "pop then return, same as uninterrupted execution")


func cold_read(profile: String) -> void:
	var p := player(profile)
	check(files(p.saves) == PackedStringArray([SLOT]), "reader only sees one file")
	p.refresh_save_slots_meta()
	check(p.save_slots_meta[0].get("exists", false) and p.save_slots_meta[0].get("pc") == 32, "slot picker metadata")
	if p.load_slot(0):
		verify_wait(p)
		resume(p)
	else:
		check(false, "load in cold process")
	dispose(p)
	if failures == 0:
		print(CHILD_OK)


func cold_copy(p: KogadoHyMainPlayer, profile: String) -> void:
	var dest := UrgalSaveSandbox.new()
	dest.configure(profile, "user://regression")
	check(files(dest).is_empty(), "empty destination")
	check(DirAccess.copy_absolute(p.saves.get_file_path(SLOT), dest.get_file_path(SLOT)) == OK, "copy numbered slot alone")
	var output := []
	var status := OS.execute(OS.get_executable_path(), PackedStringArray([
		"--headless", "--audio-driver", "Dummy", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/test_hy_portable_save.gd", "--", "cold", profile,
	]), output, true)
	var log := "\n".join(output)
	check(status == 0 and CHILD_OK in log and not "SCRIPT ERROR:" in log, "cold process: " + log)
	clean(dest)


func digest(raw: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(raw)
	return ctx.finish()


func reject(p: KogadoHyMainPlayer, blob: PackedByteArray, label: String) -> void:
	var vm := p.engine.vm
	var generation := p.audio_mgr._async_generation
	check(p.saves.write_bytes_atomic(SLOT, blob) == OK, "install fixture: " + label)
	check(not p.load_slot(0) and p.engine.vm == vm and p.audio_mgr._async_generation == generation, label)
	verify_wait(p)


func legacy(p: KogadoHyMainPlayer, profile: String) -> void:
	# Frozen v1 companion schema, deliberately independent of the portable writer.
	var vm := p.engine.vm
	var native := HySaveFormat.build_slot(p.engine.codec, 11, 28, 10, 5, 0, 1, 32, {5: 19},
		{"script_checksum": vm.script_checksum, "stack": vm.stack, "frames": vm.call_frames})
	var side := SLOT + "." + digest(native).hex_encode() + ".urgal"
	var state := {
		"version": 1, "digest": digest(native), "selected": 0, "visible": 3.25,
		"numeric_flags": {5: 19}, "extra_vars": vm.vars.slice(64), "place_tick": -1,
		"unset_bg": true, "unset_pending_bg": true, "visibility_yield": false, "revealing_text": false,
		"waiting_click": true, "waiting_choice": false, "active_choices": PackedStringArray(),
		"wait_timer_ms": 0, "novel_mode": false, "speaker": "", "message_buffer": "portable",
		"pending_voice_id": -1, "dialogue_log": [], "str_vars": {3: "abc"}, "place_id": 0,
		"map_enabled": vm.map_enabled, "bgm_volume_pct": 100, "rain_level": 0,
	}
	var wrong := state.duplicate()
	wrong.digest = digest(native.slice(1))
	check(p.saves.write_bytes_atomic(side, var_to_bytes(wrong)) == OK, "install mismatched legacy companion")
	reject(p, native, "wrong digest never falls back to a bare click")
	var companion := var_to_bytes(state)
	check(p.saves.write_bytes_atomic(side, companion) == OK, "install legacy companion")
	check(p.load_slot(0), "read digest-bound v1")
	verify_wait(p)
	check(p.saves.read_bytes(SLOT) == native and p.saves.read_bytes(side) == companion, "no migration on read")
	check(p.save_slot(0) == OK, "explicit re-save migrates legacy pair")
	check(files(p.saves) == PackedStringArray([SLOT]), "migrated profile has one slot file")
	cold_copy(p, profile)
	var raw: PackedByteArray = p.engine.codec.call("range_decode", native.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	raw[0] = 4
	raw[0xDB1] = 1
	for result in [0, 59]:
		raw.encode_s32(0xE884, result)
		var rhythm := "SR10".to_ascii_buffer()
		rhythm.append_array(p.engine.codec.call("range_encode", raw))
		check(HySaveFormat.parse_slot(p.engine.codec, rhythm, true).get("resume_kind") == 4, "parseable kind 4")
		reject(p, rhythm, "ambiguous rhythm result %d" % result)
	check(p.saves.write_bytes_atomic(SLOT, native) == OK and p.load_slot(0), "bare native click still imports")
	check(p.engine.vm.waiting_click and p.engine.vm.pc == 32 and p.engine.vm.flags[5] == 1 \
		and p.engine.vm.message_buffer.is_empty(), "native click does not invent Urgal fields")


func check_native_truncation(codec: Object) -> void:
	var raw := HySaveFormat._build_default_snapshot()
	raw.append_array(HySaveFormat._build_default_snapshot())
	for kind in [HySaveFormat.ResumeKind.CLICK, HySaveFormat.ResumeKind.CHOICE,
			HySaveFormat.ResumeKind.MAP, HySaveFormat.ResumeKind.RHYTHM_RETURN]:
		raw[0] = kind
		raw[0xDB0] = 0
		var slot := "SR10".to_ascii_buffer()
		slot.append_array(codec.call("range_encode", raw))
		check(HySaveFormat.parse_slot(codec, slot, true).get("ok", false),
			"complete kind %d is accepted" % kind)
		check(not HySaveFormat.parse_slot(codec, slot.slice(0, slot.size() - 1)).get("ok", false),
			"uniform truncation rejection for kind %d" % kind)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "cold":
		cold_read(args[1])
		quit(1 if failures else 0)
		return
	var id := "hy_portable_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var p := player(id)
	check(p.start_new_game("scr0001"), "start nested script")
	var vm := p.engine.vm
	vm.resume_click()
	vm.run_steps(12, false, false)
	vm.flags[5] = 19
	vm.vars[96] = -57
	vm.str_vars[3] = "abc"
	vm.message_buffer = "portable"
	p.avg_visible_chars = 3.25
	verify_wait(p)
	check(p.save_slot(0) == OK, "save at nested wait")
	check(files(p.saves) == PackedStringArray([SLOT]), "writer publishes exactly one file")
	resume(p) # Establish the uninterrupted result against the same synthetic program.
	cold_copy(p, id + "_new")
	check(p.load_slot(0), "reload before corruption probes")
	verify_wait(p)
	var blob := p.saves.read_bytes(SLOT)
	if blob.size() > 32:
		reject(p, blob.slice(0, blob.size() - 1), "truncated portable slot")
		var changed := blob.duplicate()
		changed[changed.size() / 2] ^= 1
		reject(p, changed, "changed portable payload")
	else:
		check(false, "missing portable slot")
	clean(p.saves)
	p.saves.configure(id + "_old", "user://regression")
	legacy(p, id + "_migrated")
	check_native_truncation(p.engine.codec)
	clean(p.saves)
	dispose(p)
	if failures == 0:
		print("PASS hy_portable_save: cold resume and uniform native slot truncation rejection")
	quit(1 if failures else 0)
