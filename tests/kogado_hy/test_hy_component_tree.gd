extends SceneTree

## No SR profile, callback names, assets or real fonts required.
const Components := preload("res://engines/kogado_hy/hy_component_tree.gd")
const COLORS := [Color.RED, Color.GREEN, Color.BLUE, Color.CYAN, Color.MAGENTA, Color.YELLOW, Color8(70, 70, 70)]
var failures := 0
var assets := {}


class CaptionProbe extends HyBitmapFont:
	var drawn := ""
	func draw_text_wrapped(dst: UrgalSurface, value: String, rect: Rect2i, color: Color = Color.WHITE,
			_shadow: Color = Color.BLACK, _height: int = 23, _limit: int = -1) -> int:
		drawn = value
		dst.image.set_pixelv(rect.position, color)
		return value.length()


func _expect(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _asset(path: String) -> UrgalSurface:
	return assets.get(path)


func _form() -> Dictionary:
	# The button's explicit parent occurs later in the stream. Its sibling
	# inherits parent by nesting; both overlap. Left/Top are designer noise.
	return {"class": "TWidgetGallery", "children": [
		{"class": "THyRGBPanel", "name": "Canvas", "props": {
			"SizeX": 100, "SizeY": 60, "OffsetX": 3, "OffsetY": 2, "Left": 800, "Top": 500}},
		{"class": "THyRGBBtn", "name": "Lower", "props": {
			"Parent": "Shelf", "SizeX": 12, "SizeY": 6, "OffsetX": 4, "OffsetY": 2,
			"Text": "lower.png", "OnClick": "ChooseLower"}},
		{"class": "THyRGBPanel", "name": "Shelf", "props": {
			"Parent": "Canvas", "SizeX": 40, "SizeY": 32, "OffsetX": 10, "OffsetY": 8,
			"Text": "panel.png"}, "children": [
			{"class": "THyRGBBtn", "name": "Upper", "props": {
				"SizeX": 12, "SizeY": 6, "OffsetX": 8, "OffsetY": 2, "Text": "upper.png",
				"NumBlock": 7, "PatFocus": 3, "PatSelected": 1, "PatDown": 1, "PatDisable": 1,
				"AnimeType": "batRoundtrip", "AnimeWait": 2, "OnClick": "ChooseUpper"}},
			{"class": "THyRGBNum", "name": "Counter", "props": {
				"SizeX": 6, "SizeY": 3, "OffsetX": 3, "OffsetY": 15, "Text": "digits.png", "Column": 3}},
			{"class": "THyRGBText", "name": "Caption", "props": {
				"SizeX": 30, "SizeY": 10, "OffsetX": 4, "OffsetY": 20, "Text": "A", "TextColorGreen": 255}},
			{"class": "THyRGBPanel", "name": "Rail", "props": {
				"SizeX": 12, "SizeY": 4, "OffsetX": 25, "OffsetY": 2,
				"OnMouseDown": "BeginDrag", "OnMouseMove": "Scrub"}},
		]},
	]}


func _initialize() -> void:
	var button := UrgalSurface.new(12, 42, Color.BLACK)
	for i in range(COLORS.size()):
		button.image.fill_rect(Rect2i(0, i * 6, 12, 6), COLORS[i])
	var digits := UrgalSurface.new(2, 30, Color.BLACK)
	for i in range(10):
		digits.image.fill_rect(Rect2i(0, i * 3, 2, 3), Color8(i * 20, 0, 0))
	assets = {"pack/upper": button, "pack/lower": UrgalSurface.new(12, 6, Color.BLUE),
		"pack/panel": UrgalSurface.new(40, 32, Color.WHITE), "pack/digits": digits}
	_check_tree()
	_check_release_candidates()
	_check_invalid()
	_check_atlas()
	_check_button_clipping()
	print("Hy component tree failures=", failures)
	quit(0 if failures == 0 else 1)


func _check_tree() -> void:
	var tree := Components.new()
	var form := _form()
	var original := form.duplicate(true)
	_expect(tree.build(form, "Canvas", "pack/"), "forward parent and nested children")
	var dst := UrgalSurface.new(110, 70, Color.BLACK)
	var font := CaptionProbe.new()
	var upper := Rect2i(21, 12, 12, 6)
	var overlap := Vector2i(22, 13)
	var lower := Vector2i(18, 13)
	tree.set_state("Counter", {"number": 42})
	tree.paint(dst, _asset, font)
	_expect(tree.rect("Upper") == upper and tree.hit_test(overlap) == "Upper"
		and dst.image.get_pixelv(overlap) == Color.RED, "topmost painted sibling receives overlap")
	_expect(tree.hit_test(lower) == "Lower" and dst.image.get_pixelv(lower) == Color.BLUE,
		"lower sibling remains exposed at left edge")
	_expect(tree.hit_test(upper.end - Vector2i.ONE) == "Upper" and tree.hit_test(upper.end).is_empty()
		and dst.image.get_pixelv(upper.end) == Color.WHITE, "exclusive lower-right boundary and panel background")
	_expect(dst.image.get_pixel(16, 25) == Color.WHITE and dst.image.get_pixel(18, 25) == Color8(80, 0, 0)
		and dst.image.get_pixel(20, 25) == Color8(40, 0, 0), "right-aligned decimal columns leave leading cell empty")
	_expect(font.drawn == "A" and dst.image.get_pixel(17, 30) == Color.GREEN, "caption content, color and bounds")
	tree.set_state("Caption", {"text": "B"})
	tree.set_state("Counter", {"zero_pad": true})
	tree.paint(dst, _asset, font)
	_expect(font.drawn == "B" and dst.image.get_pixel(16, 25) == Color.BLACK, "text and zero-padding overrides")
	for i in range(5):
		tree.set_state("Upper", {"hovered": true, "ticks": 2 * i})
		tree.paint(dst, _asset)
		_expect(dst.image.get_pixelv(overlap) == COLORS[[1, 2, 3, 2, 1][i]], "roundtrip focus frame %d" % i)
	_expect(tree.press(overlap) == "Upper" and tree.press(lower).is_empty(), "duplicate down cannot steal capture")
	tree.paint(dst, _asset)
	_expect(dst.image.get_pixelv(overlap) == COLORS[5], "pressed tile follows focus and selected tiles")
	tree.set_state("Upper", {"selected": true})
	tree.paint(dst, _asset)
	_expect(dst.image.get_pixelv(overlap) == COLORS[4], "selected overrides down")
	_expect(tree.release(lower).is_empty() and tree.release(overlap).is_empty(), "sibling release cancels once")
	tree.press(overlap)
	_expect(tree.release(overlap) == "Upper" and tree.event_name("Upper", "OnClick") == "ChooseUpper"
		and tree.release(overlap).is_empty(), "one click on matching release")
	_expect(tree.press(Vector2i(39, 13)) == "Rail" and tree.event_name(tree.capture, "OnMouseMove") == "Scrub"
		and tree.release(Vector2i(39, 13)).is_empty(), "raw panel does not invent a click")
	for flag in ["enabled", "visible", "mouse"]:
		tree.press(overlap)
		tree.set_state("Shelf", {flag: false})
		dst.image.fill(Color.BLACK)
		tree.paint(dst, _asset)
		_expect(tree.hit_test(overlap).is_empty() and tree.capture.is_empty(), "inherited " + flag)
		_expect(dst.image.get_pixelv(overlap) == {"enabled": COLORS[6], "visible": Color.BLACK, "mouse": Color.MAGENTA}[flag],
			"paint respects ancestor " + flag)
		tree.set_state("Shelf", {flag: true})
		_expect(tree.release(overlap).is_empty(), "re-enabling never rearms " + flag)
	tree.set_state("Upper", {"visible": false})
	tree.paint(dst, _asset)
	_expect(tree.hit_test(overlap) == "Lower" and dst.image.get_pixelv(overlap) == Color.BLUE,
		"hidden sibling reveals lower art and action")
	tree.set_state("Upper", {"visible": true})
	tree.set_rect("Shelf", Rect2i(52, 17, 40, 32))
	dst.image.fill(Color.BLACK)
	tree.paint(dst, _asset)
	var moved := overlap + Vector2i(42, 9)
	_expect(tree.hit_test(overlap).is_empty() and dst.image.get_pixelv(overlap) == Color.BLACK
		and tree.hit_test(moved) == "Upper" and dst.image.get_pixelv(moved) == Color.MAGENTA,
		"moving ancestor relocates both input and paint without ghosts")
	_expect(form == original, "runtime state never mutates authored data")


func _check_release_candidates() -> void:
	var tree := Components.new(true)
	_expect(tree.build(_form(), "Canvas", "pack/"), "candidate tree preserves forward and nested parent bindings")
	var view := Rect2i(0, 0, 110, 70)
	var roles := {"Lower": "choose_lower", "Upper": "choose_upper", "Rail": "unsupported_drag"}
	var admits := func(pos: Vector2i) -> bool: return view.has_point(pos)
	var prior := tree.input_layout_revision
	_expect(tree.release_action_candidates(roles, view, admits) == PackedStringArray(["choose_upper"])
		and tree.capture.is_empty() and tree.input_layout_revision == prior,
		"only a code-bound, topmost release witness is offered; no pointer capture or revision change")
	_expect(tree.press(Vector2i(22, 13)) == "Upper"
		and tree.release_action_candidates(roles, view, admits).is_empty() and tree.capture == "Upper",
		"observation never spends or resets an existing press")
	tree.cancel_press()
	tree.set_state("Upper", {"hovered": true, "ticks": 7})
	_expect(tree.input_layout_revision == prior, "paint-only animation is not a new input layout")
	for flag in ["enabled", "visible", "mouse"]:
		tree.set_state("Shelf", {flag: false})
		_expect(tree.input_layout_revision > prior and tree.release_action_candidates(roles, view, admits).is_empty(),
			"inherited route trait removes observations: " + flag)
		tree.set_state("Shelf", {flag: true})
	tree.set_rect("Upper", Rect2i(34, 2, 12, 6))
	_expect(tree.release_action_candidates(roles, view, admits) == PackedStringArray(["choose_lower", "choose_upper"])
		and tree.hit_test(Vector2i(53, 13)).is_empty(), "witness may use the clipped nested button interior")
	_expect(tree.release_action_candidates({"Lower": "same", "Upper": "same"}, view, admits).is_empty(),
		"duplicate semantic binding is not silently resolved")
	var called := []
	var custom := func(_id: String, _point: Vector2i) -> bool:
		called.append(true)
		return true
	tree.set_state("Upper", {"hit": custom})
	_expect(tree.release_action_candidates(roles, view, admits).is_empty() and called.is_empty(),
		"read-only census does not execute a custom hit predicate")


func _check_invalid() -> void:
	var tree := Components.new()
	for mistake in ["cycle", "duplicate", "dangling"]:
		var form := _form()
		tree.build(form)
		tree.press(Vector2i(22, 13))
		match mistake:
			"cycle": form.children[0].props.Parent = "Upper"
			"duplicate": form.children[1].name = "Upper"
			"dangling": form.children[2].props.Parent = "Absent"
		_expect(not tree.build(form) and tree.order.is_empty() and tree.capture.is_empty(),
			"invalid rebuild clears old capture and geometry: " + mistake)


func _check_atlas() -> void:
	# AutoSize consumes one tile, not the whole strip. A control with
	# AutoSize=false must retain its explicit, smaller clipping bounds.
	var tree := Components.new()
	var form := {"children": [
		{"name": "Fit", "class": "THyRGBBtn", "props": {"Text": "upper.png", "NumBlock": 7,
			"OffsetX": 5, "OffsetY": 3, "SizeX": 8, "SizeY": 8, "OnClick": "Choose"}},
		{"name": "Fixed", "class": "THyRGBBtn", "props": {"Text": "upper.png", "NumBlock": 7,
			"OffsetX": 25, "OffsetY": 3, "SizeX": 4, "SizeY": 3, "AutoSize": false, "OnClick": "Keep"}},
	]}
	_expect(tree.build(form, "", "pack/") and tree.fit_atlas("Fit", _asset) and tree.fit_atlas("Fixed", _asset)
		and tree.rect("Fit") == Rect2i(5, 3, 12, 6) and tree.rect("Fixed") == Rect2i(25, 3, 4, 3),
		"atlas and explicit sizing policies are distinct")
	var dst := UrgalSurface.new(40, 20, Color.BLACK)
	tree.paint(dst, _asset)
	for sample in [[16, 8, "Fit"], [17, 8, ""], [5, 9, ""], [28, 5, "Fixed"], [29, 5, ""], [25, 6, ""]]:
		var pos := Vector2i(sample[0], sample[1])
		_expect(tree.hit_test(pos) == sample[2] and dst.image.get_pixelv(pos) == (Color.BLACK if sample[2] == "" else Color.RED),
			"atlas edge agrees with paint: %s" % pos)
	tree.set_state("Fit", {"hit": func(_id: String, local: Vector2i) -> bool: return local.x > 2})
	_expect(tree.hit_test(Vector2i(7, 4)).is_empty() and tree.hit_test(Vector2i(8, 4)) == "Fit",
		"hit policy receives local coordinates")
	tree.set_state("Fit", {"blocks": 5})
	_expect(not tree.fit_atlas("Fit", _asset) and tree.rect("Fit") == Rect2i(5, 3, 12, 6),
		"partial atlas tile cannot overwrite geometry")


func _check_button_clipping() -> void:
	var tree := Components.new()
	_expect(tree.build(_form(), "Canvas", "pack/"), "build button clipping fixture")
	var dst := UrgalSurface.new(21, 20, Color.BLACK)
	var requests := []
	var fetch := func(path: String) -> UrgalSurface:
		requests.append(path)
		return _asset(path)
	tree.paint_node("Upper", dst, fetch)
	_expect(requests.is_empty(), "button at exclusive right edge does not load")
	requests.clear()
	tree.set_state("Upper", {"offset": Vector2i(-1, 0)})
	tree.paint_node("Upper", dst, fetch)
	_expect(requests.size() == 1 and dst.image.get_pixel(20, 12) == Color.RED, "offset brings one pixel into view")
	requests.clear()
	var custom := func(_image: Image, _tile: Rect2i, pos: Vector2i): requests.append(pos)
	tree.set_state("Upper", {"offset": Vector2i.ZERO, "blit": custom})
	tree.paint_node("Upper", dst, fetch)
	_expect(requests.size() == 2 and requests.back() == Vector2i(21, 12), "custom painter owns clipping")
