extends SceneTree
## Generated owned session. Boot and paint via the real launcher, never the
## renderer oracle, and do not infer acceptance from C ABI enqueue success.

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const WIRE := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const MIXER := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")
const PREFIX := "SIGLUS_GENERATED_FRONTIER_V1 "
const FLAG := "--generated-siglus-frontier-v1"
const CODES := {"K": "advance_key", "P": "advance_pointer"}
const MIX_FRAMES := 7200
const _PHASES := {
	0xe02040ff: "first_wait",
	0x30d060ff: "second_wait",
	0x4070e0ff: "scope_end",
}

var launcher: UrgalLauncher
var engine: UrgalSiglusEngine
var fb: UrgalFramebuffer
var state := ""
var ticket := 0
var _mix_bus := &"SiglusOwnedEvidence"
var _refusal := "input_lease"
var _negative_stale_canvas := false


func _initialize() -> void:
	call_deferred("_run")


func _owned() -> bool:
	return is_instance_valid(launcher) and is_instance_valid(engine) and launcher.active_engine == engine 			and is_instance_valid(fb) and engine.framebuffer == fb


func _tick_state() -> String:
	if not _owned():
		return ""
	var prior_frame := int(engine.core_host.call("get_frame_index"))
	var prior_submit := fb.perf_submit_sequence
	launcher._process(0.016)
	if not _owned() or fb.perf_submit_sequence != prior_submit + 1 			or int(engine.core_host.call("get_frame_index")) != prior_frame + 1 			or (engine.last_step_flags & UrgalSiglusEngine.FRAME_DIRTY) == 0:
		return ""
	var image := fb.surface.image
	if image == null or image.get_size() != Vector2i(160, 120):
		return ""
	var first := image.get_pixel(14, 14).to_rgba32()
	if image.get_pixel(38, 42).to_rgba32() != first or image.get_pixel(110, 88) != Color.BLACK:
		return ""
	return String(_PHASES.get(first, ""))


func _key(code: Key, pressed: bool) -> bool:
	if not _owned():
		return false
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = pressed
	return engine.host_input(key)


func _gesture(action: String, pressed: bool) -> bool:
	if not _owned():
		return false
	# Use the regular host input method (Siglus viewport→ABI bridge).
	# The generated pointer action depends on the viewport rect, not a
	# per-game named control or absolute coordinates.
	if action == "advance_key":
		return _key(KEY_ENTER, pressed)
	if action == "advance_pointer":
		var rect := fb.get_global_rect()
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			return false
		var click := InputEventMouseButton.new()
		click.position = rect.get_center()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		return engine.host_input(click)
	return false


func observe() -> Dictionary:
	if not _owned() or state not in _PHASES.values():
		return {}
	return {"state": state, "ticket": ticket, "catalog_complete": false,
		"candidates": [] if state == "scope_end" else CODES.values()}


func submit(lease: int, action: String) -> Dictionary:
	var view := observe()
	if view.is_empty() or lease != ticket or action not in view.candidates:
		return {}
	# No input and then held input must leave the same native/composited wait.
	# The only operation between the held and successor samples is owned up.
	_refusal = "held_wait"
	if _tick_state() != state or not _gesture(action, true) or _tick_state() != state:
		return {}
	var mixer := MIXER.new()
	var origin: int
	var next := ""
	var first_us := 0
	var sample := {}
	var audio_clock := engine.get_runtime_status()
	_refusal = "mixer_boundary"
	if mixer.attach(_mix_bus) and mixer.mark_receiver() 			and audio_clock.software_audio_frames == audio_clock.software_audio_consumed_frames:
		_refusal = "release_settlement"
		origin = Time.get_ticks_usec()
		if _gesture(action, false):
			# Negative control suppresses only the submission witness.
			# The native release and launcher render tick still execute.
			if _negative_stale_canvas:
				fb.perf_sample = false
			next = _tick_state()
			fb.perf_sample = true
			first_us = Time.get_ticks_usec() - origin
			if not next.is_empty() and next != state and _tick_state() == next:
				_refusal = "mixer_incomplete"
				sample = await mixer.read(self, MIX_FRAMES)
	mixer.close()
	if sample.get("status") != "observed" or not _owned() or _tick_state() != next:
		return {}
	var settled := Time.get_ticks_usec() - origin
	var peak: Vector2 = sample.peak
	_refusal = "mixer_signal"
	# Ambiguous near-silence is not declared absent.
	if (peak.x > 0.0001 or peak.y > 0.0001) and (peak.x < 0.05 or peak.y < 0.05):
		return {}
	if peak.x >= 0.05 and peak.y >= 0.05:
		audio_clock = engine.get_runtime_status()
		if audio_clock.software_audio_frames <= 0 or audio_clock.software_audio_consumed_frames <= 0:
			return {}
	_refusal = ""
	state = next
	ticket += 1
	return {"kind": "action", "accepted": action, "state": state,
		"visual": {"status": "observed", "settled_us": settled, "mixed_us": first_us},
		"audio": {"status": "observed", "cue": peak.x >= 0.05 and peak.y >= 0.05}}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or args.size() > 4 or args[0] != FLAG or not WIRE.is_nonce(args[1]) \
			or not args[2].begins_with("--game-dir=") or (args.size() == 4 and args[3] != "--negative-stale-canvas"):
		quit(2)
		return
	_negative_stale_canvas = args.size() == 4
	launcher = LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.set_process(false)
	engine = launcher.active_engine as UrgalSiglusEngine
	if engine == null or engine.detected_family != "siglus" or engine.framebuffer == null 			or engine.get_runtime_status().core_name != "urgal_siglus_core":
		printerr("SIGLUS_FRONTIER_REFUSED=core_boot")
		quit(2)
		return
	fb = engine.framebuffer
	await process_frame
	# The first native frame also binds the authored surface size and
	# submits its blank allocation. Do not count either bootstrap submit.
	launcher._process(0.0)
	if not _owned() or fb.logical_size != Vector2i(160, 120):
		printerr("SIGLUS_FRONTIER_REFUSED=frame_geometry")
		quit(2)
		return
	fb.perf_sample = true
	if AudioServer.get_bus_index(_mix_bus) >= 0 or not is_instance_valid(engine._audio_player):
		quit(2)
		return
	AudioServer.add_bus()
	var bus_index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus_index, _mix_bus)
	engine._audio_player.bus = _mix_bus
	var retirement := RETIREMENT.new()
	var playback_bound := retirement.watch(engine._audio_player)
	state = _tick_state()
	if state != "first_wait" or _tick_state() != state \
			or not _key(KEY_A, true) or _tick_state() != state \
			or not _key(KEY_A, false) or _tick_state() != state \
			or not (await submit(-1, "advance_key")).is_empty():
		printerr("SIGLUS_FRONTIER_REFUSED=first_wait")
		quit(2)
		return
	var step := await WIRE.serve(self, args[1], PREFIX, CODES,
		func(value: String): return {"scene": value},
		func(receipt: Dictionary): return receipt.visual,
		func(receipt: Dictionary): return receipt.audio,
		PackedStringArray(CODES.values()), WIRE.CONTINUATION_ACTIONS)
	launcher.stop_game()
	var clean: bool = playback_bound and await retirement.wait_for_all(self)
	AudioServer.remove_bus(bus_index)
	if step < 0 and not _refusal.is_empty():
		printerr("SIGLUS_FRONTIER_REFUSED=" + _refusal)
	WIRE.finish(self, PREFIX, args[1], step, clean)
