extends RefCounted
## One living owned Hy player. This is not a complete engine catalog.
## Only the owned wire's semantic projection can leave the child process.
const TitleDriver := preload("res://tools/runtime_compare/drivers/hy_start_wait.gd")
const FormInput := preload("res://engines/kogado_hy/hy_form_input.gd")
const HyTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const CanvasWindow := preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const StartWitness := preload("res://tools/runtime_compare/drivers/hy_start_phase_witness.gd")
const DialogueWitness := preload("res://tools/runtime_compare/drivers/hy_dialogue_witness.gd")
const ActionEvents := preload("res://tools/runtime_compare/drivers/hy_action_events.gd")
const LogicalMotion := preload("res://tools/runtime_compare/drivers/hy_logical_motion.gd")
const SONG_ACTIONS := ["back", "next", "exit"]
const CHOICE_ACTIONS := ["choose_0", "choose_1", "choose_2", "choose_3"]
const SETTLE_MS := 5000
const NATURAL_RETURN_MS := 7500 # Fixed passive window; never extends the overall accepted Play bound.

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
var _story_enabled: bool
var _story_timing: bool
var _story_renderer: HySurfaceRenderer
var _story_paint: Array = []
var _choice_scope := Callable()
var _choice_paint := {}
var _rhythm_enabled: bool
var _rhythm_paint: Array = []
var _capture_rhythm := Callable()
var _natural_return := false
var _album_enabled: bool
var _system_enabled: bool
var _action_events: bool
var _identity_drag := false
var _audio_starts: bool
var _audio_roles: bool
var _audio_bgm_current: bool
var _identity_source_sha := ""
var _identity_sources := {}
var _logical_motion := false


func _init(host: UrgalLauncher, title_canvas_identity := Callable(), settle_ms := SETTLE_MS,
		acceptance_timing := false, start_phase_timing := false, story_enabled := false, story_timing := false,
		rhythm_enabled := false, choice_scope := Callable(), capture_rhythm := Callable(),
		album_enabled := false, natural_return := false, action_events := false, identity_source_sha := "", identity_drag := false, audio_starts := false, logical_motion := false, audio_roles := false, audio_bgm_current := false) -> void:
	_host = host
	_title_canvas_identity = title_canvas_identity
	_settle_ms = settle_ms
	_acceptance_timing = acceptance_timing
	_start_phase_timing = start_phase_timing
	_story_enabled = story_enabled and not acceptance_timing
	_story_timing = story_timing and _story_enabled
	_rhythm_enabled = rhythm_enabled
	# Ordinary Album and Play offers can share a session. An active rhythm
	# measurement remains a separate, deliberately scoped experiment.
	_album_enabled = album_enabled and not _acceptance_timing and not _story_timing and not choice_scope.is_valid() \
		and not (_rhythm_enabled and (capture_rhythm.is_valid() or natural_return))
	_system_enabled = _album_enabled and _rhythm_enabled
	_action_events = action_events and _system_enabled
	_identity_source_sha = identity_source_sha if _system_enabled else ""
	_identity_drag = identity_drag and not _identity_source_sha.is_empty()
	_audio_starts = audio_starts and not _identity_source_sha.is_empty() and not _action_events
	_audio_roles = audio_roles and _audio_starts
	_audio_bgm_current = audio_bgm_current and _audio_starts
	_logical_motion = logical_motion and not _identity_source_sha.is_empty()
	# In-process trusted consumer only. No wire request selects this.
	if _rhythm_enabled and not _acceptance_timing and not _story_timing:
		_capture_rhythm = capture_rhythm
		_natural_return = natural_return and not _story_enabled
	# This scope is supplied by a trusted local profile binding, never by a
	# request/recording. It attests which authored sites can cross the wire.
	if _story_enabled and not _story_timing and not _rhythm_enabled:
		_choice_scope = choice_scope
	_player = host.active_player as KogadoHyMainPlayer if is_instance_valid(host) else null
	if _player != null and _player.is_inside_tree():
		_engine = _player.engine
		_vm = _engine.vm
		_fb = _player.framebuffer
		_viewport = _player.get_viewport()
		_forms = _player._forms
		if _story_enabled:
			_story_renderer = _player.surface_renderer
			_story_renderer.avg_cpu_submitted.connect(_story_submitted)


func detach_story() -> void:
	if _story_renderer != null and _story_renderer.avg_cpu_submitted.is_connected(_story_submitted):
		_story_renderer.avg_cpu_submitted.disconnect(_story_submitted)
	_story_paint.clear()
	_choice_paint.clear()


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
		if name not in SONG_ACTIONS and not (name == "play" and _rhythm_enabled \
				and _player.musicu_renderer.uses_authored_form and _engine.codec != null \
				and _player.free_play_songs().has(owner[3])):
			targets.erase(name)
	return {} if targets.is_empty() else {"scope": &"song_select", "owner": owner,
		"projection": _fb.submitted_input_projection, "targets": targets}


func _album_owner() -> Array:
	if not _album_enabled or not _same_session() or not _forms.owns_album_pointer():
		return []
	var ui := _player.extra_ui_renderer
	var page := _player.album_page
	return [Engine.get_process_frames(), ui.get_instance_id(), ui._album.input_layout_revision, page] \
		if ui.has_submitted_album_projection(_fb, page) else []


func _album_offer() -> Dictionary:
	var owner := _album_owner()
	if owner.is_empty():
		return {}
	var targets := _player.extra_ui_renderer.album_release_targets(_fb, owner[3])
	var retained_noops := {}
	var selected: String = HyExtraUiRenderer.ALBUM_PAGES[owner[3]]
	if targets.has(selected):
		# 452F50/452F64 return on the already selected page. The
		# ordinary release can independently close on its retained
		# projection. Full fresh-frame media episodes cannot use that.
		if _action_events:
			targets.erase(selected)
		else:
			retained_noops[selected] = _album_state(owner[3])
	return {"scope": &"album", "owner": owner, "projection": _fb.submitted_input_projection,
		"targets": targets, "retained_noops": retained_noops}


# MUSICU is entered before decode/Wait/curtain. A Free Play successor
# instead belongs to the running chart and its current owned audio request.
func _rhythm_owner() -> Array:
	if not _rhythm_enabled or not _same_session() or not _player.can_process() or not _forms._pointer_allowed() \
			or _player.app_state != _player.AppState.MUSICU or _player.musicu_return_to_avg or _player._page_wipe.active():
		return []
	var transport := _player._performance
	var chart := _engine.musicu
	if transport.pending or not transport.error.is_empty() or not transport.can_judge() \
			or not _player.audio_mgr.bgm_player.playing or chart == null or not chart.is_playing or chart.is_finished:
		return []
	return [transport._request, _player.musicu_song_code, chart.get_instance_id(), transport._generation]


# Proof comes from the ordinary AVG composition, not the script PC or a new render pass.
func _avg_input_ready() -> bool:
	return _story_enabled and _same_session() and _story_renderer == _player.surface_renderer \
		and _player.app_state == _player.AppState.AVG and _player.can_process() and _forms._pointer_allowed() \
		and not _player._page_wipe.active() and not _player._menu_owns_input() \
		and not _story_renderer.is_transition_active() and not _story_renderer.avg_has_capture() \
		and not _player.manual_mes_owns_input() and not _player.mode_switch_owns_input() \
		and not _player.avg_auto_mode and not _player.avg_skip_mode and not _forms.ctrl_skip_held() \
		and not _vm.halted and not _vm.revealing_text and _vm.pause_phase == _vm.Pause.NONE \
		and _vm.wait_timer_ms == 0 and not _vm.visibility_yield and not _vm.waiting_stage \
		and _vm.waiting_media == _vm.Media.NONE and not _vm.waiting_rhythm and not _vm.waiting_map \
		and _player.avg_mes_visible


func _story_vm_ready() -> bool:
	return _avg_input_ready() and _vm.click_wait_epoch > 0 and _vm.waiting_click \
		and not _vm.waiting_choice and _vm.active_choices.is_empty() and _vm.message_visible \
		and not _vm.message_buffer.is_empty() and _player.avg_visible_chars >= _vm.message_buffer.length()


func _story_state_matches(state: Dictionary) -> bool:
	return state.get("waiting_click") == true and state.get("mes_visible") == true \
		and state.get("novel_mode") == _vm.novel_mode and state.get("manual_mes_cut") == -1 \
		and state.get("mode_switch_input") == false and state.get("novel_panel_busy") == false \
		and state.get("message") == _vm.message_buffer \
		and int(state.get("visible_chars", -1)) >= _vm.message_buffer.length()


