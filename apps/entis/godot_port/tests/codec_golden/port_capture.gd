extends SceneTree
## Private fixture adapter. No test save or project cleanup.

const MAX_ASSET := 128 * 1024 * 1024

func _initialize() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.size() != 2 or not ClassDB.class_exists("YzkCodec"):
		printerr("expected plan/result arguments and a registered YzkCodec")
		quit(2)
		return
	var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(arguments[0]))
	if not plan is Array:
		quit(2)
		return
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var outcomes: Array[Dictionary] = []
	for job: Dictionary in plan:
		var file := FileAccess.open(job.input, FileAccess.READ)
		if file == null or file.get_length() <= 0 or file.get_length() > MAX_ASSET:
			outcomes.append({"ok": false, "error": "bad fixture bounds"})
			continue
		var encoded := file.get_buffer(file.get_length())
		file.close()
		var result: Dictionary
		match job.kind:
			"eri":
				result = codec.call("decode_eri", encoded)
			"mio":
				result = codec.call("decode_mio", encoded)
			"mei":
				var movie: Dictionary = codec.call("decode_mei", encoded)
				if bool(movie.get("ok", false)):
					result = {
						"ok": true, "channels": movie.channels, "sample_rate": movie.sample_rate,
						"bits_per_sample": movie.bits_per_sample, "data": movie.audio_data,
					}
				else:
					result = movie
			_:
				outcomes.append({"ok": false, "error": "unsupported capture kind"})
				continue
		if bool(result.get("ok", false)):
			var payload: PackedByteArray = result.get("data", PackedByteArray())
			result.erase("data")
			var output := FileAccess.open(job.output, FileAccess.WRITE)
			if output == null or payload.is_empty() or payload.size() > MAX_ASSET:
				result = {"ok": false, "error": "bad output bounds"}
			else:
				output.store_buffer(payload)
				output.close()
				result["raw_bytes"] = payload.size()
		outcomes.append(result)
	var report := FileAccess.open(arguments[1], FileAccess.WRITE)
	if report == null:
		quit(2)
		return
	report.store_string(JSON.stringify(outcomes))
	report.close()
	quit(0)
