extends SceneTree
## Normal owned Siglus launcher: native wait/catalog, owned input, fresh CPU
## submission. Ordinary process deltas, authored resolution, no fixture colors
## or assumed mixer cue. Unobserved waits/media never become terminal/equal.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const WIRE := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const NativeObservation := preload("res://tools/runtime_compare/drivers/siglus_native_observation.gd")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")
const PREFIX := "SIGLUS_NATIVE_OWNED_V1 "
const FLAG := "--siglus-native-owned-v1"
const GROUP_FLAG := "--owned-group-v1"
const MWND_FLAG := "--owned-mwnd-v1"
const WAIT_MS := 15_000
const STARTUP_WAIT_MS := 75_000
const BITS := {"advance_key": 1, "advance_pointer": 2}
# Numeric runtime activity is an optional existing observation tail; these
# names are refusals only, never admitted scopes or portable generation IDs.
const RUNTIME_ACTIVITY_PHASES := {
	1: "port_offer_vm_halted",
	2: "port_offer_runtime_host_return_menu",
	3: "port_offer_runtime_host_restart_scene",
	4: "port_offer_runtime_host_end_game",
	5: "port_offer_runtime_host_proc_unadmitted",
	6: "port_offer_runtime_modal",
	7: "port_offer_runtime_message_reveal",
	8: "port_offer_runtime_message_key_unadmitted",
	9: "port_offer_runtime_key_wait_unadmitted",
	10: "port_offer_runtime_mwnd_animation",
	11: "port_offer_runtime_time_wait",
	12: "port_offer_runtime_frame_wait",
	13: "port_offer_runtime_audio_wait",
	14: "port_offer_runtime_event_wait",
	15: "port_offer_runtime_movie_wait",
	16: "port_offer_runtime_quake_wait",
	17: "port_offer_runtime_wipe_wait",
	18: "port_offer_runtime_continuous_unadmitted",
	19: "port_offer_runtime_poll_unadmitted",
	20: "port_offer_group_unadmitted",
	21: "port_offer_runtime_pending_return",
	22: "port_offer_runtime_mixed_unknown",
	23: "port_offer_runtime_menu_transition",
}
var launcher: UrgalLauncher
var engine: UrgalSiglusEngine
var fb: UrgalFramebuffer
var sample := {}
var ready := {}
var ticket := 0
var startup_open := true
var startup_submissions := 0
var startup_omissions := 0
var startup_native_snapshots := 0
var startup_candidates := 0
var startup_activity_owner := 0
var startup_activity_frame := -1
var startup_activity_kind := -1
var startup_activity_generation := -1
var startup_proc_progress := false
var enable_group := false
var enable_mwnd := false


func _initialize() -> void:
	call_deferred("_run")


func _owned() -> bool:
	return is_instance_valid(launcher) and is_instance_valid(engine) and launcher.active_engine == engine \
		and is_instance_valid(fb) and engine.framebuffer == fb and engine.core_host != null \
		and bool(engine.core_host.call("is_instance_active")) and engine.last_step_flags >= 0


