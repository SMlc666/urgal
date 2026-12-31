extends RefCounted

## SR save dialog policy. Placement, enabled/visible ancestry, sprite state,
## picking and click capture are owned by the same component tree.
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const VIEW := Rect2i(0, 0, 640, 480)
const MAX_SCROLL := HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS
const BUTTONS := {
	"SaveButton": "action", "LoadButton": "action", "CloseButton": "close",
	"UpButton": "scroll_up", "DownButton": "scroll_down",
}
const ROOT := "SaveMenuWin"
var tree := ComponentTree.new()
var uses_authored_form := false
var rail := {"rect": Rect2i(), "thumb_size": Vector2i()}
var _load_surface: Callable
var _rail_allowed := false


func set_form(form: Dictionary, load_surface: Callable) -> void:
	rail = {"rect": Rect2i(), "thumb_size": Vector2i()}
	_rail_allowed = false
	_load_surface = load_surface
	uses_authored_form = form.get("class") == "TSaveMenu" and load_surface.is_valid() and _install(form)
	if not uses_authored_form:
		tree.build({}, ROOT, "SR/")


func _install(form: Dictionary) -> bool:
	if not tree.build(form, ROOT, "SR/") or tree.node(ROOT).get("class") != "THyRGBPanel":
		return false
	var occupied: Array[Rect2i] = []
	for i in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var id := "SaveData%d" % (i + 1)
		var row := tree.node(id)
		if row.get("class") != "THyRGBPanel" or tree.event_name(id, "OnMouseDown") != "SaveDataMouseDown" \
				or int(row.props.get("Tag", 0)) != i or not _clear(tree.rect(id), occupied):
			return false
		occupied.append(tree.rect(id))
	for id: String in BUTTONS:
		var n := tree.node(id)
		if n.is_empty() and id in ["UpButton", "DownButton"]:
			continue
		if n.get("class") != "THyRGBBtn" or tree.event_name(id, "OnClick") != id + "Click" \
				or n.state.asset.is_empty() or n.state.blocks != 4:
			return false
		for key in ["PatNormal", "PatFocus", "PatDown", "PatDisable"]:
			if int(n.props.get(key, 1 if key == "PatNormal" else 0)) != 1:
				return false
		if not tree.fit_atlas(id, _load_surface):
			return false
		# Save and Load are mutually exclusive and can share a rectangle.
		if not _clear(tree.rect(id), occupied):
			return false
		if id == "LoadButton":
			occupied.append(tree.rect("SaveButton"))
		if id != "SaveButton":
			occupied.append(tree.rect(id))
	_rail_allowed = _valid_rail(occupied) and tree.visible("ScrollBack") and tree.visible("ScrollBar")
	if _rail_allowed:
		rail = {"rect": tree.rect("ScrollBack"), "thumb_size": tree.rect("ScrollBar").size}
	else:
		tree.set_state("ScrollBack", {"visible": false, "mouse": false})
		tree.set_state("ScrollBar", {"visible": false, "mouse": false})
	for i in range(1, HyOriginalLayout.SAVE_VISIBLE_ROWS + 1):
		# Keep the existing bitmap font's insets, relative to authored fields.
		for prefix in ["SaveInfo", "FileInfo"]:
			var id := String(prefix) + str(i)
			var n := tree.node(id)
			if n.get("class") == "THyRGBText":
				var bounds: Rect2i = n.local
				bounds.position += Vector2i(4, 0) if prefix == "SaveInfo" else Vector2i(10, -1)
				bounds.size.x += 24 if prefix == "SaveInfo" else -10
				tree.set_rect(id, bounds)
				tree.set_state(id, {"font_size": 16 if prefix == "SaveInfo" else 12, "color": Color(0.05, 0.05, 0.08)})
	return true


func _clear(bounds: Rect2i, occupied: Array[Rect2i]) -> bool:
	if not bounds.has_area() or not VIEW.encloses(bounds):
		return false
	for other in occupied:
		if bounds.intersects(other):
			return false
	return true


func _valid_rail(occupied: Array[Rect2i]) -> bool:
	var thumb := tree.node("ScrollBar")
	if tree.node("ScrollBack").get("class") != "THyRGBPanel" or thumb.get("class") != "THyRGBBtn" \
			or thumb.parent != "ScrollBack" or thumb.state.blocks != 2 or thumb.props.get("PatFocus") != 1:
		return false
	for id in ["ScrollBack", "ScrollBar"]:
		if tree.event_name(id, "OnMouseDown") != id + "MouseDown" or tree.event_name(id, "OnMouseMove") != id + "MouseMove":
			return false
	var track := tree.rect("ScrollBack")
	var bar := tree.rect("ScrollBar")
	return _clear(track, occupied) and track.encloses(bar) and bar.has_area() and bar.size.y < track.size.y \
		and _has_thumb_art()


func _has_thumb_art() -> bool:
	if not _load_surface.is_valid() or tree.node("ScrollBar").is_empty():
		return false
	var src: UrgalSurface = _load_surface.call(tree.node("ScrollBar").state.asset)
	var size := tree.rect("ScrollBar").size
	return src != null and src.is_valid() and src.get_width() == size.x and src.get_height() == 2 * size.y


