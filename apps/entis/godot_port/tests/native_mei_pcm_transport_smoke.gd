# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const START := 1840
const END := 1890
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

func _compare(audio: Object, sink: RefCounted, oracle: FileAccess) -> bool:
	if audio == null or not witness.has(audio.get_instance_id()):
		return false
	var clock: Dictionary = witness[audio.get_instance_id()]
	if clock.bad or clock.next != clock.end or sink.transport_consumed < clock.end - clock.first or sink.underruns != 0:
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
	var before = player._mei_stream_audio
	var sink: RefCounted = before.sink
	var live_mixer: AudioStreamPlayback = player.mei_audio_player.get_stream_playback()
	var tick_at_boundary := false
	var prior_transport := 0
	var deadline := Time.get_ticks_usec() + 8_000_000
	var previous := START
	peak_tick = 0
	while player.mei_pcm_loop_splices < 2 and Time.get_ticks_usec() < deadline:
		_tick(player, true)
		tick_at_boundary = tick_at_boundary or (player._mei_pcm_loop_splice != null)
		if sink.transport_consumed < prior_transport or sink.underruns != 0 or not player.mei_audio_player.playing or player.mei_audio_player.get_stream_playback() != live_mixer:
			var job = player._mei_pcm_loop_splice
			var audio = player._mei_stream_audio
			print(JSON.stringify({"display": player.mei_movie_displayed_index, "frame_count": player.mei_movie_frames.size(),
				"host_loop": player.mei_movie_loop, "is_active": player.mei_movie_active, "played": player.mei_audio_player.playing,
				"consumed": sink.transport_consumed, "authored_cursor": sink.consumed_until, "endpoint": sink.end_exclusive,
				"underruns": sink.underruns, "sink_state": sink.state, "splice_count": player.mei_pcm_loop_splices,
				"restarts": player.mei_pcm_loop_buffered_restarts, "audio_phase": audio.phase if audio else -1,
				"job": job != null, "lease": player._mei_stream_extra_bytes, "raw": job.raw_bytes if job else -1,
				"video_job": job.video_started if job else false, "incoming": job.next_audio.phase if job and job.next_audio else -1,
				"last_video_queued": player.mei_movie_queue.back().get("index", -1) if not player.mei_movie_queue.is_empty() else -1}))
			live_mixer = null
			_fail(player, "actual Opening replaced the live mixer or interrupted its continuous clock")
			return
		prior_transport = sink.transport_consumed
		var displayed := player.mei_movie_displayed_index
		if displayed > previous + 1 or displayed >= END:
			_fail(player, "NoSkip jumped or presented exclusive loop boundary")
			return
		previous = displayed
		await process_frame
	report.loop_callback_peak_us = peak_tick
	report.stable_loop_splices = player.mei_pcm_loop_splices
	report.buffered_restarts = player.mei_pcm_loop_buffered_restarts
	report.loop_underruns = sink.underruns
	if not tick_at_boundary or player.mei_pcm_loop_splices != 2 or player.mei_pcm_loop_buffered_restarts != 0 \
			or player._mei_stream_audio == before or player._mei_stream_audio.sink != sink \
			or player.mei_movie_displayed_index != START or not _compare(before, sink, oracle):
		print(JSON.stringify(report))
		_fail(player, "bounded exact port PCM neither drained nor repeated at the authored loop boundary")
		return
	# Let restarted source publish more than its first picture, then exercise
	# StopMovie→PlayMovie from the actual stopped authored frame.
	deadline = Time.get_ticks_usec() + 1_500_000
	while player.mei_movie_displayed_index <= START and Time.get_ticks_usec() < deadline:
		_tick(player, true)
		await process_frame
	var stopped_at := player.mei_movie_displayed_index
	if stopped_at <= START:
		_fail(player, "loop never progressed after its exact rewind")
		return
	owner.stop_movie()
	if player.mei_movie_active or player._mei_stream_audio != null:
		_fail(player, "StopMovie left active generator ownership")
		return
	report.replay = await _command(player, owner, "PlayMovie", [player.MEI_PLAY_FLAG_LOOP | player.MEI_PLAY_FLAG_NO_SKIP_FRAME | player.MEI_PLAY_FLAG_NO_LOOP_FILTER])
	if report.replay.is_empty() or player.mei_movie_displayed_index != stopped_at or player._mei_stream_audio == null or not fail_reason.is_empty():
		_fail(player, "stopped-stream replay lost nonzero position or installed WAV")
		return
	report.replay_frame = stopped_at
	report.input_sha_unchanged = FileAccess.get_sha256(args[0]) == ORIGINAL_MEI_SHA
	owner.close_movie()
	player._shutdown_runtime_session()
	player.queue_free()
	live_mixer = null
	await create_timer(0.10).timeout
	if not report.input_sha_unchanged:
		quit(1)
		return
	print(JSON.stringify(report))
	quit()
