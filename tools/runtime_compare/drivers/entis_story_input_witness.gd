extends RefCounted
## Local observations of an owned CSX input loop. No command/queue writes.
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")

var _vm: VM
var _host: Host
var _viewport: Viewport
var _player: Control
var _same: Callable
var _idle_candidate := {}
var _idle := {}
var _owner_reason := "receiver_unbound"
var _candidate_reason := "poll_not_observed"
var _candidate_frame := -1
var _idle_reason := "poll_not_observed"
var frontier_reason := "poll_not_observed"
var _armed := {}
var _receipt := {}
var _on_consumed := Callable()
var _before := false
var _outputs := {}
var _output_gap := false


func attach(vm: VM, host: Host, viewport: Viewport, player: Control, same: Callable) -> void:
	_vm = vm
	_host = host
	_viewport = viewport
	_player = player
	_same = same
	vm.owned_story_input_sample.connect(_sample)
	vm.owned_story_idle_committed.connect(_committed)
	vm.owned_story_message_output.connect(_output)


func detach() -> void:
	if _vm != null:
		_vm.owned_story_input_sample.disconnect(_sample)
		_vm.owned_story_idle_committed.disconnect(_committed)
		_vm.owned_story_message_output.disconnect(_output)
	_idle.clear()
	_idle_candidate.clear()
	disarm()


func _owner(receiver: RefCounted) -> Dictionary:
	_owner_reason = "receiver_unbound"
	if not _same.call() or not _host.platform_input_events or _vm.call_stack.is_empty():
		return {}
	var window := _vm.native_ui_host_window()
	var frame: VM.StackFrame = _vm.call_stack.back()
	var filter := _host.platform_input_filter()
	if filter == null:
		_owner_reason = "platform_filter_missing"
		return {}
	if window == null or filter.host != _host or frame.name != "AdvScreen::hitret":
		return {}
	if receiver is Host.HostWindow:
		if receiver != window:
			return {}
		if _host.active_input_filter_ref == null or _host.active_input_filter_ref.get_ref() != filter:
			_owner_reason = "window_filter_unbound"
			return {}
		# HostWindow delegates to the active filter with its own window ID,
		# not the filter's OpenFilter argument. Bind the actual query receiver.
	elif receiver == filter:
		# A direct filter query has no explicit window ID. An unbound filter
		# is global; an explicitly different window is not our story owner.
		var target: Variant = filter.window_ref
		if target is WeakRef:
			target = target.get_ref()
		if filter.is_open and filter.window_ref != null and target != window:
			_owner_reason = "filter_window_mismatch"
			return {}
	else:
		return {}
	return {"receiver": receiver.get_instance_id(), "window": window.get_instance_id(),
		"frame": frame.get_instance_id(), "filter": filter.get_instance_id(), "scope": _host.current_command_scope()}


func _sample(phase: StringName, receiver: RefCounted, key: int, dev: int, value: int) -> void:
	if key != 1 or dev != 0:
		return
	var owner := _owner(receiver)
	var filter := _host.platform_input_filter()
	if phase == &"before":
		_before = not _armed.is_empty() and owner == _armed and filter != null \
			and filter._button_edges == {1: 1} and filter._sampled_edges.is_empty() and filter._delivered_sources.is_empty()
		_idle_candidate = {}
		return
	if phase != &"returned":
		_before = false
		return
	_candidate_frame = _vm.call_stack.back().get_instance_id() if not _vm.call_stack.is_empty() else -1
	_candidate_reason = _owner_reason if owner.is_empty() or filter == null else "input_buffered"
	if owner.is_empty() or filter == null:
		_before = false
		return
	if not _armed.is_empty() and value > 0:
		_receipt.seen += 1
		_receipt.matched = _receipt.seen == 1 and _before and owner == _armed and value == 1 \
			and filter._button_edges.is_empty() and filter._sampled_edges == {1: 1}
		# This is the unique matched query return, before the VM resumes.
		if _receipt.matched and _on_consumed.is_valid():
			_on_consumed.call()
	elif value == 0 and not filter.has_buffered_platform_input():
		_idle_candidate = owner
	_before = false