func _story_submitted(projection: int, state: Dictionary) -> void:
	_story_paint.clear()
	_choice_paint.clear()
	if _story_vm_ready() and projection > 0 and _fb.submitted_input_projection == projection \
			and _story_state_matches(state):
		_story_paint = [_vm.click_wait_epoch, projection]
	elif _choice_scope.is_valid():
		_choice_paint = _choice_witness(projection, state)


func _story_ready() -> bool:
	return _story_vm_ready() and not _player.avg_dirty and _story_paint == [
		_vm.click_wait_epoch, _fb.submitted_input_projection] and _fb.submitted_input_projection > 0 \
		and _story_state_matches(_player._presented_avg)


func _story_offer() -> Dictionary:
	if not _story_ready() or (_choice_scope.is_valid() and _choice_scope.call(_vm, {}).get("advance") != true):
		return {}
	var text_rect := _story_renderer.subwin_rect("NovelText" if _vm.novel_mode else "MesText")
	var visible := text_rect.intersection(Rect2i(Vector2i.ZERO, _fb.logical_size))
	if not visible.has_area():
		return {}
	var logical := visible.get_center()
	if _story_renderer.hit_test_avg(logical, _player._presented_avg).get("type") != "advance":
		return {}
	var target := _avg_pointer_target(logical)
	return {} if target.is_empty() else {"scope": &"story", "owner": [Engine.get_process_frames(), _vm.click_wait_epoch],
		"projection": _fb.submitted_input_projection, "targets": {"advance": target}}


func _avg_pointer_target(logical: Vector2i) -> Array:
	var box := _fb.get_global_rect()
	var size := Vector2(_fb.logical_size)
	var scale := minf(box.size.x / size.x, box.size.y / size.y)
	if scale <= 0.0:
		return []
	var point := box.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - size * 0.5) * scale
	return [logical, point] if _viewport.get_visible_rect().has_point(point) and _fb.screen_to_logical(point) == logical else []


func _choice_witness(projection: int, state: Dictionary) -> Dictionary:
	if not _avg_input_ready() or _vm.waiting_click or projection <= 0 or _fb.submitted_input_projection != projection \
			or state.get("waiting_click") != false or state.get("mode_switch_input") != false \
			or state.get("novel_panel_busy") != false or state.get("manual_mes_cut") != -1 \
			or state.get("choices") != _vm.active_choices:
		return {}
	var authored := _vm.authored_choice_wait()
	var panels := _story_renderer._avg_panels()
	if authored.is_empty() or not panels.authored or not panels.tree.visible("SelText"):
		return {}
	var site: String = _choice_scope.call(_vm, authored).get("site", "")
	return {} if site.is_empty() else {"wait": authored, "site": site, "projection": projection}


func _choice_ready() -> bool:
	return _choice_scope.is_valid() and not _choice_paint.is_empty() and not _player.avg_dirty \
		and _choice_witness(_fb.submitted_input_projection, _player._presented_avg) == _choice_paint


func _choice_offer() -> Dictionary:
	if not _choice_ready():
		return {}
	var panels := _story_renderer._avg_panels()
	var bounds := panels.tree.rect("SelText").intersection(Rect2i(Vector2i.ZERO, _fb.logical_size))
	var targets := {}
	for slot in CHOICE_ACTIONS.size():
		if (int(_choice_paint.wait.enabled_mask) & (1 << slot)) == 0:
			continue
		var row := panels._row(slot).intersection(bounds)
		if not row.has_area():
			continue
		var logical := row.get_center()
		if _story_renderer.hit_test_avg(logical, _player._presented_avg) != {"type": "choice", "index": slot}:
			continue
		var target := _avg_pointer_target(logical)
		if not target.is_empty():
			targets[CHOICE_ACTIONS[slot]] = target
	return {"scope": &"choice", "owner": [Engine.get_process_frames(), _choice_paint.wait, _choice_paint.site],
		"projection": _choice_paint.projection, "targets": targets}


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
	var live := _live_offer(state)
	var actions := PackedStringArray()
	if not live.is_empty() and not live.targets.is_empty():
		actions = PackedStringArray(live.targets.keys())
		actions.sort()
		_pending = live
		_ticket = RefCounted.new()
	return {"ticket": _ticket, "state": state, "candidates": actions, "catalog_complete": false}


func _live_offer(state: Dictionary) -> Dictionary:
	if state.is_empty():
		return {}
	var live := {}
	if state.scene == "title":
		live = TitleDriver.observe_title_actions(_host, _album_enabled, _system_enabled, not _identity_source_sha.is_empty())
		if not live.is_empty():
			live["scope"] = &"title"
	elif state.scene == "song_select":
		live = _song_offer()
	elif state.scene == "album":
		live = _album_offer()
	elif state.scene in ["config", "load", "ranking"]:
		return _system_offer(StringName(state.scene), not _identity_source_sha.is_empty())
	elif state.scene == "story_wait" and _story_enabled:
		# An actual manual VM wait is not a DFM button. Its ordinary
		# input offer keeps the semantic name in both profiles.
		return _story_offer()
	elif state.scene == "choice_wait" and _identity_source_sha.is_empty():
		live = _choice_offer()
	return _identity_projection(live) if not _identity_source_sha.is_empty() else live


func _identity_tree_admitted(tree: HyTree) -> bool:
	# Engine boot records the unique actual DFM source. No executable bytes,
	# path, callback address, or guessed alias is an action identity.
	var source := _engine.dfm_identity_source(tree.form_class)
	if source.is_empty():
		return false
	if not _identity_sources.has(source):
		var duplicates := {}
		var provenance := {}
		var forms := HyDfmLoader.scan_executable(source, duplicates, provenance)
		_identity_sources[source] = {"forms": forms, "duplicates": duplicates,
			"sha256": provenance.get("sha256", "")}
	var receipt: Dictionary = _identity_sources[source]
	return receipt.sha256 == _identity_source_sha and not receipt.duplicates.has(tree.form_class.to_lower()) \
		and receipt.forms.has(tree.form_class) and receipt.forms[tree.form_class] == _engine.get_dfm_form(tree.form_class)


func _identity_projection(live: Dictionary) -> Dictionary:
	if live.is_empty():
		return {}
	var tree: HyTree
	match live.scope:
		&"title": tree = _player.surface_renderer._title_layer("").tree
		&"album": tree = _player.extra_ui_renderer._album
		&"song_select": tree = _player.extra_ui_renderer._song
		_: return {}
	if not _identity_tree_admitted(tree):
		return {}
	var targets := {}
	var semantics := {}
	for name: String in live.targets.keys():
		var logical: Vector2i = live.targets[name][0]
		var identity := tree.field_identity(tree.hit_test(logical))
		if identity.is_empty() or targets.has(identity):
			continue
		targets[identity] = live.targets[name]
		semantics[identity] = name
	return {"scope": live.scope, "targets": targets, "semantics": semantics, "ordinary": live}


# A declared ordinary no-op may reuse only the *already submitted* view
# independently rebound at its real release and immediately afterwards.
# No scene/identifier is special here, and no render, pixel copy or fake
# canvas timestamp is requested. All other actions need fresh CPU paint.
func _retained_projection_sample(expected: Dictionary, action: String) -> Dictionary:
	if (not _same_session() or expected.is_empty() or _settled_state() != expected
			or _player._page_wipe.active() or _fb.submitted_input_projection <= 0
			or _fb.surface == null or not _fb.surface.is_valid() or _fb.texture == null):
		return {}
	var live := _live_offer(expected)
	var ordinary: Dictionary = live.get("ordinary", live)
	if (live.is_empty() or not live.targets.has(action)
			or ordinary.get("projection", -1) != _fb.submitted_input_projection):
		return {}
	return {"view": live, "sequence": _fb.perf_submit_sequence, "projection": _fb.submitted_input_projection,
		"frame": Engine.get_process_frames(), "surface": _fb.surface, "image": _fb.surface.image,
		"texture": _fb.texture, "pc": _vm.pc}


