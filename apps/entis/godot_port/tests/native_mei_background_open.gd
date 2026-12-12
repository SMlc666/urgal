extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")

class PlayerHarness extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		vm = CsxVMReader.new(host)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_requested.connect(_on_movie_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)
		host.movie_seek_requested.connect(_on_movie_seek_requested)


func _initialize() -> void:
	_run.call_deferred()


func _fail(message: String, player: PlayerHarness) -> void:
	player.free()
	printerr(message)
	quit(1)


func _load_open_instruction(vm: VM, owner: Host.HostSprite, filename: String) -> void:
	var method := "OpenMovie".to_utf16_buffer()
	var image := PackedByteArray([8, 2]) # Ordinary CSX member call, two arguments.
	image.resize(10)
	image.encode_s32(2, 2)
	image.encode_s32(6, method.size() / 2)
	image.append_array(method)
	image.append_array(PackedByteArray([9, 0])) # Return Host method's exact result.
	vm.functions["RetireMovieOpen"] = image.size()
	image.append_array(PackedByteArray([9, 1])) # Alternative top-level entry.
	vm.image = image
	vm.ip = 0
	vm.eval_stack = [owner, filename]
	vm.is_halted = false


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Pass the original opening.mei path")
		quit(2)
		return
	var fixture := args[0]
	var before := FileAccess.get_sha256(fixture)
	var player := PlayerHarness.new()
	player.game_dir = fixture.get_base_dir()
	root.add_child(player)
	var sprite := Host.HostSprite.new(0, player.host)
	var vm: VM = player.vm
	_load_open_instruction(vm, sprite, fixture.get_file())
	var start := Time.get_ticks_usec()
	if not vm.step():
		_fail("OpenMovie failed to start: %s" % vm.last_error, player)
		return
	var dispatch_usec := Time.get_ticks_usec() - start
	if vm._pending_movie_open == null or not vm.eval_stack.is_empty() or not vm.cooperative_yield_requested or player.host.movie_opened:
		_fail("OpenMovie contract (ticket=%s, stack=%s, yield=%s opened=%s extension=%s provider=%s ip=%d)" % [str(vm._pending_movie_open), str(vm.eval_stack), vm.cooperative_yield_requested, player.host.movie_opened, ClassDB.class_exists("YzkCodec"), player.host.movie_background_open_provider.is_valid(), vm.ip], player)
		return
	var pending_ip := vm.ip
	var pending_instructions := vm.executed_instructions
	var tick_max := 0
	var final_tick := 0
	var deadline := Time.get_ticks_msec() + 5000
	while not vm._pending_movie_open.resolved and Time.get_ticks_msec() < deadline:
		var tick_start := Time.get_ticks_usec()
		player._run_runtime_frame(0.0, tick_start)
		final_tick = Time.get_ticks_usec() - tick_start
		tick_max = maxi(final_tick, tick_max)
		if not vm._pending_movie_open.resolved and (not vm.step() or not vm.eval_stack.is_empty() or vm.ip != pending_ip or vm.executed_instructions != pending_instructions):
			_fail("Suspended OpenMovie duplicated its call or let bytecode run early", player)
			return
		await create_timer(0.001).timeout
	var wall_usec := Time.get_ticks_usec() - start
	if not vm._pending_movie_open.resolved or not vm.step() or not vm.is_halted or vm.last_return_value != 0:
		_fail("CSX OpenMovie did not return its verified success code exactly once", player)
		return
	if sprite.get_total_frame() != 2521 or sprite.get_total_time() != 126000 or not player.mei_movie_bytes.is_empty() or player.mei_movie_active:
		_fail("Prepared source was copied, or OpenMovie exposed incorrect metadata or started rendering", player)
		return
	var pcm: PackedByteArray = player.mei_movie_decoded["audio_data"]
	var installed_audio := player.mei_audio_player.stream as AudioStreamWAV
	if installed_audio == null or installed_audio.data != pcm:
		_fail("Detached engine resource changed the prepared PCM", player)
		return
	installed_audio = null
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(pcm)
	var pcm_sha := digest.finish().hex_encode()
	if sprite.play_movie(0x0400) != 1 or sprite.seek_frame(4) != 1 or sprite.get_current_frame() != 4:
		_fail("PlayMovie or exact synchronous seek could not use prepared source", player)
		return
	sprite.close_movie()
	if player.mei_audio_player.stream != null or player.mei_movie_codec != null:
		_fail("CloseMovie retained the completed native movie", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())

	# Retire a real pending open via VM entry replacement. The asset has begun
	# opening, but neither an installed owner nor a return value may escape.
	_load_open_instruction(vm, sprite, fixture.get_file())
	if not vm.step():
		_fail("Could not begin cancellable open", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	if not vm.start_entry("RetireMovieOpen") or not vm.step():
		_fail("Could not retire waiting media continuation", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	deadline = Time.get_ticks_msec() + 5000
	while player._mei_retiring_codec != null and Time.get_ticks_msec() < deadline:
		await create_timer(0.001).timeout
		player._run_runtime_frame(0.0, Time.get_ticks_usec())
	if player._mei_retiring_codec != null or player.host.movie_opened or player.mei_movie_codec != null:
		_fail("Stale generation escaped retired CSX media entry", player)
		return

	# Cancellation also applies after the native result exists but while a
	# detached Godot resource still waits for the audio driver.
	_load_open_instruction(vm, sprite, fixture.get_file())
	if not vm.step():
		_fail("Could not begin cancellable detached WAV staging", player)
		return
	deadline = Time.get_ticks_msec() + 5000
	while player._mei_open_audio == null and Time.get_ticks_msec() < deadline:
		player._run_runtime_frame(0.0, Time.get_ticks_usec())
		await create_timer(0.001).timeout
	if player._mei_open_audio == null or not vm.start_entry("RetireMovieOpen") or not vm.step():
		_fail("Could not cancel in-flight detached WAV", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	deadline = Time.get_ticks_msec() + 5000
	while player._mei_retiring_audio != null and Time.get_ticks_msec() < deadline:
		await create_timer(0.001).timeout
		player._run_runtime_frame(0.0, Time.get_ticks_usec())
	if player._mei_retiring_audio != null or player.mei_audio_player.stream != null or player.host.movie_opened:
		_fail("Retired WAV resource escaped its opening continuation", player)
		return

	_load_open_instruction(vm, sprite, "definitely_missing_codec_validation.mei")
	if not vm.step():
		_fail("Missing path failed to enter a fail-closed media wait", player)
		return
	player._run_runtime_frame(0.0, Time.get_ticks_usec())
	if not vm.step() or vm.last_return_value != 1 or player.host.movie_opened:
		_fail("A missing resource incorrectly returned OpenMovie success", player)
		return
	if FileAccess.get_sha256(fixture) != before:
		_fail("Read-only media input changed", player)
		return
	print(JSON.stringify({"movie_open_async_dispatch_us": dispatch_usec,
		"movie_open_wall_us": wall_usec, "movie_open_poll_max_us": tick_max,
		"movie_open_commit_us": final_tick, "pcm_sha256": pcm_sha}))
	vm.shutdown_runtime()
	player.free()
	# AudioServer removes its completed playback objects on the next mixes.
	await create_timer(0.1).timeout
	quit(0)
