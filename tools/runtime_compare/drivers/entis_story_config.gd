extends RefCounted
## One positive Yosuga Story quick-menu action. Native IDs are private to the
## adapter; neither a caption nor a platform key is a discovery oracle.
const Yosuga := preload("res://engines/entis_gls/profiles/yosuga_hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const Form := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const MAX_SPRITES := 2048
const CONFIG := "ID_CONFIG"
const PAGE := "ID_PAGE_CONFIG"

var _player: Yosuga
var _vm: VM
var _host: Host
var _sample := []
var _bad_sample := false
var _idle := []
var cycle := 0
var origin := {}


func attach(player: Yosuga) -> void:
	_player = player
	_vm = player.vm
	_host = player.host
	_vm.owned_story_command_polled.connect(_polled)
	_vm.owned_story_idle_committed.connect(_committed)


func detach() -> void:
	_vm.owned_story_command_polled.disconnect(_polled)
	_vm.owned_story_idle_committed.disconnect(_committed)


func _poll_key(window: Host.HostWindow, record: Host.HostWndSpriteCmd) -> Array:
	if window == null or record == null or window.host != _host or record.host != _host \
			or window != _vm.native_ui_host_window() or _vm.call_stack.is_empty() or _vm.is_synchronous_call:
		return []
	var frame := _vm.call_stack.back() as VM.StackFrame
	return [frame.get_instance_id(), window.get_instance_id(), _host.current_command_scope(),
		record.get_instance_id(), _vm.ip] if frame.name == "AdvScreen::hitret" else []


func _polled(window: Host.HostWindow, output: Variant, consume: int, result: int) -> void:
	if result != 0:
		_sample = []
		_bad_sample = false
		_idle = []
		return
	var key := _poll_key(window, output as Host.HostWndSpriteCmd) if output is Object and consume == 1 else []
	if key.is_empty() or not _sample.is_empty() and key != _sample:
		_bad_sample = true
	_sample = key


func _committed(frame: VM.StackFrame) -> void:
	cycle += 1
	_idle = _sample if not _bad_sample and _sample.size() == 5 and _sample[0] == frame.get_instance_id() else []
	_sample = []
	_bad_sample = false


func target(story: Dictionary) -> Dictionary:
	if _idle.is_empty() or story.is_empty() or [story.story[2], story.window, story.scope] != _idle.slice(0, 3) \
			or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return {}
	var window := _vm.native_ui_host_window()
	if window == null or not window.has_polled_command_scope() or not window.accepts_command_ingress():
		return {}
	var nodes := window.peek_root_sprites()
	var left := MAX_SPRITES
	var result := {}
	while not nodes.is_empty():
		left -= 1
		var sprite: Host.HostSprite = nodes.pop_back()
		if left < nodes.size() + sprite.children.size() or sprite.get_root_window() != window:
			return {}
		nodes.append_array(sprite.children)
		if not sprite.is_button or sprite.btn_id != CONFIG or not _player._can_deliver_native_sprite_input(sprite) \
				or not sprite._allows_sprite_hit() or sprite.btn_state == "disabled":
			continue
		var wrapper := _player.host_sprite_controls.get(sprite.get_instance_id()) as Control
		var button := wrapper.get_node_or_null("NativeButton") as TextureButton if is_instance_valid(wrapper) else null
		if not result.is_empty() or not is_instance_valid(button) or button.is_pressed() or button.disabled \
				or not button.is_visible_in_tree() or not _player.host_window_canvas.is_ancestor_of(button) \
				or button.mouse_filter == Control.MOUSE_FILTER_IGNORE or not Form._modal_button_has_sample(button):
			return {}
		var ref := button.get("sprite_ref") as WeakRef
		if ref == null or ref.get_ref() != sprite:
			return {}
		result = {"poll": _idle.duplicate(), "source": sprite.get_instance_id(), "button": button.get_instance_id(),
			"point": button.get_global_transform_with_canvas() * (button.size * 0.5)}
	return result


func arm(offer: Dictionary, active: Callable, receipt: Dictionary) -> Dictionary:
	var view := _player.get_viewport()
	var hit: Dictionary = offer.menu
	var move := InputEventMouseMotion.new()
	move.position = hit.point
	view.push_input(move, true)
	var hovered := view.gui_get_hovered_control()
	if not is_instance_valid(hovered) or hovered.get_instance_id() != hit.button or active.call() != offer:
		return {}
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = move.position
		event.pressed = pressed
		view.push_input(event, true)
	var window := _vm.native_ui_host_window()
	var q := _host.peek_command_for_window(offer.owner.window)
	if window == null or window.get_instance_id() != offer.owner.window or _host.pending_command_count() != 1 \
			or q.get("window_id") != offer.owner.window or q.get("scope_generation") != offer.owner.scope \
			or q.get("source_sprite_id") != hit.source or q.get("id") != CONFIG or q.get("notification") != 0 \
			or not q.get("sequence") is int or q.sequence <= 0:
		return {}
	var listener := func(owner: int, sequence: int, source: int, output: Object) -> void:
		receipt.seen += 1
		var record := output as Host.HostWndSpriteCmd
		receipt.matched = receipt.seen == 1 and owner == offer.owner.window and sequence == q.sequence \
			and source == hit.source and _poll_key(window, record) == hit.poll \
			and Form._matches_title_command_fields(record.fields, q)
		if receipt.matched:
			origin = offer.owner.duplicate(true)
	return {"signal": _host.native_command_consumed, "listener": listener}


func modal_surface(owner: Dictionary) -> int:
	if owner.is_empty() or origin.is_empty() or owner.modal == 0 or _player.is_title_mode \
			or owner.window != origin.window or owner.scope != origin.scope or owner.redraw == origin.redraw:
		return 0
	var modal := _vm.front_native_modal_frame(false)
	var view := _vm.native_ui_host_window()
	if modal == null or modal.name != "ConfigWindow::run" or not modal.this_obj is VM.CsxInstance \
			or modal.this_obj.type_name != "ConfigWindow" or not modal.has_native_command_poll:
		return 0
	var retains_story := false
	for frame: VM.StackFrame in _vm.call_stack:
		if frame == modal:
			break
		retains_story = retains_story or frame.get_instance_id() == origin.story[2]
	if not retains_story:
		return 0
	var surfaces := _vm.native_modal_surfaces(modal, false)
	# Refuse an independent or wrong page even if it has a working ESC binding.
	if surfaces.size() != 1:
		return 0
	var surface: Host.HostSprite = surfaces[0]
	if (surface.get_root_window() != view or surface.fields.get("form_page_id") != PAGE
			or not surface.is_visible or surface.transparency >= 256
			or surface.is_activating or surface.has_window_exit_input_guard()):
		return 0
	var id := surface.get_instance_id()
	var wrapper := _player.host_sprite_controls.get(id) as Control
	return id if (is_instance_valid(wrapper) and _player.host_window_canvas.is_ancestor_of(wrapper)
		and wrapper.is_visible_in_tree()) else 0


func returned(story: Dictionary, offered: Dictionary, after_cycle: int) -> bool:
	if origin.is_empty() or story.is_empty() or cycle <= after_cycle:
		return false
	var old: Dictionary = offered.owner
	var surface_id: int = offered.surface
	var surface := instance_from_id(surface_id) as Host.HostSprite if is_instance_id_valid(surface_id) else null
	return ((surface == null or surface.get_root_window() != _vm.native_ui_host_window())
		and not _player.host_sprite_controls.has(surface_id)
		and story.window == old.window and story.scope == old.scope and story.redraw != old.redraw
		and story.story == origin.story and story.paint == origin.paint)
