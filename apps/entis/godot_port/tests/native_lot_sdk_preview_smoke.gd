# SPDX-License-Identifier: GPL-3.0-or-later
extends "res://tests/native_mei_video_only_smoke.gd"

const WITNESSES := "res://tests/codec_golden/"
const COMPLETE_GRID_WITNESS := "reference_sdk_lot_complete_grid_v1.json"
const FILTERS := [0, 1024, 2048, 3072]


func _find_case(sha: String) -> Dictionary:
	for manifest in ["reference_sdk_formats_v1.json", "reference_sdk_lot_geometry_v1.json",
			"reference_sdk_lot_soundtrack_v1.json", "reference_sdk_lot_expanded_rgb_v1.json",
			"reference_sdk_lot_expanded_rgba_v1.json", COMPLETE_GRID_WITNESS,
			"reference_sdk_lot_wide_v1.json"]:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESSES + manifest))
		if not parsed is Dictionary:
			continue
		for row in parsed.get("cases", [parsed]):
			if row.get("sha256") == sha and Array(row.get("info", [])).size() > 3 \
					and int(row["info"][1]) == 5:
				return row
	return {}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("Pass one or more read-only, independently generated SDK LOT .mei fixtures.")
		quit(2)
		return
	if args.size() == 2 and args[0] == "--packed":
		var suffix := str(Time.get_ticks_usec())
		var mounted := "res://temporary_mei_playback_" + suffix + "/official-lot.mei"
		var pack := PCKPacker.new()
		var archive := "user://temporary_mei_playback_" + suffix + ".pck"
		if pack.pck_start(ProjectSettings.globalize_path(archive)) != OK \
				or pack.add_file(mounted, args[1]) != OK or pack.flush() != OK \
				or not ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(archive), true) \
				or FileAccess.get_sha256(mounted) != FileAccess.get_sha256(args[1]):
			printerr("Could not mount read-only SDK LOT data into the temporary test PCK.")
			quit(1)
			return
		args = PackedStringArray([mounted])
	var budget_codec: Object = ClassDB.instantiate("YzkCodec") if ClassDB.class_exists("YzkCodec") else null
	if budget_codec == null or not budget_codec.has_method("get_process_media_budget"):
		printerr("LOT witness requires the native media budget.")
		quit(2)
		return
	# The harness itself opens no movie with this object.
	var before: Dictionary = budget_codec.call("get_process_media_budget")
	for fixture: String in args:
		var sha := FileAccess.get_sha256(fixture)
		if _is_stock_short_grid(sha):
			await _exercise_short_grid(fixture)
			_check(sha == FileAccess.get_sha256(fixture), "short LOT source unchanged")
			continue
		var witness := _find_case(sha)
		if witness.is_empty():
			printerr("Not a pinned SDK LOT fixture: ", fixture.get_file())
			quit(2)
			return
		for flags: int in FILTERS:
			await _exercise_lot(fixture, witness, flags)
		_check(sha == FileAccess.get_sha256(fixture), "LOT source unchanged")
	var after: Dictionary = budget_codec.call("get_process_media_budget")
	_check(int(after["reserved_bytes"]) == int(before["reserved_bytes"]),
		"LOT close returns all native media reservations")
	_check(int(after["high_water_bytes"]) <= int(after["limit_bytes"]),
		"LOT reservations stay inside the shared limit")
	print(JSON.stringify({"lot_media_reservations": after}))
	if not failed:
		print("PASS LOT exact original pixels and authored seeks through AdvPlayer, native stream only for audio")
	quit(int(failed))


func _is_stock_short_grid(sha: String) -> bool:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESSES + COMPLETE_GRID_WITNESS))
	if parsed is Dictionary:
		for row in parsed.get("legacy_short", []):
			if row.get("sha256") == sha:
				return true
	return false


