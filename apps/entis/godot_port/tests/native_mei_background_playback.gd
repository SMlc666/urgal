extends SceneTree

const Host = preload("res://scripts/csx_host.gd")


# Shared driver for these four standalone real-media smokes. It pumps the
# same pending native controllers as AdvPlayer without accidentally advancing
# the movie or the unrelated title/story VM while asserting a control result.
class MediaSmokeDriver:
	const Host = preload("res://scripts/csx_host.gd")
	const Group = preload("res://scripts/mei_group_decoder.gd")
	const DEADLINE_USEC := 12_000_000

	static func select_native_pcm(player) -> void:
		# The pure runtime removes this old qualifier; still exercise the
		# same streaming path on the immediately preceding integration tree.
		for property: Dictionary in player.get_property_list():
			if property["name"] == &"mei_stream_pcm16_enabled":
				player.set(&"mei_stream_pcm16_enabled", true)
				break

	static func controls(player) -> void:
		if player._mei_retiring_codec != null and player._mei_retiring_codec.call("mei_background_idle"):
			player._mei_retiring_codec = null
		player._reap_mei_stream()
		player._advance_background_movie_open()
		player._advance_authored_movie_seek()
		player._advance_mei_pcm_transport()

	static func open(player, owner: Host.HostSprite, filename: String) -> bool:
		var ticket := owner.begin_background_movie_open(filename, 0)
		var deadline := Time.get_ticks_usec() + DEADLINE_USEC
		while ticket != null and not ticket.resolved and Time.get_ticks_usec() < deadline:
			controls(player)
			if not ticket.resolved:
				await player.get_tree().create_timer(0.001).timeout
		return ticket != null and ticket.resolved and owner.finish_background_movie_open(ticket) == 1

	static func complete(player, ticket: RefCounted) -> bool:
		var deadline := Time.get_ticks_usec() + DEADLINE_USEC
		while ticket != null and not bool(ticket.get("resolved")) and Time.get_ticks_usec() < deadline:
			controls(player)
			if not bool(ticket.get("resolved")):
				await player.get_tree().create_timer(0.001).timeout
		return ticket != null and ticket.get("resolved") and ticket.get("status") == 0

	static func play(player, owner: Host.HostSprite, flags: int) -> bool:
		if not player.mei_movie_decoded.get("has_audio", true):
			return owner.play_movie(flags) == 1
		var ticket := owner.begin_background_movie_transport(Host.MovieTransportTicket.Kind.PLAY, flags, -1, -1, false, 0)
		return (await complete(player, ticket)) and has_live_pcm(player)

	static func seek(player, owner: Host.HostSprite, target: int) -> bool:
		var immediate := owner.authored_seek_status(target)
		if immediate != -1:
			return immediate == 0
		var ticket := owner.begin_background_movie_seek(target, 0)
		return (await complete(player, ticket)) and player.host.movie_decoder_cursor == target

	static func apply_range(player, owner: Host.HostSprite, start_frame: int, end_frame: int, repeat: bool) -> bool:
		if not player.mei_movie_active:
			return owner.set_rewinding_portion(start_frame, end_frame, repeat) == 1
		var ticket := owner.begin_background_movie_transport(Host.MovieTransportTicket.Kind.RANGE, 0, start_frame, end_frame, repeat, 0)
		return await complete(player, ticket)

	static func has_live_pcm(player) -> bool:
		return player._mei_stream_audio != null and player.mei_audio_player.stream != null \
			and player.mei_audio_player.stream == player._mei_stream_audio.sink._stream \
			and not player.mei_audio_player.stream is AudioStreamWAV \
			and player.mei_movie_decoded.get("audio_data", PackedByteArray()).is_empty()

	static func at_authored_sample(player, frame: int) -> bool:
		if not has_live_pcm(player):
			return false
		var audio = player._mei_stream_audio
		var declared: int = player.mei_movie_decoded.get("frame_count", 0)
		var available: int = player.mei_movie_decoded.get("sample_count_per_channel", 0)
		var start_sample: int = player._mei_pcm_sample_at_picture(frame, declared, audio.rate, available)
		var start_seconds := float(start_sample) / float(audio.rate)
		return audio.sink.first_sample == start_sample and absf(audio.media_seconds() - start_seconds) <= 0.20

	static func group(player) -> int:
		var deadline := Time.get_ticks_usec() + DEADLINE_USEC
		while Time.get_ticks_usec() < deadline:
			controls(player)
			if player._mei_stream_audio != null:
				player._mei_stream_audio.tick()
			var status: int = player._prepare_next_mei_group(player._new_mei_tick_budget())
			if status != Group.PENDING:
				return status
			await player.get_tree().create_timer(0.001).timeout
		return Group.PENDING


