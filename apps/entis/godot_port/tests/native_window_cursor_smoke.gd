extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const Support = preload("res://tests/test_support.gd")

var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)
		printerr("FAIL ", message)


func _in_stack(vm: VM, name: String) -> bool:
	for frame: Variant in vm.call_stack:
		if frame.name == name:
			return true
	return false


func _run() -> void:
	var model := Host.new("")
	var interpreter := VM.new(model)
	var active := Host.HostWindow.new(model)
	var other := Host.HostWindow.new(model)
	_check(interpreter._dispatch_window_method(active, "IsShowCursor", []) == 0, "new Window starts with the original clear cursor bit")
	_check(interpreter._dispatch_window_method(active, "ShowCursor", []) == 0, "default ShowCursor returns integer zero")
	_check(interpreter._dispatch_window_method(active, "IsShowCursor", []) == -1, "omitted ShowCursor argument means true")
	_check(interpreter._dispatch_window_method(other, "IsShowCursor", []) == 0, "visibility is window-specific")
	interpreter._dispatch_window_method(active, "ShowCursor", [-2])
	_check(active.is_show_cursor() == -1, "all nonzero integers show")
	interpreter._dispatch_window_method(active, "ShowCursor", [0])
	_check(active.is_show_cursor() == 0, "zero hides")
	var args := OS.get_cmdline_user_args()
	var game := Support.resolve_game_dir(args)
	if not game.is_empty():
		await _live(game)
	elif not args.is_empty():
		_check(false, "explicit original game directory is missing required files")
	else:
		print("No game directory: tested only the original Window ABI contract")
	if failures.is_empty():
		print("PASS native Window cursor visibility")
	quit(int(not failures.is_empty()))


func _live(game: String) -> void:
	var player: Node = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = game
	player.start_in_title = true
	var saves := Support.configure_player_saves(player, "native_window_cursor")
	var initial_mode := Input.mouse_mode
	root.add_child(player)
	var title_visible := false
	var movie_started := false
	var movie_hidden := false
	var restored := false
	var offscreen := DisplayServer.get_name() == "headless"
	var deadline := Time.get_ticks_msec() + 45000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if player.vm == null:
			continue
		if movie_hidden and not player.mei_movie_active:
			# Run the original continuation without the application's top-level
			# quit handler, since the fixture replaced Title with PlayMovie.
			player.runtime_kernel.run_slice(player.vm, player.host, Time.get_ticks_usec(), 500, false)
			player._sync_native_cursor_visibility()
		var win: Host.HostWindow = player.vm.native_ui_host_window()
		if win == null:
			continue
		var projected: int = player._native_cursor_mouse_mode
		if not movie_started and _in_stack(player.vm, "Title") and _in_stack(player.vm, "GetCommand"):
			title_visible = win.is_show_cursor() == -1 and projected == Input.MOUSE_MODE_VISIBLE
			if not offscreen:
				_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "platform cursor is visible in title")
			movie_started = player.vm.start_entry("PlayMovie", ["opening.mei"])
			_check(movie_started, "the original PlayMovie entry must be available")
			if not movie_started:
				break
		elif player.mei_movie_active and _in_stack(player.vm, "PlayMovie"):
			movie_hidden = win.is_show_cursor() == 0 and projected == Input.MOUSE_MODE_HIDDEN
			if movie_hidden:
				if not offscreen:
					_check(Input.mouse_mode == Input.MOUSE_MODE_HIDDEN, "platform cursor is hidden during opening")
				player.set_process(false)
				player._finish_mei_movie()
		elif movie_hidden and win.is_show_cursor() == -1 and projected == Input.MOUSE_MODE_VISIBLE:
			restored = true
			if not offscreen:
				_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "platform cursor is restored after opening")
			break
	_check(title_visible, "the original title shows the cursor before input")
	_check(movie_hidden, "the original PlayMovie hides the cursor while real MEI is active")
	_check(restored, "the original PlayMovie restores visibility after MEI finishes")
	print("real title visible=", title_visible, " opening hidden=", movie_hidden,
		" restored=", restored, " headless=", offscreen)
	# Force the active window hidden again to exercise release on shutdown,
	# rather than starting that check when it has already restored itself.
	var window: Host.HostWindow = player.vm.native_ui_host_window() if player.vm != null else null
	if window != null:
		window.show_cursor(0)
		player._sync_native_cursor_visibility()
		_check(player._native_cursor_mouse_mode == Input.MOUSE_MODE_HIDDEN, "window controls the requested mode until shutdown")
		player._shutdown_runtime_session()
		_check(player._native_cursor_mouse_mode == -1, "shutdown releases ownership of cursor projection")
		window = null
	player.queue_free()
	await process_frame
	if not offscreen:
		_check(Input.mouse_mode == initial_mode, "session shutdown restores the platform cursor mode")
	_check(Support.remove_test_saves(saves), "remove only the issued isolated saves after shutdown")
