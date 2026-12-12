class_name KogadoHyMainPlayer
extends Control

## Standalone Kogado Hy / Symphonic Rain Player (Slices A + B + C + D + E: 100% Original-Faithful).
## ZERO self-implemented game UI widgets: everything inside the 640x480 viewport renders
## exclusively through UrgalFramebuffer + HySurfaceRenderer + HyMusicuRenderer +
## HySystemUiRenderer + HyExtraUiRenderer + HyBitmapFont from original SR.pak / EvBG.pak /
## EvCG.pak / Song.pak bitmaps at exact SR.exe DFM coordinates.
## External host debugging is isolated in F12 UrgalInspector.

signal exit_requested

enum AppState {
	OPENING, TITLE, AVG, MUSICU,
	SAVE_MENU, LOAD_MENU, CONFIG_MENU, BACKLOG,
	MAP_SELECT, SONG_SELECT, ALBUM_MENU, MUSIC_MODE,
	ENDING, MAP_EXIT,
}

var framebuffer: UrgalFramebuffer = null
var inspector: UrgalInspector = null

var vfs: UrgalVFS = UrgalVFS.new()
var clock: UrgalSampleAudioClock = UrgalSampleAudioClock.new()
var input_bus: UrgalInputBus = UrgalInputBus.new()
var saves: UrgalSaveSandbox = UrgalSaveSandbox.new()
var engine: UrgalKogadoHyEngine = UrgalKogadoHyEngine.new()
var surface_renderer: HySurfaceRenderer = HySurfaceRenderer.new()
var musicu_renderer: HyMusicuRenderer = HyMusicuRenderer.new()
var system_ui_renderer: HySystemUiRenderer = HySystemUiRenderer.new()
var extra_ui_renderer: HyExtraUiRenderer = HyExtraUiRenderer.new()
var config_state: HyConfigState = HyConfigState.new()
var system_data: HySystemData = HySystemData.new()
var audio_mgr: HyAudioManager = HyAudioManager.new()

var app_state: int = AppState.TITLE:
	set(value):
		if app_state != value and _menu_owns_input():
			system_ui_renderer.menu_win.cancel_press()
		if app_state == AppState.TITLE and value != AppState.TITLE:
			title_pressed = ""
			_hide_title_cursor()
		if app_state == AppState.ALBUM_MENU and value != AppState.ALBUM_MENU:
			_album_pressed = {}
		if app_state == AppState.MAP_SELECT and value != AppState.MAP_SELECT:
			_map_pressed = -1
		if app_state != value and app_state in [AppState.SAVE_MENU, AppState.LOAD_MENU]:
			_cancel_save_pointer()
		if app_state == AppState.CONFIG_MENU and value != AppState.CONFIG_MENU:
			_cancel_config_pointer()
		if app_state == AppState.SONG_SELECT and value != AppState.SONG_SELECT:
			_clear_song_select_pointer()
		if app_state == AppState.MUSIC_MODE and value != AppState.MUSIC_MODE:
			_clear_music_pointer()
		app_state = value
var _title_focused := true
var _owns_title_mouse_mode := false
var _title_exit_sent := false
var title_modal: String = "": # "", "side", "exit"
	set(value):
		if value != title_modal:
			title_pressed = ""
		title_modal = value
var title_hovered: String = ""
var title_pressed: String = ""

# AVG interactive state (Slice A)
var avg_mes_visible: bool = true
# THyRGBBtn.SetSelected (4DBEE8) resets only the changed button's
# animation, not the shared AVG clock or the advance delay accumulators.
var _auto_selected_at := 0
var _skip_selected_at := 0
var avg_auto_mode: bool = false:
	set(value):
		if value and not avg_auto_mode:
			_auto_selected_at = avg_anim_tick
		avg_auto_mode = value
var avg_skip_mode: bool = false:
	set(value):
		if value and not avg_skip_mode:
			_skip_selected_at = avg_anim_tick
		avg_skip_mode = value
var avg_hovered_btn: String = ""
var avg_selected_choice: int = 0
var avg_visible_chars: float = 0.0
var avg_anim_accum: float = 0.0
var avg_anim_tick: int = 0
var avg_place_tick := -1
var avg_auto_accum: float = 0.0
var avg_skip_accum: float = 0.0
var avg_current_script: String = "scr0001"
var avg_dirty: bool = true
var avg_menu_open: bool = false
var _avg_menu_tick_accum := 0.0
var avg_rain_time: float = 0.0
var avg_transition_duration: float = 0.35
var avg_transition_elapsed: float = 0.35
var _last_committed_stage_state: Dictionary = {"bg_id": -2, "chars": [-1, -1, -1]}

# Musicu real-time rhythm state (Slice B)
var musicu_song_code: String = ""
var musicu_return_to_avg: bool = false
var musicu_anim_accum: float = 0.0
var musicu_anim_tick: int = 0
var musicu_keysounds_loaded: int = 0

# System UI state (Slice C: Save/Load, Config, Backlog)
var sys_return_state: int = AppState.TITLE
var save_scroll_top: int = 0
var save_selected_slot: int = 0
var save_hovered_id: String = ""
var _save_scroll_dragging := false
var _save_pressed: Dictionary = {}
var save_slots_meta: Array[Dictionary] = []
var cfg_hovered_id: String = ""
var _config_slider_capture := ""
var _config_pressed := {}
var backlog_scroll: int = 0

# Extra & Map UI state (Slice D: MapUnit, SongSelect, Album, MusicMode)
var map_hovered_place: int = -1
var map_selected_place: int = -1
var _map_pressed := -1
var _map_exit_hover := ""
var _map_exit_pressed := ""
var _map_exit_sent := false
var _map_config_before := {}
var _map_save_dialog_owner_id := 0
var _ordinary_slot_picker := Vector2i.ZERO
var _map_owner_id := 0 # Writer: only a live MAP dispatch or validated port checkpoint.
var _map_menu_owner_id := 0 # Presentation: may also be a validated bare native import.
var _map_preview := HyExtraUiRenderer.MapPreview.new()
var _map_tick_accum := 0.0
var song_sel_index: int = 0
var song_sel_hovered: String = ""
var _song_select_pressed := ""
var _song_select_focused := true
var _song_select_ticks := 0
var _song_select_tick_fraction := 0.0
var _album_pressed := {}
var album_page: int = 0
var album_hovered_slot: int = -1
var album_viewing_cg: int = -1
var album_viewing_variant: int = 0
var music_sel_track: int = 0
var music_sel_playing: bool = false
var music_sel_repeat_one: bool = false
var music_sel_repeat_all: bool = false
var music_sel_elapsed: float = 0.0
var music_sel_hovered: String = ""
var _music_pressed: Dictionary = {}
var _music_focused := true
var _music_request := 0
var _music_source: AudioStreamPlayer
var _music_eof := Callable()

# Opening & Ending state (SROP.mpg / Cap_Logo + TEndingUnit ED_Credit01..18 + ED_Logo)
var has_opening_mpg: bool = false
var opening_elapsed: float = 0.0
var opening_duration: float = 4.0
var opening_decoder: Object = null
var opening_mpeg_active: bool = false
var opening_frame_accum: float = 0.0
var opening_frame_interval: float = 1.0 / 30.0
var opening_frames_decoded: int = 0
var opening_audio_samples_pushed: int = 0
var opening_simd_target: String = ""
var ending_elapsed: float = 0.0
var ending_duration: float = 90.0
var ending_id: int = 0

const SKIP_ADVANCE_DELAY := 0.06

var _initialized: bool = false


func _ensure_initialized() -> void:
	if _initialized:
		return
	_initialized = true
	framebuffer = UrgalFramebuffer.new()
	framebuffer.name = "Framebuffer"
	add_child(framebuffer)
	inspector = UrgalInspector.new()
	inspector.name = "Inspector"
	add_child(inspector)
	add_child(audio_mgr)
	audio_mgr.placement_changed.connect(_apply_vm_channel_gains)
	saves.configure("symphonic_rain", "user://urgal_saves")
	engine.bind_core(vfs, clock, null, input_bus, saves)
	surface_renderer.configure(vfs, framebuffer)
	musicu_renderer.configure(surface_renderer)
	system_ui_renderer.configure(surface_renderer)
	extra_ui_renderer.configure(surface_renderer)
	inspector.attach_engine(engine)


func _ready() -> void:
	_ensure_initialized()
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir != "" and not engine.is_booted:
		boot_game(sr_dir)


func boot_game(sr_dir: String) -> Error:
	_ensure_initialized()
	var err := engine.boot(sr_dir)
	if err != OK:
		return err
	surface_renderer.set_title_form(engine.get_dfm_form("TTitleMenu"))
	system_ui_renderer.menu_win.set_form(engine.get_dfm_form("TSubWinUnit"))
	system_ui_renderer.set_save_form(engine.get_dfm_form("TSaveMenu"))
	extra_ui_renderer.set_music_form(engine.get_dfm_form("TMusicSelMenu"))
	audio_mgr.configure(engine.codec, vfs, engine.profile)
	if not config_state.load_from_sandbox(saves):
		config_state.load_from_sr_ini(sr_dir + "/SR.ini")
	system_data.load_from_sandbox(engine.codec, saves)
	has_opening_mpg = FileAccess.file_exists(sr_dir + "/SROP.mpg")
	apply_config()
	_connect_vm_signals()
	enter_title()
	return OK


func apply_config() -> void:
	audio_mgr._ensure_players()
	_apply_vm_channel_gains()
	if audio_mgr.video_player != null:
		audio_mgr.video_player.volume_db = linear_to_db(maxf(0.0001, float(config_state.bgm_vol) / 100.0))
	for kp in audio_mgr.keysound_pool:
		kp.volume_db = linear_to_db(maxf(0.0001, float(config_state.key_vol) / 100.0))


func _apply_vm_channel_gains() -> void:
	var vm := engine.vm
	# User sliders and script gain are separate; changing one must retain the other.
	audio_mgr.set_bgm_gain(config_state.bgm_vol, vm.bgm_volume_pct if vm else 100)
	# SR.exe 41D058/41D06C stores GameForm+4C8 as VolumeRear. Source Z,
	# not the channel name, selects it. Environment shares SE's front master.
	var rear := config_state.rear_vol
	_set_channel_gain(audio_mgr.voice_player, rear if audio_mgr.voice_placement.rear else config_state.voice_vol, vm.voice_volume_pct if vm else 100)
	_set_channel_gain(audio_mgr.se_player, rear if audio_mgr.se_placement.rear else config_state.se_vol, vm.se_volume_pct if vm else 100)
	audio_mgr.set_rain_gain(rear, vm.rain_volume_pct if vm else 100)
	audio_mgr.set_env_gain(rear if audio_mgr.env_placement.rear else config_state.se_vol, vm.env_volume_pct if vm else 100)


static func _set_channel_gain(channel: AudioStreamPlayer, master: int, pct: int) -> void:
	if channel != null:
		channel.volume_linear = clampf(float(master * pct) / 10000.0, 0.0, 1.0)


func _connect_vm_signals() -> void:
	if engine.vm == null:
		return
	if not engine.vm.dialogue_emitted.is_connected(_on_vm_dialogue):
		engine.vm.dialogue_emitted.connect(_on_vm_dialogue)
	if not engine.vm.choice_presented.is_connected(_on_vm_choice):
		engine.vm.choice_presented.connect(_on_vm_choice)
	if not engine.vm.stage_command.is_connected(_on_vm_stage):
		engine.vm.stage_command.connect(_on_vm_stage)
	if not engine.vm.audio_command.is_connected(_on_vm_audio):
		engine.vm.audio_command.connect(_on_vm_audio)
	if not engine.vm.scene_requested.is_connected(_on_vm_scene):
		engine.vm.scene_requested.connect(_on_vm_scene)
	if not engine.vm.rhythm_triggered.is_connected(_on_vm_rhythm):
		engine.vm.rhythm_triggered.connect(_on_vm_rhythm)
	if not engine.vm.map_triggered.is_connected(_on_vm_map):
		engine.vm.map_triggered.connect(_on_vm_map)
	if not engine.vm.ending_triggered.is_connected(_on_vm_ending):
		engine.vm.ending_triggered.connect(_on_vm_ending)
	if not engine.vm.movie_triggered.is_connected(_on_vm_movie):
		engine.vm.movie_triggered.connect(_on_vm_movie)
	if not engine.vm.title_return_requested.is_connected(_on_vm_return_title):
		engine.vm.title_return_requested.connect(_on_vm_return_title)
	if not engine.vm.bgm_unlocked.is_connected(_on_vm_bgm_unlocked):
		engine.vm.bgm_unlocked.connect(_on_vm_bgm_unlocked)


func stop_opening_mpeg() -> void:
	if opening_decoder != null:
		opening_decoder.call("close")
		opening_decoder = null
	opening_mpeg_active = false
	audio_mgr.stop_video_audio_stream()


