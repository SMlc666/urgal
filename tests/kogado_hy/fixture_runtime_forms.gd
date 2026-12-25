extends RefCounted

## Explicit generated form resources for asset-free tests. Production never
## imports these descriptors and must not synthesize them for missing DFM.
const Title = preload("res://engines/kogado_hy/profiles/sr_title_panels.gd")
const Config = preload("res://engines/kogado_hy/hy_config_binding.gd")
const Menu = preload("res://engines/kogado_hy/hy_menu_win.gd")

# Existing SR DFM coordinates used to author the generated test forms.
# --- TTitleMenu (640x480) ---
const TITLE_BG := "SR/TitleBack"
const TITLE_BUTTONS: Array[Dictionary] = [
	{"id": "start",      "tag": 0, "res": "SR/TitleStart",    "x": 30, "y": 36,  "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "load",       "tag": 1, "res": "SR/TitleLoad",     "x": 30, "y": 61,  "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "album",      "tag": 2, "res": "SR/TitleAlbum",    "x": 30, "y": 111, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "music",      "tag": 3, "res": "SR/TitleMusic",    "x": 30, "y": 136, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "free_play",  "tag": 4, "res": "SR/TitleFree",     "x": 30, "y": 186, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "ranking",    "tag": 5, "res": "SR/TitleRanking",  "x": 30, "y": 236, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "net_rank",   "tag": 6, "res": "SR/TitleInternet", "x": 30, "y": 261, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "config",     "tag": 7, "res": "SR/TitleOption",   "x": 30, "y": 311, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "exit",       "tag": 8, "res": "SR/TitleQuit",     "x": 30, "y": 361, "blocks": 3, "pat_focus": 1, "pat_down": 1},
]

# SideWin (Da Capo / Al Fine selection modal)
const SIDE_FRAME_POS := Vector2i(225, 185)
const SIDE_FRAME_RES := "SR/TitleSidewind"
const SIDE_BUTTONS: Array[Dictionary] = [
	{"id": "dacapo", "res": "SR/TitleDacapo", "x": 270, "y": 216, "blocks": 3},
	{"id": "alfine", "res": "SR/TitleAlfine", "x": 277, "y": 250, "blocks": 3},
]

# ExitWin confirmation modal
const EXIT_FRAME_POS := Vector2i(216, 186)
const EXIT_FRAME_RES := "SR/ExitFrame"
const EXIT_BUTTONS: Array[Dictionary] = [
	{"id": "yes", "res": "SR/ExitYes", "x": 294, "y": 244, "blocks": 3},
	{"id": "no",  "res": "SR/ExitNo",  "x": 352, "y": 244, "blocks": 3},
]

# --- TMusicUnit @ 0x1FE608 (640x480 Original Rhythm Stage) ---
const MUSIC_BG_POS := Vector2i(0, 0)             # 640x300
const MUSIC_FRAME_LEFT_POS := Vector2i(0, 0)     # 32x303
const MUSIC_FRAME_RIGHT_POS := Vector2i(608, 0)  # 32x303
const MUSIC_FRAME_TOP_POS := Vector2i(32, 0)     # 576x72
const MUSIC_FRAME_BOTTOM_POS := Vector2i(0, 288) # 640x12
const MUSIC_WORD_RECT := Rect2i(32, 262, 576, 26)
const MUSIC_SCORE_FRAME_POS := Vector2i(0, 300)  # 154x180
const MUSIC_SHEET_POS := Vector2i(154, 300)      # 486x180
const MUSIC_GCLEF_POS := Vector2i(140, 270)      # 96x240 backing, centered 64x160 at rest
const MUSIC_HITLAMP_POS := Vector2i(239, 300)    # 25x27 -> judgment X = 251

# Score00..Score08 (right-to-left, 12x20 digits from SongScore.png 12x200)
const MUSIC_SCORE_DIGIT_XS: PackedInt32Array = [123, 110, 97, 84, 71, 58, 45, 32, 19]
const MUSIC_SCORE_Y := 360