func _exercise_short_grid(fixture: String) -> void:
	var player := FixturePlayer.new()
	player.game_dir = fixture.get_base_dir()
	root.add_child(player)
	var owner := Host.HostSprite.new(9, player.host)
	var opening := owner.begin_background_movie_open(fixture.get_file(), 0)
	var deadline := Time.get_ticks_usec() + 3_000_000
	while opening != null and not opening.resolved and Time.get_ticks_usec() < deadline:
		player._advance_background_movie_open()
		await create_timer(0.002).timeout
	_check(opening != null and opening.resolved and owner.finish_background_movie_open(opening) == 0,
		"stock short LOT fails the actual deferred open")
	_check(player.mei_movie_last_decode_error.contains("lacks a complete lapped grid")
		and player.displayed.is_empty() and player.mei_movie_open_path.is_empty(),
		"generic 4:4:4 dimension is allowed but the incomplete anchor publishes nothing")
	player._shutdown_runtime_session()
	player.queue_free()
	await process_frame
	await create_timer(0.08).timeout


func _exercise_lot(fixture: String, witness: Dictionary, flags: int) -> void:
	var player := FixturePlayer.new()
	player.compare_alpha = int(witness["info"][3]) == 0x04000001
	player.game_dir = fixture.get_base_dir()
	root.add_child(player)
	var owner := Host.HostSprite.new(9, player.host)
	var opening := owner.begin_background_movie_open(fixture.get_file(), 0)
	var deadline := Time.get_ticks_usec() + 3_000_000
	while opening != null and not opening.resolved and Time.get_ticks_usec() < deadline:
		player._advance_background_movie_open()
		await create_timer(0.002).timeout
	var opened := opening != null and owner.finish_background_movie_open(opening) == 1
	_check(opened and player.mei_movie_bytes.is_empty()
		and player.mei_movie_decoded.get("video_profile") == "lot", "actual deferred LOT OpenMovie")
	if opened:
		var has_sound: bool = not str(witness.get("pcm_sha256", "")).is_empty()
		_check(player.mei_movie_decoded.get("audio_data", PackedByteArray()).is_empty()
			and player.mei_audio_player.stream == null, "preparation does not create any WAV or full decoded track")
		var played := false
		if has_sound:
			_check(player._mei_stream_audio != null and player._mei_stream_audio.channels == 1 and player._mei_stream_audio.rate == 32000, "prepared native LOT mono PCM")
			var job := owner.begin_background_movie_transport(Host.MovieTransportTicket.Kind.PLAY, flags | player.MEI_PLAY_FLAG_NO_SKIP_FRAME, -1, -1, false, 0)
			deadline = Time.get_ticks_usec() + 6_000_000
			while job != null and not job.resolved and Time.get_ticks_usec() < deadline:
				player._reap_mei_stream()
				player._advance_mei_pcm_transport()
				await create_timer(0.002).timeout
			played = job != null and job.resolved and job.status == 0 and player.mei_movie_active
			_check(played and player.mei_audio_player.stream == player._mei_stream_audio.sink._stream, "actually plays bounded PCM rather than WAV")
		else:
			_check(player._mei_stream_audio == null, "silent LOT does not create PCM")
			played = owner.play_movie(flags | player.MEI_PLAY_FLAG_NO_SKIP_FRAME) == 1
		_check(played, "native LOT PlayMovie")
		if played:
			var expected: Array = witness["profiles"][str(1024 if flags == 3072 else flags)]["frames"]
			_check(owner.authored_seek_status(0) == 0
				and player.displayed.get(0, "") == expected[0]["display"], "LOT initial frame and native no-op seek")
			for i in [3, 0, 1, 5, 4, 2, 6]:
				_check(await _seek_either(player, owner, i), "LOT seek %d mode %d" % [i, flags])
				_check(player.displayed.get(i, "") == expected[i]["display"],
					"LOT original pixels at frame %d mode %d" % [i, flags])
				if has_sound:
					_check(player.mei_movie_audio_clock_frame == i and player._mei_stream_audio != null and player.mei_audio_player.stream == player._mei_stream_audio.sink._stream, "LOT PCM clock and seek commit together")
	owner.close_movie()
	player._shutdown_runtime_session()
	player.queue_free()
	await process_frame
	await create_timer(0.08).timeout


func _seek_either(player: FixturePlayer, owner: Host.HostSprite, target: int) -> bool:
	var request := owner.begin_background_movie_seek(target, 0)
	var end := Time.get_ticks_usec() + 6_000_000
	while request != null and not request.resolved and Time.get_ticks_usec() < end:
		player._reap_mei_stream()
		player._advance_authored_movie_seek()
		player._advance_mei_pcm_transport()
		await create_timer(0.002).timeout
	return request != null and request.resolved and request.status == 0 and player.mei_movie_displayed_index == target
