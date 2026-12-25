extends RefCounted
## Explicit generated form data used only by tests.
const L := preload("res://engines/kogado_hy/profiles/sr_original_layout.gd")

# Existing SR DFM coordinates used to author the generated test forms.
# --- TSongSelectMenu (0x2062E4): 17-Song Free Play Selector ---
const SSEL_TITLE_RECT := Rect2i(140, 44, 360, 148)
const SSEL_INFO_RECT := Rect2i(193, 218, 254, 187)
const SSEL_BTN_BACK_RECT := Rect2i(83, 384, 100, 27)
const SSEL_BTN_NEXT_RECT := Rect2i(456, 384, 100, 27)
const SSEL_BTN_PLAY_RECT := Rect2i(271, 432, 100, 27)
const SSEL_BTN_EXIT_RECT := Rect2i(564, 450, 60, 14)

# --- TAlbumMenu (0x1F15B0): 2-Page 5x4 Event CG Gallery ---
# 4528E4 hides PageBtn3 (+0xB8); 452D28 selects only PageBtn1 and PageBtn2.
const ALBUM_PAGE_RECTS: Array = [
	Rect2i(241, 48, 69, 14),
	Rect2i(325, 48, 69, 14),
]
const ALBUM_THUMB_X0 := 39
const ALBUM_THUMB_Y0 := 73
const ALBUM_THUMB_STEP_X := 114
const ALBUM_THUMB_STEP_Y := 88
const ALBUM_THUMB_W := 106
const ALBUM_THUMB_H := 80
const ALBUM_COLS := 5
const ALBUM_EXIT_RECT := Rect2i(469, 434, 60, 14)
const ALBUM_GOOD_NUM_POS := Vector2i(315, 433)
const ALBUM_GOOD_MAX_POS := Vector2i(331, 433)
const ALBUM_BAD_NUM_POS := Vector2i(315, 453)
const ALBUM_BAD_MAX_POS := Vector2i(331, 453)

# --- TMusicSelMenu (0x1FD3A0): 19-row BGM Jukebox ---
const MSEL_NAMES_POS := Vector2i(47, 79)
const MSEL_COL0_X := 47
const MSEL_COL1_X := 331
const MSEL_ROW_Y0 := 79
const MSEL_ROW_STEP_Y := 28
const MSEL_ITEM_W := 280
const MSEL_ITEM_H := 21
const MSEL_BTN_BACK_RECT := Rect2i(407, 349, 21, 21)
const MSEL_BTN_PLAY_RECT := Rect2i(434, 349, 21, 21)
const MSEL_BTN_STOP_RECT := Rect2i(461, 349, 21, 21)
const MSEL_BTN_NEXT_RECT := Rect2i(488, 349, 21, 21)
const MSEL_BTN_ONEREP_RECT := Rect2i(539, 354, 16, 16)
const MSEL_BTN_ALLREP_RECT := Rect2i(560, 354, 16, 16)
const MSEL_BTN_EXIT_RECT := Rect2i(494, 411, 60, 14)
const MSEL_TRACK10_POS := Vector2i(457, 381)
const MSEL_TRACK1_POS := Vector2i(465, 381)
const MSEL_MIN_POS := Vector2i(512, 381)
const MSEL_SEC_POS := Vector2i(547, 381)

const MUSIC := {
	"BtnEnd": ["exit", MSEL_BTN_EXIT_RECT, "MusicBtnExit"],
	"BtnIxBack": ["prev", MSEL_BTN_BACK_RECT, "MusicBtnBack"],
	"BtnIxPlay": ["play", MSEL_BTN_PLAY_RECT, "MusicBtnPlay"],
	"BtnStop": ["stop", MSEL_BTN_STOP_RECT, "MusicBtnStop"],
	"BtnIxFwd": ["next", MSEL_BTN_NEXT_RECT, "MusicBtnNext"],
	"BtnRepeat": ["repeat_one", MSEL_BTN_ONEREP_RECT, "MusicBtnOneRep"],
	"BtnLoop": ["repeat_all", MSEL_BTN_ALLREP_RECT, "MusicBtnAllRep"],
}
const SONG := {
	"BtnBack": ["back", SSEL_BTN_BACK_RECT, "SSelBtnBack"],
	"BtnNext": ["next", SSEL_BTN_NEXT_RECT, "SSelBtnNext"],
	"BtnPlay": ["play", SSEL_BTN_PLAY_RECT, "SSelBtnPlay"],
	"BtnExit": ["exit", SSEL_BTN_EXIT_RECT, "SSelBtnExit"],
}


static func _node(id: String, rect: Rect2i, asset := "", props := {}, kind := "THyRGBPanel") -> Dictionary:
	var p := {"OffsetX": rect.position.x, "OffsetY": rect.position.y,
		"SizeX": rect.size.x, "SizeY": rect.size.y}
	if not asset.is_empty():
		p.Text = asset + ".png"
	p.merge(props)
	return {"class": kind, "name": id, "props": p, "children": []}


static func _button(id: String, rect: Rect2i, asset: String, focus := 1, selected := 0, down := 1) -> Dictionary:
	return _node(id, rect, asset, {"OnClick": id + "Click", "PatFocus": focus, "PatSelected": selected,
		"PatDown": down, "PatDisable": 1, "NumBlock": 2 + focus + selected + down, "AnimeWait": 4}, "THyRGBBtn")


