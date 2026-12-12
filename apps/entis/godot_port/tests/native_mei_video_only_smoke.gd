# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Host = preload("res://scripts/csx_host.gd")

class FixturePlayer extends "res://scripts/adv_player.gd":
	var displayed: Dictionary = {}
	var compare_alpha := false
	var order: Array[int] = []

	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		vm = CsxVMReader.new(host)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_background_seek_provider = _begin_authored_movie_seek
		host.movie_background_transport_provider = _begin_authored_movie_transport
		host.movie_synchronous_native_seek_provider = _seek_authored_movie_synchronously
		host.movie_requested.connect(_on_movie_requested)
		host.movie_open_requested.connect(_on_movie_open_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)

	func _show_mei_frame(rgba: PackedByteArray, width: int, height: int, frame_index: int) -> void:
		super._show_mei_frame(rgba, width, height, frame_index)
		if mei_movie_image != null and mei_movie_displayed_index == frame_index:
			var pixels := mei_movie_image.duplicate() as Image
			pixels.convert(Image.FORMAT_RGBA8 if compare_alpha else Image.FORMAT_RGB8)
			var hash := HashingContext.new()
			hash.start(HashingContext.HASH_SHA256)
			hash.update(pixels.get_data())
			displayed[frame_index] = hash.finish().hex_encode()
			if order.is_empty() or order.back() != frame_index:
				order.append(frame_index)

var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		printerr("FAIL ", message)


func _seek(player: FixturePlayer, owner: Host.HostSprite, target: int) -> bool:
	var request := owner.begin_background_movie_seek(target, 0)
	var deadline := Time.get_ticks_usec() + 3000000
	while request != null and not request.resolved and Time.get_ticks_usec() < deadline:
		player._advance_authored_movie_seek()
		await create_timer(0.002).timeout
	return request != null and request.resolved and request.status == 0 and player.mei_movie_displayed_index == target


func _check_fixture(fixture: String, expected: Array) -> void:
	var player := FixturePlayer.new()
	player.game_dir = fixture.get_base_dir()
	root.add_child(player)
	var owner := Host.HostSprite.new(9, player.host)
	var opening := owner.begin_background_movie_open(fixture.get_file(), 0)
	var deadline := Time.get_ticks_usec() + 3000000
	while opening != null and not opening.resolved and Time.get_ticks_usec() < deadline:
		player._advance_background_movie_open()
		await create_timer(0.002).timeout
	var opened := opening != null and owner.finish_background_movie_open(opening) == 1
	_check(opened and player.mei_movie_bytes.is_empty(), "real video-only fixture uses native deferred OpenMovie")
	_check(not bool(player.mei_movie_decoded.get("has_audio", true)) and player.mei_audio_player.stream == null and not player._has_mei_audio_clock(), "video-only clip does not fabricate an audio stream, audio metadata or clock")
	if opened:
		var mode := player.MEI_PLAY_FLAG_NO_SKIP_FRAME | player.MEI_PLAY_FLAG_NO_LOOP_FILTER
		_check(owner.play_movie(mode) == 1, "native PlayMovie launches silent")
		var before_suspend := player.mei_movie_displayed_index
		player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		player._process_mei_movie(0.5)
		_check(player.mei_movie_displayed_index == before_suspend, "silent movie respects application suspend")
		player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		_check(await _seek(player, owner, 4), "silent authored seek uses the original completion and real picture")
		_check(player.mei_audio_player.stream == null and player._mei_stream_audio == null, "silent authored seek does not aggregate or construct fake PCM")
		_check(await _seek(player, owner, 0), "native silent rewind selects actual first picture")
		player.order = [0]
		deadline = Time.get_ticks_usec() + 5000000
		while player.mei_movie_active and Time.get_ticks_usec() < deadline:
			player._process_mei_movie(0.012)
			await create_timer(0.004).timeout
		var wanted: Array[int] = []
		for record: Dictionary in expected:
			var index := int(record["index"])
			wanted.append(index)
			_check(player.displayed.get(index, "") == str(record["display"]), "native framebuffer RGB differs at index %s" % index)
		_check(not player.mei_movie_active and player.order == wanted, "silent elapsed clock presents all authored NoSkip pictures and terminates")
		print(JSON.stringify({"published": player.order,
			"original_rgb_matches": player.displayed.size(), "audio_constructed": player.mei_audio_player.stream != null}))
	owner.close_movie()
	player._shutdown_runtime_session()
	player.queue_free()
	await process_frame
	await create_timer(0.08).timeout


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Pass a read-only official video-only Gamma MEI and its original RGB witness JSON.")
		quit(2)
		return
	var fixture := args[0]
	var before := FileAccess.get_sha256(fixture)
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	if before.is_empty() or not expected is Array or expected.size() != 7:
		printerr("Missing or wrong official Gamma fixture/witness.")
		quit(2)
		return
	await _check_fixture(fixture, expected)
	_check(before == FileAccess.get_sha256(fixture), "read-only official source unchanged")
	if not failed:
		print("PASS native video-only open, time, seek, model ownership and all official RGB")
	quit(int(failed))
