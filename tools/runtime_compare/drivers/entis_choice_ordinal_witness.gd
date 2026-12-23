extends RefCounted
## Read-only local evidence for the tested Entis authored choice ABI. This
## does not dispatch input. An unsupported setup ABI,
## ambiguous row or stale projection leaves the choice catalog unverified.
const Player := preload("res://engines/entis_gls/generated/hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const Modal := preload("res://engines/entis_gls/generated/scripts/native_ui_modal.gd")
const MAX_ROWS := 32
const MAX_SPRITES := 512

var _player: Player
var _vm: VM
var _host: Host
var _viewport: Viewport
var _epoch := {}
var _rows := {}
var _invalid := false
var _offer := {}
var _ticket: RefCounted
var _transaction := {}


func attach(player: Player) -> bool:
	if _player != null or not is_instance_valid(player) or not player.is_inside_tree() \
			or player.vm == null or player.host == null:
		return false
	_player = player
	_vm = player.vm
	_host = player.host
	_viewport = player.get_viewport()
	_vm.owned_select_row_attached.connect(_attached)
	_vm.owned_select_result_written.connect(_written)
	_host.native_command_consumed.connect(_consumed)
	_player.native_window_projection_committed.connect(_projected)
	return true


func detach() -> void:
	if _vm == null:
		return
	_vm.owned_select_row_attached.disconnect(_attached)
	_vm.owned_select_result_written.disconnect(_written)
	_host.native_command_consumed.disconnect(_consumed)
	if is_instance_valid(_player):
		_player.native_window_projection_committed.disconnect(_projected)
	_player = null
	_vm = null
	_host = null
	_viewport = null
	_forget_epoch()
	_transaction.clear()


func _forget_epoch() -> void:
	_epoch.clear()
	_rows.clear()
	_invalid = false
	_offer = {}
	_ticket = null


func _same_session() -> bool:
	return is_instance_valid(_player) and is_instance_valid(_viewport) and _player.is_inside_tree() \
		and _player.get_viewport() == _viewport and _player.vm == _vm and _player.host == _host \
		and _vm.host == _host and _player.is_running and not _player.runtime_shutdown and not _host.runtime_shutdown \
		and not _vm.is_halted and not _vm.is_synchronous_call


func _attached(setup: VM.StackFrame, window: Host.HostWindow, row: Host.HostSprite) -> void:
	if not _same_session() or _vm.call_stack.size() < 2 or _vm.call_stack.back() != setup:
		return
	var frame: VM.StackFrame = _vm.call_stack[-2]
	var screen := frame.this_obj as VM.CsxInstance
	if frame.name != "AdvScreen::startSelect" or screen == null or screen != setup.this_obj \
			or screen.type_name != "AdvScreen" or window.host != _host or row.host != _host:
		return
	var items: Variant = screen.get_field("selectItem")
	if _epoch.get("frame") != frame.get_instance_id():
		_forget_epoch()
		var count: int = items.size() if items is Array else 0
		_epoch = {"frame": frame.get_instance_id(), "screen": weakref(screen), "window": window.get_instance_id(),
			"scope": _host.current_command_scope(), "items": items, "count": count,
			"values": items.duplicate() if count > 0 and count <= MAX_ROWS else []}
	# Require an actual reference to a member of this receiver's ordered
	# array, not a repeated caption, integer supplied by a test, or tree rank.
	var item := setup.get_local("item") as VM.CsxRef
	if _invalid or _epoch.scope != _host.current_command_scope() or _epoch.window != window.get_instance_id() \
			or not is_same(items, _epoch.items) or items != _epoch.values \
			or _epoch.count < 1 or _epoch.count > MAX_ROWS or setup.get_local("row") != row \
			or item == null or not is_same(item.container, items) or not item.key is int \
			or item.key < 0 or item.key >= _epoch.count or not item.get_value() is String or _rows.has(item.key):
		_invalid = true
		return
	var button: Host.HostSprite
	for child: Host.HostSprite in row.children:
		if child.is_button and child.btn_id == "ID_SELECT":
			if button != null:
				_invalid = true
				return
			button = child
	if button == null:
		_invalid = true
		return
	_rows[item.key] = [weakref(row), row.window_attachment_generation, weakref(button)]


func _projected_window() -> Host.HostWindow:
	if not _same_session() or _player.is_title_mode or not _player.story_window_compositor_active \
			or not _player.is_visible_in_tree() or not _player.can_process() or not _player.is_processing_input() \
			or _player._presentation_held or _player._native_input_suspended or _player._native_pointer_commit_canceled \
			or _player._native_touch_down or _player._font_settings_screen != null or _player._android_import_screen != null \
			or _viewport.gui_disable_input or _viewport.gui_is_dragging() or _host.pending_command_count() != 0 \
			or _host.has_pending_platform_input() or _host.has_pending_scoped_input_press() \
			or not _host.native_command_dispatch_windows.is_empty() or _player._pending_scroll_projection() != null:
		return null
	var window := _vm.native_ui_host_window()
	if window == null or window.host != _host or not window.has_polled_command_scope() \
			or not window.accepts_command_ingress() or _player._projected_redraw_window_id != window.get_instance_id() \
			or _player._projected_redraw_window_revision != window.redraw_revision \
			or _player._projected_redraw_host_revision != _host.runtime_redraw_revision:
		return null
	return window


func _snapshot() -> Dictionary:
	if _epoch.is_empty() or _invalid or _rows.size() != _epoch.count:
		return {}
	var window := _projected_window()
	if window == null or window.get_instance_id() != _epoch.window or _host.current_command_scope() != _epoch.scope:
		return {}
	var frame := _vm.front_native_modal_frame(false)
	var screen := _epoch.screen.get_ref() as VM.CsxInstance
	var poll := _vm._pending_modal_command
	if screen == null or frame == null or frame != _vm.call_stack.back() or frame.this_obj != screen \
			or frame.get_instance_id() != _epoch.frame or not frame.has_native_command_poll \
			or not is_same(screen.get_field("selectItem"), _epoch.items) or _epoch.items != _epoch.values \
			or poll == null or poll.modal_ref.get_ref() != frame or poll.window_ref.get_ref() != window \
			or poll.scope != _epoch.scope or poll.call_resume_ip != _vm.ip or poll.consume != 1 \
			or not poll.output is Host.HostWndSpriteCmd or poll.output.host != _host:
		return {}
	var targets := {}
	var sources := {}
	var surfaces := _vm.native_modal_surfaces(frame, false)
	for ordinal in range(_epoch.count):
		var record: Array = _rows[ordinal]
		var row := record[0].get_ref() as Host.HostSprite
		var sprite := record[2].get_ref() as Host.HostSprite
		if row == null or sprite == null or not surfaces.has(row) or not window.has_sprite_attachment(row) \
				or row.window_attachment_generation != record[1] or sprite.parent_sprite != row \
				or sprite.btn_id != "ID_SELECT" or not sprite.is_button or not _epoch.items[ordinal] is String:
			return {}
		var source := sprite.get_instance_id()
		if sources.has(source):
			return {}
		sources[source] = true
		if not Modal.group_accepts_input(surfaces, sprite) or not sprite._allows_sprite_hit() or sprite.btn_state == "disabled":
			continue
		var wrapper := _player.host_sprite_controls.get(source) as Control
		var control := wrapper.get_node_or_null("NativeButton") as TextureButton if is_instance_valid(wrapper) else null
		var control_sprite := control.get("sprite_ref") as WeakRef if is_instance_valid(control) else null
		if not is_instance_valid(control) or control_sprite == null or control.disabled or not control.is_visible_in_tree() \
				or not _player.host_window_canvas.is_ancestor_of(control) or control.get_viewport() != _viewport \
				or control_sprite.get_ref() != sprite or not control.has_method("_has_point"):
			return {}
		var local := control.size * 0.5
		var point := control.get_global_transform_with_canvas() * local
		if not point.is_finite() or not _viewport.get_visible_rect().has_point(point) or not control.call("_has_point", local):
			return {}
		targets[ordinal] = {"source": source, "control": control.get_instance_id(), "point": point}
	# The tree supplies only a completeness cross-check. Never assign a
	# semantic ordinal to an extra same-ID button encountered here.
	var nodes := window.peek_root_sprites()
	var budget := MAX_SPRITES
	while not nodes.is_empty():
		var sprite: Host.HostSprite = nodes.pop_back()
		budget -= 1
		if budget < 0 or nodes.size() + sprite.children.size() > budget \
				or (sprite.is_button and sprite.btn_id == "ID_SELECT" and not sources.has(sprite.get_instance_id())):
			return {}
		nodes.append_array(sprite.children)
	return {"targets": targets, "scope": _epoch.scope, "frame": _epoch.frame, "window": _epoch.window,
		"count": _epoch.count, "poll": poll.get_instance_id(), "output": poll.output.get_instance_id(),
		"redraw": [window.redraw_revision, _host.runtime_redraw_revision]}


func observe() -> Dictionary:
	_ticket = null
	if not _transaction.is_empty():
		return {"catalog": "unverified"}
	_offer = _snapshot()
	if _offer.is_empty():
		return {"catalog": "unverified"}
	_ticket = RefCounted.new()
	return {"catalog": "observed", "ticket": _ticket, "ordinals": _offer.targets.keys()}


func arm(ticket: RefCounted, ordinal: int) -> Dictionary:
	if ticket == null or ticket != _ticket or not _transaction.is_empty():
		return {}
	_ticket = null
	if _snapshot() != _offer or not _offer.targets.has(ordinal):
		return {}
	_transaction = {"offer": _offer, "ordinal": ordinal, "screen": _epoch.screen, "rows": _rows.values(),
		"binding": _rows[ordinal], "queue": {}, "count": 0, "matched": false, "writes": 0,
		"result": null, "projection": []}
	return _offer.targets[ordinal].duplicate()


func mark_queued() -> bool:
	if _transaction.is_empty() or not _transaction.queue.is_empty() or not _same_session() \
			or _host.pending_command_count() != 1:
		return false
	var offer: Dictionary = _transaction.offer
	var poll := _vm._pending_modal_command
	if poll == null or poll.get_instance_id() != offer.poll:
		return false
	var q := _host.peek_command_for_window(offer.window)
	if q.get("scope_generation") != offer.scope or q.get("window_id") != offer.window \
			or q.get("source_sprite_id") != offer.targets[_transaction.ordinal].source or q.get("id") != "ID_SELECT" \
			or q.get("notification") != 0 or not q.get("sequence") is int or q.sequence <= 0:
		return false
	_transaction.queue = q
	return true


func _consumed(window: int, sequence: int, source: int, output: Object) -> void:
	if _transaction.is_empty():
		return
	var offer: Dictionary = _transaction.offer
	var q: Dictionary = _transaction.queue
	_transaction.count += 1
	var frame: VM.StackFrame = _vm.call_stack.back() if not _vm.call_stack.is_empty() else null
	var live_window := _vm.native_ui_host_window()
	var row := _transaction.binding[0].get_ref() as Host.HostSprite
	var sprite := _transaction.binding[2].get_ref() as Host.HostSprite
	var poll := _vm._pending_modal_command
	_transaction.matched = _transaction.count == 1 and not q.is_empty() and _same_session() \
		and window == offer.window and sequence == q.sequence and source == q.source_sprite_id \
		and live_window != null and live_window.get_instance_id() == window and row != null \
		and live_window.has_sprite_attachment(row) and row.window_attachment_generation == _transaction.binding[1] \
		and sprite != null and sprite.get_instance_id() == source and sprite.parent_sprite == row \
		and poll != null and poll.get_instance_id() == offer.poll \
		and _host.current_command_scope() == offer.scope and frame != null and frame.get_instance_id() == offer.frame \
		and frame == _vm.front_native_modal_frame(false) and output is Host.HostWndSpriteCmd \
		and output.host == _host and output.get_instance_id() == offer.output and output.fields.get("strID") == q.id \
		and output.fields.get("strFullID") == q.full_id and output.fields.get("nNotification") == q.notification \
		and output.fields.get("nParameter") == q.parameter


func _written(frame: VM.StackFrame, receiver: VM.CsxInstance, value: Variant) -> void:
	if _transaction.is_empty() or frame.get_instance_id() != _transaction.offer.frame:
		return
	_transaction.writes += 1
	if _transaction.matched and _transaction.writes == 1 and _same_session() and receiver == _transaction.screen.get_ref() \
			and _host.current_command_scope() == _transaction.offer.scope and value is int:
		_transaction.result = value


func _projected() -> void:
	if _transaction.is_empty() or not _transaction.matched or _transaction.writes != 1 \
			or _transaction.result == null or not _transaction.projection.is_empty():
		return
	var window := _projected_window()
	var offer: Dictionary = _transaction.offer
	if window == null or window.get_instance_id() != offer.window or _host.current_command_scope() != offer.scope:
		return
	for frame: VM.StackFrame in _vm.call_stack:
		if frame.get_instance_id() == offer.frame:
			return
	var revisions := [window.redraw_revision, _host.runtime_redraw_revision]
	if revisions == offer.redraw:
		return
	for record: Array in _transaction.rows:
		var row := record[0].get_ref() as Host.HostSprite
		# The next authored menu may reuse a HostSprite object, but not
		# the retired attachment that received this choice.
		if row != null and row.get_root_window() == window and row.window_attachment_generation == record[1]:
			return
	_transaction.projection = revisions


func receipt() -> Dictionary:
	if _transaction.is_empty() or not _transaction.matched or _transaction.writes != 1 \
			or _transaction.projection.is_empty():
		return {}
	var window := _projected_window()
	if window == null or window.get_instance_id() != _transaction.offer.window \
			or _host.current_command_scope() != _transaction.offer.scope \
			or [window.redraw_revision, _host.runtime_redraw_revision] != _transaction.projection:
		return {}
	# Raw authored result: the caller's independent profile supplies any
	# base/convention. A branch mismatch must not be normalized to success.
	return {"ordinal": _transaction.ordinal, "result": _transaction.result}


func consumed() -> bool:
	return not _transaction.is_empty() and _transaction.count == 1 and _transaction.matched


func disarm() -> void:
	_transaction.clear()
