extends SceneTree

## Private real-resource smoke test. Use tools/capture_hy_checkpoints.sh.
## This driver records both ports; it does not claim original-game parity.

var out_dir: String
var rows := []
var rgb_rows := []


func _initialize() -> void:
	call_deferred("_run")


func _write(path: String, obj: Variant) -> bool:
	var f := FileAccess.open(out_dir.path_join(path), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(obj, "  "))
	f.flush()
	return f.get_error() == OK


func _checkpoint(p: KogadoHyMainPlayer, id: String) -> bool:
	var image: Image = p.framebuffer.surface.image.duplicate()
	if image.get_size() != Vector2i(640, 480) or image.get_format() != Image.FORMAT_RGBA8:
		return false
	if image.save_png(out_dir.path_join(id + ".rgba.png")) != OK:
		return false
	# The optional RGB export is explicit, only for a fully opaque image.
	if image.detect_alpha() == Image.ALPHA_NONE:
		image.convert(Image.FORMAT_RGB8)
		if image.save_png(out_dir.path_join(id + ".rgb.png")) != OK:
			return false
		rgb_rows.append({"id": id, "pixels": id + ".rgb.png"})
	var vm := p.engine.vm
	var state := {
		"scene": vm.current_scene_alias,
		"script_id": vm.script_id,
		"pc": vm.pc,
		"stack": vm.stack,
		"call_stack": vm.call_stack,
		"wait_ms": vm.wait_timer_ms,
		"waiting_click": vm.waiting_click,
		"waiting_choice": vm.waiting_choice,
		"dialogue_count": vm.dialogue_log.size(),
		"app_state": KogadoHyMainPlayer.AppState.keys()[p.app_state],
	}
	if p.app_state == KogadoHyMainPlayer.AppState.AVG:
		state["message_visible"] = p.avg_mes_visible and vm.message_visible
		if id.begins_with("a01.start-return."):
			state["bg_id"] = vm.active_bg
			state["protected"] = vm.dispatch_override
			state["stage_wait"] = vm.waiting_stage
			state["pause_phase"] = SR01ScriptVM.Pause.keys()[vm.pause_phase]
			state["pause_ticks"] = vm.pause_ticks
			state["novel_step"] = p.build_avg_render_state().novel_step
			state["revealing"] = vm.revealing_text
	if p.app_state == KogadoHyMainPlayer.AppState.TITLE:
		state["modal"] = p.title_modal
		state["hover"] = p.title_hovered
		state["pressed"] = p.title_pressed
	if not _write(id + ".json", state):
		return false
	rows.append({"id": id, "pixels": id + ".rgba.png", "state": id + ".json"})
	return true


func _fresh(p: KogadoHyMainPlayer, trace_opening: bool = false) -> bool:
	if not _checkpoint(p, "title-default"):
		return false
	p.handle_logical_move(Vector2i(620, 460))
	if not _checkpoint(p, "title"):
		return false
	p.handle_logical_move(Vector2i(80, 48))
	if p.title_hovered != "start" or not _checkpoint(p, "title-start-hover"):
		return false
	var rect := p.framebuffer.get_global_rect()
	var scale := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var e := InputEventMouseButton.new()
	e.position = rect.get_center() + (Vector2(80.5, 48.5) - Vector2(320, 240)) * scale
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	p._input(e)
	if p.title_pressed != "start" or not _checkpoint(p, "title-start-down"):
		return false
	e.pressed = false
	p._input(e)
	if not p.title_pressed.is_empty() or not p.title_modal.is_empty():
		return false
	if p.app_state != p.AppState.TITLE_ENTRY:
		return false
	p._process(32.0 / 30.0)
	p._process(0.0)
	p._process(32.0 / 30.0)
	var vm := p.engine.vm
	if p.app_state != KogadoHyMainPlayer.AppState.AVG or vm.current_scene_alias != "a01":
		return false
	if trace_opening:
		# Tick zero is the first AVG frame after a real Start release and its
		# title loading transitions, not the release's wall-clock timestamp.
		# The independent verifier checks the recorded stages and timer phases.
		p.set_process(false)
		for tick in range(481):
			if not _checkpoint(p, "a01.start-return.t%04d" % tick):
				return false
			if vm.waiting_click and not vm.revealing_text:
				return vm.pc == 0x86 and vm.dialogue_log.size() == 1
			p._process(1.0 / 30.0)
		return false
	# Sample the two timed stages after their transition, not at the initial
	# progress-zero frame. No direct VM time writes, click or bulk reveal.
	p.set_process(false)
	for barrier in [[0x40, 2360, 5000, "a01-first-stage"], [0x56, 1585, 3000, "a01-letter-stage"]]:
		if not vm.waiting_stage or vm.pc != barrier[0] - 8 or vm.wait_timer_ms != 0:
			return false
		p._process(32.0 / 30.0)
		if vm.pc != barrier[0] or vm.active_bg != barrier[1] or vm.wait_timer_ms != barrier[2] or not vm.dialogue_log.is_empty():
			return false
		p._process(0.5)
		if not _checkpoint(p, barrier[3]):
			return false
		p._process((float(barrier[2]) - 500.0) / 1000.0)
		if vm.pc != barrier[0] or vm.pause_ticks != 0 or vm.pause_phase != vm.Pause.TIMER:
			return false
		p._process(1.0 / 30.0)
		if vm.pc != barrier[0] or vm.pause_phase != vm.Pause.RELEASED:
			return false
		p._process(1.0 / 30.0)
	for step in range(6):
		if vm.pause_phase != vm.Pause.NOVEL_IN or not vm.dialogue_log.is_empty() \
				or p.build_avg_render_state().novel_step != step:
			return false
		p._process(1.0 / 30.0)
	if vm.pause_phase != vm.Pause.RELEASED or not vm.dialogue_log.is_empty():
		return false
	p._process(1.0 / 30.0)
	if vm.pc != 0x84 or not vm.revealing_text or not vm.dispatch_override:
		return false
	for tick in range(120):
		if vm.waiting_click:
			break
		p._process(1.0 / 30.0)
	if not vm.waiting_click or vm.pc != 0x86 or vm.dialogue_log.size() != 1 \
			or int(p.avg_visible_chars) != vm.message_buffer.length():
		return false
	return _checkpoint(p, "first-pause")