# Spend one ticket for one actual input attempt. Do not retry or retarget.
func submit(ticket: RefCounted, action: String) -> Dictionary:
	if _busy or ticket == null or ticket != _ticket:
		return {}
	var offer := _pending
	_pending = {}
	_ticket = null
	if not _same_session() or not offer.targets.has(action):
		return {}
	var accepted_name := action
	var identity := "" if _identity_source_sha.is_empty() or offer.scope == &"story" else action
	var identity_system: bool = not identity.is_empty() and offer.scope in [&"config", &"load", &"ranking"]
	var slider: bool = identity_system and offer.get("drags", {}).has(action)
	if not _identity_source_sha.is_empty() and _live_offer(_settled_state()) != offer:
		return {}
	# Sample the current slot only from the independently rebound ordinary
	# menu before any pointer delivery. Story/choice is outside this specific
	# menu playback domain, not an observed stopped track.
	var bgm_room: bool = offer.scope in [&"title", &"album", &"song_select", &"config", &"load", &"ranking"]
	var bgm_owner: HyAudioManager
	var bgm_presence: Variant = null
	var bgm_lost := [false]
	var bgm_exiting := func() -> void: bgm_lost[0] = true
	if _audio_bgm_current and bgm_room:
		bgm_owner = _player.audio_mgr
		if is_instance_valid(bgm_owner) and bgm_owner.get_parent() == _player and bgm_owner.is_inside_tree():
			bgm_owner.tree_exiting.connect(bgm_exiting)
			bgm_presence = bgm_owner.current_bgm_presence()
	if not identity.is_empty():
		if not identity_system:
			action = offer.semantics[identity]
			offer = offer.ordinary
	var noop_state: Dictionary = offer.get("retained_noops", {}).get(action, {})
	var noop := {"release": {}}
	_busy = true
	var tree := _host.get_tree()
	var receiver: Array[Array] = []
	var story := {"down": false, "text": false}
	var prior_click := _vm.click_wait_epoch
	var cpu := {"seq": -1, "scene": -1, "pc": -1, "wipe": false, "title_tail": -1}
	var ranking_exit: bool = identity_system and offer.scope == &"ranking" and offer.commands[action].action == "exit"
	var return_to_title: bool = (offer.scope == &"album" and action == "album_exit") or ranking_exit
	var title_return := _player._title_return if return_to_title else null
	var observe_title_tail := func(seq: int) -> void:
		if _same_session() and _player.app_state == _player.AppState.TITLE_RETURN and cpu.seq == seq \
				and receiver.size() == 1 and receiver[0].slice(0, 2) == [offer.scope, action] \
				and seq > receiver[0][2]:
			cpu.title_tail = seq
	var canvas: CanvasWindow
	var playing: bool = offer.scope == &"song_select" and action == "play"
	var request: int = _player._performance._request + 1 if playing else -1
	var selected: String = offer.owner[3] if playing else ""
	var musicu: HyMusicuRenderer = _player.musicu_renderer if playing else null
	_rhythm_paint.clear()
	var start_witness: StartWitness
	var dialogue_witness: DialogueWitness
	var event_window: ActionEvents
	if _action_events or _audio_starts:
		event_window = ActionEvents.new()
		event_window.attach(_player, _same_session, _audio_starts, _audio_roles)
	if _story_timing and offer.scope == &"story":
		dialogue_witness = DialogueWitness.new()
		dialogue_witness.attach(_player, _vm, _same_session)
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
			if first_match and not noop_state.is_empty():
				noop.release = _retained_projection_sample(noop_state, accepted_name)
			if event_window != null and first_match:
				event_window.accepted()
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
	var on_musicu := func(fb: UrgalFramebuffer, chart: HyMusicuController, seq: int) -> void:
		var live := _rhythm_owner()
		if not live.is_empty() and live[0] == request and live[1] == selected and _player.musicu_renderer == musicu \
				and fb == _fb and chart == _engine.musicu and receiver.size() == 1 \
				and receiver[0].slice(0, 2) == [&"song_select", "play"] and seq > receiver[0][2] and seq == cpu.seq:
			_rhythm_paint = [live, seq]
	var on_story := func(epoch: int) -> void:
		if _same_session() and story.down and epoch == offer.owner[1]:
			receiver.append([&"story", "advance", _fb.perf_submit_sequence, -1])
			if event_window != null:
				event_window.accepted()
			if dialogue_witness != null:
				dialogue_witness.consumed()
		else:
			receiver.append([&"unknown", "", -1, -1])
	var on_choice := func(epoch: int, slot: int) -> void:
		if _same_session() and story.down and epoch == offer.owner[1].epoch and CHOICE_ACTIONS.find(action) == slot:
			receiver.append([&"choice", action, _fb.perf_submit_sequence, -1])
			if event_window != null:
				event_window.accepted()
		else:
			receiver.append([&"unknown", "", -1, -1])
	var on_text := func(_speaker: String, text: String) -> void:
		if receiver.size() == 1 and receiver[0].slice(0, 2) == [&"story", "advance"] and not text.is_empty():
			story.text = true
			if dialogue_witness != null:
				dialogue_witness.emitted(text)
	if slider:
		_forms.system_field_drag_received.connect(on_release)
	elif identity_system:
		_forms.system_field_release_received.connect(on_release)
	else:
		_forms.pointer_release_received.connect(on_release)
	_fb.canvas_submitted.connect(on_submit)
	if musicu != null:
		musicu.musicu_cpu_submitted.connect(on_musicu)
	if title_return != null:
		title_return.terminal_title_submitted.connect(observe_title_tail)
	if offer.scope == &"story":
		_vm.click_wait_consumed.connect(on_story)
		_vm.dialogue_emitted.connect(on_text)
	var accepted := false
	var control_value := {}
	if offer.scope == &"title":
		accepted = TitleDriver.submit_title_action(_host, offer, action, _album_enabled, _system_enabled, identity).get("accepted") == action
	elif offer.scope == &"album":
		accepted = _submit_album(offer, action, identity)
	elif slider:
		control_value = _submit_slider(offer, action)
		accepted = not control_value.is_empty()
	elif offer.scope in [&"config", &"load", &"ranking"]:
		accepted = _submit_system(offer, action, identity_system)
	elif offer.scope == &"story":
		accepted = _submit_avg(offer, action, story, receiver, dialogue_witness)
		_vm.click_wait_consumed.disconnect(on_story)
	elif offer.scope == &"choice":
		_vm.choice_wait_consumed.connect(on_choice)
		accepted = _submit_avg(offer, action, story, receiver)
		_vm.choice_wait_consumed.disconnect(on_choice)
	else:
		accepted = _submit_song(offer, action, identity)
	if slider:
		_forms.system_field_drag_received.disconnect(on_release)
	elif identity_system:
		_forms.system_field_release_received.disconnect(on_release)
	else:
		_forms.pointer_release_received.disconnect(on_release)
	var result := {}
	var settlement_deadline := -1
	var supervisor_return := return_to_title and _same_session() and _player.app_state == _player.AppState.TITLE_RETURN
	var system_exit: bool = _identity_config_exit(offer.commands.get(action, {})) if identity_system \
		else action in ["config_exit", "load_exit"]
	var ranking_successor := _ranking_successor(offer.owner, offer.commands[action].action) \
		if identity_system and offer.scope == &"ranking" else {}
	if accepted and receiver.size() == 1 and receiver[0].slice(0, 2) == [offer.scope, action]:
		result = {"kind": "incomplete", "accepted": accepted_name, "reason": "successor_unobserved"}
		var deadline := Time.get_ticks_msec() + _settle_ms
		settlement_deadline = deadline
		var saw_wipe := false
		var wipe_tail := -1
		while _same_session() and Time.get_ticks_msec() < deadline:
			if playing and (_player._performance._request != request or _player.musicu_song_code != selected \
					or not _player._performance.error.is_empty()):
				break # The accepted release cannot certify a displaced or failed load.
			var wipe := _player._page_wipe.active()
			saw_wipe = saw_wipe or wipe or bool(cpu.wipe)
			# Last Noise pixels are submitted while the supervisor still owns
			# input. Only that exact canvas may seal this later Title unlock.
			var current_scene: bool = (cpu.title_tail == cpu.seq and _player.app_state == _player.AppState.TITLE) \
				if supervisor_return else cpu.scene == _player.app_state
			var current: bool = (cpu.seq > receiver[0][2] and cpu.seq == _fb.perf_submit_sequence
					and current_scene and cpu.pc == _vm.pc)
			if current and cpu.wipe and wipe and _player._page_wipe._terminal_tick >= 0:
				wipe_tail = cpu.seq
			# A later normal redraw cannot stand in for the terminal wipe
			# delivery; receipt also needs the next input owner to unlock.
			var retained: bool = (not current and not saw_wipe and canvas == null and not _action_events
				and not noop.release.is_empty() and noop.release.sequence == receiver[0][2]
				and _retained_projection_sample(noop_state, accepted_name) == noop.release)
			if retained or (current and (not saw_wipe or wipe_tail >= 0 and (not cpu.wipe or cpu.seq == wipe_tail))):
				var state := _settled_state()
				if (_album_enabled and offer.scope == &"title" and action == "album" and state != _album_state(0)) \
						or (offer.scope == &"album" and state != _album_successor(action)):
					await tree.process_frame
					continue
				if (_system_enabled and offer.scope == &"title" and action in ["config", "load"] and state.get("scene") != action) \
						or (offer.scope in [&"config", &"load"] and state.get("scene") != (
							"title" if system_exit else "config")):
					await tree.process_frame
					continue
				if (offer.scope == &"title" and action == "ranking" and state.get("scene") != "ranking") \
						or (offer.scope == &"ranking" and state != ranking_successor):
					await tree.process_frame
					continue
				if playing and state.get("scene") != "rhythm_ready":
					await tree.process_frame
					continue
				if offer.scope in [&"story", &"choice"]:
					var scene: String = state.get("scene", "")
					var is_dialogue := scene == "story_wait" and _story_ready() and _vm.click_wait_epoch > prior_click
					if is_dialogue and offer.scope == &"story" and not story.text:
						break # A wait without a newly emitted line is not a verified dialogue successor.
					# A newly painted menu need not emit dialogue; it does need a
					# new authored occurrence, not the pressed or hovered frame.
					var is_choice: bool = scene == "choice_wait" and _choice_ready() \
						and (offer.scope != &"choice" or _choice_paint.wait.epoch > offer.owner[1].epoch)
					if not is_dialogue and not is_choice:
						await tree.process_frame
						continue
				if not state.is_empty():
					result = {"kind": "action", "accepted": accepted_name, "state": state}
					if slider:
						result["control_value"] = control_value
					if _identity_drag:
						if offer.scope == &"config":
							result["config_before"] = _control_config_values(offer)
						if state.get("scene") == "config":
							result["config_after"] = _control_config_values(_system_offer(&"config", true))
					if event_window != null:
						result["action_events"] = (event_window.finish_retained(noop.release.sequence, noop.release.projection)
							if retained else event_window.finish(cpu.seq))
						event_window.detach()
						event_window = null
					if _acceptance_timing and receiver[0][3] >= 0:
						# Only the separately verified release and settled CPU owner bound the span.
						var ready_us := Time.get_ticks_usec()
						result["acceptance_duration_us"] = ready_us - int(receiver[0][3])
						if start_witness != null and state == {"scene": "story_wait"}:
							result["start_phases"] = start_witness.snapshot(ready_us)
					if dialogue_witness != null:
						result.merge(dialogue_witness.snapshot(Time.get_ticks_usec()))
					if canvas != null:
						result["canvas_window"] = canvas.finish_settled(cpu.seq)
					break
			await tree.process_frame
	if playing and result.get("kind") == "action" and not _natural_return and _capture_rhythm.is_valid():
		# Keep the same owner, ordinary frames, and audio clock running.
		# A sidecar belongs to this Play; it is never another pipe command.
		var one_shot := _capture_rhythm
		_capture_rhythm = Callable() # The receipt must not cause a retained callback/witness cycle or a second window.
		var emission: Variant = await one_shot.call(self)
		var evidence: Dictionary = emission if typeof(emission) == TYPE_DICTIONARY else {"status": "not_run", "reason": "invalid_window"}
		if _settled_state() != result.state:
			result = {"kind": "incomplete", "accepted": accepted_name, "reason": "successor_unobserved"}
		result["rhythm_window"] = evidence
	if playing and result.get("kind") == "action" and _natural_return:
		var returned := await _observe_natural_return(tree, result.state, _capture_rhythm)
		if returned.is_empty():
			result = {"kind": "incomplete", "accepted": accepted_name, "reason": "successor_unobserved"}
		else:
			result.merge(returned, true)
	if _logical_motion and result.get("kind") == "action":
		result["logical_motion"] = {"status": "not_applicable"}
		if result.state.get("scene") == "story_wait" or result.state.get("scene") == "rhythm_ready":
			result["logical_motion"] = await _capture_logical_motion() if result.state.scene == "story_wait" else await _capture_natural_judgment(settlement_deadline)
			if _settled_state() != result.state:
				result = {"kind": "incomplete", "accepted": accepted_name, "reason": "successor_unobserved"}
	if _audio_bgm_current and result.get("kind") == "action" and result.get("action_events", {}).get("status") in ["observed", "unverified"]:
		var presence := {"status": "not_applicable"} if not bgm_room else {"status": "unverified"}
		if bgm_room and typeof(bgm_presence) == TYPE_BOOL and not bgm_lost[0] and _same_session() \
				and is_instance_valid(bgm_owner) and bgm_owner == _player.audio_mgr \
				and bgm_owner.is_inside_tree() and not bgm_owner.is_queued_for_deletion() and bgm_owner.get_parent() == _player:
			presence = {"status": "observed", "playing": bgm_presence}
		result["action_events"]["bgm_current"] = presence
	if is_instance_valid(bgm_owner) and bgm_owner.tree_exiting.is_connected(bgm_exiting):
		bgm_owner.tree_exiting.disconnect(bgm_exiting)
	if offer.scope == &"story" and _vm.dialogue_emitted.is_connected(on_text):
		_vm.dialogue_emitted.disconnect(on_text)
	if dialogue_witness != null:
		dialogue_witness.detach()
	if start_witness != null:
		start_witness.detach()
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(on_submit):
		_fb.canvas_submitted.disconnect(on_submit)
	if musicu != null:
		musicu.musicu_cpu_submitted.disconnect(on_musicu)
	if title_return != null:
		title_return.terminal_title_submitted.disconnect(observe_title_tail)
	if canvas != null:
		canvas.cancel()
	if event_window != null:
		event_window.detach()
	_busy = false
	return result


