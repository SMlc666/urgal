class_name KogadoHyMainPlayer
extends Control
var perf_probe: Variant = null # Debug APK opt-in only.
var _runtime_trace: UrgalRuntimeTrace
var _runtime_trace_title := false
var _runtime_trace_wait_key := ""

## Session host: boot, VM, playback, checkpoints and scene lifecycle.
## Form input and action policy share this session, not a second copy of VM state.

signal exit_requested

enum AppState {
	OPENING, TITLE, AVG, MUSICU,
	SAVE_MENU, LOAD_MENU, CONFIG_MENU, BACKLOG,
	MAP_SELECT, SONG_SELECT, ALBUM_MENU, MUSIC_MODE,
	ENDING, MAP_EXIT, AVG_EXIT, TITLE_ENTRY, TITLE_RETURN, RANKING_MENU,
}

var framebuffer: UrgalFramebuffer = null
var inspector: UrgalInspector = null
# One recovery view per ordinary player, mounted in the mobile controls
# when present; otherwise shown only on an actual desktop failure.
var _rhythm_recovery_view: Control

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

var _actions := preload("res://engines/kogado_hy/hy_form_actions.gd").new(self)
var _forms := preload("res://engines/kogado_hy/hy_form_input.gd").new(self, _actions)

var _auto_clock := preload("res://engines/kogado_hy/hy_auto_delivery_clock.gd").new()
var _auto_recovered_usec := 0.0
var _page_wipe := preload("res://engines/kogado_hy/hy_page_wipe.gd").new()
var _entry := preload("res://engines/kogado_hy/hy_title_entry.gd").new()
var _cold_title_entry := false
var _cold_wait_entry_pc := -1
var _cold_wait_audio_events: Variant = null
var _title_return := preload("res://engines/kogado_hy/hy_title_return.gd").new()
const Checkpoint := preload("res://engines/kogado_hy/profiles/sr_checkpoint.gd")
const ManualMes := preload("res://engines/kogado_hy/hy_manual_mes_visibility.gd")
var _manual_mes := ManualMes.new()
var _slot_picker_mes: ManualMes
var app_state: int = AppState.TITLE:
	set(value):
		_page_wipe.cancel()
		if app_state != value:
			_auto_clock.invalidate()
			_slot_picker_mes = null # A different screen cannot inherit a suspended owner.
			if app_state == AppState.AVG and manual_mes_owns_input():
				_manual_mes.clear()
				avg_mes_visible = true
			if app_state == AppState.TITLE_ENTRY:
				_entry.cancel(self)
			elif app_state == AppState.TITLE_RETURN:
				_title_return.clear()
			_avg_modal_base = null
			_presented_avg = {}
			_forms.leave_screen(value != AppState.LOAD_MENU)
			avg_skip_accum = 0.0
			if app_state == AppState.LOAD_MENU:
				_load_backdrop = null
			if app_state == AppState.MUSICU:
				_performance.retire()
			if app_state == AppState.RANKING_MENU:
				extra_ui_renderer.ranking.close()
		app_state = value
var _title_presented := false
var title_modal: String = "": # "", "side", "exit"
	set(value):
		if value != title_modal:
			surface_renderer.cancel_title_press()
		title_modal = value
var title_hovered: String = ""
var title_pressed: String:
	get: return surface_renderer.captured_title()

# AVG interactive state (Slice A)
var avg_mes_visible: bool = true:
	set(value):
		if avg_mes_visible != value:
			_auto_clock.invalidate()
		avg_mes_visible = value
# THyRGBBtn.SetSelected (4DBEE8) resets only the changed button's
# animation, not the shared AVG clock or the advance delay accumulators.
var _auto_selected_at := 0
var _skip_selected_at := 0
var avg_auto_mode: bool = false:
	set(value):
		if avg_auto_mode != value:
			_auto_clock.invalidate()
			_auto_recovered_usec = 0.0
		if value and not avg_auto_mode:
			_auto_selected_at = avg_anim_tick
			avg_skip_mode = false
		avg_auto_mode = value
# Button latch only. The physical Ctrl state belongs to HyFormInput.
var avg_skip_mode: bool = false:
	set(value):
		if value != avg_skip_mode:
			avg_skip_accum = 0.0
		if value and not avg_skip_mode:
			_skip_selected_at = avg_anim_tick
			avg_auto_mode = false
		avg_skip_mode = value
var avg_hovered_btn: String = ""
var avg_selected_choice: int = 0
var avg_visible_chars: float = 0.0
var _reveal_owner_id := 0
var _reveal_interval := -1
var avg_anim_accum: float = 0.0
var avg_anim_tick: int = 0
# Visible AVG animations use a logical clock, not rendered frames.
const AVG_TICKS_PER_SEC := 30.0
# Native AVG dispatch (436944) also advances the place animation at 30 Hz.
const PLACE_TICKS_PER_SEC := 30.0
var _place_tick_fraction := 0.0
var avg_place_tick := -1
var avg_auto_accum: float:
	get: return _auto_clock.click_wait.seconds()
	set(value): _auto_clock.click_wait.set_seconds(value)
var avg_skip_accum: float = 0.0
# Owned by the current dispatch, not a reason to skip a script wait.
var _budget_resume_id := 0
var _pause_elapsed := 0.0
var _uniform_release_owner := 0
var avg_current_script: String = "scr0001"
var avg_dirty: bool = true
var _avg_modal_base: Image
var _presented_avg := {}
var avg_menu_open: bool = false:
	set(value):
		if value != avg_menu_open:
			_auto_clock.invalidate()
			_avg_modal_base = null
			avg_skip_accum = 0.0
			if value:
				_forms.clear_ctrl_skip()
		avg_menu_open = value
var avg_rain_time: float = 0.0
const LEGACY_WIPE_DURATION := 0.35
var avg_transition_duration: float = LEGACY_WIPE_DURATION
var avg_transition_elapsed: float = LEGACY_WIPE_DURATION
var _last_committed_stage_state: Dictionary = {"bg_id": -2, "chars": [-1, -1, -1]}

# Musicu real-time rhythm state (Slice B)
var _performance := preload("res://engines/kogado_hy/hy_rhythm_playback.gd").new(self)
var musicu_song_code: String = ""
var musicu_return_to_avg: bool = false
# The existing lamp pulse uses its own 20 Hz phase, independent of
# the chart visual and audio clocks.
const MUSICU_LAMP_TICKS_PER_SEC := 20.0
var musicu_anim_accum: float = 0.0
var musicu_anim_tick: int = 0
var musicu_keysounds_loaded: int = 0

# System UI state (Slice C: Save/Load, Config, Backlog)
var sys_return_state: int = AppState.TITLE
var save_scroll_top: int = 0
var save_selected_slot: int = 0
var save_hovered_id: String = ""
var _save_scroll_dragging: bool:
	get: return system_ui_renderer.save_layout.captured_scroll()
var save_slots_meta: Array[Dictionary] = []
var _load_backdrop: UrgalSurface
var cfg_hovered_id: String = ""
var _config_slider_capture: String:
	get: return system_ui_renderer.config_layout.captured_slider()
const BACKLOG_ROWS := 8
var backlog_scroll: int = 0

# Extra & Map UI state (Slice D: MapUnit, SongSelect, Album, MusicMode)
var map_hovered_place: int = -1
var map_selected_place: int = -1
var _map_pressed: int:
	get: return extra_ui_renderer.captured_map()
var _map_config_before := {}
var _map_save_dialog_owner_id := 0
var _ordinary_slot_picker := Vector2i.ZERO
var _map_owner_id := 0 # Writer: only a live MAP dispatch or validated port checkpoint.
var _map_menu_owner_id := 0 # Presentation: may also be a validated bare native import.
var _map_preview := HyExtraUiRenderer.MapPreview.new()
var _map_tick_accum := 0.0
var song_sel_codes := PackedStringArray()
var song_sel_index: int = 0
var song_sel_hovered: String = ""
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
var _music_request := 0
var _music_source: AudioStreamPlayer
var _music_eof := Callable()

# Opening & Ending state (SROP.mpg / Cap_Logo + TEndingUnit ED_Credit01..18 + ED_Logo)
# Ephemeral, process-local attribution only; never part of a save or a
# presentation/EOF claim. The existing decoder has no typed EOF result.
enum OpeningSource { NONE, ASSET_UNAVAILABLE, CODEC_UNAVAILABLE, OPEN_REFUSED, FIRST_FRAME_UNUSABLE, MPEG }
enum OpeningStep { NONE, FRAME, DECODER_EMPTY_UNTYPED, LOCAL_FRAME_REJECTED }
enum OpeningStop { NONE, UNSPECIFIED, MOUSE_DISMISS, KEY_DISMISS, MPEG_DEADLINE,
	LOGO_DEADLINE, DECODER_TERMINATION_UNTYPED, LOCAL_FRAME_REJECTED }
var opening_source := OpeningSource.NONE
var opening_last_step := OpeningStep.NONE
var opening_stop := OpeningStop.NONE
var opening_dispatch_owner_matched := false
var _opening_dispatch_identity: Array[int] = []

var has_opening_mpg: bool = false
var opening_elapsed: float = 0.0
var opening_duration: float = 4.0
var opening_decoder: Object = null
var opening_mpeg_active: bool = false
var opening_frame_accum: float = 0.0
var opening_frame_interval: float = 1.0 / 30.0
var opening_frames_decoded: int = 0
var opening_audio_samples_decoded: int = 0
var opening_audio_samples_pushed: int = 0
var opening_simd_target: String = ""
var ending_elapsed: float = 0.0
var ending_duration: float = 90.0
var ending_id: int = 0
var _media_owner_id := 0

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
	tree_exiting.connect(flush_authored_reads)
	if not hosted_by_launcher:
		engine.bind_core(vfs, clock, null, input_bus, saves)
	surface_renderer.configure(vfs, framebuffer)
	musicu_renderer.configure(surface_renderer)
	system_ui_renderer.configure(surface_renderer)
	extra_ui_renderer.configure(surface_renderer)
	framebuffer.resized.connect(_forms.framebuffer_resized)
	inspector.attach_engine(engine)


var hosted_by_launcher := false
var _standalone_install_save_id := ""


func _ready() -> void:
	_ensure_initialized()
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if not hosted_by_launcher and sr_dir != "" and not engine.is_booted:
		boot_game(sr_dir)


func _prepare_game_presentation() -> void:
	_ensure_initialized()
	if _runtime_trace == null and is_inside_tree():
		_runtime_trace = UrgalRuntimeTrace.begin("hy_port_v1")
		if _runtime_trace != null:
			tree_exiting.connect(_runtime_trace.finish, CONNECT_ONE_SHOT)


func boot_game(sr_dir: String, patches: Array[UrgalPatchManifest] = []) -> Error:
	_prepare_game_presentation()
	if not hosted_by_launcher and (saves.game_id == "default" or saves.game_id == _standalone_install_save_id):
		var save_error := saves.configure_installation(engine.get_engine_id(), SrTitleProfile.new().get_game_id(), sr_dir, saves.root_dir)
		if save_error != OK:
			return save_error
		_standalone_install_save_id = saves.game_id
	_title_presented = false
	var err := engine.configure_hosted_patches(patches)
	if err == OK:
		err = engine.boot(sr_dir)
	if err != OK:
		return err
	return present_booted_game()


