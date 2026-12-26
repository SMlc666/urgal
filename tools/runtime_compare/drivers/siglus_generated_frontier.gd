extends SceneTree
## Generated owned session. Boot and paint via the real launcher, never the
## renderer oracle, and do not infer acceptance from C ABI enqueue success.

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const WIRE := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const MIXER := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const CANVAS := preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const WIPE_SCOPE := "siglus_generated_wipe"
const WIPE_PHASES := ["first_wait", "ramp_1", "ramp_2", "ramp_3", "ramp_4", "ramp_5", "second_wait", "scope_end"]
const WIPE_GAP_US := 300_000
# SHA-256 of complete 160×120 RGBA rasters, not sample colors. Independently
# draw red (0,0)..(64,64) then green (16,8)..(64,64) over opaque black, with
# incoming weights 0,43,85,128,170,213,255 and outgoing 255 minus incoming;
# the next scope-end rect is blue (0,0)..(64,64). Never fitted to observations.
const WIPE_RASTERS := [
	"8ea4ba67cd3770befc048f87770605ef98650926cee559e27cd91243ec82c735",
	"673ccdd99244cad79637d44bfcb23b0078e161623e2f63a4cc3bc1705b352ab2",
	"30f8ffbc6cf3e976d2d6ebb0d996bdfe2e6192d92c36d990054893d2fbe12dfa",
	"84dd4f9e09cfa52bd09f882d5d3da2d24a0be63aea42ecbcb6198e232390bf4d",
	"01d4b3a510abb3220513d67f90f4886ca98f21c96ba4894f579d9fbefcbf39ad",
	"ab05ce48d19b39b217d9fa75514f17563c69c1f48e1de049cc67cbfd97870c3d",
	"d940b1a0a8521d5f0e935f8ede6d1b6f68049d37153b89b74ac2328835935e9a",
	"bedc818c6e69297ecf156b6bbd512bd1af1a1b3b888aff05a86fe275503c9e31",
]
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")
const PREFIX := "SIGLUS_GENERATED_FRONTIER_V1 "
const FLAG := "--generated-siglus-frontier-v1"
const NATIVE_FLAG := "--generated-siglus-native-frontier-v1"
const NATIVE_PREFIX := "SIGLUS_NATIVE_GENERATED_FRONTIER_V1 "
const SELBTN_FLAG := "--generated-siglus-selbtn-frontier-v1"
const SELBTN_PREFIX := "SIGLUS_SELBTN_GENERATED_FRONTIER_V1 "
const SELBTN_CODES := "0123456789abcdef"
const NATIVE_BITS := {"advance_key": 1, "advance_pointer": 2}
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
var _phase_window := false
var _negative_phase_gap := false
var _omitted_phase_sample := false
var _audio_level_bands := false
var _native_mode := false
var _selbtn_mode := false
var _selbtn_offer := {}
var _selbtn_held := {}
var _selbtn_expected := {}
var _native_withhold_mixer_owner := false
var _native_record := {}
var _native_expected := {}
var _native_pixels := PackedByteArray()
var _native_state := ""


func _initialize() -> void:
	call_deferred("_run")


func _owned() -> bool:
	return is_instance_valid(launcher) and is_instance_valid(engine) and launcher.active_engine == engine 			and is_instance_valid(fb) and engine.framebuffer == fb


func _tick_state() -> String:
	if not _owned():
		return ""
	var prior_frame := int(engine.core_host.call("get_frame_index"))
	var prior_submit := fb.perf_submit_sequence
	var prior_clock := engine.virtual_clock_ms
	launcher._process(0.016)
	if not _owned() or fb.perf_submit_sequence != prior_submit + 1 			or int(engine.core_host.call("get_frame_index")) != prior_frame + 1 			or (engine.last_step_flags & UrgalSiglusEngine.FRAME_DIRTY) == 0:
		return ""
	if (engine.last_step_flags & (UrgalSiglusEngine.CPU_FRAME_OMITS_EMOTE | UrgalSiglusEngine.CPU_FRAME_OMITS_SPRITE_WIPE)) != 0:
		return ""  # A partial CPU surface cannot witness a settled state.
	var image := fb.surface.image
	if image == null or image.get_size() != Vector2i(160, 120):
		return ""
	if _native_mode:
		return _native_tick(image, prior_frame + 1)
	if _phase_window:
		var identity := _full_identity(image)
		return WIPE_PHASES[identity] if identity >= 0 and engine.virtual_clock_ms == prior_clock + 16 else ""
	var first := image.get_pixel(14, 14).to_rgba32()
	if image.get_pixel(38, 42).to_rgba32() != first or image.get_pixel(110, 88) != Color.BLACK:
		return ""
	return String(_PHASES.get(first, ""))


