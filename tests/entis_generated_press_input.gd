extends RefCounted
## Test-only lease for the ordinary generated native message fixture.
## Present exposure and input are independently qualified; press implies no outcome.
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const InputSession := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const TICK := 16_667

var _input: InputSession
var _sample: Callable
var _now := 0
var _message: Host.HostSprite
var _outputs := 0
var _parked := {}
var _ink := Rect2i()
var _ticket: RefCounted
var _presented := false
var _mouse_idle := {}


func _init(input: InputSession, sample: Callable) -> void:
	_input = input
	_sample = sample


func _output(sprite: Host.HostSprite, _revision: int) -> void:
	_message = sprite
	_outputs += 1


func start() -> bool:
	for _frame in range(10):
		await _input._launcher.get_tree().process_frame
		if _input._vm.cooperative_sleep_deadline_usec > 0:
			break
	if _input._vm.cooperative_sleep_deadline_usec <= 0:
		return false
	_input._vm.owned_story_message_output.connect(_output)
	# Same authored Sleep boundary as the existing standalone fixture.
	# Only the replay clock owns ticks; the game does not advance while parked.
	_input._player.set_process(false)
	_now = _input._vm.cooperative_sleep_deadline_usec + 1
	for _step in range(2):
		_input._player.run_runtime_frame(0.0, _now)
	_tick()
	_parked = _stamp()
	if _parked.get("scene") != "story_partial":
		return false
	var sample: Dictionary = await _sample.call(_parked, _stamp, true)
	_ink = sample.get("bounds", Rect2i())
	_presented = _parked == _stamp() and sample.get("ink") == "ink" and _ink.has_area()
	return _presented


func detach() -> void:
	if _input._vm.owned_story_message_output.is_connected(_output):
		_input._vm.owned_story_message_output.disconnect(_output)
	_parked.clear()
	_message = null


func _tick() -> void:
	_now += TICK
	_input._player.run_runtime_frame(float(TICK) / 1_000_000.0, _now)


func _stamp() -> Dictionary:
	# Existing projection proof also rejects any queued, sampled or held
	# input source. The held-loop witness alone is never a new offer.
	var window := _input._projected_window()
	var vm := _input._vm
	var host := _input._host
	var idle := _input._story_input._idle
	var filter := host.platform_input_filter()
	if window == null or vm.call_stack.is_empty() or _input._player.is_title_mode or not host.is_waiting_input \
			or host.auto_advance \
			or host.advance_requested or host.advance_ticks > 0 or host.skip_input_pending or host.is_movie_playing \
			or vm.front_native_modal_frame(false) != null or vm.story_input_poll_needs_settle() \
			or _message == null or window.root_sprites != [_message] or not _message.is_message_sprite \
			or not _message.is_visible or _message.get_root_window() != window or filter == null \
			or filter.authored_button_index_for_source("mouse", MOUSE_BUTTON_LEFT) != 1:
		return {}
	var frame: RefCounted = vm.call_stack.back()
	var scope := host.current_command_scope()
	var owner := {"receiver": window.get_instance_id(), "window": window.get_instance_id(),
		"frame": frame.get_instance_id(), "filter": filter.get_instance_id(), "scope": scope}
	if idle != owner and _mouse_idle != owner:
		return {}
	var count := _message.message_visible_count
	var length := _message.display_text().length()
	if count <= 0 or (count >= length if _message.message_pending else count != length):
		return {}
	return {"scene": "story_partial" if _message.message_pending else "story_full",
		"window": window, "sprite": _message, "filter": filter, "scope": scope, "frame": frame,
		"paint": _message.message_paint_revision, "reveal": host.message_reveal_revision,
		"elapsed": _message.message_elapsed_ms, "count": count, "outputs": _outputs,
		"redraw": [window.redraw_revision, host.runtime_redraw_revision]}


func observe() -> Dictionary:
	if _parked.is_empty() or _parked != _stamp():
		return {}
	_ticket = RefCounted.new()
	return {"state": {"scene": _parked.scene}, "ticket": _ticket,
		"candidates": PackedStringArray(["confirm"]) if _presented else PackedStringArray(),
		"catalog_complete": false}


