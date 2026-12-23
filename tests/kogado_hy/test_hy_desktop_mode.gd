extends SceneTree

## Owned generated game only. Headless checks commands and an off-tree
## Window's lifecycle; --require-x11 additionally requires real WM state.
const Launcher := preload("res://scenes/urgal_main.tscn")
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const DesktopMode := preload("res://addons/urgal_core/platform/desktop_window_mode.gd")
var failures := 0
var _native := false
var _window_id := -1
var _prior_rect: Rect2i
var _headless_mode := Window.MODE_WINDOWED
var _scratch: DirAccess


class RequestLog extends DesktopMode:
	## Headless-only receiver spy; cannot manufacture a native Window.
	var selections: Array[bool] = []
	var null_targets_only := true

	func select(window: Window, fullscreen: bool) -> void:
		selections.append(fullscreen)
		null_targets_only = null_targets_only and window == null
		super.select(window, fullscreen)


func _initialize() -> void:
	call_deferred("_run")


func _need(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		printerr("Hy desktop mode: ", reason)


func _model() -> void:
	# Neither detached Window has a DisplayServer window or geometry.
	var primary := Window.new()
	var other := Window.new()
	var lease := DesktopMode.new()
	primary.size = Vector2i(812, 570)
	primary.position = Vector2i(75, 94)
	var rect := Rect2i(primary.position, primary.size)
	lease.select(primary, true)
	_need(primary.mode == Window.MODE_FULLSCREEN, "Full selects non-exclusive mode")
	lease.select(other, true)
	_need(other.mode == Window.MODE_WINDOWED, "one lease cannot claim a different Window")
	lease.select(primary, false)
	_need(primary.mode == Window.MODE_WINDOWED, "Window returns to normal presentation")
	lease.select(primary, true)
	lease.restore()
	_need(primary.mode == Window.MODE_WINDOWED and rect == Rect2i(primary.position, primary.size),
		"leaving the session restores its first mode without setting geometry")
	primary.mode = Window.MODE_MAXIMIZED
	lease.select(primary, false)
	_need(primary.mode == Window.MODE_MAXIMIZED, "Window does not unmaximize")
	lease.select(primary, true)
	lease.select(primary, false)
	_need(primary.mode == Window.MODE_MAXIMIZED, "Window restores previous maximized presentation")
	lease.select(primary, true)
	lease.restore()
	_need(primary.mode == Window.MODE_MAXIMIZED, "teardown restores preexisting maximized mode")
	primary.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
	lease.select(primary, true)
	_need(primary.mode == Window.MODE_EXCLUSIVE_FULLSCREEN, "Full does not downgrade preexisting exclusive mode")
	lease.select(primary, false)
	_need(primary.mode == Window.MODE_WINDOWED, "Window can leave a preexisting fullscreen mode for this session")
	lease.restore()
	_need(primary.mode == Window.MODE_EXCLUSIVE_FULLSCREEN, "teardown restores preexisting exclusive mode")
	lease.restore()
	_need(other.mode == Window.MODE_WINDOWED, "second teardown cannot change other windows")
	primary.free()
	other.free()


static func _write(path: String, data: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(data)
	return file.get_error() == OK


func _make_game(path: String, start_full: bool) -> bool:
	Fixture._make_fixture(path, false)
	var form := TitleFixture.serialize(Forms.title()) + TitleFixture.serialize(Forms.config())
	Fixture._write_pack_entries(path.path_join("SR.pak"), {
		"TitleBack": UrgalSurface.new(640, 480, Color.NAVY_BLUE).image.save_png_to_buffer(),
		"TitleOption": UrgalSurface.new(46, 66, Color.WHITE).image.save_png_to_buffer(),
		"CfgBack": UrgalSurface.new(640, 480, Color.AQUAMARINE).image.save_png_to_buffer(),
		"CfgParts": UrgalSurface.new(560, 224, Color.DARK_BLUE).image.save_png_to_buffer(),
	})
	return _write(path.path_join("FixtureLayout.exe"), form) 		and _write(path.path_join("SR.ini"), ("[SR]\nWindowMode=%s\n" % ("OFF" if start_full else "ON")).to_ascii_buffer())


func _button(player: KogadoHyMainPlayer, logical: Vector2, pressed: bool) -> void:
	var area := player.framebuffer.get_global_rect()
	var scale_factor := minf(area.size.x / 640.0, area.size.y / 480.0)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = area.get_center() + (logical - Vector2(320, 240)) * scale_factor
	player.get_viewport().push_input(event, true)


func _click(player: KogadoHyMainPlayer, rect: Rect2i) -> void:
	_need(rect.has_area(), "actual DFM control has a live rect")
	var point := Vector2(rect.get_center()) + Vector2(0.5, 0.5)
	_button(player, point, true)
	_button(player, point, false)


func _open_config(player: KogadoHyMainPlayer) -> void:
	player.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_click(player, player.surface_renderer.title_rect("config"))
	_need(player.app_state == player.AppState.CONFIG_MENU, "Title Option enters the real Config form")


func _config(player: KogadoHyMainPlayer, id: String) -> void:
	_click(player, player.system_ui_renderer.config_layout.rect(id))


static func _xprop(args: PackedStringArray) -> String:
	var output := []
	return "".join(output) if OS.execute("xprop", args, output, true) == 0 else ""


func _native_rect() -> Rect2i:
	return Rect2i(DisplayServer.window_get_position(root.get_window_id()),
		DisplayServer.window_get_size(root.get_window_id()))


func _mode(expected: Window.Mode, rect := Rect2i()) -> bool:
	if not _native:
		await process_frame
		return DisplayServer.get_name() == "headless" and root.mode == _headless_mode
	# Window.mode includes Godot's requested X11 flag. Independently require
	# this fixture's EWMH property and real client size/position from the WM.
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		var state := _xprop(["-id", "0x%x" % _window_id, "_NET_WM_STATE"])
		var actual := _native_rect()
		var full := "_NET_WM_STATE_FULLSCREEN" in state
		var maxed := "_NET_WM_STATE_MAXIMIZED_HORZ" in state and "_NET_WM_STATE_MAXIMIZED_VERT" in state
		var expected_full := expected == Window.MODE_FULLSCREEN
		var expected_max := expected == Window.MODE_MAXIMIZED
		if not state.is_empty() and full == expected_full and (expected_full or maxed == expected_max) 				and root.mode == expected and (not rect.has_area() or actual == rect) 				and (not expected_full or actual.size == DisplayServer.screen_get_size(root.current_screen)):
			return true
		await create_timer(0.03).timeout
	return false


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_native = args == PackedStringArray(["--require-x11"])
	_model()
	if not ClassDB.class_exists("UrgalHyCodec") or (not args.is_empty() and not _native):
		_need(false, "require the built codec and only the declared fixture option")
		quit(1)
		return
	if _native:
		_window_id = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, root.get_window_id())
		if DisplayServer.get_name() != "X11" or _window_id <= 0 				or "window id #" not in _xprop(["-root", "_NET_SUPPORTING_WM_CHECK"]):
			_need(false, "native mode requires an isolated X11 display with a real EWMH window manager, not bare Xvfb")
			quit(1)
			return
		var wanted := Vector2i(822, 594)
		root.size = wanted
		root.position = Vector2i(90, 110)
		var deadline := Time.get_ticks_msec() + 3000
		while _native_rect().size != wanted and Time.get_ticks_msec() < deadline:
			await create_timer(0.03).timeout
		# Window decorations may shift the requested origin slightly.
		# Snapshot the actually settled client rectangle, not the requested one.
		await process_frame
		_prior_rect = _native_rect()
		if _prior_rect.size != wanted or not await _mode(Window.MODE_WINDOWED, _prior_rect):
			_need(false, "establish a known normal fixture window rectangle before playing")
			quit(1)
			return
	elif DisplayServer.get_name() != "headless":
		_need(false, "use --headless or the dedicated --require-x11 fixture")
		quit(1)
		return

	_headless_mode = root.mode
	_scratch = DirAccess.create_temp("urgal-hy-mode")
	if _scratch == null:
		quit(1)
		return
	var first := _scratch.get_current_dir().path_join("first")
	var second := _scratch.get_current_dir().path_join("second")
	if not _make_game(first, true) or not _make_game(second, false):
		quit(1)
		return
	var host := Launcher.instantiate() as UrgalLauncher
	var portable := RequestLog.new() if not _native else null
	if portable != null:
		host._desktop_mode = portable
	host.save_root = _scratch.get_current_dir().path_join("saves")
	root.add_child(host)
	_need(DesktopMode.x11_root(host) == (root if _native else null), "only the X11 root owns desktop mode")
	if not host.boot_game_dir(first).ok:
		_need(false, "boot runtime-generated Hy in the real launcher")
		quit(1)
		return
	var player := host.active_player as KogadoHyMainPlayer
	var requests: Array[bool] = []
	player.engine.desktop_fullscreen_requested.connect(func(fullscreen: bool): requests.append(fullscreen))
	await process_frame
	_need(player.config_state.disp_mode == 0 and await _mode(Window.MODE_WINDOWED, _prior_rect),
		"stored Full does not change owning launcher geometry/mode on boot")
	_open_config(player)
	var full_rect := player.system_ui_renderer.config_layout.rect("disp_full")
	_button(player, full_rect.get_center(), true)
	_need(requests.is_empty(), "press alone does not request mode")
	_button(player, Vector2(4, 4), false)
	_need(requests.is_empty(), "release outside the owning DFM button does not request mode")
	_config(player, "disp_full")
	_need(requests == [true] and await _mode(Window.MODE_FULLSCREEN),
		"same-saved-value Full requests exactly once on release")
	_config(player, "sys_default")
	_need(requests == [true] and player.config_state.disp_mode == 1 and await _mode(Window.MODE_FULLSCREEN),
		"defaults change stored controls but do not alter the host presentation")
	_config(player, "disp_window")
	_need(requests == [true, false] and await _mode(Window.MODE_WINDOWED, _prior_rect),
		"same-saved-value Window requests once and restores the exact normal rectangle")
	_config(player, "disp_full")
	_config(player, "cfg_exit")
	var saved := HyConfigState.new()
	_need(requests == [true, false, true] and saved.load_from_sandbox(player.saves) and saved.disp_mode == 0 		and await _mode(Window.MODE_FULLSCREEN), "Config Exit only persists the actual selection, not a second host request")
	var absent_path := _scratch.get_current_dir().path_join("no-game")
	DirAccess.make_dir_absolute(absent_path)
	var absent := host.boot_game_dir(absent_path)
	_need(not absent.ok and host.active_player == player and await _mode(Window.MODE_FULLSCREEN),
		"failed replacement leaves the current window owner intact")
	_need(host.boot_game_dir(second).ok and host.active_player != player and await _mode(Window.MODE_WINDOWED, _prior_rect),
		"successful installation switch retires the outgoing game and restores host window")

	# A request queued in the same frame as a successful replacement cannot
	# acquire the new session's window or touch the already restored owner.
	player = host.active_player as KogadoHyMainPlayer
	_open_config(player)
	_config(player, "disp_full")
	_need(host.boot_game_dir(first).ok and await _mode(Window.MODE_WINDOWED, _prior_rect),
		"queued request from retired engine is ignored, even when successor persisted Full")
	if portable != null:
		_need(portable.selections == [true, false, true] and portable.null_targets_only,
			"headless host receives current actions only, not defaults, startup, or stale requests")
	host.stop_game()
	if _native:
		root.mode = Window.MODE_MAXIMIZED
		_need(await _mode(Window.MODE_MAXIMIZED), "native fixture starts maximized")
		_need(host.boot_game_dir(first).ok, "boot on the maximized launcher")
		player = host.active_player as KogadoHyMainPlayer
		_open_config(player)
		_config(player, "disp_full")
		_need(await _mode(Window.MODE_FULLSCREEN), "explicit Full enters native mode from maximized")
		host.stop_game()
		_need(await _mode(Window.MODE_MAXIMIZED), "returning to launcher really restores maximized")
		root.mode = Window.MODE_FULLSCREEN
		_need(await _mode(Window.MODE_FULLSCREEN), "native fixture starts already fullscreen")
		_need(host.boot_game_dir(second).ok and await _mode(Window.MODE_FULLSCREEN),
			"startup Window preference does not force preexisting fullscreen launcher")
		player = host.active_player as KogadoHyMainPlayer
		_open_config(player)
		_config(player, "disp_window")
		_need(await _mode(Window.MODE_WINDOWED), "explicit Window exits the preexisting fullscreen temporarily")
		host.stop_game()
		_need(await _mode(Window.MODE_FULLSCREEN), "returning to launcher really restores preexisting fullscreen")
		root.mode = Window.MODE_WINDOWED
		_need(await _mode(Window.MODE_WINDOWED, _prior_rect), "native WM restores the original rectangle")
	host.free()

	# A real configured player running in a SubViewport can still save
	# its setting, but must not borrow the containing native window.
	var embedded := SubViewport.new()
	embedded.size = Vector2i(1280, 720)
	root.add_child(embedded)
	var embedded_host := Launcher.instantiate() as UrgalLauncher
	embedded_host.save_root = _scratch.get_current_dir().path_join("embedded-saves")
	embedded.add_child(embedded_host)
	_need(DesktopMode.x11_root(embedded_host) == null, "SubViewport is never a native owner")
	if embedded_host.boot_game_dir(second).ok:
		var inner := embedded_host.active_player as KogadoHyMainPlayer
		await process_frame
		_open_config(inner)
		_config(inner, "disp_full")
		_need(inner.config_state.disp_mode == 0 and await _mode(Window.MODE_WINDOWED, _prior_rect),
			"real embedded Full selection cannot change the containing window")
	else:
		_need(false, "boot the embedded generated player")
	embedded_host.stop_game()
	embedded.free()
	var detached := Control.new()
	_need(DesktopMode.x11_root(detached) == null, "detached owner cannot write a window")
	detached.free()
	if failures == 0:
		print("Hy desktop-mode PASS: ", "native X11 WM and geometry" if _native else "owned input and detached-mode model (no native window)")
	quit(int(failures != 0))
