extends RefCounted

## Explicit generated form resources for asset-free tests. Production never
## imports these descriptors and must not synthesize them for missing DFM.
const Title = preload("res://engines/kogado_hy/profiles/sr_title_panels.gd")
const Config = preload("res://engines/kogado_hy/hy_config_binding.gd")
const Menu = preload("res://engines/kogado_hy/hy_menu_win.gd")


static func backlog() -> Dictionary:
	var nodes := [
		{"class": "THyRGBPanel", "name": "NovelWin", "props": {"SizeX": 640, "SizeY": 480, "OnMouseDown": "NovelWinMouseDown"}},
		{"class": "THyRGBBtn", "name": "BacklogPos", "props": {"Parent": "BacklogBar", "MouseControl": false,
			"OffsetX": 1, "SizeX": HyOriginalLayout.BACKLOG_POS_W, "SizeY": HyOriginalLayout.BACKLOG_POS_H, "Text": "BacklogPos.png"}},
	]
	for spec in [["NovelText", HyOriginalLayout.BACKLOG_TEXT_RECT], ["BacklogBar", HyOriginalLayout.BACKLOG_BAR_RECT],
			["BacklogUp", HyOriginalLayout.BACKLOG_UP_RECT], ["BacklogDown", HyOriginalLayout.BACKLOG_DOWN_RECT]]:
		var id: String = spec[0]
		var bounds: Rect2i = spec[1]
		var props := {"Parent": "NovelWin", "OffsetX": bounds.position.x, "OffsetY": bounds.position.y,
			"SizeX": bounds.size.x, "SizeY": bounds.size.y}
		var kind := "THyRGBPanel"
		if id != "NovelText":
			props.Text = id + ".png"
			if id == "BacklogBar":
				props.OnMouseDown = "BacklogBarMouseDown"
				props.OnMouseMove = "BacklogBarMouseMove"
			else:
				kind = "THyRGBBtn"
				props.OnClick = id + "Click"
		nodes.append({"class": kind, "name": id, "props": props})
	return {"class": "TSubWinUnit", "children": nodes}


static func config() -> Dictionary:
	var children := [{"class": "THyRGBPanel", "name": "ConfigPanel",
		"props": {"SizeX": 640, "SizeY": 480, "Text": "CfgBack.png"}}]
	for key: String in Config.BUTTONS:
		var stem: String = Config.BUTTONS[key][0]
		var action := key.ends_with("_default") or key == "cfg_exit"
		children.append(_stub(stem, "THyRGBBtn", {"OnClick": stem + "Click", "PatFocus": 1,
			"PatDisable": 1, "PatSelected": int(not action), "PatDown": int(action)}))
	for key: String in Config.TRACKS:
		var prefix: String = Config.TRACKS[key][0]
		children.append(_stub(prefix + "Slider", "THyRGBPanel", {"OnMouseDown": prefix + "SliderMouseDown",
			"OnMouseMove": prefix + "SliderMouseMove"}))
		for suffix in ["BtnL", "BtnR"]:
			children.append(_stub(prefix + suffix, "THyRGBBtn", {"OnClick": prefix + suffix + "Click",
				"PatSelected": 1, "PatDown": 1, "PatDisable": 1}))
		if key != "text_speed":
			children.append(_stub(prefix + "Num", "THyRGBNum", {"Column": 4 if key == "auto_delay" else 3}))
	children.append(_stub("MesBoxSample", "THyRGBPanel", {"Text": "CfgMesBox.png"}))
	return {"class": "TConfigMenu", "children": children}


static func _stub(name: String, kind: String, props: Dictionary) -> Dictionary:
	return {"name": name, "class": kind, "props": props.merged({"Parent": "ConfigPanel", "SizeX": 8, "SizeY": 8})}


