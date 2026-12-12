extends SceneTree

const PlayerScript = preload("res://scripts/adv_player.gd")


class RecordingPlayer extends PlayerScript:
	var presented: Array[int] = []
	var forced_audio_target := -1

	func _show_mei_frame(_rgba: PackedByteArray, _width: int, _height: int, frame_index: int) -> void:
		mei_movie_displayed_index = frame_index
		presented.append(frame_index)

	func _has_mei_audio_clock() -> bool:
		return forced_audio_target >= 0

	func _mei_audio_target_frame() -> int:
		return forced_audio_target


class RecordingCodec extends RefCounted:
	var calls: Array[int] = []
	var invalid_reference := false
	var native_delay_usec := 0
	var fail_index := -1

	func decode_mei_i_frame(_bytes: PackedByteArray, index: int, flags: int) -> Dictionary:
		invalid_reference = invalid_reference or flags != 0x400
		return _record(index)

	func decode_mei_p_frame(_bytes: PackedByteArray, index: int, reference: PackedByteArray, flags: int) -> Dictionary:
		invalid_reference = invalid_reference or reference != _pixels((0 if index == 10 else index - 1) + 100) or flags != 0x400
		return _record(index)

	func decode_mei_b_frame(_bytes: PackedByteArray, index: int, previous: PackedByteArray, following: PackedByteArray, flags: int) -> Dictionary:
		invalid_reference = invalid_reference or previous != _pixels(100) or following != _pixels(110) or flags != 0x400
		return _record(index)

	func _record(index: int) -> Dictionary:
		if native_delay_usec > 0:
			OS.delay_usec(native_delay_usec)
		calls.append(index)
		if index == fail_index:
			return {"ok": false, "error": "injected decoder error"}
		return {"ok": true, "width": 1, "height": 1, "rgba": _pixels(index), "reference_rgba": _pixels(index + 100)}

	func _pixels(value: int) -> PackedByteArray:
		return PackedByteArray([value, 0, 0, 255])


var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_check_delta_debt()
	_check_deadline()
	_check_no_skip()
	_check_audio_debt()
	_check_budgeted_rewind()
	_check_seek_and_corrupt_group()
	if failures.is_empty():
		print("PASS MEI catch-up work budgets, retained debt, reference order and seek/reset")
		quit(0)
	else:
		for failure in failures:
			printerr("FAIL ", failure)
		quit(1)


func _new_player(codec: RecordingCodec) -> RecordingPlayer:
	var player := RecordingPlayer.new()
	player.mei_movie_active = true
	player.mei_movie_open_path = "synthetic.mei"
	player.mei_movie_audio_clock_enabled = false
	player.mei_movie_codec = codec
	player.mei_movie_width = 1
	player.mei_movie_height = 1
	player.mei_movie_decode_flags = 0x400
	player.mei_movie_frame_duration = 0.05
	player.mei_movie_displayed_index = 0
	player.mei_movie_anchor_index = 0
	player.mei_movie_anchor_rgba = PackedByteArray([100, 0, 0, 255])
	player.mei_movie_frames = [{"picture_type": "I"}]
	for index: int in range(1, 32):
		player.mei_movie_frames.append({"picture_type": "B" if index < 10 else "P"})
	player.mei_movie_loop_end_frame = player.mei_movie_frames.size()
	return player


func _check_delta_debt() -> void:
	var codec := RecordingCodec.new()
	var player := _new_player(codec)
	player._process_mei_movie(0.05 * 17.125)
	_check(codec.calls.size() <= 3, "the first overdue delta tick exceeded three decoder calls")
	_check(player.mei_movie_displayed_index == 0, "partial GOP was published before all references and B-frames were valid")
	for tick: int in range(32):
		var before := codec.calls.size()
		player._process_mei_movie(0.0)
		_check(codec.calls.size() - before <= 3, "retained-debt tick exceeded the decoder-call cap")
		if player.mei_movie_displayed_index == 17:
			break
	_check(player.mei_movie_displayed_index == 17 and player.mei_movie_active, "overdue delta debt did not drain to frame 17")
	_check(codec.calls == [10, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16, 17] and not codec.invalid_reference, "resume decoded out of order or regenerated a reference")
	_check(player.mei_movie_elapsed > 0.0 and player.mei_movie_elapsed < player.mei_movie_frame_duration, "delta debt did not retain precisely the fractional remainder")
	player.free()


