extends RefCounted
## Scene-independent scheduler and semantic input boundary for an existing
## CSX runtime. The VM, HostWindow queue and authored polls remain authoritative.

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const MAX_TRACE_EVENTS := 4096
const MAX_TRACE_OBJECTS := 4096

enum Stop { INACTIVE, INPUT, SLEEP, CONFIRMATION, ACTIVATION, COOPERATIVE_WAIT, BUDGET, HALTED, ERROR, HANDOFF, RESOURCE_WAIT, STORY_PAGE }

class SliceResult extends RefCounted:
	var reason: int = Stop.INACTIVE
	var steps := 0
	# Preserve the distinction between an idle Story poll and a runnable
	# slice that executed zero steps (e.g. because it hit Sleep).
	var runnable := false

var _trace_capacity := 0
var _trace: Array[Dictionary] = []
var _trace_aliases: Dictionary[int, int] = {}
var _trace_omitted := 0


func enable_trace(max_events: int = MAX_TRACE_EVENTS) -> void:
	_trace_capacity = clampi(max_events, 0, MAX_TRACE_EVENTS)
	_trace.clear()
	_trace_aliases.clear()
	_trace_omitted = 0


func trace_snapshot() -> Dictionary:
	return {"events": _trace.duplicate(true), "omitted": _trace_omitted}


func begin_entry(vm: VM, host: Host, entry: String, args: Array, context: String) -> bool:
	if vm == null or host == null or vm.host != host or host.runtime_shutdown or not vm.start_entry(entry, args):
		return false
	reset_interaction(host, context)
	if _trace_capacity > 0:
		_record({"kind": "entry", "scope": host.current_command_scope(), "pc": vm.ip})
	return true


func reset_interaction(host: Host, context: String) -> void:
	if host == null or host.runtime_shutdown:
		return
	host.advance_requested = false
	host.advance_ticks = 0
	host.skip_input_pending = false
	host.advance_query_count = 0
	host.is_waiting_input = false
	host.yield_for_sprite_activation = false
	host.begin_command_scope(context)
	if host.active_input_filter_ref != null:
		var active_filter := host.active_input_filter_ref.get_ref() as Host.HostInputFilter
		if active_filter != null:
			active_filter.close_filter()
		host.active_input_filter_ref = null
	if _trace_capacity > 0:
		_record({"kind": "scope", "scope": host.current_command_scope()})


func settle_completed_reveal(vm: VM, host: Host) -> void:
	# This wakes a new authored draw without manufacturing an input press.
	if host.is_waiting_input and vm.story_input_poll_needs_settle():
		host.is_waiting_input = false
		if _trace_capacity > 0:
			_record({"kind": "reveal", "scope": host.current_command_scope()})


func advance(host: Host) -> void:
	if host == null or host.runtime_shutdown:
		return
	host.advance_ticks = 1
	host.is_waiting_input = false
	if _trace_capacity > 0:
		_record({"kind": "advance", "scope": host.current_command_scope()})


func submit_command(host: Host, id: String, full_id: String, notification: int, parameter: int,
		cursor: Variant, window: Variant, scope: int, coalesce: String, sprite: Variant) -> bool:
	var accepted := host != null and host.push_command(id, full_id, notification, parameter, cursor, window, scope, coalesce, sprite)
	if _trace_capacity > 0:
		# Authored command identifiers only, never messages, paths or raw
		# Godot instance IDs. Do not save unbounded caller-provided strings.
		_record({"kind": "command", "accepted": accepted, "id": id.left(96), "full_id": full_id.left(96),
			"scope": scope, "window": _alias(window), "sprite": _alias(sprite), "notification": notification,
			"parameter": parameter, "cursor": cursor if cursor is Vector2i or cursor is Vector2 else null})
	return accepted


func submit_modal_cancel(host: Host, window: Host.HostWindow, frame: VM.StackFrame, filter: Host.HostInputFilter, index: int) -> void:
	if host == null or window == null or frame == null or filter == null or filter.host != host or index < 0 or host.runtime_shutdown:
		return
	host.queue_scoped_input_press(window.get_instance_id(), frame, index, filter)
	if _trace_capacity > 0:
		_record({"kind": "cancel", "scope": host.current_command_scope(), "window": _alias(window), "index": index})


