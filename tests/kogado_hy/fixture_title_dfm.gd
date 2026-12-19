extends RefCounted

## Pure synthetic TPF0 with non-legacy title art and authored geometry.

static func _short(value: String) -> PackedByteArray:
	var bytes := value.to_ascii_buffer()
	bytes.insert(0, bytes.size())
	return bytes


static func _node(kind: String, name: String, props: Dictionary, children: Array = []) -> PackedByteArray:
	var bytes := _short(kind)
	bytes.append_array(_short(name))
	for key in props:
		bytes.append_array(_short(key))
		var value: Variant = props[key]
		match typeof(value):
			TYPE_BOOL:
				bytes.append(9 if value else 8)
			TYPE_INT:
				bytes.append(4)
				var pos := bytes.size()
				bytes.resize(pos + 4)
				bytes.encode_s32(pos, int(value))
			TYPE_STRING:
				bytes.append(6)
				bytes.append_array(_short(value))
	bytes.append(0)
	for child in children:
		bytes.append_array(child)
	bytes.append(0)
	return bytes


static func _button(name: String, action: String, position: Vector2i, more: Dictionary = {}) -> PackedByteArray:
	var props := {
		"Parent": "TitleMenu", "OnClick": action, "Left": 400, "Top": 400,
		"OffsetX": position.x, "OffsetY": position.y, "SizeX": 8, "SizeY": 8,
		"Text": "FixtureButton.png", "NumBlock": 3, "PatFocus": 1, "PatDown": 1,
	}
	props.merge(more, true)
	return _node("THyRGBBtn", name, props)


static func form_bytes(complete: bool = true, start_props := {}, side := {}) -> PackedByteArray:
	var children := [
		_node("THyRGBPanel", "TitleMenuPanel", {"OffsetX": 4, "OffsetY": 7}),
		_node("THyRGBPanel", "TitleMenu", {"Parent": "TitleMenuPanel", "OffsetX": 13,
			"OffsetY": 15, "SizeX": 200, "SizeY": 100, "Text": "FixtureBackground.jpg"}),
		_button("BtnLoad", "BtnLoadClick", Vector2i(7, 10), {"PatFocus": 2, "PatDown": 0}),
		_button("BtnStart", "BtnStartClick", Vector2i(42, 10), start_props),
		_button("BtnConfig", "BtnConfigClick", Vector2i(72, 10)),
		_button("BtnMusic", "BtnMusicClick", Vector2i(100, 10), {"Visible": false}),
		_button("BtnRanking", "BtnRankingClick", Vector2i(16, 50)),
		_button("BtnNetRanking", "BtnNetRankingClick", Vector2i(48, 50)),
		_button("BtnAlbum", "BtnAlbumClick", Vector2i(80, 50), {"Visible": false}),
		_button("BtnFreePlay", "BtnFreePlayClick", Vector2i(112, 50), {"Enabled": false}),
		_node("THyRGBText", "ExeTimeText", {"Parent": "TitleMenu", "Visible": false,
			"OffsetX": 160, "OffsetY": 80, "Text": "EXE synthetic"}),
		_node("THyRGBText", "ScrTimeText", {"Parent": "TitleMenu", "Visible": false,
			"OffsetX": 160, "OffsetY": 90, "Text": "SCR synthetic"}),
	]
	if not side.is_empty():
		children.append(_node("THyRGBPanel", "SideWin", {"Visible": false, "OffsetX": 30, "OffsetY": 65}))
		children.append(_node("THyRGBPanel", "SideFrame", {"Parent": "SideWin", "OffsetX": 23,
			"OffsetY": 60, "Text": "RoutePanel.png", "AutoSize": true}))
		children.append(_button("FirstChoice", "SideBtnDacapoClick", Vector2i(21, 18),
			{"Parent": "SideFrame", "Text": "First.png"}))
		var props := {"Parent": "SideFrame", "Text": "Second.png"}
		props.merge(side, true)
		children.append(_button("OtherChoice", "SideBtnAlfineClick", Vector2i(28, 52), props))
	if complete:
		children.append(_button("BtnExit", "BtnExitClick", Vector2i(142, 50), {
			"AutoSize": false, "SizeX": 4, "SizeY": 5,
		}))
	var data := "TPF0".to_ascii_buffer()
	data.append_array(_node("TTitleMenu", "TitleMenu", {}, children))
	return data


static func serialize(form: Dictionary) -> PackedByteArray:
	# Every generated descriptor goes through the same TPF0 decoder as the
	# installed executable. Do not teach runtime code a second fixture path.
	return "TPF0".to_ascii_buffer() + _encode_descriptor(form)


static func _encode_descriptor(form: Dictionary) -> PackedByteArray:
	var children: Array = []
	for child: Dictionary in form.get("children", []):
		children.append(_encode_descriptor(child))
	return _node(form.get("class", ""), form.get("name", "Fixture"), form.get("props", {}), children)
