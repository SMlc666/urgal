extends RefCounted

## SR.exe SubWin runtime layout: DFM gives the button descriptors but the
## TSubWinUnit controller assigns all runtime offsets and transition state.

enum Phase { CLOSED, OPENING, READY, CLOSING }
const SLIDE_TICKS := 12
const FRAME_SECONDS := 1.0 / 30.0 # Port AVG clock; the native equations use ticks.
const ACTIONS := ["hide", "skip", "auto", "backlog", "save", "load", "config", "title", "exit"]

# Eligibility bits are keyed to original DFM Tags (ACTIONS indices).
const NO_RUNTIME_RESTRICTIONS := 0
const BLOCK_SAVE := 1 << 4
const BLOCK_EXIT := 1 << 8
const BLOCK_SKIP_AUTO := (1 << 1) | (1 << 2)
const BLOCK_MESSAGE_ACTIONS := (1 << 0) | BLOCK_SKIP_AUTO | (1 << 3)
const BLOCK_DURING_SCRIPT_PAUSE := (1 << 0) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6)

var _runtime_disabled := NO_RUNTIME_RESTRICTIONS
var phase := Phase.CLOSED
var slide_tick := 0
var hovered_id := ""
var _hover_ticks := 0
var _queued_action := ""
var _pressed_id := ""
var _rows: Array[Dictionary] = []
var _parent_origin := Vector2i.ZERO
var uses_authored_form := false


func _init() -> void:
	_set_fallback()


func set_form(form: Dictionary) -> void:
	_set_fallback()
	if form.get("class", "") != "TSubWinUnit":
		return
	var by_tag := {}
	var menu_props := {}
	var found_menu := false
	for child in form.get("children", []):
		var props: Dictionary = child.get("props", {})
		if child.get("class", "") == "THyRGBPanel" and child.get("name", "") == "MenuWin":
			if found_menu:
				return
			found_menu = true
			menu_props = props
		elif child.get("class", "") == "THyRGBBtn" and props.get("Parent", "") == "MenuWin":
			var tag := int(props.get("Tag", 0))
			if tag < 0 or tag >= ACTIONS.size() or by_tag.has(tag) or props.get("OnClick", "") != "MenuBtnClick":
				return
			var row := _descriptor(tag, props)
			if row.is_empty():
				return
			by_tag[tag] = row
	if not found_menu or by_tag.size() != ACTIONS.size():
		return
	# Native constructor 00430120 wires the nine component fields in Tag
	# order. The DFM's runtime Parent is authoritative, not designer Left/Top.
	_rows.clear()
	_parent_origin = Vector2i(int(menu_props.get("OffsetX", 0)), int(menu_props.get("OffsetY", 0)))
	for i in range(ACTIONS.size()):
		_rows.append(by_tag[i])
	uses_authored_form = true


func _set_fallback() -> void:
	_rows.clear()
	_parent_origin = Vector2i.ZERO
	uses_authored_form = false
	for i in range(ACTIONS.size()):
		_rows.append(_descriptor(i, {
			"Text": "Menu%02d.png" % (i + 1), "SizeX": 180, "SizeY": 24,
			"NumBlock": 5, "PatFocus": 3, "PatDisable": 1, "AnimeWait": 4,
		}))


func _descriptor(tag: int, props: Dictionary) -> Dictionary:
	var file := String(props.get("Text", ""))
	var size := Vector2i(int(props.get("SizeX", 0)), int(props.get("SizeY", 0)))
	var normal := int(props.get("PatNormal", 1))
	var focus := int(props.get("PatFocus", 0))
	var selected := int(props.get("PatSelected", 0))
	var down := int(props.get("PatDown", 0))
	var disabled := int(props.get("PatDisable", 0))
	var blocks := int(props.get("NumBlock", 1))
	if file.is_empty() or file.get_file() != file or file.contains("\\") or size.x <= 0 or size.y <= 0:
		return {}
	if normal < 1 or focus < 0 or selected < 0 or down < 0 or disabled < 0 \
			or normal + focus + selected + down + disabled != blocks:
		return {}
	return {
		"id": ACTIONS[tag], "tag": tag, "asset": "SR/" + file.get_basename(), "size": size,
		"blocks": blocks, "normal_count": normal, "focus_count": focus,
		"disabled_index": normal + focus + selected + down if disabled > 0 else 0,
		"anim_wait": maxi(1, int(props.get("AnimeWait", 1))),
		"ping_pong": props.get("AnimeType", "") == "batRoundtrip",
		"visible": bool(props.get("Visible", true)),
		"enabled": bool(props.get("Enabled", true)),
		"mouse_control": bool(props.get("MouseControl", true)),
	}


