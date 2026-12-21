extends RefCounted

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
