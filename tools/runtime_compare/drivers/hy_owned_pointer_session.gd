extends RefCounted
## One living owned Hy player. This is not a complete engine catalog.
## Only the owned wire's semantic projection can leave the child process.
const TitleDriver := preload("res://tools/runtime_compare/drivers/hy_start_wait.gd")
const FormInput := preload("res://engines/kogado_hy/hy_form_input.gd")
const CanvasWindow := preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const StartWitness := preload("res://tools/runtime_compare/drivers/hy_start_phase_witness.gd")
const SONG_ACTIONS := ["back", "next", "exit"]
const SETTLE_MS := 5000

var _host: UrgalLauncher
var _player: KogadoHyMainPlayer
var _engine: UrgalKogadoHyEngine
var _vm: SR01ScriptVM
var _fb: UrgalFramebuffer
var _viewport: Viewport
var _forms: FormInput
var _pending := {}
var _ticket: RefCounted
var _busy := false
var _title_canvas_identity: Callable
var _settle_ms: int
var _acceptance_timing: bool
var _start_phase_timing: bool


func _init(host: UrgalLauncher, title_canvas_identity := Callable(), settle_ms := SETTLE_MS,
		acceptance_timing := false, start_phase_timing := false) -> void:
	_host = host
	_title_canvas_identity = title_canvas_identity
	_settle_ms = settle_ms
	_acceptance_timing = acceptance_timing
	_start_phase_timing = start_phase_timing
	_player = host.active_player as KogadoHyMainPlayer if is_instance_valid(host) else null
	if _player != null and _player.is_inside_tree():
		_engine = _player.engine
		_vm = _engine.vm
		_fb = _player.framebuffer
		_viewport = _player.get_viewport()
		_forms = _player._forms


func _same_session() -> bool:
	return is_instance_valid(_host) and is_instance_valid(_player) and is_instance_valid(_fb) \
		and _host.active_player == _player and _host.active_engine == _engine and _player.engine == _engine \
		and _vm != null and _engine.vm == _vm and _player.framebuffer == _fb and _player._forms == _forms \
		and _player.is_inside_tree() and not _player.is_queued_for_deletion() and _player.is_processing_input() \
		and _fb.is_inside_tree() and is_instance_valid(_viewport) \
		and _player.get_viewport() == _viewport and _fb.get_viewport() == _viewport


func _song_owner() -> Array:
	if not _same_session() or not _forms.owns_song_pointer():
		return []
	var ui := _player.extra_ui_renderer
	return [Engine.get_process_frames(), ui.get_instance_id(), ui._song.input_layout_revision,
		_player.selected_song_code(), _player.song_sel_codes.duplicate()]


func _song_offer() -> Dictionary:
	var owner := _song_owner()
	if owner.is_empty():
		return {}
	var targets := _player.extra_ui_renderer._song_release_targets(_fb, _player.selected_song_code())
	for name: String in targets.keys():
		if name not in SONG_ACTIONS:
			targets.erase(name)
	return {} if targets.is_empty() else {"scope": &"song_select", "owner": owner,
		"projection": _fb.submitted_input_projection, "targets": targets}


func observe() -> Dictionary:
	if _busy:
		return {}
	_pending = {}
	_ticket = null
	if not _same_session():
		return {}
	var state := _settled_state()
	if state.is_empty():
		return {} # Unknown/unavailable, never a terminal game state.
	var live := {}
	if state.scene == "title":
		live = TitleDriver.observe_title_actions(_host)
		if not live.is_empty():
			live["scope"] = &"title"
	elif state.scene == "song_select":
		live = _song_offer()
	var actions := PackedStringArray()
	if not live.is_empty() and not live.targets.is_empty():
		actions = PackedStringArray(live.targets.keys())
		actions.sort()
		_pending = live
		_ticket = RefCounted.new()
	return {"ticket": _ticket, "state": state, "candidates": actions, "catalog_complete": false}