# Observe the last real CPU texture submission of each native step. The
# initial/resized allocation can also submit within the step; it is never
# published as the settled frame before the ordinary process tick completes.
func _submitted(sequence: int, stamp: int, image: Image) -> void:
	sample = {}
	if not _owned() or engine.resolved_render_mode != engine.RENDER_MODE_CPU_FRAMEBUFFER \
			or (engine.last_step_flags & engine.FRAME_DIRTY) == 0 \
			or image == null or image.get_size() != fb.logical_size or image.get_format() != Image.FORMAT_RGBA8:
		return
	if startup_open:
		startup_submissions += 1
	if (engine.last_step_flags & engine.CPU_FRAME_OMITS_EMOTE) != 0:
		if startup_open:
			startup_omissions += 1
		return # Never certify a complete CPU visual frame when native reports omission.
	var frame := int(engine.core_host.call("get_frame_index"))
	var hard := NativeObservation.read_input(engine.core_host, frame)
	var selection := NativeObservation.read_selection(engine.core_host, frame, image.get_size())
	var group := NativeObservation.read_group(engine.core_host, frame, image.get_size(), enable_group) \
		if enable_group or (not hard.is_empty() and not selection.is_empty() and hard.scope == 0 and selection.scope == 0) else {}
	var mwnd := NativeObservation.read_mwnd(engine.core_host, frame, image.get_size(), enable_mwnd) \
		if enable_mwnd or (not hard.is_empty() and not selection.is_empty() and hard.scope == 0 and selection.scope == 0 and group.get("scope", 0) == 0) else {}
	if not hard.is_empty() and not selection.is_empty() and (not enable_group or not group.is_empty()) \
			and (not enable_mwnd or not mwnd.is_empty()):
		if startup_open:
			startup_native_snapshots += 1
		sample = {"frame": frame, "sequence": sequence, "stamp": stamp, "size": image.get_size(),
			"hard": hard, "selection": selection, "group": group if enable_group else {},
			"halted": group.get("scope", 0) == 3,
			"group_unadmitted": group.get("scope", 0) == 4,
			"mwnd": mwnd if enable_mwnd else {},
			"mwnd_unadmitted": mwnd.get("scope", 0) == 3}


# The existing native observation is a closed step on this owned core, even
# when the CPU renderer omitted pixels. It can explain a refusal, not qualify
# an action or visual state. No script pump, input, framebuffer or extra hook.
func _closed_runtime_activity() -> Dictionary:
	if not _owned():
		return {}
	var owner: Object = engine.core_host
	var frame := int(owner.call("get_frame_index"))
	if frame <= 0:
		return {}
	var row := NativeObservation.read_input(owner, frame)
	if row.is_empty() or not row.has("runtime_activity") or not row.has("proc_generation") \
			or row.consumed != 0 or not _owned() or engine.core_host != owner \
			or int(owner.call("get_frame_index")) != frame:
		return {}
	return {"owner": owner.get_instance_id(), "row": row}


func _record_runtime_activity(closed: Dictionary) -> void:
	if closed.is_empty():
		# Old ABI or no completed current step: no activity evidence.
		startup_activity_owner = 0
		startup_activity_frame = -1
		startup_activity_kind = -1
		startup_activity_generation = -1
		startup_proc_progress = false
		return
	var owner := int(closed.owner)
	var row: Dictionary = closed.row
	var frame := int(row.frame)
	var activity := int(row.runtime_activity)
	var generation := int(row.proc_generation)
	if owner == startup_activity_owner and frame == startup_activity_frame:
		if activity != startup_activity_kind or generation != startup_activity_generation:
			# Two contradictory reads of the same closed step do not establish
			# a valid native observation or a baseline for later progression.
			_record_runtime_activity({})
		return # Re-reading one completed step is not progress.
	var contiguous := owner == startup_activity_owner and startup_activity_frame >= 0 \
		and frame == startup_activity_frame + 1
	# Only increasing real native boundaries on adjacent closed steps of this
	# same owner indicate progression. No elapsed-time or cross-process guess.
	startup_proc_progress = contiguous and activity == startup_activity_kind \
		and generation > startup_activity_generation
	startup_activity_owner = owner
	startup_activity_frame = frame
	startup_activity_kind = activity
	startup_activity_generation = generation


func _current() -> bool:
	return _owned() and not sample.is_empty() and sample.sequence == fb.perf_submit_sequence \
		and sample.frame == int(engine.core_host.call("get_frame_index"))


func _next_frame(prior: int, deadline: int, contiguous: bool) -> Dictionary:
	while _owned() and Time.get_ticks_msec() < deadline:
		if startup_open:
			_record_runtime_activity(_closed_runtime_activity())
		if _current() and sample.frame > prior:
			return sample if not contiguous or sample.frame == prior + 1 else {}
		await process_frame # launcher._process runs naturally; never drive a synthetic tick.
	return {}


