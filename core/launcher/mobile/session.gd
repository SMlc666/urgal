extends Control

## Shared mobile library, orientation, grants, playtime tracking, gameplay
## habits, and surface layout. Game input and optional overlays remain owned
## by the registered engine.
const Library := preload("res://core/launcher/mobile/library.gd")
const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const DOUBLE_BACK_WINDOW_MS := 2000
const PLAYTIME_CHECKPOINT_MS := 30000

var library := Library.new()
var overlay: UrgalMobileOverlay
var host: UrgalLauncher
var clock_msec: Callable = func() -> int: return Time.get_ticks_msec()
var _rollback := false
var _active_path := ""
var _session_accum_ms := 0
var _resume_ticks_ms := 0
var _last_checkpoint_ms := 0
var _foreground := false
var _last_back_exit_ms := -10000
var _back_dispatch_frame := -1
var _toast_panel := PanelContainer.new()
var _toast_label := Label.new()
var _toast_hide_ms := 0


func _ready() -> void:
	host = get_parent() as UrgalLauncher
	if host != null:
		library._manage_panel.save_root = host.save_root
	mouse_filter = MOUSE_FILTER_IGNORE
	process_mode = PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	library.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(library)
	library.play_requested.connect(_play)
	library.preferences_changed.connect(_on_preferences_changed)
	_build_toast()
	resized.connect(_fit_game)
	resized.connect(_request_insets)
	_request_insets.call_deferred()
	get_tree().quit_on_go_back = false
	_orientation(false)


func _now_msec() -> int:
	return int(clock_msec.call())


func _build_toast() -> void:
	_toast_panel.mouse_filter = MOUSE_FILTER_IGNORE
	_toast_panel.visible = false
	_toast_panel.z_index = 100
	_toast_label.text = "再按一次返回键退出到书架"
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 15)
	_toast_panel.add_child(_toast_label)
	add_child(_toast_panel)
	_style_toast()


func _style_toast() -> void:
	var pal := ThemeUtil.palette(library.is_dark_theme())
	var box := StyleBoxFlat.new()
	box.bg_color = pal["toast_bg"]
	box.set_corner_radius_all(14)
	box.content_margin_left = 16
	box.content_margin_right = 16
	box.content_margin_top = 10
	box.content_margin_bottom = 10
	_toast_panel.add_theme_stylebox_override("panel", box)
	_toast_label.add_theme_color_override("font_color", pal["toast_fg"])


func _show_back_toast(now_ms: int) -> void:
	_style_toast()
	_toast_panel.visible = true
	_toast_hide_ms = now_ms + DOUBLE_BACK_WINDOW_MS
	_position_toast()


func _hide_toast() -> void:
	_toast_panel.visible = false
	_toast_hide_ms = 0


func _position_toast() -> void:
	if not _toast_panel.visible:
		return
	var min_size := _toast_panel.get_combined_minimum_size()
	var w := minf(maxf(min_size.x, 220.0), maxf(120.0, size.x - 32.0))
	var h := maxf(min_size.y, 40.0)
	_toast_panel.size = Vector2(w, h)
	_toast_panel.position = Vector2((size.x - w) * 0.5, maxf(16.0, size.y - h - 28.0))


func _process(_delta: float) -> void:
	var now := _now_msec()
	if _toast_panel.visible and now >= _toast_hide_ms:
		_hide_toast()
	if _foreground and not _active_path.is_empty() and now - _last_checkpoint_ms >= PLAYTIME_CHECKPOINT_MS:
		_persist_playtime(false, now)


func _on_preferences_changed() -> void:
	_style_toast()
	if host != null and host.active_engine != null:
		_apply_keep_screen_on(true)
		_fit_game()


func _request_insets() -> void:
	UrgalAndroidSafeArea.request_gesture_insets(_set_insets)


func _set_insets(gestures: Vector4i) -> void:
	if not is_inside_tree():
		return
	library.gesture_insets = gestures
	library._fit()
	_fit_game()


func _apply_keep_screen_on(playing: bool) -> void:
	if not OS.has_feature("android"):
		return
	DisplayServer.screen_set_keep_on(playing and library.store.keep_screen_on)


func _orientation(playing: bool) -> void:
	if not OS.has_feature("android"):
		return
	var window := get_window()
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	window.content_scale_size = Vector2i(1280, 800) if playing else Vector2i(400, 720)
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE if playing else DisplayServer.SCREEN_PORTRAIT)
	_apply_keep_screen_on(playing)