func _step_opening_mpeg_frame() -> bool:
	if opening_decoder == null or framebuffer == null or framebuffer.surface == null:
		return false
	var rgba: PackedByteArray = opening_decoder.call("decode_video_frame_rgba")
	if rgba.is_empty():
		return false
	var vw: int = int(opening_decoder.call("get_width"))
	var vh: int = int(opening_decoder.call("get_height"))
	if vw <= 0 or vh <= 0 or rgba.size() < vw * vh * 4:
		return false
	var frame_img := Image.create_from_data(vw, vh, false, Image.FORMAT_RGBA8, rgba)
	if vw != 640 or vh != 480:
		frame_img.resize(640, 480, Image.INTERPOLATE_BILINEAR)
	framebuffer.surface.image.blit_rect(frame_img, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	framebuffer.present()
	opening_frames_decoded += 1
	var pcm: PackedByteArray = opening_decoder.call("decode_audio_pcm", 1470)
	if not pcm.is_empty():
		audio_mgr.push_video_pcm_bytes(pcm)
		opening_audio_samples_pushed += pcm.size() / 4
	return true


func start_opening() -> void:
	stop_opening_mpeg()
	opening_elapsed = 0.0
	opening_frame_accum = 0.0
	opening_frames_decoded = 0
	opening_audio_samples_pushed = 0
	opening_simd_target = ""
	app_state = AppState.OPENING
	var mpg_path := engine.game_dir + "/SROP.mpg"
	if has_opening_mpg and FileAccess.file_exists(mpg_path) and ClassDB.class_exists(&"UrgalMpeg1Decoder"):
		var dec: Object = ClassDB.instantiate(&"UrgalMpeg1Decoder")
		if dec != null and int(dec.call("open_file", mpg_path)) == 1:
			opening_decoder = dec
			opening_mpeg_active = true
			var fps_val: float = float(dec.call("get_fps"))
			opening_frame_interval = 1.0 / (fps_val if fps_val > 1.0 else 30.0)
			opening_simd_target = String(dec.call("get_simd_target"))
			opening_duration = 190.0
			var sr: int = int(dec.call("get_sample_rate"))
			audio_mgr.start_video_audio_stream(sr if sr > 0 else 44100)
			apply_config()
			_step_opening_mpeg_frame()
			return
	opening_duration = 4.0
	_render_current_state()


func start_ending(p_ending_id: int = 0, bgm_track: int = 31) -> void:
	ending_id = clampi(p_ending_id, 0, 7)
	ending_elapsed = 0.0
	extra_ui_renderer.ending_timeline.reset()
	app_state = AppState.ENDING
	var bgm_path := engine.game_dir + ("/BGM/Track%02d.bgm" % bgm_track)
	if FileAccess.file_exists(bgm_path):
		audio_mgr.play_bgm_file_async(bgm_path, false)
		var dur := audio_mgr.get_bgm_duration_sec()
		ending_duration = dur if dur > 10.0 else 90.0
	else:
		ending_duration = 90.0
	_render_current_state()


func finish_ending() -> void:
	audio_mgr.stop_all()
	system_data.unlock_ending(ending_id)
	system_data.save_to_sandbox(engine.codec, saves)
	enter_title()


func enter_title() -> void:
	stop_opening_mpeg()
	if system_data.dirty and engine.codec != null:
		system_data.save_to_sandbox(engine.codec, saves)
	_map_menu_owner_id = 0
	_map_owner_id = 0
	_map_save_dialog_owner_id = 0
	app_state = AppState.TITLE
	title_modal = ""
	title_hovered = ""
	title_pressed = ""
	surface_renderer.title_music_visible = engine.profile.is_title_music_visible(system_data.sys_global_flags)
	avg_menu_open = false
	_cancel_music_request()
	audio_mgr.stop_all()
	surface_renderer.render_title_screen(title_hovered, title_pressed, title_modal)


func start_side(side_id: String) -> bool:
	if engine.profile != null:
		if not engine.profile.is_side_unlocked(side_id, system_data.sys_global_flags):
			push_warning("[HyPlayer] Side '%s' is locked (requires SRSys.sav global flag)" % side_id)
			return false
		var alias := engine.profile.get_side_entry_scene(side_id)
		if alias.is_empty():
			push_error("[HyPlayer] Unknown side_id '%s' in HyTitleProfile" % side_id)
			return false
		return start_new_game(alias)
	return start_new_game("")


func start_new_game(scene_or_script: String = "") -> bool:
	return _start_scene(scene_or_script, PackedStringArray())


func _start_scene(scene_or_script: String, recovered_history: PackedStringArray) -> bool:
	var target := scene_or_script.strip_edges()
	if target.is_empty() and engine.profile != null:
		target = engine.profile.get_default_entry_scene()
	var loaded := engine.load_scene(target)
	if loaded.is_empty():
		push_error("[HyPlayer] Failed to resolve/load scene '%s'" % target)
		return false
	engine.vm.native_history = recovered_history
	audio_mgr.play_rain_pair(engine.vm.rain_audio_id) # reset_execution cleared the previous scene
	_apply_vm_channel_gains()
	avg_current_script = String(loaded.get("script_file", target))
	avg_place_tick = -1
	app_state = AppState.AVG
	avg_mes_visible = true
	avg_menu_open = false
	avg_auto_mode = false
	avg_skip_mode = false
	avg_selected_choice = 0
	avg_visible_chars = 0.0
	avg_rain_time = 0.0
	avg_transition_elapsed = avg_transition_duration
	surface_renderer.set_transition_progress(1.0)
	_last_committed_stage_state = {"bg_id": -2, "chars": [-1, -1, -1]}
	avg_dirty = true
	_step_vm_until_pause(256, true)
	_render_current_state()
	return true


func open_save_menu(from_state: int = AppState.AVG) -> void:
	if from_state == AppState.MAP_SELECT:
		if app_state != AppState.MAP_SELECT or engine.vm == null or not _can_checkpoint_map(engine.vm):
			return
		_map_save_dialog_owner_id = engine.vm.get_instance_id()
	else:
		_map_save_dialog_owner_id = 0
	sys_return_state = from_state
	avg_menu_open = false
	refresh_save_slots_meta()
	if from_state == AppState.MAP_SELECT:
		_begin_map_slot_picker()
	_cancel_save_pointer()
	app_state = AppState.SAVE_MENU
	_render_current_state()


func open_load_menu(from_state: int = AppState.TITLE) -> void:
	if from_state == AppState.MAP_SELECT and (app_state != AppState.MAP_SELECT
			or avg_menu_open or not _owns_map_menu_wait(engine.vm)):
		return
	sys_return_state = from_state
	avg_menu_open = false
	refresh_save_slots_meta()
	if from_state == AppState.MAP_SELECT:
		_begin_map_slot_picker()
	_cancel_save_pointer()
	app_state = AppState.LOAD_MENU
	_render_current_state()


func open_config_menu(from_state: int = AppState.TITLE) -> void:
	if from_state == AppState.MAP_SELECT and (app_state != AppState.MAP_SELECT
			or avg_menu_open or not _owns_map_menu_wait(engine.vm)):
		return
	sys_return_state = from_state
	avg_menu_open = false
	_cancel_config_pointer()
	cfg_hovered_id = ""
	_map_config_before = config_state.to_dict() if from_state == AppState.MAP_SELECT else {}
	app_state = AppState.CONFIG_MENU
	_render_current_state()


func _backlog_count() -> int:
	return engine.vm.native_history.size() + engine.vm.dialogue_log.size() if engine.vm != null else 0


func open_backlog() -> void:
	sys_return_state = AppState.AVG
	avg_menu_open = false
	var total := _backlog_count()
	backlog_scroll = maxi(0, total - 8)
	app_state = AppState.BACKLOG
	_render_current_state()


func _map_mask() -> int:
	return engine.vm.effective_map_mask() if engine.vm != null and engine.vm.waiting_map else 0


func _reset_map_interaction() -> void:
	_map_owner_id = 0
	_map_menu_owner_id = 0
	_map_save_dialog_owner_id = 0
	map_hovered_place = -1
	map_selected_place = -1
	_map_pressed = -1
	_map_preview = HyExtraUiRenderer.MapPreview.new()
	_map_tick_accum = 0.0


func open_map_select() -> void:
	avg_menu_open = false
	_reset_map_interaction()
	app_state = AppState.MAP_SELECT
	_render_current_state()


# 4D8408/4D82E4/4D8800: only an opaque left press arms a result.
# While held, motion belongs to this button, even outside its rectangle.
func _map_button(pos: Vector2i, pressed: bool) -> String:
	if app_state != AppState.MAP_SELECT or avg_menu_open:
		return "map_none"
	if pressed:
		if _map_pressed < 0:
			_map_pressed = extra_ui_renderer.hit_test_map(pos, _map_mask(), map_hovered_place)
			if _map_pressed >= 0:
				_render_current_state()
		return "map_none"
	var tag := _map_pressed
	_map_pressed = -1
	if tag < 0:
		return "map_none"
	if extra_ui_renderer.map_release_inside(tag, pos) and engine.vm != null and engine.vm.submit_map_choice(tag):
		_map_menu_owner_id = 0
		_map_owner_id = 0
		map_selected_place = tag
		app_state = AppState.AVG
		_step_vm_until_pause(256, true)
		_render_current_state()
		return "map_place_%d" % tag
	map_hovered_place = extra_ui_renderer.hit_test_map(pos, _map_mask(), map_hovered_place)
	_render_current_state()
	return "map_none"


func open_song_select() -> void:
	_clear_song_select_pointer()
	app_state = AppState.SONG_SELECT
	_render_current_state()


func _close_album_picture() -> void:
	# 453530 hides PicturePanel and its thumbnail light together.
	album_viewing_cg = -1
	album_viewing_variant = 0
	album_hovered_slot = -1
	_render_current_state()


func _album_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	if mb.canceled or not is_visible_in_tree() or not _title_focused:
		_album_pressed = {}
		return
	if not mb.pressed:
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var captured := _album_pressed
			_album_pressed = {}
			# 4D8800: only a release inside the captured button emits OnClick.
			if not captured.is_empty() and album_viewing_cg < 0 and extra_ui_renderer.hit_test_album(pos, album_page) == captured:
				handle_logical_click(pos)
		return
	if not _album_pressed.is_empty():
		return
	if album_viewing_cg < 0 and mb.button_index == MOUSE_BUTTON_LEFT:
		var hit := extra_ui_renderer.hit_test_album(pos, album_page)
		if hit.type in ["page", "exit"]:
			_album_pressed = hit
			return
	# Thumbnail and PicturePanel bind OnMouseDown, not OnClick.
	handle_logical_click(pos, mb.button_index)


func open_album_menu() -> void:
	_album_pressed = {}
	album_page = 0
	album_hovered_slot = -1
	album_viewing_cg = -1
	album_viewing_variant = 0
	app_state = AppState.ALBUM_MENU
	_render_current_state()


func open_music_mode() -> void:
	# 45156C initializes the cursor, repeat mode and transport independently.
	music_sel_track = 0
	music_sel_repeat_one = false
	music_sel_repeat_all = false
	_clear_music_pointer()
	_cancel_music_request()
	app_state = AppState.MUSIC_MODE
	_render_current_state()


func _select_music_row(track_idx: int) -> void:
	# 451C54 moves the cursor. 451D4C switches only a currently playing,
	# different source; selecting an idle row does not press Play.
	var row := posmod(track_idx, HyOriginalLayout.MSEL_TOTAL_TRACKS)
	if row == music_sel_track:
		return
	if music_sel_playing:
		play_music_mode_track(row)
	else:
		music_sel_track = row
		_render_current_state()


func _cancel_music_request() -> void:
	_music_request += 1
	if is_instance_valid(_music_source) and _music_source.finished.is_connected(_music_eof):
		_music_source.finished.disconnect(_music_eof)
	_music_source = null
	_music_eof = Callable()
	music_sel_playing = false
	music_sel_elapsed = 0.0


func play_music_mode_track(track_idx: int) -> bool:
	_cancel_music_request()
	music_sel_track = posmod(track_idx, HyOriginalLayout.MSEL_TOTAL_TRACKS)
	# 451CE8 → 4513C0 always plays a non-looping source. The mode at EOF
	# determines what happens next, including toggles made during playback.
	audio_mgr.stop_bgm()
	var bgm_path := _bgm_path(HyOriginalLayout.MSEL_TRACK_IDS[music_sel_track])
	audio_mgr._ensure_players()
	music_sel_playing = true
	if not audio_mgr.play_bgm_file_async(bgm_path, false, _on_music_ready.bind(_music_request)):
		_cancel_music_request()
	_render_current_state()
	return music_sel_playing


func _on_music_ready(wav: AudioStreamWAV, request: int) -> void:
	if request != _music_request or app_state != AppState.MUSIC_MODE:
		return
	if wav == null or audio_mgr.bgm_player.stream != wav:
		_cancel_music_request()
		_render_current_state()
		return
	_music_source = audio_mgr.bgm_player
	_music_eof = _on_music_track_finished.bind(request, audio_mgr._async_generation)
	_music_source.finished.connect(_music_eof)


func _on_music_track_finished(request: int, generation: int) -> void:
	if request != _music_request or app_state != AppState.MUSIC_MODE:
		return
	if generation != audio_mgr._async_generation or _music_source != audio_mgr.bgm_player:
		_cancel_music_request()
		return
	if _music_source.playing:
		return # A queued notification must not end a new playback.
	# 451D4C: mode 1 advances via 451CC8, mode 2 replays this row.
	if music_sel_repeat_all or music_sel_repeat_one:
		play_music_mode_track(music_sel_track + (1 if music_sel_repeat_all else 0))
	else:
		_cancel_music_request()
		_render_current_state()


func close_system_screen() -> void:
	_finish_map_slot_picker()
	_map_save_dialog_owner_id = 0
	if app_state == AppState.CONFIG_MENU:
		if sys_return_state != AppState.MAP_SELECT or config_state.to_dict() != _map_config_before:
			config_state.save_to_sandbox(saves)
			apply_config()
		_map_config_before.clear()
	app_state = sys_return_state
	avg_dirty = true
	_render_current_state()


func _begin_map_slot_picker() -> void:
	_ordinary_slot_picker = Vector2i(save_selected_slot, save_scroll_top)
	save_selected_slot = -1
	save_scroll_top = 0
	save_hovered_id = ""


func _finish_map_slot_picker() -> void:
	if sys_return_state != AppState.MAP_SELECT or app_state not in [AppState.SAVE_MENU, AppState.LOAD_MENU]:
		return
	save_selected_slot = _ordinary_slot_picker.x
	save_scroll_top = _ordinary_slot_picker.y
	save_hovered_id = ""


func _listed_slot_exists(slot: int) -> bool:
	return slot >= 0 and slot < save_slots_meta.size() and bool(save_slots_meta[slot].get("exists", false))


func refresh_save_slots_meta() -> void:
	save_slots_meta.clear()
	for i in range(HyOriginalLayout.SAVE_TOTAL_SLOTS):
		var fname := "SR%02d.sav" % i
		if saves.has_file(fname):
			var raw := saves.read_bytes(fname)
			var parsed := HySaveFormat.parse_slot(engine.codec, raw)
			if bool(parsed.get("ok", false)):
				parsed["exists"] = true
				save_slots_meta.append(parsed)
				continue
		save_slots_meta.append({"exists": false})


func start_musicu_session(song_code: String = "SR01", return_to_avg: bool = false) -> bool:
	if not engine.load_song(song_code):
		return false
	var song_dir := engine.game_dir + "/Song/" + song_code
	musicu_renderer.load_song_visuals(song_dir + "/Song.pak", engine.codec)
	musicu_keysounds_loaded = audio_mgr.preload_keysounds_from_pak(song_dir + "/Key.pak", 64)

	var adp_path := song_dir + "/song.adp"
	if FileAccess.file_exists(adp_path):
		audio_mgr.play_bgm_file_async(adp_path, false)

	engine.musicu.start_session()
	musicu_song_code = song_code
	musicu_return_to_avg = return_to_avg
	musicu_anim_accum = 0.0
	musicu_anim_tick = 0
	app_state = AppState.MUSICU
	musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
	return true


func handle_musicu_key(key_char: String) -> Dictionary:
	if app_state != AppState.MUSICU or engine.musicu == null:
		return {"matched": false}
	var res := engine.musicu.handle_key_press(key_char)
	if bool(res.get("matched", false)):
		var ks := String(res.get("keysound", ""))
		if not ks.is_empty():
			audio_mgr.trigger_keysound(ks)
	musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
	return res


func finish_musicu_session(aborted: bool = false) -> Dictionary:
	var summary := engine.musicu.get_summary() if engine.musicu != null else {}
	summary["aborted"] = aborted
	if not aborted and not musicu_song_code.is_empty():
		if system_data.record_song_score(musicu_song_code, config_state.rank, int(summary.get("score", 0))):
			system_data.save_to_sandbox(engine.codec, saves)
	if engine.musicu != null:
		engine.musicu.is_playing = false
		engine.musicu.is_finished = true
	audio_mgr.stop_bgm()

	if musicu_return_to_avg and engine.vm != null:
		# A completed ADV performance returns final gauge even below 40.
		# Until the native option for a substituted abort result is mapped,
		# retain zero on abort. High-score persistence uses score separately.
		engine.vm.submit_rhythm_result(0 if aborted else int(summary.get("gauge", 0)))
		musicu_return_to_avg = false
		app_state = AppState.AVG
		_step_vm_until_pause(256, true)
		_render_current_state()
	else:
		open_song_select()
	return summary


func _step_vm_until_pause(max_steps: int = 64, skip_waits: bool = false) -> void:
	if engine.vm == null:
		return
	var previous_vm := engine.vm
	var waiting_pc := previous_vm.pc if previous_vm.waiting_click else -1
	for _w in range(8 if skip_waits else 1):
		engine.vm.run_steps(max_steps, false, false)
		if not skip_waits or engine.vm.waiting_click or engine.vm.waiting_choice or engine.vm.waiting_rhythm or engine.vm.waiting_map or engine.vm.halted:
			break
		if engine.vm.wait_timer_ms > 0:
			engine.vm.wait_timer_ms = 0
		else:
			break
	# 436A94 starts a new AUTO countdown at each actual click wait;
	# a player's early manual advance cannot carry elapsed time forward.
	if engine.vm != null and engine.vm.waiting_click and (engine.vm != previous_vm or engine.vm.pc != waiting_pc):
		avg_auto_accum = 0.0
	avg_dirty = true


func _skip_unprotected() -> bool:
	return app_state == AppState.AVG and not avg_menu_open and avg_skip_mode and engine.vm != null and not engine.vm.dispatch_override


func _reveal_cps() -> float:
	if not engine.vm.dispatch_override:
		return config_state.get_typewriter_cps()
	# 427549 / 436178: bypass the user multiplier. 431680 and 431528
	# accumulate 100 units per tick at the AVG 30 Hz timebase (436944).
	var speed := engine.vm.text_speed
	return 3000.0 / maxi(1, int(30000 / speed)) if speed > 0 else 0.0


func _process(delta: float) -> void:
	if _menu_owns_input():
		_tick_menu_win(delta)
		return
	if app_state == AppState.MAP_SELECT:
		# Batch elapsed AVG ticks as a single native update (435AB6).
		_map_tick_accum += delta * 30.0
		var ticks := floori(_map_tick_accum + 0.000001)
		_map_tick_accum -= ticks
		if _map_preview.advance(map_hovered_place, ticks):
			_render_current_state()
		return

	if app_state == AppState.OPENING:
		opening_elapsed += delta
		if opening_mpeg_active and opening_decoder != null:
			opening_frame_accum += delta
			var max_catchup := 3
			while opening_frame_accum >= opening_frame_interval and max_catchup > 0:
				opening_frame_accum -= opening_frame_interval
				max_catchup -= 1
				if not _step_opening_mpeg_frame():
					enter_title()
					return
			if opening_elapsed >= opening_duration:
				enter_title()
		else:
			if opening_elapsed >= opening_duration:
				enter_title()
			else:
				_render_current_state()
		return

	if app_state == AppState.ENDING:
		ending_elapsed += delta
		extra_ui_renderer.ending_timeline.step_seconds(delta)
		if extra_ui_renderer.ending_timeline.is_finished:
			finish_ending()
		else:
			_render_current_state()
		return

	if app_state == AppState.MUSICU and engine.musicu != null:
		if config_state.timing_mode == 0 and audio_mgr.bgm_player != null and audio_mgr.bgm_player.playing:
			var audio_pos := audio_mgr.bgm_player.get_playback_position() + AudioServer.get_time_since_last_mix()
			var cur_sec := float(engine.musicu.current_pcm_pos) / float(HyMusicuController.AUDIO_UNITS_PER_SEC)
			if audio_pos > cur_sec:
				engine.musicu.advance_clock(audio_pos - cur_sec)
			else:
				engine.musicu.advance_clock(delta)
		else:
			engine.musicu.advance_clock(delta)
		musicu_anim_accum += delta
		if musicu_anim_accum >= 0.05:
			musicu_anim_accum -= 0.05
			musicu_anim_tick += 1
		musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
		if engine.musicu.is_finished:
			finish_musicu_session(false)
		return

	if app_state == AppState.SONG_SELECT:
		_tick_song_select_hover(delta)
		return

	if app_state == AppState.MUSIC_MODE and music_sel_playing:
		music_sel_elapsed += delta
		_render_current_state()
		return

	if app_state != AppState.AVG:
		return
	if engine.vm == null:
		return

	if _skip_unprotected(): # 4359B8 only cuts voice and SE, not looping ENV.
		if audio_mgr.voice_player != null and audio_mgr.voice_player.playing:
			audio_mgr.stop_voice()
		if audio_mgr.se_player != null and audio_mgr.se_player.playing:
			audio_mgr.stop_se()

	if surface_renderer.is_transition_active():
		avg_transition_elapsed += delta
		surface_renderer.set_transition_progress(avg_transition_elapsed / maxf(0.05, avg_transition_duration))
		avg_dirty = true

	if engine.vm.rain_active:
		avg_rain_time += delta
		avg_dirty = true

	if avg_place_tick >= 0:
		avg_place_tick += 1
		if config_state.place_show == 0 or avg_place_tick >= HySurfaceRenderer.PLACE_HIDE_TICK:
			avg_place_tick = -1
		if avg_place_tick <= 8 or avg_place_tick > 70:
			avg_dirty = true

	if engine.vm.visibility_yield:
		_step_vm_until_pause(64)
	elif engine.vm.wait_timer_ms > 0:
		engine.vm.tick_wait(int(delta * 1000.0))
		if engine.vm.wait_timer_ms == 0:
			_step_vm_until_pause(64)

	var total_chars := engine.vm.message_buffer.length()
	if avg_visible_chars < float(total_chars):
		avg_visible_chars = minf(float(total_chars), avg_visible_chars + delta * _reveal_cps())
		avg_dirty = true

	# Native 4359B8 case 5 returns to dispatch as soon as painting finishes.
	# Do not charge this frame's reveal time to the newly reached AUTO wait.
	var completed_reveal := engine.vm.revealing_text and (avg_visible_chars >= float(total_chars) or _skip_unprotected())
	if completed_reveal:
		_finish_text_reveal()
	avg_anim_accum += delta
	if avg_anim_accum >= 0.05:
		avg_anim_accum -= 0.05
		avg_anim_tick += 1
		if engine.vm.waiting_click or avg_auto_mode or avg_skip_mode:
			avg_dirty = true

	if not completed_reveal and engine.vm.waiting_click and not engine.vm.waiting_choice:
		if avg_skip_mode:
			avg_skip_accum += delta
			if avg_skip_accum >= SKIP_ADVANCE_DELAY:
				avg_skip_accum = 0.0
				advance_or_confirm()
		elif avg_auto_mode and avg_visible_chars >= float(total_chars):
			avg_auto_accum += delta
			if avg_auto_accum >= config_state.get_auto_advance_delay():
				avg_auto_accum = 0.0
				advance_or_confirm()

	if avg_dirty:
		_render_current_state()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode == KEY_F12:
			inspector.visible = not inspector.visible
			return
		if app_state == AppState.MUSICU:
			if ke.keycode == KEY_ESCAPE:
				finish_musicu_session(true)
				return
			var ch := _keycode_to_musicu_char(ke)
			if not ch.is_empty():
				handle_musicu_key(ch)
			return
		_handle_key(ke.keycode)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if not _album_pressed.is_empty() and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_album_pressed = {}
		if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			if _menu_owns_input():
				system_ui_renderer.menu_win.cancel_press()
			if app_state == AppState.TITLE and not title_modal.is_empty():
				_cancel_title_press()
			if not _music_pressed.is_empty():
				_clear_music_pointer(true)
			var canceled_scroll := _cancel_save_pointer()
			if _cancel_config_pointer() or canceled_scroll:
				_render_current_state()
		handle_logical_move(framebuffer.screen_to_logical(mm.position))
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var pos := Vector2i(-1, -1) if mb.canceled else framebuffer.screen_to_logical(mb.position)
		if _menu_owns_input():
			var menu := system_ui_renderer.menu_win
			if mb.canceled or not _title_focused or not is_visible_in_tree():
				menu.cancel_press()
			elif mb.button_index == MOUSE_BUTTON_LEFT:
				if menu.left_button(pos, mb.pressed):
					_render_current_state()
			elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				handle_logical_click(pos, mb.button_index)
			return
		if app_state == AppState.ALBUM_MENU:
			_album_button(pos, mb)
			return
		if app_state == AppState.CONFIG_MENU:
			_config_button(pos, mb)
			return
		if _in_slot_picker():
			_save_pointer_button(pos, mb)
			return
		if app_state == AppState.TITLE:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.canceled:
					_cancel_title_press()
				else:
					_title_button(pos, mb.pressed)
			elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and not mb.canceled and not title_modal.is_empty():
				handle_logical_click(pos, MOUSE_BUTTON_RIGHT)
		elif app_state == AppState.SONG_SELECT:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.canceled:
					_cancel_song_select_pointer()
				else:
					_song_select_button(pos, mb.pressed)
			elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and not mb.canceled:
				enter_title()
		elif app_state == AppState.MUSIC_MODE:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.canceled:
					_clear_music_pointer(true)
				else:
					_music_button(pos, mb.pressed)
			elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and not mb.canceled:
				handle_logical_click(pos, MOUSE_BUTTON_RIGHT)
		elif app_state == AppState.MAP_EXIT:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_map_exit_button(pos, mb.pressed and not mb.canceled)
		elif app_state == AppState.MAP_SELECT and mb.button_index == MOUSE_BUTTON_LEFT:
			_map_button(pos, mb.pressed and not mb.canceled)
		elif mb.pressed and not mb.canceled:
			handle_logical_click(pos, mb.button_index)


func _clear_music_pointer(redraw: bool = false) -> void:
	var dirty := not _music_pressed.is_empty() or not music_sel_hovered.is_empty()
	_music_pressed = {}
	music_sel_hovered = ""
	if redraw and dirty and app_state == AppState.MUSIC_MODE:
		_render_current_state()


func _music_button(pos: Vector2i, down: bool) -> void:
	if not _music_focused or not is_visible_in_tree():
		_clear_music_pointer()
		return
	var captured := _music_pressed
	if (down and not captured.is_empty()) or (not down and captured.is_empty()):
		return
	# 451694 assigns the same OnClick to all 19 rows. Keep the row index
	# as well as the action ID: 4D8800 releases only the captured component.
	var hit := extra_ui_renderer.hit_test_music_sel(pos)
	_music_pressed = hit if down and hit.type != "none" else {}
	music_sel_hovered = String(hit.get("id", ""))
	if not down and hit == captured:
		handle_logical_click(pos)
	else:
		_render_current_state()


func _clear_song_select_pointer() -> bool:
	var dirty := not song_sel_hovered.is_empty() or not _song_select_pressed.is_empty()
	song_sel_hovered = ""
	_song_select_pressed = ""
	_song_select_ticks = 0
	_song_select_tick_fraction = 0.0
	return dirty


func _cancel_song_select_pointer() -> void:
	if _clear_song_select_pointer() and app_state == AppState.SONG_SELECT:
		_render_current_state()


func _set_song_select_hover(hit: String) -> bool:
	if hit == song_sel_hovered:
		return false
	song_sel_hovered = hit
	_song_select_ticks = 0
	_song_select_tick_fraction = 0.0
	return true


func _tick_song_select_hover(delta: float) -> void:
	var period := extra_ui_renderer.song_select_focus_period(song_sel_hovered)
	if not _song_select_pressed.is_empty() or period <= HyExtraUiRenderer.SONG_FOCUS_FRAME_TICKS:
		return
	# Keep this presentation clock separate from paused AVG. One authored
	# animation count is one tick of the port's 30 Hz panel timebase.
	_song_select_tick_fraction += delta * 30.0
	var ticks := floori(_song_select_tick_fraction + 0.000001)
	if ticks <= 0:
		return
	_song_select_tick_fraction -= ticks
	var previous := extra_ui_renderer.song_select_focus_frame(song_sel_hovered, _song_select_ticks)
	_song_select_ticks = posmod(_song_select_ticks + ticks, period)
	if extra_ui_renderer.song_select_focus_frame(song_sel_hovered, _song_select_ticks) != previous:
		_render_current_state()


func _song_select_button(pos: Vector2i, down: bool) -> void:
	if not _song_select_focused or not is_visible_in_tree():
		_cancel_song_select_pointer()
		return
	var captured := _song_select_pressed
	if (down and not captured.is_empty()) or (not down and captured.is_empty()):
		return
	var hit := extra_ui_renderer.hit_test_song_select(pos)
	_song_select_pressed = hit if down else ""
	_set_song_select_hover(hit)
	_song_select_ticks = 0
	_song_select_tick_fraction = 0.0
	_render_current_state()
	# Native generic button 4D8800 checks the release inside the captured
	# control before invoking its OnClick; releasing on a sibling is inert.
	if not down and hit == captured:
		_activate_song_select(hit)


func _activate_song_select(action: String) -> String:
	match action:
		"back":
			song_sel_index = posmod(song_sel_index - 1, HyOriginalLayout.SONG_CODES.size())
			_render_current_state()
			return "ssel_back"
		"next":
			song_sel_index = posmod(song_sel_index + 1, HyOriginalLayout.SONG_CODES.size())
			_render_current_state()
			return "ssel_next"
		"play":
			var code := HyOriginalLayout.SONG_CODES[song_sel_index]
			if start_musicu_session(code, false):
				return "ssel_play_" + code
			return "ssel_play_failed"
		"exit":
			enter_title()
			return "ssel_exit"
	return ""


func _cancel_title_press() -> void:
	if title_pressed.is_empty():
		return
	title_pressed = ""
	title_hovered = ""
	surface_renderer.render_title_screen("", "", title_modal)


func _title_button(pos: Vector2i, down: bool) -> void:
	# THyRGBPanel.MouseDown/MouseUp (4D8408/4D8800): capture on left
	# press; only a release inside the captured button invokes OnClick.
	if not _title_focused or not is_visible_in_tree():
		_cancel_title_press()
		return
	var captured := title_pressed
	if (down and not captured.is_empty()) or (not down and captured.is_empty()):
		return # Duplicate press or unpaired release.
	var hit := surface_renderer.hit_test_title(pos, title_modal)
	title_pressed = hit if down else ""
	title_hovered = hit
	surface_renderer.render_title_screen(title_hovered, title_pressed, title_modal)
	_move_title_cursor(pos)
	if not down and hit == captured:
		handle_logical_click(pos)


func _keycode_to_musicu_char(ke: InputEventKey) -> String:
	if ke.unicode >= 32 and ke.unicode < 127:
		return char(ke.unicode).to_lower()
	match ke.keycode:
		KEY_SEMICOLON: return ";"
		KEY_COMMA: return ","
		KEY_PERIOD: return "."
		KEY_SLASH: return "/"
		_:
			if ke.keycode >= KEY_A and ke.keycode <= KEY_Z:
				return char(ke.keycode - KEY_A + 97)
	return ""


func _notification(what: int) -> void:
	if (what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_WM_MOUSE_EXIT, NOTIFICATION_EXIT_TREE]
			or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree())):
		_album_pressed = {}
		if _menu_owns_input():
			system_ui_renderer.menu_win.cancel_press()
	match what:
		NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_title_focused = true
			_song_select_focused = true
			_music_focused = true
		NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_song_select_focused = false
			_music_focused = false
			_clear_music_pointer(true)
			_cancel_song_select_pointer()
			var canceled_scroll := _cancel_save_pointer()
			if _cancel_config_pointer() or canceled_scroll:
				_render_current_state()
			if app_state == AppState.MAP_EXIT:
				_map_exit_button(Vector2i(-1, -1), false)
			if app_state == AppState.MAP_SELECT:
				_map_button(Vector2i(-1, -1), false)
			_cancel_title_press()
			_title_focused = false
			_hide_title_cursor()
		NOTIFICATION_WM_MOUSE_EXIT, NOTIFICATION_EXIT_TREE:
			_clear_music_pointer(what == NOTIFICATION_WM_MOUSE_EXIT)
			if what == NOTIFICATION_WM_MOUSE_EXIT:
				_cancel_song_select_pointer()
			else:
				_clear_song_select_pointer()
			var was_dragging := _cancel_save_pointer()
			was_dragging = _cancel_config_pointer() or was_dragging
			if was_dragging and what == NOTIFICATION_WM_MOUSE_EXIT:
				_render_current_state()
			_cancel_title_press()
			_hide_title_cursor()
		NOTIFICATION_VISIBILITY_CHANGED:
			if not is_visible_in_tree():
				_clear_music_pointer(true)
				_clear_song_select_pointer()
				if _cancel_save_pointer():
					_render_current_state()
				_cancel_config_pointer()
				_cancel_title_press()
				_hide_title_cursor()


