extends RefCounted

## The ordinary native Q command producer (45b580) seeds the full
## string from the sender's own Sprite ID, then prefixes each nonempty
## ID starting at the sender itself, ending just before Q. A nested
## authored form item ID is the attached instance ID; the template's
## page ID is not another Sprite in that chain.
static func sprite_command_ids(sender: Variant) -> Dictionary:
	var sender_id := _authored_sprite_id(sender)
	if sender_id.is_empty():
		return {}
	var full_id := sender_id
	var seen := {}
	var node: Variant = sender
	while node != null:
		var id: int = node.get_instance_id()
		if node.host != sender.host or seen.has(id) or seen.size() >= 384:
			return {}
		seen[id] = true
		var component := _authored_sprite_id(node)
		if not component.is_empty():
			full_id = component + "\\" + full_id
		if node.root_window != null:
			var window: Variant = node.root_window
			if node.parent_sprite != null or not window is Object or not window.has_method("has_sprite_attachment") \
				or window.host != sender.host or not window.has_sprite_attachment(node):
				return {}
			# 45c890 returns the component after the final slash or
			# backslash. The full string itself is not normalized.
			var start := maxi(full_id.rfind("\\"), full_id.rfind("/")) + 1
			var leaf := full_id.substr(start)
			return {"id": leaf, "full_id": full_id} if not leaf.is_empty() else {}
		var parent: Variant = node.parent_sprite
		if parent == null or not parent.children.has(node):
			return {}
		node = parent
	return {}


static func _authored_sprite_id(sprite: Variant) -> String:
	if not sprite.btn_id.is_empty():
		return sprite.btn_id
	var item := str(sprite.fields.get("form_item_id", ""))
	return item if not item.is_empty() else str(sprite.fields.get("form_page_id", ""))


## Copy a selected native Window command and its cursor to the existing script receiver.
## Only a complete typed copy-back is observable. The caller recognizes
## its native WndSpriteCmd; arbitrary bags still use the legacy writes.
static func copy_to_receiver(host: Variant, event: Dictionary, output: Variant, native_record := false) -> bool:
	var cmd_id: String = event.get("id", "")
	var full_id: String = event.get("full_id", cmd_id)
	var notification: int = int(event.get("notification", event.get("command", 0)))
	var parameter: int = int(event.get("parameter", 0))
	var event_cursor: Variant = event.get("cursor_position", null)
	if event_cursor is Vector2i or event_cursor is Vector2:
		host.set_command_cursor_override(event_cursor)
	if not output is Object:
		return false
	if output.has_method("set_field"):
		var copied_id: Variant = output.set_field("strID", cmd_id)
		var copied_full: Variant = output.set_field("strFullID", full_id)
		var copied_notice: Variant = output.set_field("nNotification", notification)
		var copied_parameter: Variant = output.set_field("nParameter", parameter)
		return copied_id == true and copied_full == true and copied_notice == true and copied_parameter == true
	if "fields" in output:
		output.fields["strID"] = cmd_id
		output.fields["strFullID"] = full_id
		output.fields["nNotification"] = notification
		output.fields["nParameter"] = parameter
		return native_record
	return false