func _pointer(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	_input._viewport.push_input(event, true)


func submit(ticket: RefCounted, action: String) -> Dictionary:
	if ticket == null or ticket != _ticket or action != "confirm" or not _presented or _parked != _stamp():
		return {}
	_ticket = null
	var before := _parked
	_parked = {}
	_presented = false
	var player := _input._player
	var vm := _input._vm
	var sprite: Host.HostSprite = before.sprite
	var filter: Host.HostInputFilter = before.filter
	var partial: bool = before.scene == "story_partial"
	var duration := maxi(0, sprite.display_text().length() - 1) * sprite.message_char_speed_ms + sprite.message_fade_ms
	if partial and before.elapsed + TICK / 1000.0 >= duration:
		return {} # The normal animation advances before the next native query.
	var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control
	if wrapper == null or not wrapper.is_visible_in_tree():
		return {}
	var point := wrapper.get_global_transform_with_canvas() * (wrapper.size * 0.5)
	if not _input._viewport.get_visible_rect().has_point(point):
		return {}
	_mouse_idle = {}
	var source := Host.HostInputFilter._source_key("mouse", MOUSE_BUTTON_LEFT)
	var receipt := {"before": false, "seen": 0, "matched": false, "empty": null}
	var watch := func(transaction: StringName, receiver: RefCounted, key: int, dev: int, value: int) -> void:
		if key != 1 or dev != 0:
			return
		if transaction == &"before":
			receipt.before = _input._same_session() and receiver == before.window \
				and vm.native_ui_host_window() == before.window and vm.call_stack.back() == before.frame \
				and _input._host.current_command_scope() == before.scope and _input._host.platform_input_filter() == filter \
				and sprite.message_paint_revision == before.paint and sprite.message_pending == partial \
				and filter._button_edges == {1: 1} and filter._sampled_edges.is_empty()
		elif transaction == &"returned" and value > 0:
			receipt.seen += 1
			receipt.matched = receipt.seen == 1 and receipt.before and receiver == before.window \
				and value == 1 and filter._button_edges.is_empty() and filter._sampled_edges == {1: 1}
		elif transaction == &"returned":
			receipt.empty = null
			if receipt.matched and receiver == before.window and value == 0 \
					and _input._same_session() and vm.native_ui_host_window() == before.window \
					and _input._host.current_command_scope() == before.scope and _input._host.platform_input_filter() == filter \
					and filter._button_edges.is_empty() and filter._sampled_edges.is_empty() \
					and (filter._delivered_sources.is_empty() or filter._delivered_sources.size() == 1 \
						and filter._delivered_sources.has(source)):
				receipt.empty = vm.call_stack.back()
	var commit := func(frame: RefCounted) -> void:
		# The legacy idle witness excludes a delivered held source. Bind
		# its actual empty query and loop commit here; _stamp still
		# requires that this source has been released and inputs are idle.
		_mouse_idle = {"receiver": before.window.get_instance_id(), "window": before.window.get_instance_id(),
			"frame": frame.get_instance_id(), "filter": filter.get_instance_id(), "scope": before.scope} \
			if receipt.empty == frame else {}
		receipt.empty = null
	vm.owned_story_input_sample.connect(watch)
	vm.owned_story_idle_committed.connect(commit)
	_pointer(point, true)
	var routed := filter._delivered_sources.size() == 1 and filter._delivered_sources.has(source)
	_tick()
	# Hold-specific buffer state is not an action offer. After release,
	# the same post-press occurrence must still be idle and projected.
	var down_frame: RefCounted = vm.call_stack.back() if not vm.call_stack.is_empty() else null
	var down_paint := sprite.message_paint_revision
	var down_outputs := _outputs
	_pointer(point, false)
	_tick()
	vm.owned_story_input_sample.disconnect(watch)
	vm.owned_story_idle_committed.disconnect(commit)
	var after := _stamp()
	if not routed or not receipt.matched or after.is_empty() or after.scope != before.scope \
			or after.window != before.window or after.sprite != sprite or after.filter != filter or after.frame != down_frame \
			or after.paint != down_paint or after.outputs != down_outputs:
		return {}
	var same: bool = after.frame == before.frame and after.paint == before.paint and after.outputs == before.outputs
	var next: bool = after.frame != before.frame and after.paint == before.paint + 1 and after.outputs == before.outputs + 1
	var filled: bool = partial and same and after.scene == "story_full" and after.reveal == before.reveal
	if not filled and not (next and after.scene == "story_partial"):
		return {}
	var ink: Dictionary = await _sample.call(after, _stamp, false)
	if after != _stamp():
		return {"kind": "incomplete", "accepted": "confirm", "reason": "successor_unobserved"}
	var bounds: Rect2i = ink.get("bounds", Rect2i())
	if filled and (not bounds.has_area() or bounds.end.x <= _ink.end.x):
		return {"kind": "incomplete", "accepted": "confirm", "reason": "successor_unobserved"}
	_ink = bounds
	_parked = after
	_presented = ink.get("ink") == "ink" and bounds.has_area()
	ink.erase("bounds")
	return {"kind": "action", "accepted": "confirm", "state": {"scene": after.scene},
		"post": ink.merged({"effect": "filled" if filled else "advanced"})}