static func subwin() -> Dictionary:
	var children := [{"name": "MenuWin", "class": "THyRGBPanel", "props": {"SizeX": 640, "SizeY": 480}}]
	for i in range(Menu.ACTIONS.size()):
		children.append({"name": "MenuBtn%d" % (i + 1), "class": "THyRGBBtn", "props": {
			"Parent": "MenuWin", "Tag": i, "OnClick": "MenuBtnClick",
			"Text": "Menu%02d.png" % (i + 1), "SizeX": 180, "SizeY": 24,
			"NumBlock": 5, "PatFocus": 3, "PatDisable": 1, "AnimeWait": 4,
		}})
	return {"class": "TSubWinUnit", "children": children + backlog().children}


static func musicu() -> Dictionary:
	var nodes := [
		_panel("MusicPanel", Vector2i.ZERO, Vector2i(640, 480), ""),
		_panel("BGPanel", HyOriginalLayout.MUSIC_BG_POS, Vector2i(640, 300), "MusicPanel", 1, "BGPanelDraw"),
		_panel("SheetP", HyOriginalLayout.MUSIC_SHEET_POS, Vector2i(486, 180), "MusicPanel", 1, "SheetPDraw"),
		_panel("ScoreFrameP", HyOriginalLayout.MUSIC_SCORE_FRAME_POS, Vector2i(154, 180)),
		_panel("FrameBottom", HyOriginalLayout.MUSIC_FRAME_BOTTOM_POS, Vector2i(640, 12)),
		_panel("HitLamp", HyOriginalLayout.MUSIC_HITLAMP_POS, Vector2i(25, 27)),
		_panel("GClef", HyOriginalLayout.MUSIC_GCLEF_POS, Vector2i(96, 240)),
		_panel("FrameLeft", HyOriginalLayout.MUSIC_FRAME_LEFT_POS, Vector2i(32, 303)),
		_panel("FrameRight", HyOriginalLayout.MUSIC_FRAME_RIGHT_POS, Vector2i(32, 303)),
		_panel("FrameTop", HyOriginalLayout.MUSIC_FRAME_TOP_POS, Vector2i(576, 72)),
		_panel("WordP", HyOriginalLayout.MUSIC_WORD_RECT.position, HyOriginalLayout.MUSIC_WORD_RECT.size, "MusicPanel", 1, "WordPDraw"),
	]
	_add_row(nodes, "Score", HyOriginalLayout.MUSIC_SCORE_DIGIT_XS, HyOriginalLayout.MUSIC_SCORE_Y, Vector2i(12, 20), 10)
	_add_row(nodes, "PopBig", HyOriginalLayout.MUSIC_POP_BIG_XS, HyOriginalLayout.MUSIC_POP_BIG_Y, Vector2i(19, 22), 20)
	_add_row(nodes, "PopSmall", HyOriginalLayout.MUSIC_POP_SMALL_XS, HyOriginalLayout.MUSIC_POP_SMALL_Y, Vector2i(8, 11), 20)
	return {"class": "TMusicUnit", "children": nodes}


static func _add_row(nodes: Array, prefix: String, xs: PackedInt32Array, y: int, size: Vector2i, blocks: int) -> void:
	for i in range(xs.size()):
		var local := Vector2i(xs[i], y) - HyOriginalLayout.MUSIC_SCORE_FRAME_POS
		nodes.append(_panel(prefix + "%02d" % i, local, size, "ScoreFrameP", blocks))


static func _panel(id: String, pos: Vector2i, size: Vector2i, parent := "MusicPanel", blocks := 1, draw := "") -> Dictionary:
	return {"class": "THyRGBPanel", "name": id, "props": {"Parent": parent, "OffsetX": pos.x,
		"OffsetY": pos.y, "SizeX": size.x, "SizeY": size.y, "NumBlock": blocks, "OnDraw": draw}}


static func title() -> Dictionary:
	var children: Array = []
	for phase in ["", "side", "exit"]:
		children.append_array(_title_nodes(phase))
	return {"class": "TTitleMenu", "children": children}


static func map_exit() -> Dictionary:
	return {"class": "TExitUnit", "children": _title_nodes("map")}