# PopBig00..04 (10-gauge units each, 19x22 from SongPopLarge.png 19x440, NumBlock=20)
const MUSIC_POP_BIG_XS: PackedInt32Array = [24, 46, 68, 90, 112]
const MUSIC_POP_BIG_Y := 408

# PopSmall00..09 (1-gauge unit each, 8x11 from SongPopSmall.png 8x220, NumBlock=20)
const MUSIC_POP_SMALL_XS: PackedInt32Array = [24, 35, 46, 57, 68, 79, 90, 101, 112, 123]
const MUSIC_POP_SMALL_Y := 442

# --- TSubWinUnit.NovelWin Backlog (0x20DC1C) ---
const BACKLOG_TEXT_RECT := Rect2i(60, 48, 520, 380)
const BACKLOG_UP_RECT := Rect2i(584, 48, 20, 20)
const BACKLOG_BAR_RECT := Rect2i(584, 68, 20, 340)
const BACKLOG_DOWN_RECT := Rect2i(584, 408, 20, 20)
const BACKLOG_POS_W := 18
const BACKLOG_POS_H := 18

# --- TSaveMenu (0x2021D0): 10 Visible Slots + Scroll + Save/Load/Close ---
const SAVE_LIST_X := 168
const SAVE_LIST_Y0 := 102
const SAVE_ROW_W := 282
const SAVE_ROW_H := 22
const SAVE_UP_RECT := Rect2i(456, 103, 16, 16)
const SAVE_SCROLL_BACK_RECT := Rect2i(456, 119, 16, 181)
const SAVE_SCROLL_BAR_H := 90
const SAVE_DOWN_RECT := Rect2i(456, 300, 16, 16)
const SAVE_ACTION_BTN_RECT := Rect2i(318, 333, 60, 14) # SaveSaveBtn / SaveLoadBtn
const SAVE_CLOSE_BTN_RECT := Rect2i(388, 333, 60, 14)  # SaveCloseBtn


static func backlog() -> Dictionary:
	var nodes := [
		{"class": "THyRGBPanel", "name": "NovelWin", "props": {"SizeX": 640, "SizeY": 480, "OnMouseDown": "NovelWinMouseDown"}},
		{"class": "THyRGBBtn", "name": "BacklogPos", "props": {"Parent": "BacklogBar", "MouseControl": false,
			"OffsetX": 1, "SizeX": BACKLOG_POS_W, "SizeY": BACKLOG_POS_H, "Text": "BacklogPos.png"}},
	]
	for spec in [["NovelText", BACKLOG_TEXT_RECT], ["BacklogBar", BACKLOG_BAR_RECT],
			["BacklogUp", BACKLOG_UP_RECT], ["BacklogDown", BACKLOG_DOWN_RECT]]:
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
		var stem: String = Config.BUTTONS[key].stem
		var action := key.ends_with("_default") or key == "cfg_exit"
		children.append(_stub(stem, "THyRGBBtn", {"OnClick": stem + "Click", "PatFocus": 1,
			"PatDisable": 1, "PatSelected": int(not action), "PatDown": int(action)}))
	for key: String in Config.TRACKS:
		var prefix: String = Config.TRACKS[key].stem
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
		_panel("BGPanel", MUSIC_BG_POS, Vector2i(640, 300), "MusicPanel", 1, "BGPanelDraw"),
		_panel("SheetP", MUSIC_SHEET_POS, Vector2i(486, 180), "MusicPanel", 1, "SheetPDraw"),
		_panel("ScoreFrameP", MUSIC_SCORE_FRAME_POS, Vector2i(154, 180)),
		_panel("FrameBottom", MUSIC_FRAME_BOTTOM_POS, Vector2i(640, 12)),
		_panel("HitLamp", MUSIC_HITLAMP_POS, Vector2i(25, 27)),
		_panel("GClef", MUSIC_GCLEF_POS, Vector2i(96, 240)),
		_panel("FrameLeft", MUSIC_FRAME_LEFT_POS, Vector2i(32, 303)),
		_panel("FrameRight", MUSIC_FRAME_RIGHT_POS, Vector2i(32, 303)),
		_panel("FrameTop", MUSIC_FRAME_TOP_POS, Vector2i(576, 72)),
		_panel("WordP", MUSIC_WORD_RECT.position, MUSIC_WORD_RECT.size, "MusicPanel", 1, "WordPDraw"),
	]
	_add_row(nodes, "Score", MUSIC_SCORE_DIGIT_XS, MUSIC_SCORE_Y, Vector2i(12, 20), 10)
	_add_row(nodes, "PopBig", MUSIC_POP_BIG_XS, MUSIC_POP_BIG_Y, Vector2i(19, 22), 20)
	_add_row(nodes, "PopSmall", MUSIC_POP_SMALL_XS, MUSIC_POP_SMALL_Y, Vector2i(8, 11), 20)
	return {"class": "TMusicUnit", "children": nodes}


