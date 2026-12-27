extends RefCounted
## Runtime ownership is not Delphi stream nesting. Resolve forward Parent
## references first, then visit siblings in stream order (reverse for picking).
## Callbacks are data, never methods invoked on the host by untrusted assets.

const TYPES := ["THyRGBPanel", "THyRGBBtn", "THyRGBNum", "THyRGBText"]
var capture := ""
var order: Array[String] = []
var _nodes := {}
var _prefix := ""
var form_class := ""
var _field_counts: Dictionary = {}
var _track_input_layout := false
var input_layout_revision := 0
const INPUT_STATE := ["visible", "enabled", "mouse", "OnClick", "OnMouseDown", "hit"]


func _init(track_input_layout := false) -> void:
	_track_input_layout = track_input_layout


func build(form: Dictionary, root_name: String = "", asset_prefix: String = "") -> bool:
	input_layout_revision += 1
	cancel_press()
	order.clear()
	_nodes.clear()
	_prefix = asset_prefix
	form_class = String(form.get("class", ""))
	_field_counts.clear()
	if not _collect(form, "") or (not root_name.is_empty() and not _nodes.has(root_name)):
		_nodes.clear()
		return false
	var children := {}
	for raw: String in _nodes:
		var folded := raw.to_lower()
		_field_counts[folded] = int(_field_counts.get(folded, 0)) + 1
	for id: String in _nodes:
		var parent: String = _nodes[id].parent
		if not children.has(parent):
			children[parent] = []
		children[parent].append(id)
	# Reject dangling parents and cycles rather than promoting their children.
	_visit("", children)
	if order.size() != _nodes.size():
		order.clear()
		_nodes.clear()
		return false
	if not root_name.is_empty():
		order.clear()
		_nodes[root_name].parent = ""
		_visit(root_name, children)
		for id in _nodes.keys():
			if not order.has(id):
				_nodes.erase(id)
	return not order.is_empty()


func _collect(raw: Dictionary, ancestor: String) -> bool:
	var kind := String(raw.get("class", ""))
	if kind in TYPES:
		var id := String(raw.get("name", ""))
		if id.is_empty() or _nodes.has(id):
			return false
		var props: Dictionary = raw.get("props", {})
		var native := props.has("SizeX") or props.has("SizeY")
		var bounds := Rect2i()
		for key in ["OffsetX", "OffsetY", "SizeX", "SizeY", "Left", "Top", "Width", "Height"]:
			if not props.get(key, 0) is int:
				return false
		# Left/Top are designer coordinates on Hy components, not client offsets.
		bounds.position = Vector2i(props.get("OffsetX", 0 if native else props.get("Left", 0)),
			props.get("OffsetY", 0 if native else props.get("Top", 0)))
		bounds.size = Vector2i(props.get("SizeX", props.get("Width", 0)), props.get("SizeY", props.get("Height", 0)))
		var file := String(props.get("Text", ""))
		var asset := ""
		if kind != "THyRGBText" and file.is_valid_filename() and file.get_extension().to_lower() in ["png", "jpg", "jpeg"]:
			asset = _prefix + file.get_basename()
		_nodes[id] = {
			"class": kind, "props": props.duplicate(), "parent": String(props.get("Parent", ancestor)),
			"local": bounds, "state": {
				"visible": bool(props.get("Visible", true)), "enabled": bool(props.get("Enabled", true)),
				"mouse": bool(props.get("MouseControl", true)), "asset": asset,
				"blocks": int(props.get("NumBlock", 10 if kind == "THyRGBNum" else 1)),
			},
		}
		ancestor = id
	for child in raw.get("children", []):
		if not _collect(child, ancestor):
			return false
	return true


func _visit(id: String, children: Dictionary) -> void:
	if not id.is_empty():
		order.append(id)
	for child in children.get(id, []):
		_visit(child, children)