static func _no_group_receipt(row: Dictionary) -> bool:
	return row.group.get("delivered_sequence", 0) == 0 and row.group.get("consumed_sequence", 0) == 0


static func _no_mwnd_receipt(row: Dictionary) -> bool:
	return row.mwnd.get("delivered_sequence", 0) == 0 and row.mwnd.get("consumed_sequence", 0) == 0


static func _no_receipt(row: Dictionary) -> bool:
	return row.hard.consumed == 0 and row.selection.delivered_sequence == 0 \
		and row.selection.consumed_sequence == 0 and _no_group_receipt(row) and _no_mwnd_receipt(row)


static func _offer(row: Dictionary) -> Dictionary:
	if row.is_empty() or row.halted:
		return {}
	var hard: Dictionary = row.hard
	var selection: Dictionary = row.selection
	var group: Dictionary = row.group
	var group_scope: int = group.get("scope", 0)
	var mwnd: Dictionary = row.mwnd
	var mwnd_scope: int = mwnd.get("scope", 0)
	if row.mwnd_unadmitted:
		return {}
	var actions := PackedStringArray()
	var choices := {}
	var scene := ""
	var generation := 0
	if hard.scope in [1, 2] and selection.scope == 0 and group_scope == 0 and mwnd_scope == 0:
		scene = "hard_decide" if hard.scope == 1 else "message_key_wait"
		generation = hard.wait_sequence
		for action: String in BITS:
			if hard.offers & int(BITS[action]):
				actions.append(action)
	elif hard.scope == 0 and selection.scope == 1 and group_scope == 0 and mwnd_scope == 0:
		scene = "native_selbtn"
		generation = selection.wait_sequence
		for choice: Array in selection.choices:
			var action := "select_choice_%d" % int(choice[0])
			choices[action] = choice
			actions.append(action)
	elif hard.scope == 0 and selection.scope == 0 and group_scope == 1 and mwnd_scope == 0:
		scene = "native_group_wait"
		generation = group.wait_sequence
		for choice: Array in group.choices:
			var action := "select_group_button_%d" % int(choice[0])
			choices[action] = choice
			actions.append(action)
	elif hard.scope == 0 and selection.scope == 0 and group_scope == 0 and mwnd_scope == 1:
		scene = "native_mwnd_wait"
		generation = mwnd.wait_sequence
		for choice: Array in mwnd.choices:
			var action := "select_mwnd_choice_%d" % int(choice[0])
			choices[action] = choice
			actions.append(action)
		if actions.is_empty():
			return {}
	if scene.is_empty() or actions.size() > WIRE.MAX_DYNAMIC_CANDIDATES:
		return {} # Never invent a destination or compress the actual result slots.
	actions.sort()
	return {"scene": scene, "generation": generation, "actions": actions, "choices": choices}


static func _new_occurrence(offer: Dictionary, old: Dictionary) -> bool:
	# Native generation counters are local to distinct domains, not portable
	# semantic labels. Only the in-process receipt uses them.
	return not offer.is_empty() and (old.is_empty() or offer.scene != old.scene \
		or offer.generation > old.generation)


func _settle(first: Dictionary, old: Dictionary, deadline: int, consumed: bool) -> Dictionary:
	var row := first
	var prior_offer := {}
	var prior_frame := -1
	var first_row := true
	var initial := old.is_empty() and not consumed
	while not row.is_empty():
		if initial and prior_frame >= 0 and row.frame != prior_frame + 1:
			# A boot frame was not observed (e.g. native CPU omission).
			# Do not bridge the gap as stability; start a new observation.
			prior_offer = {}
		prior_frame = row.frame
		if not (first_row and consumed) and not _no_receipt(row):
			if not initial:
				return {} # After an action, no unrelated receipt can be ignored.
			prior_offer = {}
			first_row = false
			row = await _next_frame(row.frame, deadline, false)
			continue
		var offer := _offer(row)
		if _new_occurrence(offer, old):
			if initial:
				startup_candidates += 1
			if offer == prior_offer:
				return {"offer": offer, "sample": row}
			prior_offer = offer
		else:
			prior_offer = {}
		first_row = false
		row = await _next_frame(row.frame, deadline, not initial)
	return {}