## The ordinary launcher has already mounted the same core once via
## UrgalEngine.start_hosted. Standalone boot joins this same presentation
## path after mounting its own core; neither presentation remounts it.
func present_booted_game() -> Error:
	if not engine.is_booted:
		return ERR_UNCONFIGURED
	_prepare_game_presentation()
	_title_presented = false
	var sr_dir := engine.game_dir
	_cold_title_entry = true
	audio_mgr.stop_title_bgm(false) # A successful remount opens a distinct title session.
	surface_renderer.clear_game_asset_cache()
	surface_renderer.blend_codec = engine.codec
	surface_renderer.set_title_form(engine.get_dfm_form("TTitleMenu"))
	var subwin := engine.get_dfm_form("TSubWinUnit")
	surface_renderer.set_subwin_form(subwin)
	system_ui_renderer.set_subwin_form(subwin)
	system_ui_renderer.set_save_form(engine.get_dfm_form("TSaveMenu"))
	system_ui_renderer.set_config_form(engine.get_dfm_form("TConfigMenu"))
	extra_ui_renderer.bind_forms(engine.get_dfm_form)
	musicu_renderer.set_musicu_form(engine.get_dfm_form("TMusicUnit"))
	audio_mgr.configure(engine.codec, vfs, engine.profile)
	if not config_state.load_from_sandbox(saves):
		config_state.load_from_sr_ini(UrgalResourcePath.child(sr_dir, "SR.ini"))
	system_data.load_from_sandbox(engine.codec, saves)
	has_opening_mpg = FileAccess.file_exists(UrgalResourcePath.child(sr_dir, "SROP.mpg"))
	apply_config()
	_connect_vm_signals()
	enter_title()
	return OK


func is_title_boot_ready(require_touch := false) -> bool:
	# Host readiness comes from the actual shared title presentation, not a
	# second art decode or a filename tied to the legacy fallback form.
	return app_state == AppState.TITLE and _title_presented and engine.is_booted \
		and engine.vm != null and not engine.vm.functions.is_empty() and not engine.vm.code.is_empty() \
		and (not require_touch or _touch_entry_ready())


func title_opens_selector() -> bool:
	return engine.profile == null or engine.profile.should_show_title_side_selector(system_data.sys_global_flags)


func _touch_entry_ready() -> bool:
	if engine.profile == null or not surface_renderer.has_touch_title_action("start"):
		return false
	var selector := title_opens_selector()
	for action in (["dacapo", "alfine"] if selector else ["dacapo"]):
		if selector and not surface_renderer.has_touch_title_action(action, "side", action == "dacapo"):
			return false
		if not engine.profile.is_side_unlocked(action, system_data.sys_global_flags) \
				or not engine.can_enter_scene(engine.profile.get_side_entry_scene(action)):
			return false
	return true


func apply_config() -> void:
	audio_mgr._ensure_players()
	_apply_vm_channel_gains()
	audio_mgr.set_ui_se_gain(config_state.se_vol)
	if audio_mgr.video_player != null:
		audio_mgr.video_player.volume_db = linear_to_db(maxf(0.0001, float(config_state.bgm_vol) / 100.0))
	for kp in audio_mgr.keysound_pool:
		kp.volume_db = audio_mgr._native_gain_db(config_state.key_vol)


func _apply_vm_channel_gains() -> void:
	var vm := engine.vm
	# User sliders and script gain are separate; changing one must retain the other.
	audio_mgr.set_bgm_gain(config_state.bgm_vol, vm.bgm_volume_pct if vm else 100)
	_performance.apply_mix()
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
	_auto_clock.invalidate()
	if engine.vm == null:
		return
	# Bind only the committed VM, never a tentative slot under validation.
	engine.vm.system_data = system_data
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
	opening_last_step = OpeningStep.LOCAL_FRAME_REJECTED
	if opening_decoder == null or framebuffer == null or framebuffer.surface == null:
		return false
	var rgba: PackedByteArray = opening_decoder.call("decode_video_frame_rgba")
	if rgba.is_empty():
		opening_last_step = OpeningStep.DECODER_EMPTY_UNTYPED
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
		opening_audio_samples_decoded += pcm.size() >> 2
		opening_audio_samples_pushed += audio_mgr.push_video_pcm_bytes(pcm)
	opening_last_step = OpeningStep.FRAME
	return true


func start_opening() -> void:
	stop_opening_mpeg()
	opening_source = OpeningSource.ASSET_UNAVAILABLE
	opening_last_step = OpeningStep.NONE
	opening_stop = OpeningStop.NONE
	opening_dispatch_owner_matched = false
	_opening_dispatch_identity.clear()
	opening_elapsed = 0.0
	opening_frame_accum = 0.0
	opening_frames_decoded = 0
	opening_audio_samples_decoded = 0
	opening_audio_samples_pushed = 0
	opening_simd_target = ""
	app_state = AppState.OPENING
	var mpg_path := UrgalResourcePath.child(engine.game_dir, "SROP.mpg")
	var available := has_opening_mpg and FileAccess.file_exists(mpg_path)
	if available:
		opening_source = OpeningSource.CODEC_UNAVAILABLE
	if available and ClassDB.class_exists(&"UrgalMpeg1Decoder"):
		var dec: Object = ClassDB.instantiate(&"UrgalMpeg1Decoder")
		opening_source = OpeningSource.OPEN_REFUSED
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
			if _step_opening_mpeg_frame():
				opening_source = OpeningSource.MPEG
				return
			# A readable container need not contain a usable first picture.
			opening_source = OpeningSource.FIRST_FRAME_UNUSABLE
			stop_opening_mpeg()
	opening_duration = 4.0
	_render_current_state()


func start_ending(p_ending_id: int = 0, bgm_track: int = -1) -> void:
	# Reject invalid variants. Scripted playback chooses the configured
	# BGM track for the selected ending.
	const TRACKS := [26, 27, 28, 30]
	if p_ending_id < 0 or p_ending_id >= TRACKS.size():
		push_error("[HyPlayer] Invalid credits variant %d" % p_ending_id)
		return
	if bgm_track < 0:
		bgm_track = TRACKS[p_ending_id]
	ending_id = p_ending_id
	ending_elapsed = 0.0
	extra_ui_renderer.ending_timeline.reset(ending_id)
	app_state = AppState.ENDING
	var bgm_path := UrgalResourcePath.child(engine.game_dir, "BGM/Track%02d.bgm" % bgm_track)
	if bgm_track > 0 and FileAccess.file_exists(bgm_path):
		audio_mgr.play_bgm_file_async(bgm_path, false)
		var dur := audio_mgr.get_bgm_duration_sec()
		ending_duration = dur if dur > 10.0 else 90.0
	else:
		ending_duration = 90.0
	_render_current_state()


func finish_opening(reason: OpeningStop = OpeningStop.UNSPECIFIED) -> void:
	if app_state != AppState.OPENING:
		return
	var vm := engine.vm
	opening_dispatch_owner_matched = vm != null and vm.get_instance_id() == _media_owner_id \
		and vm.waiting_media == SR01ScriptVM.Media.OPENING \
		and _opening_dispatch_identity == [_media_owner_id, vm.script_id, vm.script_checksum, vm.pc]
	opening_stop = reason
	_opening_dispatch_identity.clear()
	stop_opening_mpeg()
	_finish_media(SR01ScriptVM.Media.OPENING)


func finish_ending() -> void:
	if app_state != AppState.ENDING:
		return
	audio_mgr.stop_all()
	# The 0x7A operand selects the presentation, not an Album bit.
	_finish_media(SR01ScriptVM.Media.ENDING)


func _finish_media(kind: SR01ScriptVM.Media) -> void:
	# Scripted media returns to AVG. Standalone
	# previews have no suspended script and still return to the title.
	var vm := engine.vm
	var owner := _media_owner_id
	_media_owner_id = 0
	if vm == null or vm.get_instance_id() != owner or vm.waiting_media != kind:
		enter_title()
		return
	vm.waiting_media = SR01ScriptVM.Media.NONE
	app_state = AppState.AVG
	_step_vm_until_pause(256)
	if app_state == AppState.AVG:
		_render_current_state()


func enter_title() -> void:
	_prepare_title_state(AppState.TITLE)
	_start_title_bgm()
	_title_presented = surface_renderer.render_title_screen(title_hovered, title_pressed, title_modal)
	_note_runtime_trace_title()


func _note_runtime_trace_title() -> void:
	if _runtime_trace != null and not _runtime_trace_title and is_title_boot_ready():
		_runtime_trace_title = true
		_runtime_trace.record("scene.ready", {"scene": "title"})


func _note_runtime_trace_dialogue(state: Dictionary) -> void:
	if _runtime_trace == null or not _runtime_trace.accepts("hy.wait.presented"):
		return
	var vm := engine.vm
	if vm == null or engine.profile == null or vm.halted or not vm.waiting_click or vm.revealing_text \
			or vm.pause_phase != SR01ScriptVM.Pause.NONE or avg_auto_mode or avg_skip_mode \
			or not state.mes_visible or state.manual_mes_cut >= 0 or state.message.is_empty() \
			or state.visible_chars != state.message.length() or surface_renderer.is_transition_active():
		_runtime_trace_wait_key = ""
		return
	var panels := surface_renderer._avg_panels()
	var style := engine.profile.runtime_trace_dialogue_style(vm, panels.tree, panels.authored)
	if style.is_empty() or vm.authored_image_sha.size() != 32:
		_runtime_trace_wait_key = ""
		return
	var image := vm.authored_image_sha.hex_encode()
	var key := "%s:%d:%s:%d:%s" % [vm.current_scene_alias, vm.script_id, image, vm.pc, style]
	if key == _runtime_trace_wait_key:
		return
	_runtime_trace_wait_key = key
	_runtime_trace.record("hy.wait.presented", {
		"alias": vm.current_scene_alias, "script": vm.script_id, "image": image,
		"crc": vm.script_checksum, "pc": vm.pc, "presentation": style
	})


func submit_title_return() -> void:
	if app_state not in [AppState.ALBUM_MENU, AppState.AVG, AppState.RANKING_MENU]:
		return
	if not _title_return.submit(self):
		enter_title()


func _complete_title_return(presented: bool) -> void:
	app_state = AppState.TITLE
	_start_title_bgm() # Also covers a reveal whose required art could not be loaded.
	_title_presented = presented or surface_renderer.render_title_screen()


func flush_authored_reads() -> Error:
	var err := system_data.authored_reads.flush(saves)
	if err != OK:
		push_warning("[HyPlayer] Authored read history remains pending (%s)" % error_string(err))
	return err


func _prepare_title_state(next_state: AppState) -> void:
	flush_authored_reads()
	_media_owner_id = 0
	stop_opening_mpeg()
	if system_data.dirty and engine.codec != null:
		system_data.save_to_sandbox(engine.codec, saves)
	_map_menu_owner_id = 0
	_map_owner_id = 0
	_map_save_dialog_owner_id = 0
	_title_presented = false
	app_state = next_state
	title_modal = ""
	title_hovered = ""
	surface_renderer.cancel_title_press()
	surface_renderer.title_music_visible = engine.profile.is_title_music_visible(system_data.sys_global_flags)
	avg_menu_open = false
	_cancel_music_request()
	# Album belongs to the same loop. A genuine scene return retires the
	# scene source before the supervisor starts Title playback.
	audio_mgr.retire_bgm_for_title()
	audio_mgr.stop_all(true)


func _start_title_bgm() -> void:
	if engine.profile != null and not engine.game_dir.is_empty():
		audio_mgr.play_title_bgm(engine.profile.title_bgm_path(engine.game_dir))


# Only UI submissions own a presentation. Programmatic starts and restored
# scenes keep the synchronous API and do not replay the title.
func submit_title_side(side_id: String) -> bool:
	if app_state != AppState.TITLE:
		return false
	return _entry.submit(self, side_id)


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


func _start_scene(scene_or_script: String, recovered_history: PackedStringArray,
		session_history := PackedStringArray()) -> bool:
	var target := scene_or_script.strip_edges()
	if target.is_empty() and engine.profile != null:
		target = engine.profile.get_default_entry_scene()
	var loaded := engine.load_scene(target)
	if loaded.is_empty():
		push_error("[HyPlayer] Failed to resolve/load scene '%s'" % target)
		return false
	return _activate_scene(String(loaded.get("script_file", target)), recovered_history, session_history)


