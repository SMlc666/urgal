extends RefCounted

# Shared geometry for Save/Load rows and the three action controls. Deliberately
# exclude ScrollBack/ScrollBar's separate native motion and slot inventory.
const MODE_NODES := {
	"SaveButton": ["action_save", "SaveButtonClick"],
	"LoadButton": ["action_load", "LoadButtonClick"],
	"CloseButton": ["close", "CloseButtonClick"],
}
const VIEW := Rect2i(0, 0, 640, 480)

var uses_authored_form := false
var rows: Array[Dictionary] = []
var controls := {}


func _init() -> void:
	_fallback()


func _fallback() -> void:
	uses_authored_form = false
	rows.clear()
	for i in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		rows.append({
			"rect": Rect2i(HyOriginalLayout.SAVE_LIST_X,
				HyOriginalLayout.SAVE_LIST_Y0 + HyOriginalLayout.SAVE_ROW_H * i,
				HyOriginalLayout.SAVE_ROW_W, HyOriginalLayout.SAVE_ROW_H),
			"visible": true, "interactive": true,
		})
	controls = {
		"action_save": _fallback_button(HyOriginalLayout.SAVE_ACTION_BTN_RECT, "SR/SaveSaveBtn"),
		"action_load": _fallback_button(HyOriginalLayout.SAVE_ACTION_BTN_RECT, "SR/SaveLoadBtn"),
		"close": _fallback_button(HyOriginalLayout.SAVE_CLOSE_BTN_RECT, "SR/SaveCloseBtn"),
	}


func _fallback_button(rect: Rect2i, asset: String) -> Dictionary:
	return {"rect": rect, "asset": asset, "blocks": 4, "visible": true, "enabled": true, "interactive": true}


func set_form(form: Dictionary, load_surface: Callable) -> void:
	_fallback()
	if form.get("class") != "TSaveMenu" or not load_surface.is_valid():
		return
	var nodes := {}
	for node in form.get("children", []):
		var name := String(node.get("name", ""))
		if name.is_empty() or nodes.has(name):
			return
		nodes[name] = node
	var root: Dictionary = nodes.get("SaveMenuWin", {})
	if root.get("class") != "THyRGBPanel":
		return
	var root_props: Dictionary = root.get("props", {})
	var origin := Vector2i(int(root_props.get("OffsetX", 0)), int(root_props.get("OffsetY", 0)))
	var next_rows: Array[Dictionary] = []
	for i in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var node: Dictionary = nodes.get("SaveData%d" % (i + 1), {})
		var props: Dictionary = node.get("props", {})
		if node.get("class") != "THyRGBPanel" or not _is_child(props) or props.get("OnMouseDown") != "SaveDataMouseDown" or int(props.get("Tag", 0)) != i:
			return
		var rect := Rect2i(origin + _position(props), Vector2i(int(props.get("SizeX", 0)), int(props.get("SizeY", 0))))
		if not rect.has_area() or not VIEW.encloses(rect):
			return
		for row in next_rows:
			if rect.intersects(row["rect"]):
				return
		next_rows.append({"rect": rect, "visible": bool(props.get("Visible", true)), "interactive": _interactive(props)})
	var next_controls := {}
	for name in MODE_NODES:
		var node: Dictionary = nodes.get(name, {})
		var action: Array = MODE_NODES[name]
		var props: Dictionary = node.get("props", {})
		if node.get("class") != "THyRGBBtn" or not _is_child(props) or props.get("OnClick") != action[1]:
			return
		var file := String(props.get("Text", ""))
		if file.get_extension().to_lower() != "png" or file.get_file() != file or file.contains("\\"):
			return
		# TSaveMenu frames are normal/focus/down/disable. Runtime switches
		# Save/Load visibility; the authored 8x8 sizes are placeholders.
		var blocks := int(props.get("NumBlock", 0))
		if blocks != 4 or int(props.get("PatNormal", 1)) != 1 or int(props.get("PatFocus", 0)) != 1 \
				or int(props.get("PatDown", 0)) != 1 or int(props.get("PatDisable", 0)) != 1:
			return
		var asset := "SR/" + file.get_basename()
		var atlas: UrgalSurface = load_surface.call(asset)
		if atlas == null or not atlas.is_valid() or atlas.get_height() % blocks != 0:
			return
		var rect := Rect2i(origin + _position(props), Vector2i(atlas.get_width(), int(atlas.get_height() / blocks)))
		if not rect.has_area() or not VIEW.encloses(rect):
			return
		next_controls[action[0]] = {
			"rect": rect, "asset": asset, "blocks": blocks,
			"visible": name != "CloseButton" or bool(props.get("Visible", true)),
			"enabled": bool(props.get("Enabled", true)),
			"interactive": _interactive(props),
		}
	# Save and Load never coexist, so their frames may share a rectangle.
	# Overlap within either visible mode would make a painted hit ambiguous.
	var close: Rect2i = next_controls["close"]["rect"]
	for key in ["action_save", "action_load", "close"]:
		var rect: Rect2i = next_controls[key]["rect"]
		if key != "close" and rect.intersects(close):
			return
		for row in next_rows:
			if rect.intersects(row["rect"]):
				return
	rows = next_rows
	controls = next_controls
	uses_authored_form = true


func _is_child(props: Dictionary) -> bool:
	return props.get("Parent") == "SaveMenuWin"


func _position(props: Dictionary) -> Vector2i:
	return Vector2i(int(props.get("OffsetX", 0)), int(props.get("OffsetY", 0)))


func _interactive(props: Dictionary) -> bool:
	return bool(props.get("Enabled", true)) and bool(props.get("MouseControl", true))


func button(action: String, is_save_mode: bool) -> Dictionary:
	if action == "action":
		return controls["action_save" if is_save_mode else "action_load"]
	return controls[action]