func _committed(frame: VM.StackFrame) -> void:
	_idle = _idle_candidate.duplicate() if _idle_candidate.get("frame") == frame.get_instance_id() else {}
	_idle_reason = _candidate_reason if _candidate_frame == frame.get_instance_id() else "poll_not_observed"
	_idle_candidate = {}
	_candidate_frame = -1
	_candidate_reason = "poll_not_observed"


func offer(story: Dictionary) -> Dictionary:
	frontier_reason = _idle_reason
	if _idle.is_empty():
		return {}
	frontier_reason = "idle_owner_changed"
	if not _same.call() or story.get("window") != _idle.window \
			or story.get("scope") != _idle.scope or story.get("story", []).size() != 6 \
			or story.story[2] != _idle.frame:
		return {}
	var filter := _host.platform_input_filter()
	if filter == null or filter.get_instance_id() != _idle.filter:
		return {}
	if filter.has_buffered_platform_input():
		frontier_reason = "input_buffered"
		return {}
	frontier_reason = "no_keyboard_mapping"
	for binding: Dictionary in filter.input_assignments.get("button:1", []):
		if binding.get("device") != "keyboard":
			continue
		var key: int = binding.get("key", 0)
		if not key in [KEY_ENTER, KEY_SPACE, KEY_Z, KEY_DOWN]:
			if frontier_reason != "keyboard_mapping_ambiguous":
				frontier_reason = "keyboard_mapping_unsupported"
			continue
		if filter.authored_button_index_for_source("keyboard", key) != 1:
			frontier_reason = "keyboard_mapping_ambiguous"
			continue
		frontier_reason = "advance_available"
		return {"owner": _idle.duplicate(), "key": key}
	return {}


func press(offer_: Dictionary, story: Dictionary, receipt: Dictionary, on_consumed := Callable()) -> bool:
	if offer_.is_empty() or offer(story) != offer_:
		return false
	var filter := _host.platform_input_filter()
	var focused := _viewport.gui_get_focus_owner()
	if is_instance_valid(focused) and focused != _player and not _player.is_ancestor_of(focused):
		return false # Do not choose a key intercepted by existing focused controls.
	_armed = offer_.owner.duplicate()
	_receipt = receipt
	_on_consumed = on_consumed
	_outputs.clear()
	_output_gap = false
	var key: int = offer_.key
	var down := InputEventKey.new()
	down.keycode = key
	down.pressed = true
	_viewport.push_input(down, true)
	var source := Host.HostInputFilter._source_key("keyboard", key)
	var delivered: bool = _same.call() and filter._button_edges == {1: 1} and filter._sampled_edges.is_empty() \
		and filter._delivered_sources.size() == 1 and filter._delivered_sources.has(source)
	var up := InputEventKey.new()
	up.keycode = key
	up.pressed = false
	_viewport.push_input(up, true)
	if not delivered or not _same.call() or filter._button_edges != {1: 1} \
			or not filter._sampled_edges.is_empty() or not filter._delivered_sources.is_empty():
		disarm()
		return false
	return true


func _output(sprite: Host.HostSprite, revision: int) -> void:
	if not _armed.is_empty() and _receipt.seen == 1 and _receipt.matched and _same.call() \
			and sprite.host == _host and sprite.is_message_sprite and revision > 0 and not sprite.display_text().is_empty():
		var id := sprite.get_instance_id()
		if _outputs.size() >= 32 and not _outputs.has(id):
			_output_gap = true
		else:
			_outputs[id] = revision


func successor(prior: Dictionary, current: Dictionary) -> bool:
	if _armed.is_empty() or _receipt.seen != 1 or not _receipt.matched or _output_gap or current.is_empty():
		return false
	var before: Array = prior.story
	var after: Array = current.story
	return current.window == prior.window and current.scope == prior.scope and after[0] == before[0] \
		and after[2] != before[2] and _outputs.get(after[5], 0) == current.paint \
		and (after[5] != before[5] or current.paint > prior.paint) and _idle.get("frame") == after[2]


func disarm() -> void:
	_on_consumed = Callable()
	_armed.clear()
	_receipt = {}
	_outputs.clear()
	_before = false