func _startup_reason() -> String:
	# These are local startup refusal categories from actual existing
	# native callbacks, not a scene claim or a new input source.
	if not _owned():
		return "port_offer_core_unavailable"
	if engine.resolved_render_mode != engine.RENDER_MODE_CPU_FRAMEBUFFER:
		return "port_offer_render_mode_unadmitted"
	if _current() and sample.halted:
		return "port_offer_vm_halted"
	if _current() and sample.group_unadmitted:
		return "port_offer_group_unadmitted"
	if _current() and sample.mwnd_unadmitted:
		return "port_offer_mwnd_unadmitted"
	if startup_candidates > 0:
		return "port_offer_scope_unstable"
	var closed := _closed_runtime_activity()
	_record_runtime_activity(closed)
	if not closed.is_empty():
		# Independent native MWND wait identity may be available even when
		# the last completed step had no qualified visible frame.
		var owner: Object = engine.core_host
		var frame := int(closed.row.frame)
		var mwnd := NativeObservation.read_mwnd(owner, frame, fb.logical_size, false)
		if _owned() and engine.core_host == owner and owner.get_instance_id() == int(closed.owner) \
				and int(owner.call("get_frame_index")) == frame and mwnd.get("scope", 0) == 3:
			return "port_offer_mwnd_unadmitted"
		# A repeatedly authored FRAME/DISP wait can be active work, not one
		# stalled wait. Only a new actual proc boundary proves that distinction.
		if startup_proc_progress and startup_activity_kind in [0, 12]:
			return "port_offer_runtime_proc_progress"
		if startup_activity_kind in RUNTIME_ACTIVITY_PHASES:
			return RUNTIME_ACTIVITY_PHASES[startup_activity_kind]
	# Unknown/legacy current activity retains the existing visual-specific
	# refusal. Positive native activity never certifies those visual domains.
	if startup_submissions == 0:
		return "port_offer_no_frame"
	if startup_omissions == startup_submissions:
		return "port_offer_cpu_omits"
	if startup_native_snapshots == 0:
		return "port_offer_native_snapshot_unverified"
	return "port_offer_scope_unobserved" if startup_omissions == 0 else "port_offer_scope_unobserved_with_omissions"


func observe() -> Dictionary:
	if not _current() or ready.is_empty() or not _no_receipt(sample) or _offer(sample) != ready:
		return {}
	return {"state": {"scene": ready.scene}, "ticket": ticket, "candidates": ready.actions,
		"catalog_complete": false}


func _gesture(action: String, position: Variant, pressed: bool) -> bool:
	if not _owned():
		return false
	if action == "advance_key":
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.pressed = pressed
		return engine.host_input(key)
	if not position is Vector2:
		return false
	var click := InputEventMouseButton.new()
	click.position = position
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = pressed
	return engine.host_input(click)


static func _held(row: Dictionary, old: Dictionary, action: String) -> bool:
	if row.is_empty() or not _no_receipt(row):
		return false
	if old.scene in ["hard_decide", "message_key_wait"]:
		return _offer(row) == old
	if old.scene == "native_group_wait":
		return row.hard.scope == 0 and row.selection.scope == 0 and row.group.get("scope", 0) == 2 \
			and row.mwnd.get("scope", 0) == 0 and row.group.wait_sequence == old.generation \
			and row.group.held_number == int(old.choices[action][0])
	if old.scene == "native_mwnd_wait":
		return row.hard.scope == 0 and row.selection.scope == 0 and row.group.get("scope", 0) == 0 \
			and row.mwnd.get("scope", 0) == 2 and row.mwnd.wait_sequence == old.generation \
			and row.mwnd.held_slot == int(old.choices[action][0])
	return row.hard.scope == 0 and row.selection.scope == 2 and row.group.get("scope", 0) == 0 \
		and row.mwnd.get("scope", 0) == 0 \
		and row.selection.wait_sequence == old.generation \
		and row.selection.held_slot == int(old.choices[action][0])