# Spend one ticket for one actual input attempt. Do not retry or retarget.
func submit(ticket: RefCounted, action: String) -> Dictionary:
	if _busy or ticket == null or ticket != _ticket:
		return {}
	var offer := _pending
	_pending = {}
	_ticket = null
	if not _same_session() or not offer.targets.has(action):
		return {}
	_busy = true
	var tree := _host.get_tree()
	var receiver: Array[Array] = []
	var cpu := {"seq": -1, "scene": -1, "pc": -1, "wipe": false}
	var canvas: CanvasWindow
	var start_witness: StartWitness
	if _acceptance_timing and _start_phase_timing and offer.scope == &"title" and action == "start":
		start_witness = StartWitness.new()
		start_witness.attach(_player, _vm, _same_session)
	if offer.scope == &"title" and _title_canvas_identity.is_valid():
		canvas = CanvasWindow.new()
		# Generated CPU coverage budget only; an idle CPU surface needn't submit.
		canvas.attach(_fb, _title_canvas_identity, CanvasWindow.MAX_FRAMES, CanvasWindow.MAX_ALLOWED_SAMPLE_GAP_US)
	var on_release := func(scope: StringName, received: String) -> void:
		if _same_session():
			var first_match: bool = receiver.is_empty() and scope == offer.scope and received == action
			var accepted_at := Time.get_ticks_usec() if _acceptance_timing and first_match else -1
			receiver.append([scope, received, _fb.perf_submit_sequence, accepted_at])
			if start_witness != null and first_match:
				start_witness.released(accepted_at)
			if canvas != null and first_match:
				canvas.mark_accepted() # provisional until the existing command/settled seal
	var on_submit := func(seq: int, stamp: int, image: Image) -> void:
		if _same_session() and image.get_size() == _fb.logical_size:
			cpu.seq = seq
			cpu.scene = _player.app_state
			cpu.pc = _vm.pc
			cpu.wipe = _player._page_wipe.active()
			if start_witness != null and receiver.size() == 1 and seq > receiver[0][2]:
				start_witness.submitted(stamp, _player.app_state)
	_forms.pointer_release_received.connect(on_release)
	_fb.canvas_submitted.connect(on_submit)
	var accepted := false
	if offer.scope == &"title":
		accepted = TitleDriver.submit_title_action(_host, offer, action).get("accepted") == action
	else:
		accepted = _submit_song(offer, action)
	_forms.pointer_release_received.disconnect(on_release)
	var result := {}
	if accepted and receiver.size() == 1 and receiver[0].slice(0, 2) == [offer.scope, action]:
		result = {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
		var deadline := Time.get_ticks_msec() + _settle_ms
		var saw_wipe := false
		var wipe_tail := -1
		while _same_session() and Time.get_ticks_msec() < deadline:
			var wipe := _player._page_wipe.active()
			saw_wipe = saw_wipe or wipe or bool(cpu.wipe)
			var current: bool = (cpu.seq > receiver[0][2] and cpu.seq == _fb.perf_submit_sequence
					and cpu.scene == _player.app_state and cpu.pc == _vm.pc)
			if current and cpu.wipe and wipe and _player._page_wipe._terminal_tick >= 0:
				wipe_tail = cpu.seq
			# A later normal redraw cannot stand in for the terminal wipe
			# delivery; receipt also needs the next input owner to unlock.
			if current and (not saw_wipe or wipe_tail >= 0 and (not cpu.wipe or cpu.seq == wipe_tail)):
				var state := _settled_state()
				if not state.is_empty():
					result = {"kind": "action", "accepted": action, "state": state}
					if _acceptance_timing and receiver[0][3] >= 0:
						# Only the separately verified release and settled CPU owner bound the span.
						var ready_us := Time.get_ticks_usec()
						result["acceptance_duration_us"] = ready_us - int(receiver[0][3])
						if start_witness != null and state == {"scene": "story_wait"}:
							result["start_phases"] = start_witness.snapshot(ready_us)
					if canvas != null:
						result["canvas_window"] = canvas.finish_settled(cpu.seq)
					break
			await tree.process_frame
	if start_witness != null:
		start_witness.detach()
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(on_submit):
		_fb.canvas_submitted.disconnect(on_submit)
	if canvas != null:
		canvas.cancel()
	_busy = false
	return result


func _settled_state() -> Dictionary:
	if _forms.owns_song_pointer():
		var code := _player.selected_song_code()
		if _player.extra_ui_renderer.has_submitted_song_projection(_fb, code):
			return {"scene": "song_select", "selection": code}
	if not TitleDriver._title_owner(_host, _player).is_empty():
		return {"scene": "title"}
	if TitleDriver._observed_title_branch(_host, _player, _player.app_state) == "story_wait":
		return {"scene": "story_wait"} # Observed stop; no invented successor offers.
	return {}


func _submit_song(offer: Dictionary, action: String) -> bool:
	var live := _song_offer()
	if live.is_empty() or live != offer:
		return false
	var logical: Vector2i = live.targets[action][0]
	var point: Vector2 = live.targets[action][1]
	var viewport := _viewport
	var ui := _player.extra_ui_renderer
	var motion := InputEventMouseMotion.new()
	motion.position = point
	viewport.push_input(motion, true)
	var hovered := _song_offer()
	# A normal hover may repaint, but may not change layout, owner, or choice.
	if hovered.get("owner") != live.owner or hovered.get("targets") != live.targets \
			or viewport.gui_get_hovered_control() != _fb or _player.song_sel_hovered != action:
		return false
	var results: Array[Array] = []
	var on_dispatch := func(received: String, result: String) -> void:
		results.append([received, result])
	_forms.song_pointer_dispatched.connect(on_dispatch)
	TitleDriver._title_button(viewport, point, true)
	var owned: bool = (_song_owner() == live.owner and _fb.screen_to_logical(point) == logical
		and viewport.gui_get_hovered_control() == _fb
		and ui.has_submitted_song_projection(_fb, _player.selected_song_code())
		and ui.captured_song_select() == action and ui.hit_test_song_select(logical) == action and results.is_empty())
	if owned:
		TitleDriver._title_button(viewport, point, false)
	elif _same_session() and _forms.owns_song_pointer():
		TitleDriver._title_button(viewport, point, false, true)
	_forms.song_pointer_dispatched.disconnect(on_dispatch)
	return owned and results == [[action, "ssel_" + action]]
