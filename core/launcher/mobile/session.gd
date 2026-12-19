extends Control

## Shared mobile library, orientation, grants and surface layout. Game input
## and optional overlays are owned by the registered engine.
const Library := preload("res://core/launcher/mobile/library.gd")
var library := Library.new()
var overlay: UrgalMobileOverlay
var host: UrgalLauncher
var _rollback := false


func _ready() -> void:
	host = get_parent() as UrgalLauncher
	mouse_filter = MOUSE_FILTER_IGNORE
	process_mode = PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	library.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(library)
	library.play_requested.connect(_play)
	resized.connect(_fit_game)
	resized.connect(_request_insets)
	_request_insets.call_deferred()
	get_tree().quit_on_go_back = false
	_orientation(false)


func _request_insets() -> void:
	UrgalAndroidSafeArea.request_gesture_insets(_set_insets)


func _set_insets(gestures: Vector4i) -> void:
	if not is_inside_tree():
		return
	library.gesture_insets = gestures
	library._fit()
	_fit_game()


func _orientation(playing: bool) -> void:
	if not OS.has_feature("android"):
		return
	var window := get_window()
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	window.content_scale_size = Vector2i(1280, 800) if playing else Vector2i(400, 720)
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE if playing else DisplayServer.SCREEN_PORTRAIT)


func _play(path: String) -> void:
	if host.active_engine != null or path != library.candidate:
		return
	var result := host.boot_game_dir(library.read_root.call(path), path)
	if not result.ok:
		library._error("游戏未能启动：%s" % result.get("message", "请检查原版文件夹是否完整。"))
		return
	# Commit only after a real launch. Failed persistence leaves the prior
	# grant unchanged and retires the candidate rather than presenting it.
	var reason: String = library.grants.remember_tree(path)
	if not reason.is_empty():
		_rollback = true
		host.stop_game()
		_rollback = false
		library._error(reason)
		return
	overlay = host.active_engine.create_mobile_overlay(library)
	if overlay != null:
		overlay.name = "GameControls"
		overlay.layout_changed.connect(_fit_game)
		add_child(overlay)
	library.current = path
	library.freshly_picked = false
	library.hide()
	_orientation(true)
	_fit_game()


func returned() -> void:
	if overlay != null:
		var ending := overlay
		overlay = null
		ending.retire()
		UrgalEngine.retire_hosted_player(ending)
	_orientation(false)
	library.show()
	if not _rollback:
		library.reload()


func _fit_game() -> void:
	if not is_instance_valid(host) or host.active_engine == null:
		return
	var bounds := Library.safe_rect(self, library.gesture_insets)
	if overlay != null:
		bounds = overlay.adjust_game_bounds(bounds)
	host.active_engine.layout_mobile_player(bounds)


func _notification(what: int) -> void:
	if not is_node_ready() or not is_inside_tree():
		return
	if overlay != null:
		overlay.platform_event(what)
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if host.active_engine != null:
			if overlay == null:
				host.active_engine.mobile_back()
		elif not library._busy:
			if library._font_panel.visible:
				library._font_panel.cancel()
			else:
				get_tree().quit()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		if host.active_engine == null and not library._busy and not library.freshly_picked and not library.current.is_empty() \
				and not library.grants.has_read_grant(library.current):
			library.reload()
		_request_insets.call_deferred()
		_fit_game.call_deferred()