func _hide_title_cursor() -> void:
	if _owns_title_mouse_mode:
		if Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_owns_title_mouse_mode = false
	if surface_renderer != null:
		surface_renderer.move_title_cursor(Vector2i(-1, -1))


func _move_title_cursor(pos: Vector2i) -> void:
	if not _title_focused or not is_visible_in_tree() or not Rect2i(0, 0, 640, 480).has_point(pos):
		_hide_title_cursor()
		return
	var headless := DisplayServer.get_name() == "headless"
	if not headless and not get_window().has_focus():
		_hide_title_cursor()
		return
	if not headless and not _owns_title_mouse_mode and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		return # Another owner controls a captured, confined or hidden pointer.
	if not surface_renderer.move_title_cursor(pos):
		_hide_title_cursor()
		return
	if not headless and not _owns_title_mouse_mode:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		_owns_title_mouse_mode = Input.mouse_mode == Input.MOUSE_MODE_HIDDEN
		if not _owns_title_mouse_mode:
			_hide_title_cursor()


func _in_slot_picker() -> bool:
	return app_state in [AppState.SAVE_MENU, AppState.LOAD_MENU]


func _cancel_save_pointer() -> bool:
	if not _save_scroll_dragging and _save_pressed.is_empty():
		return false
	_save_scroll_dragging = false
	_save_pressed = {}
	save_hovered_id = ""
	return true