static func _add_row(nodes: Array, prefix: String, xs: PackedInt32Array, y: int, size: Vector2i, blocks: int) -> void:
	for i in range(xs.size()):
		var local := Vector2i(xs[i], y) - MUSIC_SCORE_FRAME_POS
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
	var entries := TITLE_BUTTONS
	var origin := Vector2i.ZERO
	var asset := TITLE_BG
	var size := Vector2i(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H)
	if phase == "side":
		entries = SIDE_BUTTONS
		origin = SIDE_FRAME_POS
		asset = SIDE_FRAME_RES
		size = Vector2i(188, 108)
	elif phase != "":
		entries = EXIT_BUTTONS
		origin = EXIT_FRAME_POS
		asset = EXIT_FRAME_RES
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
		nodes.append(_save_node(row, "THyRGBPanel", Rect2i(SAVE_LIST_X,
			SAVE_LIST_Y0 + SAVE_ROW_H * i, SAVE_ROW_W,
			SAVE_ROW_H), "SaveMenuWin", {"Tag": i, "OnMouseDown": "SaveDataMouseDown"}))
		nodes.append(_save_node("SaveInfo%d" % (i + 1), "THyRGBText", Rect2i(0, 1, 150, 20), row, {"MouseControl": false}))
		nodes.append(_save_node("FileInfo%d" % (i + 1), "THyRGBText", Rect2i(154, 5, 128, 16), row, {"MouseControl": false}))
	for spec in [["SaveButton", SAVE_ACTION_BTN_RECT, "SaveSaveBtn"],
			["LoadButton", SAVE_ACTION_BTN_RECT, "SaveLoadBtn"],
			["CloseButton", SAVE_CLOSE_BTN_RECT, "SaveCloseBtn"],
			["UpButton", SAVE_UP_RECT, "SaveScrollUp"],
			["DownButton", SAVE_DOWN_RECT, "SaveScrollDown"]]:
		nodes.append(_save_node(spec[0], "THyRGBBtn", spec[1], "SaveMenuWin", {"OnClick": spec[0] + "Click",
			"NumBlock": 4, "PatDown": 1, "PatFocus": 1, "PatDisable": 1, "Text": spec[2] + ".png"}))
	nodes.append(_save_node("ScrollBack", "THyRGBPanel", SAVE_SCROLL_BACK_RECT, "SaveMenuWin",
		{"OnMouseDown": "ScrollBackMouseDown", "OnMouseMove": "ScrollBackMouseMove"}))
	nodes.append(_save_node("ScrollBar", "THyRGBBtn", Rect2i(0, 0, 16, SAVE_SCROLL_BAR_H), "ScrollBack",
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
			size = SAVE_UP_RECT.size
		elif path == "SaveScrollDown":
			size = SAVE_DOWN_RECT.size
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