func _prepared_side(p: KogadoHyMainPlayer) -> bool:
	# This process has its own empty profile, not the fresh run's save directory.
	p.system_data.set_global_flag(0x3D, true)
	p.enter_title()
	p.handle_logical_move(Vector2i(80, 48))
	return p.handle_logical_click(Vector2i(80, 48)) == "open_side" \
			and p.title_modal == "side" and p.app_state == KogadoHyMainPlayer.AppState.TITLE \
			and _checkpoint(p, "side")


func _record(p: KogadoHyMainPlayer, scenario: String) -> bool:
	if p.app_state != KogadoHyMainPlayer.AppState.TITLE or p.system_data.has_global_flag(0x3D):
		return false
	var ok := _fresh(p, scenario == "opening-trace") if scenario != "side-profile" else _prepared_side(p)
	if not ok:
		return false
	if rgb_rows.size() == rows.size() and not _write("rgb.json", {"version": 1, "checkpoints": rgb_rows}):
		return false
	return _write("manifest.json", {"version": 1, "checkpoints": rows})


func _run() -> void:
	out_dir = OS.get_environment("HY_CAPTURE_OUT")
	var sr := OS.get_environment("URGAL_SR_DIR")
	var entry := OS.get_environment("HY_CAPTURE_ENTRY")
	var scenario := OS.get_environment("HY_CAPTURE_SCENARIO")
	if not out_dir.is_absolute_path() or not DirAccess.dir_exists_absolute(out_dir) \
			or out_dir.simplify_path().begins_with(ProjectSettings.globalize_path("res://")) \
			or not OS.get_user_data_dir().simplify_path().begins_with(out_dir.path_join("data/")) \
			or scenario not in ["fresh", "side-profile", "opening-trace"] \
			or sr.is_empty() or entry not in ["standalone", "launcher"]:
		push_error("Use the private checkpoint wrapper with a destination outside the checkout")
		quit(2)
		return
	var p: KogadoHyMainPlayer
	var host: UrgalLauncher
	if entry == "standalone":
		p = load("res://scenes/main.tscn").instantiate()
		root.add_child(p)
		if p.boot_game(sr) != OK:
			quit(1)
			return
	else:
		host = load("res://scenes/urgal_main.tscn").instantiate()
		root.add_child(host)
		if not host.boot_game_dir(sr).ok or not host.active_player is KogadoHyMainPlayer:
			quit(1)
			return
		p = host.active_player
	await process_frame
	var ok := _record(p, scenario)
	if host != null:
		host.stop_game()
		host.free()
	else:
		p.free()
	# Retire any stopped WAV playback before closing the audio mixer.
	var deadline := Time.get_ticks_msec() + 250
	while Time.get_ticks_msec() < deadline:
		await process_frame
	if not ok:
		push_error("Could not capture all required Hy checkpoints")
	quit(0 if ok else 1)