static func _title_nodes(phase: String) -> Array:
	var spec: Array = Title.PHASES[phase]
	var entries := HyOriginalLayout.TITLE_BUTTONS
	var origin := Vector2i.ZERO
	var asset := HyOriginalLayout.TITLE_BG
	var size := Vector2i(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H)
	if phase == "side":
		entries = HyOriginalLayout.SIDE_BUTTONS
		origin = HyOriginalLayout.SIDE_FRAME_POS
		asset = HyOriginalLayout.SIDE_FRAME_RES
		size = Vector2i(188, 108)
	elif phase != "":
		entries = HyOriginalLayout.EXIT_BUTTONS
		origin = HyOriginalLayout.EXIT_FRAME_POS
		asset = HyOriginalLayout.EXIT_FRAME_RES
		size = Vector2i(208, 108)
	var children := [
		{"class": "THyRGBPanel", "name": spec[0]},
		{"class": "THyRGBPanel", "name": spec[1], "props": {"Parent": spec[0],
			"OffsetX": origin.x, "OffsetY": origin.y, "SizeX": size.x, "SizeY": size.y,
			"Text": asset.get_file() + ".png", "AutoSize": phase == "side" or phase == "exit"}},
	]
	for entry in entries:
		var file := String(entry.res).get_file()
		var enter := "BtnMouseEnter" if phase == "" else ("SideBtnMouseEnter" if phase == "side" else "")
		children.append({"class": "THyRGBBtn", "name": file, "props": {
			"Parent": spec[1], "OnClick": spec[2].find_key(entry.id), "OnMouseEnter": enter,
			"Text": file + ".png",
			"OffsetX": entry.x - origin.x, "OffsetY": entry.y - origin.y, "SizeX": 46, "SizeY": 22,
			"AutoSize": phase != "map", "NumBlock": entry.blocks, "PatFocus": 1, "PatDown": 1}})
	return children


static func save() -> Dictionary:
	var nodes := [_save_node("SaveMenuWin", "THyRGBPanel", Rect2i(0, 0, 640, 480), "", {}),
		_save_node("MenuLight", "THyRGBPanel", Rect2i(0, 0, 282, 20), "SaveMenuWin", {"MouseControl": false, "Text": "SaveSelect.png"})]
	for i in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var row := "SaveData%d" % (i + 1)
		nodes.append(_save_node(row, "THyRGBPanel", Rect2i(HyOriginalLayout.SAVE_LIST_X,
			HyOriginalLayout.SAVE_LIST_Y0 + HyOriginalLayout.SAVE_ROW_H * i, HyOriginalLayout.SAVE_ROW_W,
			HyOriginalLayout.SAVE_ROW_H), "SaveMenuWin", {"Tag": i, "OnMouseDown": "SaveDataMouseDown"}))
		nodes.append(_save_node("SaveInfo%d" % (i + 1), "THyRGBText", Rect2i(0, 1, 150, 20), row, {"MouseControl": false}))
		nodes.append(_save_node("FileInfo%d" % (i + 1), "THyRGBText", Rect2i(154, 5, 128, 16), row, {"MouseControl": false}))
	for spec in [["SaveButton", HyOriginalLayout.SAVE_ACTION_BTN_RECT, "SaveSaveBtn"],
			["LoadButton", HyOriginalLayout.SAVE_ACTION_BTN_RECT, "SaveLoadBtn"],
			["CloseButton", HyOriginalLayout.SAVE_CLOSE_BTN_RECT, "SaveCloseBtn"],
			["UpButton", HyOriginalLayout.SAVE_UP_RECT, "SaveScrollUp"],
			["DownButton", HyOriginalLayout.SAVE_DOWN_RECT, "SaveScrollDown"]]:
		nodes.append(_save_node(spec[0], "THyRGBBtn", spec[1], "SaveMenuWin", {"OnClick": spec[0] + "Click",
			"NumBlock": 4, "PatDown": 1, "PatFocus": 1, "PatDisable": 1, "Text": spec[2] + ".png"}))
	nodes.append(_save_node("ScrollBack", "THyRGBPanel", HyOriginalLayout.SAVE_SCROLL_BACK_RECT, "SaveMenuWin",
		{"OnMouseDown": "ScrollBackMouseDown", "OnMouseMove": "ScrollBackMouseMove"}))
	nodes.append(_save_node("ScrollBar", "THyRGBBtn", Rect2i(0, 0, 16, HyOriginalLayout.SAVE_SCROLL_BAR_H), "ScrollBack",
		{"OnMouseDown": "ScrollBarMouseDown", "OnMouseMove": "ScrollBarMouseMove",
		"PatFocus": 1, "NumBlock": 2, "Text": "SaveScrollBar.png"}))
	return {"class": "TSaveMenu", "children": nodes}


