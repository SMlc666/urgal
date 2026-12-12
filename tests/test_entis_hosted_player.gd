extends SceneTree

## Synthetic Cotopha container, not an injected vm.image. Exercise the actual
## launcher, file loader, prologues, main entry, cooperative wait and teardown.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _u32(value: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(4)
	data.encode_u32(0, value)
	return data


func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


func _section(key: String, contents: PackedByteArray) -> PackedByteArray:
	var tag := key.to_ascii_buffer()
	tag.resize(8)
	return tag + _u32(contents.size()) + _u32(0) + contents


func _write_fixture(path: String) -> void:
	var enter := PackedByteArray([4]) + _name("main") + _u32(0)
	var push := PackedByteArray([2, 0, 4])
	var sleep := PackedByteArray([8, 5]) + _u32(1) + _name("Sleep")
	var code := enter + push + _u32(73) + push + _u32(60000) + sleep + PackedByteArray([9, 1])
	# A two-op prologue must not be counted as entry execution.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(1) + _u32(0) + _name("main")
	code.append_array(push + _u32(7) + PackedByteArray([9, 0]))
	var body := _section("image", code) + _section("function", functions)
	var header := "456e7469731a0000".hex_decode() + _u32(0xffffffff) + _u32(0)
	header.append_array("Cotopha Image file".to_ascii_buffer())
	header.resize(56)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(header + _u32(body.size()) + _u32(0) + body)
	file.close()


func _run() -> void:
	var game := OS.get_cache_dir().path_join("entis-frame-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(1)
		return
	var path := system.path_join("yosuga.csx")
	_write_fixture(path)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	var result := launcher.boot_game_dir(game)
	if not result.get("ok", false) or result.get("engine_id") != "entis_gls":
		push_error("Entis launch failed: %s" % result)
		quit(1)
		return
	var engine := launcher.active_engine as UrgalEntisGlsEngine
	var player: Variant = engine.get_player()
	if player == null:
		push_error("Detection is not execution: no hosted player")
		quit(1)
		return
	_check(launcher.active_player == player and player.get_parent() == launcher, "Launcher must host exactly one player")
	_check(engine.attach_player(launcher) == ERR_ALREADY_IN_USE, "Reject a second VM")
	var initial := engine.get_runtime_status()
	_check(player.vm != null and player.vm.executed_instructions == 2, "Expected two real prologue operations")
	if FileAccess.file_exists("res://engines/entis_gls/generated/tools/yzk_codec.gdextension"):
		_check(initial.has_yzk_codec and ClassDB.class_has_method("YzkCodec", "decode_eri"), "Missing real Entis codec")
	_check(initial.player_attached and not initial.running and initial.vm_executed == 0, "Attachment alone cannot count as execution")
	for i in 5:
		await process_frame
		if engine.get_runtime_status().running:
			break
	var status := engine.get_runtime_status()
	_check(status.running and status.vm_executed == 4, "The scheduler must enter main and reach Sleep: %s" % status)
	if player.vm != null:
		_check(player.host == player.vm.host and player.csx_script_path == path, "Wrong VM host or file")
		_check(player.vm.ip == 51 and player.vm.eval_stack == [73, 0] and player.vm.cooperative_yield_requested, "Missing authored wait")
		_check(player.host.save_dir == launcher.save_sandbox.get_game_dir(), "Save directory must be isolated")
		await process_frame
		_check(player.vm.executed_instructions == 6 and player.vm.ip == 51, "Sleeping VM must not advance")
	var bad := FileAccess.open(path, FileAccess.WRITE)
	bad.store_string("not a Cotopha file")
	bad.close()
	var rejected := launcher.boot_game_dir(game)
	_check(not rejected.ok and launcher.active_player == player, "Bad CSX must not replace a running game")
	DirAccess.remove_absolute(path)
	var missing := launcher.boot_game_dir(game)
	_check(not missing.ok and launcher.active_player == player, "Failed replacement must retain the current player")
	launcher.stop_game()
	_check(not engine.is_booted and engine.get_player() == null and player.runtime_shutdown, "Detached VM must terminate")
	launcher.free()
	DirAccess.remove_absolute(system)
	DirAccess.remove_absolute(game)
	if failures == 0:
		print("PASS entis_hosted_player: main, 4 instructions, PC 51, Sleep and teardown")
	quit(1 if failures else 0)