func _save_click_target(hit: Dictionary) -> Dictionary:
	if hit.type == "action":
		if save_selected_slot < 0 or save_selected_slot >= save_slots_meta.size() \
				or (app_state == AppState.LOAD_MENU and not _listed_slot_exists(save_selected_slot)):
			return {}
		# Save and Load share the same rectangle. Never dispatch a pending
		# action on a different slot, VM, or dialog after a state change.
		return {"type": "action", "mode": app_state, "origin": sys_return_state,
			"slot": save_selected_slot, "vm": engine.vm.get_instance_id() if engine.vm != null else 0}
	return hit if hit.type in ["close", "scroll_up", "scroll_down"] else {}


func _save_pointer_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	if mb.canceled or not _title_focused or not is_visible_in_tree():
		if _cancel_save_pointer():
			_render_current_state()
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		if mb.pressed and mb.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if not _save_pressed.is_empty():
				_cancel_save_pointer()
			handle_logical_click(pos, mb.button_index)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_MIDDLE and _save_pressed.is_empty() and not _save_scroll_dragging:
			# 444578 SaveDataMouseDown ignores the button; 4D87E0 forwards
			# raw middle down. Never arm an OnClick action or the rail here.
			if system_ui_renderer.hit_test_save_load(pos, save_scroll_top, app_state == AppState.SAVE_MENU).type == "slot":
				handle_logical_click(pos, MOUSE_BUTTON_MIDDLE) # Existing map guards still apply.
		return
	var hit := system_ui_renderer.hit_test_save_load(pos, save_scroll_top, app_state == AppState.SAVE_MENU)
	if mb.pressed:
		if _save_scroll_dragging or not _save_pressed.is_empty():
			return
		# TSaveMenu binds rows and rail to OnMouseDown, buttons to OnClick.
		if hit.type in ["scroll_thumb", "scroll_track"]:
			_start_save_scroll_drag(pos)
		elif hit.type == "slot":
			handle_logical_click(pos)
		else:
			_save_pressed = _save_click_target(hit)
			if not _save_pressed.is_empty():
				save_hovered_id = _save_pressed.type
				_render_current_state()
		return
	var captured := _save_pressed
	if not _cancel_save_pointer():
		return
	# 4D8800: only release inside the originally captured button fires.
	# Reuse the logical click path for all existing map and slot guards.
	save_hovered_id = String(hit.type)
	_render_current_state()
	if not captured.is_empty() and captured == _save_click_target(hit):
		handle_logical_click(pos)


func _start_save_scroll_drag(pos: Vector2i) -> bool:
	var hit := system_ui_renderer.hit_test_save_load(pos, save_scroll_top, app_state == AppState.SAVE_MENU)
	if hit.get("type") not in ["scroll_thumb", "scroll_track"]:
		return false
	_save_scroll_dragging = true
	_update_save_scroll_drag(pos)
	return true


func _update_save_scroll_drag(pos: Vector2i) -> void:
	if pos.x < 0 or pos.y < 0:
		return # Outside the logical viewport: no spurious jump to the top.
	var next := system_ui_renderer.save_layout.scroll_top_at_y(pos.y)
	if next != save_scroll_top or save_hovered_id != "scroll_thumb":
		save_scroll_top = next
		save_hovered_id = "scroll_thumb"
		_render_current_state()


func _cancel_config_pointer() -> bool:
	if _config_slider_capture.is_empty() and _config_pressed.is_empty():
		return false
	_config_slider_capture = ""
	_config_pressed = {}
	cfg_hovered_id = ""
	return true


func _config_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	if not is_visible_in_tree() or not _title_focused or mb.canceled:
		if _cancel_config_pointer():
			_render_current_state()
		return
	if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		handle_logical_click(pos, MOUSE_BUTTON_RIGHT)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if not mb.pressed:
		if not _config_slider_capture.is_empty():
			_cancel_config_pointer()
			_render_current_state()
			return # A slider release never invokes a button underneath it.
		var captured := _config_pressed
		_config_pressed = {}
		# 4D8800: only an in-bounds release on the captured OnClick target.
		# Compare the full hit; left and right arrows share one setting id.
		if not captured.is_empty():
			if system_ui_renderer.hit_test_config(pos) == captured:
				handle_logical_click(pos)
			if app_state == AppState.CONFIG_MENU:
				handle_logical_move(pos)
		return
	if not _config_pressed.is_empty() or not _config_slider_capture.is_empty():
		return
	var hit := system_ui_renderer.hit_test_config(pos)
	match hit.type:
		"button", "slider_step":
			_config_pressed = hit
		"slider_set":
			# 4D87C8 captures on MouseDown; 4D82E4 translates held movement.
			_config_slider_capture = String(hit["id"])
			_update_config_slider_drag(pos)


func _update_config_slider_drag(pos: Vector2i) -> void:
	if pos.x < 0 or pos.y < 0:
		return
	var sid := _config_slider_capture
	var val := system_ui_renderer.config_slider_value_at(sid, pos.x)
	var changed := val >= 0 and val != config_state.get_slider_value(sid)
	if changed:
		config_state.set_slider_value(sid, val)
		apply_config()
	if changed or cfg_hovered_id != sid:
		cfg_hovered_id = sid
		_render_current_state()


func handle_logical_move(logical_pos: Vector2i) -> void:
	if not _config_slider_capture.is_empty():
		_update_config_slider_drag(logical_pos)
		return
	if _save_scroll_dragging:
		_update_save_scroll_drag(logical_pos)
		return
	if app_state == AppState.MAP_EXIT:
		var hit := surface_renderer.hit_test_map_exit(logical_pos)
		if not _map_exit_sent and _map_exit_pressed.is_empty() and hit != _map_exit_hover:
			_map_exit_hover = hit
			_render_current_state()
		return
	if _menu_owns_input():
		if system_ui_renderer.menu_win.set_hovered(system_ui_renderer.hit_test_menu_win(logical_pos)):
			_render_current_state()
		return
	if app_state == AppState.OPENING:
		if not opening_mpeg_active:
			extra_ui_renderer.render_opening_frame(opening_elapsed, opening_duration)
	elif app_state == AppState.ENDING:
		extra_ui_renderer.render_ending_frame(ending_elapsed, ending_duration)
	elif app_state == AppState.TITLE:
		var hit := surface_renderer.hit_test_title(logical_pos, title_modal)
		if title_pressed.is_empty() and hit != title_hovered:
			title_hovered = hit
			surface_renderer.render_title_screen(title_hovered, title_pressed, title_modal)
		_move_title_cursor(logical_pos)
	elif app_state == AppState.AVG:
		var st := build_avg_render_state()
		var hit := surface_renderer.hit_test_avg(logical_pos, st)
		var new_btn := String(hit.get("id", "")) if String(hit.get("type", "")) == "button" else ""
		var changed := false
		if new_btn != avg_hovered_btn:
			avg_hovered_btn = new_btn
			changed = true
		if String(hit.get("type", "")) == "choice":
			var idx := int(hit.get("index", 0))
			if idx != avg_selected_choice:
				avg_selected_choice = idx
				changed = true
		if changed:
			avg_dirty = true
			_render_current_state()
	elif app_state == AppState.SAVE_MENU or app_state == AppState.LOAD_MENU:
		if not _save_pressed.is_empty():
			return
		var h := system_ui_renderer.hit_test_save_load(logical_pos, save_scroll_top, app_state == AppState.SAVE_MENU)
		var hid := String(h.get("type", ""))
		if hid != save_hovered_id:
			save_hovered_id = hid
			_render_current_state()
	elif app_state == AppState.CONFIG_MENU:
		if not _config_pressed.is_empty():
			return
		var h := system_ui_renderer.hit_test_config(logical_pos)
		var hid := String(h.get("id", ""))
		if hid != cfg_hovered_id:
			cfg_hovered_id = hid
			_render_current_state()
	elif app_state == AppState.MAP_SELECT:
		if _map_pressed >= 0:
			return
		var p := extra_ui_renderer.hit_test_map(logical_pos, _map_mask(), map_hovered_place)
		if p != map_hovered_place:
			map_hovered_place = p
			_render_current_state()
	elif app_state == AppState.SONG_SELECT:
		if _song_select_pressed.is_empty() and _song_select_focused and is_visible_in_tree():
			if _set_song_select_hover(extra_ui_renderer.hit_test_song_select(logical_pos)):
				_render_current_state()
	elif app_state == AppState.ALBUM_MENU and album_viewing_cg < 0 and _album_pressed.is_empty():
		var ah := extra_ui_renderer.hit_test_album(logical_pos, album_page)
		var hs := -1
		if String(ah.get("type", "")) == "thumb" and not extra_ui_renderer.get_album_unlocked_variants(
				int(ah["cg_idx"]), system_data.unlocked_cgs).is_empty():
			hs = int(ah["slot"])
		if hs != album_hovered_slot:
			album_hovered_slot = hs
			_render_current_state()
	elif app_state == AppState.MUSIC_MODE:
		if not _music_pressed.is_empty() or not _music_focused or not is_visible_in_tree():
			return
		var mh := extra_ui_renderer.hit_test_music_sel(logical_pos)
		var hid := String(mh.get("id", "")) if String(mh.get("type", "")) == "action" else ""
		if hid != music_sel_hovered:
			music_sel_hovered = hid
			_render_current_state()


