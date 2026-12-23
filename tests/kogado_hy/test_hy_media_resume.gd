extends SceneTree
## SR01 event 2 (movie) and 3 (credits) are blocking AVG calls, not jumps.
const State := KogadoHyMainPlayer.AppState
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


class Probe extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

	func enter_title() -> void:
		app_state = AppState.TITLE


func _run() -> void:
	var raw := UrgalSurface.new(3, 1)
	raw.image.set_pixel(1, 0, Color8(128,128,128))
	raw.image.set_pixel(2, 0, Color.WHITE)
	var dst := UrgalSurface.new(3, 1, Color.BLUE)
	dst.blit_alpha(HyExtraUiRenderer.credit_mask(raw), Rect2i(0,0,3,1), Vector2i.ZERO)
	check(dst.image.get_pixel(0,0) == Color.BLUE and dst.image.get_pixel(2,0) == Color.WHITE
		and absf(dst.image.get_pixel(1,0).r - 0.5) < 0.01 and dst.image.get_pixel(1,0).b > 0.99
		and raw.image.get_pixel(0,0) == Color.BLACK, "coverage preserves stars and cached source")
	var p := Probe.new()
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	p._ensure_initialized()
	p._connect_vm_signals()
	p.app_state = State.AVG
	vm.code = PackedByteArray([0x79,0, 1,0,3,0,0,0, 0x7A,0, 0x7B,0])
	vm.stack.assign([42])
	p._step_vm_until_pause(1)
	check(vm.pc == 2 and p.app_state == State.OPENING and vm.stack == [42], "79 only starts SROP")
	check(not vm.step() and vm.run_steps(12, false, false) == 0 and vm.pc == 2, "movie blocks redispatch")
	if p.app_state == State.OPENING:
		p._process(p.opening_duration + 0.1)
	check(vm.pc == 10 and p.app_state == State.ENDING and p.ending_id == 3 and vm.stack == [42],
		"movie EOF reaches 7A; consumes only variant, no 7B")
	check(not vm.step() and vm.run_steps(12, false, false) == 0 and vm.run_steps() == 0 and vm.pc == 10, "credits block redispatch")
	if p.app_state == State.ENDING:
		p._process(280.0)
		check(p.app_state == State.ENDING and not vm.halted, "active roll cannot execute 7B")
		p._process(3.2)
	check(vm.pc == 12 and vm.halted and p.app_state == State.TITLE, "credits completion releases 7B")
	check(p.opening_stop == p.OpeningStop.LOGO_DEADLINE and p.opening_dispatch_owner_matched,
		"scripted logo timeout resumes existing owner but is not EOF")
	check(p.system_data.sys_global_flags.is_empty(), "media never awards an ending")
	vm.reset_execution()
	vm.code = PackedByteArray([0x7A, 0, 0x7B, 0])
	vm.stack.assign([4])
	check(vm.run_steps(10, false, false) == 1 and vm.halted and vm.pc == 2 and p.app_state == State.TITLE,
		"invalid variant must not alias a valid ending or continue")
	p.free()
	_generated_opening_causes()
	failures += await preload("res://tests/kogado_hy/hy_media_redraw_witness.gd").new().run(self)
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_real(game)
	print("SR01 media handoffs: failures=", failures)
	quit(1 if failures else 0)


class GeneratedMovieDecoder extends RefCounted:
	var frames_left := 1
	var invalid_rgba := false

	func decode_video_frame_rgba() -> PackedByteArray:
		if frames_left <= 0:
			return PackedByteArray()
		frames_left -= 1
		var rgba := PackedByteArray()
		rgba.resize(4 if invalid_rgba else 16)
		rgba.fill(0xf0)
		return rgba

	func get_width() -> int:
		return 2

	func get_height() -> int:
		return 2

	func decode_audio_pcm(_samples: int) -> PackedByteArray:
		return PackedByteArray()

	func close() -> void:
		pass