# Delphi's published field names are case-insensitive. This is the raw
# authored component name, not its resource name or a guessed OnClick stem.
func field_identity(id: String, kind := "THyRGBBtn") -> String:
	if kind not in ["THyRGBBtn", "THyRGBPanel"] or not _nodes.has(id) or _nodes[id]["class"] != kind \
			or _field_counts.get(id.to_lower(), 0) != 1 or not valid_identifier(form_class) or not valid_identifier(id):
		return ""
	var identity := form_class.to_lower() + "." + id.to_lower()
	return identity if identity.length() <= 64 else ""


static func valid_identifier(value: String) -> bool:
	if value.is_empty() or value.length() > 48:
		return false
	var bytes := value.to_utf8_buffer()
	if bytes.size() != value.length():
		return false
	for i in bytes.size():
		var c: int = bytes[i]
		if not (c >= 65 and c <= 90 or c >= 97 and c <= 122 or i > 0 and (c >= 48 and c <= 57 or c == 95)):
			return false
	return true


func node(id: String) -> Dictionary:
	return _nodes.get(id, {}).duplicate(true)


func rect(id: String) -> Rect2i:
	if not _nodes.has(id):
		return Rect2i()
	var bounds: Rect2i = _nodes[id].local
	var parent: String = _nodes[id].parent
	while not parent.is_empty():
		bounds.position += _nodes[parent].local.position
		parent = _nodes[parent].parent
	return bounds


func set_rect(id: String, bounds: Rect2i) -> void:
	if _nodes.has(id):
		if _track_input_layout and _nodes[id].local != bounds:
			input_layout_revision += 1
		_nodes[id].local = bounds


# AutoSize uses one frame, not the full strip (4D4EC0). Resolve during
# initialization so placement, first hit and first paint cannot disagree.
func fit_atlas(id: String, load_surface: Callable) -> bool:
	if not _nodes.has(id) or not load_surface.is_valid():
		return false
	var n: Dictionary = _nodes[id]
	if not n.props.get("AutoSize", true):
		return n.local.has_area()
	var blocks := int(n.state.blocks)
	if blocks < 1 or n.state.asset.is_empty():
		return false
	var src: UrgalSurface = load_surface.call(n.state.asset)
	if src == null or not src.is_valid() or src.get_height() % blocks != 0:
		return false
	set_rect(id, Rect2i(n.local.position, Vector2i(src.get_width(), int(src.get_height() / blocks))))
	return true


func set_state(id: String, patch: Dictionary) -> void:
	if _nodes.has(id):
		var state: Dictionary = _nodes[id].state
		if _track_input_layout:
			for key in INPUT_STATE:
				if patch.has(key) and patch[key] != state.get(key):
					input_layout_revision += 1
					break
		state.merge(patch, true)
		if not capture.is_empty() and not interactive(capture):
			cancel_press()


func _inherits(id: String, key: String) -> bool:
	if not _nodes.has(id):
		return false
	while not id.is_empty():
		if not _nodes[id].state[key]:
			return false
		id = _nodes[id].parent
	return true


func visible(id: String) -> bool:
	return _inherits(id, "visible")


func enabled(id: String) -> bool:
	return _inherits(id, "enabled")


func interactive(id: String) -> bool:
	return visible(id) and enabled(id) and _inherits(id, "mouse")


func event_name(id: String, key: String) -> String:
	if not _nodes.has(id):
		return ""
	var n: Dictionary = _nodes[id]
	return String(n.state.get(key, n.props.get(key, "")))


# 4D86F3..4D8755: a child is reachable only through the half-open
# hit bounds of every sized parent. An unsized owner is a logical group.
func _inside(id: String, pos: Vector2i) -> bool:
	if not rect(id).has_point(pos):
		return false
	var parent: String = _nodes[id].parent
	while not parent.is_empty():
		var bounds := rect(parent)
		if bounds.has_area() and not bounds.has_point(pos):
			return false
		parent = _nodes[parent].parent
	return true