static func _natural_unverified(reason: String) -> Dictionary:
	# Only a finite owner/receipt refusal category leaves this child. Never
	# report clock positions, chart rows, keys, media or an unclosed sample.
	return {"status": "unverified", "reason": reason}


static func _natural_absence_reason(chart: HyMusicuController, entry_scope: int, clock_advanced: bool,
		judgment_changed := false) -> String:
	# A passive window cannot silently infer a late opportunity after an
	# independently changed manual judgment count (even if other notes remain).
	if judgment_changed:
		return "manual_timeout_state_changed"
	if not clock_advanced:
		return "clock_stalled"
	var remaining := chart.pending_manual_timeout_scope(chart._judgment_start)
	if remaining == HyMusicuController.ManualTimeoutScope.WITHIN:
		return "manual_timeout_due_unobserved"
	if remaining == HyMusicuController.ManualTimeoutScope.NONE:
		return "no_pending_manual_timeout" if entry_scope == remaining else "manual_timeout_state_changed"
	if entry_scope == HyMusicuController.ManualTimeoutScope.NONE:
		return "manual_timeout_state_changed"
	# The ordinary Wave cursor can reach a deadline while the previous
	# crossing interval is still open for input. This is not a missing MISS.
	if chart.pending_manual_timeout_scope(chart.current_pcm_pos) == HyMusicuController.ManualTimeoutScope.WITHIN:
		return "manual_timeout_crossing_unsettled"
	# A wall-time bound is not proof of audio/Timer clock delivery. Separate
	# a pending expiry beyond the nominal window from one not reached by
	# the actual clock. Neither classification is a timing comparison.
	return "manual_timeout_beyond_window" if entry_scope == HyMusicuController.ManualTimeoutScope.BEYOND \
		else "manual_timeout_clock_short"


static func _natural_window_deadline(settlement_deadline: int, now: int) -> int:
	# The original maximum remains settlement + the existing passive window.
	return mini(settlement_deadline + NATURAL_RETURN_MS, now + NATURAL_RETURN_MS)


