extends "res://tools/runtime_compare/drivers/entis_owned_input_session.gd"
## Opt-in Yosuga-only semantic view. Unknown front-modal ownership is not
## equivalent to another modal at the same depth.
const Yosuga := preload("res://engines/entis_gls/profiles/yosuga_hosted_player.gd")
const MAX_NAMED_SURFACES := 16
var _title_root_ref: WeakRef
var _button_command := {}
var dynamic_modal_buttons := false
var full_button_identity := false


func _retained_title_root() -> Variant:
	var title: Variant = _title_root_ref.get_ref() if _title_root_ref != null else null
	return title if title != null and title.name == "Title" and _vm.call_stack.has(title) else null


# This profile's title is its independently observed depth-zero base.
# The engine-global native_modal_frames() can include that attached
# Title form when Title runs beneath Starting/main; it is not a modal
# *above* Title. Count actual, ordered, attached new scopes after the
# retained Title frame, never a hard-coded depth or a subtraction.
func _named_modal_depth(owner: Dictionary) -> int:
	var title: Variant = _retained_title_root()
	if title == null:
		return 0
	var title_index := _vm.call_stack.find(title)
	var scopes := _vm.native_modal_frames(false)
	if scopes.is_empty() or scopes.back().get_instance_id() != owner.get("modal", 0):
		return 0
	var previous := -1
	var depth := 0
	for scope in scopes:
		var index := _vm.call_stack.find(scope)
		if index < 0 or index <= previous:
			return 0
		previous = index
		if index > title_index:
			depth += 1
	return depth if depth in range(1, 65) and owner == _projected_owner() else 0


func _snapshot() -> Dictionary:
	var observed := super._snapshot()
	if observed.get("scope") == &"title":
		# The parent already witnessed this actual Title/GetCommand owner
		# and ordinary enabled input. Keep its real frame identity, not a
		# namesake found for the first time after a command.
		_title_root_ref = weakref(_vm.call_stack[-2])
		return observed
	if observed.get("scope") == &"story_wait":
		return observed
	var owner := _projected_owner()
	var kind := _named_kind(owner)
	var depth := _named_modal_depth(owner)
	if kind.is_empty() or depth == 0:
		return {}
	if observed.is_empty():
		# A verified named wait does not itself certify any action.
		observed = {"scope": &"named_modal", "owner": owner, "frame": Engine.get_process_frames(),
			"names": PackedStringArray()}
	elif observed.get("scope") != &"cancel_request" or observed.owner != owner:
		return {}
	observed["modal_kind"] = kind
	observed["modal_depth"] = depth
	if dynamic_modal_buttons:
		var targets := _modal_buttons(owner)
		observed["buttons"] = targets
		var names: PackedStringArray = observed.names
		names.append_array(PackedStringArray(targets.keys()))
		names.sort()
		observed["names"] = names
	return observed


static func _identifier_digest(value: String) -> String:
	var data := value.to_utf16_buffer()
	if data.is_empty() or data.size() > 256:
		return ""
	var digest := HashingContext.new()
	if digest.start(HashingContext.HASH_SHA256) != OK or digest.update(data) != OK:
		return ""
	return digest.finish().hex_encode()


func _modal_buttons(owner: Dictionary) -> Dictionary:
	var window := _vm.native_ui_host_window()
	var modal := _vm.front_native_modal_frame(false)
	if window == null or modal == null or modal.get_instance_id() != owner.modal:
		return {}
	var read := Title.modal_control_targets(_player, window, _vm.native_modal_surfaces(modal, false), full_button_identity)
	if read.is_empty() or owner != _projected_owner():
		return {}
	var targets := {}
	var seen := {}
	var leaves := {}
	if full_button_identity:
		for row: Dictionary in read.rows:
			leaves[row.leaf] = int(leaves.get(row.leaf, 0)) + 1
	for row: Dictionary in read.rows:
		var identity: String = row.leaf
		if full_button_identity:
			# Even a unique leaf requires independently verified attached
			# ancestry. Do not use that ancestry itself to suppress the
			# observable raw FullID difference across implementations.
			if _identifier_digest(row.path).is_empty():
				continue
			if leaves[row.leaf] != 1 or identity.contains("/") or identity.contains("\\"):
				identity = row.path
		var digest := _identifier_digest(identity)
		if digest.is_empty():
			continue
		row["identity"] = identity
		var name := "b." + digest.left(62)
		if seen.has(name):
			targets.erase(name)
			continue
		seen[name] = true
		if not row.target.is_empty():
			targets[name] = row
	var names := targets.keys()
	names.sort()
	for i in range(95, names.size()):
		targets.erase(names[i])
	return targets


func submit(ticket: RefCounted, action: String, on_consumed := Callable()) -> Dictionary:
	_button_command.clear()
	var prior: Dictionary = _offer.get("owner", {}).duplicate()
	var result := await super.submit(ticket, action, on_consumed)
	if action.begins_with("b.") and result.get("kind") == "action":
		var next := _snapshot()
		if _button_command.is_empty() or next.is_empty() or next.owner.frame == prior.get("frame"):
			_button_command.clear()
			return {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}
		result["command"] = _button_command.duplicate()
	_button_command.clear()
	return result