func hit_test(pos: Vector2i) -> String:
	for i in range(order.size() - 1, -1, -1):
		var id := order[i]
		if _inside(id, pos) and interactive(id) and (
				not event_name(id, "OnClick").is_empty() or not event_name(id, "OnMouseDown").is_empty()):
			var hit: Callable = _nodes[id].state.get("hit", Callable())
			if hit.is_null() or (hit.is_valid() and hit.call(id, pos - rect(id).position)):
				return id
	return ""


# Positive witnesses for this caller's code-bound release actions. The
# actual picker decides whether the sample belongs to the control. A miss,
# custom predicate, or ambiguous binding never attests a disabled action.
func release_action_candidates(bindings: Dictionary, canvas: Rect2i,
		sample_admitted: Callable) -> PackedStringArray:
	var names := PackedStringArray(release_action_targets(bindings, canvas, sample_admitted).keys())
	names.sort()
	return names


func release_action_targets(bindings: Dictionary, canvas: Rect2i, sample_admitted: Callable) -> Dictionary:
	var targets := {}
	if (not capture.is_empty() or order.size() > 2048 or bindings.size() > 128
			or not canvas.has_area() or not sample_admitted.is_valid()):
		return targets
	# Do not run script/alpha predicates merely to enumerate an input owner.
	for id in order:
		var custom: Variant = _nodes[id].state.get("hit", Callable())
		if interactive(id) and (not custom is Callable or not custom.is_null()):
			return targets
	var counts := {}
	for action in bindings.values():
		if action is String and not action.is_empty():
			counts[action] = counts.get(action, 0) + 1
	for id in order:
		var action: Variant = bindings.get(id)
		if (not action is String or counts.get(action, 0) != 1 or not interactive(id)
				or event_name(id, "OnClick").is_empty() or not event_name(id, "OnMouseDown").is_empty()):
			continue
		var bounds := rect(id).intersection(canvas)
		var parent: String = _nodes[id].parent
		while not parent.is_empty() and bounds.has_area():
			var enclosing := rect(parent)
			if enclosing.has_area():
				bounds = bounds.intersection(enclosing)
			parent = _nodes[parent].parent
		if bounds.has_area():
			var sample := bounds.get_center()
			if hit_test(sample) == id and bool(sample_admitted.call(sample)):
				targets[action] = sample
	return targets


func press(pos: Vector2i) -> String:
	if not capture.is_empty():
		return ""
	capture = hit_test(pos)
	return capture


func release(pos: Vector2i) -> String:
	var target := capture
	cancel_press()
	if not event_name(target, "OnClick").is_empty() and target == hit_test(pos):
		return target
	return ""


func cancel_press() -> void:
	capture = ""


# Pat* are counts of adjacent tiles, not absolute indices.
func frame(id: String, preview_focus := false, state_preview: Dictionary = {}) -> int:
	var n: Dictionary = _nodes[id]
	var s: Dictionary = n.state if state_preview.is_empty() else n.state.merged(state_preview, true)
	if s.has("frame"):
		return int(s.frame)
	var p: Dictionary = n.props
	var offset := maxi(1, int(p.get("PatNormal", 1)))
	var focus := maxi(0, int(p.get("PatFocus", 0)))
	var selected := maxi(0, int(p.get("PatSelected", 0)))
	var down := maxi(0, int(p.get("PatDown", 0)))
	if not enabled(id) or s.get("draw_disabled", false):
		return offset + focus + selected + down if int(p.get("PatDisable", 0)) > 0 else 0
	if selected > 0 and s.get("selected", false):
		return offset + focus + _animation(p, s, selected)
	if down > 0 and (capture == id or s.get("pressed", false)):
		return offset + focus + selected
	if focus > 0 and (preview_focus or s.get("hovered", false)):
		return offset + _animation(p, s, focus)
	# THyRGBBtn 4DC1B9..4DC287: the idle range also animates (e.g. MesWait).
	return _animation(p, s, offset) if offset > 1 else 0