# Read the native record only on its exact independently submitted frame.
func _native_tick(image: Image, frame: int) -> String:
	var encoded := String(engine.core_host.call("observe_input_json"))
	if encoded.is_empty():
		return ""
	var raw: Variant = JSON.parse_string(encoded)
	if not raw is Dictionary or raw.size() != 7:
		return ""
	for key in ["schema", "frame", "scope", "offers", "consumed", "wait_sequence", "consumed_wait_sequence"]:
		var value: Variant = raw.get(key)
		if (typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT) or not is_finite(float(value)) \
				or value < 0 or value > 9007199254740991 or float(int(value)) != float(value):
			return ""
		raw[key] = int(value)
	if raw.schema != 1 or raw.frame != frame or raw.scope not in [0, 1] or raw.offers > 3 or raw.consumed not in [0, 1, 2] \
			or ((raw.consumed == 0) != (raw.consumed_wait_sequence == 0)):
		return ""
	if (raw.scope == 0 and (raw.wait_sequence != 0 or raw.offers != 0)) \
			or (raw.scope == 1 and raw.wait_sequence == 0):
		return ""
	var hard_release := not _native_expected.is_empty()
	if _native_expected.is_empty():
		if raw.consumed != 0:
			return ""
	else:
		if raw.consumed != _native_expected.bit or raw.consumed_wait_sequence != _native_expected.sequence \
				or (raw.scope == 1 and raw.wait_sequence <= _native_expected.sequence):
			return ""
		_native_expected = {}
	if _selbtn_mode:
		var selection := _read_selection(frame, image.get_size())
		if selection.is_empty():
			return ""
		if not _selbtn_expected.is_empty():
			if selection.delivered_sequence != _selbtn_expected.sequence \
					or selection.consumed_sequence != _selbtn_expected.sequence \
					or selection.delivered_slot != _selbtn_expected.slot \
					or selection.consumed_slot != _selbtn_expected.slot:
				return ""
			var hard_successor: bool = selection.scope == 0 and raw.scope == 1
			var selection_successor: bool = selection.scope == 1 and raw.scope == 0 \
					and selection.wait_sequence > _selbtn_expected.sequence
			if not hard_successor and not selection_successor:
				return ""
			# Native result, actual synchronous VM int return, then a fresh
			# admitted successor. CPU and mixer settlement are still separate.
			_selbtn_expected = {}
		elif selection.delivered_sequence != 0 or selection.consumed_sequence != 0:
			return ""
		if not _selbtn_held.is_empty():
			if selection.scope != 2 or selection.wait_sequence != _selbtn_held.sequence \
					or selection.held_slot != _selbtn_held.slot or raw.scope != 0 or raw.consumed != 0:
				return ""
			# A real press may visibly highlight the row. This sample proves
			# the held native owner, not unchanged pixels or an available offer.
			return state
		if selection.scope == 1:
			if raw.scope != 0 or (raw.consumed != 0 and not hard_release):
				return ""
			var admitted := {}
			var choice_mask := 0
			for choice: Array in selection.choices:
				var slot := int(choice[0])
				if slot < SELBTN_CODES.length():
					admitted[slot] = choice
					# Bits identify native result slots, never compressed ordinals.
					choice_mask |= 1 << slot
			var key := "selbtn:%d:%d" % [selection.wait_sequence, choice_mask]
			var selection_pixels := image.get_data()
			if selection_pixels.is_empty() or (key == _native_state and \
					(selection_pixels != _native_pixels or admitted != _selbtn_offer.get("rows"))):
				return ""
			_selbtn_offer = {"sequence": selection.wait_sequence, "rows": admitted, "mask": choice_mask}
			_native_record = raw
			_native_state = key
			_native_pixels = selection_pixels
			return key
		if selection.scope != 0:
			return ""
		_selbtn_offer = {}
	var state_key := "%d:%d:%d" % [raw.scope, raw.wait_sequence, raw.offers]
	var pixels := image.get_data()
	if pixels.is_empty() or (state_key == _native_state and pixels != _native_pixels):
		return ""
	_native_record = raw
	_native_state = state_key
	_native_pixels = pixels
	return state_key