func _activate_scene(script_file: String, recovered_history := PackedStringArray(),
		session_history := PackedStringArray(), from_wait := false) -> bool:
	var cold_wait := from_wait and _cold_title_entry
	_cold_title_entry = false
	audio_mgr.stop_title_bgm(true) # Programmatic Start bypasses the Title-entry supervisor.
	engine.vm.native_history = recovered_history
	engine.vm.session_history = session_history
	audio_mgr.play_rain_pair(engine.vm.rain_audio_id) # reset_execution cleared the previous scene
	_apply_vm_channel_gains()
	app_state = AppState.AVG
	_reset_scene_presentation(script_file)
	_cold_wait_entry_pc = engine.vm.pc if cold_wait else -1
	_step_vm_until_pause(256)
	_cold_wait_entry_pc = -1
	_render_current_state()
	return true


func _reset_scene_presentation(script_file: String) -> void:
	avg_current_script = script_file
	_place_tick_fraction = 0.0
	avg_place_tick = -1
	_reset_avg_presentation(0, 0.0)


# Both an entered scene and an admitted checkpoint retire the previous
# presentation owner. Only a restored VM already has a committed stage.
func _reset_avg_presentation(selected: int, visible_chars: float, restored_vm: SR01ScriptVM = null) -> void:
	_manual_mes.clear()
	avg_mes_visible = true
	avg_menu_open = false
	avg_auto_mode = false
	avg_skip_mode = false
	avg_selected_choice = selected
	avg_visible_chars = visible_chars
	avg_rain_time = 0.0
	avg_transition_elapsed = avg_transition_duration
	surface_renderer.set_transition_progress(1.0)
	surface_renderer.reset_scene_presentation()
	surface_renderer.stage_actors.reset()
	if restored_vm == null:
		_last_committed_stage_state = {"bg_id": -2, "chars": [-1, -1, -1]}
		surface_renderer.set_window_weather_stage(_last_committed_stage_state)
	else:
		_commit_full_stage(restored_vm.active_bg, restored_vm.active_chars,
			HySurfaceRenderer.stage_variant(restored_vm.active_bg, restored_vm.time_hour, restored_vm.place_id))
	avg_dirty = true


func _commit_full_stage(bg: int, chars: Array, variant: Dictionary, move_mode: int = 0) -> void:
	surface_renderer.commit_stage_actors(chars, move_mode)
	_last_committed_stage_state = {"bg_id": bg, "chars": chars.duplicate()}
	_last_committed_stage_state.merge(variant)
	surface_renderer.set_window_weather_stage(variant)


func _can_prepare_cold_wait_prefix() -> bool:
	var vm := engine.vm
	return (_cold_title_entry and vm != null and config_state.effect_mode == 0
		and not Input.is_physical_key_pressed(KEY_CTRL) and engine.profile != null
		and engine.profile.cold_wait_entry_source(vm.current_scene_alias, vm.pc, vm.script_id, vm.authored_image_sha))


func _prepare_cold_wait_prefix(script_file: String) -> bool:
	var vm := engine.vm
	vm.native_history = PackedStringArray()
	vm.session_history = PackedStringArray()
	_apply_vm_channel_gains()
	_reset_scene_presentation(script_file)
	_cold_wait_audio_events = []
	_cold_wait_entry_pc = vm.pc
	_step_vm_until_pause(256)
	_cold_wait_entry_pc = -1
	var events: Array = _cold_wait_audio_events
	_cold_wait_audio_events = null
	if (app_state != AppState.TITLE_ENTRY or engine.vm != vm or vm.pc != 56 or not vm.waiting_stage
			or events.size() != 1 or events[0][0] != "RAIN_PAIR" or events[0][1] != [vm.rain_audio_id]
			or vm.rain_audio_id < 0):
		return false
	# 427AAE → 436929 → 418B70 runs before arming Wait departure.
	# The usual mixer path still rejects a missing or malformed pair.
	audio_mgr.play_rain_pair(vm.rain_audio_id)
	return true


func _promote_prepared_cold_wait_prefix() -> void:
	_cold_title_entry = false
	app_state = AppState.AVG
	# Preserve the #175 physical-Ctrl bypass at the AVG handoff.
	if Input.is_physical_key_pressed(KEY_CTRL):
		surface_renderer.reset_calendar()
	_render_current_state()


func open_save_menu(from_state: int = AppState.AVG) -> void:
	_open_slot_picker(AppState.SAVE_MENU, from_state)


func open_load_menu(from_state: int = AppState.TITLE) -> void:
	_open_slot_picker(AppState.LOAD_MENU, from_state)


func _open_slot_picker(target: AppState, from_state: int) -> void:
	var saving := target == AppState.SAVE_MENU
	var asset := "SR/SaveSaveScreen" if saving else "SR/SaveLoadScreen"
	if not system_ui_renderer.save_layout.uses_authored_form or surface_renderer.load_surface(asset) == null:
		missing_ui("TSaveMenu")
		return
	if from_state == AppState.MAP_SELECT:
		if app_state != AppState.MAP_SELECT:
			return
		if saving:
			if engine.vm == null or not _can_checkpoint_map(engine.vm):
				return
			_map_save_dialog_owner_id = engine.vm.get_instance_id()
		elif avg_menu_open or not _owns_map_menu_wait(engine.vm):
			return
	elif saving:
		_map_save_dialog_owner_id = 0
	sys_return_state = from_state
	avg_menu_open = false
	refresh_save_slots_meta()
	if from_state == AppState.MAP_SELECT:
		_begin_map_slot_picker()
	elif not saving and (from_state == AppState.TITLE or not system_ui_renderer.save_layout.can_target(
			false, save_slots_meta, save_scroll_top, save_selected_slot)):
		# Title Load never inherits a selected row. AVG Load may retain an
		# already loadable visible slot; Save can still arm a blank row.
		save_selected_slot = -1
	_forms.cancel_save_pointer()

	# 435DB6/435DC4 -> 437DEC: Save/Load (+A2) are a layer over the
	# settled manual hide (+91), not a new scene. Move only that one
	# owner into this picker, separate from live AVG input and drop rules.
	var suspended: ManualMes
	if app_state == AppState.AVG and from_state == AppState.AVG and manual_mes_is_hidden():
		suspended = _manual_mes
		_manual_mes = ManualMes.new()
		avg_mes_visible = true
	app_state = target
	_slot_picker_mes = suspended
	if not saving:
		_load_backdrop = system_ui_renderer.title_load_backdrop() if from_state == AppState.TITLE else null
	_render_current_state()


var ui_feature_error := ""


func missing_ui(form: String) -> bool:
	ui_feature_error = "Unavailable game UI: " + form + " requires the original form resources"
	push_warning("[HyPlayer] " + ui_feature_error)
	return false


func open_config_menu(from_state: int = AppState.TITLE) -> void:
	if not system_ui_renderer.config_layout.uses_authored_form:
		missing_ui("TConfigMenu")
		return
	if from_state == AppState.MAP_SELECT and (app_state != AppState.MAP_SELECT
			or avg_menu_open or not _owns_map_menu_wait(engine.vm)):
		return
	sys_return_state = from_state
	avg_menu_open = false
	_forms.cancel_config_pointer()
	cfg_hovered_id = ""
	_map_config_before = config_state.to_dict() if from_state == AppState.MAP_SELECT else {}
	var from_title := from_state == AppState.TITLE and app_state == AppState.TITLE
	if from_title:
		surface_renderer.move_title_cursor(Vector2i(-1, -1), false)
	app_state = AppState.CONFIG_MENU
	if from_title and surface_renderer.paint_title_base(title_hovered):
		var mask := surface_renderer.load_surface(HyOriginalLayout.get_fade_mask_path(11))
		if _page_wipe.begin(framebuffer, mask,
				system_ui_renderer.render_config.bind(config_state, cfg_hovered_id, false), true):
			_page_wipe.bind_terminal_input_projection(framebuffer, system_ui_renderer.config_input_projection())
			framebuffer.present() # released title, never the completed destination
			return
	_render_current_state()


func _backlog_count() -> int:
	return engine.vm.native_history.size() + engine.vm.session_history.size() + engine.vm.dialogue_log.size() if engine.vm != null else 0


func open_backlog() -> void:
	if not system_ui_renderer.backlog.uses_authored_form:
		missing_ui("TSubWinUnit/NovelWin")
		return
	sys_return_state = AppState.AVG
	avg_menu_open = false
	var total := _backlog_count()
	backlog_scroll = maxi(0, total - BACKLOG_ROWS)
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
	extra_ui_renderer.cancel_map_press()
	_map_preview = HyExtraUiRenderer.MapPreview.new()
	_map_tick_accum = 0.0


func open_map_select() -> void:
	if not extra_ui_renderer.uses_authored_form("TMapUnit"):
		missing_ui("TMapUnit")
		return
	avg_menu_open = false
	_reset_map_interaction()
	app_state = AppState.MAP_SELECT
	_render_current_state()


func selected_song_code() -> String:
	return song_sel_codes[song_sel_index] if song_sel_index >= 0 and song_sel_index < song_sel_codes.size() else ""


func free_play_songs() -> PackedStringArray:
	if engine.profile == null:
		return PackedStringArray()
	return engine.profile.free_play_songs(engine.game_dir, system_data.unlocked_bgm)


func submit_free_play() -> bool:
	if app_state != AppState.TITLE:
		return false
	var rule := engine.profile.free_play_entry_rule() if engine.profile != null else ""
	return _open_song_select("", rule)


func open_song_select(resume_code := "") -> bool:
	return _open_song_select(resume_code, "")


func _open_song_select(resume_code: String, entry_rule: String) -> bool:
	if not extra_ui_renderer.uses_authored_form("TSongSelectMenu"):
		return missing_ui("TSongSelectMenu")
	_forms.clear_song_select_pointer()
	song_sel_codes = free_play_songs()
	song_sel_index = maxi(0, song_sel_codes.find(resume_code))
	if song_sel_codes.is_empty():
		enter_title()
		return false
	if not entry_rule.is_empty():
		surface_renderer.move_title_cursor(Vector2i(-1, -1), false)
	app_state = AppState.SONG_SELECT
	_start_title_bgm() # 42254D: also restarts after an actual performance.
	if not entry_rule.is_empty():
		if surface_renderer.paint_title_base(title_hovered) and _page_wipe.begin(
				framebuffer, surface_renderer.load_surface(entry_rule), _paint_song_selector.bind(false), true):
			_page_wipe.bind_terminal_input_projection(framebuffer, extra_ui_renderer.song_input_projection())
			framebuffer.present() # 41F908 captures the released source, not the held tile.
			return true
	_render_current_state()
	return true


func _paint_song_selector(publish: bool) -> bool:
	return extra_ui_renderer.render_song_select(engine.game_dir, engine.codec, selected_song_code(),
		song_sel_hovered, _forms._song_select_ticks, extra_ui_renderer.captured_song_select(), publish)


func open_ranking_menu() -> bool:
	if app_state != AppState.TITLE or engine.profile == null:
		return false
	var ranking := extra_ui_renderer.ranking
	if not ranking.open(engine.game_dir, engine.codec, system_data, config_state.rank):
		return missing_ui("TSongRankingMenu")
	var rule := engine.profile.ranking_entry_rule()
	surface_renderer.move_title_cursor(Vector2i(-1, -1), false)
	app_state = AppState.RANKING_MENU
	_start_title_bgm() # 422823: keep the same looping Title source.
	if not rule.is_empty() and surface_renderer.paint_title_base(title_hovered) and _page_wipe.begin(
			framebuffer, surface_renderer.load_surface(rule), ranking.paint.bind(false), true):
		_page_wipe.bind_terminal_input_projection(framebuffer, ranking.input_projection())
		framebuffer.present()
		return true
	_render_current_state()
	return true