func _arm_receipt(offer: Dictionary, action: String, receipt: Dictionary, on_consumed: Callable) -> Dictionary:
	if not action.begins_with("b."):
		return super._arm_receipt(offer, action, receipt, on_consumed)
	var row: Dictionary = offer.get("buttons", {}).get(action, {})
	if row.is_empty() or _snapshot() != offer:
		return {}
	var target: Array = row.target
	var button := instance_from_id(target[0]) as TextureButton
	var sprite := instance_from_id(target[1]) as Host.HostSprite
	var window := _vm.native_ui_host_window()
	var modal := _vm.front_native_modal_frame(false)
	if button == null or sprite == null or window == null or modal == null \
			or not _canvas.is_ancestor_of(button) or not _player._can_deliver_native_sprite_input(sprite) \
			or modal.get_instance_id() != offer.owner.modal or window.get_instance_id() != offer.owner.window:
		return {}
	var hover := InputEventMouseMotion.new()
	hover.position = target[2]
	_viewport.push_input(hover, true)
	if _viewport.gui_get_hovered_control() != button or _snapshot() != offer:
		return {}
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = target[2]
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		_viewport.push_input(event, true)
	var queued := _host.peek_command_for_window(offer.owner.window)
	if _host.pending_command_count() != 1 or queued.get("window_id") != offer.owner.window \
			or queued.get("scope_generation") != offer.owner.scope or queued.get("source_sprite_id") != target[1] \
			or not queued.get("id") is String or (not full_button_identity and queued.get("id") != row.leaf) \
		or not queued.get("full_id") is String \
			or not queued.get("notification") is int or not queued.get("parameter") is int \
			or not queued.get("sequence") is int or queued.sequence <= 0:
		return {}
	var listener := func(owner: int, sequence: int, source: int, output: Object) -> void:
		receipt.seen += 1
		var record := output as Host.HostWndSpriteCmd
		receipt.matched = receipt.seen == 1 and _same_session() and _vm.native_ui_host_window() == window \
			and _vm.front_native_modal_frame(false) == modal and _vm.call_stack.size() >= 2 \
			and _vm.call_stack[-1].get_instance_id() == offer.owner.frame and _vm.call_stack[-1].name == "GetCommand" \
			and owner == offer.owner.window and sequence == queued.sequence and source == target[1] \
			and _host.current_command_scope() == offer.owner.scope and record != null and record.host == _host \
			and Title._matches_title_command_fields(record.fields, queued)
		if receipt.matched:
			var leaf := _identifier_digest(record.fields.strID)
			var full := _identifier_digest(record.fields.strFullID)
			var control := _identifier_digest(row.identity) if full_button_identity else leaf
			receipt.matched = not leaf.is_empty() and not full.is_empty() and "b." + control.left(62) == action
			if receipt.matched:
				_button_command = {"id_sha256": leaf, "full_id_sha256": full,
					"notification": record.fields.nNotification, "parameter": record.fields.nParameter}
				if full_button_identity:
					_button_command["control_sha256"] = control
				_mark_consumed(receipt, on_consumed)
	return {"signal": _host.native_command_consumed, "listener": listener}


func _state(snapshot: Dictionary) -> Dictionary:
	var state := super._state(snapshot)
	if not state.is_empty():
		state["modal_kind"] = snapshot.get("modal_kind", "none")
		if _glyph_domain and state.get("scene") == "story_wait":
			state["glyph_presence"] = snapshot.owner.get("glyph_presence", "unverified")
		if state.get("scene") == "front_modal":
			state["modal_depth"] = snapshot.get("modal_depth", 0)
	return state


func _named_kind(owner: Dictionary) -> String:
	var player := _player as Yosuga
	var title: Variant = _retained_title_root()
	if player == null or owner.is_empty() or owner.modal == 0 or not player.is_title_mode \
			or title == null or _vm.call_stack.size() < 3 \
			or _vm.call_stack.find(title) >= _vm.call_stack.size() - 2:
		return ""
	var modal := _vm.front_native_modal_frame(false)
	var window := _vm.native_ui_host_window()
	if window == null or modal == null or modal != _vm.call_stack[-2] \
			or modal.get_instance_id() != owner.modal or not modal.has_native_command_poll \
			or not modal.this_obj is VM.CsxInstance:
		return ""
	var config: bool = Title._is_config_poll(player, _vm) and modal.this_obj.type_name == "ConfigWindow"
	var load: bool = player._is_continue_load_poll(_vm.call_stack) and _vm.call_stack[-3] == title
	if config == load:
		return ""
	var surfaces := _vm.native_modal_surfaces(modal, false)
	if surfaces.is_empty() or surfaces.size() > MAX_NAMED_SURFACES:
		return ""
	var expected := "ID_PAGE_CONFIG" if config else "ID_PAGE_LOAD"
	var seen := false
	for sprite in surfaces:
		if sprite.get_root_window() != window:
			return ""
		var page: Variant = sprite.fields.get("form_page_id", "")
		if page not in ["ID_PAGE_CONFIG", "ID_PAGE_LOAD", "ID_PAGE_SAVE"] or not sprite.is_visible or sprite.transparency >= 256:
			continue
		var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control
		if seen or page != expected or not is_instance_valid(wrapper) \
				or not _canvas.is_ancestor_of(wrapper) or not wrapper.is_visible_in_tree():
			return ""
		seen = true
	return ("config" if config else "load") if seen and owner == _projected_owner() else ""