func _check_deadline() -> void:
	var codec := RecordingCodec.new()
	codec.native_delay_usec = 12000
	var player := _new_player(codec)
	player._process_mei_movie(0.08)
	_check(codec.calls == [10], "a slow nonpreemptible decode must not start another unit after the elapsed-time budget")
	_check(player.mei_movie_displayed_index == 0, "slow partial GOP became visible")
	player.free()


func _check_no_skip() -> void:
	var codec := RecordingCodec.new()
	var player := _new_player(codec)
	player.mei_movie_no_skip_frame = true
	player._process_mei_movie(0.05 * 12.25)
	for tick: int in range(32):
		player._process_mei_movie(0.0)
		if player.mei_movie_displayed_index == 12:
			break
	_check(player.presented == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12], "no-skip playback did not present each overdue frame exactly once")
	_check(not codec.invalid_reference, "no-skip decoding changed references or flags")
	player.free()


func _check_audio_debt() -> void:
	var codec := RecordingCodec.new()
	var player := _new_player(codec)
	player.forced_audio_target = 14
	player._process_mei_movie(0.0)
	_check(codec.calls.size() > 0 and codec.calls.size() <= 3, "audio-driven overdue ticks must use the same decoder-call budget")
	for tick: int in range(32):
		player._process_mei_movie(0.0)
		if player.mei_movie_displayed_index == 14:
			break
	_check(player.mei_movie_displayed_index == 14 and not codec.invalid_reference, "audio target was lost while the GOP was pending")
	player.free()


func _check_budgeted_rewind() -> void:
	var codec := RecordingCodec.new()
	var player := _new_player(codec)
	player.mei_movie_loop = true
	player.mei_movie_loop_start_frame = 5
	player.mei_movie_loop_end_frame = 12
	player.mei_movie_displayed_index = 11
	player.mei_movie_anchor_index = 11
	player.mei_movie_anchor_rgba = PackedByteArray([111, 0, 0, 255])
	player._process_mei_movie(0.05 * 4.25)
	_check(codec.calls.size() <= 3 and player.presented.is_empty(), "automatic rewind consumed an unbounded batch or showed the exclusive end frame")
	for tick: int in range(24):
		var before := codec.calls.size()
		player._process_mei_movie(0.0)
		_check(codec.calls.size() - before <= 3, "automatic rewind did not share the per-tick decoder-call budget")
		if player.mei_movie_displayed_index == 5:
			break
	_check(player.presented == [5] and player.mei_movie_active and not codec.invalid_reference, "rewind failed to resume from the requested B frame")
	_check(is_zero_approx(player.mei_movie_elapsed), "rewind did not discard previous timeline debt")
	player._process_mei_movie(0.0)
	_check(player.presented == [5], "overdue ticks advanced playback immediately after rewind")
	player._process_mei_movie(0.051)
	_check(player.presented == [5, 6], "rewind failed to preserve queued frames after its target")
	player.free()


func _check_seek_and_corrupt_group() -> void:
	var codec := RecordingCodec.new()
	var player := _new_player(codec)
	player._process_mei_movie(0.05 * 17.0)
	_check(player._on_movie_seek_requested(4) and player.mei_movie_displayed_index == 4, "explicit seek did not replace an in-flight GOP")
	player._process_mei_movie(0.0)
	_check(player.mei_movie_displayed_index == 4, "overdue debt from before seek crossed the new timeline")
	player._process_mei_movie(0.05 * 2.1)
	_check(player.mei_movie_displayed_index == 6 and not codec.invalid_reference, "seek did not preserve the remainder of its decoded GOP")
	player.free()

	codec = RecordingCodec.new()
	codec.fail_index = 6
	player = _new_player(codec)
	player.mei_movie_loop = true
	player._process_mei_movie(1.0)
	for tick: int in range(16):
		player._process_mei_movie(0.0)
		if not player.mei_movie_active:
			break
	_check(not player.mei_movie_active and player.presented.is_empty() and player.mei_movie_queue.is_empty(), "corrupt pending B-frame published partial output or restarted a damaged loop")
	player.free()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
