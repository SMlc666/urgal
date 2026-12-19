extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

const SAVE := Color(0.9, 0.1, 0.1)
const LOAD := Color(0.2, 0.9, 0.2)
const CLOSE := Color(0.2, 0.2, 0.9)
const HIGHLIGHT := Color(0.9, 0.8, 0.1)

class Pak extends RefCounted:
	func has_entry(path: String) -> bool:
		return path in ["FixtureSave", "FixtureLoad", "FixtureClose", "SaveSelect", "FixtureRail", "SaveSaveScreen", "SaveLoadScreen"]

	func read_entry(path: String) -> PackedByteArray:
		if path in ["SaveSaveScreen", "SaveLoadScreen"]:
			return Forms.SaveArt.new().read_entry(path)
		if path == "FixtureRail":
			return UrgalSurface.new(16, 180, Color.ORANGE).image.save_png_to_buffer()
		if path == "SaveSelect":
			return UrgalSurface.new(282, 20, HIGHLIGHT).image.save_png_to_buffer()
		var color := SAVE if path == "FixtureSave" else (LOAD if path == "FixtureLoad" else CLOSE)
		var atlas := UrgalSurface.new(60, 56, color)
		atlas.image.fill_rect(Rect2i(0, 14, 60, 14), Color.WHITE)
		atlas.image.fill_rect(Rect2i(0, 42, 60, 14), Color.BLACK)
		return atlas.image.save_png_to_buffer()

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	var vfs := UrgalVFS.new()
	vfs.mount_provider("SR", Pak.new())
	var player := UrgalFramebuffer.new()
	player.configure(640, 480)
	var surface := HySurfaceRenderer.new()
	surface.configure(vfs, player)
	var ui := HySystemUiRenderer.new()
	ui.configure(surface)
	var meta: Array[Dictionary] = []
	for i in range(100):
		meta.append({"exists": i == 12, "loadable": i == 12})
	var form := _fixture()
	ui.set_save_form(form)
	_expect(ui.save_layout.uses_authored_form, "parsed fixture accepted atomically")
	var tree := ui.save_layout.tree
	_expect(tree.rect("MenuLight").size == Vector2i(282, 20), "explicit selection highlight is retained")
	_expect(tree.node("SaveInfo1").get("parent") == "SaveData1"
		and tree.node("FileInfo10").get("parent") == "SaveData10", "authored text remains under its own row")
	var partial := _fixture()
	partial.children.append({"class": "THyRGBBtn", "name": "UpButton", "props": {
		"Parent": "SaveMenuWin", "OffsetX": 499, "OffsetY": 86, "SizeX": 8, "SizeY": 8,
		"NumBlock": 4, "PatFocus": 1, "PatDown": 1, "PatDisable": 1,
		"OnClick": "UpButtonClick", "Text": "FixtureClose.png",
	}})
	ui.set_save_form(partial)
	_expect(ui.save_layout.uses_authored_form and ui.save_layout.tree.rect("UpButton") == Rect2i(510, 99, 60, 14),
		"An absent rail does not affect an authored arrow")
	_expect(not ui.save_layout.rail.rect.has_area() and ui.hit_test_save_load(Vector2i(463, 210), 0).type != "scroll_thumb",
		"An absent rail contributes no synthesized hit area")
	ui.set_save_form(form)
	var save_origin := Vector2i(321, 356)
	var load_origin := Vector2i(301, 367)
	var close_origin := Vector2i(421, 360)
	var row0 := Vector2i(95, 80)
	ui.render_save_load(true, meta, 12, 12)
	_pixel(player.surface, save_origin + Vector2i(59, 13), SAVE, "save frame reaches full 60x14 beyond placeholder")
	_pixel(player.surface, close_origin + Vector2i(59, 13), CLOSE, "close frame draws at parsed geometry")
	_pixel(player.surface, row0 + Vector2i(0, 1), HIGHLIGHT, "row highlight uses its parsed position")
	_expect(ui.hit_test_save_load(save_origin + Vector2i(59, 13), 12, true).type == "action"
		and ui.hit_test_save_load(save_origin + Vector2i(60, 13), 12, true).type == "none", "same visible frame's hit edges")
	_expect(ui.hit_test_save_load(close_origin, 12, true).type == "close"
		and ui.hit_test_save_load(Vector2i(400, 340), 12, true).type == "none", "moved close and stale static hit")
	_expect(ui.hit_test_save_load(row0 + Vector2i(0, 21), 12, true).slot == 12
		and ui.hit_test_save_load(row0 + Vector2i(0, 22), 12, true).type == "none", "authored row and scroll index")
	ui.render_save_load(false, meta, 12, 12, "action")
	_pixel(player.surface, load_origin, Color.WHITE, "load mode picks its projected focus frame")
	_expect(ui.hit_test_save_load(load_origin, 12, false).type == "action"
		and ui.hit_test_save_load(save_origin, 12, false).type == "none", "hidden save is never hit in load mode")
	ui.render_save_load(false, meta, 12, 13)
	_pixel(player.surface, load_origin, Color.BLACK, "empty selected row paints disabled load action")
	_expect(not tree.visible("MenuLight"), "no selection light on empty Load row")
	ui.render_save_load(true, meta, 13, 12)
	_pixel(player.surface, save_origin, Color.BLACK, "offscreen Save target paints disabled")
	ui.render_save_load(false, meta, 13, 12)
	_pixel(player.surface, load_origin, Color.BLACK, "offscreen Load target paints disabled")
	form.children.back().props.Visible = false
	ui.set_save_form(form)
	_expect(ui.save_layout.uses_authored_form and ui.hit_test_save_load(close_origin, 12).type == "none",
		"honor authored hidden close without replacing other geometry")
	form = _fixture()
	form.children.back().props.OffsetX = save_origin.x - 11
	form.children.back().props.OffsetY = save_origin.y - 13
	ui.set_save_form(form)
	_expect(not ui.save_layout.uses_authored_form, "overlapping Save and Close cannot route an ambiguous click")
	form = _fixture()
	for node: Dictionary in form.children:
		if node.name == "SaveData3":
			node.props.Tag = 0
	ui.set_save_form(form)
	_expect(not ui.save_layout.uses_authored_form and ui.hit_test_save_load(Vector2i(400, 340), 12).type == "none"
		and ui.hit_test_save_load(row0, 12).type == "none" and not ui.render_save_load(true, meta, 12, 12),
		"Malformed rows reject the whole dialog and its old hit targets")
	_translated_rail(ui, player, meta)
	player.free()
	var game_dir := OS.get_environment("URGAL_SR_DIR")
	if not game_dir.is_empty():
		_original(game_dir, meta)
	print("Save/Load DFM failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _pixel(surface: UrgalSurface, pos: Vector2i, color: Color, label: String) -> void:
	var sample := surface.image.get_pixelv(pos)
	_expect(absf(sample.r - color.r) < 0.01 and absf(sample.g - color.g) < 0.01
		and absf(sample.b - color.b) < 0.01, label)


func _fixture() -> Dictionary:
	var nodes: Array = [{"name": "SaveMenuWin", "class": "THyRGBPanel", "props": {"OffsetX": 11, "OffsetY": 13}}]
	for i in range(10):
		nodes.append({"name": "SaveData%d" % (i + 1), "class": "THyRGBPanel", "props": {
			"Tag": i, "Parent": "SaveMenuWin", "OffsetX": 84, "OffsetY": 67 + i * 23, "SizeX": 282, "SizeY": 22,
			"OnMouseDown": "SaveDataMouseDown",
		}})
	for node: Dictionary in Forms.save().children:
		if node.name == "MenuLight":
			nodes.insert(1, node)
		elif node.name.begins_with("SaveInfo") or node.name.begins_with("FileInfo"):
			nodes.append(node)
	for spec in [
		["SaveButton", "FixtureSave.png", 310, 343, false],
		["LoadButton", "FixtureLoad.png", 290, 354, false],
		["CloseButton", "FixtureClose.png", 410, 347, true],
	]:
		nodes.append({"name": spec[0], "class": "THyRGBBtn", "props": {
			"Parent": "SaveMenuWin", "OffsetX": spec[2], "OffsetY": spec[3], "SizeX": 8, "SizeY": 8,
			"NumBlock": 4, "PatFocus": 1, "PatDown": 1, "PatDisable": 1, "Visible": spec[4],
			"Text": spec[1], "OnClick": spec[0] + "Click",
		}})
	return {"class": "TSaveMenu", "children": nodes}


func _translated_rail(ui: HySystemUiRenderer, fb: UrgalFramebuffer, meta: Array[Dictionary]) -> void:
	var form := _fixture()
	var track := {"name": "ScrollBack", "class": "THyRGBPanel", "props": {
		"Parent": "SaveMenuWin", "OffsetX": 470, "OffsetY": 120, "SizeX": 16, "SizeY": 181,
		"OnMouseDown": "ScrollBackMouseDown", "OnMouseMove": "ScrollBackMouseMove",
	}}
	form.children.append(track)
	form.children.append({"name": "ScrollBar", "class": "THyRGBBtn", "props": {
		"Parent": "ScrollBack", "SizeX": 16, "SizeY": 90, "NumBlock": 2, "PatFocus": 1,
		"OnMouseDown": "ScrollBarMouseDown", "OnMouseMove": "ScrollBarMouseMove", "Text": "FixtureRail.png",
	}})
	ui.set_save_form(form)
	ui.render_save_load(true, meta, 0, 12)
	_pixel(fb.surface, Vector2i(481, 133), Color.ORANGE, "translated parsed rail draws the thumb")
	_expect(ui.hit_test_save_load(Vector2i(481, 133), 0).type == "scroll_thumb"
		and ui.hit_test_save_load(Vector2i(463, 210), 0).type == "none", "translated hit follows paint, not static rect")
	track.props.OffsetX = 410
	track.props.OffsetY = 230
	ui.set_save_form(form)
	_expect(ui.save_layout.uses_authored_form and not ui.save_layout.rail.rect.has_area()
		and ui.hit_test_save_load(Vector2i(421, 360), 0).type == "close",
		"overlapping rail is disabled and cannot steal Close")


func _original(game_dir: String, meta: Array[Dictionary]) -> void:
	var engine := UrgalKogadoHyEngine.new()
	engine.vfs = UrgalVFS.new()
	if engine.boot(game_dir) != OK:
		_expect(false, "boot authorized original resources")
		return
	var fb := UrgalFramebuffer.new()
	fb.configure(640, 480)
	var surface := HySurfaceRenderer.new()
	surface.configure(engine.vfs, fb)
	var ui := HySystemUiRenderer.new()
	ui.configure(surface)
	var form := engine.get_dfm_form("TSaveMenu")
	for is_save_mode in [true, false]:
		ui.set_save_form(Forms.save())
		ui.render_save_load(is_save_mode, meta, 12, 12, "action")
		var legacy := fb.surface.image.get_data()
		ui.set_save_form(form)
		_expect(ui.save_layout.uses_authored_form, "original TSaveMenu resolved")
		_expect(ui.save_layout.button("action", is_save_mode).rect == Rect2i(318, 333, 60, 14)
			and ui.save_layout.button("close", is_save_mode).rect == Rect2i(388, 333, 60, 14), "original DFM and actual PNG frame bounds")
		ui.render_save_load(is_save_mode, meta, 12, 12, "action")
		_expect(fb.surface.image.get_data() == legacy, "actual geometry matches the explicitly authored test reference")
		_expect(ui.hit_test_save_load(Vector2i(377, 346), 12, is_save_mode).type == "action"
			and ui.hit_test_save_load(Vector2i(447, 346), 12, is_save_mode).type == "close", "original rightmost action/close hit")
	fb.free()
	print("Checked original TSaveMenu atlases and pixel-identical geometry")
