extends RefCounted
## Scoped in-process Entis traversal, never a child transport. A lease names
## only an existing Title choice or the authored front modal Escape request.
## The separate untimed extension can attest Start into a live dialogue wait.
const Title := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const Player := preload("res://engines/entis_gls/generated/hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const Bgm := preload("res://tools/runtime_compare/drivers/entis_bgm_frontier.gd")
const StoryConfig := preload("res://tools/runtime_compare/drivers/entis_story_config.gd")
const StoryInput := preload("res://tools/runtime_compare/drivers/entis_story_input_witness.gd")
const LocalChoices := preload("res://tools/runtime_compare/drivers/entis_local_choices.gd")
const SETTLE_MS := 3000
const MAX_LOCAL_MODALS := 64
const STORY_SETTLE_MS := 20000

var _launcher: UrgalLauncher
var _player: Player
var _engine: UrgalEngine
var _vm: VM
var _host: Host
var _canvas: Control
var _viewport: Viewport
var _local_modals := {}
var _offer := {}
var _ticket: RefCounted
var _busy := false
var _acceptance_timing: bool
var _story_enabled: bool
var _glyph_domain := false
var _story_committed := {}
var _story_input: StoryInput
var _story_config: StoryConfig
var _bgm_enabled := false
var _local_choices: LocalChoices
var _choice_branch_owner := {}
var catalog_reason := "not_story_wait"


func _init(launcher: UrgalLauncher, acceptance_timing := false, story_enabled := false, local_choices := false, story_config := false, story_bgm := false) -> void:
	_launcher = launcher
	_acceptance_timing = acceptance_timing
	_story_enabled = story_enabled and not acceptance_timing
	_player = launcher.active_player as Player if is_instance_valid(launcher) else null
	if is_instance_valid(_player) and _player.is_inside_tree():
		_engine = launcher.active_engine
		_vm = _player.vm
		_host = _player.host
		_canvas = _player.host_window_canvas
		_viewport = _player.get_viewport()
		if _story_enabled and _vm != null and _host != null:
			_story_input = StoryInput.new()
			_story_input.attach(_vm, _host, _viewport, _player, _same_session)
			if (story_config or story_bgm) and _player is StoryConfig.Yosuga:
				_bgm_enabled = story_bgm
				_story_config = StoryConfig.new()
				_story_config.attach(_player)
			if local_choices:
				var choices := LocalChoices.new()
				if choices.witness.attach(_player):
					_local_choices = choices


func detach_story() -> void:
	if _story_config != null:
		_story_config.detach()
		_story_config = null
	if _local_choices != null:
		_local_choices.witness.detach()
		_local_choices = null
	if _story_input != null:
		_story_input.detach()
		_story_input = null


func _same_session() -> bool:
	return is_instance_valid(_launcher) and is_instance_valid(_player) and is_instance_valid(_canvas) \
		and is_instance_valid(_viewport) and _launcher.active_player == _player and _launcher.active_engine == _engine \
		and _player.is_inside_tree() and _canvas.is_inside_tree() and _player.get_viewport() == _viewport \
		and _canvas.get_viewport() == _viewport and _player.host_window_canvas == _canvas and _player.is_ancestor_of(_canvas) \
		and not _player.is_queued_for_deletion() \
		and _vm != null and _host != null and _player.vm == _vm and _player.host == _host and _vm.host == _host


func _projected_window() -> Host.HostWindow:
	if not _same_session() or not _player.is_running or _player.runtime_shutdown or _host.runtime_shutdown \
			or not _player.is_visible_in_tree() or not _player.can_process() or not _player.is_processing_input() \
			or _player._presentation_held or _player._native_input_suspended or _player._native_pointer_commit_canceled \
			or _player._native_touch_down or _player._font_settings_screen != null or _player._android_import_screen != null \
			or _viewport.gui_disable_input or _viewport.gui_is_dragging() or _vm.is_halted or _vm.is_synchronous_call \
			or _vm.call_stack.is_empty() or _host.pending_command_count() != 0 or _host.has_pending_scoped_input_press() \
			or not _host.native_command_dispatch_windows.is_empty() or _player._pending_scroll_projection() != null:
		return null
	var filter := _host.platform_input_filter()
	if filter != null and filter.has_buffered_platform_input():
		return null
	var window := _vm.native_ui_host_window()
	if window == null or window.host != _host or _player._projected_redraw_window_id != window.get_instance_id() \
			or _player._projected_redraw_window_revision != window.redraw_revision \
			or _player._projected_redraw_host_revision != _host.runtime_redraw_revision:
		return null
	return window


func _projected_owner() -> Dictionary:
	var window := _projected_window()
	if window == null or not _player._native_window_poll_ready(window) or not window.has_polled_command_scope():
		return {}
	var modal := _vm.front_native_modal_frame(false)
	return {"window": window.get_instance_id(), "scope": _host.current_command_scope(),
		"redraw": [window.redraw_revision, _host.runtime_redraw_revision], "ip": _vm.ip,
		"frame": _vm.call_stack.back().get_instance_id(), "modal": modal.get_instance_id() if modal != null else 0}


# The existing menu GetCommand scope is not a story input poll. A genuine
# story witness is a different, independently projected native message owner.
func _story_wait_owner() -> Dictionary:
	if not _story_enabled:
		return {}
	var window := _projected_window()
	if window == null or _player.is_title_mode or _vm.front_native_modal_frame(false) != null \
			or _vm.call_stack.size() < 3 or not _host.is_waiting_input \
			or _host.auto_advance or _host.advance_requested or _host.advance_ticks > 0 or _host.skip_input_pending \
			or _host.is_movie_playing or _host.yield_for_sprite_activation \
			or _vm.cooperative_yield_requested or _vm.cooperative_sleep_deadline_usec != 0 \
			or _vm.story_input_poll_needs_settle() or not _player.story_window_compositor_active:
		return {}
	var hit: VM.StackFrame = _vm.call_stack[-2]
	var wait: VM.StackFrame = _vm.call_stack[-1]
	if hit.name != "Hitret" or wait.name != "AdvScreen::hitret" or _vm._story_idle_poll_frame == null \
			or _vm._story_idle_poll_frame.get_ref() != wait:
		return {}
	var scenario: VM.StackFrame
	for frame: VM.StackFrame in _vm.call_stack:
		if frame.name == "ScenarioLoop":
			scenario = frame
			break
	if scenario == null:
		return {}
	var screen := wait.this_obj as VM.CsxInstance
	var message := screen.get_field("msgFrame") as VM.CsxInstance if screen != null else null
	if screen == null or screen.type_name != "AdvScreen" or message == null or message.type_name != "MessageFrame" \
			or message.get_field("isShowBlinkHit") != -1 or VM.is_truthy(screen.get_field("fSkip")):
		return {}
	var sprite := message.get_field("msprMess") as Host.HostSprite
	if sprite == null or sprite.host != _host or not sprite.is_message_sprite or not sprite.is_visible \
			or sprite.get_root_window() != window or sprite.message_pending \
			or _host.active_messages.has(sprite.get_instance_id()):
		return {}
	var content := sprite.display_text()
	if content.is_empty() or sprite.message_visible_count != content.length() or sprite.message_paint_revision <= 0:
		return {}
	var owner := {"window": window.get_instance_id(), "redraw": [window.redraw_revision, _host.runtime_redraw_revision],
		"scope": _host.current_command_scope(), "story": [scenario.get_instance_id(), hit.get_instance_id(),
			wait.get_instance_id(), screen.get_instance_id(), message.get_instance_id(), sprite.get_instance_id()],
		"paint": sprite.message_paint_revision, "reveal": _host.message_reveal_revision,
		"steps": _vm.executed_instructions}
	var projection := _story_glyph_projection(sprite, content)
	if not _glyph_domain:
		return owner if projection.get("legacy_ready") == true else {}
	# Only the opt-in typed glyph domain separates available semantics
	# from projected glyphs. A missing projection is not an input offer:
	# the same actual native VM/filter zero sample has to admit the key.
	owner["glyph_presence"] = projection.get("presence", "unverified")
	if owner.glyph_presence != "present" and (_story_input == null or _story_input.offer(owner).is_empty()):
		return {}
	return owner


func _story_glyph_projection(sprite: Host.HostSprite, content: String) -> Dictionary:
	var wrapper: Control = _player.host_sprite_controls.get(sprite.get_instance_id())
	if not is_instance_valid(wrapper) or not _canvas.is_ancestor_of(wrapper) or not wrapper.is_visible_in_tree():
		return {}
	var label := wrapper.get_node_or_null("NativeText") as RichTextLabel
	if not is_instance_valid(label) or not label.is_visible_in_tree() or label.visible_characters != content.length():
		return {}
	var glyphs := label.get_node_or_null("AuthoredGlyphs") as Control
	if not is_instance_valid(glyphs) or not glyphs.is_visible_in_tree() or glyphs.get("_count") != content.length():
		return {}
	var key: Variant = glyphs.get("_key")
	var layout: Variant = glyphs.get("_layout")
	if not key is Array or key.is_empty() or key[0] != content \
			or not layout is Dictionary or layout.get("ok") != true or not layout.get("placements") is Array:
		return {}
	var placements: Array = layout.placements
	var row := {"legacy_ready": not placements.is_empty(), "presence": "absent"}
	if not _glyph_domain:
		return row
	if placements.size() > 4096:
		row.presence = "unverified"
		return row
	# Inherited CanvasItem modulation is part of the actual projected
	# visibility; the label's self-modulation intentionally hides only
	# the RichTextLabel itself, not its authored glyph child.
	var alpha := glyphs.self_modulate.a
	var node: Node = glyphs
	for depth in 64:
		if not node is CanvasItem:
			row.presence = "unverified"
			return row
		alpha *= node.modulate.a
		if node == _canvas:
			break
		node = node.get_parent()
	if node != _canvas:
		row.presence = "unverified"
		return row
	if alpha <= 0.0 or glyphs.size.x <= 0.0 or glyphs.size.y <= 0.0:
		return row
	var foreground: Variant = glyphs.get("_foreground")
	var shadow: Variant = glyphs.get("_shadow")
	var reveal: Variant = glyphs.get("_reveal")
	if not foreground is Color or not shadow is Color or not reveal is Vector3:
		row.presence = "unverified"
		return row
	# Match the retained AuthoredGlyphs draw's actual qualifying inputs,
	# not the text string, a requested paint, or a fake framebuffer.
	for entry: Variant in placements:
		if not entry is Dictionary or not entry.get("at") is Vector2i or not entry.get("index") is int or not entry.get("glyph") is Dictionary:
			row.presence = "unverified"
			return row
		if entry.at.y > glyphs.size.y + 256:
			break
		if entry.index >= content.length():
			continue
		if entry.index < 0 or not entry.glyph.get("font_size") is int or not entry.glyph.get("index") is int:
			row.presence = "unverified"
			return row
		var rid: Variant = entry.glyph.get("font_rid")
		if not rid is RID or not rid.is_valid():
			continue
		var fade := clampf((reveal.x - float(entry.index) * reveal.y) / reveal.z, 0.0, 1.0) if reveal.z > 0.0 else 1.0
		if fade > 0.0 and (foreground.a > 0.0 or shadow.a > 0.0):
			row.presence = "present"
			return row
	return row


# A live projected command poll identifies the modal, not its ordinal
# mapping. Without exact receiver/array/attachment evidence it is unverified.
func _choice_snapshot(owner: Dictionary) -> Dictionary:
	if _local_choices == null or owner.is_empty() or _player.is_title_mode:
		return {}
	var frame := _vm.front_native_modal_frame(false)
	var poll := _vm._pending_modal_command
	if frame == null or frame.name != "AdvScreen::startSelect" or frame.get_instance_id() != owner.frame \
			or poll == null or poll.modal_ref.get_ref() != frame or poll.scope != owner.scope \
			or poll.window_ref.get_ref() != _vm.native_ui_host_window() or poll.consume != 1 or poll.call_resume_ip != owner.ip or not poll.output is Host.HostWndSpriteCmd or poll.output.host != _host:
		return {}
	var choice := _local_choices.project(owner.frame)
	return {"scope": &"choice_unverified" if choice.is_empty() else &"choice_menu",
		"owner": owner, "frame": Engine.get_process_frames(),
		"names": choice.get("actions", PackedStringArray()), "choice": choice}


func _snapshot() -> Dictionary:
	if _story_enabled and not _story_committed.is_empty():
		var story := _story_wait_owner()
		if story == _story_committed:
			var advance := _story_input.offer(story) if _story_input != null else {}
			var names := PackedStringArray(["advance"]) if not advance.is_empty() else PackedStringArray()
			var snapshot := {"scope": &"story_wait", "owner": story, "frame": Engine.get_process_frames(),
				"names": names, "advance": advance}
			if _story_config != null:
				var menu := _story_config.target(story)
				if not menu.is_empty():
					names.append("story_config")
					snapshot.merge({"names": names, "menu": menu}, true)
			return snapshot
	var owner := _projected_owner()
	if owner.is_empty():
		return {}
	var choice := _choice_snapshot(owner)
	if not choice.is_empty():
		return choice
	var title := Title.observe_title_actions(_player, _story_enabled, true)
	if not title.is_empty():
		var names := PackedStringArray(title.targets.keys())
		names.sort()
		return {"scope": &"title", "owner": owner, "frame": Engine.get_process_frames(), "names": names, "title": title}
	var modal := _player.observe_modal_cancel_request()
	var config := _story_config.modal_surface(owner) if _story_config != null else 0
	if config != 0:
		var names: PackedStringArray = modal.get("candidates", PackedStringArray())
		var offer := {"scope": &"story_config", "owner": owner, "frame": Engine.get_process_frames(), "surface": config}
		if _bgm_enabled:
			var bgm := Bgm.observe(_player, owner, config)
			offer["bgm"] = bgm
			names.append_array(PackedStringArray(bgm.get("actions", {}).keys()))
		offer["names"] = names
		return offer
	if modal.is_empty():
		if not _choice_branch_owner.is_empty() and _choice_branch_owner == owner:
			return {"scope": &"choice_branch", "owner": owner, "frame": Engine.get_process_frames(),
				"names": PackedStringArray()}
		return {}
	return {"scope": &"cancel_request", "owner": owner, "frame": Engine.get_process_frames(),
		"names": modal.candidates, "projected": _player._projected_modal_cancel.duplicate()}


func _state(snapshot: Dictionary) -> Dictionary:
	if snapshot.scope == &"title":
		return {"scene": "title"}
	if snapshot.scope == &"story_config" and _bgm_enabled:
		return {"scene": "story_config", "bgm_step": snapshot.bgm.get("step", -1)}
	if snapshot.scope in [&"story_wait", &"story_config"]:
		return {"scene": String(snapshot.scope)}
	if snapshot.scope == &"choice_menu":
		return {"scene": "choice_menu", "site": snapshot.choice.site}
	if snapshot.scope in [&"choice_unverified", &"choice_branch"]:
		return {"scene": String(snapshot.scope)}
	var modal: int = snapshot.owner.modal
	if not _local_modals.has(modal):
		if _local_modals.size() >= MAX_LOCAL_MODALS:
			return {}
		_local_modals[modal] = _local_modals.size() + 1
	# A private traversal-local bookmark, not a cross-engine equivalence key.
	return {"scene": "front_modal", "local_instance": _local_modals[modal]}


func observe() -> Dictionary:
	if _busy:
		return {}
	_offer = _snapshot()
	catalog_reason = _story_input.frontier_reason if _offer.get("scope") == &"story_wait" and _story_input != null else "not_story_wait"
	_ticket = null
	if _offer.is_empty():
		return {}
	var state := _state(_offer)
	if state.is_empty():
		return {}
	_ticket = RefCounted.new()
	return {"ticket": _ticket, "state": state, "candidates": _offer.names.duplicate(), "catalog_complete": false}


# The optional local witness marks actual matched typed consumption, just
# before the CSX caller resumes. Neither input nor success comes from it.
func submit(ticket: RefCounted, action: String, on_consumed := Callable()) -> Dictionary:
	if _busy or ticket == null or ticket != _ticket:
		return {}
	var offer := _offer
	_offer = {}
	_ticket = null
	if not offer.names.has(action) or _snapshot() != offer:
		return {}
	_busy = true
	_choice_branch_owner = {}
	if offer.scope == &"choice_menu":
		var choice := await _submit_choice(offer, action)
		_busy = false
		return choice
	var receipt := {"seen": 0, "matched": false, "projection": {}, "projected_at": -1}
	var story_advance: bool = action == "advance" and offer.scope == &"story_wait"
	var opens_config := _story_config != null and action == "story_config"
	var changes_bgm := _bgm_enabled and Bgm.TARGETS.has(action)
	var returns_story: bool = _story_config != null and offer.scope == &"story_config" and action == "cancel_request"
	var story_successor: bool = action in ["new_game", "advance"] or returns_story
	var return_cycle := _story_config.cycle if returns_story else -1
	var source := {}
	if opens_config:
		source = _story_config.arm(offer, _snapshot, receipt)
	elif changes_bgm:
		source = Bgm.arm(_player, offer, action, _snapshot, receipt)
	elif not story_advance:
		source = _arm_receipt(offer, action, receipt, on_consumed)
	var story_pressed: bool = story_advance and _story_input != null \
		and _story_input.press(offer.advance, offer.owner, receipt, on_consumed)
	var result := {}
	if not source.is_empty() or story_pressed:
		var signal_: Signal
		var listener: Callable
		if not source.is_empty():
			signal_ = source.signal
			listener = source.listener
		var publish := func() -> void:
			if receipt.seen == 1 and receipt.matched:
				if story_successor:
					var stamp := _story_wait_owner()
					if ((story_advance and not _story_input.successor(offer.owner, stamp))
							or (returns_story and not _story_config.returned(stamp, offer, return_cycle))):
						stamp = {}
					if stamp != receipt.projection:
						receipt.projection = stamp
						receipt.projected_at = Engine.get_process_frames() if not stamp.is_empty() else -1
				else:
					receipt.projection = _projected_owner()
		var committed := _player.native_window_projection_committed
		if not signal_.is_null():
			signal_.connect(listener)
		committed.connect(publish)
		var tree := _launcher.get_tree()
		var deadline := Time.get_ticks_msec() + (STORY_SETTLE_MS if story_successor and not returns_story else SETTLE_MS)
		while _same_session() and _player.is_running and receipt.seen <= 1 and Time.get_ticks_msec() < deadline:
			if receipt.seen == 1:
				if not receipt.matched:
					break
				result = {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
				if story_successor and _local_choices != null:
					var owner := _projected_owner()
					var selection := _choice_snapshot(owner)
					if not selection.is_empty() and owner.redraw != offer.owner.redraw:
						result = {"kind": "action", "accepted": action, "state": _state(selection)}
						break
				if not receipt.projection.is_empty():
					if story_successor:
						if (receipt.projection != _story_wait_owner()
								or (story_advance and not _story_input.successor(offer.owner, receipt.projection))
								or (returns_story and not _story_config.returned(receipt.projection, offer, return_cycle))):
							receipt.projection = {}
							receipt.projected_at = -1
							await tree.process_frame
							continue
						if Engine.get_process_frames() <= receipt.projected_at:
							await tree.process_frame
							continue
						_story_committed = receipt.projection.duplicate(true)
					var successor := _snapshot()
					if (not successor.is_empty() and successor.owner == receipt.projection
							and (not story_successor or successor.scope == &"story_wait")
							and (not opens_config or successor.scope == &"story_config")
							and (not changes_bgm or Bgm.settled(offer, successor, receipt))):
						var state := _state(successor)
						if not state.is_empty():
							result = {"kind": "action", "accepted": action, "state": state}
							if _acceptance_timing and receipt.has("accepted_at_us"):
								result["acceptance_duration_us"] = Time.get_ticks_usec() - int(receipt.accepted_at_us)
							break
			await tree.process_frame
		if not signal_.is_null() and signal_.is_connected(listener):
			signal_.disconnect(listener)
		if not committed.is_null() and committed.is_connected(publish):
			committed.disconnect(publish)
		if receipt.seen != 1 or not receipt.matched:
			result = {}
		elif result.is_empty():
			result = {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
	if story_advance and _story_input != null:
		_story_input.disarm()
	if returns_story or opens_config and result.get("kind") != "action":
		_story_config.origin = {}
	_busy = false
	return result


func _submit_choice(offer: Dictionary, action: String) -> Dictionary:
	var ordinal := action.trim_prefix("select_").to_int()
	var witness := _local_choices.witness
	if not _local_choices.press(offer.choice.binding, ordinal, _viewport):
		witness.disarm()
		return {}
	var result := {}
	var deadline := Time.get_ticks_msec() + STORY_SETTLE_MS
	while _same_session() and _player.is_running and Time.get_ticks_msec() < deadline:
		await _launcher.get_tree().process_frame
		var returned := witness.receipt()
		if returned.is_empty() or returned.ordinal != ordinal:
			continue
		# A matching row must be consumed and the exact receiver must write a
		# result in the retired modal. Do not assume a universal numerical ABI.
		var owner := _projected_owner()
		if owner.is_empty():
			continue
		var story := _story_wait_owner()
		if not story.is_empty():
			_story_committed = story.duplicate(true)
		_choice_branch_owner = owner
		var successor := _snapshot()
		var state := _state(successor) if not successor.is_empty() else {}
		if not state.is_empty():
			result = {"kind": "action", "accepted": action, "state": state}
			break
	if result.is_empty() and witness.consumed():
		result = {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
	witness.disarm()
	return result


func _mark_consumed(receipt: Dictionary, on_consumed: Callable) -> void:
	if _acceptance_timing:
		receipt["accepted_at_us"] = Time.get_ticks_usec()
	if on_consumed.is_valid():
		on_consumed.call()


func _arm_receipt(offer: Dictionary, action: String, receipt: Dictionary, on_consumed: Callable) -> Dictionary:
	if offer.scope == &"title":
		if Title.submit_title_action(_player, offer.title, action, _story_enabled, true).get("name") != action:
			return {}
		var watch := Title.watch_title_receipt(_player, offer.title, action, _story_enabled)
		if watch.is_empty():
			return {}
		var on_title := func(owner: int, seq: int, sprite: int, output: Object) -> void:
			watch.listener.call(owner, seq, sprite, output)
			receipt.seen = watch.state.seen
			receipt.matched = _same_session() and watch.state.name == action
			if receipt.matched:
				_mark_consumed(receipt, on_consumed)
		return {"signal": _host.native_command_consumed, "listener": on_title}
	if action != "cancel_request":
		return {}
	var focus := _viewport.gui_get_focus_owner()
	if is_instance_valid(focus) and focus != _player and not _player.is_ancestor_of(focus):
		return {}
	var window := _vm.native_ui_host_window()
	var frame := _vm.front_native_modal_frame(false)
	if window == null or frame == null or frame.authored_input_filter_ref == null:
		return {}
	var filter := frame.authored_input_filter_ref.get_ref() as Host.HostInputFilter
	var index := frame.authored_input_filter_query
	if filter == null or index < 0:
		return {}
	var previous := _host._scoped_input_press_serial
	for pressed: bool in [true, false]:
		if not _same_session():
			return {}
		var key := InputEventKey.new()
		key.keycode = KEY_ESCAPE
		key.pressed = pressed
		_viewport.push_input(key, true)
	var serial := _host.peek_scoped_filter_press(window.get_instance_id(), frame, filter, index)
	if serial != previous + 1 or _player._native_cancel_visual_frame == null \
			or _player._native_cancel_visual_frame.get_ref() != frame:
		return {}
	var on_filter := func(w: Host.HostWindow, scope: int, owner: VM.StackFrame,
			f: Host.HostInputFilter, query: int, seq: int, value: int) -> void:
		receipt.seen += 1
		receipt.matched = _same_session() and receipt.seen == 1 and w == window and owner == frame and f == filter \
			and scope == offer.owner.scope and query == index and seq == serial and value == 1
		if receipt.matched:
			_mark_consumed(receipt, on_consumed)
	return {"signal": _vm.scoped_filter_press_returned, "listener": on_filter}