func run_slice(vm: VM, host: Host, now_usec: int, budget: int, watch_story_input: bool,
		before_step: Callable = Callable(), after_step: Callable = Callable(), work_usec: int = 0) -> SliceResult:
	var result := SliceResult.new()
	if vm == null or host == null or vm.host != host or host.runtime_shutdown or vm.is_synchronous_call:
		return result
	var prior_time := host.runtime_slice_now_usec
	host.runtime_slice_now_usec = maxi(0, now_usec)
	var deadline := Time.get_ticks_usec() + work_usec if work_usec > 0 else 0
	_run_slice(vm, host, maxi(0, budget), watch_story_input, before_step, after_step, result, deadline)
	host.runtime_slice_now_usec = prior_time
	if _trace_capacity > 0:
		_record({"kind": "slice", "tick": maxi(0, now_usec), "scope": host.current_command_scope(),
			"pc": vm.ip, "steps": result.steps, "reason": result.reason})
	return result


func _run_slice(vm: VM, host: Host, budget: int, watch_story_input: bool,
		before_step: Callable, after_step: Callable, result: SliceResult, deadline: int) -> void:
	# Active sprites unblock on a later frame; neither draining the queue
	# nor resetting an input scope here would match authored timing.
	host.yield_for_sprite_activation = false
	vm.refresh_cooperative_sleep()
	if before_step.is_valid() and before_step.call():
		result.reason = Stop.HANDOFF
		return
	result.runnable = not _blocked_on_story_input(vm, host, watch_story_input)
	if not result.runnable:
		result.reason = Stop.INPUT
		return
	while true:
		if vm.is_halted:
			result.reason = Stop.HALTED
		elif watch_story_input and host.is_waiting_input and _blocked_on_story_input(vm, host, true):
			result.reason = Stop.INPUT
		elif host.yield_for_sprite_activation:
			result.reason = Stop.ACTIVATION
		elif vm.cooperative_yield_requested:
			result.reason = _cooperative_reason(vm)
		elif result.steps > 0 and vm.completed_skipped_story_page:
			# Fast-forward bypasses the authored input wait. Present at the
			# completed page before allowing another update to start.
			result.reason = Stop.STORY_PAGE
		elif result.steps >= budget:
			result.reason = Stop.BUDGET
		elif deadline > 0 and result.steps > 0 and (result.steps & 31) == 0 and Time.get_ticks_usec() >= deadline:
			result.reason = Stop.BUDGET
		else:
			var previous_instructions := vm.executed_instructions
			if not vm.step():
				result.reason = Stop.ERROR
				return
			if vm.executed_instructions > previous_instructions:
				result.steps += 1
			if after_step.is_valid() and after_step.call():
				result.reason = Stop.HANDOFF
				return
			# Keep the frame bounded even if an adapter ever reports a
			# successful step without executing or exposing a wait reason.
			if vm.executed_instructions == previous_instructions and not vm.cooperative_yield_requested:
				vm.last_error = "CSX step made no progress and did not yield."
				result.reason = Stop.ERROR
				return
			continue
		return


func _blocked_on_story_input(vm: VM, host: Host, watch_story_input: bool) -> bool:
	if not watch_story_input or not host.is_waiting_input or host.has_pending_platform_input():
		return false
	var window := vm.native_ui_host_window() as Host.HostWindow
	if window == null:
		return not host.has_pending_commands()
	var window_id := window.get_instance_id()
	var cancel_owns_input := host.has_pending_scoped_input_press_for(window_id, vm.front_native_modal_frame())
	return not cancel_owns_input and not host.has_pending_commands_for_window(window_id)


func _cooperative_reason(vm: VM) -> int:
	if vm.has_pending_sprite_image():
		return Stop.RESOURCE_WAIT
	if vm.cooperative_sleep_deadline_usec > 0:
		return Stop.SLEEP
	if vm.awaiting_host_confirmation:
		return Stop.CONFIRMATION
	return Stop.COOPERATIVE_WAIT


func _record(event: Dictionary) -> void:
	if _trace.size() >= _trace_capacity:
		_trace_omitted += 1
		return
	_trace.append(event)


func _alias(value: Variant) -> int:
	if not value is RefCounted:
		return 0
	var id: int = value.get_instance_id()
	if _trace_aliases.has(id):
		return _trace_aliases[id]
	if _trace_aliases.size() >= MAX_TRACE_OBJECTS:
		return 0
	var alias := _trace_aliases.size() + 1
	_trace_aliases[id] = alias
	return alias
