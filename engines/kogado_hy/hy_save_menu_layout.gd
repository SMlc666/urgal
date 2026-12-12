extends RefCounted

# Shared geometry for Save/Load rows, controls and authored scrollbar.
# Urgal retains 100 slots; native SR has 99 (max native top=89).
const MODE_NODES := {
	"SaveButton": ["action_save", "SaveButtonClick"],
	"LoadButton": ["action_load", "LoadButtonClick"],
	"CloseButton": ["close", "CloseButtonClick"],
}
const VIEW := Rect2i(0, 0, 640, 480)
const MAX_SCROLL := HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS

var uses_authored_form := false
var rows: Array[Dictionary] = []
var controls := {}
var rail := {}


func _init() -> void:
	_fallback()


func _fallback() -> void:
	uses_authored_form = false
	rail = {
		"rect": HyOriginalLayout.SAVE_SCROLL_BACK_RECT,
		"thumb_size": Vector2i(HyOriginalLayout.SAVE_SCROLL_BACK_RECT.size.x, HyOriginalLayout.SAVE_SCROLL_BAR_H),
		"thumb_x": 0, "asset": "SR/SaveScrollBar", "track_interactive": true,
		"thumb_interactive": true, "visible": true,
	}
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
	var authored_rail := _project_rail(nodes, origin, load_surface)
	if not authored_rail.is_empty() and _rail_clears_controls(authored_rail["rect"]):
		rail = authored_rail
	elif not _rail_clears_controls(rail["rect"]):
		# Never paint a fallback rail on top of relocated authored controls.
		rail["visible"] = false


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



func _project_rail(nodes: Dictionary, origin: Vector2i, load_surface: Callable) -> Dictionary:
	var back: Dictionary = nodes.get("ScrollBack", {})
	var thumb: Dictionary = nodes.get("ScrollBar", {})
	var bp: Dictionary = back.get("props", {})
	var tp: Dictionary = thumb.get("props", {})
	if back.get("class") != "THyRGBPanel" or not _is_child(bp) or bp.get("OnMouseDown") != "ScrollBackMouseDown" \
			or bp.get("OnMouseMove") != "ScrollBackMouseMove" or thumb.get("class") != "THyRGBBtn" \
			or tp.get("Parent") != "ScrollBack" or tp.get("OnMouseDown") != "ScrollBarMouseDown" \
			or tp.get("OnMouseMove") != "ScrollBarMouseMove" or int(tp.get("NumBlock", 0)) != 2 \
			or int(tp.get("PatFocus", 0)) != 1 or int(tp.get("PatNormal", 1)) != 1:
		return {}
	var file := String(tp.get("Text", ""))
	if file.get_extension().to_lower() != "png" or file.get_file() != file or file.contains("\\"):
		return {}
	var rect := Rect2i(origin + _position(bp), Vector2i(int(bp.get("SizeX", 0)), int(bp.get("SizeY", 0))))
	var thumb_size := Vector2i(int(tp.get("SizeX", 0)), int(tp.get("SizeY", 0)))
	var thumb_x := int(tp.get("OffsetX", 0))
	if not rect.has_area() or not VIEW.encloses(rect) or thumb_size.x <= 0 or thumb_size.y <= 0 \
			or thumb_x < 0 or thumb_x + thumb_size.x > rect.size.x or thumb_size.y >= rect.size.y:
		return {}
	var asset := "SR/" + file.get_basename()
	var atlas: UrgalSurface = load_surface.call(asset)
	if not _valid_rail_atlas(atlas, thumb_size):
		return {}
	var visible := bool(bp.get("Visible", true))
	return {
		"rect": rect, "thumb_size": thumb_size, "thumb_x": thumb_x, "asset": asset,
		"visible": visible and bool(tp.get("Visible", true)),
		"track_interactive": visible and _interactive(bp), "thumb_interactive": _interactive(tp),
	}


func _rail_clears_controls(rect: Rect2i) -> bool:
	if rect.intersects(HyOriginalLayout.SAVE_UP_RECT) or rect.intersects(HyOriginalLayout.SAVE_DOWN_RECT):
		return false
	for row in rows:
		if bool(row["visible"]) and rect.intersects(row["rect"]):
			return false
	for control in controls.values():
		if bool(control["visible"]) and rect.intersects(control["rect"]):
			return false
	return true


func _valid_rail_atlas(atlas: UrgalSurface, thumb_size: Vector2i) -> bool:
	return atlas != null and atlas.is_valid() and atlas.get_width() == thumb_size.x and atlas.get_height() == 2 * thumb_size.y


func rail_atlas(load_surface: Callable) -> UrgalSurface:
	if not bool(rail["visible"]):
		return null
	var atlas: UrgalSurface = load_surface.call(rail["asset"])
	return atlas if _valid_rail_atlas(atlas, rail["thumb_size"]) else null


func thumb_rect(top: int) -> Rect2i:
	var track: Rect2i = rail["rect"]
	var thumb: Vector2i = rail["thumb_size"]
	var travel := track.size.y - thumb.y
	# 444498 positions the thumb by truncating, with the port's max top=90.
	var y := floori(float(clampi(top, 0, MAX_SCROLL) * travel) / float(MAX_SCROLL))
	return Rect2i(track.position + Vector2i(int(rail["thumb_x"]), y), thumb)


func scroll_top_at_y(y: int) -> int:
	var track: Rect2i = rail["rect"]
	var thumb: Vector2i = rail["thumb_size"]
	var travel := track.size.y - thumb.y
	# 4446B0 centers the thumb, it does not retain the grab offset.
	var centered := y - track.position.y - floori(float(thumb.y) / 2.0)
	return floori(float(clampi(centered, 0, travel) * MAX_SCROLL) / float(travel))


func scroll_hit(pos: Vector2i, top: int) -> String:
	if bool(rail["thumb_interactive"]) and thumb_rect(top).has_point(pos):
		return "scroll_thumb"
	var track: Rect2i = rail["rect"]
	return "scroll_track" if bool(rail["track_interactive"]) and track.has_point(pos) else ""
