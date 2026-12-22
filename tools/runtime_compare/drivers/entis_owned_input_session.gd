extends RefCounted
## Scoped in-process Entis traversal, never a child transport. A lease names
## only an existing Title choice or the authored front modal Escape request.
const Title := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const Player := preload("res://engines/entis_gls/generated/hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const SETTLE_MS := 3000
const MAX_LOCAL_MODALS := 64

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


func _init(launcher: UrgalLauncher, acceptance_timing := false) -> void:
	_launcher = launcher
	_acceptance_timing = acceptance_timing
	_player = launcher.active_player as Player if is_instance_valid(launcher) else null
	if is_instance_valid(_player) and _player.is_inside_tree():
		_engine = launcher.active_engine
		_vm = _player.vm
		_host = _player.host
		_canvas = _player.host_window_canvas
		_viewport = _player.get_viewport()


func _same_session() -> bool:
	return is_instance_valid(_launcher) and is_instance_valid(_player) and is_instance_valid(_canvas) \
		and is_instance_valid(_viewport) and _launcher.active_player == _player and _launcher.active_engine == _engine \
		and _player.is_inside_tree() and _canvas.is_inside_tree() and _player.get_viewport() == _viewport \
		and _canvas.get_viewport() == _viewport and _player.host_window_canvas == _canvas and _player.is_ancestor_of(_canvas) \
		and not _player.is_queued_for_deletion() \
		and _vm != null and _host != null and _player.vm == _vm and _player.host == _host and _vm.host == _host


func _projected_owner() -> Dictionary:
	if not _same_session() or not _player.is_running or _player.runtime_shutdown or _host.runtime_shutdown \
			or not _player.is_visible_in_tree() or not _player.can_process() or not _player.is_processing_input() \
			or _player._presentation_held or _player._native_input_suspended or _player._native_pointer_commit_canceled \
			or _player._native_touch_down or _player._font_settings_screen != null or _player._android_import_screen != null \
			or _viewport.gui_disable_input or _viewport.gui_is_dragging() or _vm.is_halted or _vm.is_synchronous_call \
			or _vm.call_stack.is_empty() or _host.pending_command_count() != 0 or _host.has_pending_scoped_input_press() \
			or not _host.native_command_dispatch_windows.is_empty() or _player._pending_scroll_projection() != null:
		return {}
	var filter := _host.platform_input_filter()
	if filter != null and filter.has_buffered_platform_input():
		return {}
	var window := _vm.native_ui_host_window()
	if window == null or window.host != _host or not _player._native_window_poll_ready(window) \
			or not window.has_polled_command_scope() or _player._projected_redraw_window_id != window.get_instance_id() \
			or _player._projected_redraw_window_revision != window.redraw_revision \
			or _player._projected_redraw_host_revision != _host.runtime_redraw_revision:
		return {}
	var modal := _vm.front_native_modal_frame(false)
	return {"window": window.get_instance_id(), "scope": _host.current_command_scope(),
		"redraw": [window.redraw_revision, _host.runtime_redraw_revision], "ip": _vm.ip,
		"frame": _vm.call_stack.back().get_instance_id(), "modal": modal.get_instance_id() if modal != null else 0}


func _snapshot() -> Dictionary:
	var owner := _projected_owner()
	if owner.is_empty():
		return {}
	var title := Title.observe_title_actions(_player)
	if not title.is_empty():
		var names := PackedStringArray(title.targets.keys())
		names.sort()
		return {"scope": &"title", "owner": owner, "frame": Engine.get_process_frames(), "names": names, "title": title}
	var modal := _player.observe_modal_cancel_request()
	if modal.is_empty():
		return {}
	return {"scope": &"cancel_request", "owner": owner, "frame": Engine.get_process_frames(),
		"names": modal.candidates, "projected": _player._projected_modal_cancel.duplicate()}


func _state(snapshot: Dictionary) -> Dictionary:
	if snapshot.scope == &"title":
		return {"scene": "title"}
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
	var receipt := {"seen": 0, "matched": false, "projection": {}}
	var source := _arm_receipt(offer, action, receipt, on_consumed)
	var result := {}
	if not source.is_empty():
		var signal_: Signal = source["signal"]
		var listener: Callable = source.listener
		var publish := func() -> void:
			if receipt.seen == 1 and receipt.matched:
				receipt.projection = _projected_owner()
		var committed := _player.native_window_projection_committed
		signal_.connect(listener)
		committed.connect(publish)
		var tree := _launcher.get_tree()
		var deadline := Time.get_ticks_msec() + SETTLE_MS
		while _same_session() and _player.is_running and receipt.seen <= 1 and Time.get_ticks_msec() < deadline:
			if receipt.seen == 1:
				if not receipt.matched:
					break
				result = {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
				if not receipt.projection.is_empty():
					var successor := _snapshot()
					if not successor.is_empty() and successor.owner == receipt.projection:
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
	_busy = false
	return result


func _mark_consumed(receipt: Dictionary, on_consumed: Callable) -> void:
	if _acceptance_timing:
		receipt["accepted_at_us"] = Time.get_ticks_usec()
	if on_consumed.is_valid():
		on_consumed.call()


func _arm_receipt(offer: Dictionary, action: String, receipt: Dictionary, on_consumed: Callable) -> Dictionary:
	if offer.scope == &"title":
		if Title.submit_title_action(_player, offer.title, action).get("name") != action:
			return {}
		var watch := Title.watch_title_receipt(_player, offer.title, action)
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