func open_album_menu() -> void:
	if not extra_ui_renderer.uses_authored_form("TAlbumMenu"):
		missing_ui("TAlbumMenu")
		return
	extra_ui_renderer.cancel_extra_presses()
	extra_ui_renderer.clear_album_button_hover()
	extra_ui_renderer.album_wave.begin(true)
	album_page = 0
	album_hovered_slot = -1
	album_viewing_cg = -1
	album_viewing_variant = 0
	app_state = AppState.ALBUM_MENU
	_start_title_bgm() # Same Title track and loop; do not restart.
	_render_current_state()


func open_music_mode() -> void:
	if not extra_ui_renderer.uses_authored_form("TMusicSelMenu"):
		missing_ui("TMusicSelMenu")
		return
	audio_mgr.stop_title_bgm(true) # 45158E..451590: fade before the idle transport.
	# 45156C initializes the cursor, repeat mode and transport independently.
	music_sel_track = 0
	music_sel_repeat_one = false
	music_sel_repeat_all = false
	_forms.clear_music_pointer()
	_cancel_music_request()
	app_state = AppState.MUSIC_MODE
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
	# Cancel (4380E0) drops the picker layer. Only its own AVG
	# continuation in the same VM can take back the hidden owner.
	var suspended := _slot_picker_mes
	_slot_picker_mes = null
	var restore_hidden := suspended != null and sys_return_state == AppState.AVG \
		and app_state in [AppState.SAVE_MENU, AppState.LOAD_MENU] and engine.vm != null \
		and suspended.owns(engine.vm.get_instance_id())
	_finish_map_slot_picker()
	_map_save_dialog_owner_id = 0
	if app_state == AppState.CONFIG_MENU:
		if sys_return_state != AppState.MAP_SELECT or config_state.to_dict() != _map_config_before:
			config_state.save_to_sandbox(saves)
			apply_config()
		_map_config_before.clear()
	var to_title := app_state == AppState.CONFIG_MENU and sys_return_state == AppState.TITLE
	app_state = sys_return_state
	if restore_hidden:
		_manual_mes = suspended
		avg_mes_visible = false
	avg_dirty = true
	if to_title and _page_wipe.begin(framebuffer, surface_renderer.load_surface(HyOriginalLayout.get_fade_mask_path(11)),
			surface_renderer.paint_title_base.bind(title_hovered, title_pressed)):
		return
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
	return slot >= 0 and slot < save_slots_meta.size() and bool(save_slots_meta[slot].get("loadable", false))


func _checkpoint_reader() -> Checkpoint:
	return Checkpoint.new(vfs, engine.codec, saves, _map_pin_available)


func refresh_save_slots_meta() -> void:
	save_slots_meta.clear()
	var scan := _checkpoint_reader()
	for i in range(HyOriginalLayout.SAVE_TOTAL_SLOTS):
		var meta := {}
		scan.prepare(i, meta)
		save_slots_meta.append(meta)


func start_musicu_session(song_code: String = "SR01", return_to_avg: bool = false) -> bool:
	if not musicu_renderer.uses_authored_form:
		return missing_ui("TMusicUnit")
	# Only a live, matching story wait can select an Event archive. Keep
	# the same dispatch entry point for host overrides and ordinary PLAY.
	var mode := 0
	if return_to_avg and engine.profile != null and engine.vm != null and engine.vm.waiting_rhythm:
		var request := engine.profile.decode_rhythm_trigger(engine.vm.pending_song_id)
		if request.get("song_code", "") == song_code:
			mode = int(request.get("mode", 0))
	return _performance.begin(song_code, return_to_avg, mode)


func handle_musicu_key(key_char: String) -> Dictionary:
	if app_state != AppState.MUSICU or engine.musicu == null or not _performance.can_judge():
		return {"matched": false}
	var res := engine.musicu.handle_key_press(key_char)
	if bool(res.get("matched", false)):
		var ks := String(res.get("keysound", ""))
		if not ks.is_empty():
			audio_mgr.trigger_keysound(ks)
	musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
	return res


func finish_musicu_session(aborted: bool = false) -> Dictionary:
	if app_state != AppState.MUSICU or not _performance.error.is_empty() or (_performance.pending and not aborted):
		return {}
	var summary := engine.musicu.get_summary() if engine.musicu != null else {}
	summary["aborted"] = aborted
	if not aborted and not musicu_song_code.is_empty() and engine.musicu != null and not engine.musicu.full_auto:
		if system_data.record_song_score(musicu_song_code, engine.musicu.performance_rank, int(summary.get("score", 0))):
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
		_step_vm_until_pause(256)
		_render_current_state()
	else:
		open_song_select(musicu_song_code)
	return summary


static func _runnable(vm: SR01ScriptVM) -> bool:
	return vm != null and not vm.halted and not vm.waiting_stage and vm.waiting_media == SR01ScriptVM.Media.NONE and vm.pc >= 0 and vm.pc + 2 <= vm.code.size() \
		and not vm.waiting_click and not vm.waiting_choice and not vm.waiting_rhythm \
		and not vm.waiting_map and not vm.revealing_text and not vm.visibility_yield and vm.pause_phase == SR01ScriptVM.Pause.NONE and vm.wait_timer_ms == 0


func _step_vm_until_pause(max_steps: int = 64) -> void:
	if engine.vm == null:
		return
	var previous_vm := engine.vm
	if not previous_vm.waiting_stage:
		_uniform_release_owner = 0
	var waiting_pc := previous_vm.pc if previous_vm.waiting_click else -1
	# Only the test/analysis VM driver may fast-forward. A normal confirm
	# releases one barrier; the next 0x48 belongs to the next visible stage.
	_budget_resume_id = 0
	_pause_elapsed = 0.0
	var ran := previous_vm.run_steps(max_steps, false, false, true)
	# GOTO_SCENE can install the next script synchronously. Don't overwrite
	# a nested dispatch's continuation when the outer batch yields early.
	if ran == max_steps and engine.vm == previous_vm and _runnable(previous_vm):
		_budget_resume_id = previous_vm.get_instance_id()
	# 436A94 starts a new AUTO countdown at each actual click wait;
	# a player's early manual advance cannot carry elapsed time forward.
	if engine.vm != null and engine.vm.waiting_click and (engine.vm != previous_vm or engine.vm.pc != waiting_pc):
		avg_auto_accum = 0.0
	avg_dirty = true


# 4359B8 batches elapsed ticks for timers, but 4321EC moves the Novel
# panel by just one step per nonzero update. Neither dispatches on unlock.
func _advance_script_pause(delta: float, skipping: bool) -> bool:
	var vm := engine.vm
	_pause_elapsed += delta * 30.0
	var ticks := floori(_pause_elapsed + 0.000001)
	if ticks == 0:
		return false
	_pause_elapsed -= ticks
	match vm.pause_phase:
		SR01ScriptVM.Pause.TIMER:
			vm.pause_ticks -= ticks
			vm.wait_timer_ms = maxi(0, ceili((vm.pause_ticks - _pause_elapsed) * 1000.0 / 30.0 - 0.000001))
			if vm.pause_ticks < 0 or skipping:
				vm.wait_timer_ms = 0
				vm.pause_phase = SR01ScriptVM.Pause.RELEASED
		SR01ScriptVM.Pause.NOVEL_IN, SR01ScriptVM.Pause.NOVEL_OUT:
			if vm.pause_ticks == 0 or skipping:
				vm.pause_phase = SR01ScriptVM.Pause.RELEASED
			else:
				vm.pause_ticks -= 1
			avg_dirty = true
		SR01ScriptVM.Pause.MODE_SWITCH:
			# 4359D6–4359FE: consume the transient confirm or Skip only
			# on an eligible positive delivery; 436061 releases, not dispatches.
			var cut := skipping or _mode_switch_confirm_cut()
			if vm.pause_ticks == 0 or cut:
				if cut:
					# 435A86 passes the same cut to the moving calendars.
					# Settle on this delivery, not their independent fraction.
					surface_renderer.retarget_mode_calendar(build_avg_render_state(), true)
				vm.pause_ticks = 0
				vm.mode_switch_advance = false
				vm.pause_phase = SR01ScriptVM.Pause.MODE_SWITCH_RELEASED
			else:
				vm.pause_ticks -= 1
			avg_dirty = true
		SR01ScriptVM.Pause.MODE_SWITCH_RELEASED:
			vm.pause_phase = SR01ScriptVM.Pause.NONE
			return true
		SR01ScriptVM.Pause.RELEASED:
			vm.pause_phase = SR01ScriptVM.Pause.NONE
			if vm.pending_novel_text != null:
				vm.commit_pending_novel_text()
				avg_dirty = true
			else:
				if vm.revealing_text:
					vm.complete_authored_text()
					vm.revealing_text = false
				return true
	return false


func _skip_requested() -> bool:
	# AVG +0x82 and +0x84 are independent in SR.exe (4359EA–435A12).
	return avg_skip_mode or _forms.ctrl_skip_held()


func _skip_unprotected() -> bool:
	return app_state == AppState.AVG and not avg_menu_open and _skip_requested() \
		and engine.vm != null and not engine.vm.dispatch_override and not engine.vm.waiting_choice


func mode_switch_owns_input() -> bool:
	var vm := engine.vm
	return vm != null and vm.pause_phase in [SR01ScriptVM.Pause.MODE_SWITCH, SR01ScriptVM.Pause.MODE_SWITCH_RELEASED]


func _mode_switch_confirm_cut() -> bool:
	var vm := engine.vm
	return vm != null and vm.pause_phase == SR01ScriptVM.Pause.MODE_SWITCH \
		and vm.mode_switch_advance and not vm.dispatch_override and not vm.waiting_choice


func manual_mes_owns_input() -> bool:
	return engine.vm != null and _manual_mes.owns(engine.vm.get_instance_id())


func manual_mes_is_hidden() -> bool:
	return manual_mes_owns_input() and _manual_mes.phase == ManualMes.Phase.HIDDEN


func request_manual_mes(visible: bool) -> bool:
	var vm := engine.vm
	if app_state != AppState.AVG or avg_menu_open or vm == null:
		return false
	if visible:
		if not _manual_mes.begin_show(vm.get_instance_id()):
			return false
	else:
		# 4352D4 enables the native manual hide owner only in wait-click
		# and choice phases (3/8). The raw choice panel still owns its hit.
		if manual_mes_owns_input() or not avg_mes_visible or vm.novel_mode or not vm.message_visible \
				or (not vm.waiting_click and not vm.waiting_choice):
			return false
		_manual_mes.begin_hide(vm.get_instance_id())
		# 43741B clears the momentary Ctrl request (+84), not the skip toggle.
		_forms.clear_ctrl_skip()
	surface_renderer.cancel_avg_press()
	avg_mes_visible = visible
	avg_hovered_btn = ""
	avg_dirty = true
	_render_current_state()
	return true


func _typewriter_interval() -> int:
	var vm := engine.vm
	if vm.get_instance_id() == _reveal_owner_id and _reveal_interval >= 0:
		return _reveal_interval
	# Compatibility with restored in-progress slots: they store fractional
	# glyph progress, VM speed and protection, not the wall-clock schedule.
	return config_state.typewriter_delay_units(vm.text_speed, vm.dispatch_override)


func _auto_button_tick() -> int:
	var tick := avg_anim_tick - _auto_selected_at
	if _auto_recovered_usec > 0.0:
		tick += floori((avg_anim_accum + _auto_recovered_usec / 1000000.0)
			* AVG_TICKS_PER_SEC + 0.000001)
	return tick


