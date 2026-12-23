extends "res://tools/runtime_compare/drivers/entis_owned_input_session.gd"
## Opt-in Yosuga-only semantic view. Unknown front-modal ownership is not
## equivalent to another modal at the same depth.
const Yosuga := preload("res://engines/entis_gls/profiles/yosuga_hosted_player.gd")
const MAX_NAMED_SURFACES := 16


func _snapshot() -> Dictionary:
	var observed := super._snapshot()
	if observed.get("scope") == &"title":
		return observed
	var owner := _projected_owner()
	var kind := _named_kind(owner)
	if kind.is_empty():
		return {}
	if observed.is_empty():
		# A verified named wait does not certify any action there.
		return {"scope": &"named_modal", "owner": owner, "frame": Engine.get_process_frames(),
			"names": PackedStringArray(), "modal_kind": kind}
	if observed.get("scope") != &"cancel_request" or observed.owner != owner:
		return {}
	observed["modal_kind"] = kind
	return observed


func _state(snapshot: Dictionary) -> Dictionary:
	var state := super._state(snapshot)
	if not state.is_empty():
		state["modal_kind"] = snapshot.get("modal_kind", "none")
	return state


func _named_kind(owner: Dictionary) -> String:
	var player := _player as Yosuga
	if player == null or owner.is_empty() or owner.modal == 0 or not player.is_title_mode \
			or _vm.call_stack.size() < 3 or _vm.call_stack[-3].name != "Title":
		return ""
	var modal := _vm.front_native_modal_frame(false)
	var window := _vm.native_ui_host_window()
	if window == null or modal == null or modal != _vm.call_stack[-2] \
			or modal.get_instance_id() != owner.modal or not modal.has_native_command_poll \
			or not modal.this_obj is VM.CsxInstance:
		return ""
	var config: bool = Title._is_config_poll(player, _vm) and modal.this_obj.type_name == "ConfigWindow"
	var load := player._is_continue_load_poll(_vm.call_stack)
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
