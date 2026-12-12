extends SceneTree
## Verify native placement and gain-source selection, not speaker-level equivalence.

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func dispatch(vm: SR01ScriptVM, op: int, args: Array) -> void:
	vm.stack.assign([777])
	for arg in args:
		vm.stack.append(int(arg))
	vm.code = PackedByteArray([op, 0])
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack == [777], "stack mismatch for %02x" % op)

class MixerSpy extends HyAudioManager:
	var calls := []
	func play_voice_id(id: int, _dir: String, _sid: int = 1, _profile: HyTitleProfile = null, pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
		voice_placement = SourcePlacement.new(pair)
		placement_changed.emit()
		calls.append(["voice", id, pair])
		return null

	func play_se_id(id: int, _loop: bool = false, pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
		se_placement = SourcePlacement.new(pair)
		placement_changed.emit()
		calls.append(["se", id, pair])
		return null

	func play_env_id(id: int, _loop: bool = true, pair: Vector2i = Vector2i.ZERO, _fade_in: bool = false) -> AudioStreamWAV:
		env_placement = SourcePlacement.new(pair)
		placement_changed.emit()
		calls.append(["env", id, pair])
		return null


func _run() -> void:
	for test in [
		[Vector2i.ZERO, Vector3.ZERO],
		[Vector2i(1, -7), Vector3(0.12, 0, -0.12)],
		[Vector2i(-11, 12), Vector3(-0.12, 0, 0.12)],
		[Vector2i(0, 100), Vector3(0, 0, 1)],
		[Vector2i(-123, 0), Vector3(-1.23, 0, 0)],
	]:
		var placement := HyAudioManager.SourcePlacement.new(test[0])
		check(placement.native_position.is_equal_approx(test[1]) and placement.raw == test[0], "native X/Z mapping")
		check(placement.spatial == (test[0] != Vector2i.ZERO) and placement.rear == (test[0].y > 0), "buffer and gain selection")
	var p := KogadoHyMainPlayer.new()
	p.audio_mgr.free()
	var mixer := MixerSpy.new()
	p.audio_mgr = mixer
	p._ensure_initialized()
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	p._connect_vm_signals()
	p.config_state.voice_vol = 80
	p.config_state.se_vol = 60
	p.config_state.rear_vol = 20
	vm.voice_volume_pct = 50
	p.apply_config()
	for row in [[0x4d, 0x4b, "voice"], [0x57, 0x54, "se"], [0x5b, 0x8e, "env"]]:
		dispatch(vm, row[0], [0, 100])
		dispatch(vm, row[1], [17])
		p.apply_config()
		var channel: AudioStreamPlayer = mixer.get(row[2] + "_player")
		check(is_equal_approx(channel.volume_db, -32.0) if row[2] == "env" else is_equal_approx(channel.volume_linear, 0.1 if row[2] == "voice" else 0.2), "rear master and script gain")
		dispatch(vm, row[1], [17])
		check(mixer.calls == [[row[2], 17, Vector2i(0, 100)], [row[2], 17, Vector2i.ZERO]], "same ID must not retain position")
		check(is_equal_approx(channel.volume_db, -16.0) if row[2] == "env" else is_equal_approx(channel.volume_linear, 0.4 if row[2] == "voice" else 0.6), "ordinary master restored")
		mixer.calls.clear()
	p._on_vm_audio("SE_ONCE", [1, 0])
	p._on_vm_audio("VOICE_PLAY", [1001])
	p._on_vm_audio("ENV_PLAY", [2, 1])
	check(mixer.calls == [["se", 1, Vector2i.ZERO], ["voice", 1001, Vector2i.ZERO], ["env", 2, Vector2i.ZERO]], "legacy calls without typed coordinates remain 2D")
	p.free()
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("SR01 placements: failures=", failures)
	quit(1 if failures else 0)


func _real(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "isolated profile")
		return
	p.set_process(false)
	if not p.engine.is_booted and p.boot_game(dir) != OK:
		check(false, "cannot boot original")
		p.free()
		return
	var vm := p.engine.vm
	var mixer := p.audio_mgr
	for site in [[4, 0x3a2, 4006, Vector2i(0, -100)], [45, 0x2a4, 30, Vector2i(0, -100)], [46, 0x11ea, 46024, Vector2i(-100, -100)], [87, 0x1a4, 87001, Vector2i(100, -100)], [87, 0x2f2, 87005, Vector2i(0, 100)]]:
		var se: bool = site[0] == 45
		var pc := int(site[1])
		if not vm.load_script(p.vfs.read_bytes("Script/scr%04d" % site[0])) or vm.code.decode_u16(pc) != (0x57 if se else 0x4D):
			check(false, "unexpected original script revision")
			break
		vm.pc = pc - 12
		for i in range(5 if se else 6):
			check(vm.step(), "original position sequence")
		var pos := mixer.se_placement if se else mixer.voice_placement
		check(pos.raw == site[3] and (mixer.last_se_id if se else mixer.last_voice_id) == site[2], "original placement for %d" % site[2])
		print("placement: ", site[2], " => ", pos.native_position)
		await create_timer(0.08).timeout
	mixer.stop_all()
	p.free()
	await create_timer(0.15).timeout