func _capture_natural_judgment(settlement_deadline: int) -> Dictionary:
	# Same ordinary Play owner, no extra input or chart-row selection.
	var owner := _rhythm_owner()
	if owner.is_empty() or settlement_deadline < 0:
		return _natural_unverified("owner_unverified")
	var chart := _engine.musicu
	var renderer := _player.musicu_renderer
	var transport := _player._performance
	if chart.full_auto:
		return _natural_unverified("automatic_performance")
	if renderer == null:
		return _natural_unverified("renderer_unavailable")
	var same_owner := func() -> bool:
		return _rhythm_owner() == owner and _engine.musicu == chart and not chart.full_auto \
			and _player.musicu_renderer == renderer and _player._performance == transport
	var entry_counts := chart.counts.duplicate()
	var expected_counts := entry_counts.duplicate()
	expected_counts[HyMusicuController.Judgment.MISS] += 1
	var receipt := {"sample": {}, "prior_seq": -1, "closed": false, "invalid": false, "reason": ""}
	var reject := func(reason: String) -> void:
		receipt.invalid = true
		receipt.reason = reason
	var receive := func(tier: int, before: Array, after: Array) -> void:
		if receipt.closed or receipt.invalid:
			return
		if not same_owner.call():
			reject.call("owner_changed")
			return
		if not receipt.sample.is_empty():
			reject.call("multiple_before_submit")
			return
		if chart.counts != expected_counts:
			reject.call("manual_timeout_state_changed")
			return
		if tier != HyMusicuController.Judgment.MISS or before.size() != 3 \
				or after != [chart.score, chart.gauge, chart.streak]:
			reject.call("signal_unverified")
			return
		# The actual ordinary natural branch has already called its clef
		# reaction. This is the logical phase, not the renderer's image.
		var clef: Variant = chart.clef_phase if 0 <= chart.clef_phase and chart.clef_phase <= 6 else null
		receipt.sample = {"ordinal": 1, "tier": tier, "before": before.duplicate(), "after": after.duplicate(), "clef": clef}
		receipt.prior_seq = _fb.perf_submit_sequence
	var painted := func(framebuffer: UrgalFramebuffer, source: HyMusicuController, seq: int) -> void:
		if receipt.closed or receipt.invalid or receipt.sample.is_empty():
			return
		if not same_owner.call():
			reject.call("owner_changed")
			return
		if framebuffer != _fb or source != chart or seq <= receipt.prior_seq \
				or seq != _fb.perf_submit_sequence or renderer.curtain != null:
			reject.call("paint_unverified")
			return
		receipt.closed = true
	chart.natural_miss_committed.connect(receive)
	renderer.musicu_cpu_submitted.connect(painted)
	var entry_pcm := chart.current_pcm_pos
	var nominal_horizon := entry_pcm + int(NATURAL_RETURN_MS * HyMusicuController.AUDIO_UNITS_PER_SEC / 1000)
	var entry_scope := chart.pending_manual_timeout_scope(nominal_horizon)
	var clock_advanced := false
	var now := Time.get_ticks_msec()
	# The first CPU submission can precede an eligible natural timeout by
	# a long intro. Use only the *remaining* accepted action settlement
	# budget to reach ordinary clock eligibility, not an additional wait.
	# Observe the actual signal and paint throughout; never seek, pick a
	# chart row, suppress a commit, or manufacture clock progress.
	# The native grace defines the actual manual judgment phase. An
	# event just inside a wall-duration-sized *future* horizon still has
	# no slack for ordinary PCM/Timer delivery or its closed paint.
	var phase := chart.pending_manual_timeout_scope(entry_pcm + HyMusicuController.WIN_BAD)
	var awaiting_eligibility := phase == HyMusicuController.ManualTimeoutScope.BEYOND and now < settlement_deadline
	var deadline := settlement_deadline if awaiting_eligibility else _natural_window_deadline(settlement_deadline, now)
	var progress_deadline := now + NATURAL_RETURN_MS
	var last_pcm := entry_pcm
	while same_owner.call() and not receipt.closed and not receipt.invalid and Time.get_ticks_msec() < deadline:
		await _host.get_tree().process_frame
		now = Time.get_ticks_msec()
		if not same_owner.call() or receipt.closed or receipt.invalid:
			break
		clock_advanced = clock_advanced or chart.current_pcm_pos > entry_pcm
		if chart.current_pcm_pos < last_pcm or (receipt.sample.is_empty() and chart.counts != entry_counts):
			reject.call("manual_timeout_state_changed")
			break
		if awaiting_eligibility and receipt.sample.is_empty() and now < deadline:
			if chart.current_pcm_pos > last_pcm:
				progress_deadline = now + NATURAL_RETURN_MS
				var scope := chart.pending_manual_timeout_scope(chart.current_pcm_pos + HyMusicuController.WIN_BAD)
				if scope == HyMusicuController.ManualTimeoutScope.WITHIN:
					awaiting_eligibility = false
					entry_scope = scope
					entry_pcm = chart.current_pcm_pos
					clock_advanced = false
					deadline = _natural_window_deadline(settlement_deadline, now)
				elif scope == HyMusicuController.ManualTimeoutScope.NONE:
					reject.call("manual_timeout_state_changed")
					break
			if awaiting_eligibility and now >= progress_deadline:
				reject.call("clock_stalled")
				break
		last_pcm = chart.current_pcm_pos
	if chart.natural_miss_committed.is_connected(receive):
		chart.natural_miss_committed.disconnect(receive)
	if is_instance_valid(renderer) and renderer.musicu_cpu_submitted.is_connected(painted):
		renderer.musicu_cpu_submitted.disconnect(painted)
	if not same_owner.call():
		return _natural_unverified("owner_changed")
	if receipt.invalid:
		return _natural_unverified(receipt.reason)
	if not receipt.closed:
		if receipt.sample.is_empty():
			return _natural_unverified(_natural_absence_reason(chart, entry_scope, clock_advanced,
				chart.counts != entry_counts))
		return _natural_unverified("paint_unclosed")
	if Time.get_ticks_msec() >= deadline:
		return _natural_unverified("deadline")
	return {"status": "observed", "natural": receipt.sample}


func _capture_logical_motion() -> Dictionary:
	var evidence := {"status": "observed", "samples": {}, "paint": "unverified", "delivery": "admission_refused"}
	if not _story_ready():
		return evidence
	if _story_renderer.logical_motion_observer.is_valid() \
			or _story_renderer.logical_clock_paint_observer.is_valid():
		evidence.delivery = "observer_unavailable"
		return evidence
	evidence.delivery = "window_unobserved"
	var epoch := _vm.click_wait_epoch
	var eligible := func() -> bool: return _story_vm_ready() and _vm.click_wait_epoch == epoch
	var reader := LogicalMotion.new(_player, eligible)
	_story_renderer.logical_motion_observer = reader.observe
	_story_renderer.logical_clock_paint_observer = reader.observe_clock_paint
	_fb.canvas_submitted.connect(reader.submitted_canvas)
	_story_renderer.avg_cpu_submitted.connect(reader.submitted_avg)
	# Opposite phases occur every 15 delivered AVG ticks. Wait on the
	# ordinary loop, not an artificial clock, paint, or interaction.
	var deadline := Time.get_ticks_msec() + 1400
	while eligible.call() and not reader.done and Time.get_ticks_msec() < deadline:
		await _host.get_tree().process_frame
	if is_instance_valid(_story_renderer):
		if _story_renderer.logical_motion_observer == reader.observe:
			_story_renderer.logical_motion_observer = Callable()
		if _story_renderer.logical_clock_paint_observer == reader.observe_clock_paint:
			_story_renderer.logical_clock_paint_observer = Callable()
		if _story_renderer.avg_cpu_submitted.is_connected(reader.submitted_avg):
			_story_renderer.avg_cpu_submitted.disconnect(reader.submitted_avg)
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(reader.submitted_canvas):
		_fb.canvas_submitted.disconnect(reader.submitted_canvas)
	if eligible.call() and reader.delivery_closed:
		if reader.observed:
			evidence.samples = reader.samples
			evidence.paint = reader.paint
		evidence.delivery = ("closed_unqualified" if evidence.samples.is_empty() and evidence.paint == "unverified"
			else "closed_observed")
	return evidence