func _generated_opening_causes() -> void:
	for scenario in ["untagged_end", "frame_rejected", "host_deadline", "changed_route"]:
		var p := Probe.new()
		var vm := SR01ScriptVM.new()
		p.engine.vm = vm
		p._ensure_initialized()
		p._connect_vm_signals()
		p.app_state = State.AVG
		vm.code = PackedByteArray([0x79, 0, 1, 0, 0xd0, 7, 0, 0, 0x48, 0, 0x49, 0])
		p._step_vm_until_pause()
		check(p.app_state == State.OPENING and vm.pc == 2, "generated movie owns static wait")
		if scenario == "changed_route":
			vm.script_checksum += 1 # Same instance and waiting mode; different script identity.
			p.finish_opening()
			check(not p.opening_dispatch_owner_matched and p.opening_stop == p.OpeningStop.UNSPECIFIED,
				"do not attach end evidence to a changed script identity")
		else:
			var decoder := GeneratedMovieDecoder.new()
			decoder.invalid_rgba = scenario == "frame_rejected"
			p.opening_decoder = decoder
			p.opening_mpeg_active = true
			p.opening_duration = 190.0
			p._process(p.opening_frame_interval)
			if scenario == "frame_rejected":
				check(p.opening_stop == p.OpeningStop.LOCAL_FRAME_REJECTED and p.opening_frames_decoded == 0,
					"explicit malformed image distinct from empty result")
			else:
				check(p.opening_frames_decoded == 1 and p.opening_stop == p.OpeningStop.NONE,
					"generated decoder delivers one real software frame")
				if scenario == "untagged_end":
					p._process(p.opening_frame_interval)
					check(p.opening_stop == p.OpeningStop.DECODER_TERMINATION_UNTYPED
						and p.opening_last_step == p.OpeningStep.DECODER_EMPTY_UNTYPED,
						"valid frame then empty payload never means clean EOF")
				else:
					p.opening_elapsed = p.opening_duration
					p._process(0.0)
					check(p.opening_stop == p.OpeningStop.MPEG_DEADLINE and p.opening_frames_decoded == 1,
						"host deadline gets no decoder completion credit")
			check(p.opening_dispatch_owner_matched, "matched movie script owner")
		check(p.app_state == State.AVG and vm.pc == 10 and vm.wait_timer_ms == 2000,
			"diagnostic does not alter existing resume or timer")
		p.free()


func _real(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p) or p.boot_game(game) != OK:
		check(false, "isolated media boot")
		p.free()
		return
	p.set_process(false)
	# Every authored site in Script.pak, starting at the movie opcode or
	# the PUSH immediately before credits. Not a full route playthrough.
	for row in [[1,0x9A6,-1,0], [112,0x1386,-1,0], [107,0xFC2,0,26],
			[138,0x3B82,3,30], [157,0xF42,1,27], [167,0x2770,2,28], [174,0xF42,3,30]]:
		var vm := p.engine.vm
		var raw: PackedByteArray = p.engine.codec.call("hypack_read_entry", game.path_join("Script.pak"), "scr%04d" % row[0])
		var movie: bool = row[2] == -1
		if not vm.load_script(raw) or vm.code.decode_u16(row[1]) != (0x79 if movie else 0x7A):
			check(false, "missing media site " + str(row))
			break
		vm.pc = row[1] if movie else row[1] - 6
		p.app_state = State.AVG
		var bits := p.system_data.sys_global_flags.duplicate()
		p._step_vm_until_pause()
		check(vm.pc == row[1] + 2 and vm.stack.is_empty() and p.app_state == (State.OPENING if movie else State.ENDING),
			"media owns dispatch " + str(row))
		if movie:
			check(p.opening_mpeg_active and p.opening_frames_decoded > 0, "SROP real frame")
		else:
			check(p.ending_id == row[2] and p.audio_mgr.last_bgm_path.ends_with("/Track%02d.bgm" % row[3]), "variant and BGM " + str(row))
		check(p.save_slot(0) == ERR_UNAVAILABLE, "no rolling media checkpoint")
		print("scr%04d @%04x media=%d track=%d duration=%.1f" % [row[0], row[1], row[2], row[3], p.ending_duration if not movie else p.opening_duration])
		var click := InputEventMouseButton.new()
		click.position = Vector2(320, 240)
		click.pressed = true
		if not movie:
			click.button_index = MOUSE_BUTTON_WHEEL_DOWN
			p._input(click)
			check(p.app_state == State.ENDING and vm.pc == row[1] + 2, "wheel is not a press")
		click.button_index = MOUSE_BUTTON_LEFT
		p._input(click)
		check(p.app_state == State.AVG, "mouse down resumes immediately")
		var resumed_pc := p.engine.vm.pc
		click.pressed = false
		p._input(click)
		check(p.engine.vm.pc == resumed_pc, "release does not double advance")
		check(p.app_state == State.AVG and p.system_data.sys_global_flags == bits, "resume AVG without invented flag " + str(row))
		for _fade in {112: 1, 138: 2, 157: 1, 167: 1}.get(row[0], 0):
			check(vm.waiting_stage and vm.wait_timer_ms == 0, "post-media stage before timer " + str(row))
			p._process(32.0 / 30.0)
		if row[0] == 107:
			check(p.engine.vm.current_scene_alias.to_lower() == "tbend", "107 resumes GOTO Tbend")
		else:
			check(vm.pc > row[1] + 2 and vm.wait_timer_ms == (1500 if row[0] == 157 else 2000),
				"authored post-media wait " + str(row))
	p.free()