static func music() -> Dictionary:
	var root := _node("MusicSelPanel", Rect2i(0, 0, 640, 480), "MusicScreen")
	var children: Array = root.children
	children.append(_node("LightPanel", Rect2i(0, 0, MSEL_ITEM_W, MSEL_ITEM_H), "MusicSelect"))
	children.append(_node("NamesPanel", Rect2i(MSEL_NAMES_POS, Vector2i(544, 323)), "MusicSongName"))
	for i in L.MSEL_TOTAL_TRACKS:
		var x := MSEL_COL0_X if i < 12 else MSEL_COL1_X
		var y := MSEL_ROW_Y0 + (i % 12) * MSEL_ROW_STEP_Y
		children.append(_node("BtnSelBgm%d" % i, Rect2i(x, y, MSEL_ITEM_W, MSEL_ITEM_H),
			"", {"OnClick": "BtnSelBgm0Click"}, "THyRGBBtn"))
	for id: String in MUSIC:
		var spec: Array = MUSIC[id]
		children.append(_button(id, spec[1], spec[2], 1, int(id != "BtnEnd")))
	var numbers := {"NumTrack10": MSEL_TRACK10_POS, "NumTrack1": MSEL_TRACK1_POS,
		"NumMin": MSEL_MIN_POS, "NumSec": MSEL_SEC_POS}
	for id: String in numbers:
		children.append(_node(id, Rect2i(numbers[id], Vector2i(16, 14)), "",
			{"Column": 1 if id.begins_with("NumTrack") else 2}, "THyRGBNum"))
	return root


static func song() -> Dictionary:
	var root := _node("SongSelPanel", Rect2i(0, 0, 640, 480), "SSelBG")
	root.children.append(_node("PanelSongTitle", SSEL_TITLE_RECT))
	root.children.append(_node("PanelSongInfo", SSEL_INFO_RECT))
	for id: String in SONG:
		var spec: Array = SONG[id]
		root.children.append(_button(id, spec[1], spec[2], 1 if id == "BtnExit" else 3))
	root.children.append(_node("PanelSongFrame", SSEL_TITLE_RECT, "SSelFrame"))
	return root


static func album() -> Dictionary:
	var root := _node("AlbumPanel", Rect2i(0, 0, 640, 480))
	for p in ALBUM_PAGE_RECTS.size():
		root.children.append(_button("PageBtn%d" % (p + 1), ALBUM_PAGE_RECTS[p], "AlbumP%d" % (p + 1), 7, 1, 0))
	for i in L.ALBUM_PER_PAGE:
		var x := ALBUM_THUMB_X0 + i % ALBUM_COLS * ALBUM_THUMB_STEP_X
		var y := ALBUM_THUMB_Y0 + int(i / ALBUM_COLS) * ALBUM_THUMB_STEP_Y
		root.children.append(_node("ThumbNail%02d" % (i + 1), Rect2i(x, y, ALBUM_THUMB_W, ALBUM_THUMB_H),
			"", {"Tag": i, "OnMouseDown": "ThumbNailMouseDown", "OnMouseEnter": "ThumbNailMouseEnter"}))
	root.children.append(_button("ExitBtn", ALBUM_EXIT_RECT, "AlbumBtnExit"))
	root.children.append(_node("LightPanel", Rect2i(0, 0, ALBUM_THUMB_W, ALBUM_THUMB_H),
		"AlbumHikari", {"NumBlock": 3, "MouseControl": false}))
	for spec in [["GoodEndNum", ALBUM_GOOD_NUM_POS, 0], ["GoodEndMax", ALBUM_GOOD_MAX_POS, 6],
			["BadEndNum", ALBUM_BAD_NUM_POS, 0], ["BadEndMax", ALBUM_BAD_MAX_POS, 3]]:
		root.children.append(_node(spec[0], Rect2i(spec[1], Vector2i(8, 10)), "AlbumNum",
			{"Column": 1, "Number": spec[2]}, "THyRGBNum"))
	root.children.append(_node("PicturePanel", Rect2i(0, 0, 640, 480), "",
		{"Visible": false, "OnMouseDown": "PicturePanelMouseDown"}))
	return root


static func town() -> Dictionary:
	var root := _node("MapWin", Rect2i(0, 0, 640, 480))
	for tag in L.MAP_POINTS.size():
		var pin := _button("MapBtn%02d" % (tag + 1), Rect2i(L.MAP_POINTS[tag], L.MAP_POINT_SIZE), "")
		pin.props.merge({"Tag": tag, "OnClick": "MapBtnClick", "MouseTrans": true}, true)
		root.children.append(pin)
	root.children.append(_node("TNPanel", Rect2i(L.MAP_TN_LEFT, L.MAP_TN_SIZE), "", {"NumBlock": 9, "MouseControl": false}))
	return root


static func get_form(kind: String) -> Dictionary:
	match kind:
		"TSongSelectMenu": return {"class": kind, "children": [song()]}
		"TAlbumMenu": return {"class": kind, "children": [album()]}
		"TMapUnit": return {"class": kind, "children": [town()]}
		"TMusicSelMenu": return {"class": kind, "children": [music()]}
	return {}