# An opt-in generated observation inside Play, never a new action. Keep
# the main thread running: parking at rhythm_ready would lose both frames
# and provenance of the live audio clock.
func _observe_natural_return(tree: SceneTree, ready: Dictionary, capture := Callable()) -> Dictionary:
	var live := _rhythm_owner()
	if live.is_empty() or ready != {"scene": "rhythm_ready", "selection": live[1]}:
		return {}
	var transport := _player._performance
	var chart := _engine.musicu
	var renderer := _player.musicu_renderer
	var audio := transport._track
	var end := Time.get_ticks_msec() + NATURAL_RETURN_MS
	if chart.duration_pcm <= chart.current_pcm_pos or chart.duration_pcm - chart.current_pcm_pos \
			> 6 * HyMusicuController.AUDIO_UNITS_PER_SEC:
		return {}
	var start_seq := _fb.perf_submit_sequence
	var evidence := {"end_seq": -1, "score": -1, "gauge": -1, "selector": [], "delivered": []}
	var same_player := func() -> bool:
		return _same_session() and _player._performance == transport and _engine.musicu == chart \
			and _player.musicu_renderer == renderer and _player.musicu_song_code == live[1] \
			and not _player.musicu_return_to_avg
	var returned_owner := func() -> bool:
		# The normal MUSICU departure retires the exact completed request.
		# Another begin/retire or another player is not this return.
		return same_player.call() and transport._request == int(live[0]) + 1 \
			and not transport.pending and transport.error.is_empty() and transport._track == null \
			and _forms.owns_song_pointer() and _player.selected_song_code() == live[1]
	var finished := func(fb: UrgalFramebuffer, source: HyMusicuController, seq: int) -> void:
		if not same_player.call() or transport._request != live[0] \
				or evidence.end_seq >= 0 or fb != _fb or source != chart \
				or seq <= start_seq or seq != _fb.perf_submit_sequence or renderer.curtain != null \
				or _player.app_state != _player.AppState.MUSICU or not transport.can_judge() \
				or transport._generation != live[3] or transport._track != audio or not chart.is_finished \
				or chart.is_playing or chart.current_pcm_pos < chart.duration_pcm:
			return
		# A truncated stream cannot certify a silent pass over chart rows.
		var authored_end := chart.duration_pcm - 3 * HyMusicuController.AUDIO_UNITS_PER_SEC
		if audio == null or roundi(audio.get_length() * HyMusicuController.AUDIO_UNITS_PER_SEC) < authored_end:
			return
		evidence.end_seq = seq
		evidence.score = chart.score
		evidence.gauge = chart.gauge
	var selector := func(seq: int, _when: int, image: Image) -> void:
		if returned_owner.call() and evidence.end_seq >= 0 and seq > int(evidence.end_seq) \
				and image.get_size() == _fb.logical_size \
				and _player.extra_ui_renderer.has_submitted_song_projection(_fb, live[1]):
			evidence.selector = [seq, _fb.submitted_input_projection]
	var receive := func(request: int, source: HyMusicuController, result: Dictionary) -> void:
		var drawn := [_fb.perf_submit_sequence, _fb.submitted_input_projection] if returned_owner.call() else []
		if request == live[0] and source == chart and evidence.end_seq >= 0 and not drawn.is_empty() \
				and evidence.selector == drawn and drawn[1] > 0 \
				and result.get("aborted") == false and typeof(result.get("score")) == TYPE_INT \
				and result.score == evidence.score and result.get("gauge") == evidence.gauge \
				and result.get("note_count") == chart.notes.size() and evidence.delivered.is_empty():
			evidence.delivered = drawn
	renderer.musicu_cpu_submitted.connect(finished)
	_fb.canvas_submitted.connect(selector)
	transport.result_delivered.connect(receive)
	# All natural-end observers must be armed before awaiting the live media.
	# A complete media window alone cannot establish the result or next offer.
	var media: Variant = await capture.call(self) if capture.is_valid() else null
	while same_player.call() and transport._request == live[0] and _player.app_state == _player.AppState.MUSICU \
			and transport.error.is_empty() and Time.get_ticks_msec() < end:
		await tree.process_frame
	var settled := {}
	if Time.get_ticks_msec() < end and returned_owner.call() and not evidence.delivered.is_empty() \
			and evidence.delivered == [_fb.perf_submit_sequence, _fb.submitted_input_projection]:
		var state := _settled_state()
		if state == {"scene": "song_select", "selection": live[1]} and not _song_offer().is_empty():
			settled = state
	if transport.result_delivered.is_connected(receive):
		transport.result_delivered.disconnect(receive)
	renderer.musicu_cpu_submitted.disconnect(finished)
	if is_instance_valid(_fb):
		_fb.canvas_submitted.disconnect(selector)
	if settled.is_empty():
		return {}
	var returned := {"state": settled}
	if capture.is_valid():
		returned["rhythm_window"] = media
	return returned


static func _album_state(page: int) -> Dictionary:
	return {"scene": "album", "selection": "page_%d" % (page + 1)}


static func _album_successor(action: String) -> Dictionary:
	return {"scene": "title"} if action == "album_exit" else _album_state(HyExtraUiRenderer.ALBUM_PAGES.find(action))


static func _ranking_state(rank: int, page: int, count: int) -> Dictionary:
	return {"scene": "ranking", "selection": "rank_%d_page_%d_of_%d" % [rank, page, count]}


static func _ranking_successor(owner: Array, action: String) -> Dictionary:
	var rank: int = owner[2]
	var page: int = owner[3]
	match action:
		"exit": return {"scene": "title"}
		"back": page -= 1
		"next": page += 1
		_:
			rank = ["easy", "normal", "hard"].find(action)
			page = 0
	return _ranking_state(rank, page, owner[4])


func _system_tree(scope: StringName) -> HyTree:
	if scope == &"ranking":
		return _player.extra_ui_renderer.ranking.tree
	var ui := _player.system_ui_renderer
	return ui.config_layout.tree if scope == &"config" else ui.save_layout.tree


func _system_owner(scope: StringName) -> Array:
	if not _system_enabled or not _same_session() or not _forms.owns_system_pointer(scope):
		return []
	var ui := _player.system_ui_renderer
	var tree := _system_tree(scope)
	if scope == &"ranking":
		var ranking := _player.extra_ui_renderer.ranking
		return [Engine.get_process_frames(), tree.get_instance_id(), ranking.rank, ranking.page, ranking.page_count] \
			if not _identity_source_sha.is_empty() and ranking.has_submitted_projection(_fb, _player.system_data) else []
	if scope == &"config":
		if not ui.has_submitted_config_projection(_fb, _player.config_state):
			return []
		var owner := [Engine.get_process_frames(), tree.get_instance_id(), _player.config_state.bgm_vol]
		if not _identity_source_sha.is_empty():
			owner.append(_player.config_state.to_dict())
		return owner
	return [Engine.get_process_frames(), tree.get_instance_id(), _player.save_scroll_top, _player.save_selected_slot] \
		if ui.has_submitted_load_projection(_fb, _player.save_scroll_top, _player.save_selected_slot) else []


func _system_command(scope: StringName, id: String) -> Dictionary:
	var ui := _player.system_ui_renderer
	if scope == &"ranking":
		var ranking := _player.extra_ui_renderer.ranking
		var action: String = ranking.ACTIONS.get(id, "")
		return {"type": "ranking", "action": action} if ranking.can_activate(action) else {}
	return ui.config_layout._command(id, 0) if scope == &"config" else ui.save_layout._command(id, _player.save_scroll_top)


func _system_hit(scope: StringName, logical: Vector2i) -> Dictionary:
	if scope == &"ranking":
		return _system_command(scope, _system_tree(scope).hit_test(logical))
	var ui := _player.system_ui_renderer
	return ui.hit_test_config(logical) if scope == &"config" else ui.hit_test_save_load(logical, _player.save_scroll_top, false)


# Local command families, not a second table of concrete control names.
# Display actions request a host fullscreen/window change; those and Load
# saved slots are outside the admitted owned input scope.
static func _identity_system_command(scope: StringName, hit: Dictionary) -> bool:
	if scope == &"load":
		return hit.get("type") == "close"
	if scope == &"ranking":
		return hit.get("type") == "ranking"
	if scope != &"config":
		return false
	if hit.get("type") == "slider_step":
		return not String(hit.get("id", "")).is_empty() and int(hit.get("delta", 0)) != 0
	if hit.get("type") != "button" or not hit.has("val") or hit.get("group") == "disp":
		return false
	if hit.get("group") == "action":
		return hit.val in ["sys_default", "adv_default", "music_default", "exit"]
	return not String(hit.get("group", "")).is_empty()


static func _identity_config_exit(hit: Dictionary) -> bool:
	return hit.get("type") == "close" or (hit.get("type") == "button" and hit.get("group") == "action" and hit.get("val") == "exit")


# Derive the expected local command result and config value snapshot from
# the existing product model. This is local behavior, not native parity.
static func _identity_config_expected(hit: Dictionary, current: HyConfigState) -> Dictionary:
	var cfg := HyConfigState.new()
	cfg.from_dict(current.to_dict())
	var result := ""
	if hit.get("type") == "close":
		result = "save_close"
	elif hit.get("type") == "slider_step":
		if hit.id == "auto_delay":
			cfg.step_auto_delay(hit.delta)
		else:
			cfg.set_slider_value(hit.id, cfg.get_slider_value(hit.id) + int(hit.delta))
		result = "cfg_slider_" + String(hit.id)
	elif hit.get("type") == "button":
		if hit.group == "action":
			match hit.val:
				"sys_default": cfg.reset_system_defaults()
				"adv_default": cfg.reset_adv_defaults()
				"music_default": cfg.reset_music_defaults()
				"exit": pass
			result = "cfg_" + String(hit.val)
		else:
			cfg.set_group_value(hit.group, int(hit.val))
			result = "cfg_" + String(hit.id)
	return {"result": result, "settings": cfg.to_dict(), "bgm": cfg.bgm_vol}


