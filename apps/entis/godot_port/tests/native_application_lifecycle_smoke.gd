# SPDX-License-Identifier: GPL-3.0-or-later
extends "res://tests/smoke_test_base.gd"

const Adv = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const Lifecycle = preload("res://scripts/native_application_lifecycle.gd")
const Pcm = preload("res://scripts/mei_pcm_playback_preview.gd")


class PlaybackProbe extends Adv:
	var played_delta := 0.0
	var runtime_ticks := 0

	func _ready() -> void:
		set_process(false)
		_setup_audio()
		_build_mei_player()

	func _run_runtime_frame(delta: float, now_usec: int, work_usec: int) -> void:
		played_delta = delta
		runtime_ticks += 1
		super._run_runtime_frame(delta, now_usec, work_usec)


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var lifecycle := Lifecycle.new()
	expect(lifecycle.suspend(500_000, []) and not lifecycle.suspend(600_000, []),
		"Duplicate suspend must not move the last foreground instant")
	expect(lifecycle.foreground_usec(1_000_000) == 500_000,
		"Logical timer is independent of elapsed time while backgrounded")
	expect(lifecycle.resume(5_500_000) and not lifecycle.resume(5_600_000),
		"Duplicate resume must not recredit paused time")
	expect(lifecycle.foreground_usec(5_504_000) == 504_000
		and is_equal_approx(lifecycle.frame_delta(3.0, 5_504_000), 0.004)
		and is_equal_approx(lifecycle.frame_delta(0.05, 5_554_000), 0.05),
		"Only the first post-resume delta is clipped to foreground time")

	var player := PlaybackProbe.new()
	root.add_child(player)
	var host := Host.new()
	host.runtime_monotonic_provider = player._foreground_usec
	player.host = host
	player.vm = VM.new(host)
	var mono := AudioStreamWAV.new()
	mono.format = AudioStreamWAV.FORMAT_16_BITS
	mono.mix_rate = 44100
	var pcm_bytes := PackedByteArray()
	pcm_bytes.resize(mono.mix_rate * 2 * 4)
	mono.data = pcm_bytes
	player.bgm_player.stream = mono
	var right_bgm := player.audio_right_players["bgm"] as AudioStreamPlayer
	host.bgm_player = player.bgm_player
	host.voice_player = player.voice_player
	host.se_player = player.se_player
	host.audio_right_players = player.audio_right_players
	right_bgm.stream = mono
	player.voice_player.stream = mono
	player.se_player.stream = mono
	player.bgm_player.play(1.0)
	right_bgm.play(1.0)
	player.voice_player.play(0.6)
	player.se_player.play(0.25)
	await create_timer(0.10).timeout
	expect(player.bgm_player.get_playback_position() >= 1.0, "Mixer must begin ordinary BGM")
	player.voice_player.stream_paused = true
	var bgm_playback := player.bgm_player.get_stream_playback()
	var right_playback := right_bgm.get_stream_playback()
	var old_se := player.se_player.get_stream_playback()

	# The exact PCM path uses a real AudioStreamGenerator ring and consumed
	# sample clock. Its detached decoder is replaced here by bounded PCM.
	var transport := Pcm.new()
	var rate := int(AudioServer.get_mix_rate())
	transport.rate = rate
	var sink := transport.sink
	expect(sink.configure(player.mei_audio_player, 1, rate, 2, 500, 100_000), "Fixture configures a PCM interval")
	var packet := PackedByteArray()
	packet.resize(2048 * 4)
	while not sink._ready_to_run():
		if sink.submit_s16le(1, sink.submitted_until, packet) != Pcm.Sink.Submit.ACCEPTED:
			expect(false, "Fixture primes PCM ring")
			sink.close()
			player.free()
			return
	transport.phase = Pcm.Phase.BUFFERING
	expect(transport.commit_prepared(), "Fixture commits prepared PCM")
	player._mei_stream_audio = transport
	var pcm_playback := sink._playback
	expect(player._bind_mei_pcm_clock(), "Video clock binds to exact mixer token")
	player.mei_movie_active = true
	player.mei_movie_open_path = "synthetic://pcm-resume"
	player.mei_movie_frames.resize(240)
	player.mei_movie_loop_end_frame = 240
	player.mei_movie_decoded = {"frame_count": 240, "duration_ms": 10_000}
	var pixels := PackedByteArray([30, 70, 90, 255])
	player._show_mei_frame(pixels, 1, 1, 0)
	for index in range(1, 6):
		player.mei_movie_queue.append({"rgba": pixels, "width": 1, "height": 1, "index": index})
	player.vm.cooperative_sleep_deadline_usec = player._foreground_usec() + 90_000
	player._mei_open_busy_since = player._foreground_usec()
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	expect(player.bgm_player.stream_paused and right_bgm.stream_paused and player.voice_player.stream_paused,
		"Foreground suspension pauses both lanes without overriding an authored pause")
	expect(player.mei_audio_player.stream_paused and sink.state == Pcm.Sink.State.PAUSED,
		"Backgrounding pauses the exact committed PCM generator")
	# Change an unrelated playback while the application owns the old one.
	# Its new pause belongs elsewhere and must not be released on resume.
	player.se_player.stop()
	player.se_player.play(1.2)
	player.se_player.stream_paused = true
	expect(player.se_player.get_stream_playback() != old_se, "Replacement changes playback token")
	var paused_sample := player._mei_stream_clock.source_cursor
	var paused_consumed := sink.consumed_until
	var paused_clock := host.runtime_monotonic_usec()
	var retained_texture := player.mei_movie_texture
	await create_timer(0.30).timeout
	var paused_bgm_pos := player.bgm_player.get_playback_position()
	var paused_pcm_queued := sink.buffered_frames()
	await create_timer(0.12).timeout
	player.run_runtime_frame(3.0, Time.get_ticks_usec())
	expect(player.runtime_ticks == 0 and host.runtime_monotonic_usec() == paused_clock
		and player._mei_stream_clock.source_cursor == paused_sample and sink.buffered_frames() == paused_pcm_queued,
		"Neither script, movie nor mixer consumes background time")
	expect(is_equal_approx(player.bgm_player.get_playback_position(), paused_bgm_pos),
		"Paused BGM playback retains its cursor")
	expect(player.mei_movie_displayed_index == 0 and player.mei_movie_texture == retained_texture, "Last visible picture stays intact")
	expect(player.vm.refresh_cooperative_sleep()
		and not player._mei_open_busy_expired(player._foreground_usec(), 90_000),
		"Authored sleep and media admission timeouts keep remaining foreground time")
	# A mixer callback between play() and pause can leave the retained ring
	# below its adaptive resume watermark. This fixture has no decoder to
	# refill it. Supply only the missing contiguous PCM after proving the
	# background interval consumed nothing, before expecting instant resume.
	while not sink._ready_to_run():
		if sink.submit_s16le(1, sink.submitted_until, packet) != Pcm.Sink.Submit.ACCEPTED:
			expect(false, "Fixture can replenish the retained PCM ring")
			player.free()
			return
	expect(sink._playback == pcm_playback and player.mei_audio_player.stream_paused
		and sink.consumed_until == paused_consumed and player._mei_stream_clock.source_cursor == paused_sample,
		"Replenishing queued PCM never replaces the paused playback or advances its clock")
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	expect(not player.bgm_player.stream_paused and not right_bgm.stream_paused
		and player.bgm_player.get_stream_playback() == bgm_playback and right_bgm.get_stream_playback() == right_playback,
		"Foreground resumes the same BGM and right-channel objects without replay")
	expect(player.voice_player.stream_paused and player.se_player.stream_paused,
		"Resume cannot unpause an authored or replaced stream")
	player.run_runtime_frame(3.0, Time.get_ticks_usec())
	expect(player.runtime_ticks == 1 and player.played_delta < 0.09 and player.vm.refresh_cooperative_sleep(),
		"The first real frame receives only elapsed foreground time")
	expect(player.mei_audio_player.get_stream_playback() == pcm_playback and not player.mei_audio_player.stream_paused,
		"The resumed MEI uses the same production PCM ring, never a replacement stream")
	var deadline := Time.get_ticks_usec() + 1_000_000
	while (player._mei_stream_clock.source_cursor <= paused_sample or player.mei_movie_displayed_index == 0) and Time.get_ticks_usec() < deadline:
		sink.update()
		player.run_runtime_frame(0.0, Time.get_ticks_usec())
		await process_frame
	expect(player._mei_stream_clock.source_cursor > paused_sample
		and player._mei_stream_clock.source_cursor == sink.consumed_until
		and player.mei_movie_displayed_index > 0 and player.mei_movie_displayed_index < 5,
		"After resume picture timing returns to actual consumption, not the inactive wall clock")
	expect(player.bgm_player.get_playback_position() >= paused_bgm_pos and player.mei_movie_texture == retained_texture,
		"Playback did not restart or allocate a replacement texture")

	# Guard a separately authored paused PCM transaction. The app must not
	# revoke its pause; cancel/commit of that transaction owns the release.
	var job := Adv.MeiPcmTransport.new()
	job.owner = host.movie_owner_instance_id
	job.path = player.mei_movie_open_path
	job.old_audio = transport
	player._mei_pcm_transport = job
	transport.pause_application()
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	expect(player.mei_audio_player.stream_paused and transport._suspended, "An existing PCM transaction retains exclusive pause ownership")
	player._cancel_mei_pcm_transport(true)
	expect(not transport._suspended, "Cancel restores only the owning transaction")

	# Silent MEI also consumes only the first post-resume foreground delta.
	player._stop_mei_movie()
	player.mei_movie_active = true
	player.mei_movie_elapsed = 0.0
	player.mei_movie_frame_duration = 1.0
	player.mei_movie_loop_end_frame = 10
	player._show_mei_frame(pixels, 1, 1, 0)
	for index in range(1, 3):
		player.mei_movie_queue.append({"rgba": pixels, "width": 1, "height": 1, "index": index})
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	player.run_runtime_frame(8.0, Time.get_ticks_usec())
	expect(player.mei_movie_displayed_index == 0, "Silent source must not jump on resumption")
	player.run_runtime_frame(1.0, Time.get_ticks_usec())
	expect(player.mei_movie_displayed_index == 1, "Silent picture advances when foreground elapsed time reaches its frame interval")
	player._shutdown_runtime_session()
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	expect(not player.bgm_player.playing and not player.mei_audio_player.playing, "Resume after teardown cannot restart either audio path")
	player.free()
	mono = null
	bgm_playback = null
	right_playback = null
	old_se = null
	pcm_playback = null
	await create_timer(0.15).timeout # Give the real mixer time to retire all playbacks.
	finish_success("PASS native application audio/video continuity and foreground clock")