func handle_logical_click(logical_pos: Vector2i, button: int = MOUSE_BUTTON_LEFT) -> String:
	if app_state == AppState.MAP_EXIT:
		if button != MOUSE_BUTTON_LEFT or not _map_exit_pressed.is_empty():
			return ""
		_map_exit_button(logical_pos, true)
		return _map_exit_button(logical_pos, false)
	if _menu_owns_input():
		var menu := system_ui_renderer.menu_win
		# While sliding, do not fall through to the underlying AVG or map input.
		if not menu.is_ready():
			return ""
		if button == MOUSE_BUTTON_RIGHT:
			menu.begin_close()
			_render_current_state()
			return "menu_close"
		if button == MOUSE_BUTTON_LEFT:
			var action := system_ui_renderer.hit_test_menu_win(logical_pos)
			if not action.is_empty() and menu.begin_close(action):
				_render_current_state()
				return "menu_" + action
		return ""
	if app_state == AppState.OPENING:
		enter_title()
		return "opening_skip"
	if app_state == AppState.ENDING:
		finish_ending()
		return "ending_skip"
	if app_state == AppState.TITLE:
		if _title_exit_sent:
			return ""
		if button == MOUSE_BUTTON_RIGHT and title_modal != "":
			title_modal = ""
			surface_renderer.render_title_screen(title_hovered, "", title_modal)
			return "modal_cancel"
		if button != MOUSE_BUTTON_LEFT or (not title_modal.is_empty() and not title_pressed.is_empty()):
			return ""
		var hit := surface_renderer.hit_test_title(logical_pos, title_modal)
		if title_modal == "":
			_cancel_title_press()
			return _activate_title_action(hit)
		elif title_modal == "side":
			if hit == "dacapo" or hit == "alfine":
				if start_side(hit):
					return "start_" + hit
				return "locked_" + hit
		elif title_modal == "exit":
			if hit == "no":
				title_modal = ""
				surface_renderer.render_title_screen(title_hovered, "", title_modal)
				return "exit_cancel"
			elif hit == "yes":
				# 4433A4 posts event 10; 41FC88 ends the game loop.
				# The host owns teardown, including return to the launcher.
				_title_exit_sent = true
				exit_requested.emit()
				return "exit_confirm"
		return hit

	elif app_state == AppState.AVG:
		if button == MOUSE_BUTTON_WHEEL_UP:
			open_backlog()
			return "open_backlog"
		if button == MOUSE_BUTTON_RIGHT:
			_open_menu_win()
			return "menu_open"
		if not avg_mes_visible:
			avg_mes_visible = true
			avg_dirty = true
			_render_current_state()
			return "restore_mes"
		var st := build_avg_render_state()
		var hit := surface_renderer.hit_test_avg(logical_pos, st)
		match String(hit.get("type", "")):
			"button":
				var bid := String(hit.get("id", ""))
				if bid == "hide":
					avg_mes_visible = false
				elif bid == "auto":
					avg_auto_mode = not avg_auto_mode
					if avg_auto_mode: avg_skip_mode = false
				elif bid == "skip":
					avg_skip_mode = not avg_skip_mode
					if avg_skip_mode: avg_auto_mode = false
				avg_dirty = true
				_render_current_state()
				return "btn_" + bid
			"choice":
				var cidx := int(hit.get("index", 0))
				avg_selected_choice = cidx
				engine.vm.submit_choice(cidx)
				_step_vm_until_pause(256, true)
				_render_current_state()
				return "choice_%d" % cidx
			"advance":
				advance_or_confirm()
				return "advance"

	elif app_state == AppState.SAVE_MENU or app_state == AppState.LOAD_MENU:
		if button == MOUSE_BUTTON_RIGHT:
			close_system_screen()
			return "save_close"
		if button == MOUSE_BUTTON_WHEEL_UP:
			save_scroll_top = maxi(0, save_scroll_top - 1)
			_render_current_state()
			return "scroll_up"
		if button == MOUSE_BUTTON_WHEEL_DOWN:
			save_scroll_top = mini(HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS, save_scroll_top + 1)
			_render_current_state()
			return "scroll_down"
		if _save_scroll_dragging or (sys_return_state == AppState.MAP_SELECT and button != MOUSE_BUTTON_LEFT):
			return "action_noop"
		if button == MOUSE_BUTTON_LEFT and _start_save_scroll_drag(logical_pos):
			_cancel_save_pointer() # This entry point represents a complete click.
			_render_current_state()
			return "scroll_track"
		var h := system_ui_renderer.hit_test_save_load(logical_pos, save_scroll_top, app_state == AppState.SAVE_MENU)
		match String(h.get("type", "")):
			"slot":
				var slot := int(h.get("slot", -1))
				if sys_return_state == AppState.MAP_SELECT and app_state == AppState.LOAD_MENU and not _listed_slot_exists(slot):
					return "action_noop"
				save_selected_slot = clampi(slot, 0, HyOriginalLayout.SAVE_TOTAL_SLOTS - 1)
				_render_current_state()
				return "select_slot_%d" % save_selected_slot
			"scroll_up":
				save_scroll_top = maxi(0, save_scroll_top - 1)
				_render_current_state()
				return "scroll_up"
			"scroll_down":
				save_scroll_top = mini(HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS, save_scroll_top + 1)
				_render_current_state()
				return "scroll_down"
			"action":
				var selected := save_selected_slot
				if selected < 0 or selected >= HyOriginalLayout.SAVE_TOTAL_SLOTS:
					return "action_noop"
				if app_state == AppState.SAVE_MENU:
					if save_slot(selected) == OK:
						refresh_save_slots_meta()
						if sys_return_state == AppState.MAP_SELECT:
							close_system_screen()
						else:
							_render_current_state()
						return "saved_slot_%d" % selected
				elif (sys_return_state != AppState.MAP_SELECT or _listed_slot_exists(selected)) and load_slot(selected):
					return "loaded_slot_%d" % selected
				return "action_noop"
			"close":
				close_system_screen()
				return "save_close"

	elif app_state == AppState.CONFIG_MENU:
		if button == MOUSE_BUTTON_RIGHT:
			close_system_screen()
			return "cfg_exit"
		if button != MOUSE_BUTTON_LEFT or not _config_slider_capture.is_empty() or not _config_pressed.is_empty():
			return ""
		var h := system_ui_renderer.hit_test_config(logical_pos)
		match String(h.get("type", "")):
			"button":
				var grp := String(h.get("group", ""))
				if grp == "action":
					var act := String(h.get("val", ""))
					if act == "sys_default":
						config_state.reset_system_defaults()
					elif act == "adv_default":
						config_state.reset_adv_defaults()
					elif act == "music_default":
						config_state.reset_music_defaults()
					elif act == "exit":
						close_system_screen()
						return "cfg_exit"
					apply_config()
					_render_current_state()
					return "cfg_" + act
				else:
					config_state.set_group_value(grp, int(h.get("val", 0)))
					apply_config()
					_render_current_state()
					return "cfg_" + String(h.get("id", ""))
			"slider_step":
				var sid := String(h.get("id", ""))
				var delta := int(h.get("delta", 0))
				if sid == "auto_delay":
					config_state.step_auto_delay(delta)
				else:
					config_state.set_slider_value(sid, config_state.get_slider_value(sid) + delta)
				apply_config()
				_render_current_state()
				return "cfg_slider_" + sid
			"slider_set":
				var sid := String(h.get("id", ""))
				config_state.set_slider_value(sid, int(h.get("value", 0)))
				apply_config()
				_render_current_state()
				return "cfg_slider_" + sid

	elif app_state == AppState.BACKLOG:
		if button == MOUSE_BUTTON_RIGHT:
			close_system_screen()
			return "backlog_close"
		if button == MOUSE_BUTTON_WHEEL_UP:
			backlog_scroll = maxi(0, backlog_scroll - 1)
			_render_current_state()
			return "backlog_up"
		if button == MOUSE_BUTTON_WHEEL_DOWN:
			var max_s := maxi(0, _backlog_count() - 8)
			backlog_scroll = mini(max_s, backlog_scroll + 1)
			_render_current_state()
			return "backlog_down"
		var bh := system_ui_renderer.hit_test_backlog(logical_pos)
		if bh == "up":
			backlog_scroll = maxi(0, backlog_scroll - 1)
			_render_current_state()
			return "backlog_up"
		elif bh == "down":
			var max_s := maxi(0, _backlog_count() - 8)
			backlog_scroll = mini(max_s, backlog_scroll + 1)
			_render_current_state()
			return "backlog_down"
		elif bh == "close":
			close_system_screen()
			return "backlog_close"

	elif app_state == AppState.MAP_SELECT:
		if button == MOUSE_BUTTON_RIGHT and _try_open_map_menu():
			return "menu_open"
		# Direct scripted clicks represent a complete gesture.
		if button != MOUSE_BUTTON_LEFT or _map_pressed >= 0:
			return "map_none"
		_map_button(logical_pos, true)
		return _map_button(logical_pos, false)

	elif app_state == AppState.SONG_SELECT:
		if button == MOUSE_BUTTON_RIGHT:
			enter_title()
			return "ssel_exit"
		if button == MOUSE_BUTTON_LEFT and _song_select_pressed.is_empty():
			return _activate_song_select(extra_ui_renderer.hit_test_song_select(logical_pos))
		return ""

	elif app_state == AppState.ALBUM_MENU:
		if not _album_pressed.is_empty() or not Rect2i(0, 0, 640, 480).has_point(logical_pos):
			return ""
		# 4D8408/4D4BF0 forward raw mouse buttons, unlike wheel (4D8E38).
		# Keep the existing right-back shortcut; 453760 just advances on down.
		if button not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			return ""
		if album_viewing_cg >= 0:
			var variants := extra_ui_renderer.get_album_unlocked_variants(album_viewing_cg, system_data.unlocked_cgs)
			if button != MOUSE_BUTTON_RIGHT and album_viewing_variant + 1 < variants.size():
				album_viewing_variant += 1
				_render_current_state()
				return "album_variant_%d" % album_viewing_variant
			_close_album_picture()
			return "album_close_cg"
		if button == MOUSE_BUTTON_RIGHT:
			enter_title()
			return "album_exit"
		var ah := extra_ui_renderer.hit_test_album(logical_pos, album_page)
		if button != MOUSE_BUTTON_LEFT and ah.type != "thumb":
			return ""
		match String(ah.get("type", "")):
			"page":
				album_page = int(ah.get("page", 0))
				album_hovered_slot = -1
				_render_current_state()
				return "album_page_%d" % album_page
			"thumb":
				var slot := int(ah["cg_idx"])
				if extra_ui_renderer.get_album_unlocked_variants(slot, system_data.unlocked_cgs).is_empty():
					return ""
				album_viewing_cg = slot
				album_viewing_variant = 0
				_render_current_state()
				return "album_view_%d" % album_viewing_cg
			"exit":
				enter_title()
				return "album_exit"
		return ""

	elif app_state == AppState.MUSIC_MODE:
		if button == MOUSE_BUTTON_RIGHT:
			enter_title()
			return "music_exit"
		var mh := extra_ui_renderer.hit_test_music_sel(logical_pos)
		match String(mh.get("type", "")):
			"track":
				var tidx := int(mh.get("index", 0))
				_select_music_row(tidx)
				return "music_track_%d" % tidx
			"action":
				var aid := String(mh.get("id", ""))
				match aid:
					"play":
						play_music_mode_track(music_sel_track)
					"stop":
						_cancel_music_request()
						audio_mgr.stop_bgm()
						_render_current_state()
					"prev":
						_select_music_row(music_sel_track - 1)
					"next":
						_select_music_row(music_sel_track + 1)
					"repeat_one":
						music_sel_repeat_one = not music_sel_repeat_one
						if music_sel_repeat_one: music_sel_repeat_all = false
						_render_current_state()
					"repeat_all":
						music_sel_repeat_all = not music_sel_repeat_all
						if music_sel_repeat_all: music_sel_repeat_one = false
						_render_current_state()
					"exit":
						enter_title()
				return "music_" + aid
		return ""
	return ""


## All root-title activations dispatch through the same action path. Ranking
## routes are not implemented in the port, and do not acquire side effects here.
func _activate_title_action(action: String) -> String:
	match action:
		"start":
			if engine.profile != null and not engine.profile.should_show_title_side_selector(system_data.sys_global_flags):
				return "start_dacapo" if start_side("dacapo") else "start_failed"
			title_modal = "side"
			title_hovered = "dacapo"
			surface_renderer.render_title_screen(title_hovered, "", title_modal)
			return "open_side"
		"load":
			open_load_menu(AppState.TITLE)
			return "open_load"
		"album":
			open_album_menu()
			return "open_album"
		"music":
			open_music_mode()
			return "open_music"
		"free_play":
			open_song_select()
			return "open_song_select"
		"config":
			open_config_menu(AppState.TITLE)
			return "open_config"
		"exit":
			title_modal = "exit"
			title_hovered = "no"
			surface_renderer.render_title_screen(title_hovered, "", title_modal)
			return "open_exit"
	return action


func _menu_win_runtime_disabled() -> int:
	var disabled := HySystemUiRenderer.MenuWin.NO_RUNTIME_RESTRICTIONS
	var vm := engine.vm
	# SR.exe 004352D4 / 004371A0. Only map states that the port can identify
	# directly: timer (2), reveal/visibility yield (5), and ready choice (8).
	# In particular, a generic renderer transition is not a native phase ID.
	if vm != null and not vm.waiting_map:
		if vm.wait_timer_ms > 0 or vm.revealing_text or vm.visibility_yield:
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_DURING_SCRIPT_PAUSE
		elif vm.waiting_choice and not vm.active_choices.is_empty():
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_SKIP_AUTO
	# Native overlay bit 0 (00435360). This is the user-facing message hide,
	# not a script update to vm.message_visible.
	if not avg_mes_visible:
		disabled |= HySystemUiRenderer.MenuWin.BLOCK_MESSAGE_ACTIONS
	return disabled