# Derive a two-point ordinary drag from the current authored track's
# independent local knob travel. Never turn a panel into a release button.
func _slider_plan(id: String, command: Dictionary) -> Dictionary:
	var layout := _player.system_ui_renderer.config_layout
	var tree: HyTree = layout.tree
	var sid: String = command.id
	if not tree.interactive(id) or tree.node(id).get("class") != "THyRGBPanel" \
			or tree.event_name(id, "OnMouseDown").is_empty() or tree.event_name(id, "OnMouseMove").is_empty() \
			or not tree.event_name(id, "OnClick").is_empty() or not tree.event_name(id, "OnMouseUp").is_empty() \
			or layout.rect(sid) != tree.rect(id):
		return {}
	var rect := tree.rect(id)
	var travel := rect.size.x - 9
	if not rect.has_area() or travel < 4:
		return {}
	var lo := layout.value_at(sid, rect.position.x + 4)
	var hi := layout.value_at(sid, rect.position.x + 4 + travel)
	var maximum := maxi(lo, hi)
	if maximum not in [100, 5000] or mini(lo, hi) != 0:
		return {}
	var src := _player.surface_renderer.load_surface(tree.node(id).state.asset)
	var tile := HyTree.sprite_tile(src, tree.node(id).state)
	if not tile.has_area() or not src.image.get_region(tile).get_used_rect().has_area():
		return {}
	var start := Vector2i(rect.position.x + 4 + int(travel / 4), rect.get_center().y)
	var finish := Vector2i(rect.position.x + 4 + int(travel * 3 / 4), rect.get_center().y)
	var start_target := _avg_pointer_target(start)
	var finish_target := _avg_pointer_target(finish)
	if start_target.is_empty() or finish_target.is_empty() or tree.hit_test(start) != id or tree.hit_test(finish) != id:
		return {}
	var first := layout.hit_test(start)
	var last := layout.hit_test(finish)
	if first.get("type") != "slider_set" or last.get("type") != "slider_set" or first.get("id") != sid \
			or last.get("id") != sid or first.value == last.value:
		return {}
	return {"start": start_target, "finish": finish_target, "first": first.value, "last": last.value,
		"maximum": maximum, "inverse": lo != 0, "before": _player.config_state.get_slider_value(sid),
		"revision": tree.input_layout_revision, "command": first}


# Reuse the same component-tree input projection used by Album/Song.
# The legacy semantic subset and raw authored identities share the picker.
func _control_config_values(offer: Dictionary) -> Array[Dictionary]:
	var drags: Dictionary = offer.get("drags", {})
	var names := drags.keys()
	names.sort()
	var values: Array[Dictionary] = []
	for field: String in names:
		var plan: Dictionary = drags[field]
		# This is the actual stored value at the independently bound
		# current offer, not the requested slider coordinate or callback.
		values.append({"name": field, "value": plan.before, "maximum": plan.maximum, "inverse": plan.inverse})
	return values


func _system_offer(scope: StringName, identities := false) -> Dictionary:
	var owner := _system_owner(scope)
	if owner.is_empty():
		return {}
	var tree := _system_tree(scope)
	if not tree.capture.is_empty() or identities and not _identity_tree_admitted(tree):
		return {}
	var bindings := {}
	var commands := {}
	var drags := {}
	for id: String in tree.order:
		var hit := _system_command(scope, id)
		if identities and _identity_drag and scope == &"config" and hit.get("type") == "slider_set":
			var field := tree.field_identity(id, "THyRGBPanel")
			var plan := _slider_plan(id, hit)
			if not field.is_empty() and not plan.is_empty():
				drags[field] = plan
			continue
		var action := FormInput.system_release_action(scope, hit)
		if identities:
			action = tree.field_identity(id) if _identity_system_command(scope, hit) else ""
		elif action == "bgm_lower" and owner[2] <= 0 or action == "bgm_raise" and owner[2] >= 100:
			continue
		if not action.is_empty():
			bindings[id] = action
			if identities:
				commands[action] = hit
	var targets := _player.extra_ui_renderer._form_release_targets(tree, _fb, bindings)
	for action: String in targets.keys():
		var logical: Vector2i = targets[action][0]
		var id: String = tree.hit_test(logical)
		var state: Dictionary = tree.node(id).state
		var src := _player.surface_renderer.load_surface(state.asset)
		var tile := HyTree.sprite_tile(src, state)
		var index: int = tree.frame(id)
		var hit := _system_hit(scope, logical)
		var matched: bool = tree.field_identity(id) == action and hit == commands.get(action) if identities \
			else FormInput.system_release_action(scope, hit) == action
		if not matched or not tile.has_area() or index < 0 or index >= state.blocks:
			targets.erase(action)
			continue
		tile.position.y += index * tile.size.y
		tile.size = tile.size.min(tree.rect(id).size)
		if not src.image.get_region(tile).get_used_rect().has_area():
			targets.erase(action)
	if not drags.is_empty():
		for field: String in drags:
			targets[field] = drags[field].start
			commands[field] = drags[field].command
	var offer := {"scope": scope, "owner": owner, "projection": _fb.submitted_input_projection, "targets": targets}
	if identities:
		offer["commands"] = commands
		if _identity_drag:
			offer["drags"] = drags
	return offer


func _submit_system(offer: Dictionary, action: String, identities := false) -> bool:
	var scope: StringName = offer.scope
	var live := _system_offer(scope, identities)
	if live != offer:
		return false
	var logical: Vector2i = live.targets[action][0]
	var point: Vector2 = live.targets[action][1]
	var motion := InputEventMouseMotion.new()
	motion.position = point
	_viewport.push_input(motion, true)
	var hovered := _system_offer(scope, identities)
	if hovered.get("owner") != live.owner or hovered.get("targets") != live.targets \
			or (identities and hovered.get("commands") != live.commands) \
			or _viewport.gui_get_hovered_control() != _fb or _fb.screen_to_logical(point) != logical:
		return false
	var tree := _system_tree(scope)
	var results: Array[Array] = []
	var on_dispatch := func(received_scope: StringName, received: String, result: String) -> void:
		results.append([received_scope, received, result])
	var expected_identity := _identity_config_expected(live.commands[action], _player.config_state) \
		if identities and scope != &"ranking" else {}
	var receipt_signal: Signal = _forms.system_field_dispatched if identities else _forms.system_pointer_dispatched
	receipt_signal.connect(on_dispatch)
	TitleDriver._title_button(_viewport, point, true)
	var hit := _system_hit(scope, logical)
	var matched: bool = tree.field_identity(tree.capture) == action and hit == live.commands[action] if identities \
		else FormInput.system_release_action(scope, hit) == action
	var owned: bool = (_system_owner(scope) == live.owner and tree == _system_tree(scope) \
		and _viewport.gui_get_hovered_control() == _fb and _fb.screen_to_logical(point) == logical \
		and not tree.capture.is_empty() and tree.capture == tree.hit_test(logical) and results.is_empty() and matched)
	if owned:
		TitleDriver._title_button(_viewport, point, false)
	elif _same_session() and _forms.owns_system_pointer(scope):
		TitleDriver._title_button(_viewport, point, false, true)
	receipt_signal.disconnect(on_dispatch)
	if identities:
		if scope == &"ranking":
			return owned and results == [[scope, action, "ranking_" + String(live.commands[action].action)]]
		return owned and results == [[scope, action, expected_identity.result]] \
			and _player.config_state.to_dict() == expected_identity.settings \
			and _player.audio_mgr._bgm_master == expected_identity.bgm
	var expected := "save_close" if action == "load_exit" else ("cfg_exit" if action == "config_exit" else "cfg_slider_bgm_vol")
	if not owned or results != [[scope, action, expected]]:
		return false
	if action in ["bgm_lower", "bgm_raise"]:
		var wanted := clampi(int(live.owner[2]) + (1 if action == "bgm_raise" else -1), 0, 100)
		# The actual application must consume the slider value. This is a
		# logical gain target receipt, not an audio sample/parity claim.
		return _player.config_state.bgm_vol == wanted and _player.audio_mgr._bgm_master == wanted
	return true


# Synchronous ordinary down/held move/up. A true local state change and
# matched product dispatch on held motion are required, not merely a hit.
func _slider_capture_current(tree: HyTree, field: String, plan: Dictionary, expected: HyConfigState) -> bool:
	return _same_session() and _forms.owns_system_pointer(&"config") and tree == _system_tree(&"config") \
		and tree.input_layout_revision == plan.revision and tree.field_identity(tree.capture, "THyRGBPanel") == field \
		and _player.system_ui_renderer.config_layout.captured_slider() == plan.command.id \
		and _player.config_state.to_dict() == expected.to_dict() \
		and _player.system_ui_renderer.has_submitted_config_projection(_fb, _player.config_state)