func _recover_auto_button_delivery(delta: float) -> void:
	# Manual fixture calls and paused/restored screen epochs carry only their
	# supplied delta. Never spend a host-time gap on other animation or input.
	if not avg_auto_mode or not is_processing() or not _forms._focused \
			or not is_visible_in_tree() or get_tree().paused or Engine.time_scale != 1.0 \
			or delta <= 0.0 or delta != get_process_delta_time() \
			or not surface_renderer.has_painted_auto_animation():
		_auto_clock.invalidate()
		return
	_auto_recovered_usec += _auto_clock.observe(Time.get_ticks_usec(), Engine.get_process_frames(),
		Engine.get_physics_frames(), Engine.physics_ticks_per_second,
		Engine.max_physics_steps_per_frame, engine.vm.get_instance_id(), delta)


func _advance_avg_button_animation(delta: float) -> void:
	var previous_auto_tick := _auto_button_tick() if avg_auto_mode else 0
	_recover_auto_button_delivery(delta)
	# Keep only the fractional remainder: a long frame advances directly
	# to its current tile, without drawing expired intermediate steps.
	avg_anim_accum += delta
	var ticks := floori(avg_anim_accum * AVG_TICKS_PER_SEC + 0.000001)
	if ticks > 0:
		avg_anim_accum = maxf(0.0, avg_anim_accum - ticks / AVG_TICKS_PER_SEC)
		avg_anim_tick += ticks
	if avg_auto_mode:
		# Recovered fractional time can cross an Auto tick while the
		# shared clock is still on the same tick.
		var current_auto_tick := _auto_button_tick()
		if current_auto_tick != previous_auto_tick and surface_renderer.avg_button_animation_changes(
				"auto", current_auto_tick, avg_anim_tick):
			avg_dirty = true
	elif avg_skip_mode and ticks > 0 and surface_renderer.avg_button_animation_changes(
			"skip", avg_anim_tick - _skip_selected_at, avg_anim_tick):
		avg_dirty = true


func _make_rhythm_recovery_view() -> Control:
	if not is_instance_valid(_rhythm_recovery_view):
		var script := load("res://engines/kogado_hy/mobile/rhythm_recovery.gd") as Script
		_rhythm_recovery_view = script.new()
	return _rhythm_recovery_view


func claim_mobile_rhythm_recovery(container: Control) -> Control:
	var view := _make_rhythm_recovery_view()
	if view.get_parent() != null and view.get_parent() != self and view.get_parent() != container:
		return null # A second mobile owner cannot steal the active view.
	if view.is_connected("chosen", _recover_desktop_rhythm):
		view.disconnect("chosen", _recover_desktop_rhythm)
	if view.get_parent() == null:
		container.add_child(view)
	elif view.get_parent() != container:
		view.call("sync", null)
		view.reparent(container, false)
	return view


func release_mobile_rhythm_recovery(container: Control) -> void:
	if not is_instance_valid(_rhythm_recovery_view) or _rhythm_recovery_view.get_parent() != container:
		return
	_rhythm_recovery_view.call("sync", null)
	_rhythm_recovery_view.reparent(self, false)
	_rhythm_recovery_view.connect("chosen", _recover_desktop_rhythm)


func _recover_desktop_rhythm(retry: bool, owner: int, request: int) -> void:
	if not is_instance_valid(_rhythm_recovery_view) or _rhythm_recovery_view.get_parent() != self \
			or not is_inside_tree() or get_tree().paused or not is_visible_in_tree() \
			or owner != get_instance_id() or request != _performance._request \
			or app_state != AppState.MUSICU or _performance.pending or _performance.error.is_empty():
		return
	_performance.recover(retry)


func _sync_desktop_rhythm_recovery() -> void:
	if not is_inside_tree():
		return
	var failed := app_state == AppState.MUSICU and not _performance.pending and not _performance.error.is_empty()
	if not is_instance_valid(_rhythm_recovery_view):
		if not failed:
			return
		var view := _make_rhythm_recovery_view()
		add_child(view)
		view.connect("chosen", _recover_desktop_rhythm)
	# The mobile host owns layout and input while the very same view is
	# mounted there. A normal desktop frame never creates a second one.
	if _rhythm_recovery_view.get_parent() != self:
		return
	if not failed:
		_rhythm_recovery_view.call("sync", null)
		return
	_rhythm_recovery_view.call("sync", self)
	var area := Vector2(minf(640, maxf(0, size.x - 16)), minf(184, maxf(112, size.y * 0.4)))
	_rhythm_recovery_view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_rhythm_recovery_view.size = area
	_rhythm_recovery_view.position = Vector2(maxf(0, (size.x - _rhythm_recovery_view.size.x) * 0.5),
		maxf(0, size.y - _rhythm_recovery_view.size.y - 8))


func _process(delta: float) -> void:
	_sync_desktop_rhythm_recovery()
	if perf_probe != null:
		perf_probe.delivery(self)
	if app_state != AppState.AVG or avg_menu_open or _page_wipe.active():
		_auto_clock.invalidate()
	if _page_wipe.active():
		_page_wipe.tick(framebuffer, engine.codec, delta, config_state.fps_mode == 2,
			_forms._focused and is_visible_in_tree() and not get_tree().paused)
		return
	if app_state == AppState.TITLE_ENTRY:
		_entry.tick(self, delta)
		return
	if app_state == AppState.TITLE_RETURN:
		_title_return.tick(self, delta)
		return
	if _menu_owns_input():
		_actions.tick_menu_win(delta)
		return
	if app_state == AppState.ALBUM_MENU:
		if album_viewing_cg < 0:
			var thumb_changed := extra_ui_renderer.album_wave.advance(delta)
			var button_changed := extra_ui_renderer.advance_album_button_hover(delta)
			if thumb_changed or button_changed:
				_render_current_state()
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
		var previous_elapsed := opening_elapsed
		opening_elapsed += delta
		if opening_mpeg_active and opening_decoder != null:
			opening_frame_accum += delta
			var max_catchup := 3
			while opening_frame_accum >= opening_frame_interval and max_catchup > 0:
				opening_frame_accum -= opening_frame_interval
				max_catchup -= 1
				if not _step_opening_mpeg_frame():
					finish_opening(OpeningStop.DECODER_TERMINATION_UNTYPED
						if opening_last_step == OpeningStep.DECODER_EMPTY_UNTYPED else OpeningStop.LOCAL_FRAME_REJECTED)
					return
			if opening_elapsed >= opening_duration:
				finish_opening(OpeningStop.MPEG_DEADLINE)
		else:
			if opening_elapsed >= opening_duration:
				finish_opening(OpeningStop.LOGO_DEADLINE)
			elif extra_ui_renderer.opening_logo_changed(previous_elapsed, opening_elapsed, opening_duration):
				_render_current_state()
		return

	if app_state == AppState.ENDING:
		ending_elapsed += delta
		var stepped := extra_ui_renderer.ending_timeline.step_seconds(delta)
		if extra_ui_renderer.ending_timeline.is_finished:
			finish_ending()
		elif stepped:
			_render_current_state()
		return

	if app_state == AppState.MUSICU and engine.musicu != null:
		if not _performance.tick(delta):
			return
		musicu_anim_accum += delta
		# Retain only fractional elapsed time. A stalled delivery presents
		# the current lamp phase once, not expired lamp phases on later
		# zero-time/short-time deliveries. Chart/PCM clocks stay separate.
		var lamp_ticks := floori(musicu_anim_accum * MUSICU_LAMP_TICKS_PER_SEC + 0.000001)
		if lamp_ticks > 0:
			musicu_anim_accum = maxf(0.0, musicu_anim_accum - lamp_ticks / MUSICU_LAMP_TICKS_PER_SEC)
			musicu_anim_tick += lamp_ticks
		musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
		if engine.musicu.is_finished:
			_performance.request_finish(false)
		return

	if app_state == AppState.SONG_SELECT:
		_forms.tick_song_select_hover(delta)
		return

	if app_state == AppState.MUSIC_MODE and music_sel_playing:
		_actions.tick_music_clock(delta)
		return

	if app_state != AppState.AVG:
		return
	if engine.vm == null:
		_auto_clock.invalidate()
		return

	var manual_mes := manual_mes_owns_input()
	var visible_mes := not manual_mes and avg_mes_visible and engine.vm.message_visible and not engine.vm.novel_mode
	if visible_mes and engine.vm.pause_phase != SR01ScriptVM.Pause.MODE_SWITCH:
		_advance_avg_button_animation(delta)
	else:
		_auto_clock.invalidate()
	var skipping := _skip_unprotected() and not manual_mes
	if not skipping:
		avg_skip_accum = 0.0
	if skipping: # Only cut voice and SE, not looping ENV.
		if audio_mgr.voice_player != null and audio_mgr.voice_player.playing:
			audio_mgr.stop_voice()
		if audio_mgr.se_player != null and audio_mgr.se_player.playing:
			audio_mgr.stop_se()

	# Never charge a new click wait for the frame that finished a reveal.
	if not manual_mes and engine.vm.waiting_click and avg_mes_visible and engine.vm.message_visible:
		if surface_renderer.advance_wait(engine.vm.novel_mode, delta):
			avg_dirty = true

	# TStageUnit updates during an ordinary AVG click wait. Keep this after
	# the menu/AppState guards but before presenting the current stage.
	var stage_actors := surface_renderer.stage_actors
	var was_actor_motion := stage_actors.motion_active()
	var motion_delivery: Variant = null
	var logical_motion_observer := surface_renderer.logical_motion_observer
	if logical_motion_observer.is_valid() and not manual_mes and not skipping:
		motion_delivery = {"actor": 0, "rain": 0, "clock": 0, "delta": delta}
		logical_motion_observer.call("before", self, motion_delivery)
	if stage_actors.advance(delta, config_state.effect_mode == 0, skipping, motion_delivery):
		avg_dirty = true

	# 42CA28 advances bank 0 and retained bank 1 before the transition
	# switches back to the live stage, including the terminal delivery.
	if surface_renderer.advance_window_weather(delta, config_state.effect_mode != 0, motion_delivery):
		avg_dirty = true

	var draw_stage_terminal := was_actor_motion and not stage_actors.motion_active()
	if surface_renderer.is_transition_active():
		avg_transition_elapsed += delta
		if engine.vm.waiting_stage:
			var ticks := floori(avg_transition_elapsed * 30.0 + 0.000001)
			if surface_renderer.is_stage_draw_stepped():
				avg_dirty = surface_renderer.advance_stage_draw(ticks, skipping) or avg_dirty
				draw_stage_terminal = not surface_renderer.is_transition_active()
			else:
				# A same-phase blend doesn't invalidate independently dirty layers.
				var progress := 1.0 if skipping else ticks / (30.0 * avg_transition_duration)
				avg_dirty = surface_renderer.set_transition_progress(progress) or avg_dirty
				if not skipping and not surface_renderer.is_transition_active() \
						and _uniform_release_owner == engine.vm.get_instance_id():
					# 42CB06 checks terminal before adding the current delivery.
					# The target paint (412067) does not itself release the VM.
					_pause_elapsed = maxf(0.0, avg_transition_elapsed * 30.0 - ticks)
					draw_stage_terminal = true
		else:
			surface_renderer.set_transition_progress(avg_transition_elapsed / avg_transition_duration)
			avg_dirty = true

	var script_rain: bool = engine.vm.rain_active or _last_committed_stage_state.get("perspective_rain", false)
	if script_rain:
		# 42CA4B jumps over 42C57C in Simple Display. Retain the current
		# particles and fraction without charging time for a later Normal tick.
		if config_state.effect_mode == 0:
			avg_rain_time += delta
		avg_dirty = avg_dirty or (manual_mes and not _manual_mes.has_hidden_canvas(_presented_avg)) or skipping \
			or (avg_auto_mode and not (visible_mes and surface_renderer.has_submitted_auto_mes(_presented_avg))) \
			or draw_stage_terminal or _budget_resume_id != 0 or not surface_renderer.can_step_unpainted_rain(
				engine.vm, _presented_avg, _last_committed_stage_state, avg_visible_chars, config_state.effect_mode)
	# The manual crop masks the HUD, not its clocks.
	if surface_renderer.tick_time_separator(delta, motion_delivery) and not manual_mes:
		avg_dirty = true
	if motion_delivery != null and surface_renderer.logical_motion_observer == logical_motion_observer:
		logical_motion_observer.call("after", self, motion_delivery)
	# A visible 0x46 cut settles both owners in _advance_script_pause.
	# A carried calendar fraction can reach a tick before the VM phase does.
	var calendar_skip := skipping and engine.vm.pause_phase != SR01ScriptVM.Pause.MODE_SWITCH
	if surface_renderer.tick_calendar(delta, calendar_skip) and not manual_mes:
		avg_dirty = true
	if avg_place_tick >= 0:
		var old_tick := avg_place_tick
		_place_tick_fraction += delta * PLACE_TICKS_PER_SEC
		var ticks := floori(_place_tick_fraction + 0.000001)
		_place_tick_fraction -= ticks
		avg_place_tick += ticks
		if config_state.place_show == 0 or avg_place_tick >= HySurfaceRenderer.PLACE_HIDE_TICK:
			avg_place_tick = -1
			_place_tick_fraction = 0.0
		if not manual_mes and old_tick != avg_place_tick and (old_tick < 8 or avg_place_tick > 70 or avg_place_tick < 0):
			avg_dirty = true
	if manual_mes:
		# 435360 / 435E1A: modal time is not VM reveal, timer or AUTO time.
		if _manual_mes.step(delta) or avg_dirty \
				or (script_rain and surface_renderer.advance_unpainted_rain(avg_rain_time, _presented_avg)):
			_render_current_state()
		return

	if draw_stage_terminal:
		# Publish the clean terminal stage after updating other visual
		# clocks, but before the VM can immediately replace the stage.
		_render_current_state()
		return

	# A timer or a budget boundary resumes exactly one bounded dispatch.
	# Do not also spend the preceding frame's delta on newly revealed text,
	# a new timer, an AUTO click, or a different scene.
	var resume := engine.vm.visibility_yield
	if engine.vm.waiting_stage:
		if stage_actors.motion_active() or surface_renderer.is_transition_active():
			if avg_dirty or (script_rain and surface_renderer.advance_unpainted_rain(avg_rain_time, _presented_avg)):
				_render_current_state()
			return
		if _uniform_release_owner == engine.vm.get_instance_id() and not skipping:
			_pause_elapsed += delta * 30.0
			var ticks := floori(_pause_elapsed + 0.000001)
			if ticks > 0:
				_pause_elapsed -= ticks
				_uniform_release_owner = 0
				engine.vm.waiting_stage = false
				# 436043 releases Stage to state 1; a following nonzero
				# delivery (435F86) runs the next script instruction.
				engine.vm.pause_phase = SR01ScriptVM.Pause.RELEASED
			if avg_dirty:
				_render_current_state()
			return
		_uniform_release_owner = 0
		engine.vm.waiting_stage = false
		resume = true
	elif engine.vm.pause_phase != SR01ScriptVM.Pause.NONE:
		resume = _advance_script_pause(delta, skipping)
		if not resume:
			if avg_dirty:
				_render_current_state()
			return
	elif engine.vm.wait_timer_ms > 0:
		# A restored or externally supplied millisecond wait has no phase yet.
		engine.vm.pause_ticks = maxi(1, int(engine.vm.wait_timer_ms * 30 / 1000))
		engine.vm.pause_phase = SR01ScriptVM.Pause.TIMER
		_advance_script_pause(delta, skipping)
	elif _budget_resume_id != 0:
		resume = resume or (_budget_resume_id == engine.vm.get_instance_id() and _runnable(engine.vm))
		_budget_resume_id = 0
	if resume:
		_step_vm_until_pause(64)
		if app_state == AppState.AVG:
			_render_current_state()
		return

	var total_chars := engine.vm.message_buffer.length()
	var naturally_revealing := avg_visible_chars < float(total_chars)
	if naturally_revealing:
		# 4317AC credits 100 units per 30 Hz logical tick. Keep the
		# fractional save position; AVG paints only the integer text prefix.
		var before := int(avg_visible_chars)
		var interval := _typewriter_interval()
		avg_visible_chars = float(total_chars) if interval == 0 else minf(float(total_chars),
			HyConfigState.step_typewriter_reveal(avg_visible_chars, delta, interval))
		if int(avg_visible_chars) != before:
			if perf_probe != null:
				perf_probe.reveal(self)
			avg_dirty = true

	# Native 4359B8 case 5 returns to dispatch as soon as painting finishes.
	# Do not charge this frame's reveal time to the newly reached AUTO wait.
	var completed_reveal := engine.vm.revealing_text and (avg_visible_chars >= float(total_chars) or _skip_unprotected())
	if completed_reveal:
		# An unprotected skip can fill this run without a whole cell of elapsed progress.
		if avg_visible_chars < float(total_chars):
			avg_dirty = true
		# The ordinary timed NovelWin reveal paints its last cell before
		# the later AVG delivery can dispatch the next opcode (436061).
		# Keep manual fill, held skip and already-instant output separate.
		var timed_novel := engine.vm.novel_mode and not skipping and naturally_revealing \
			and _typewriter_interval() > 0
		_finish_text_reveal(timed_novel)

	if not completed_reveal and engine.vm.waiting_click and not engine.vm.waiting_choice:
		if _skip_unprotected():
			avg_skip_accum += delta
			if avg_skip_accum >= SKIP_ADVANCE_DELAY:
				avg_skip_accum = 0.0
				_confirm_avg(false)
		# 435FF7..436031: check the actual voice slot (418034) before
		# charging Auto time. Preserve the remaining count while it plays.
		elif avg_auto_mode and avg_visible_chars >= float(total_chars) \
				and (audio_mgr.voice_player == null or not audio_mgr.voice_player.playing) \
				and _auto_clock.click_wait.advance(delta, config_state.get_auto_advance_ticks()):
			avg_dirty = avg_dirty or script_rain # Preserve the ordinary paint path on dispatch, not just a rain tick.
			avg_auto_accum = 0.0
			_confirm_avg(false)
	if script_rain and not avg_dirty:
		avg_dirty = surface_renderer.advance_unpainted_rain(avg_rain_time, _presented_avg)
	if avg_dirty:
		_render_current_state()