func _menu_owns_input() -> bool:
	return avg_menu_open and app_state in [AppState.AVG, AppState.MAP_SELECT]


func _stable_map_wait(vm: SR01ScriptVM) -> bool:
	return vm != null and vm.waiting_map and not vm.halted \
		and not vm.waiting_rhythm and not vm.waiting_click and not vm.waiting_choice \
		and vm.wait_timer_ms == 0 and not vm.revealing_text and not vm.visibility_yield


func _owns_stable_map_wait(vm: SR01ScriptVM) -> bool:
	return _stable_map_wait(vm) and _map_owner_id == vm.get_instance_id()


func _owns_map_menu_wait(vm: SR01ScriptVM) -> bool:
	return _stable_map_wait(vm) and _map_menu_owner_id == vm.get_instance_id()


func _try_open_map_menu() -> bool:
	if app_state != AppState.MAP_SELECT or avg_menu_open or not _owns_map_menu_wait(engine.vm):
		return false
	# Drop pointer ownership before the modal takes capture. The player's
	# pending VM and saved map identity are independent of this gesture.
	_map_pressed = -1
	map_hovered_place = -1
	_map_preview = HyExtraUiRenderer.MapPreview.new()
	_map_tick_accum = 0.0
	_open_menu_win()
	return true


func _open_menu_win() -> void:
	var disabled := _menu_win_runtime_disabled()
	if app_state == AppState.MAP_SELECT:
		# Phase 11: Save/Load/Config/Title/Exit. Exit confirmation must
		# stay on the map, unlike the current AVG-to-title implementation.
		disabled = HySystemUiRenderer.MenuWin.BLOCK_MESSAGE_ACTIONS
		if not _owns_stable_map_wait(engine.vm) or not surface_renderer.prepare_map_exit(engine.get_dfm_form("TExitUnit")):
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_EXIT
		if not _can_checkpoint_map(engine.vm):
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_SAVE
	avg_menu_open = true
	_avg_menu_tick_accum = 0.0
	system_ui_renderer.menu_win.open(false, disabled)
	_render_current_state()


func _tick_menu_win(delta: float) -> void:
	var menu := system_ui_renderer.menu_win
	var frame_seconds := HySystemUiRenderer.MenuWin.FRAME_SECONDS
	_avg_menu_tick_accum += delta
	var redraw := false
	while _avg_menu_tick_accum + 0.000001 >= frame_seconds:
		_avg_menu_tick_accum -= frame_seconds
		redraw = menu.advance_tick() or redraw
		if menu.phase == HySystemUiRenderer.MenuWin.Phase.CLOSED:
			avg_menu_open = false
			var action := menu.take_completed_action()
			if action.is_empty():
				_render_current_state()
			else:
				_execute_menu_win_action(action)
			return
	if redraw:
		_render_current_state()


func _execute_menu_win_action(action_id: String) -> String:
	avg_menu_open = false
	match action_id:
		"hide":
			avg_mes_visible = false
			_render_current_state()
		"skip":
			avg_skip_mode = not avg_skip_mode
			if avg_skip_mode: avg_auto_mode = false
			_render_current_state()
		"auto":
			avg_auto_mode = not avg_auto_mode
			if avg_auto_mode: avg_skip_mode = false
			_render_current_state()
		"backlog":
			open_backlog()
		"save":
			open_save_menu(app_state)
		"load":
			open_load_menu(app_state)
		"config":
			open_config_menu(app_state)
		"title":
			enter_title()
		"exit":
			if app_state == AppState.MAP_SELECT:
				# 435DF1: after MenuWin has closed, show TExitUnit immediately.
				if _owns_stable_map_wait(engine.vm) and surface_renderer.prepare_map_exit(engine.get_dfm_form("TExitUnit")):
					_map_exit_hover = ""
					_map_exit_pressed = ""
					_map_exit_sent = false
					app_state = AppState.MAP_EXIT
				_render_current_state()
				return "menu_exit"
			enter_title()
			title_modal = "exit"
			title_hovered = "no"
			_render_current_state()
	return "menu_" + action_id


# 42F1BC/DC -> 437928: No only dismisses the overlay. Yes asks the host
# to end this session once; never quit an embedding process from the player.
func _map_exit_button(pos: Vector2i, down: bool) -> String:
	if app_state != AppState.MAP_EXIT or _map_exit_sent:
		return ""
	var hit := surface_renderer.hit_test_map_exit(pos)
	var armed := _map_exit_pressed
	if down and not armed.is_empty():
		return ""
	_map_exit_hover = hit
	_map_exit_pressed = hit if down else ""
	if not down and not armed.is_empty() and hit == armed:
		if hit == "yes":
			_map_exit_sent = true
			_render_current_state()
			exit_requested.emit()
			return "exit_confirm"
		app_state = AppState.MAP_SELECT
		_render_current_state()
		return "exit_cancel"
	_render_current_state()
	return ""


func _finish_text_reveal() -> void:
	avg_visible_chars = float(engine.vm.message_buffer.length())
	engine.vm.revealing_text = false
	_step_vm_until_pause(256)


func advance_or_confirm() -> void:
	if app_state != AppState.AVG or engine.vm == null or avg_menu_open:
		return
	if engine.vm.waiting_choice:
		engine.vm.submit_choice(avg_selected_choice)
		_step_vm_until_pause(256, true)
		_render_current_state()
		return
	if engine.vm.revealing_text:
		if engine.vm.dispatch_override: # 4359B8 ignores the transient advance flag.
			return
		# A reveal press cannot also consume the ensuing 0x49.
		_finish_text_reveal()
		_render_current_state()
		return
	var total_chars := engine.vm.message_buffer.length()
	if avg_visible_chars < float(total_chars):
		avg_visible_chars = float(total_chars)
		avg_dirty = true
		_render_current_state()
		return
	if engine.vm.waiting_click:
		engine.vm.resume_click()
		_step_vm_until_pause(256, true)
		_render_current_state()


func _handle_key(keycode: int) -> void:
	if app_state == AppState.MAP_EXIT:
		return # 43507C: modal depth 2 only routes keys to an active MenuWin.
	if _menu_owns_input():
		if keycode == KEY_ESCAPE and system_ui_renderer.menu_win.begin_close():
			_render_current_state()
		return
	if app_state == AppState.MAP_SELECT:
		if keycode == KEY_ESCAPE:
			_try_open_map_menu()
		return
	if app_state == AppState.OPENING:
		enter_title()
		return
	if app_state == AppState.ENDING:
		if keycode == KEY_ESCAPE or keycode == KEY_ENTER or keycode == KEY_SPACE:
			finish_ending()
		return
	if app_state == AppState.TITLE:
		if title_modal.is_empty():
			if not title_pressed.is_empty() and keycode in [KEY_UP, KEY_DOWN, KEY_ENTER, KEY_SPACE, KEY_Z]:
				title_pressed = ""
				surface_renderer.render_title_screen(title_hovered)
			if keycode == KEY_UP or keycode == KEY_DOWN:
				var actions := surface_renderer.get_title_action_ids()
				if not actions.is_empty():
					var focus := actions.find(title_hovered)
					var step := 1 if keycode == KEY_DOWN else -1
					focus = 0 if focus < 0 else clampi(focus + step, 0, actions.size() - 1)
					title_hovered = actions[focus]
					surface_renderer.render_title_screen(title_hovered, "", title_modal)
			elif keycode in [KEY_ENTER, KEY_SPACE, KEY_Z] and surface_renderer.get_title_action_ids().has(title_hovered):
				_activate_title_action(title_hovered)
		elif keycode in [KEY_ENTER, KEY_SPACE, KEY_Z] and title_modal == "side":
			title_pressed = ""
			surface_renderer.render_title_screen(title_hovered, "", title_modal)
			var chosen_side := title_hovered if (title_hovered == "dacapo" or title_hovered == "alfine") else "dacapo"
			start_side(chosen_side)
		elif keycode == KEY_ESCAPE:
			title_modal = ""
			surface_renderer.render_title_screen(title_hovered, "", title_modal)
	elif app_state == AppState.AVG:
		match keycode:
			KEY_ENTER, KEY_SPACE, KEY_Z:
				advance_or_confirm()
			KEY_UP:
				if engine.vm.waiting_choice and engine.vm.active_choices.size() > 0:
					avg_selected_choice = engine.vm.next_choice(avg_selected_choice, -1)
					_render_current_state()
				else:
					open_backlog()
			KEY_DOWN:
				if engine.vm.waiting_choice and engine.vm.active_choices.size() > 0:
					avg_selected_choice = engine.vm.next_choice(avg_selected_choice, 1)
					_render_current_state()
			KEY_A:
				avg_auto_mode = not avg_auto_mode
				_render_current_state()
			KEY_CTRL:
				avg_skip_mode = not avg_skip_mode
				_render_current_state()
			KEY_H:
				avg_mes_visible = not avg_mes_visible
				_render_current_state()
			KEY_ESCAPE:
				_open_menu_win()
	elif app_state == AppState.SAVE_MENU or app_state == AppState.LOAD_MENU or app_state == AppState.CONFIG_MENU:
		if keycode == KEY_ESCAPE:
			close_system_screen()
	elif app_state == AppState.BACKLOG:
		if keycode == KEY_ESCAPE:
			close_system_screen()
		elif keycode == KEY_UP:
			backlog_scroll = maxi(0, backlog_scroll - 1)
			_render_current_state()
		elif keycode == KEY_DOWN:
			var max_s := maxi(0, _backlog_count() - 8)
			backlog_scroll = mini(max_s, backlog_scroll + 1)
			_render_current_state()
	elif app_state == AppState.SONG_SELECT:
		if keycode == KEY_ESCAPE:
			enter_title()
		elif keycode == KEY_LEFT:
			song_sel_index = posmod(song_sel_index - 1, HyOriginalLayout.SONG_CODES.size())
			_render_current_state()
		elif keycode == KEY_RIGHT:
			song_sel_index = posmod(song_sel_index + 1, HyOriginalLayout.SONG_CODES.size())
			_render_current_state()
		elif keycode == KEY_ENTER or keycode == KEY_SPACE:
			start_musicu_session(HyOriginalLayout.SONG_CODES[song_sel_index], false)
	elif app_state == AppState.ALBUM_MENU:
		if keycode == KEY_ESCAPE:
			if album_viewing_cg >= 0:
				_close_album_picture()
			else:
				enter_title()
	elif app_state == AppState.MUSIC_MODE:
		if keycode == KEY_ESCAPE:
			enter_title()


func build_avg_render_state() -> Dictionary:
	return {
		"bg_id": engine.vm.active_bg if engine.vm != null else -2,
		"chars": engine.vm.active_chars if engine.vm != null else [-1, -1, -1],
		"novel_mode": engine.vm.novel_mode if engine.vm != null else false,
		"mes_visible": avg_mes_visible and engine.vm != null and engine.vm.message_visible,
		"message": engine.vm.message_buffer if engine.vm != null else "",
		"visible_chars": int(avg_visible_chars),
		"waiting_click": engine.vm.waiting_click if engine.vm != null else false,
		"choices": engine.vm.active_choices if engine.vm != null else PackedStringArray(),
		"selected_choice": avg_selected_choice,
		"hovered_btn": avg_hovered_btn,
		"auto_mode": avg_auto_mode,
		"skip_mode": avg_skip_mode,
		"anim_tick": avg_anim_tick,
		"auto_anim_tick": avg_anim_tick - _auto_selected_at,
		"skip_anim_tick": avg_anim_tick - _skip_selected_at,
		"place_label_id": engine.vm.place_label_id if engine.vm != null else 0,
		"place_tick": avg_place_tick if config_state.place_show != 0 else -1,
		"date_month": engine.vm.date_month if engine.vm != null else 0,
		"date_day": engine.vm.date_day if engine.vm != null else 0,
		"weekday": engine.vm.get_weekday() if engine.vm != null else 0,
		"time_hour": engine.vm.time_hour if engine.vm != null else -1,
		"time_minute": engine.vm.time_minute if engine.vm != null else -1,
		"rain_active": engine.vm.rain_active if engine.vm != null else false,
		"rain_level": engine.vm.rain_level if engine.vm != null else 0,
		"rain_time": avg_rain_time,
		"effect_mode": config_state.effect_mode,
		"mes_alpha": clampi(int(config_state.mes_alpha * 2.55), 40, 255),
	}


func _render_current_state() -> void:
	if app_state == AppState.TITLE:
		surface_renderer.render_title_screen(title_hovered, title_pressed, title_modal)
	elif app_state == AppState.AVG:
		surface_renderer.render_avg_frame(build_avg_render_state())
		if avg_menu_open:
			system_ui_renderer.render_menu_win()
		avg_dirty = false
	elif app_state == AppState.MUSICU and engine.musicu != null:
		musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
	elif app_state == AppState.SAVE_MENU or app_state == AppState.LOAD_MENU:
		system_ui_renderer.render_save_load(app_state == AppState.SAVE_MENU, save_slots_meta, save_scroll_top, save_selected_slot, save_hovered_id, String(_save_pressed.get("type", "")))
	elif app_state == AppState.CONFIG_MENU:
		system_ui_renderer.render_config(config_state, cfg_hovered_id)
	elif app_state == AppState.BACKLOG:
		surface_renderer.render_avg_frame(build_avg_render_state())
		system_ui_renderer.render_backlog(engine.vm.dialogue_log if engine.vm != null else [],
			backlog_scroll, 8, engine.vm.native_history if engine.vm != null else PackedStringArray())
	elif app_state in [AppState.MAP_SELECT, AppState.MAP_EXIT]:
		extra_ui_renderer.render_map(_map_mask(), map_hovered_place, _map_pressed, _map_preview)
		if app_state == AppState.MAP_EXIT:
			if not _map_exit_sent:
				surface_renderer.render_map_exit(_map_exit_hover, _map_exit_pressed)
		elif avg_menu_open:
			system_ui_renderer.render_menu_win()
	elif app_state == AppState.SONG_SELECT:
		extra_ui_renderer.render_song_select(engine.game_dir, engine.codec, song_sel_index,
			song_sel_hovered, _song_select_ticks, _song_select_pressed)
	elif app_state == AppState.ALBUM_MENU:
		extra_ui_renderer.render_album(album_page, album_hovered_slot, album_viewing_cg, system_data.get_good_end_count(), system_data.get_bad_end_count(), avg_anim_tick, system_data.unlocked_cgs, album_viewing_variant)
	elif app_state == AppState.MUSIC_MODE:
		extra_ui_renderer.render_music_sel(music_sel_track, music_sel_playing, music_sel_repeat_one, music_sel_repeat_all, music_sel_elapsed, music_sel_hovered, String(_music_pressed.get("id", "")))
	elif app_state == AppState.ENDING:
		extra_ui_renderer.render_ending_frame(ending_elapsed, ending_duration)