func _submit_slider(offer: Dictionary, action: String) -> Dictionary:
	var live := _system_offer(&"config", true)
	if live != offer or not live.get("drags", {}).has(action):
		return {}
	var plan: Dictionary = live.drags[action]
	var motion := InputEventMouseMotion.new()
	motion.position = plan.start[1]
	_viewport.push_input(motion, true)
	var hovered := _system_offer(&"config", true)
	if hovered.get("owner") != live.owner or hovered.get("targets") != live.targets \
		or hovered.get("commands") != live.commands or hovered.get("drags") != live.drags \
		or _viewport.gui_get_hovered_control() != _fb or _fb.screen_to_logical(plan.start[1]) != plan.start[0]:
		return {}
	var tree := _system_tree(&"config")
	var expected := HyConfigState.new()
	expected.from_dict(_player.config_state.to_dict())
	var result_name := "cfg_slider_" + String(plan.command.id)
	var results: Array[Array] = []
	var on_dispatch := func(scope: StringName, field: String, result: String) -> void:
		results.append([scope, field, result])
	_forms.system_field_drag_dispatched.connect(on_dispatch)
	TitleDriver._title_button(_viewport, plan.start[1], true)
	var expected_results: Array[Array] = []
	if plan.before != plan.first:
		expected_results.append([&"config", action, result_name])
	var first: int = _player.config_state.get_slider_value(plan.command.id)
	# Read actual stored values, even if the applied command disagrees with
	# its requested projection. Only the selected setting may have changed.
	expected.set_slider_value(plan.command.id, first)
	var admitted: bool = _slider_capture_current(tree, action, plan, expected) and results == expected_results \
		and first >= 0 and first <= plan.maximum and (plan.before != plan.first or first == plan.before)
	var last := -1
	if admitted:
		var held := InputEventMouseMotion.new()
		held.position = plan.finish[1]
		held.button_mask = MOUSE_BUTTON_MASK_LEFT
		_viewport.push_input(held, true)
		if first != plan.last:
			expected_results.append([&"config", action, result_name])
		last = _player.config_state.get_slider_value(plan.command.id)
		expected.set_slider_value(plan.command.id, last)
		admitted = _slider_capture_current(tree, action, plan, expected) and results == expected_results \
			and last >= 0 and last <= plan.maximum and (first != plan.last or last == first) \
			and _fb.screen_to_logical(plan.finish[1]) == plan.finish[0]
	# The same owned gesture is always balanced, even after a rejected
	# intermediate state. A cancel cannot be counted as acceptance.
	if _same_session():
		TitleDriver._title_button(_viewport, plan.finish[1], false, not admitted)
	_forms.system_field_drag_dispatched.disconnect(on_dispatch)
	if not admitted or not _forms.owns_system_pointer(&"config") or not tree.capture.is_empty() \
		or results != expected_results or _player.config_state.to_dict() != expected.to_dict() \
		or not _player.system_ui_renderer.has_submitted_config_projection(_fb, _player.config_state):
		return {}
	return {"before": plan.before, "down": first, "move": last, "maximum": plan.maximum, "inverse": plan.inverse}


func _settled_state() -> Dictionary:
	var ranking := _system_owner(&"ranking")
	if not ranking.is_empty() and _system_tree(&"ranking").capture.is_empty():
		return _ranking_state(ranking[2], ranking[3], ranking[4])
	for scope: StringName in [&"config", &"load"]:
		if not _system_owner(scope).is_empty() and _system_tree(scope).capture.is_empty():
			return {"scene": String(scope)}
	var album := _album_owner()
	if not album.is_empty() and not _player.extra_ui_renderer.album_has_capture():
		return _album_state(album[3])
	var rhythm := _rhythm_owner()
	if not rhythm.is_empty() and _rhythm_paint == [rhythm, _fb.perf_submit_sequence]:
		return {"scene": "rhythm_ready", "selection": rhythm[1]}
	if _forms.owns_song_pointer():
		var code := _player.selected_song_code()
		if _player.extra_ui_renderer.has_submitted_song_projection(_fb, code):
			return {"scene": "song_select", "selection": code}
	if not TitleDriver._title_owner(_host, _player).is_empty():
		return {"scene": "title"}
	if _choice_scope.is_valid():
		if _choice_ready():
			return {"scene": "choice_wait", "site": _choice_paint.site}
		if _story_ready():
			var site: String = _choice_scope.call(_vm, {}).get("site", "")
			return {"scene": "story_wait", "site": site} if not site.is_empty() else {}
		return {} # A scoped adapter never falls back to an unbound dialogue.
	if TitleDriver._observed_title_branch(_host, _player, _player.app_state) == "story_wait":
		return {"scene": "story_wait"} # Observed stop; no invented successor offers.
	return {}


func _submit_album(offer: Dictionary, action: String, identity := "") -> bool:
	var live := _album_offer()
	if live != offer:
		return false
	var logical: Vector2i = live.targets[action][0]
	var point: Vector2 = live.targets[action][1]
	var ui := _player.extra_ui_renderer
	var page: int = live.owner[3]
	var motion := InputEventMouseMotion.new()
	motion.position = point
	_viewport.push_input(motion, true)
	var hovered := _album_offer()
	if hovered.get("owner") != live.owner or hovered.get("targets") != live.targets \
			or _viewport.gui_get_hovered_control() != _fb or _fb.screen_to_logical(point) != logical:
		return false
	var results: Array[Array] = []
	var on_dispatch := func(received: String, result: String) -> void: results.append([received, result])
	_forms.album_pointer_dispatched.connect(on_dispatch)
	TitleDriver._title_button(_viewport, point, true)
	var owned: bool = (_album_owner() == live.owner and _fb.screen_to_logical(point) == logical
		and _viewport.gui_get_hovered_control() == _fb and results.is_empty()
		and ui.album_release_action(ui.captured_album(page), page) == action
		and ui.album_release_action(ui.hit_test_album(logical, page), page) == action
		and (identity.is_empty() or ui._album.field_identity(ui._album.capture) == identity))
	if owned:
		TitleDriver._title_button(_viewport, point, false)
	elif _same_session() and _forms.owns_album_pointer():
		TitleDriver._title_button(_viewport, point, false, true)
	_forms.album_pointer_dispatched.disconnect(on_dispatch)
	var result := "album_exit" if action == "album_exit" else "album_page_%d" % HyExtraUiRenderer.ALBUM_PAGES.find(action)
	return owned and results == [[action, result]]


func _submit_song(offer: Dictionary, action: String, identity := "") -> bool:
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
		and ui.captured_song_select() == action and ui.hit_test_song_select(logical) == action and results.is_empty()
		and (identity.is_empty() or ui._song.field_identity(ui._song.capture) == identity))
	if owned:
		TitleDriver._title_button(viewport, point, false)
	elif _same_session() and _forms.owns_song_pointer():
		TitleDriver._title_button(viewport, point, false, true)
	_forms.song_pointer_dispatched.disconnect(on_dispatch)
	var expected := "ssel_play_" + String(live.owner[3]) if action == "play" else "ssel_" + action
	return owned and results == [[action, expected]]


func _submit_avg(offer: Dictionary, action: String, story: Dictionary,
		receiver: Array[Array], timing: DialogueWitness = null) -> bool:
	var choosing: bool = offer.scope == &"choice"
	var live := _choice_offer() if choosing else _story_offer()
	if live.is_empty() or live != offer:
		return false
	var logical: Vector2i = live.targets[action][0]
	var point: Vector2 = live.targets[action][1]
	var viewport := _viewport
	var motion := InputEventMouseMotion.new()
	motion.position = point
	viewport.push_input(motion, true)
	var hovered := _choice_offer() if choosing else _story_offer()
	if hovered.get("owner") != live.owner or hovered.get("targets") != live.targets \
			or viewport.gui_get_hovered_control() != _fb or _fb.screen_to_logical(point) != logical \
			or (choosing and _player.avg_selected_choice != CHOICE_ACTIONS.find(action)):
		return false
	var down := InputEventMouseButton.new()
	down.position = point
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	story.down = true
	if timing != null:
		timing.pressed()
	viewport.push_input(down, true)
	story.down = false
	var accepted: bool = receiver.size() == 1 and receiver[0].slice(0, 2) == [offer.scope, action]
	# Always balance the same viewport's press, even after a refused or moving owner.
	if is_instance_valid(viewport):
		var cancel := not accepted or not _same_session() or _player.app_state != _player.AppState.AVG \
			or _player._menu_owns_input() or _story_renderer.avg_has_capture()
		TitleDriver._title_button(viewport, point, false, cancel)
	return accepted and _same_session() and receiver.size() == 1