## Positive semantic pointer candidates in the current submitted input
## owner. Empty means not observed, never game-terminal or disabled.
func observe_pointer_actions() -> Dictionary:
	return _forms.observe_pointer_actions()


func _input(event: InputEvent) -> void:
	if _page_wipe.active():
		return
	if perf_probe != null:
		perf_probe.route_in(self, event)
	_forms.route(event)
	if perf_probe != null:
		perf_probe.route_out()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED and _performance != null and app_state == AppState.MUSICU:
		# A paused tree cannot tick the Wave transport to retire its old sample.
		_performance.invalidate_output_delay()
	if perf_probe != null and what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT,
			NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_VISIBILITY_CHANGED]:
		perf_probe.break_capture()
	if _page_wipe != null and what in [NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_OUT,
			NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_OUT,
			NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_PAUSED,
			NOTIFICATION_UNPAUSED, NOTIFICATION_VISIBILITY_CHANGED]:
		_page_wipe.invalidate_delivery_clock()
		if _auto_clock != null:
			_auto_clock.invalidate()
	if _forms != null:
		_forms.window_event(what)


func handle_logical_move(logical_pos: Vector2i) -> void:
	if _page_wipe.active():
		return
	_forms.handle_logical_move(logical_pos)


func handle_logical_click(logical_pos: Vector2i, button: int = MOUSE_BUTTON_LEFT) -> String:
	if _page_wipe.active():
		return ""
	return _forms.handle_logical_click(logical_pos, button)


func _map_button(pos: Vector2i, pressed: bool) -> String:
	return _forms._map_button(pos, pressed)


func _handle_key(keycode: int) -> void:
	if _page_wipe.active():
		return
	_forms._handle_key(keycode)


func _menu_owns_input() -> bool:
	return avg_menu_open and app_state in [AppState.AVG, AppState.MAP_SELECT]


func _stable_map_wait(vm: SR01ScriptVM) -> bool:
	return vm != null and vm.waiting_map and not vm.halted \
		and not vm.waiting_rhythm and not vm.waiting_click and not vm.waiting_choice \
		and vm.pause_phase == SR01ScriptVM.Pause.NONE and vm.wait_timer_ms == 0 and not vm.revealing_text and not vm.visibility_yield


func _owns_stable_map_wait(vm: SR01ScriptVM) -> bool:
	return _stable_map_wait(vm) and _map_owner_id == vm.get_instance_id()


func _owns_map_menu_wait(vm: SR01ScriptVM) -> bool:
	return _stable_map_wait(vm) and _map_menu_owner_id == vm.get_instance_id()


func _finish_text_reveal(defer_dispatch := false) -> void:
	_reveal_owner_id = 0
	_reveal_interval = -1
	avg_visible_chars = float(engine.vm.message_buffer.length())
	if defer_dispatch:
		# Keep the VM blocked while displaying the complete line without its
		# next WAIT_CLICK. Pending authored-read work commits on dispatch.
		_pause_elapsed = 0.0
		engine.vm.pause_phase = SR01ScriptVM.Pause.RELEASED
		avg_dirty = true
		return
	engine.vm.complete_authored_text()
	engine.vm.revealing_text = false
	_step_vm_until_pause(256)


func advance_or_confirm() -> void:
	_confirm_avg(true)


func _clear_avg_advance_modes() -> void:
	# 4369C4 retires the two persistent modes, not the Ctrl hold (+84).
	avg_dirty = avg_dirty or avg_skip_mode or avg_auto_mode
	avg_skip_mode = false
	avg_auto_mode = false


func _confirm_avg(manual: bool) -> void:
	if app_state != AppState.AVG or engine.vm == null or avg_menu_open or manual_mes_owns_input():
		return
	if mode_switch_owns_input():
		if manual:
			_clear_avg_advance_modes()
			# 4369B0 latches state 5, not released state 1.
			if engine.vm.pause_phase == SR01ScriptVM.Pause.MODE_SWITCH:
				engine.vm.mode_switch_advance = true
		return
	if engine.vm.waiting_choice:
		if manual:
			engine.vm.submit_choice(avg_selected_choice)
			_step_vm_until_pause(256)
			_render_current_state()
		return
	# Ordinary input enters 4369C4 in wait/reveal mode, unlike a
	# scheduled Auto/Skip release which reaches 436ACC independently.
	if manual and (engine.vm.waiting_click or engine.vm.revealing_text):
		_clear_avg_advance_modes()
	if engine.vm.revealing_text:
		if engine.vm.pause_phase == SR01ScriptVM.Pause.RELEASED:
			return # Already painted; do not turn this into the next click wait.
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
		if perf_probe != null:
			perf_probe.accepted()
		engine.vm.resume_click()
		_step_vm_until_pause(256)
		_render_current_state()


