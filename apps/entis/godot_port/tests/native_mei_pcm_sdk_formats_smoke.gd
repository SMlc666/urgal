extends SceneTree
## Private independent witness. Open source and lightweight PCM reader only;
## there is no aggregate decoder or AudioStreamWAV anywhere in this test.
const STARTS := [0, 136, 892, 37, 893]
const FRAMES := 893
const PACKET_FRAMES := 47

func _initialize() -> void:
	_run.call_deferred()


func _fail(message: String) -> bool:
	printerr("FAIL native PCM8/PCM16 SDK stream: ", message)
	return false


func _poll_movie(codec: Object, request: int) -> Dictionary:
	var limit := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < limit:
		var result: Dictionary = codec.call("poll_mei_open", request)
		if int(result.get("status", -1)) != 2:
			return result
		await create_timer(0.002).timeout
	return {"error": "movie worker timeout"}


func _poll_pcm(reader: Object, request: int) -> Dictionary:
	var limit := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < limit:
		var result: Dictionary = reader.call("poll", request)
		if str(result.get("status", "error")) != "pending":
			return result
		await create_timer(0.002).timeout
	return {"status": "error", "error": "PCM worker timeout"}


func _digest(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	return hash.finish().hex_encode()


func _play_case(folder: String, row: Dictionary) -> bool:
	var input := folder.path_join("sdk-generated-media")
	var expected_bytes := FileAccess.get_file_as_bytes(folder.path_join("normalized.s16"))
	var channels := int(row["channels"])
	var rate := int(row["rate"])
	var bits := int(row["source_bits"])
	var stride := channels * 2
	if expected_bytes.size() != FRAMES * stride 			or _digest(expected_bytes) != str(row["mixer_signed_pcm16_sha256"]) 			or FileAccess.get_sha256(input) != str(row["movie_sha256"]):
		return _fail("fixture disagrees with pinned SDK evidence, case %s" % row["case"])
	var codec: Object = ClassDB.instantiate("YzkCodec")
	if codec == null or not codec.has_method("create_prepared_pcm_reader"):
		return _fail("cannot instantiate exact native GDExt")
	var generation := int(codec.call("queue_mei_open", input, false))
	if generation <= 0:
		return _fail("could not admit native movie")
	var opened := await _poll_movie(codec, generation)
	if int(opened.get("status", -1)) != 1:
		return _fail("source open failed in %d-bit %dch: %s" % [bits, channels, str(opened.get("error", ""))])
	var decoded: Dictionary = opened["decoded"]
	var accidental_pcm: PackedByteArray = decoded.get("audio_data", PackedByteArray())
	if not accidental_pcm.is_empty() or not decoded.get("has_audio", false) 			or not decoded.get("first_frame_decoded", false) 			or int(decoded.get("frame_record_count", -1)) != 7 			or int(decoded.get("bits_per_sample", -1)) != bits 			or int(decoded.get("sample_count_per_channel", -1)) != FRAMES:
		return _fail("open did not preserve original movie metadata or aggregated PCM")
	var prepared: Dictionary = codec.call("create_prepared_pcm_reader")
	if not prepared.get("ok", false):
		return _fail("could not create prepared PCM reader: %s" % prepared.get("error", "unknown"))
	var reader: Object = prepared["reader"]
	var pcm_opened := await _poll_pcm(reader, int(prepared["request"]))
	if str(pcm_opened.get("status", "error")) != "opened" 			or int(pcm_opened.get("sample_rate", -1)) != rate 			or int(pcm_opened.get("channels", -1)) != channels 			or int(pcm_opened.get("frames", -1)) != FRAMES:
		return _fail("source clock metadata mismatch: %s" % str(pcm_opened))
	if not reader.has_method("pack_pcm16_stereo"):
		return _fail("native mixer packet packing capability missing")
	var epoch := 0
	for target: int in STARTS:
		epoch += 1
		var next := target
		var seek := target
		var ended := false
		var packets := 0
		for _step in range(100):
			var request := int(reader.call("queue_read", epoch, seek, false, PACKET_FRAMES))
			if request <= 0:
				return _fail("queue_read rejected ordinary complete interval")
			var event := await _poll_pcm(reader, request)
			if int(event.get("epoch", -1)) != epoch:
				return _fail("wrong generation or failed worker event: %s" % str(event.get("error", event.get("status"))))
			match str(event.get("status", "error")):
				"end":
					if int(event.get("first_frame", -1)) != FRAMES or next != FRAMES:
						return _fail("declared source cursor not at exact EOS")
					ended = true
					break
				"seek_progress":
					continue
				"progress":
					seek = -1
					continue
				"samples":
					seek = -1
				_:
					return _fail("unexpected worker event: %s" % str(event.get("status")))
			var raw: PackedByteArray = event["pcm"]
			if int(event.get("first_frame", -1)) != next or raw.is_empty() or raw.size() % stride != 0:
				return _fail("noncontiguous or incomplete signed PCM transport packet")
			@warning_ignore("integer_division")
			var frames := raw.size() / stride
			if frames > PACKET_FRAMES or next + frames > FRAMES 					or raw != expected_bytes.slice(next * stride, (next + frames) * stride):
				return _fail("signed PCM transport disagrees with independent SDK output")
			var vectors: PackedVector2Array = reader.call("pack_pcm16_stereo", raw, channels)
			if vectors.size() != frames:
				return _fail("float mixer pack length differs from the source clock")
			for i in range(frames):
				var left := float(expected_bytes.decode_s16((next + i) * stride)) / 32768.0
				var right := float(expected_bytes.decode_s16((next + i) * stride + 2)) / 32768.0 					if channels == 2 else left
				if vectors[i] != Vector2(left, right):
					return _fail("float mixer sample differs from independent SDK output")
			next += frames
			packets += 1
		if not ended:
			return _fail("bounded polling did not reach EOS")
		print("GDExt native-only %d-bit %dch exact [%d,%d), %d packets" % [bits, channels, target, next, packets])
	if FileAccess.get_sha256(input) != str(row["movie_sha256"]):
		return _fail("the original test input changed")
	reader.call("cancel")
	return bool(reader.call("is_idle"))


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [2, 3]:
		printerr("Pass: SDK-case directory, reference JSON, optional numeric case selector")
		quit(2)
		return
	var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	if not rows is Array or rows.size() != 4:
		quit(2)
		return
	for row: Dictionary in rows:
		if args.size() == 3 and str(int(row["case"])) != args[2]:
			continue
		if not await _play_case(args[0].path_join("case-%d" % int(row["case"])), row):
			quit(1)
			return
	quit(0)
