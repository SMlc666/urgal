# SPDX-License-Identifier: GPL-3.0-or-later
extends "res://tests/native_mei_video_only_smoke.gd"

const PCM = preload("res://scripts/mei_pcm_playback_preview.gd")
const OPENING_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.get_sha256(args[0]) != OPENING_SHA:
		printerr("Pass the pinned read-only original opening.mei.")
		quit(2)
		return
	var player := FixturePlayer.new()
	player.game_dir = args[0].get_base_dir()
	root.add_child(player)
	var owner := Host.HostSprite.new(9, player.host)
	var opening := owner.begin_background_movie_open(args[0].get_file(), 0)
	var deadline := Time.get_ticks_msec() + 8000
	while opening != null and not opening.resolved and Time.get_ticks_msec() < deadline:
		player._advance_background_movie_open()
		await create_timer(0.002).timeout
	var play: Host.MovieTransportTicket
	if opening != null and owner.finish_background_movie_open(opening) == 1 and player._mei_stream_audio != null:
		play = owner.begin_background_movie_transport(Host.MovieTransportTicket.Kind.PLAY, 0, -1, -1, false, 0)
		deadline = Time.get_ticks_msec() + 8000
		while play != null and not play.resolved and Time.get_ticks_msec() < deadline:
			player._reap_mei_stream()
			player._advance_mei_pcm_transport()
			await create_timer(0.002).timeout
	if play == null or not play.resolved or play.status != 0 or not player.mei_movie_active:
		_check(false, "could not start the real streaming movie")
	else:
		# Status injection only: the codec and its immutable source remain valid.
		player._mei_stream_audio.phase = PCM.Phase.FAILED
		player._mei_stream_audio.fault = "test-supplied controller error"
		var started := Time.get_ticks_usec()
		player._process_mei_movie(0.0)
		var stop_usec := Time.get_ticks_usec() - started
		_check(not player.mei_movie_active and not player.host.is_movie_playing
			and player._mei_stream_audio == null and player.mei_movie_codec != null,
			"PCM failure explicitly stops its movie and leaves the opened decoder closeable")
		_check(player.mei_movie_last_decode_error == "Streaming PCM failed: test-supplied controller error",
			"PCM failure retains the original reason")
		_check(not (player.mei_audio_player.stream is AudioStreamWAV)
			and (player.mei_movie_decoded.get("audio_data", PackedByteArray()) as PackedByteArray).is_empty(),
			"PCM failure does not switch to WAV or materialize whole-track samples")
		_check(FileAccess.get_sha256(args[0]) == OPENING_SHA, "source remains unchanged")
		print(JSON.stringify({"stop_usec": stop_usec}))

	owner.close_movie()
	player._shutdown_runtime_session()
	player.queue_free()
	await process_frame
	await create_timer(0.1).timeout
	if not failed:
		print("PASS streaming PCM failure stops explicitly without a WAV fallback")
	quit(int(failed))