func _on_vm_dialogue(_speaker: String, text: String) -> void:
	# Positioning redraws existing rows immediately; reveal only the appended run.
	avg_visible_chars = float(maxi(0, engine.vm.message_buffer.length() - text.length())) if engine.vm != null else 0.0
	if engine.vm != null:
		# 436178: skip already active at output starts an instant reveal,
		# unlike skip pressed later. 427549 also handles a leading CP932 8179.
		if engine.vm.dispatch_override and (avg_skip_mode or engine.vm.text_speed == 0 or text.begins_with("【")):
			avg_visible_chars = float(engine.vm.message_buffer.length())
		system_data.mark_line_read(engine.vm.script_id, maxi(0, engine.vm.dialogue_log.size() - 1))
	avg_dirty = true


func _on_vm_choice(_choices: PackedStringArray) -> void:
	avg_selected_choice = 0
	avg_dirty = true


func _on_vm_stage(cmd: String, args: Array) -> void:
	if cmd == "PLACE_LABEL":
		# 00436f58/00433720: only start when enabled and art exists.
		avg_place_tick = 0 if config_state.place_show != 0 and vfs.exists(HySurfaceRenderer.place_path(args[0])) else -1
	elif cmd == "CHARA_COMMIT" and args.size() >= 2:
		_last_committed_stage_state["chars"] = args[1].duplicate()
	elif cmd == "STAGE_DRAW" and args.size() >= 3:
		var next_bg := int(args[0])
		var next_chars: Array = args[1]
		var trans := int(args[2])
		if trans >= 0 and (int(_last_committed_stage_state.get("bg_id", -2)) != next_bg or _last_committed_stage_state.get("chars", []) != next_chars):
			surface_renderer.snapshot_stage_for_transition(_last_committed_stage_state, trans)
			avg_transition_elapsed = 0.0
		_last_committed_stage_state = {"bg_id": next_bg, "chars": next_chars.duplicate()}
		if next_bg >= 500 and system_data.unlock_cg(next_bg - 500):
			system_data.save_to_sandbox(engine.codec, saves)
	avg_dirty = true


static func _audio_position_arg(args: Array, index: int) -> Vector2i:
	# Older producers may supply integer loop/flag values in these slots.
	return args[index] if index < args.size() and args[index] is Vector2i else Vector2i.ZERO


func _bgm_path(id: int) -> String:
	if engine.profile != null:
		return engine.profile.resolve_bgm_file_path(engine.game_dir, id)
	return engine.game_dir.path_join("BGM/Track%02d.bgm" % id)


func _restore_slot_audio() -> void:
	# 420ACA..420B17 resets playback before 4357FE..43587D restores loops.
	# Commit only after validating the entire slot. Never replay script events,
	# consume pending placement, or unlock a track just because it was loaded.
	var vm := engine.vm
	audio_mgr.stop_bgm() # also invalidates late async completions
	audio_mgr.stop_voice()
	audio_mgr.stop_se()
	if vm.active_env_id < 0:
		audio_mgr.stop_env()
	_apply_vm_channel_gains()
	if vm.looping_bgm_id >= 0 and not engine.game_dir.is_empty():
		audio_mgr.play_bgm_file_async(_bgm_path(vm.looping_bgm_id), true, Callable(), true)
	# 43587D passes fade_in=false. A matching buffer cancels a pending
	# stop; a fresh buffer starts at target gain with no saved playhead.
	if vm.active_env_id >= 0:
		audio_mgr.play_env_id(vm.active_env_id, true, vm.active_env_pair)
	audio_mgr.play_rain_pair(vm.rain_audio_id)


func _on_vm_audio(cmd: String, args: Array) -> void:
	if cmd in ["VOICE_PLAY", "SE_ONCE"] and _skip_unprotected(): # 43654C / 43670C
		return
	match cmd:
		"BGM_PLAY":
			if not args.is_empty():
				var bgm_id := int(args[0])
				var bgm_path := _bgm_path(bgm_id)
				var looped := bool(args[1]) if args.size() > 1 else true
				if audio_mgr.play_vm_bgm(bgm_path, looped, args.size() > 2 and bool(args[2])):
					system_data.unlock_bgm(bgm_id)
		"BGM_STOP":
			audio_mgr.stop_vm_bgm(not args.is_empty() and bool(args[0]))
		"BGM_VOLUME", "VOICE_VOLUME", "SE_VOLUME", "ENV_VOLUME":
			_apply_vm_channel_gains()
		"RAIN_PAIR":
			audio_mgr.play_rain_pair(int(args[0]))
		"RAIN_VOLUME":
			audio_mgr.set_rain_gain(config_state.rear_vol, int(args[0]))
		"SE_ONCE":
			if not args.is_empty():
				audio_mgr.play_se_id(int(args[0]), false, _audio_position_arg(args, 1))
		"SE_LOOP":
			if not args.is_empty():
				var loop_f := bool(args[1]) if args.size() > 1 else true
				audio_mgr.play_se_id(int(args[0]), loop_f)
		"SE_STOP":
			audio_mgr.stop_se()
		"VOICE_PLAY":
			if not args.is_empty():
				var sid := engine.vm.script_id if engine.vm != null else 1
				audio_mgr.play_voice_id(int(args[0]), engine.game_dir, sid, null, _audio_position_arg(args, 1))
		"VOICE_STOP":
			audio_mgr.stop_voice()
		"ENV_PLAY":
			if not args.is_empty():
				audio_mgr.play_env_id(int(args[0]), true, _audio_position_arg(args, 2), args.size() > 1 and bool(args[1]))
		"ENV_STOP":
			audio_mgr.stop_env(not args.is_empty() and bool(args[0]))


func _on_vm_scene(script_name: String) -> void:
	if script_name.is_empty():
		push_error("[HyPlayer] VM requested empty scene name")
		return
	# 424238 → 40633C resets the active rows, not the native backlog ring.
	var history := engine.vm.native_history.duplicate() if engine.vm != null else PackedStringArray()
	if not _start_scene(script_name, history):
		push_error("[HyPlayer] VM requested scene '%s' could not be resolved in HySceneTable or Script/" % script_name)


func _on_vm_rhythm(raw_song_param: int) -> void:
	var decoded := engine.profile.decode_rhythm_trigger(raw_song_param) if engine.profile != null else {"song_code": "", "mode": 0}
	var code := String(decoded.get("song_code", ""))
	if code.is_empty() or not FileAccess.file_exists(engine.game_dir + "/Song/" + code + "/Song.pak"):
		push_error("[HyPlayer] Missing rhythm song resource for VM param=%d (decoded='%s'); refusing silent fallback" % [raw_song_param, code])
		return
	start_musicu_session(code, true)


func _on_vm_map() -> void:
	open_map_select()
	_map_owner_id = engine.vm.get_instance_id()
	_map_menu_owner_id = _map_owner_id


func _on_vm_ending(p_ending_id: int) -> void:
	start_ending(p_ending_id, 31)


func _on_vm_movie(movie_id: int) -> void:
	if movie_id == 0:
		start_opening()
	else:
		push_warning("[HyPlayer] Unmapped movie_id=%d requested by VM 0x7A" % movie_id)


func _on_vm_return_title() -> void:
	enter_title()


func _on_vm_bgm_unlocked(track_id: int) -> void:
	if system_data.unlock_bgm(track_id):
		system_data.save_to_sandbox(engine.codec, saves)


# Godot-specific presentation state must never be written to unknown SR10 offsets.
# Bind it to the exact compressed slot; a replaced original save ignores stale data.
const RESUME_FIELDS := [
	"waiting_click", "waiting_choice", "active_choices", "wait_timer_ms",
	"novel_mode", "speaker", "message_buffer", "pending_voice_id", "dialogue_log",
	"str_vars", "place_id", "map_enabled", "bgm_volume_pct", "rain_level",
]


func _map_pin_available() -> bool:
	var pin := surface_renderer.load_surface("SR/MapPoint")
	var size := HyOriginalLayout.MAP_POINT_SIZE
	return pin != null and pin.is_valid() and pin.get_width() == size.x and pin.get_height() == 4 * size.y \
		and pin.image.get_region(Rect2i(Vector2i.ZERO, size)).get_used_rect().has_area()


func _can_checkpoint_map(vm: SR01ScriptVM) -> bool:
	var map_dialog := vm != null and app_state == AppState.SAVE_MENU and sys_return_state == AppState.MAP_SELECT \
		and _map_save_dialog_owner_id == vm.get_instance_id()
	if (app_state != AppState.MAP_SELECT and not map_dialog) or _map_pressed >= 0 or avg_menu_open:
		return false
	if not _owns_stable_map_wait(vm):
		return false
	# Flat waits only. Check the installed script before replacing a slot.
	if not vm.call_frames.is_empty() or vm.stack_base < 0 or vm.stack_base > vm.stack.size():
		return false
	var name := "Script/scr%04d" % vm.script_id
	var image := SR01ScriptVM.new()
	return vm.script_id > 0 and vfs.exists(name) and image.load_script(vfs.read_bytes(name)) \
		and image.script_id == vm.script_id and image.script_checksum == vm.script_checksum and image.code == vm.code \
		and _valid_resume_pc(image, vm.pc) and _valid_resume_pc(image, vm.pc - 2) \
		and image.code.decode_u16(vm.pc - 2) == 0x80 and _map_pin_available()


func save_slot(slot_idx: int) -> Error:
	var vm := engine.vm
	if vm == null or vm.halted or vm.waiting_rhythm or vm.call_stack.size() != vm.call_frames.size():
		return ERR_UNAVAILABLE
	if slot_idx < 0 or slot_idx >= HyOriginalLayout.SAVE_TOTAL_SLOTS or (vm.waiting_map and not _can_checkpoint_map(vm)):
		return ERR_UNAVAILABLE
	# Only cells reachable by a later named return participate in the slot.
	var dormant := PackedInt32Array()
	var high_water := vm.stack.size()
	for depth in vm._named_callers:
		var frame := vm.call_frames[depth - 1]
		high_water = maxi(high_water, frame[4])
	for i in range(vm.stack.size(), high_water):
		if not vm._popped_cells.has(i):
			return ERR_INVALID_DATA
		dormant.append(vm._popped_cells[i])
	var flags_dict := {}
	var numeric_flags := {}
	for fi in range(vm.flags.size()):
		if vm.flags[fi] != 0:
			flags_dict[fi] = vm.flags[fi]
			if vm.flags[fi] != 1:
				numeric_flags[fi] = vm.flags[fi]
	var extra := {
		"script_checksum": vm.script_checksum, "scene_alias": vm.current_scene_alias,
		"bg_id": vm.active_bg, "chars": vm.active_chars,
		"pending_bg": vm.pending_bg, "pending_chars": vm.pending_chars,
		"char_shift": vm._char_shift_mode, "rain_active": vm.rain_active,
		"screen_fx1": vm.screen_fx1, "screen_fx2": vm.screen_fx2,
		"ret_reg": vm.ret_reg, "stack": vm.stack, "stack_base": vm.stack_base,
		"frames": vm.call_frames, "dormant": dormant, "vars": vm.vars,
		"line_idx": vm.dialogue_log.size(),
		"message_visible": vm.message_visible, "novel_mode": vm.novel_mode,
		"place_id": vm.place_id, "place_label_id": vm.place_label_id, "dispatch_override": vm.dispatch_override,
	}
	if vm.waiting_map:
		extra.map_enabled = vm.map_enabled
	for key in HySaveFormat.CHANNEL_FIELDS:
		extra[key] = vm.get(key)
	for key in HySaveFormat.CHANNEL_PAIRS:
		extra[key] = vm.get(key)
	var packed := HySaveFormat.build_slot(engine.codec, vm.date_month, vm.date_day, vm.time_hour, vm.time_minute, vm.rain_intensity, vm.script_id, vm.pc, flags_dict, extra)
	if packed.is_empty():
		return ERR_INVALID_DATA
	var fname := "SR%02d.sav" % slot_idx
	var state := {
		"version": 1, "digest": HySaveFormat.slot_digest(packed), "selected": avg_selected_choice,
		"visible": avg_visible_chars, "numeric_flags": numeric_flags,
		"visibility_yield": vm.visibility_yield, "place_tick": avg_place_tick,
		"revealing_text": vm.revealing_text,
		"extra_vars": vm.vars.slice(64),
		"unset_bg": vm.active_bg == -1, "unset_pending_bg": vm.pending_bg == -1,
	}
	for key in RESUME_FIELDS:
		state[key] = vm.get(key)
	if not vm.native_history.is_empty():
		state.native_history = vm.native_history
	if vm.waiting_map:
		state.version = 2
		state.kind = HySaveFormat.ResumeKind.MAP
		state.hover = map_hovered_place
		state.preview_tag = _map_preview.tag
		state.preview_x = _map_preview.x
		state.preview_visible = _map_preview.visible
		state.tick = _map_tick_accum
		if not _valid_map_companion(state, vm):
			return ERR_INVALID_DATA
	# Publish once, even when only presentation changed. Loading a legacy
	# pair is read-only; migrate it only when the user saves over that slot.
	var checkpoint := HySaveFormat.pack_checkpoint(packed, var_to_bytes(state))
	if checkpoint.is_empty():
		return ERR_INVALID_DATA
	var previous := saves.read_bytes(fname) if saves.has_file(fname) else PackedByteArray()
	var err := _write_checkpoint_file(fname, checkpoint)
	if err == OK and previous.slice(0, 4) == HySaveFormat.SAVE_MAGIC.to_ascii_buffer():
		var old := _companion_name(fname, previous)
		if saves.has_file(old):
			DirAccess.remove_absolute(saves.get_file_path(old))
	return err


