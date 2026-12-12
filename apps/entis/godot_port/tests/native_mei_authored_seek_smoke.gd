extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const PlaybackWitness = preload("res://tests/native_mei_background_playback.gd")

class PlayerHarness extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		vm = CsxVMReader.new(host)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_background_seek_provider = _begin_authored_movie_seek
		host.movie_background_transport_provider = _begin_authored_movie_transport
		host.movie_open_requested.connect(_on_movie_open_requested)
		host.movie_requested.connect(_on_movie_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)
		host.movie_seek_requested.connect(_on_movie_seek_requested)
		mei_movie_audio_clock_enabled = false


func _initialize() -> void:
	_run.call_deferred()


func _fail(error: String, player: PlayerHarness) -> void:
	player._shutdown_runtime_session()
	player.free()
	printerr(error)
	quit(1)


func _load_seek(vm: VM, owner: Host.HostSprite, target: int, modal := false) -> void:
	var method := "SeekFrame".to_utf16_buffer()
	var image := PackedByteArray([8, 2])
	image.resize(10)
	image.encode_s32(2, 2)
	image.encode_s32(6, method.size() / 2)
	image.append_array(method)
	image.append_array(PackedByteArray([9, 0]))
	vm.functions["RetireMovieSeek"] = image.size()
	image.append_array(PackedByteArray([9, 1]))
	vm.image = image
	vm.ip = 0
	vm.eval_stack = [owner, target]
	vm.call_stack.clear()
	if modal:
		vm.call_stack.append(VM.StackFrame.new("ScopedMediaDialog", -1, null))
	vm.is_halted = false