func _read_selection(frame: int, size: Vector2i) -> Dictionary:
	if not engine.core_host.has_method("observe_selbtn_json"):
		return {}
	var encoded := String(engine.core_host.call("observe_selbtn_json"))
	if encoded.is_empty():
		return {}
	var raw: Variant = JSON.parse_string(encoded)
	if not raw is Dictionary or raw.size() != 10 or not raw.get("choices") is Array:
		return {}
	for key in ["schema", "frame", "scope", "wait_sequence", "held_slot", "delivered_sequence", "delivered_slot", "consumed_sequence", "consumed_slot"]:
		var value: Variant = raw.get(key)
		if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(value)) \
				or value < 0 or value > 9007199254740991 or float(int(value)) != float(value):
			return {}
		raw[key] = int(value)
	if raw.schema != 1 or raw.frame != frame or raw.scope not in [0, 1, 2] \
			or (raw.scope == 0) != (raw.wait_sequence == 0) or raw.choices.size() > 128 \
			or (raw.scope != 1 and not raw.choices.is_empty()) \
			or (raw.scope == 2 and raw.held_slot >= 128) or (raw.scope != 2 and raw.held_slot != 0) \
			or (raw.delivered_sequence == 0 and raw.delivered_slot != 0) or raw.delivered_slot >= 128 \
			or (raw.consumed_sequence == 0 and raw.consumed_slot != 0) \
			or (raw.consumed_sequence != 0 and (raw.consumed_sequence != raw.delivered_sequence or raw.consumed_slot != raw.delivered_slot)):
		return {}
	var previous := -1
	for choice: Variant in raw.choices:
		if not choice is Array or choice.size() != 5:
			return {}
		for i in range(5):
			if typeof(choice[i]) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(choice[i])) \
					or choice[i] < 0 or choice[i] > 16384 or float(int(choice[i])) != float(choice[i]):
				return {}
			choice[i] = int(choice[i])
		if choice[0] <= previous or choice[0] >= 128 or choice[1] >= choice[3] or choice[2] >= choice[4] \
				or choice[3] > size.x or choice[4] > size.y:
			return {}
		previous = choice[0]
	return raw


func _codes() -> Dictionary:
	var result := CODES.duplicate()
	if _selbtn_mode:
		for i in range(SELBTN_CODES.length()):
			result[SELBTN_CODES[i]] = "select_choice_%d" % i
	return result


func _selection_gesture(action: String, pressed: bool) -> bool:
	var slot := int(action.trim_prefix("select_choice_"))
	if pressed:
		if not _selbtn_held.is_empty() or not _selbtn_offer.get("rows", {}).has(slot):
			return false
		var row: Array = _selbtn_offer.rows[slot]
		var rect := fb.get_global_rect()
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			return false
		# Invert the actual aspect-preserving TextureRect mapping, not a
		# stretch across letterboxed bars. Check the normal mapping back to
		# the intended interior game pixel before sending any input.
		var center := Vector2i(floori((row[1] + row[3]) * 0.5), floori((row[2] + row[4]) * 0.5))
		var logical := Vector2(fb.logical_size)
		var scale_factor := minf(rect.size.x / logical.x, rect.size.y / logical.y)
		var offset := rect.position + (rect.size - logical * scale_factor) * 0.5
		var position := offset + (Vector2(center) + Vector2(0.5, 0.5)) * scale_factor
		if fb.screen_to_logical(position) != center:
			return false
		_selbtn_held = {"sequence": _selbtn_offer.sequence, "slot": slot, "position": position}
	elif _selbtn_held.is_empty() or _selbtn_held.slot != slot:
		return false
	var click := InputEventMouseButton.new()
	click.position = _selbtn_held.position
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = pressed
	if not engine.host_input(click):
		return false
	if not pressed:
		_selbtn_expected = {"sequence": _selbtn_held.sequence, "slot": _selbtn_held.slot}
		_selbtn_held = {}
	return true