static func _consumed(row: Dictionary, old: Dictionary, action: String) -> bool:
	if row.is_empty():
		return false
	if old.scene in ["hard_decide", "message_key_wait"]:
		return row.hard.consumed == BITS[action] and row.hard.consumed_wait_sequence == old.generation \
			and row.selection.delivered_sequence == 0 and row.selection.consumed_sequence == 0 \
			and _no_group_receipt(row) and _no_mwnd_receipt(row)
	var slot := int(old.choices[action][0])
	if old.scene == "native_group_wait":
		return row.hard.consumed == 0 and row.selection.delivered_sequence == 0 and row.selection.consumed_sequence == 0 \
			and _no_mwnd_receipt(row) and row.group.get("delivered_sequence", 0) == old.generation \
			and row.group.consumed_sequence == old.generation and row.group.delivered_number == slot and row.group.consumed_number == slot
	if old.scene == "native_mwnd_wait":
		return row.hard.consumed == 0 and row.selection.delivered_sequence == 0 and row.selection.consumed_sequence == 0 \
			and _no_group_receipt(row) and row.mwnd.get("delivered_sequence", 0) == old.generation \
			and row.mwnd.consumed_sequence == old.generation and row.mwnd.delivered_slot == slot and row.mwnd.consumed_slot == slot
	return _no_group_receipt(row) and _no_mwnd_receipt(row) and row.hard.consumed == 0 and row.selection.delivered_sequence == old.generation \
		and row.selection.consumed_sequence == old.generation and row.selection.delivered_slot == slot \
		and row.selection.consumed_slot == slot


