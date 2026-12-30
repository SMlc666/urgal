extends RefCounted
## Shared byte constructors for independently generated Entis bitmap product
## fixtures. Individual tests retain their authored operations and assertions.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")

static func string_bytes(s: String) -> PackedByteArray:
	return PackedByteArray([2, 0, 6]) + D._name(s)

static func authored_wait() -> PackedByteArray:
	return D._int(60_000) + D._call("Sleep", 1) + PackedByteArray([1])

static func receipt(object: String, method: String, args: PackedByteArray, argc: int, field: String, target := "receipt") -> PackedByteArray:
	return PROGRAM._story_field(target, field, D._data(object) + args + D._call(method, argc + 1, true))

static func _array_desc(values: Array) -> PackedByteArray:
	var bytes := D._u32(2) + D._u32(values.size())
	for value: int in values:
		bytes += D._u32(4) + D._u32(value)
	return bytes

static func write_program(game: String, code: PackedByteArray, entries: Dictionary, objects: Dictionary, arrays: Dictionary = {}) -> bool:
	var functions := D._u32(1) + D._u32(code.size()) + D._u32(0) + D._u32(entries.size())
	for name: String in entries:
		functions += D._u32(entries[name]) + D._name(name)
	var data := D._u32(objects.size() + arrays.size())
	for name: String in objects:
		data += D._name(name) + D._u32(0x80000000) + D._u32(0) + D._name(objects[name])
	for name: String in arrays:
		data += D._name(name) + D._u32(0x80000000) + _array_desc(arrays[name])
	var sections := D._section("image", code + D._int(7) + PackedByteArray([9, 0])) + D._section("function", functions) + D._section("data", data)
	var header := D.ARCHIVE_HEADER.hex_decode() + D._u32(0xffffffff) + D._u32(0) + "Cotopha Image file".to_ascii_buffer()
	header.resize(56)
	return PROGRAM._write_fixture_bytes(game.path_join("system/yosuga.csx"), header + D._u32(sections.size()) + D._u32(0) + sections)

static func pack_noa(members: Dictionary) -> PackedByteArray:
	var offset := 16 + 4 + 40 * members.size()
	for filename: String in members:
		offset += filename.length()
	var directory := D._u32(members.size())
	var payload := PackedByteArray()
	for filename: String in members:
		var bytes: PackedByteArray = members[filename]
		directory += D._u32(bytes.size()) + D._u32(0) + D._u32(0) + D._u32(0)
		directory += D._u32(offset + payload.size()) + D._u32(0) + D._u32(0) + D._u32(0) + D._u32(0)
		directory += D._u32(filename.length()) + filename.to_ascii_buffer()
		payload += D._section("filedata", bytes)
	var archive := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x02000400) + D._u32(0)
	archive.append_array("ERISA-Archive file".to_ascii_buffer())
	archive.resize(64)
	return archive + D._section("DirEntry", directory) + payload

static func _gamma(value: int) -> String:
	if value == 1:
		return "0"
	var leading := 1
	while (leading << 1) <= value:
		leading <<= 1
	var bits := "1"
	var mask := leading >> 1
	while mask != 0:
		bits += ("1" if value & mask else "0") + ("0" if mask == 1 else "1")
		mask >>= 1
	return bits

static func _frame(gray: int) -> PackedByteArray:
	# One 2x2 Gray8 predictor block: first residual is the requested gray,
	# all remaining residuals are zero. The independent expected pixels
	# are four copies of [gray,gray,gray,255].
	var bits := "00" + _gamma(4) if gray == 0 else "01" + _gamma(1) + "0" + _gamma(gray) + _gamma(3)
	var payload := PackedByteArray()
	payload.resize((bits.length() + 7) >> 3)
	for index in bits.length():
		if bits.unicode_at(index) == 49:
			payload[index >> 3] |= 0x80 >> (index & 7)
	return PackedByteArray([8, 0, 0, 8]) + payload

static func gray8_eri(grays: Array[int], height: int = 2) -> PackedByteArray:
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, height, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += D._u32(value)
	var header := PackedByteArray()
	for value: int in [0x00020100, 1, 0, grays.size(), grays.size() * 100]:
		header += D._u32(value)
	var stream := PackedByteArray()
	for gray: int in grays:
		stream += D._section("ImageFrm", _frame(gray))
	return tile + D._section("Header  ", D._section("FileHdr ", header) + D._section("ImageInf", info)) + D._section("Stream  ", stream)