func _map_state(value: String) -> Dictionary:
	if not _native_mode:
		return {"scene": value}
	if value != _native_state or _native_record.is_empty():
		return {}
	if _selbtn_mode and not _selbtn_offer.is_empty():
		return {"scene": "native_selbtn", "wait_sequence": _selbtn_offer.sequence,
			"offer_mask": 0, "choice_mask": _selbtn_offer.mask}
	var result := {"scene": "hard_decide" if _native_record.scope == 1 else "scope_unobserved",
		"wait_sequence": _native_record.wait_sequence, "offer_mask": _native_record.offers}
	if _selbtn_mode:
		result["choice_mask"] = 0
	return result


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
	if _selbtn_mode and action.begins_with("select_choice_"):
		return _selection_gesture(action, pressed)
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
	if not _owned():
		return {}
	if _native_mode:
		if state.is_empty() or state != _native_state or not _native_expected.is_empty() \
				or _native_record.consumed != 0 or not _selbtn_held.is_empty() or not _selbtn_expected.is_empty():
			return {}
		var candidates: Array[String] = []
		if _selbtn_mode and not _selbtn_offer.is_empty():
			for slot: int in _selbtn_offer.rows:
				candidates.append("select_choice_%d" % slot)
			return {"state": state, "ticket": ticket, "catalog_complete": false, "candidates": candidates}
		for action: String in NATIVE_BITS:
			if (int(_native_record.offers) & int(NATIVE_BITS[action])) != 0:
				candidates.append(action)
		return {"state": state, "ticket": ticket, "catalog_complete": false, "candidates": candidates}
	if state not in _PHASES.values():
		return {}
	return {"state": state, "ticket": ticket, "catalog_complete": false,
		"candidates": [] if state == "scope_end" else CODES.values()}


func _level_owner() -> AudioStreamPlayback:
	if not _owned():
		return null
	var source := engine._audio_player
	var index := AudioServer.get_bus_index(_mix_bus)
	if not is_instance_valid(source) or source.bus != _mix_bus or not source.playing or source.stream_paused \
			or not is_zero_approx(source.volume_db) or index < 0 or AudioServer.is_bus_mute(index) \
			or not is_zero_approx(AudioServer.get_bus_volume_db(index)):
		return null
	return source.get_stream_playback()


func _level_packet(sample: Dictionary, bound: bool, before: Dictionary) -> Dictionary:
	if not bound:
		return {"status": "incomplete", "reason": "source_unavailable"}
	if sample.get("status") != "observed":
		var reason: String = sample.get("reason", "unverified")
		return {"status": "incomplete", "reason": reason if reason in WIRE.INCOMPLETE_MEDIA else "unverified"}
	var peak: Variant = sample.get("peak")
	if not peak is Vector2 or not peak.is_finite() or peak.x < 0 or peak.y < 0 or sample.get("boundary") != MIXER.BOUNDARY \
			or sample.get("sample_rate") != roundi(AudioServer.get_mix_rate()) or sample.get("frames") != MIX_FRAMES:
		return {"status": "incomplete", "reason": "unverified"}
	if peak.x <= 0.0001 and peak.y <= 0.0001:
		return {"status": "observed", "cue": false, "level_band": "quiet"}
	# Known independent authored 0.30/0.60 sine levels on this generated
	# stereo bus only. A nonzero level outside either band is unverified.
	for band in [["nominal", 0.30], ["louder", 0.60]]:
		if absf(peak.x - band[1]) < 0.025 and absf(peak.y - band[1]) < 0.025:
			var clock := engine.get_runtime_status()
			if clock.software_audio_frames > before.software_audio_frames \
					and clock.software_audio_consumed_frames > before.software_audio_consumed_frames:
				return {"status": "observed", "cue": true, "level_band": band[0]}
	return {"status": "incomplete", "reason": "unverified"}


