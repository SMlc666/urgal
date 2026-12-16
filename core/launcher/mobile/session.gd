extends Control
## Host-only navigation. Hosted Entis owns its existing game Back, lifecycle,
## touch and safe-area handling. Never install a second picker over it.
const Library := preload("res://core/launcher/mobile/library.gd")
const Keys := preload("res://core/launcher/mobile/rhythm_keys.gd")
const State := KogadoHyMainPlayer.AppState
var timing := preload("res://core/launcher/mobile/letter_timing.gd").new()
var library := Library.new()
var keys := Keys.new()
var recovery := preload("res://core/launcher/mobile/rhythm_recovery.gd").new()
var host: Variant
var _paused_here := false
var _was_rhythm := false
var _rollback := false


func _ready() -> void:
	host = get_parent()
	mouse_filter = MOUSE_FILTER_IGNORE
	process_mode = PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	library.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(library)
	timing.install(library)
	library.play_requested.connect(_play)
	keys.hide()
	keys.key_pressed.connect(_send_key)
	add_child(keys)
	add_child(recovery)
	recovery.chosen.connect(_recover)
	resized.connect(_fit_game)
	resized.connect(_request_insets)
	_request_insets.call_deferred()
	get_tree().quit_on_go_back = false
	_orientation(false)


func _request_insets() -> void:
	if not OS.has_feature("android"):
		return
	var insets: Variant = load("res://engines/entis_gls/generated/scripts/native_android_insets.gd")
	if insets != null:
		insets.request_gesture_insets(_set_insets)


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
	if host.active_player != null or path != library.candidate:
		return
	var result: Dictionary = host.boot_game_dir(library.read_root.call(path))
	if not result.ok:
		library._error("游戏未能启动。请确认文件完整，或重新选择原版文件夹。")
		return
	# Picker's temporary grant is enough to boot. Commit only afterwards;
	# a failed launch or failed persist must leave the last grant untouched.
	var reason: String = library.grants.remember_tree(path)
	if not reason.is_empty():
		_rollback = true
		host.stop_game()
		_rollback = false
		library._error(reason)
		return
	if host.active_player is KogadoHyMainPlayer:
		host.active_player._performance.touch_controls = true
		if timing.armed:
			host.active_player.letter_timing = timing
			host.active_player.audio_mgr.letter_timing = timing
	library.current = path
	library.freshly_picked = false
	library.hide()
	_orientation(true)
	_fit_game()


func returned() -> void:
	timing.interrupt()
	_was_rhythm = false
	keys.hide()
	recovery.hide()
	if _paused_here:
		get_tree().paused = false
		_paused_here = false
	_orientation(false)
	library.show()
	if not _rollback:
		library.reload()


func _process(_delta: float) -> void:
	var player := host.active_player as KogadoHyMainPlayer
	var rhythm := player != null and player.app_state == State.MUSICU
	recovery.sync(player if rhythm else null)
	keys.visible = rhythm and not recovery.visible and not player._performance.pending
	if rhythm != _was_rhythm:
		_was_rhythm = rhythm
		_fit_game()


func _fit_game() -> void:
	var player := host.active_player as KogadoHyMainPlayer
	if player == null:
		return
	var bounds := Library.safe_rect(self, library.gesture_insets)
	if _was_rhythm:
		var height := minf(252, bounds.size.y * 0.37)
		bounds.size.y -= height
		keys.position = Vector2(bounds.position.x, bounds.end.y)
		keys.size = Vector2(bounds.size.x, height)
		recovery.position = keys.position
		recovery.size = keys.size
	player.set_anchors_preset(PRESET_TOP_LEFT)
	player.position = bounds.position
	player.size = bounds.size


func _recover(retry: bool, owner: int, request: int) -> void:
	var player := host.active_player as KogadoHyMainPlayer
	if player == null or _paused_here or player.get_instance_id() != owner or player.app_state != State.MUSICU:
		return
	if player._performance._request != request or player._performance.pending or player._performance.error.is_empty():
		return
	player._performance.recover(retry)


func _send_key(glyph: String) -> void:
	var player := host.active_player as KogadoHyMainPlayer
	if player == null or _paused_here or player.app_state != State.MUSICU:
		return
	var event := InputEventKey.new()
	event.pressed = true
	event.unicode = glyph.unicode_at(0)
	player._input(event)


func _notification(what: int) -> void:
	if not is_node_ready() or not is_inside_tree():
		return
	var player := host.active_player as KogadoHyMainPlayer
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_GO_BACK_REQUEST]:
		timing.interrupt()
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if player != null:
			if player.app_state == State.TITLE and player.title_modal.is_empty():
				host._hy_exit.call_deferred(player.get_instance_id())
			else:
				var back := InputEventKey.new()
				back.keycode = KEY_ESCAPE
				back.pressed = true
				player._input(back)
		elif host.active_player == null and not library._busy:
			if library._font_panel.visible:
				library._font_panel.cancel()
			else:
				get_tree().quit()
	elif what == NOTIFICATION_APPLICATION_PAUSED and player != null and not get_tree().paused:
		_paused_here = true
		get_tree().paused = true
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		if _paused_here:
			_paused_here = false
			get_tree().paused = false
		if host.active_player == null and not library._busy and not library.freshly_picked and not library.current.is_empty() \
				and not library.grants.has_read_grant(library.current):
			library.reload()
		_request_insets.call_deferred()
		_fit_game.call_deferred()