class PlayerHarness extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		vm = CsxVMReader.new(host)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_background_seek_provider = _begin_authored_movie_seek
		host.movie_background_transport_provider = _begin_authored_movie_transport
		host.movie_requested.connect(_on_movie_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)


func _initialize() -> void:
	_run.call_deferred()


func _fail(message: String, player: PlayerHarness) -> void:
	player._shutdown_runtime_session()
	player.free()
	printerr(message)
	quit(1)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not ClassDB.class_exists("YzkCodec"):
		printerr("Pass the original opening.mei to the native MEI worker smoke")
		quit(2)
		return
	var fixture: String = args[0]
	var before := FileAccess.get_sha256(fixture)
	var player := PlayerHarness.new()
	player.game_dir = fixture.get_base_dir()
	MediaSmokeDriver.select_native_pcm(player)
	root.add_child(player)
	player.mei_movie_audio_clock_enabled = false # inject overdue video debt, not a synthetic audio reader
	var owner := Host.HostSprite.new(100, player.host)
	if before.is_empty() or not (await MediaSmokeDriver.open(player, owner, fixture.get_file())) \
			or not (await MediaSmokeDriver.play(player, owner, 0x0807)):
		_fail("Could not open and play the real MEI through deferred native PCM", player)
		return
	if player._mei_background_generation <= 0:
		_fail("Playback did not send the initial group to the real worker", player)
		return
	var start := Time.get_ticks_usec()
	player._process_mei_movie(player.mei_movie_frame_duration * 6.1)
	var initial_tick := Time.get_ticks_usec() - start
	var tick_max := initial_tick
	var deadline := Time.get_ticks_msec() + 5000
	while player.mei_movie_displayed_index == 0 and Time.get_ticks_msec() < deadline:
		await create_timer(0.001).timeout
		start = Time.get_ticks_usec()
		player._process_mei_movie(0.0)
		tick_max = maxi(tick_max, Time.get_ticks_usec() - start)
	if player.mei_movie_displayed_index != 1 or not player.mei_movie_active:
		_fail("NoSkip did not publish exactly one picture under six-frame debt", player)
		return
	var audio := player._mei_stream_audio
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var held_seconds := audio.media_seconds()
	player._process_mei_movie(2.0)
	await create_timer(0.02).timeout
	if not audio._suspended or audio.media_seconds() != held_seconds or player.mei_movie_displayed_index != 1 \
			or player._mei_background_generation != 0:
		_fail("Application pause advanced the native sample clock, picture or stale worker", player)
		return
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	if audio._suspended or not (await MediaSmokeDriver.seek(player, owner, 4)) \
			or player.mei_movie_displayed_index != 4 or not MediaSmokeDriver.at_authored_sample(player, 4):
		_fail("Deferred seek did not commit picture and bounded audio at the requested frame", player)
		return

	# Supersede an authored B-frame seek. A native request may be pending,
	# but its old presentation and PCM owner must survive until replacement.
	var stale := owner.begin_background_movie_seek(1, 0)
	if stale == null or stale.resolved:
		_fail("Could not begin a cancellable authored seek", player)
		return
	player._advance_mei_pcm_transport()
	stale.cancelled = true
	player._advance_mei_pcm_transport()
	if not stale.resolved or stale.status == 0 or player.mei_movie_displayed_index != 4:
		_fail("Superseded seek published its old picture or a false success", player)
		return
	if not (await MediaSmokeDriver.seek(player, owner, 6)) or player.mei_movie_displayed_index != 6 \
			or not MediaSmokeDriver.at_authored_sample(player, 6):
		_fail("Replacement seek did not publish the corresponding audio and video", player)
		return
	audio = null
	owner.close_movie()
	if player.mei_movie_active or player.mei_movie_codec != null or player._mei_stream_audio != null \
			or player.mei_audio_player.stream != null or player.mei_video_rect.texture != null:
		_fail("Close left native media ownership or a displayed texture live", player)
		return
	deadline = Time.get_ticks_msec() + 5000
	while (player._mei_retiring_codec != null or player._mei_retiring_stream != null \
			or player._mei_retiring_transport_pcm != null) and Time.get_ticks_msec() < deadline:
		MediaSmokeDriver.controls(player)
		await create_timer(0.001).timeout
	if player._mei_retiring_codec != null or player._mei_retiring_stream != null \
			or player._mei_retiring_transport_pcm != null or FileAccess.get_sha256(fixture) != before:
		_fail("Worker did not retire or original Opening changed", player)
		return
	print("MEI background playback PASS initial_tick_us=%d poll_upload_max_us=%d" % [initial_tick, tick_max])
	player._shutdown_runtime_session()
	player.free()
	await create_timer(0.1).timeout
	quit(0)