static func _save_node(id: String, kind: String, bounds: Rect2i, parent: String, props: Dictionary) -> Dictionary:
	return {"name": id, "class": kind, "props": props.merged({"Parent": parent,
		"OffsetX": bounds.position.x, "OffsetY": bounds.position.y, "SizeX": bounds.size.x, "SizeY": bounds.size.y})}


## Generated drawable SR test assets, mounted below a test's focused
## custom source and removed by the real engine's next VFS mount.
class SaveArt extends RefCounted:
	func has_entry(path: String) -> bool:
		return path in ["SaveSaveScreen", "SaveLoadScreen", "SaveSaveBtn", "SaveLoadBtn",
			"SaveCloseBtn", "SaveScrollUp", "SaveScrollDown", "SaveSelect", "SaveScrollBar"]

	func read_entry(path: String) -> PackedByteArray:
		if path in ["SaveSaveScreen", "SaveLoadScreen"]:
			return UrgalSurface.new(640, 480, Color(0.92, 0.94, 0.96)).image.save_png_to_buffer()
		if path == "SaveSelect":
			return UrgalSurface.new(282, 20, Color.YELLOW).image.save_png_to_buffer()
		if path == "SaveScrollBar":
			var rail := UrgalSurface.new(16, 180, Color.RED)
			rail.image.fill_rect(Rect2i(0, 90, 16, 90), Color.GREEN)
			return rail.image.save_png_to_buffer()
		var size := Vector2i(60, 14)
		if path == "SaveScrollUp":
			size = HyOriginalLayout.SAVE_UP_RECT.size
		elif path == "SaveScrollDown":
			size = HyOriginalLayout.SAVE_DOWN_RECT.size
		var strip := UrgalSurface.new(size.x, size.y * 4, Color.BLUE)
		strip.image.fill_rect(Rect2i(Vector2i(0, size.y), size), Color.WHITE)
		strip.image.fill_rect(Rect2i(Vector2i(0, size.y * 2), size), Color.LIME)
		strip.image.fill_rect(Rect2i(Vector2i(0, size.y * 3), size), Color.BLACK)
		return strip.image.save_png_to_buffer()


static func with_title_modals(form: Dictionary) -> Dictionary:
	var full := form.duplicate(true)
	var nodes: Array = full.children
	nodes.append_array(_title_nodes("side"))
	nodes.append_array(_title_nodes("exit"))
	return full


static func supply_title_modal_art(player: KogadoHyMainPlayer) -> void:
	var renderer := player.surface_renderer
	for name: String in ["TitleSidewind", "TitleDacapo", "TitleAlfine", "ExitFrame", "ExitYes", "ExitNo"]:
		var path := "SR/" + name
		if renderer.load_surface(path) != null:
			continue
		var size := Vector2i(46, 66)
		if name == "TitleSidewind":
			size = Vector2i(188, 108)
		elif name == "ExitFrame":
			size = Vector2i(208, 108)
		renderer._surface_cache[path] = UrgalSurface.new(size.x, size.y, Color.WHITE)


static func bind_map_and_system(player: KogadoHyMainPlayer) -> void:
	var extras := preload("res://tests/kogado_hy/fixture_extra_forms.gd")
	player.extra_ui_renderer.bind_forms(extras.get_form)
	player.system_ui_renderer.set_subwin_form(subwin())
	player.system_ui_renderer.set_config_form(config())
	player.vfs.mount_provider("SR", SaveArt.new(), -100)
	player.system_ui_renderer.set_save_form(save())
	player.engine.dfm_forms["TExitUnit"] = map_exit()