func thumb_rect(top: int) -> Rect2i:
	var track := tree.rect("ScrollBack")
	var thumb := tree.rect("ScrollBar")
	var travel := track.size.y - thumb.size.y
	# 444498 truncates, with Urgal's max top=90 (native 89).
	thumb.position.y = track.position.y + int(clampi(top, 0, MAX_SCROLL) * travel / MAX_SCROLL)
	return thumb


func scroll_top_at_y(y: int) -> int:
	var track := tree.rect("ScrollBack")
	var height := tree.rect("ScrollBar").size.y
	var travel := maxi(1, track.size.y - height)
	# 4446B0 centers the thumb instead of retaining the grab offset.
	return int(clampi(y - track.position.y - int(height / 2), 0, travel) * MAX_SCROLL / travel)


func _sync(top: int, save: bool) -> void:
	tree.set_state("SaveButton", {"visible": save})
	tree.set_state("LoadButton", {"visible": not save})
	tree.set_state("ScrollBack", {"visible": _rail_allowed and _has_thumb_art()})
	var thumb := thumb_rect(top)
	thumb.position -= tree.rect("ScrollBack").position
	tree.set_rect("ScrollBar", thumb)


func button(action: String, save: bool) -> Dictionary:
	var id := "CloseButton" if action == "close" else ("SaveButton" if save else "LoadButton")
	return {"rect": tree.rect(id), "enabled": tree.enabled(id), "visible": tree.visible(id)}


func _command(id: String, top: int) -> Dictionary:
	if BUTTONS.has(id):
		return {"type": BUTTONS[id]}
	if id == "ScrollBar":
		return {"type": "scroll_thumb"}
	if id == "ScrollBack":
		return {"type": "scroll_track"}
	if tree.event_name(id, "OnMouseDown") == "SaveDataMouseDown":
		return {"type": "slot", "slot": top + int(tree.node(id).props.get("Tag", 0))}
	return {"type": "none"}


func hit_test(pos: Vector2i, top: int, save: bool) -> Dictionary:
	_sync(top, save)
	return _command(tree.hit_test(pos), top)


func press(pos: Vector2i, top: int, save: bool) -> Dictionary:
	_sync(top, save)
	var id := tree.press(pos)
	# Rows are immediate MouseDown targets; only the rail keeps a drag.
	if not id.is_empty() and not BUTTONS.has(id) and id not in ["ScrollBack", "ScrollBar"]:
		tree.cancel_press()
	return _command(id, top)


func release(pos: Vector2i, top: int, save: bool) -> Dictionary:
	_sync(top, save)
	return _command(tree.release(pos), top)


func cancel_press() -> void:
	tree.cancel_press()


func captured_scroll() -> bool:
	return tree.capture in ["ScrollBack", "ScrollBar"]


func has_capture() -> bool:
	return not tree.capture.is_empty()


# Selection can survive scrolling, but the target must be a currently
# presented, usable row at paint, press AND dispatch. Blank rows are Save-only.
func can_target(save: bool, slots: Array[Dictionary], top: int, slot: int) -> bool:
	if slot < 0 or slot >= slots.size() or slot >= HyOriginalLayout.SAVE_TOTAL_SLOTS:
		return false
	var row := slot - top
	return row >= 0 and row < HyOriginalLayout.SAVE_VISIBLE_ROWS \
		and tree.interactive("SaveData%d" % (row + 1)) and (save or bool(slots[slot].get("loadable", false)))


func paint(dst: UrgalSurface, font: HyBitmapFont, save: bool, slots: Array[Dictionary], top: int, selected: int, hover: String, pressed: String) -> void:
	_sync(top, save)
	var can_act := can_target(save, slots, top, selected)
	for id: String in BUTTONS:
		var action: String = BUTTONS[id]
		var state := {"hovered": hover == action, "pressed": pressed == action}
		if action == "action":
			# Slot eligibility is checked live by the VM guard, not cached
			# at paint time (slot metadata may change between frames).
			state.draw_disabled = not can_act
		tree.set_state(id, state)
	tree.set_state("ScrollBar", {"hovered": hover == "scroll_thumb"})
	var row := "SaveData%d" % (selected - top + 1)
	tree.set_state("MenuLight", {"visible": can_act})
	var light := tree.node("MenuLight")
	var origin := tree.rect(row).position + Vector2i.DOWN - tree.rect(light.parent).position
	tree.set_rect("MenuLight", Rect2i(origin, light.local.size))
	for i in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var slot := top + i
		var meta: Dictionary = slots[slot] if slot >= 0 and slot < slots.size() else {}
		var left := "%2d" % (slot + 1)
		var right := ""
		if meta.get("exists", false):
			left += " %02d/%02d %02d:%02d" % [meta.get("month", 0), meta.get("day", 0), meta.get("hour", 0), meta.get("minute", 0)]
			right = String(meta.get("mtime_str", "SCR%04d" % int(meta.get("script_id", 1))))
		if save and selected == slot and not String(meta.get("save_error", "")).is_empty():
			right = meta.save_error
		elif not save and not String(meta.get("reason", "")).is_empty() and (not meta.get("loadable", false) or selected != slot):
			right = meta.reason
		tree.set_state("SaveInfo%d" % (i + 1), {"visible": true, "text": left})
		tree.set_state("FileInfo%d" % (i + 1), {"visible": not right.is_empty(), "text": right})
	tree.paint(dst, _load_surface, font)