func build_avg_render_state() -> Dictionary:
	var vm := engine.vm
	var panel_step := 5
	var panel_busy := false
	if vm != null and vm.pause_phase in [SR01ScriptVM.Pause.NOVEL_IN, SR01ScriptVM.Pause.NOVEL_OUT]:
		panel_busy = true
		panel_step = 5 - vm.pause_ticks if vm.message_visible else vm.pause_ticks
	var switching := vm != null and vm.pause_phase == SR01ScriptVM.Pause.MODE_SWITCH
	var state := {
		"novel_step": panel_step, "novel_panel_busy": panel_busy,
		"mode_switch_step": SR01ScriptVM.MODE_SWITCH_STEPS - vm.pause_ticks if switching else -1,
		"mode_switch_input": mode_switch_owns_input(),
		"bg_id": engine.vm.active_bg if engine.vm != null else -2,
		"chars": engine.vm.active_chars if engine.vm != null else [-1, -1, -1],
		"novel_mode": engine.vm.novel_mode if engine.vm != null else false,
		"mes_visible": avg_mes_visible and vm != null and (vm.message_visible or panel_busy),
		"manual_mes_cut": _manual_mes.concealed if manual_mes_owns_input() else -1,
		"message": engine.vm.message_buffer if engine.vm != null else "",
		"visible_chars": int(avg_visible_chars),
		"waiting_click": engine.vm.waiting_click if engine.vm != null else false,
		"choices": engine.vm.active_choices if engine.vm != null else PackedStringArray(),
		"selected_choice": avg_selected_choice,
		"hovered_btn": avg_hovered_btn,
		"auto_mode": avg_auto_mode,
		"skip_mode": avg_skip_mode,
		"anim_tick": avg_anim_tick,
		"wait_tick": surface_renderer.wait_tick(engine.vm.novel_mode) if engine.vm != null else 0,
		"auto_anim_tick": _auto_button_tick(),
		"skip_anim_tick": avg_anim_tick - _skip_selected_at,
		"place_label_id": engine.vm.place_label_id if engine.vm != null else 0,
		"place_tick": avg_place_tick if config_state.place_show != 0 else -1,
		"date_enabled": engine.vm != null and engine.vm.screen_fx1,
		"time_enabled": engine.vm != null and engine.vm.screen_fx2,
		"time_separator_visible": surface_renderer.time_separator_visible(),
		"date_month": engine.vm.date_month if engine.vm != null else 0,
		"date_day": engine.vm.date_day if engine.vm != null else 0,
		"weekday": engine.vm.get_weekday() if engine.vm != null else 0,
		"time_hour": engine.vm.time_hour if engine.vm != null else -1,
		"time_minute": engine.vm.time_minute if engine.vm != null else -1,
		"rain_active": engine.vm.rain_active if engine.vm != null else false,
		"rain_level": engine.vm.rain_level if engine.vm != null else 0,
		"rain_time": avg_rain_time,
		"effect_mode": config_state.effect_mode,
		"mes_alpha": config_state.message_box_alpha(),
	}
	if state.bg_id == _last_committed_stage_state.get("bg_id") and _last_committed_stage_state.has("stage_asset"):
		state.stage_asset = _last_committed_stage_state.stage_asset
		state.perspective_rain = _last_committed_stage_state.perspective_rain
		state.masked_window_rain = _last_committed_stage_state.masked_window_rain
	return surface_renderer.stamp_stage_draw(state)


# The in-game TExitUnit originally wired for maps also overlays AVG. Keep
# it separate from the title's ExitWin and its destructive enter_title().
func _render_game_exit() -> void:
	if not _actions.game_exit_sent:
		surface_renderer.render_map_exit(_forms._game_exit_hover, surface_renderer.captured_map_exit())


# MenuWin and Backlog pause AVG. Keep one completed underlay for that
# modal lifetime only, before mutable controls or history text are painted.
# A fixed backdrop effect belongs to this snapshot, not every scroll.
# Publish only after the remaining overlay has been composed.
func _paint_modal_backdrop(prepare: Callable = Callable()) -> void:
	if _avg_modal_base == null:
		var state := build_avg_render_state()
		# Only the immediately preceding uncaptured AVG presentation can
		# already be the neutral MenuWin base. Never borrow another modal.
		var current := app_state == AppState.AVG and avg_menu_open and not avg_dirty \
			and surface_renderer.menu_backdrop_matches(_presented_avg, state)
		_presented_avg = {}
		var captured := current or surface_renderer.render_avg_frame(state, false)
		if prepare.is_valid():
			prepare.call()
		if captured:
			_avg_modal_base = framebuffer.surface.image.duplicate()
	else:
		framebuffer.surface.image.blit_rect(_avg_modal_base, Rect2i(Vector2i.ZERO, _avg_modal_base.get_size()), Vector2i.ZERO)

func _render_current_state() -> void:
	if _page_wipe.active():
		return
	if app_state == AppState.TITLE_ENTRY:
		_entry.paint(self)
	elif app_state == AppState.TITLE_RETURN:
		_title_return.paint(self)
	elif app_state == AppState.TITLE:
		surface_renderer.render_title_screen(title_hovered, title_pressed, title_modal)
	elif app_state == AppState.AVG_EXIT:
		if not _actions.game_exit_sent:
			_paint_modal_backdrop()
			_render_game_exit()
	elif app_state == AppState.AVG:
		if avg_menu_open:
			_paint_modal_backdrop()
			system_ui_renderer.render_menu_win()
		else:
			var compose_start := Time.get_ticks_usec() if perf_probe != null else -1
			var submit_sequence := framebuffer.perf_submit_sequence if perf_probe != null else -1
			var state := build_avg_render_state()
			_presented_avg = {}
			if surface_renderer.render_avg_frame(state):
				if perf_probe != null:
					perf_probe.submitted(self, compose_start, submit_sequence)
				if not surface_renderer.avg_has_capture():
					# Character and choice arrays are mutable VM state.
					_presented_avg = state.duplicate(true)
					_note_runtime_trace_dialogue(state)
		avg_dirty = false
	elif app_state == AppState.MUSICU:
		if _performance.pending or not _performance.error.is_empty():
			_performance.draw_status()
		elif engine.musicu != null:
			musicu_renderer.render_musicu_frame(engine.musicu, musicu_anim_tick)
	elif app_state == AppState.SAVE_MENU or app_state == AppState.LOAD_MENU:
		system_ui_renderer.render_save_load(app_state == AppState.SAVE_MENU, save_slots_meta, save_scroll_top, save_selected_slot, save_hovered_id, "", _load_backdrop)
	elif app_state == AppState.CONFIG_MENU:
		system_ui_renderer.render_config(config_state, cfg_hovered_id)
	elif app_state == AppState.BACKLOG:
		_paint_modal_backdrop(system_ui_renderer.paint_backlog_backdrop)
		system_ui_renderer.render_backlog(engine.vm.dialogue_log if engine.vm != null else [],
			backlog_scroll, BACKLOG_ROWS, engine.vm.backlog_prefix() if engine.vm != null else PackedStringArray(), true)
	elif app_state in [AppState.MAP_SELECT, AppState.MAP_EXIT]:
		extra_ui_renderer.render_map(_map_mask(), map_hovered_place, _map_pressed, _map_preview)
		if app_state == AppState.MAP_EXIT:
			_render_game_exit()
		elif avg_menu_open:
			system_ui_renderer.render_menu_win(true)
	elif app_state == AppState.SONG_SELECT:
		_paint_song_selector(true)
	elif app_state == AppState.RANKING_MENU:
		extra_ui_renderer.ranking.paint()
	elif app_state == AppState.ALBUM_MENU:
		extra_ui_renderer.render_album(album_page, album_hovered_slot, album_viewing_cg, system_data.get_good_end_count(), system_data.get_bad_end_count(), system_data.unlocked_cgs, album_viewing_variant)
	elif app_state == AppState.MUSIC_MODE:
		extra_ui_renderer.render_music_sel(music_sel_track, music_sel_playing, music_sel_repeat_one, music_sel_repeat_all, music_sel_elapsed, music_sel_hovered, String(extra_ui_renderer.captured_music_sel().get("id", "")))
	elif app_state == AppState.OPENING:
		if not opening_mpeg_active:
			# Present the first visible Hy tick immediately, without advancing the timeout.
			extra_ui_renderer.render_opening_frame(maxf(opening_elapsed, HyExtraUiRenderer.OPENING_FIRST_TICK), opening_duration)
	elif app_state == AppState.ENDING:
		extra_ui_renderer.render_ending_frame(ending_elapsed, ending_duration)


func _on_vm_dialogue(_speaker: String, text: String) -> void:
	# Positioning redraws existing rows immediately; reveal only the appended run.
	avg_visible_chars = float(maxi(0, engine.vm.message_buffer.length() - text.length())) if engine.vm != null else 0.0
	if perf_probe != null:
		perf_probe.authored_text(self, int(avg_visible_chars))
	if engine.vm != null:
		# SR stores this interval once for the newly appended run. 427549
		# sets delay zero for leading CP932 8179 (U+3010), independent of mode.
		_reveal_owner_id = engine.vm.get_instance_id()
		_reveal_interval = config_state.typewriter_delay_units(engine.vm.text_speed, engine.vm.dispatch_override)
		# 4361AC clears only the button at a newly presented unread event.
		# Ctrl remains independent, as does a later explicit button re-press.
		if avg_skip_mode and not engine.vm.authored_text_was_read:
			avg_skip_mode = false
		# 436178: skip active at output starts an instant reveal, unlike late skip.
		if _reveal_interval == 0 or text.begins_with("【") or (engine.vm.dispatch_override and _skip_requested()):
			avg_visible_chars = float(engine.vm.message_buffer.length())
			if perf_probe != null:
				perf_probe.reveal(self)
	avg_dirty = true


func _on_vm_choice(_choices: PackedStringArray) -> void:
	avg_selected_choice = 0
	avg_dirty = true