func submit(lease: int, action: String) -> Dictionary:
	var view := observe()
	if view.is_empty() or lease != ticket or action not in view.candidates:
		return {}
	var old := ready
	var position: Variant = null
	if old.scene == "native_selbtn":
		position = NativeObservation.choice_position(fb, old.choices[action])
	elif old.scene in ["native_group_wait", "native_mwnd_wait"]:
		var choice: Array = old.choices[action]
		position = NativeObservation.point_position(fb, Vector2i(choice[1], choice[2]))
	elif action == "advance_pointer":
		# The native ABI admits this only inside its control-free pointer scope.
		position = fb.get_global_rect().get_center()
		if fb.screen_to_logical(position).x < 0:
			return {}
	if action != "advance_key" and position == null:
		return {}
	var deadline := Time.get_ticks_msec() + WAIT_MS
	var before: int = sample.frame
	if old.scene in ["native_group_wait", "native_mwnd_wait"]:
		# A sample point is not necessarily the winning native hit. No down
		# is sent until a fresh ordinary pointer motion proves this exact row.
		var motion := InputEventMouseMotion.new()
		motion.position = position
		if not engine.host_input(motion):
			return {}
		var hover := await _next_frame(before, deadline, true)
		if hover.is_empty() or not _no_receipt(hover) or _offer(hover) != old:
			return {}
		var target: Dictionary = hover.group if old.scene == "native_group_wait" else hover.mwnd
		var key := "hovered_number" if old.scene == "native_group_wait" else "hovered_slot"
		if target.get("hovered_valid", 0) != 1 or target.get(key, -1) != int(old.choices[action][0]):
			return {}
		before = hover.frame
	if not _gesture(action, position, true):
		return {}
	var held := await _next_frame(before, deadline, true)
	if not _held(held, old, action) or not _gesture(action, position, false):
		return {} # Do not release into a different owner or retry a stale action.
	var receipt := await _next_frame(held.frame, deadline, true)
	if not _consumed(receipt, old, action):
		return {} # Delivery without the actual VM return is not acceptance.
	var reached := await _settle(receipt, old, deadline, true)
	if reached.is_empty():
		return {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
	ready = reached.offer
	ticket += 1
	var final: Dictionary = reached.sample
	return {"kind": "action", "accepted": action, "state": {"scene": ready.scene},
		"post_action": {"frame_us": int(final.stamp) - int(receipt.stamp),
			"settled_us": Time.get_ticks_usec() - int(receipt.stamp), "native_steps": int(final.frame) - int(receipt.frame),
			"width": final.size.x, "height": final.size.y}}


func _project(state: Dictionary) -> Dictionary:
	var scope: String = state.get("scene", "")
	return state if scope in ["hard_decide", "message_key_wait", "native_selbtn"] \
		or (enable_group and scope == "native_group_wait") or (enable_mwnd and scope == "native_mwnd_wait") else {}


static func _post(receipt: Dictionary, _view: Dictionary) -> Dictionary:
	return receipt.get("post_action", {})


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or args.size() > 6 or args[0] != FLAG or not WIRE.is_nonce(args[1]) \
			or not args[2].begins_with("--game-dir="):
		quit(2)
		return
	var options := args.slice(3)
	var long_startup := options.has("--owned-startup-75s")
	enable_group = options.has(GROUP_FLAG)
	enable_mwnd = options.has(MWND_FLAG)
	if options.size() != int(long_startup) + int(enable_group) + int(enable_mwnd):
		quit(2)
		return
	var diagnostic := {"step": 0, "phase": "port_boot"}
	var saves := OS.get_environment("URGAL_OWNED_EXPLORER_SAVE_DIR").rstrip("/")
	if saves.is_empty() or not saves.is_absolute_path() or not DirAccess.dir_exists_absolute(saves) \
			or not DirAccess.get_directories_at(saves).is_empty() or not DirAccess.get_files_at(saves).is_empty():
		quit(2)
		return
	launcher = LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = saves # Existing ordinary installation sandbox; caller owns the empty root.
	root.add_child(launcher) # Existing --game-dir ordinary entry, with normal process callbacks.
	engine = launcher.active_engine as UrgalSiglusEngine
	var step := -1
	var retirement := RETIREMENT.new()
	var playback_bound := false
	if engine != null and engine.detected_family == "siglus" and engine.framebuffer != null \
			and engine.active_patches.is_empty() and engine.get_runtime_status().core_name == "urgal_siglus_core" \
			and engine.save_sandbox != null and engine.save_sandbox.root_dir == saves:
		fb = engine.framebuffer
		playback_bound = retirement.watch(engine._audio_player)
		fb.canvas_submitted.connect(_submitted)
		WIRE.mark_failure(diagnostic, 0, "port_offer")
		var deadline := Time.get_ticks_msec() + (STARTUP_WAIT_MS if long_startup else WAIT_MS)
		# Natural title/story startup may render many frames before an admitted
		# native wait. Walk those frames without ever dispatching an input.
		var first := await _next_frame(-1, deadline, false)
		var initial := await _settle(first, {}, deadline, false)
		startup_open = false
		if not initial.is_empty():
			ready = initial.offer
			step = await WIRE.serve(self, args[1], PREFIX, {}, _project, Callable(), Callable(),
				PackedStringArray(), WIRE.CONTINUATION_ACTIONS, diagnostic, false, Callable(), _post,
				false, Callable(), true, true)
		else:
			WIRE.mark_failure(diagnostic, 0, _startup_reason())
		if is_instance_valid(fb) and fb.canvas_submitted.is_connected(_submitted):
			fb.canvas_submitted.disconnect(_submitted)
	launcher.stop_game()
	var clean: bool = playback_bound and launcher.active_engine == null and await retirement.wait_for_all(self)
	if step < 0 or not clean:
		if not clean and diagnostic.phase != "port_boot":
			WIRE.mark_failure(diagnostic, diagnostic.step, "port_game_close")
		print(PREFIX + JSON.stringify({"kind": "refused", "nonce": args[1], "step": diagnostic.step, "phase": diagnostic.phase}))
		quit(2)
	else:
		WIRE.finish(self, PREFIX, args[1], step, true)
