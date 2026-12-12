# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const START := 1840
const END := 1900
const ORIGINAL_MEI_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"
const OFFICIAL_PCM_SHA := "0e0bc10e259ce7f2dd36385506240438b88291ea56f95681b7a9855446094c8b"
const RATE := 44100

class Harness extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		vm = CsxVMReader.new(host)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_background_seek_provider = _begin_authored_movie_seek
		host.movie_background_transport_provider = _begin_authored_movie_transport
		host.movie_requested.connect(_on_movie_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)

var last_tick := 0
var peak_tick := 0
var fail_reason := ""
var witness: Dictionary = {}
var current_audio: Object

func _initialize() -> void:
	_run.call_deferred()

func _raw_hook(player: Harness) -> void:
	var tx := player._mei_pcm_transport
	if tx == null or tx.audio == null or tx.audio == current_audio:
		return
	current_audio = tx.audio
	var initial := tx.sample_first
	var final := tx.sample_end
	if final == initial:
		return
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var clock := {"first": initial, "next": initial, "end": final, "bad": false, "hash": hash}
	witness[current_audio.get_instance_id()] = clock
	tx.audio._on_pcm = func(_generation: int, first: int, raw: PackedByteArray):
		if first != int(clock.next) or raw.size() % 4 != 0:
			clock.bad = true
		@warning_ignore("integer_division")
		clock.next = first + raw.size() / 4
		hash.update(raw)

func _tick(player: Harness, advancing: bool) -> void:
	var now := Time.get_ticks_usec()
	var delta := float(now - last_tick) / 1000000.0 if advancing and last_tick > 0 else 0.0
	last_tick = now
	player._run_runtime_frame(delta, now)
	peak_tick = maxi(peak_tick, Time.get_ticks_usec() - now)
	_raw_hook(player)
	if player.mei_audio_player.stream is AudioStreamWAV or not player.mei_movie_decoded.get("audio_data", PackedByteArray()).is_empty():
		fail_reason = "streaming control materialized a full track or installed WAV"

func _member(vm: VM, owner: Host.HostSprite, name: String, args: Array) -> void:
	var method := name.to_utf16_buffer()
	var image := PackedByteArray([8, 2])
	image.resize(10)
	image.encode_s32(2, args.size() + 1)
	@warning_ignore("integer_division")
	image.encode_s32(6, method.size() / 2)
	image.append_array(method)
	image.append_array(PackedByteArray([9, 0]))
	vm.functions["Retire"] = image.size()
	image.append_array(PackedByteArray([9, 1]))
	vm.image = image
	vm.ip = 0
	vm.eval_stack = [owner]
	vm.eval_stack.append_array(args)
	vm.is_halted = false

func _pending(vm: VM) -> RefCounted:
	if vm._pending_movie_open != null:
		return vm._pending_movie_open
	if vm._pending_movie_seek != null:
		return vm._pending_movie_seek
	return vm._pending_movie_transport

func _command(player: Harness, owner: Host.HostSprite, name: String, args: Array, expected := 0) -> Dictionary:
	_member(player.vm, owner, name, args)
	var start := Time.get_ticks_usec()
	peak_tick = 0
	if not player.vm.step():
		return {}
	var dispatch := Time.get_ticks_usec() - start
	var ticket := _pending(player.vm)
	var pending_ip := player.vm.ip
	var held_picture := player.mei_movie_displayed_index
	if ticket == null or not player.vm.eval_stack.is_empty() or not player.vm.cooperative_yield_requested:
		return {}
	while not ticket.resolved and Time.get_ticks_usec() - start < 8_000_000:
		_tick(player, false)
		if not ticket.resolved and (not player.vm.step() or player.vm.ip != pending_ip or not player.vm.eval_stack.is_empty() or player.mei_movie_displayed_index != held_picture):
			return {}
		await process_frame
	if not ticket.resolved or not player.vm.step() or not player.vm.is_halted or player.vm.last_return_value != expected:
		return {}
	return {"dispatch_us": dispatch, "main_frame_peak_us": peak_tick, "async_completion_us": Time.get_ticks_usec() - start}

func _compare(audio: Object, oracle: FileAccess) -> bool:
	if audio == null or not witness.has(audio.get_instance_id()):
		return false
	var clock: Dictionary = witness[audio.get_instance_id()]
	if clock.bad or clock.next != clock.end or audio.sink.consumed_until != clock.end or audio.sink.underruns != 0:
		return false
	oracle.seek(int(clock.first) * 4)
	var bytes := oracle.get_buffer((int(clock.end) - int(clock.first)) * 4)
	var expected := HashingContext.new()
	expected.start(HashingContext.HASH_SHA256)
	expected.update(bytes)
	return (clock.hash as HashingContext).finish() == expected.finish()

