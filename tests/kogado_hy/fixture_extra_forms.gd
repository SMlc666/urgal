extends RefCounted
## Explicit generated form data used only by tests.
const L := preload("res://engines/kogado_hy/profiles/sr_original_layout.gd")
const MUSIC := {
	"BtnEnd": ["exit", L.MSEL_BTN_EXIT_RECT, "MusicBtnExit"],
	"BtnIxBack": ["prev", L.MSEL_BTN_BACK_RECT, "MusicBtnBack"],
	"BtnIxPlay": ["play", L.MSEL_BTN_PLAY_RECT, "MusicBtnPlay"],
	"BtnStop": ["stop", L.MSEL_BTN_STOP_RECT, "MusicBtnStop"],
	"BtnIxFwd": ["next", L.MSEL_BTN_NEXT_RECT, "MusicBtnNext"],
	"BtnRepeat": ["repeat_one", L.MSEL_BTN_ONEREP_RECT, "MusicBtnOneRep"],
	"BtnLoop": ["repeat_all", L.MSEL_BTN_ALLREP_RECT, "MusicBtnAllRep"],
}
const SONG := {
	"BtnBack": ["back", L.SSEL_BTN_BACK_RECT, "SSelBtnBack"],
	"BtnNext": ["next", L.SSEL_BTN_NEXT_RECT, "SSelBtnNext"],
	"BtnPlay": ["play", L.SSEL_BTN_PLAY_RECT, "SSelBtnPlay"],
	"BtnExit": ["exit", L.SSEL_BTN_EXIT_RECT, "SSelBtnExit"],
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
	children.append(_node("LightPanel", Rect2i(0, 0, L.MSEL_ITEM_W, L.MSEL_ITEM_H), "MusicSelect"))
	children.append(_node("NamesPanel", Rect2i(L.MSEL_NAMES_POS, Vector2i(544, 323)), "MusicSongName"))
	for i in L.MSEL_TOTAL_TRACKS:
		var x := L.MSEL_COL0_X if i < 12 else L.MSEL_COL1_X
		var y := L.MSEL_ROW_Y0 + (i % 12) * L.MSEL_ROW_STEP_Y
		children.append(_node("BtnSelBgm%d" % i, Rect2i(x, y, L.MSEL_ITEM_W, L.MSEL_ITEM_H),
			"", {"OnClick": "BtnSelBgm0Click"}, "THyRGBBtn"))
	for id: String in MUSIC:
		var spec: Array = MUSIC[id]
		children.append(_button(id, spec[1], spec[2], 1, int(id != "BtnEnd")))
	var numbers := {"NumTrack10": L.MSEL_TRACK10_POS, "NumTrack1": L.MSEL_TRACK1_POS,
		"NumMin": L.MSEL_MIN_POS, "NumSec": L.MSEL_SEC_POS}
	for id: String in numbers:
		children.append(_node(id, Rect2i(numbers[id], Vector2i(16, 14)), "",
			{"Column": 1 if id.begins_with("NumTrack") else 2}, "THyRGBNum"))
	return root


static func song() -> Dictionary:
	var root := _node("SongSelPanel", Rect2i(0, 0, 640, 480), "SSelBG")
	root.children.append(_node("PanelSongTitle", L.SSEL_TITLE_RECT))
	root.children.append(_node("PanelSongInfo", L.SSEL_INFO_RECT))
	for id: String in SONG:
		var spec: Array = SONG[id]
		root.children.append(_button(id, spec[1], spec[2], 1 if id == "BtnExit" else 3))
	root.children.append(_node("PanelSongFrame", L.SSEL_TITLE_RECT, "SSelFrame"))
	return root


static func album() -> Dictionary:
	var root := _node("AlbumPanel", Rect2i(0, 0, 640, 480))
	for p in L.ALBUM_PAGE_RECTS.size():
		root.children.append(_button("PageBtn%d" % (p + 1), L.ALBUM_PAGE_RECTS[p], "AlbumP%d" % (p + 1), 7, 1, 0))
	for i in L.ALBUM_PER_PAGE:
		var x := L.ALBUM_THUMB_X0 + i % L.ALBUM_COLS * L.ALBUM_THUMB_STEP_X
		var y := L.ALBUM_THUMB_Y0 + int(i / L.ALBUM_COLS) * L.ALBUM_THUMB_STEP_Y
		root.children.append(_node("ThumbNail%02d" % (i + 1), Rect2i(x, y, L.ALBUM_THUMB_W, L.ALBUM_THUMB_H),
			"", {"Tag": i, "OnMouseDown": "ThumbNailMouseDown", "OnMouseEnter": "ThumbNailMouseEnter"}))
	root.children.append(_button("ExitBtn", L.ALBUM_EXIT_RECT, "AlbumBtnExit"))
	root.children.append(_node("LightPanel", Rect2i(0, 0, L.ALBUM_THUMB_W, L.ALBUM_THUMB_H),
		"AlbumHikari", {"NumBlock": 3, "MouseControl": false}))
	for spec in [["GoodEndNum", L.ALBUM_GOOD_NUM_POS, 0], ["GoodEndMax", L.ALBUM_GOOD_MAX_POS, 6],
			["BadEndNum", L.ALBUM_BAD_NUM_POS, 0], ["BadEndMax", L.ALBUM_BAD_MAX_POS, 3]]:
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
