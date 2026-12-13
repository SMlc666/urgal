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
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
var tree := ComponentTree.new()
var _names: Array[String] = []
var uses_authored_form := false


func _init() -> void:
	set_form({})


func set_form(form: Dictionary) -> void:
	uses_authored_form = form.get("class") == "TSubWinUnit" and _bind(form)
	if not uses_authored_form:
		var children := [{"name": "MenuWin", "class": "THyRGBPanel", "props": {"SizeX": 640, "SizeY": 480}}]
		for i in range(ACTIONS.size()):
			children.append({"name": "MenuBtn%d" % (i + 1), "class": "THyRGBBtn", "props": {
				"Parent": "MenuWin", "Tag": i, "OnClick": "MenuBtnClick",
				"Text": "Menu%02d.png" % (i + 1), "SizeX": 180, "SizeY": 24,
				"NumBlock": 5, "PatFocus": 3, "PatDisable": 1, "AnimeWait": 4,
			}})
		_bind({"children": children})


func _bind(form: Dictionary) -> bool:
	if not tree.build(form, "MenuWin", "SR/") or tree.node("MenuWin")["class"] != "THyRGBPanel":
		return false
	# 00430120 binds in Tag order, not Delphi stream order.
	var by_tag := {}
	for id in tree.order:
		var n := tree.node(id)
		if n["class"] != "THyRGBBtn":
			continue
		var tag := int(n.props.get("Tag", 0))
		if tag < 0 or tag >= ACTIONS.size() or by_tag.has(tag) or tree.event_name(id, "OnClick") != "MenuBtnClick":
			return false
		var total := int(n.props.get("PatNormal", 1))
		if total < 1 or n.state.asset.is_empty() or not n.local.has_area():
			return false
		for key in ["PatFocus", "PatSelected", "PatDown", "PatDisable"]:
			var count := int(n.props.get(key, 0))
			if count < 0:
				return false
			total += count
		if total != int(n.state.blocks):
			return false
		by_tag[tag] = id
	if by_tag.size() != ACTIONS.size():
		return false
	_names.clear()
	for tag in range(ACTIONS.size()):
		_names.append(by_tag[tag])
	return true


func open(immediate: bool = false, runtime_disabled: int = NO_RUNTIME_RESTRICTIONS) -> void:
	cancel_press()
	_runtime_disabled = runtime_disabled
	tree.set_state("MenuWin", {"visible": true})
	for tag in range(_names.size()):
		var id := _names[tag]
		tree.set_state(id, {"enabled": bool(tree.node(id).props.get("Enabled", true)) and (_runtime_disabled & (1 << tag)) == 0})
	phase = Phase.READY if immediate else Phase.OPENING
	slide_tick = SLIDE_TICKS if immediate else 0
	hovered_id = ""
	_hover_ticks = 0
	_queued_action = ""


func is_ready() -> bool:
	return phase == Phase.READY


func cancel_press() -> void:
	tree.cancel_press()


func left_button(pos: Vector2i, pressed: bool) -> bool:
	if not is_ready():
		return false
	_sync()
	if pressed:
		tree.press(pos)
		return false
	var tag := _names.find(tree.release(pos))
	return tag >= 0 and begin_close(ACTIONS[tag])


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


func get_focus_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if is_ready():
		for tag in range(_names.size()):
			if tree.visible(_names[tag]) and tree.enabled(_names[tag]):
				ids.append(ACTIONS[tag])
	return ids


func _sync() -> void:
	for tag in range(_names.size()):
		var id := _names[tag]
		tree.set_rect(id, _row_rect(tag, tree.rect(id).size))
		tree.set_state(id, {"hovered": is_ready() and hovered_id == ACTIONS[tag], "ticks": _hover_ticks})


func _row_rect(index: int, size: Vector2i) -> Rect2i:
	# 00430594: native init sets row Y. 004339AC / 00433CD8:
	# sets X in controller state, replacing each DFM designer OffsetX.
	var settled_x := 190 + 10 * index
	var x := settled_x
	if phase == Phase.OPENING:
		x = -180 if slide_tick == 0 else maxi(-180, settled_x + mini(0, (slide_tick - 4 - index) * 100))
	elif phase == Phase.CLOSING:
		x = maxi(-180, settled_x + mini(0, (8 - slide_tick - index) * 100))
	return Rect2i(Vector2i(x, 100 + 32 * index), size)


func paint(dst: UrgalSurface, load_surface: Callable) -> void:
	if phase != Phase.CLOSED:
		_sync()
		tree.paint(dst, load_surface)


func get_paint_rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if phase == Phase.CLOSED:
		return result
	_sync()
	for tag in range(_names.size()):
		var id := _names[tag]
		if tree.visible(id):
			var state: Dictionary = tree.node(id).state
			result.append({
				"id": ACTIONS[tag], "asset": state.asset, "blocks": state.blocks,
				"rect": tree.rect(id), "frame": tree.frame(id), "interactive": tree.interactive(id),
			})
	return result


func hit_test(pos: Vector2i) -> String:
	if not is_ready() or pos.x < 0 or pos.y < 0:
		return ""
	_sync()
	var tag := _names.find(tree.hit_test(pos))
	return ACTIONS[tag] if tag >= 0 else ""