func _animation(p: Dictionary, s: Dictionary, count: int) -> int:
	var tick := int(int(s.get("ticks", 0)) / maxi(1, int(p.get("AnimeWait", 1))))
	if count > 1 and p.get("AnimeType") == "batRoundtrip":
		var period := (count - 1) * 2
		return mini(tick % period, period - tick % period)
	return tick % count


func paint(dst: UrgalSurface, load_surface: Callable, font: HyBitmapFont = null) -> void:
	for id in order:
		paint_node(id, dst, load_surface, font)


func paint_node(id: String, dst: UrgalSurface, load_surface: Callable, font: HyBitmapFont = null) -> void:
	if not visible(id):
		return
	var n: Dictionary = _nodes[id]
	var s: Dictionary = n.state
	var p: Dictionary = n.props
	var bounds := rect(id)
	if not bounds.has_area():
		return
	if n["class"] == "THyRGBText":
		if font != null:
			var color := Color8(int(p.get("TextColorRed", 0)), int(p.get("TextColorGreen", 0)), int(p.get("TextColorBlue", 0)))
			font.draw_text_wrapped(dst, String(s.get("text", p.get("Text", ""))), bounds,
				s.get("color", color), Color.TRANSPARENT, int(s.get("font_size", p.get("FontSize", 16))))
		return
	if String(s.asset).is_empty() or int(s.blocks) <= 0:
		return
	var pos: Vector2i = bounds.position + Vector2i(s.get("offset", Vector2i.ZERO))
	# Sliding buttons cannot paint beyond their clipped tile. Defer asset
	# decoding until the first visible pixel; custom blitters own their bounds.
	if n["class"] == "THyRGBBtn" and not s.has("blit") and dst != null and dst.is_valid() \
			and not Rect2i(pos, bounds.size).intersects(Rect2i(Vector2i.ZERO, dst.image.get_size())):
		return
	var src: UrgalSurface = load_surface.call(s.asset)
	var tile := sprite_tile(src, s)
	if not tile.has_area():
		return
	if n["class"] == "THyRGBNum":
		var columns := clampi(int(p.get("Column", 1)), 1, 16)
		var digits := str(maxi(0, int(s.get("number", p.get("Number", 0))))).right(columns)
		if s.get("zero_pad", false):
			digits = digits.lpad(columns, "0")
		pos.x += (columns - digits.length()) * tile.size.x
		for ch in digits:
			_blit(dst, src, tile, pos, int(ch), s)
			pos.x += tile.size.x
	else:
		tile.size.x = mini(tile.size.x, bounds.size.x)
		_blit(dst, src, tile, pos, frame(id), s, bounds.size.y)


# Shared by painting and consumers that need to know if animation could
# change a bitmap tile. An invalid strip is identical to no strip.
static func sprite_tile(src: UrgalSurface, state: Dictionary) -> Rect2i:
	var blocks := int(state.get("blocks", 0))
	if blocks <= 0 or src == null or not src.is_valid():
		return Rect2i()
	var tile: Rect2i = state.get("tile", Rect2i(0, 0, src.get_width(), int(src.get_height() / blocks)))
	if not tile.has_area() or tile.position.x < 0 or tile.position.y < 0 or tile.end.x > src.get_width() \
			or tile.position.y + tile.size.y * blocks > src.get_height():
		return Rect2i()
	return tile


func _blit(dst: UrgalSurface, src: UrgalSurface, tile: Rect2i, pos: Vector2i, index: int, state: Dictionary, max_height := 2147483647) -> void:
	if index < 0 or index >= int(state.blocks):
		return
	tile.position.y += index * tile.size.y
	tile.size.y = mini(tile.size.y, max_height)
	var custom_blit: Callable = state.get("blit", Callable())
	if custom_blit.is_valid():
		custom_blit.call(src.image, tile, pos)
	else:
		dst.blit_alpha(src, tile, pos, int(state.get("alpha", 255)))