func submit(lease: int, action: String) -> Dictionary:
	var view := observe()
	if view.is_empty() or lease != ticket or action not in view.candidates:
		return {}
	if _phase_window:
		return _submit_phase(action)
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
	var visual_settled := false
	var level_owner := _level_owner() if _audio_level_bands or _native_mode else null
	var audio_clock := engine.get_runtime_status()
	_refusal = "mixer_boundary"
	if (not _native_mode or level_owner != null) and mixer.attach(_mix_bus) and mixer.mark_receiver() 			and audio_clock.software_audio_frames == audio_clock.software_audio_consumed_frames:
		_refusal = "release_settlement"
		origin = Time.get_ticks_usec()
		if _gesture(action, false):
			if _native_mode and not action.begins_with("select_choice_"):
				_native_expected = {"bit": NATIVE_BITS[action], "sequence": _native_record.wait_sequence}
			# Negative control suppresses only the submission witness.
			# The native release and launcher render tick still execute.
			if _negative_stale_canvas:
				fb.perf_sample = false
			next = _tick_state()
			fb.perf_sample = true
			first_us = Time.get_ticks_usec() - origin
			if not next.is_empty() and next != state and _tick_state() == next:
				visual_settled = true
				_refusal = "mixer_incomplete"
				if _native_withhold_mixer_owner:
					# Existing generated negative flag: suppress the owned playback
					# after real native consumption, leaving the quiet bus live.
					engine._audio_player.stream_paused = true
				sample = await mixer.read(self, MIX_FRAMES)
	mixer.close()
	if (not _audio_level_bands and sample.get("status") != "observed") \
			or (_audio_level_bands and not visual_settled) or not _owned() or _tick_state() != next:
		return {}
	if _native_mode and (level_owner == null or level_owner != _level_owner()):
		_refusal = "mixer_source_unavailable"
		return {}
	var settled := Time.get_ticks_usec() - origin
	var audio := {}
	_refusal = "mixer_signal"
	if _audio_level_bands:
		audio = _level_packet(sample, level_owner != null and level_owner == _level_owner(), audio_clock)
	else:
		var peak: Vector2 = sample.peak
		# Ambiguous near-silence is not declared absent.
		if (peak.x > 0.0001 or peak.y > 0.0001) and (peak.x < 0.05 or peak.y < 0.05):
			return {}
		if peak.x >= 0.05 and peak.y >= 0.05:
			audio_clock = engine.get_runtime_status()
			if audio_clock.software_audio_frames <= 0 or audio_clock.software_audio_consumed_frames <= 0:
				return {}
		audio = {"status": "observed", "cue": peak.x >= 0.05 and peak.y >= 0.05}
	_refusal = ""
	state = next
	ticket += 1
	return {"kind": "action", "accepted": action, "state": state,
		"visual": {"status": "observed", "settled_us": settled, "mixed_us": first_us},
		"audio": audio}


func _full_identity(image: Image) -> int:
	if image.get_size() != Vector2i(160, 120) or image.get_format() != Image.FORMAT_RGBA8:
		return -1
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(image.get_data())
	return WIPE_RASTERS.find(digest.finish().hex_encode())


func _capture_identity(image: Image) -> int:
	var id := _full_identity(image)
	if _negative_phase_gap and id > 0 and id < 6:
		# Withhold a real intermediate observation, not the native frame.
		_omitted_phase_sample = true
		return -1
	return id


