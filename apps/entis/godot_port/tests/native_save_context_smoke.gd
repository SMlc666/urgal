extends SceneTree

const Context = preload("res://scripts/native_save_context.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")


func _initialize() -> void:
	var record := PackedByteArray([0])
	_utf16(record, "Fixture")
	_u32(record, 1)
	_utf16(record, "bookmark")
	record.append(2)
	_u32(record, 3)
	record.append(4)
	_u32(record, 0xffffffff)
	record.append(6)
	_utf16(record, "示例")
	record.append(5)
	var real_offset := record.size()
	record.resize(real_offset + 8)
	record.encode_double(real_offset, 1.0000000000000002)
	record.append(255)
	var parsed := Context.parse_payload(record)
	if not parsed.get("ok", false) or parsed.get("node_count", 0) != 5:
		_fail("native grammar did not parse portable fixture: %s" % str(parsed.get("error", "")))
		return
	var items: Array = parsed["payload"]["fields"]["bookmark"]["items"]
	if items[0] != {"__type__": "Integer", "value": "-1"} or items[1] != "示例" or items[2] != 1.0000000000000002:
		_fail("native signed integer, UTF-16 and Array must preserve shape")
		return
	var trailing := record.duplicate()
	trailing.append(0)
	var invalid_tag := record.duplicate()
	invalid_tag[0] = 99
	var invalid_string := record.duplicate()
	invalid_string.encode_u16(real_offset - 3, 0xdc00)
	var nonfinite := record.duplicate()
	nonfinite.encode_double(real_offset, INF)
	for malformed: PackedByteArray in [trailing, record.slice(0, record.size() - 1), invalid_tag, invalid_string, nonfinite]:
		if Context.parse_payload(malformed).get("ok", false):
			_fail("native parser accepted malformed data")
			return
	var container := "Entis".to_ascii_buffer()
	container.append_array(PackedByteArray([0x1a, 0, 0, 255, 255, 255, 255, 0, 0, 0, 0]))
	container.append_array("cotomi context file".to_ascii_buffer())
	container.resize(64)
	container.encode_u32(56, 24)
	container.append_array("object  ".to_ascii_buffer())
	_u32(container, 8)
	_u32(container, 0)
	_u32(container, record.size())
	_u32(container, 0)
	var inspection := Context.inspect_container(container)
	if not inspection.get("ok", false) or inspection.get("start", -1) != 84 or inspection.get("expanded_bytes", -1) != record.size():
		_fail("native container lengths not recognized")
		return
	var duplicate := container.duplicate()
	duplicate.append_array(container.slice(64))
	duplicate.encode_u32(56, 48)
	var overflow := container.duplicate()
	overflow.encode_u32(80, 0xffffffff)
	var wrong_section := container.duplicate()
	wrong_section.encode_u32(72, 9)
	for malformed: PackedByteArray in [duplicate, overflow, wrong_section]:
		if Context.inspect_container(malformed).get("ok", false):
			_fail("native container accepted a duplicate or invalid bound")
			return
	var bmp := PackedByteArray([0x42, 0x4d])
	bmp.resize(58)
	bmp.encode_u32(2, 58)
	bmp.encode_u32(10, 54)
	bmp.encode_u32(14, 40)
	bmp.encode_s32(18, 1)
	bmp.encode_s32(22, 1)
	bmp.encode_u16(26, 1)
	bmp.encode_u16(28, 32)
	bmp.append_array(container)
	inspection = Context.inspect_container(bmp)
	if not inspection.get("ok", false) or inspection["thumbnail_bytes"] != 58 or inspection["start"] != 142:
		_fail("native Story thumbnail boundary lost")
		return
	var bad_offset := bmp.duplicate()
	bad_offset.encode_u32(2, 57)
	var huge_bitmap := bmp.duplicate()
	huge_bitmap.encode_s32(18, 0x7fffffff)
	var wrong_format := bmp.duplicate()
	wrong_format.encode_u32(30, 3)
	for malformed: PackedByteArray in [bad_offset, huge_bitmap, wrong_format, bmp.slice(0, 58)]:
		if Context.inspect_container(malformed).get("ok", false):
			_fail("native Story envelope accepted inconsistent bitmap")
			return
	var args := OS.get_cmdline_user_args()
	if args.size() > 1:
		_fail("usage: script [-- /abs/private/system.dat]")
		return
	if args.size() == 1 and not _verify_original(args[0]):
		return
	print("PASS bounded native context grammar and malformed-input rejection")
	quit(0)


func _verify_original(path: String) -> bool:
	var hash_before := FileAccess.get_sha256(path)
	var native := Context.read(path)
	if not native.get("ok", false):
		_fail(str(native.get("error", "Cannot inspect native system.dat")))
		return false
	var host := Host.new()
	var vm := VM.new(host)
	var data: Dictionary = native["payload"]
	if data.get("class_name") != "SystemObject" or not host._validate_save_graph(data):
		_fail("native SystemObject does not meet the project graph contract")
		return false
	var restore := {"objects": {}, "strict_resources": true, "defer_runtime_bindings": true, "error": ""}
	var staged: Variant = Host.deserialize_into(null, data, vm, restore)
	if not staged is VM.CsxInstance or not str(restore["error"]).is_empty() or not staged.get_field("bookmark") is Array:
		_fail("native SystemObject cannot hydrate as isolated project state")
		return false
	if hash_before.is_empty() or FileAccess.get_sha256(path) != hash_before:
		_fail("native save was not left untouched")
		return false
	print("PASS genuine native SystemObject: %d decoded bytes, %d nodes, %d bookmarks; source unchanged" % [native["expanded_bytes"], native["node_count"], staged.get_field("bookmark").size()])
	vm.shutdown_runtime()
	host.shutdown_runtime()
	return true


func _utf16(buffer: PackedByteArray, content: String) -> void:
	var encoded := content.to_utf16_buffer()
	@warning_ignore("integer_division")
	_u32(buffer, encoded.size() / 2)
	buffer.append_array(encoded)


func _u32(buffer: PackedByteArray, number: int) -> void:
	var offset := buffer.size()
	buffer.resize(offset + 4)
	buffer.encode_u32(offset, number)


func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