func open(immediate: bool = false, runtime_disabled: int = NO_RUNTIME_RESTRICTIONS) -> void:
	cancel_press()
	_runtime_disabled = runtime_disabled
	phase = Phase.READY if immediate else Phase.OPENING
	slide_tick = SLIDE_TICKS if immediate else 0
	hovered_id = ""
	_hover_ticks = 0
	_queued_action = ""


func is_ready() -> bool:
	return phase == Phase.READY


func cancel_press() -> void:
	_pressed_id = ""


func left_button(pos: Vector2i, pressed: bool) -> bool:
	# MenuBtnClick is OnClick, not OnMouseDown. Both hits must refer
	# to the same enabled row in the same ready menu.
	if pressed:
		if _pressed_id.is_empty():
			_pressed_id = hit_test(pos)
		return false
	var captured := _pressed_id
	cancel_press()
	return not captured.is_empty() and captured == hit_test(pos) and begin_close(captured)


func begin_close(action: String = "") -> bool:
	if not is_ready() or (not action.is_empty() and not get_focus_ids().has(action)):
		return false
	cancel_press()
	phase = Phase.CLOSING
	slide_tick = 0
	_queued_action = action
	hovered_id = ""
	_hover_ticks = 0
	return true


func take_completed_action() -> String:
	if phase != Phase.CLOSED:
		return ""
	var action := _queued_action
	_queued_action = ""
	return action


func advance_tick() -> bool:
	match phase:
		Phase.OPENING:
			if slide_tick == SLIDE_TICKS:
				phase = Phase.READY
			else:
				slide_tick += 1
			return true
		Phase.CLOSING:
			if slide_tick == SLIDE_TICKS:
				phase = Phase.CLOSED
			else:
				slide_tick += 1
			return true
		Phase.READY:
			if not hovered_id.is_empty():
				_hover_ticks += 1
				return true
	return false


func set_hovered(action: String) -> bool:
	if not is_ready() or action == hovered_id or (not action.is_empty() and not get_focus_ids().has(action)):
		return false
	hovered_id = action
	_hover_ticks = 0
	return true


func _is_enabled(row: Dictionary) -> bool:
	return bool(row["enabled"]) and (_runtime_disabled & (1 << int(row["tag"]))) == 0


func get_focus_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if not is_ready():
		return ids
	for row in _rows:
		if bool(row["visible"]) and _is_enabled(row):
			ids.append(String(row["id"]))
	return ids


func _row_rect(index: int, size: Vector2i) -> Rect2i:
	# 00430594: native init sets row Y. 004339AC / 00433CD8:
	# sets X in controller state, replacing each DFM designer OffsetX.
	var settled_x := 190 + 10 * index
	var x := settled_x
	if phase == Phase.OPENING:
		x = -180 if slide_tick == 0 else maxi(-180, settled_x + mini(0, (slide_tick - 4 - index) * 100))
	elif phase == Phase.CLOSING:
		x = maxi(-180, settled_x + mini(0, (8 - slide_tick - index) * 100))
	return Rect2i(_parent_origin + Vector2i(x, 100 + 32 * index), size)


func _atlas_frame(row: Dictionary) -> int:
	# Native THyRGBBtn::ChangeState / CallOnAnime: Pat* are counts;
	# for SR Menu01..09 normal=0, focused=1..3, disabled=4.
	if not _is_enabled(row):
		return int(row["disabled_index"])
	var count := int(row["focus_count"])
	if is_ready() and hovered_id == row["id"] and count > 0:
		var t := int(_hover_ticks / int(row["anim_wait"]))
		var relative := t % count
		if bool(row["ping_pong"]) and count > 1:
			var period := 2 * (count - 1)
			var position := t % period
			relative = mini(position, period - position)
		return int(row["normal_count"]) + relative
	return 0


func get_paint_rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if phase == Phase.CLOSED:
		return result
	for i in range(_rows.size()):
		var row := _rows[i]
		if bool(row["visible"]):
			result.append({
				"id": row["id"], "asset": row["asset"], "blocks": row["blocks"],
				"rect": _row_rect(i, row["size"]), "frame": _atlas_frame(row),
				"interactive": _is_enabled(row) and bool(row["mouse_control"]),
			})
	return result


func hit_test(pos: Vector2i) -> String:
	if not is_ready() or pos.x < 0 or pos.y < 0:
		return ""
	for row in get_paint_rows():
		var rect: Rect2i = row["rect"]
		if bool(row["interactive"]) and rect.has_point(pos):
			return String(row["id"])
	return ""