func _fail(player: Harness, reason: String) -> void:
	printerr(reason + ": " + fail_reason)
	player._shutdown_runtime_session()
	player.queue_free()
	quit(1)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or FileAccess.get_sha256(args[0]) != ORIGINAL_MEI_SHA or FileAccess.get_sha256(args[1]) != OFFICIAL_PCM_SHA:
		printerr("Pass exact read-only real Opening MEI and independent SDK PCM")
		quit(2)
		return
	var player := Harness.new()
	player.game_dir = args[0].get_base_dir()
	root.add_child(player)
	var owner := Host.HostSprite.new(19, player.host)
	var oracle := FileAccess.open(args[1], FileAccess.READ)
	if int(AudioServer.get_mix_rate()) != RATE:
		_fail(player, "set engine bus mix to fixture's exact 44100 Hz")
		return
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 5.0
	AudioServer.add_bus()
	var capture_bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(capture_bus, "ExactOpeningLoopCapture")
	AudioServer.add_bus_effect(capture_bus, capture)
	player.mei_audio_player.bus = "ExactOpeningLoopCapture"
	var report := {}
	report.open = await _command(player, owner, "OpenMovie", [args[0].get_file()])
	if report.open.is_empty() or player._mei_stream_audio == null:
		_fail(player, "real streaming OpenMovie did not prime")
		return
	# PlayMovie sees ordinary LOOP+NoSkip, initially from declared origin.
	report.play = await _command(player, owner, "PlayMovie", [player.MEI_PLAY_FLAG_LOOP | player.MEI_PLAY_FLAG_NO_SKIP_FRAME | player.MEI_PLAY_FLAG_NO_LOOP_FILTER])
	if report.play.is_empty() or not player.mei_movie_loop or not player.mei_movie_no_skip_frame:
		_fail(player, "authored PlayMovie LOOP or NoSkip did not commit")
		return
	report.range = await _command(player, owner, "SetRewindingPortion", [START, END, 1])
	report.late_seek = await _command(player, owner, "SeekFrame", [START])
	if report.range.is_empty() or report.late_seek.is_empty() or player.mei_movie_displayed_index != START or player.mei_movie_loop_end_frame != END:
		_fail(player, "live range+late authored seek did not land together")
		return
	var source := player._mei_stream_audio
	var sink = source.sink
	var stream_identity := player.mei_audio_player.stream
	var playback_identity := player.mei_audio_player.get_stream_playback()
	var first: int = sink.first_sample
	var count: int = sink.end_exclusive - first
	capture.clear_buffer()
	var discarded_before := capture.get_discarded_frames()
	var recorded := PackedVector2Array()
	var previous := START
	var wraps := 0
	var deadline := Time.get_ticks_usec() + 12_000_000
	peak_tick = 0
	while Time.get_ticks_usec() < deadline and not (wraps >= 2 and sink.transport_consumed >= count * 2 + 8192):
		_tick(player, true)
		var available := capture.get_frames_available()
		if available > 0:
			recorded.append_array(capture.get_buffer(available))
		if player.mei_audio_player.stream != stream_identity or player.mei_audio_player.get_stream_playback() != playback_identity or player.mei_pcm_loop_buffered_restarts != 0 or sink.underruns != 0:
			_fail(player, "actual Opening did not retain one device generator across the complete loop")
			return
		var displayed := player.mei_movie_displayed_index
		if displayed >= END or displayed > previous + 1 or (displayed < previous and (not (previous == END - 1 and displayed == START))):
			_fail(player, "NoSkip dropped/repeated an old picture or showed the exclusive end")
			return
		if displayed == START and previous == END - 1:
			wraps += 1
		previous = displayed
		await process_frame
	if wraps < 2 or sink.audible_loop_index < 2 or player.mei_pcm_loop_splices < 2 or player.mei_pcm_loop_checkpoint_reuses < 2 or capture.get_discarded_frames() != discarded_before:
		_fail(player, "expected one qualified contiguous mixer splice and a complete capture")
		return
	oracle.seek(first * 4)
	var golden := oracle.get_buffer(count * 4)
	var align := 8192
	var at := _capture_alignment(recorded, golden, align)
	var compared := count * 2 + 4096 - align
	if at < 0 or recorded.size() - at < compared:
		_fail(player, "could not associate actual mixer samples with independently decoded authored waveform")
		return
	for i in range(compared):
		var expected := _oracle_vector(golden, (align + i) % count)
		if recorded[at + i].distance_squared_to(expected) > 1.0e-10:
			_fail(player, "exact Opening mixer PCM differs at transport offset %d" % (align + i))
			return
	report.loop_main_frame_peak_us = peak_tick
	report.actual_mixed_samples_compared = compared
	report.actual_loop_seams = 2
	report.input_sha_unchanged = FileAccess.get_sha256(args[0]) == ORIGINAL_MEI_SHA
	report.same_generator_playback = true
	report.buffered_restarts = player.mei_pcm_loop_buffered_restarts
	report.mixer_underruns = sink.underruns
	report.picture_checkpoint_reuses = player.mei_pcm_loop_checkpoint_reuses
	stream_identity = null
	playback_identity = null
	owner.close_movie()
	player._shutdown_runtime_session()
	player.queue_free()
	AudioServer.remove_bus(capture_bus)
	capture = null
	source = null
	sink = null
	await create_timer(0.12).timeout
	if not report.input_sha_unchanged:
		quit(1)
		return
	print(JSON.stringify(report))
	quit()

func _oracle_vector(raw: PackedByteArray, frame: int) -> Vector2:
	return Vector2(float(raw.decode_s16(frame * 4)), float(raw.decode_s16(frame * 4 + 2))) / 32768.0


func _capture_alignment(mixed: PackedVector2Array, source: PackedByteArray, frame: int) -> int:
	var marker := _oracle_vector(source, frame)
	for i in range(mixed.size() - 32):
		if mixed[i].distance_squared_to(marker) > 1.0e-10:
			continue
		var aligned := true
		for n in range(1, 32):
			if mixed[i + n].distance_squared_to(_oracle_vector(source, frame + n)) > 1.0e-10:
				aligned = false
				break
		if aligned:
			return i
	return -1