static func _companion_name(fname: String, raw: PackedByteArray) -> String:
	return fname + "." + HySaveFormat.slot_digest(raw).hex_encode() + ".urgal"


func _write_checkpoint_file(fname: String, packed: PackedByteArray) -> Error:
	# Never fall back to truncating an existing slot if replacement fails.
	var path := saves.get_file_path(fname)
	# Concurrent players must not truncate one another's staging file.
	var tmp := "%s.%d.%d.%d.tmp" % [path, OS.get_process_id(), get_instance_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var stored := file.store_buffer(packed)
	file.flush()
	var err := file.get_error()
	file.close()
	if stored and err == OK:
		err = _replace_checkpoint_file(tmp, path)
	elif err == OK:
		err = ERR_FILE_CANT_WRITE
	if err != OK:
		DirAccess.remove_absolute(tmp)
	return err


func _replace_checkpoint_file(tmp: String, path: String) -> Error:
	return DirAccess.rename_absolute(tmp, path)


static func _valid_resume_pc(vm: SR01ScriptVM, target: int) -> bool:
	for fn in vm.functions:
		var pos := int(fn.entry_pc)
		var end := mini(int(fn.end_pc), vm.code.size())
		if target < pos or target >= end:
			continue
		while pos + 2 <= end:
			var width := 6 if vm.code.decode_u16(pos) in SR01ScriptVM.IMM32_OPCODES else 2
			if pos + width > end:
				return false
			if pos == target:
				return true
			pos += width
	return false


# V2 augments a native map. Never persist a pointer-down across restart.
static func _valid_map_companion(data: Dictionary, vm: SR01ScriptVM) -> bool:
	if not vm.call_frames.is_empty() or not data.get("kind") is int or data.kind != HySaveFormat.ResumeKind.MAP \
			or data.map_enabled != vm.map_enabled or data.place_id != vm.place_id or data.novel_mode != vm.novel_mode:
		return false
	if not data.get("version") is int or not data.get("place_tick") is int or not is_finite(data.visible) \
			or data.bgm_volume_pct != vm.bgm_volume_pct:
		return false
	for key in ["unset_bg", "unset_pending_bg", "visibility_yield", "revealing_text"]:
		if not data.get(key) is bool:
			return false
	if (data.unset_bg and vm.active_bg not in [-1, -3]) or (data.unset_pending_bg and vm.pending_bg not in [-1, -3]):
		return false
	for k in data.str_vars:
		if not k is int or not data.str_vars[k] is String:
			return false
	for k in data.numeric_flags:
		if vm.flags[k] == 0 or data.numeric_flags[k] == 0:
			return false
	if data.waiting_click or data.waiting_choice or not data.active_choices.is_empty() or data.wait_timer_ms != 0 \
			or data.revealing_text or data.visibility_yield:
		return false
	if not data.get("preview_visible") is bool or not data.get("preview_x") is int \
			or not data.get("tick") is float or not is_finite(data.tick) or data.tick < -0.000001 or data.tick >= 1.0:
		return false
	for tag in [data.get("hover"), data.get("preview_tag")]:
		if not tag is int or tag < -1 or tag >= SR01ScriptVM.MAP_TAG_COUNT:
			return false
		if tag >= 0 and not (vm.effective_map_mask() & (1 << tag)):
			return false
	if data.preview_visible and data.preview_tag < 0:
		return false
	return data.preview_x >= -HyOriginalLayout.MAP_TN_SIZE.x and data.preview_x <= 640


static func _decode_resume_state(encoded: PackedByteArray, raw: PackedByteArray, vm: SR01ScriptVM, version: int) -> Dictionary:
	if encoded.is_empty() or encoded.size() > HySaveFormat.MAX_STATE_SIZE:
		return {}
	var data: Variant = bytes_to_var(encoded)
	if not data is Dictionary or not data.get("digest") is PackedByteArray \
			or not data.get("version") is int or data.version != version or data.digest != HySaveFormat.slot_digest(raw):
		return {}
	for key in RESUME_FIELDS:
		if typeof(data.get(key)) != typeof(vm.get(key)):
			return {}
	if not data.get("numeric_flags") is Dictionary or not data.get("extra_vars") is PackedInt32Array:
		return {}
	if data.extra_vars.size() != vm.vars.size() - 64 or data.map_enabled.size() != vm.map_enabled.size():
		return {}
	if not data.get("selected") is int or not data.get("visible") is float or not is_finite(data.visible):
		return {}
	for k in data.numeric_flags:
		if not k is int or k < 0 or k >= vm.flags.size() or not data.numeric_flags[k] is int:
			return {}
	if data.has("native_history"):
		if not data.native_history is PackedStringArray or data.native_history.size() > HySaveFormat.HISTORY_ROWS:
			return {}
		# A single-byte CP932 character can expand to three UTF-8 bytes.
		for row in data.native_history:
			if row.length() > HySaveFormat.ROW_BYTES - 1 or row.to_utf8_buffer().size() > 3 * (HySaveFormat.ROW_BYTES - 1):
				return {}
	for line in data.dialogue_log:
		if not line is Dictionary:
			return {}
	for enabled in data.map_enabled:
		if not enabled is bool:
			return {}
	return data


func _stage_callers(vm: SR01ScriptVM, parsed: Dictionary) -> bool:
	# 00424498 checks every script header, not just the innermost image.
	# Walk outward: CALL_REL cannot have changed the current image.
	var images := {vm.script_id: vm}
	var child_id := vm.script_id
	for i in range(parsed.frames.size() - 1, -1, -1):
		var frame: PackedInt32Array = parsed.frames[i]
		var sid := frame[0]
		if sid <= 0 or sid > 9999:
			return false
		if not images.has(sid):
			var path := "Script/scr%04d" % sid
			var other := SR01ScriptVM.new()
			if not vfs.exists(path) or not other.load_script(vfs.read_bytes(path)) or other.script_id != sid:
				return false
			images[sid] = other
		var caller: SR01ScriptVM = images[sid]
		var ret := frame[2]
		if (frame[1] & 0xffffffff) != caller.script_checksum or not _valid_resume_pc(caller, ret):
			return false
		# Check instruction boundaries too: a CALL_REL immediate can end in 07 00.
		if ret >= 2 and caller.code.decode_u16(ret - 2) == 7 and _valid_resume_pc(caller, ret - 2):
			if frame[4] <= frame[3]:
				return false
			vm._named_callers[i + 1] = caller._image()
		elif child_id != sid or ret < 6 or caller.code.decode_u16(ret - 6) != 6 or not _valid_resume_pc(caller, ret - 6):
			return false
		child_id = sid
	for frame: PackedInt32Array in parsed.frames:
		vm.call_frames.append(frame)
		vm.call_stack.append(frame[2])
	if vm.has_named_call():
		for i in range(parsed.dormant.size()):
			vm._popped_cells[parsed.stack.size() + i] = parsed.dormant[i]
	return true


func load_slot(slot_idx: int) -> bool:
	if slot_idx < 0 or slot_idx >= HyOriginalLayout.SAVE_TOTAL_SLOTS:
		return false
	var fname := "SR%02d.sav" % slot_idx
	if not saves.has_file(fname):
		return false
	var raw := saves.read_bytes(fname)
	var encoded := PackedByteArray()
	var bare := false
	if raw.slice(0, 4) == HySaveFormat.SAVE_MAGIC.to_ascii_buffer():
		var companion := _companion_name(fname, raw)
		bare = not saves.has_file(companion)
		if not bare:
			encoded = saves.read_bytes(companion)
	else:
		var checkpoint := HySaveFormat.unpack_checkpoint(raw)
		if checkpoint.is_empty():
			return false
		raw = checkpoint.native_slot
		encoded = checkpoint.state
	var parsed := HySaveFormat.parse_slot(engine.codec, raw, bare)
	if not bool(parsed.get("ok", false)) or parsed.halted:
		return false
	# 435684: selection and map waits each owe the caller one answer.
	var native_choice: bool = parsed.resume_kind == HySaveFormat.ResumeKind.CHOICE
	var native_map: bool = parsed.resume_kind == HySaveFormat.ResumeKind.MAP
	if native_choice or native_map:
		if not parsed.pending_result or parsed.stack.size() >= HySaveFormat.STACK_LIMIT:
			return false
	elif parsed.resume_kind != HySaveFormat.ResumeKind.CLICK or parsed.pending_result:
		return false
	var sid := int(parsed.script_id)
	var script_name := "scr%04d" % sid
	if sid <= 0 or not vfs.exists("Script/" + script_name):
		return false

	# Stage in isolation. start_new_game() advances to the first pause and emits
	# events; a reload must do neither, including on a rejected script checksum.
	var vm := SR01ScriptVM.new()
	if not vm.load_script(vfs.read_bytes("Script/" + script_name)) or vm.script_id != sid:
		return false
	vm.script_source = vfs
	if vm.script_checksum != parsed.script_checksum or not _valid_resume_pc(vm, parsed.pc):
		return false
	if native_choice or native_map:
		var site := int(parsed.pc) - 2
		var expected := 0x80 if native_map else 0x78
		if not _valid_resume_pc(vm, site) or vm.code.decode_u16(site) != expected:
			return false
	if not _stage_callers(vm, parsed):
		return false
	vm.pc = parsed.pc
	vm.message_visible = parsed.message_visible
	vm.place_id = parsed.place_id
	vm.place_label_id = parsed.place_label_id
	vm.dispatch_override = parsed.dispatch_override
	vm.novel_mode = parsed.novel_mode
	for key in parsed.channels:
		vm.set(key, parsed.channels[key])
	vm.stack.assign(parsed.stack)
	vm.stack_base = parsed.stack_base
	vm.ret_reg = parsed.ret_reg
	vm.current_scene_alias = parsed.scene_alias
	vm.date_month = parsed.month
	vm.date_day = parsed.day
	vm.time_hour = parsed.hour
	vm.time_minute = parsed.minute
	vm.rain_intensity = parsed.rain
	vm.rain_level = clampi(int(vm.rain_intensity / 50), 0, 4)
	vm.rain_active = parsed.rain_active
	vm.screen_fx1 = parsed.screen_fx1
	vm.screen_fx2 = parsed.screen_fx2
	vm.active_bg = HySaveFormat.runtime_background(parsed.bg_id)
	vm.pending_bg = HySaveFormat.runtime_background(parsed.pending_bg)
	vm.active_chars.assign(parsed.chars)
	vm.pending_chars.assign(parsed.pending_chars)
	vm._char_shift_mode = parsed.char_shift
	for k in parsed.nonzero_flags:
		vm.flags[k] = 1
	for i in range(64):
		vm.vars[i] = parsed.vars[i]
	# Shared global flags are not rolled back by a slot load.
	if engine.vm != null:
		vm.sys_flags = engine.vm.sys_flags.duplicate()
	var state := {} if bare else _decode_resume_state(encoded, raw, vm, 2 if native_map else 1)
	if bare:
		vm.message_buffer = parsed.native_text.message
		vm.native_history = parsed.native_text.history
	elif state.is_empty():
		# Never downgrade invalid embedded or legacy resume data to a bare click.
		return false
	elif state.has("native_history"):
		vm.native_history = state.native_history
	# Native stack words suffice for RET, but not Urgal's pending click/wait.
	# Do not treat foreign or incomplete named checkpoints as resumable.
	if vm.has_named_call() and state.is_empty():
		return false
	if native_choice and not state.is_empty():
		return false
	if native_map:
		# Avoid replacing a live session with an unusable mouse-only panel.
		if not _map_pin_available():
			return false
		vm.map_enabled.assign(parsed.map_enabled)
		vm.waiting_map = true
		# Only a bare SR10 is a foreign save. Require coherent MAP state otherwise.
		if not bare and not _valid_map_companion(state, vm):
			return false
	elif native_choice:
		# 432F5C(1) resets selection to zero, without replaying the opcode.
		vm.waiting_choice = true
		vm.active_choices = parsed.choices
	elif state.is_empty():
		vm.waiting_click = true # native kind 1 enters AVG dispatcher state 3
	if not state.is_empty():
		vm.visibility_yield = state.get("visibility_yield", false) == true
		vm.revealing_text = state.get("revealing_text", false) == true
		if state.get("unset_bg", false) == true:
			vm.active_bg = -1
		if state.get("unset_pending_bg", false) == true:
			vm.pending_bg = -1
		for key in RESUME_FIELDS:
			if key == "dialogue_log":
				vm.dialogue_log.assign(state[key])
			elif key == "map_enabled":
				vm.map_enabled.assign(state[key])
			else:
				vm.set(key, state[key])
		for k in state.numeric_flags:
			vm.flags[k] = state.numeric_flags[k]
		for i in range(state.extra_vars.size()):
			vm.vars[64 + i] = state.extra_vars[i]

	_finish_map_slot_picker()
	engine.vm = vm
	avg_auto_accum = 0.0
	_restore_slot_audio()
	_connect_vm_signals()
	avg_current_script = script_name
	var tick: Variant = state.get("place_tick", -1)
	avg_place_tick = tick if tick is int and tick >= 0 and tick < HySurfaceRenderer.PLACE_HIDE_TICK and config_state.place_show != 0 else -1
	app_state = AppState.AVG
	avg_mes_visible = true
	avg_menu_open = false
	avg_auto_mode = false
	avg_skip_mode = false
	avg_selected_choice = int(state.get("selected", 0))
	avg_visible_chars = float(state.get("visible", vm.message_buffer.length()))
	avg_rain_time = 0.0
	avg_transition_elapsed = avg_transition_duration
	surface_renderer.set_transition_progress(1.0)
	_last_committed_stage_state = {"bg_id": vm.active_bg, "chars": vm.active_chars.duplicate()}
	avg_dirty = true
	if native_map:
		# 435684: present state 11 directly; never re-run MAP or commit
		# its temporary background over the caller's active/pending layers.
		_reset_map_interaction()
		_map_menu_owner_id = vm.get_instance_id()
		if not state.is_empty():
			_map_owner_id = vm.get_instance_id()
			map_hovered_place = state.hover
			_map_preview.tag = state.preview_tag
			_map_preview.x = state.preview_x
			_map_preview.visible = state.preview_visible
			_map_tick_accum = state.tick
		app_state = AppState.MAP_SELECT
	_render_current_state()
	return true
