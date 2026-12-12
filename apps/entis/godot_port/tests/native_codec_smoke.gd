extends SceneTree

const CsxHostClassForTest = preload("res://scripts/csx_host.gd")
const AdvPlayerForTest = preload("res://scripts/adv_player.gd")
const PcmForTest = preload("res://scripts/mei_pcm_playback_preview.gd")
const AUDIO_RATE := 8000
const MOVIE_WIDTH := 16
const MOVIE_HEIGHT := 16

class BusyPcmRetirement extends RefCounted:
	func is_idle() -> bool:
		return false


class PackedMovieHarness extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_background_transport_provider = _begin_authored_movie_transport
		host.movie_requested.connect(_on_movie_requested)
		host.movie_open_requested.connect(_on_movie_open_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		printerr("FAIL native GDExtension must register YzkCodec")
		quit(1)
		return
	var codec: Object = ClassDB.instantiate("YzkCodec")
	if codec == null or not codec.has_method("decode_erisan"):
		printerr("FAIL YzkCodec must expose decode_erisan to GDScript")
		quit(1)
		return
	var result: Variant = codec.call("decode_erisan", PackedByteArray(), 1)
	if not result is Dictionary or result.get("ok", true) or int(result.get("code", 0)) != -1:
		printerr("FAIL native codec must reject empty input before decoding")
		quit(1)
		return
	for method_name: String in ["decode_eri", "decode_mio", "decode_mei"]:
		if not codec.has_method(method_name):
			printerr("FAIL YzkCodec must expose %s to GDScript" % method_name)
			quit(1)
			return
		var decode_result: Variant = codec.call(method_name, PackedByteArray())
		if not decode_result is Dictionary or decode_result.get("ok", true):
			printerr("FAIL native %s must reject empty input before decoding" % method_name)
			quit(1)
			return
	if not await _exercise_valid_media(codec):
		quit(1)
		return
	if not _exercise_pcm16_packet_packing():
		printerr("FAIL native PCM16 upload packing changed mono/stereo samples")
		quit(1)
		return
	if not await _exercise_native_pcm8_stream():
		printerr("FAIL native PCM8 movie must normalize within bounded PCM packets")
		quit(1)
		return
	print("PASS generated ERI, MIO, MEI frame and filter contracts, async open/playback and packed PCM")
	quit(0)


func _exercise_pcm16_packet_packing() -> bool:
	var reader: Object = ClassDB.instantiate("YzkMeiPcmReader")
	if reader == null or not reader.has_method("pack_pcm16_stereo"):
		return false
	# Sweep all signed values in bounded audio packets. The descending
	# right channel distinguishes packing order as well as byte order.
	const FRAMES := 2048
	for channels: int in [1, 2]:
		var stride := channels * 2
		var pcm := PackedByteArray()
		if pcm.resize(FRAMES * stride) != OK:
			return false
		for first: int in range(-32768, 32768, FRAMES):
			for frame: int in range(FRAMES):
				var value := first + frame
				pcm.encode_s16(frame * stride, value)
				if channels == 2:
					pcm.encode_s16(frame * stride + 2, -1 - value)
			var packed: PackedVector2Array = reader.call("pack_pcm16_stereo", pcm, channels)
			if packed.size() != FRAMES:
				return false
			for frame: int in range(FRAMES):
				var value := first + frame
				var left := float(value) / 32768.0
				var right := float(-1 - value) / 32768.0 if channels == 2 else left
				if packed[frame] != Vector2(left, right) or pcm.decode_s16(frame * stride) != value:
					return false
				if channels == 2 and pcm.decode_s16(frame * stride + 2) != -1 - value:
					return false
	return true


func _exercise_native_pcm8_stream() -> bool:
	# Valid independently initialized mono PCM8 chunks; the four cumulative
	# unsigned bytes are 96, 192, 32, 128 from four +96 differences.
	var chunk := _section("SoundStm", PackedByteArray([1, 1, 0, 0, 4, 0, 0, 0, 0x60, 0x60, 0x40]))
	var sound := _section("SoundInf", _words([0x00020100, 0x03020000, 0xfffffffc, 1, AUDIO_RATE, 2, 0, 8, 0, 8]))
	var movie := _container("Moving Entis Image",
		_section("FileHdr", _words([0x00020100, 0, 0, 3, 120])) +
		_section("ImageInf", _image_info(MOVIE_WIDTH, MOVIE_HEIGHT, true)) + sound,
		_section("ImageFrm", _movie_frame(0, 0)) +
		_section("DiffeFrm", _movie_frame(3, 2)) +
		_section("DiffeFrm", _movie_frame(1, 1)) + chunk + chunk)
	var path := ProjectSettings.globalize_path("user://valid-mei-pcm8-%d.mei" % OS.get_process_id())
	if FileAccess.file_exists(path):
		return false
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		return false
	out.store_buffer(movie)
	out.close()
	var player := PackedMovieHarness.new()
	player.game_dir = path.get_base_dir()
	root.add_child(player)
	var owner := CsxHostClassForTest.HostSprite.new(4, player.host)
	var ticket := owner.begin_background_movie_open(path.get_file(), 0)
	var deadline := Time.get_ticks_msec() + 2000
	var capture: Array[PackedByteArray] = []
	while ticket != null and not ticket.resolved and Time.get_ticks_msec() < deadline:
		player._advance_background_movie_open()
		if player._mei_open_stream != null and not player._mei_open_stream._on_pcm.is_valid():
			player._mei_open_stream._on_pcm = func(_epoch: int, _first: int, data: PackedByteArray):
				capture.append(data)
		await create_timer(0.002).timeout
	var passed := ticket != null and owner.finish_background_movie_open(ticket) == 1
	var normalized := PackedByteArray()
	for packet in capture:
		normalized.append_array(packet)
	passed = passed and player.mei_audio_player.stream == null and player._mei_stream_audio != null and (
		player.mei_movie_decoded.get("audio_data", PackedByteArray()).is_empty()
		and normalized == PackedByteArray([0, 224, 0, 64, 0, 160, 0, 0, 0, 224, 0, 64, 0, 160, 0, 0]))

	owner.close_movie()
	player.free()
	return (DirAccess.remove_absolute(path) == OK) and passed


func _exercise_valid_media(codec: Object) -> bool:
	# These are small, independently generated streams, not game or SDK
	# assets. Expected output comes from their literal silence/flat colors.
	var image := _container("Entis Rasterized Image",
		_section("ImageInf", _image_info(2, 2, false)),
		_section("ImageFrm", PackedByteArray([8, 0, 0, 8]) + _bit_bytes("00" + _gamma(4))))
	var decoded_image: Dictionary = codec.call("decode_eri", image)
	if not decoded_image.get("ok", false) or decoded_image["width"] != 2 or decoded_image["height"] != 2 or decoded_image["data"] != _rgba(2, 2, 0):
		printerr("FAIL generated 2x2 Gray8 ERI: ", decoded_image.get("error", "pixel mismatch"))
		return false

	# Start two independent Huffman chunks, each encoding four PCM16 samples
	# (eight zero deltas). A length-coded zero run fills both byte planes.
	var chunk := _section("SoundStm", PackedByteArray([1, 1, 0, 0]) +
		_words([4]) + _bit_bytes("00000000" + _gamma(8)))
	var sound := _section("SoundInf", _words([0x00020100, 0x03020000, 0xfffffffc, 1, AUDIO_RATE, 2, 0, 8, 0, 16]))
	var silence := PackedByteArray()
	silence.resize(16)
	var audio := _container("Music Interleaved and Orthogonal", sound, chunk + chunk)
	var decoded_audio: Dictionary = codec.call("decode_mio", audio)
	if not decoded_audio.get("ok", false) or decoded_audio["channels"] != 1 or decoded_audio["sample_rate"] != AUDIO_RATE or decoded_audio["bits_per_sample"] != 16 or decoded_audio["data"] != silence:
		printerr("FAIL generated two-chunk MIO: ", decoded_audio.get("error", "PCM mismatch"))
		return false

	var movie := _container("Moving Entis Image",
		_section("FileHdr", _words([0x00020100, 0, 0, 3, 120])) +
		_section("ImageInf", _image_info(MOVIE_WIDTH, MOVIE_HEIGHT, true)) + sound,
		_section("ImageFrm", _movie_frame(0, 0)) +
		_section("DiffeFrm", _movie_frame(3, 2)) +
		_section("DiffeFrm", _movie_frame(1, 1)) + chunk + chunk)
	var opened: Dictionary = codec.call("decode_mei", movie)
	var black := _rgba(MOVIE_WIDTH, MOVIE_HEIGHT, 0)
	if not opened.get("ok", false) or opened["frame_record_count"] != 3 or opened["audio_data"] != silence or not opened["first_frame_decoded"] or opened["first_frame_rgba"] != black:
		printerr("FAIL generated MEI open: ", opened.get("error", "frame/PCM mismatch"),
			" (video status: ", opened.get("video_error", "unavailable"), ")")
		return false
	var frame_i: Dictionary = codec.call("decode_mei_i_frame", movie, 0)
	var previous := _rgba(MOVIE_WIDTH, MOVIE_HEIGHT, 22)
	var next := _rgba(MOVIE_WIDTH, MOVIE_HEIGHT, 65)
	var frame_p: Dictionary = codec.call("decode_mei_p_frame", movie, 2, previous)
	var frame_b: Dictionary = codec.call("decode_mei_b_frame", movie, 1, previous, next)
	if not frame_i.get("ok", false) or frame_i["rgba"] != black:
		printerr("FAIL generated MEI I-frame: ", frame_i.get("error", "pixel mismatch"))
		return false
	if not frame_p.get("ok", false) or frame_p["rgba"] != previous:
		printerr("FAIL generated MEI P-frame: ", frame_p.get("error", "reference mismatch"))
		return false
	if not frame_b.get("ok", false) or frame_b["rgba"] != _rgba(MOVIE_WIDTH, MOVIE_HEIGHT, 44):
		printerr("FAIL generated MEI B-frame: ", frame_b.get("error", "rounded blend mismatch"))
		return false
	# Exercise a nonflat predictor with valid zero-residual MEI. The legacy
	# 4:2:1 filter rounds upward, unlike the game's separate shading effect.
	var impulse := _rgba(MOVIE_WIDTH, MOVIE_HEIGHT, 0)
	impulse.encode_u32((7 * MOVIE_WIDTH + 7) * 4, 0xffffffff)
	var filtered: Dictionary = codec.call("decode_mei_p_frame", movie, 2, impulse, 0x0800)
	var expected := _rgba(MOVIE_WIDTH, MOVIE_HEIGHT, 0)
	var spread := [16, 32, 16, 32, 64, 32, 16, 32, 16]
	for y in range(3):
		for x in range(3):
			expected.encode_u32(((y + 6) * MOVIE_WIDTH + x + 6) * 4,
				0xff000000 | spread[y * 3 + x] * 0x00010101)
	if not filtered.get("ok", false) or filtered["rgba"] != expected or filtered["reference_rgba"] != impulse:
		printerr("FAIL generated MEI filter: ", filtered.get("error", "rounded display or reference mismatch"))
		return false
	for flags: int in [0x0400, 0x0c00]:
		var unfiltered: Dictionary = codec.call("decode_mei_p_frame", movie, 2, impulse, flags)
		if not unfiltered.get("ok", false) or unfiltered["rgba"] != impulse or unfiltered["reference_rgba"] != impulse:
			printerr("FAIL generated MEI filter precedence: ", unfiltered.get("error", "display or reference mismatch"))
			return false
	if not _exercise_mei_local_filter(codec, sound, chunk):
		return false
	return await _exercise_background_movie(movie, black)


func _exercise_background_movie(movie: PackedByteArray, black: PackedByteArray) -> bool:
	var path := ProjectSettings.globalize_path("user://valid-mei-worker-%d.mei" % OS.get_process_id())
	if FileAccess.file_exists(path):
		printerr("FAIL generated media worker fixture would overwrite an existing file")
		return false
	var writer := FileAccess.open(path, FileAccess.WRITE)
	if writer == null:
		printerr("FAIL cannot write isolated media worker fixture")
		return false
	writer.store_buffer(movie)
	writer.close()
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var generation: int = codec.call("queue_mei_open", path)
	var opened := await _await_worker(codec, "poll_mei_open", generation)
	var packed_route := await _exercise_packed_movie(path)
	var short_audio_route := await _exercise_short_audio_movie(path)
	if DirAccess.remove_absolute(path) != OK:
		printerr("FAIL cannot remove isolated media worker fixture")
		return false
	if not packed_route:
		printerr("FAIL packed MEI did not preserve FileAccess priority and native PCM")
		return false
	if not short_audio_route:
		printerr("FAIL valid 1ms audio did not hand off to all three 120ms video indexes at natural EOF")
		return false
	if opened.get("status", -1) != 1:
		printerr("FAIL async open: ", opened.get("error", "invalid result"))
		return false
	var decoded: Dictionary = opened["decoded"]
	if not decoded.get("audio_data", PackedByteArray()).is_empty() or decoded.get("first_frame_rgba") != black or decoded.get("frame_record_count") != 3:
		printerr("FAIL prepared open produced different video or contained a whole audio track")
		return false
	var frames_job: int = codec.call("queue_mei_background", PackedByteArray(), 0, black, 0, false, 16384, 16384)
	var prepared := await _await_worker(codec, "poll_mei_background", frames_job)
	var frames: Array = prepared.get("frames", [])
	if prepared.get("status", -1) != 1 or frames.size() != 2 or frames[0]["index"] != 1 or frames[1]["index"] != 2 or frames[0]["rgba"] != black or frames[1]["rgba"] != black:
		printerr("FAIL generated I/B/P asynchronous presentation order or pixels")
		return false
	return bool(codec.call("mei_background_idle"))


func _exercise_packed_movie(loose_movie_path: String) -> bool:
	var pack := ProjectSettings.globalize_path("user://codec-mei-pack-%d.pck" % OS.get_process_id())
	var directory := "res://__codec_media_pck_probe_%d" % OS.get_process_id()
	var virtual_path := directory.path_join("portable_mei.mei")
	var virtual_shadow := directory.path_join("shadowed.mei")
	var ordinary_directory := ProjectSettings.globalize_path(directory)
	var ordinary_shadow := ProjectSettings.globalize_path(virtual_shadow)
	if FileAccess.file_exists(pack) or FileAccess.file_exists(virtual_path) or DirAccess.dir_exists_absolute(ordinary_directory):
		return false
	if DirAccess.make_dir_absolute(ordinary_directory) != OK:
		return false
	var ordinary := FileAccess.open(ordinary_shadow, FileAccess.WRITE)
	if ordinary == null:
		DirAccess.remove_absolute(ordinary_directory)
		return false
	ordinary.store_string("distinct ordinary-file witness")
	ordinary.close()
	var source_hash := FileAccess.get_sha256(loose_movie_path)
	var ordinary_hash := FileAccess.get_sha256(ordinary_shadow)
	var writer := PCKPacker.new()
	var passed := false
	if writer.pck_start(pack) == OK:
		var packed_only := writer.add_file(virtual_path, loose_movie_path) == OK
		var packed_shadow := writer.add_file(virtual_shadow, loose_movie_path) == OK
		if writer.flush() == OK and packed_only and packed_shadow and ProjectSettings.load_resource_pack(pack, true):
			var priority_proved := ordinary_hash != source_hash and FileAccess.get_sha256(virtual_shadow) == source_hash
			if priority_proved:
				var packed_only_ok := await _check_pck_pcm(directory, "portable_mei.mei")
				var shadowed_ok := await _check_pck_pcm(directory, "shadowed.mei")
				passed = packed_only_ok and shadowed_ok
	var removed_file := DirAccess.remove_absolute(ordinary_shadow) == OK
	var removed_directory := DirAccess.remove_absolute(ordinary_directory) == OK
	var removed_pack := not FileAccess.file_exists(pack) or DirAccess.remove_absolute(pack) == OK
	return removed_file and removed_directory and removed_pack and passed


func _check_pck_pcm(directory: String, name: String) -> bool:
	var player := PackedMovieHarness.new()
	player.game_dir = directory
	root.add_child(player)
	var owner := CsxHostClassForTest.HostSprite.new(3, player.host)
	var ticket := owner.begin_background_movie_open(name, 0)
	var deadline := Time.get_ticks_msec() + 3000
	while ticket != null and not ticket.resolved and Time.get_ticks_msec() < deadline:
		player._reap_packed_mei_reads()
		player._advance_background_movie_open()
		await create_timer(0.002).timeout
	var passed: bool = FileAccess.file_exists(directory.path_join(name)) and not player._native_mei_can_open_path(directory.path_join(name)) \
		and ticket != null and owner.finish_background_movie_open(ticket) == 1 and owner.get_total_frame() == 3 \
		and player.mei_audio_player.stream == null and player._mei_stream_audio != null \
		and player.mei_movie_decoded.get("audio_data", PackedByteArray()).is_empty()
	owner.close_movie()
	player.free()
	return passed


func _exercise_short_audio_movie(loose_movie_path: String) -> bool:
	var player := PackedMovieHarness.new()
	player.game_dir = loose_movie_path.get_base_dir()
	root.add_child(player)
	var owner := CsxHostClassForTest.HostSprite.new(3, player.host)
	var request := owner.begin_background_movie_open(loose_movie_path.get_file(), 0)
	var deadline := Time.get_ticks_msec() + 2000
	while request != null and not request.resolved and Time.get_ticks_msec() < deadline:
		player._advance_background_movie_open()
		await create_timer(0.002).timeout
	var audio_duration_passed := false
	var indexes: Array[int] = []
	var audio: RefCounted
	var play: CsxHostClassForTest.MovieTransportTicket
	if request != null and owner.finish_background_movie_open(request) == 1:
		play = owner.begin_background_movie_transport(CsxHostClassForTest.MovieTransportTicket.Kind.PLAY, player.MEI_PLAY_FLAG_NO_SKIP_FRAME, -1, -1, false, 0)
		deadline = Time.get_ticks_msec() + 3000
		while play != null and not play.resolved and Time.get_ticks_msec() < deadline:
			player._reap_mei_stream()
			player._advance_mei_pcm_transport()
			await create_timer(0.002).timeout
	if play != null and play.resolved and play.status == 0:
		audio = player._mei_stream_audio
		player._cancel_mei_background(true)
		var retained: int = player._mei_stream_extra_bytes
		player._mei_stream_extra_bytes = 256 * 1024 * 1024
		if player._prepare_next_mei_group(player._new_mei_tick_budget()) != player.MEI_GROUP_DECODE_ERROR or player._mei_group_job != null:
			printerr("FAIL native reservation refusal cannot fall through to unbudgeted scalar video")
			owner.close_movie()
			player.free()
			return false
		player._mei_stream_extra_bytes = retained
		player._mei_retiring_stream = PcmForTest.new()
		player._mei_retiring_stream._retired_reader = BusyPcmRetirement.new()
		player._reap_mei_stream()
		if player._queue_mei_background() != 0 or player._mei_background_generation != 0 or player._prepare_next_mei_group(player._new_mei_tick_budget()) != player.MeiGroupDecoder.PENDING:
			printerr("FAIL video admission must wait for canceled-but-retained PCM work")
			owner.close_movie()
			player.free()
			return false
		player._finish_retiring_mei_stream()
		indexes.append(player.mei_movie_displayed_index)
		deadline = Time.get_ticks_msec() + 3000
		while player.mei_movie_active and Time.get_ticks_msec() < deadline:
			player._process_mei_movie(0.01)
			if player.mei_movie_displayed_index != indexes.back():
				indexes.append(player.mei_movie_displayed_index)
			await create_timer(0.01).timeout
		audio_duration_passed = audio != null and audio.sink.consumed_until == 8 and not player.mei_movie_active
	owner.close_movie()
	player.free()
	audio = null
	await create_timer(0.06).timeout
	return audio_duration_passed and indexes == [0, 1, 2]


func _await_worker(codec: Object, poll_method: String, generation: int) -> Dictionary:
	if generation <= 0:
		return {"status": -1, "error": "worker rejected known valid fixture"}
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		var result: Dictionary = codec.call(poll_method, generation)
		if result.get("status", -1) != 2:
			return result
		await create_timer(0.001).timeout
	codec.call("cancel_mei_background", true)
	return {"status": -1, "error": "decoder worker exceeded fixture deadline"}


func _exercise_mei_local_filter(codec: Object, sound: PackedByteArray, chunk: PackedByteArray) -> bool:
	# Both macroblocks on the authored-local P-frame specify intra (no
	# motion) prediction. The first carries a Y DC value, the second is
	# black, giving the local filter a nonflat edge to operate on. The
	# following P-frame reuses their output with zero residual.
	var width := MOVIE_WIDTH * 2
	var movie := _container("Moving Entis Image",
		_section("FileHdr", _words([0x00020100, 0, 0, 3, 120])) +
		_section("ImageInf", _image_info(width, MOVIE_HEIGHT, true)) + sound,
		_section("ImageFrm", _movie_frame(0, 0, 2)) +
		_section("DiffeFrm", _movie_frame(0x09, 0, 2, true)) +
		_section("DiffeFrm", _movie_frame(1, 1, 2)) + chunk + chunk)
	var black := _rgba(width, MOVIE_HEIGHT, 0)
	var local: Dictionary = codec.call("decode_mei_p_frame", movie, 1, black)
	var raw: Dictionary = codec.call("decode_mei_p_frame", movie, 1, black, 0x0400)
	var forced: Dictionary = codec.call("decode_mei_p_frame", movie, 1, black, 0x0800)
	var disabled: Dictionary = codec.call("decode_mei_p_frame", movie, 1, black, 0x0c00)
	for frame: Dictionary in [local, raw, forced, disabled]:
		if not frame.get("ok", false):
			printerr("FAIL generated MEI local-filter movie: ", frame.get("error", "decode failure"))
			return false
	if raw["rgba"] == black or local["rgba"] == raw["rgba"] or local["reference_rgba"] != local["rgba"]:
		printerr("FAIL authored local MEI filter must propagate the changed pixels into the reference")
		return false
	if forced["rgba"] != local["rgba"] or forced["reference_rgba"] != raw["rgba"] \
		or disabled["rgba"] != raw["rgba"] or disabled["reference_rgba"] != raw["rgba"]:
		printerr("FAIL authored local MEI filter did not respect forced/disabled precedence")
		return false
	var following: Dictionary = codec.call("decode_mei_p_frame", movie, 2, local["reference_rgba"])
	if not following.get("ok", false) or following["rgba"] != local["rgba"]:
		printerr("FAIL next P-frame must reuse the authored-local prediction reference")
		return false
	return true


func _container(title: String, header: PackedByteArray, stream: PackedByteArray) -> PackedByteArray:
	var prefix := "Entis".to_ascii_buffer() + PackedByteArray([0x1a, 0, 0, 0, 1, 0, 3, 0, 0, 0, 0]) + title.to_ascii_buffer()
	prefix.resize(64)
	return prefix + _section("Header", header) + _section("Stream", stream)


func _section(tag: String, payload: PackedByteArray) -> PackedByteArray:
	var header := (tag + " ".repeat(8 - tag.length())).to_ascii_buffer()
	header.resize(16)
	header.encode_u64(8, payload.size())
	return header + payload


func _words(words: Array[int]) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(words.size() * 4)
	for index in words.size():
		bytes.encode_u32(index * 4, words[index])
	return bytes


func _image_info(width: int, height: int, movie: bool) -> PackedByteArray:
	# ERI: lossless RunLengthGamma, Gray8, 2x2 block. MEI: 4:1:1 DCT.
	if movie:
		return _words([0x00020200, 1, 0xffffffff, 1, width, -height, 32, 0, 0x00040101,
			0, 0, 0, 0, 3, 0, 0, 0])
	return _words([0x00020100, 0x03020000, 0xffffffff, 2, width, height, 8, 0, 0,
		0, 0, 0, 0, 1, 0, 0, 0])


func _movie_frame(flags: int, mode: int, macroblocks := 1, first_dc := false) -> PackedByteArray:
	# Each 16x16 macroblock has two zero operation words and, on
	# differential frames, one motion mode and four zero motion vectors.
	# The first Huffman repeat uses branch 0. Its increased weight moves it
	# past the escape leaf, so the remaining repeats use branch 1.
	var bits := "0" + "00000001" + "0" + "1".repeat(126) + "0" + _gamma(2 * macroblocks)
	if flags & 1:
		if mode == 0:
			bits += "0" + _gamma(macroblocks)
		else:
			bits += "1" + _gamma(macroblocks) + ("0" + _gamma(mode)).repeat(macroblocks)
		bits += "0" + _gamma(4 * macroblocks)
	if first_dc:
		# Initial Y0 DC=16, then the new zero token via the escape leaf.
		bits += "00010000" + "1" + "00000000" + _gamma(384 * macroblocks - 1)
	else:
		bits += "00000000" + _gamma(384 * macroblocks)
	return PackedByteArray([0x28, flags, 1, 8]) + _bit_bytes(bits)


func _gamma(value: int) -> String:
	if value == 1:
		return "0"
	var leading_bit := 1
	while (leading_bit << 1) <= value:
		leading_bit <<= 1
	var bits := "1"
	var mask := leading_bit >> 1
	while mask != 0:
		bits += ("1" if value & mask else "0") + ("0" if mask == 1 else "1")
		mask >>= 1
	return bits


func _bit_bytes(bits: String) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize((bits.length() + 7) >> 3)
	for index in bits.length():
		if bits.unicode_at(index) == 49:
			bytes[index >> 3] |= 1 << (7 - (index & 7))
	return bytes


func _rgba(width: int, height: int, gray: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(width * height * 4)
	for index in range(0, bytes.size(), 4):
		bytes.encode_u32(index, 0xff000000 | gray * 0x00010101)
	return bytes
