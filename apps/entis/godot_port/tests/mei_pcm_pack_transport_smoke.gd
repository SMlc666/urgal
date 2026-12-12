extends SceneTree

const Sink = preload("res://scripts/mei_pcm_generator.gd")
const TAIL := 37


func _initialize() -> void:
	_run.call_deferred()


func _packet(start: int, count: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(count * 4)
	for i in range(count):
		var left := ((start + i) * 197) % 65536 - 32768
		pcm.encode_s16(i * 4, left)
		pcm.encode_s16(i * 4 + 2, -1 - left)
	return pcm


func _run() -> void:
	var player := AudioStreamPlayer.new()
	root.add_child(player)
	var sink := Sink.new()
	var ok := await _exercise(player, sink)
	sink.close()
	ok = ok and player.stream == null
	player.queue_free()
	await create_timer(0.1).timeout
	if ok:
		print("PASS PCM transport: high-water backpressure and exact partial tail")
	else:
		printerr("FAIL PCM transport ABI, capacity, or final sample cursor")
	quit(0 if ok else 1)


func _exercise(player: AudioStreamPlayer, sink: Sink) -> bool:
	if not ClassDB.class_exists("YzkMeiPcmReader"):
		return false
	var reader: Object = ClassDB.instantiate("YzkMeiPcmReader")
	var native_pack := Callable(reader, "pack_pcm16_stereo")
	var legacy := OS.get_cmdline_user_args().has("--legacy-pack")
	if native_pack.is_valid() == legacy or not sink.configure(player, 1, 44100, 2, 0, 1):
		return false
	var capacity := sink._capacity
	var ceiling := sink._watermarks.high
	if not sink.configure(player, 2, 44100, 2, 0, ceiling + TAIL) or sink._capacity != capacity:
		return false
	var telemetry := {"calls": 0, "frames": 0}
	var pack := native_pack
	if native_pack.is_valid():
		pack = func(pcm: PackedByteArray, channels: int) -> PackedVector2Array:
			var result: PackedVector2Array = native_pack.call(pcm, channels)
			telemetry.calls += 1
			telemetry.frames = result.size()
			return result
	var until := 0
	while until < ceiling:
		var count := mini(Sink.MAX_TRANSFER_FRAMES, ceiling - until)
		if sink.submit_s16le(2, until, _packet(until, count), pack) != Sink.Submit.ACCEPTED:
			return false
		until += count
	var before := int(telemetry.calls)
	var final_pcm := _packet(ceiling, TAIL)
	if sink.submit_s16le(2, ceiling, final_pcm, pack) != Sink.Submit.BACK_PRESSURE \
			or sink.submitted_until != ceiling or telemetry.calls != before:
		return false
	if not sink.start_or_resume():
		return false
	var deadline := Time.get_ticks_usec() + 2_000_000
	var status := Sink.Submit.BACK_PRESSURE
	while status == Sink.Submit.BACK_PRESSURE and Time.get_ticks_usec() < deadline:
		await process_frame
		sink.update()
		status = sink.submit_s16le(2, ceiling, final_pcm, pack)
	if status != Sink.Submit.ACCEPTED \
			or sink.submitted_until != ceiling + TAIL:
		return false
	if not legacy and (int(telemetry.calls) != before + 1 or int(telemetry.frames) != TAIL):
		return false
	deadline = Time.get_ticks_usec() + 3_000_000
	while sink.state != Sink.State.ENDED and Time.get_ticks_usec() < deadline:
		sink.update()
		await process_frame
	return sink.state == Sink.State.ENDED and sink.consumed_until == ceiling + TAIL and sink.underruns == 0
