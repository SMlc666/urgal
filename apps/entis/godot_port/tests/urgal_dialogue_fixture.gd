extends RefCounted
## File-backed generated native dialogue (standalone and hosted display tests).

const ARCHIVE_HEADER := "456e7469731a0000"


static func _u32(value: int) -> PackedByteArray:
	var bytes := PackedByteArray([0, 0, 0, 0])
	bytes.encode_u32(0, value)
	return bytes


static func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


static func _section(id: String, data: PackedByteArray) -> PackedByteArray:
	var name := id.to_ascii_buffer()
	name.resize(8)
	return name + _u32(data.size()) + _u32(0) + data


static func write(game: String, early_advance := false) -> bool:
	var sections := _dialogue_program(early_advance)
	var input := '<filter><key_assign><input device="mouse" key="code:1"/><output device="joystick" key="down"/></key_assign></filter>'
	var csx := ARCHIVE_HEADER.hex_decode() + _u32(0xffffffff) + _u32(0) + "Cotopha Image file".to_ascii_buffer()
	csx.resize(56)
	var noa := ARCHIVE_HEADER.hex_decode() + _u32(0x02000400) + _u32(0) + "ERISA-Archive file".to_ascii_buffer()
	noa.resize(64)
	if DirAccess.make_dir_recursive_absolute(game.path_join("system")) != OK:
		return false
	for item: Array in [["system/yosuga.csx", csx + _u32(sections.size()) + _u32(0) + sections],
		["data1.noa", noa], ["system/frame.noa", noa], ["system/story.xml", input.to_utf8_buffer()]]:
		var f := FileAccess.open(game.path_join(item[0]), FileAccess.WRITE)
		if f == null or not f.store_buffer(item[1]):
			return false
		f.close()
	return true


static func _enter(name: String) -> PackedByteArray:
	return PackedByteArray([4]) + _name(name) + _u32(0)


static func _int(value: int) -> PackedByteArray:
	return PackedByteArray([2, 0, 4]) + _u32(value)


static func _data(name: String) -> PackedByteArray:
	return PackedByteArray([2, 4, 6]) + _name(name)


static func _call(name: String, argc: int, member := false) -> PackedByteArray:
	return PackedByteArray([8, 2 if member else 5]) + _u32(argc) + _name(name)


static func _exec(object: String, method: String, arguments := PackedByteArray(), argc := 0) -> PackedByteArray:
	return _data(object) + arguments + _call(method, argc + 1, true) + PackedByteArray([1])


static func _when(condition: PackedByteArray, body: PackedByteArray) -> PackedByteArray:
	return condition + PackedByteArray([7, 0]) + _u32(body.size()) + body


# A script, not the test driver, owns early Flush vs returning to new text.
static func _dialogue_program(early_advance: bool) -> PackedByteArray:
	# Window is the native runtime's fifth typed data entry.
	var objects := {"text": "MessageSprite", "filter": "InputFilter", "unusedA": "Sprite", "unusedB": "Sprite", "window": "Window"}
	# Keep the existing independent prologue, stack sentinel and Sleep check
	# before the same file-backed application enters the dialogue fixture.
	var code := _enter("main") + _int(73) + _int(60_000) + _call("Sleep", 1)
	code += _call("ScenarioLoop", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "ScenarioLoop": code.size()}
	code += _enter("ScenarioLoop") + _exec("text", "CreateMessage", _int(320) + _int(100), 2)
	code += _exec("text", "SetVisible", _int(1), 1) + _exec("window", "AddSprite", _int(1) + _data("text"), 2)
	code += _exec("filter", "LoadInputFilter", PackedByteArray([2, 0, 6]) + _name("story.xml"), 1)
	code += _exec("filter", "OpenFilter", _int(0) + _data("window"), 2)
	code += _exec("text", "SetDefaultMsgSpeed", _int(64) + _int(40) + _int(256), 3)
	for line: String in ["A      Z", "Mélodie 文字あ [Y]"]:
		code += _exec("text", "OutputMessage", PackedByteArray([2, 0, 6]) + _name(line), 1)
		code += _call("AdvScreen::hitret", 0) + PackedByteArray([1])
	code += PackedByteArray([9, 1])
	entries["AdvScreen::hitret"] = code.size()
	code += _enter("AdvScreen::hitret")
	var poll := code.size()
	var press := _data("window") + _int(1) + _call("GetJoyButtonPushed", 2, true)
	var pending := _data("text") + _call("IsMessagePending", 1, true)
	var next := _when(pending + _int(0) + PackedByteArray([14, 1]), PackedByteArray([9, 1]))
	# The foil uses the authored early-return behavior already exercised by
	# the hosted Story advance fixture, with all other data held identical.
	var advance := PackedByteArray([9, 1]) if early_advance else next + _exec("text", "FlushMessage")
	code += _when(press, _exec("window", "FlushJoyButtonPushed") + advance)
	code += PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)
	# This independent two-op prologue and the game entry are loaded from disk.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(entries.size())
	for name: String in entries:
		functions += _u32(entries[name]) + _name(name)
	var data := _u32(objects.size())
	for name: String in objects:
		data += _name(name) + _u32(0x80000000) + _u32(0) + _name(objects[name])
	return _section("image", code + _int(7) + PackedByteArray([9, 0])) + _section("function", functions) + _section("data", data)
