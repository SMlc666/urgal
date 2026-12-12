extends SceneTree
const Writer = preload("res://scripts/native_save_writer.gd")
const Reader = preload("res://scripts/native_save_context.gd")

func _initialize() -> void:
	var story := {
		"__type__": "CsxInstance",
		"__id__": 1,
		"class_name": "ScenarioObject",
		"fields": {
			"scenarioCall": "00_FIXTURE",
			"hitretCount": _integer("7"),
			"precise": 1.0000000000000002,
			"points": {"__type__": "Array", "items": [
				_integer("-2147483648"), _integer("2147483647"), "示例🎵",
				{"__type__": "CsxInstance", "class_name": "Vector", "fields": {
					"x": _integer("0"), "y": _integer("-1"), "z": 0.5
				}}
			]}
		}
	}
	var packed := Writer.pack_payload(story)
	var reordered := story.duplicate(true)
	var keys: Array = story["fields"].keys()
	keys.reverse()
	reordered["fields"] = {}
	for key: String in keys:
		reordered["fields"][key] = story["fields"][key]
	var repeated := Writer.pack_payload(reordered)
	if not packed.get("ok", false) or not repeated.get("ok", false) or repeated["data"] != packed["data"]:
		_fail("field insertion order changed native payload bytes")
		return
	var restored := Reader.parse_payload(packed.get("data", PackedByteArray()))
	if not restored.get("ok", false):
		_fail("object grammar round-trip failed")
		return
	var fields: Dictionary = restored["payload"]["fields"]
	var items: Array = fields["points"]["items"]
	if not identical_float(fields["precise"], 1.0000000000000002) or items[2] != "示例🎵" or items[0]["value"] != "-2147483648" or items[1]["value"] != "2147483647" or not identical_float(items[3]["fields"]["x"], 0.0) or not identical_float(items[3]["fields"]["y"], -1.0):
		_fail("integer, real, UTF-16 or native Vector types were lost")
		return
	for invalid: Variant in [null, true, INF, NAN, _integer("2147483648"), _integer("-2147483649"), _integer("-0"), {"__ref__": 1}, {"__type__": "HostSprite"}]:
		var changed := story.duplicate(true)
		changed["fields"]["unsupported"] = invalid
		if Writer.pack_payload(changed).get("ok", false):
			_fail("unsupported data has been silently serialized")
			return
	var large := story.duplicate(true)
	large["fields"]["oversize"] = {"__type__": "Array", "items": ["a".repeat(60_000), "b".repeat(60_000), "c".repeat(60_000), "d".repeat(60_000), "e".repeat(60_000)]}
	if Writer.pack_payload(large).get("ok", false):
		_fail("native payload byte budget not enforced")
		return
	var bad_cursor := story.duplicate(true)
	bad_cursor["fields"]["hitretCount"] = _integer("-1")
	if Writer.encode_quick_save(bad_cursor).get("ok", false):
		_fail("negative Story cursor exported")
		return

	if ClassDB.class_exists("YzkCodec"):
		var codec: Object = ClassDB.instantiate("YzkCodec")
		if not codec.has_method("encode_native_context"):
			_fail("rebuilt codec is required")
			return
		var file := Writer.encode_quick_save(story)
		var envelope := Reader.inspect_container(file.get("data", PackedByteArray()))
		if not envelope.get("ok", false) or envelope["thumbnail_bytes"] != 0 or envelope["expanded_bytes"] != packed["data"].size():
			_fail("quick-save envelope failed independent read-back")
			return
		var rng := RandomNumberGenerator.new()
		rng.seed = 203027
		for n in [1, 3, 20, 257, 2048, 20480, 65536, Writer.MAX_RAW_BYTES]:
			var bytes := PackedByteArray()
			bytes.resize(n)
			for i in n:
				bytes[i] = rng.randi_range(0, 255)
			for pattern in 3:
				if pattern == 1:
					bytes.fill(0)
				if pattern == 2:
					for i in n:
						@warning_ignore("integer_division")
						bytes[i] = (i + i / 23) % 11
				var coded: Dictionary = codec.encode_native_context(bytes)
				var compressed: PackedByteArray = coded.get("data", PackedByteArray())
				var roundtrip: Dictionary = codec.decode_native_context(compressed, n)
				var beyond_end: Dictionary = codec.decode_native_context(compressed, n + 1)
				if not coded.get("ok", false) or compressed.size() % 4 != 0 or not roundtrip.get("ok", false) or roundtrip.get("data") != bytes or beyond_end.get("ok", false):
					_fail("literal model, bounded round-trip or EOF failed (%d, %d)" % [n, pattern])
					return
		var oversized := PackedByteArray()
		oversized.resize(Writer.MAX_RAW_BYTES + 1)
		if codec.encode_native_context(oversized).get("ok", false) or codec.encode_native_context(PackedByteArray()).get("ok", false):
			_fail("codec must reject empty and over-budget inputs")
			return
		print("PASS native encoder: 24 round-trips with exact EOF, plus envelope and byte bounds")
	print("PASS native save writer grammar and fail-closed projection")
	quit(0)

func identical_float(value: Variant, expected: float) -> bool:
	return value is float and value == expected

func _integer(value: String) -> Dictionary:
	return {"__type__": "Integer", "value": value}

func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