func _submit_phase(action: String) -> Dictionary:
	_refusal = "phase_settlement"
	_omitted_phase_sample = false
	var canvas := CANVAS.new()
	if not canvas.attach(fb, _capture_identity, 16, WIPE_GAP_US) or _tick_state() != state \
			or not _gesture(action, true) or _tick_state() != state or not _gesture(action, false) \
			or not canvas.mark_accepted():
		canvas.cancel()
		return {}
	# This is the local release boundary, not a VM receipt/timing claim.
	# Admit the packet only after this ordinary #635 owned transition settles.
	for _n in range(12):
		var next := _tick_state()
		if next.is_empty():
			break
		if next == state or next not in _PHASES.values():
			continue
		if _tick_state() != next or not _owned():
			break
		var phases := {}
		for i in range(WIPE_PHASES.size()):
			phases[i] = [WIPE_PHASES[i]]
		var window := canvas.finish_phases(fb.perf_submit_sequence, WIPE_SCOPE, PackedStringArray(["wipe"]), phases)
		if window.status == "incomplete":
			window.scope = WIPE_SCOPE
			window.reason = "capture_gap" if _omitted_phase_sample else "unverified"
		state = next
		ticket += 1
		_refusal = ""
		return {"kind": "action", "accepted": action, "state": state, "post_action": window}
	canvas.cancel()
	return {}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or args.size() > 5 or args[0] not in [FLAG, NATIVE_FLAG, SELBTN_FLAG] or not WIRE.is_nonce(args[1]) \
			or not args[2].begins_with("--game-dir="):
		quit(2)
		return
	_selbtn_mode = args[0] == SELBTN_FLAG
	_native_mode = args[0] == NATIVE_FLAG or _selbtn_mode
	var options := args.slice(3)
	for option: String in options:
		if option not in ["--negative-stale-canvas", "--owned-audio-level", "--negative-muted-source",
				"--wipe-phases", "--wipe-capture-gap"] or options.count(option) != 1:
			quit(2)
			return
	_negative_stale_canvas = "--negative-stale-canvas" in options
	_audio_level_bands = "--owned-audio-level" in options
	var muted := "--negative-muted-source" in options
	_negative_phase_gap = "--wipe-capture-gap" in options
	_phase_window = _negative_phase_gap or "--wipe-phases" in options
	if (_native_mode and (_phase_window or _audio_level_bands)) \
			or (_phase_window and options.size() != 1) or (muted and ((not _audio_level_bands and not _native_mode) or _negative_stale_canvas)):
		quit(2)
		return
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
	if muted:
		if _native_mode:
			_native_withhold_mixer_owner = true
		else:
			engine._audio_player.volume_db = -80.0
	var retirement := RETIREMENT.new()
	var playback_bound := retirement.watch(engine._audio_player)
	state = _tick_state()
	if (not _native_mode and state != "first_wait") \
			or (_native_mode and not _selbtn_mode and (state.is_empty() or _native_record.get("scope") != 1)) \
			or (_selbtn_mode and (state.is_empty() or _selbtn_offer.is_empty())) or _tick_state() != state \
			or not _key(KEY_A, true) or _tick_state() != state \
			or not _key(KEY_A, false) or _tick_state() != state \
			or not (await submit(-1, "advance_key")).is_empty():
		printerr("SIGLUS_FRONTIER_REFUSED=first_wait")
		if _native_mode:
			launcher.stop_game()
			await retirement.wait_for_all(self)
			AudioServer.remove_bus(bus_index)
		quit(2)
		return
	var prefix := SELBTN_PREFIX if _selbtn_mode else (NATIVE_PREFIX if _native_mode else PREFIX)
	var codes := _codes()
	var map_state := _map_state
	var visual := Callable() if _phase_window else func(receipt: Dictionary): return receipt.visual
	var audio := Callable() if _phase_window else func(receipt: Dictionary): return receipt.audio
	var phases := func(receipt: Dictionary, _view: Dictionary): return receipt.get("post_action", {})
	var step := await WIRE.serve(self, args[1], prefix, codes, map_state, visual, audio,
		PackedStringArray(codes.values()), WIRE.CONTINUATION_ACTIONS, {}, false, Callable(), phases, _audio_level_bands)
	launcher.stop_game()
	var clean: bool = playback_bound and await retirement.wait_for_all(self)
	AudioServer.remove_bus(bus_index)
	if step < 0 and not _refusal.is_empty():
		printerr("SIGLUS_FRONTIER_REFUSED=" + _refusal)
	WIRE.finish(self, prefix, args[1], step, clean)