func _poll_seek(player: PlayerHarness) -> int:
	var deadline := Time.get_ticks_msec() + 12000
	var maximum := 0
	while player.vm._pending_movie_seek != null and not player.vm._pending_movie_seek.resolved:
		var begin := Time.get_ticks_usec()
		player._run_runtime_frame(0.0, begin)
		maximum = maxi(maximum, Time.get_ticks_usec() - begin)
		if Time.get_ticks_msec() > deadline:
			return -1
		await create_timer(0.001).timeout
	return maximum


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Pass sole read-only opening.mei path")
		quit(2)
		return
	var fixture := args[0]
	var before := FileAccess.get_sha256(fixture)
	var player := PlayerHarness.new()
	player.game_dir = fixture.get_base_dir()
	PlaybackWitness.MediaSmokeDriver.select_native_pcm(player)
	root.add_child(player)
	var owner := Host.HostSprite.new(97, player.host)
	var vm: VM = player.vm
	if not (await PlaybackWitness.MediaSmokeDriver.open(player, owner, fixture.get_file())) or not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, 0x0804)):
		_fail("Original media failed to open before seek witness", player)
		return

	# Request a long seek while the first already queued playback group may be
	# running. An authored modal frame and its command scope stay installed.
	var previous_generation := player._mei_background_generation
	if previous_generation <= 0:
		_fail("Playback did not have a native group to supersede", player)
		return
	player.host.begin_command_scope("test:authored-modal")
	var scope := player.host.current_command_scope()
	_load_seek(vm, owner, 14, true)
	var old_audio := player._mei_stream_audio
	var dispatch := Time.get_ticks_usec()
	if not vm.step():
		_fail("CSX rejected valid authored SeekFrame: " + vm.last_error, player)
		return
	var dispatch_us := Time.get_ticks_usec() - dispatch
	var original_ip := vm.ip
	var modal_frame: RefCounted = vm.call_stack.back()
	if vm._pending_movie_seek == null or not vm.eval_stack.is_empty() or player.mei_movie_displayed_index != 0 or not old_audio._suspended or player._mei_pcm_transport == null:
		_fail("SeekFrame returned before it had real output or did not hold the native sample clock", player)
		return

	# Do not let a backgrounded app publish a new picture/audio position.
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var retained_seconds := old_audio.media_seconds()
	player._run_runtime_frame(0.25, Time.get_ticks_usec())
	if not vm.step() or vm.ip != original_ip or not vm.eval_stack.is_empty() or vm.call_stack.back() != modal_frame or player.host.current_command_scope() != scope or player.mei_movie_displayed_index != 0 \
			or old_audio.media_seconds() != retained_seconds or player._mei_stream_audio != old_audio:
		_fail("Seek incorrectly resumed/discarded its modal context while suspended", player)
		return
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	var poll_max := await _poll_seek(player)
	if poll_max < 0 or vm._pending_movie_seek == null or not vm.step() or vm.last_return_value != 0 or not vm.eval_stack.is_empty():
		_fail("Seek did not return original raw success 0 exactly once", player)
		return
	if player.mei_movie_displayed_index != 14 or player.host.movie_decoder_cursor != 14 or player.mei_movie_audio_clock_frame != 14 or player.host.current_command_scope() != scope \
			or not PlaybackWitness.MediaSmokeDriver.at_authored_sample(player, 14):
		_fail("Picture/predictors/audio did not commit together in the retained scope", player)
		return
	old_audio = player._mei_stream_audio

	# Retiring the modal command scope also prevents publishing into a new
	# dialog, even if this same VM and movie owner have not been replaced.
	_load_seek(vm, owner, 45, true)
	if not vm.step():
		_fail("Could not start seek in retiring modal scope", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	player.host.begin_command_scope("test:modal-replacement")
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	if not vm.step() or vm.last_return_value != 1 or player.mei_movie_displayed_index != 14 \
			or player._mei_stream_audio != old_audio or old_audio._suspended:
		_fail("Stale modal scope published a frame or failed to restore the old audio", player)
		return

	# Replace a running continuation with a different entry, then issue a
	# newer seek on the same resource. The first target must never publish.
	_load_seek(vm, owner, 321)
	if not vm.step():
		_fail("Could not begin superseded authored seek", player)
		return
	var stale := vm._pending_movie_seek
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	if not vm.start_entry("RetireMovieSeek") or not vm.step():
		_fail("Could not retire pending authored seek on entry replacement", player)
		return
	_load_seek(vm, owner, 4)
	if not vm.step():
		_fail("Could not submit the newer authored seek", player)
		return
	var replacement_peak := await _poll_seek(player)
	if replacement_peak < 0 or not vm.step() or vm.last_return_value != 0 or not stale.cancelled or stale.consumed or player.mei_movie_displayed_index != 4:
		_fail("Canceled older seek survived or replacement did not land", player)
		return

	var declared_terminal := owner.get_total_frame() - 1
	_load_seek(vm, owner, declared_terminal)
	if not vm.step() or await _poll_seek(player) < 0 or not vm.step() or vm.last_return_value != 0:
		_fail("Could not seek the declared EOF cursor", player)
		return
	if player.host.movie_decoder_cursor != declared_terminal or player.mei_movie_displayed_index != player.host.movie_stored_frame_count - 1:
		_fail("Declared EOF cursor was confused with the final stored picture", player)
		return
	var terminal_audio := player._mei_stream_audio
	if terminal_audio == null or terminal_audio.sink.consumed_until != terminal_audio.frames \
			or player.mei_movie_audio_clock_frame != declared_terminal:
		_fail("Declared EOF did not seek the media clock", player)
		return
	_load_seek(vm, owner, declared_terminal)
	if not vm.step() or vm._pending_movie_seek != null or not vm.step() or vm.last_return_value != 0:
		_fail("Seeking to current native cursor did not return original no-op zero", player)
		return
	_load_seek(vm, owner, declared_terminal + 1)
	if not vm.step() or vm._pending_movie_seek != null or not vm.step() or vm.last_return_value != 1:
		_fail("Failed to reject out-of-declared target without stream work", player)
		return

	# The audible path must not fall back to a direct seek that positions
	# only the picture. An explicit new authored transaction resumes both.
	if owner.seek_frame(14) != 0 or owner.get_current_frame() != player.host.movie_stored_frame_count - 1 \
			or not (await PlaybackWitness.MediaSmokeDriver.seek(player, owner, 14)) or not PlaybackWitness.MediaSmokeDriver.at_authored_sample(player, 14):
		_fail("Audible seek accepted a synchronous fallback or could not resume atomically", player)
		return
	old_audio = null
	terminal_audio = null

	_load_seek(vm, owner, 321)
	if not vm.step():
		_fail("Could not test shutdown with in-flight seek", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	var closing := vm._pending_movie_seek
	player._shutdown_runtime_session()
	if player.mei_movie_codec != null or player._mei_stream_audio != null or player.mei_audio_player.stream != null or closing == null or not closing.cancelled:
		_fail("Runtime shutdown retained a pending seek/media owner", player)
		return
	if before != FileAccess.get_sha256(fixture):
		_fail("Read-only source changed", player)
		return
	print(JSON.stringify({"async_dispatch_us": dispatch_us, "max_poll_us": maxi(poll_max, replacement_peak),
		"original_result": 0, "native_pcm_only": true, "scoped_suspend_cancel_shutdown": true}))
	player.free()
	await create_timer(0.1).timeout
	quit(0)