func _play(path: String) -> void:
	if host.active_engine != null or path != library.candidate:
		return
	var raw_patch_opts := library.store.get_patch_options(path)
	var mapped_extras := PackedStringArray()
	for extra_uri: String in raw_patch_opts.get("extra_dirs", PackedStringArray()):
		var mapped := String(library.read_root.call(extra_uri))
		mapped_extras.append(mapped if not mapped.is_empty() else extra_uri)
	var patch_opts := {
		"disabled_ids": raw_patch_opts.get("disabled_ids", PackedStringArray()),
		"priority_order": raw_patch_opts.get("priority_order", PackedStringArray()),
		"extra_dirs": mapped_extras,
	}
	var result := host.boot_game_dir(library.read_root.call(path), path, patch_opts)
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
	var det: Dictionary = result.get("detection", {})
	var title := String(det.get("title", library._heading.text))
	var eid := String(result.get("engine_id", det.get("engine_id", "")))
	var gid := String(det.get("game_id", ""))
	library.record_launch_success(path, title, eid, gid)
	var now := _now_msec()
	_active_path = path
	_session_accum_ms = 0
	_resume_ticks_ms = now
	_last_checkpoint_ms = now
	_foreground = true
	_last_back_exit_ms = -10000
	_back_dispatch_frame = -1
	_hide_toast()

	overlay = host.active_engine.create_mobile_overlay(library)
	if overlay != null:
		overlay.name = "GameControls"
		overlay.layout_changed.connect(_fit_game)
		add_child(overlay)
	library.current = path
	library.freshly_picked = false
	library.hide()
	_orientation(true)
	var init_bounds := _compute_game_bounds()
	host.configure_post_filters(library.store.get_effective_filter_chain(path), init_bounds)
	_fit_game()


func _accumulate_playtime(now_ms := -1) -> void:
	if not _foreground or _active_path.is_empty():
		return
	var now := now_ms if now_ms >= 0 else _now_msec()
	if now > _resume_ticks_ms:
		_session_accum_ms += now - _resume_ticks_ms
	_resume_ticks_ms = now


func _persist_playtime(force_touch := false, now_ms := -1) -> void:
	if _rollback or _active_path.is_empty():
		return
	var now := now_ms if now_ms >= 0 else _now_msec()
	_accumulate_playtime(now)
	var whole_sec := int(_session_accum_ms / 1000)
	if whole_sec > 0:
		_session_accum_ms -= whole_sec * 1000
		library.record_session_duration(_active_path, whole_sec)
		_last_checkpoint_ms = now
	elif force_touch:
		library.record_session_duration(_active_path, 0)
		_last_checkpoint_ms = now


func should_close_session(engine: UrgalEngine) -> bool:
	if not library.store.double_back_exit:
		return true
	var from_back := _back_dispatch_frame == Engine.get_process_frames()
	if not from_back:
		return true
	if engine != null:
		var status := engine.get_runtime_status()
		if status.has("running") and not bool(status["running"]):
			return true
	var now := _now_msec()
	if now - _last_back_exit_ms > DOUBLE_BACK_WINDOW_MS:
		_last_back_exit_ms = now
		_show_back_toast(now)
		return false
	_last_back_exit_ms = -10000
	_hide_toast()
	return true


func returned() -> void:
	_persist_playtime(true)
	_active_path = ""
	_session_accum_ms = 0
	_foreground = false
	_last_back_exit_ms = -10000
	_back_dispatch_frame = -1
	_hide_toast()
	if overlay != null:
		var ending := overlay
		overlay = null
		ending.retire()
		UrgalEngine.retire_hosted_player(ending)
	_orientation(false)
	library.show()
	if not _rollback:
		library.reload()


func _compute_game_bounds() -> Rect2:
	var bounds := Rect2(Vector2.ZERO, size) if library.store.cutout_mode == "centered_full" \
		else Library.safe_rect(self, library.gesture_insets)
	if overlay != null:
		bounds = overlay.adjust_game_bounds(bounds)
	return bounds


func _fit_game() -> void:
	_position_toast()
	if not is_instance_valid(host) or host.active_engine == null:
		return
	host.layout_post_filters(_compute_game_bounds())


func _notification(what: int) -> void:
	if not is_node_ready() or not is_inside_tree():
		return
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if host.active_engine != null:
			_back_dispatch_frame = Engine.get_process_frames()
			if overlay != null:
				overlay.platform_event(what)
			else:
				host.active_engine.mobile_back()
		elif not library._busy:
			if library._font_panel.visible:
				library._font_panel.cancel()
			elif library._settings_panel.visible:
				library._settings_panel.cancel()
			elif library._filter_panel.visible:
				library._filter_panel.cancel()
			elif library._manage_panel.visible:
				library._manage_panel.cancel()
			else:
				get_tree().quit()
		return

	if overlay != null:
		overlay.platform_event(what)

	if what == NOTIFICATION_APPLICATION_PAUSED:
		if _foreground:
			_persist_playtime(false)
			_foreground = false
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		library.sync_system_theme()
		if host.active_engine != null and not _active_path.is_empty():
			if not _foreground:
				var now := _now_msec()
				_resume_ticks_ms = now
				_last_checkpoint_ms = now
				_foreground = true
		elif host.active_engine == null and not library._busy:
			library.refresh_grants()
		_request_insets.call_deferred()
		_fit_game.call_deferred()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		library.sync_system_theme()