func _on_vm_stage(cmd: String, args: Array) -> void:
	if cmd == "NOVEL_MODE" and engine.vm.pause_phase == SR01ScriptVM.Pause.MODE_SWITCH:
		if not avg_mes_visible:
			# The host-only H shortcut historically dispatches without
			# a visible envelope. Script-hidden RELEASED stays separate.
			engine.vm.pause_ticks = 0
			engine.vm.pause_phase = SR01ScriptVM.Pause.NONE
			avg_dirty = true
			return
		avg_visible_chars = 0.0
		avg_hovered_btn = ""
		surface_renderer.cancel_avg_press()
		# 436476–4364DA selects both endpoints from raw +82/+84 even
		# when protected. 42625A still prevents same-delivery dispatch.
		var cut := _skip_requested()
		if cut:
			engine.vm.pause_ticks = 0
			engine.vm.pause_phase = SR01ScriptVM.Pause.MODE_SWITCH_RELEASED
		surface_renderer.retarget_mode_calendar(build_avg_render_state(), cut)
	elif cmd == "PLACE_LABEL":
		# 00436f58/00433720: only start when enabled and art exists.
		_place_tick_fraction = 0.0
		avg_place_tick = 0 if config_state.place_show != 0 and vfs.exists(HySurfaceRenderer.place_path(args[0])) else -1
	elif cmd in ["SCREEN_FX1", "SCREEN_FX2"] and args.size() >= 2:
		surface_renderer.request_calendar(cmd, args[0], args[1], build_avg_render_state())
	elif cmd == "ACTOR_BANK_DRAW" and args.size() == 2:
		_last_committed_stage_state["chars"] = args[0].duplicate()
		surface_renderer.stage_actors.begin_motion(args[0], surface_renderer.vfs,
			surface_renderer.load_surface, int(args[1]), _skip_unprotected())
		engine.vm.waiting_stage = true
	elif cmd in ["CHARA_COMMIT", "CHARA_SHIFT"] and args.size() >= 2:
		_last_committed_stage_state["chars"] = args[1].duplicate()
		var move_mode := 0
		if cmd == "CHARA_SHIFT" and not _skip_unprotected():
			# 426DCC right shift uses native mode 2; 426E30 left is 1.
			move_mode = 2 if int(args[0]) > 0 else 1
		surface_renderer.commit_stage_actors(args[1], move_mode)
	elif cmd == "STAGE_DRAW" and args.size() >= 3:
		var next_bg := int(args[0])
		var next_chars: Array = args[1]
		var trans := int(args[2])
		var variant := HySurfaceRenderer.stage_variant(next_bg, engine.vm.time_hour, engine.vm.place_id)
		var old_stage := _last_committed_stage_state.duplicate()
		if old_stage.get("masked_window_rain", false):
			old_stage.rain_level = engine.vm.rain_level
		var effect := engine.profile.stage_transition(trans) if engine.profile != null else HyStageTransition.legacy(trans)
		var skip := _skip_unprotected()
		_uniform_release_owner = 0
		# When the script already owns a skip, native Stage bypasses
		# local-draw effects before allocating/loading their assets.
		if not effect.draw_stepped or not skip:
			effect = surface_renderer.stage_effect_for_presentation(effect)
		if effect.ticks > 0 and not skip:
			# 429F2D keeps bank 0 if neither the stage image nor weather
			# selector changed; 429F4C copies it only on the full draw path.
			var stage_changed := int(old_stage.get("stage_asset", -1)) != int(variant.stage_asset) \
				or bool(old_stage.get("masked_window_rain", false)) != bool(variant.masked_window_rain)
			var retain_weather := args.size() > 4 and bool(args[4]) and stage_changed \
				and config_state.effect_mode == 0 and not engine.vm.rain_active
			# Hold dispatch at the stage commit, before the next script operand.
			surface_renderer.snapshot_stage_for_effect(old_stage, effect, retain_weather)
			avg_transition_duration = effect.ticks / 30.0
			avg_transition_elapsed = 0.0
			engine.vm.waiting_stage = true
			# A01 uses raw selector 3, the ordinary kernel-0 fade.
			# Keep other controllers and Simple Display out of this change.
			if trans == 3 and config_state.effect_mode == 0 and effect.paint == HyStageTransition.Paint.UNIFORM and effect.kernel == 0:
				_uniform_release_owner = engine.vm.get_instance_id()
		elif effect.ticks > 0 or effect.paint == HyStageTransition.Paint.CUT:
			surface_renderer.set_transition_progress(1.0)
		elif trans >= 0 and (int(_last_committed_stage_state.get("bg_id", -2)) != next_bg
				or _last_committed_stage_state.get("stage_asset", next_bg) != variant.stage_asset
				or _last_committed_stage_state.get("chars", []) != next_chars):
			surface_renderer.snapshot_stage_for_effect(old_stage, effect)
			avg_transition_elapsed = 0.0
			avg_transition_duration = LEGACY_WIPE_DURATION
		# Snapshot the outgoing actor's current overlays above, then bind the
		# incoming ids; rendering an old stage must never inherit new clocks.
		# 436C4C commits the full stage first on unprotected skip.
		# Do not treat pre-commit records as actors in that new bank.
		var move_mode := int(args[3]) if args.size() > 3 and not skip else 0
		_commit_full_stage(next_bg, next_chars, variant, move_mode)
		var cold_entry_pc := _cold_wait_entry_pc
		_cold_wait_entry_pc = -1 # Only the first Stage commit can own this proof.
		if cold_entry_pc >= 0 and config_state.effect_mode == 0 and not _skip_requested() \
				and not Input.is_physical_key_pressed(KEY_CTRL) \
				and engine.vm.waiting_stage and engine.profile != null \
				and engine.profile.cold_wait_entry_calendar(engine.vm.current_scene_alias,
					cold_entry_pc, engine.vm.pc, next_bg, trans):
			surface_renderer.seed_entry_calendar(build_avg_render_state())
		# 429F95..429FB6: only the 128 resolved CG slots affect SRSys.
		var asset_id := int(variant.stage_asset)
		if asset_id >= 500 and asset_id < 628 and system_data.unlock_cg(asset_id - 500):
			system_data.save_to_sandbox(engine.codec, saves)
	avg_dirty = true


static func _audio_position_arg(args: Array, index: int) -> Vector2i:
	# Older producers may supply integer loop/flag values in these slots.
	return args[index] if index < args.size() and args[index] is Vector2i else Vector2i.ZERO


func _bgm_path(id: int) -> String:
	if engine.profile != null:
		return engine.profile.resolve_bgm_file_path(engine.game_dir, id)
	return UrgalResourcePath.child(engine.game_dir, "BGM/Track%02d.bgm" % id)


func _restore_slot_audio() -> void:
	# 420ACA..420B17 resets playback before 4357FE..43587D restores loops.
	# Commit only after validating the entire slot. Never replay script events,
	# consume pending placement, or unlock a track just because it was loaded.
	var vm := engine.vm
	if audio_mgr.owns_title_bgm():
		audio_mgr.stop_title_bgm(true) # 4207A6..4207AB / 42082A..42082F
	else:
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
	if _cold_wait_audio_events != null:
		_cold_wait_audio_events.append([cmd, args.duplicate()])
		return
	if cmd in ["VOICE_PLAY", "SE_ONCE"] and _skip_unprotected(): # 43654C / 43670C
		return
	match cmd:
		"BGM_PLAY":
			if not args.is_empty():
				var bgm_id := int(args[0])
				var bgm_path := _bgm_path(bgm_id)
				var looped := bool(args[1]) if args.size() > 1 else true
				# 4270B0 belongs to 0x90, not ordinary BGM playback.
				audio_mgr.play_vm_bgm(bgm_path, looped, args.size() > 2 and bool(args[2]))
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
				var voice_id := int(args[0])
				var measured := int(perf_probe.begin_voice(self, voice_id)) if perf_probe != null else -1
				var stream := audio_mgr.play_voice_id(voice_id, engine.game_dir, sid, null, _audio_position_arg(args, 1))
				if measured >= 0:
					perf_probe.end_voice(measured, stream != null)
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
	var history := PackedStringArray()
	var session := PackedStringArray()
	if engine.vm != null:
		history = engine.vm.native_history.duplicate()
		session = engine.vm.session_history.duplicate()
		for entry in engine.vm.dialogue_log:
			session.append(SR01ScriptVM.backlog_line(entry))
	if not _start_scene(script_name, history, session):
		push_error("[HyPlayer] VM requested scene '%s' could not be resolved in HySceneTable or Script/" % script_name)


func _on_vm_rhythm(raw_song_param: int) -> void:
	var decoded := engine.profile.decode_rhythm_trigger(raw_song_param) if engine.profile != null else {"song_code": "", "mode": 0}
	var code := String(decoded.get("song_code", ""))
	if app_state != AppState.AVG or engine.vm == null or not engine.vm.waiting_rhythm or engine.vm.pending_song_id != raw_song_param:
		return # A stale signal must not replace an unrelated active screen.
	start_musicu_session(code, true)


func _on_vm_map() -> void:
	open_map_select()
	_map_owner_id = engine.vm.get_instance_id()
	_map_menu_owner_id = _map_owner_id


func _on_vm_ending(p_ending_id: int) -> void:
	_media_owner_id = engine.vm.get_instance_id()
	start_ending(p_ending_id)


func _on_vm_movie(_movie_id: int) -> void:
	var vm := engine.vm
	_media_owner_id = vm.get_instance_id()
	start_opening()
	_opening_dispatch_identity.assign([_media_owner_id, vm.script_id, vm.script_checksum, vm.pc])


func _on_vm_return_title() -> void:
	enter_title()


func _on_vm_bgm_unlocked(track_id: int) -> void:
	if system_data.unlock_bgm(track_id):
		system_data.save_to_sandbox(engine.codec, saves)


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
	if vm.script_id <= 0 or not vfs.exists(name):
		return false
	var image := SR01ScriptVM.parse_script_image(vfs.read_bytes(name))
	return not image.is_empty() and image.id == vm.script_id and image.checksum == vm.script_checksum and image.code == vm.code \
		and Checkpoint.valid_resume_pc(image, vm.pc) and Checkpoint.valid_resume_pc(image, vm.pc - 2) \
		and image.code.decode_u16(vm.pc - 2) == 0x80 and _map_pin_available()


func save_slot(slot_idx: int) -> Error:
	var vm := engine.vm
	if vm == null or vm.halted or vm.waiting_stage or vm.pause_phase != SR01ScriptVM.Pause.NONE or vm.waiting_media != SR01ScriptVM.Media.NONE or vm.waiting_rhythm or vm.call_stack.size() != vm.call_frames.size():
		return ERR_UNAVAILABLE
	if slot_idx < 0 or slot_idx >= HyOriginalLayout.SAVE_TOTAL_SLOTS or (vm.waiting_map and not _can_checkpoint_map(vm)):
		return ERR_UNAVAILABLE
	var map_view := {}
	if vm.waiting_map:
		map_view = {"hover": map_hovered_place, "preview_tag": _map_preview.tag,
			"preview_x": _map_preview.x, "preview_visible": _map_preview.visible, "tick": _map_tick_accum}
	var checkpoint := Checkpoint.capture(vm, engine.codec, avg_selected_choice, avg_visible_chars, avg_place_tick, map_view)
	if checkpoint.is_empty():
		return ERR_INVALID_DATA
	# Publish once, even when only presentation changed. Loading a legacy
	# pair is read-only; migrate it only when the user saves over that slot.
	var fname := Checkpoint.slot_name(slot_idx)
	var previous := saves.read_bytes(fname, HySaveFormat.MAX_NATIVE_SLOT_SIZE) if saves.has_file(fname) else PackedByteArray()
	var err := saves.write_bytes_atomic(fname, checkpoint)
	if err == OK:
		flush_authored_reads()
	if err == OK and previous.slice(0, 4) == HySaveFormat.SAVE_MAGIC.to_ascii_buffer():
		var old := _companion_name(fname, previous)
		if saves.has_file(old):
			DirAccess.remove_absolute(saves.get_file_path(old))
	return err


# Retain the existing private companion-name query, but not a second format rule.
static func _companion_name(fname: String, raw: PackedByteArray) -> String:
	return Checkpoint.companion_name(fname, raw)


func load_slot(slot_idx: int) -> bool:
	if slot_idx < 0 or slot_idx >= HyOriginalLayout.SAVE_TOTAL_SLOTS:
		return false
	# Re-read only the target at commit, including any bound legacy state.
	var meta := {}
	var prepared := _checkpoint_reader().prepare(slot_idx, meta)
	if app_state == AppState.LOAD_MENU and slot_idx < save_slots_meta.size():
		var previous := save_slots_meta[slot_idx]
		save_slots_meta[slot_idx] = meta
		if prepared.is_empty() or previous.get("fingerprint") != meta.get("fingerprint"):
			if not prepared.is_empty():
				meta.reason = "Reselect"
			elif meta.reason.is_empty():
				meta.reason = "Removed"
			save_selected_slot = -1
			_render_current_state()
			return false
	if prepared.is_empty():
		return false
	_cold_title_entry = false
	var vm: SR01ScriptVM = prepared.vm
	var state: Dictionary = prepared.state
	_finish_map_slot_picker()
	engine.vm = vm
	_pause_elapsed = 0.0
	_budget_resume_id = vm.get_instance_id() if _runnable(vm) else 0
	avg_auto_accum = 0.0
	_restore_slot_audio()
	_connect_vm_signals()
	avg_current_script = "scr%04d" % vm.script_id
	var tick: Variant = state.get("place_tick", -1)
	_place_tick_fraction = 0.0
	avg_place_tick = tick if tick is int and tick >= 0 and tick < HySurfaceRenderer.PLACE_HIDE_TICK and config_state.place_show != 0 else -1
	app_state = AppState.AVG
	_reset_avg_presentation(int(state.get("selected", 0)), float(state.get("visible", vm.message_buffer.length())), vm)
	if vm.waiting_map:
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
