extends Control

const NativeCanvasLayout = preload("res://scripts/native_canvas_layout.gd")
const NativeApplicationLifecycle = preload("res://scripts/native_application_lifecycle.gd")
const NativeAndroidInsets = preload("res://scripts/native_android_insets.gd")
signal android_safe_area_changed
## Owned native CPU widget projection after the scheduler's publish, not scan-out.
signal native_window_projection_committed
const NativeRenderGeometry = preload("res://scripts/native_render_geometry.gd")
const NativeAffineControl = preload("res://scripts/native_affine_control.gd")
const NativeUiModal = preload("res://scripts/native_ui_modal.gd")
const NativeRuntimeKernel = preload("res://scripts/native_runtime_kernel.gd")
const NativeBitmapCompositor = preload("res://scripts/native_bitmap_compositor.gd")

const CsxVMReader = preload("res://scripts/csx_vm.gd")
const CsxHostClass = preload("res://scripts/csx_host.gd")
const PlayerSettingsState = preload("res://scripts/player_settings_state.gd")
const NativeScrollView = preload("res://scripts/native_scroll_view.gd")
const NativeGroupMask = preload("res://scripts/native_group_mask.gd")
const NATIVE_TONE_SHADER: Shader = preload("res://shaders/native_tone.gdshader")
const NATIVE_SPRITE_EFFECT_SHADER: Shader = preload("res://shaders/native_sprite_effect.gdshader")
const NATIVE_SPRITE_EFFECTS := {
	"TileImage": 1, "FilterWhite": 2, "FilterLight": 3, "FilterBlack": 4, "FilterDark": 5,
	"RasterScroll": 6, "WaveCircle": 7, "ShadingOff": 8, "ShadingLight": 9,
}
const NativeButtonView = preload("res://scripts/native_button_view.gd")
const NativeGlyphText = preload("res://scripts/native_glyph_text.gd")
const NativeTextStyle = preload("res://scripts/native_text_style.gd")
const NativeMessageFadeEffect = preload("res://scripts/native_message_fade_effect.gd")
const BoundedFileReader = preload("res://scripts/bounded_file_reader.gd")
const MeiGroupDecoder = preload("res://scripts/mei_group_decoder.gd")
const MeiSeekDecoder = preload("res://scripts/mei_seek_decoder.gd")
const MeiPcmController = preload("res://scripts/mei_pcm_playback_preview.gd")
const MeiPresentedSampleClock = preload("res://scripts/mei_presented_sample_clock.gd")
const MAX_MEI_FILE_BYTES := 128 * 1024 * 1024
const MAX_MEI_GOP_BUFFER_BYTES := 64 * 1024 * 1024
const MEI_MAX_DECODES_PER_TICK := 3
const MEI_MAX_INDEX_STEPS_PER_TICK := 256
const MEI_MAX_ADVANCES_PER_TICK := 8
const MEI_SOFT_TICK_BUDGET_USEC := 6_000
const SAVE_LOAD_SYNC_STEP_BUDGET := 1_000_000

# Participate in GUI picking, not just the pressed handler, so a miss on
# a transparent pixel allows an underlying control to receive the pointer.
class NativeSpriteButton extends TextureButton:
	var sprite_ref: WeakRef
	func _has_point(point: Vector2) -> bool:
		var sprite := sprite_ref.get_ref() as CsxHostClass.HostSprite if sprite_ref != null else null
		return sprite != null and sprite.accepts_projected_button_pointer(point, size)


var game_dir: String = ""
var save_dir_override: String = ""
var use_cotomi_game_saves := false
var csx_script_path: String = ""
var host: CsxHostClass = null
var vm: CsxVMReader = null
var runtime_kernel := NativeRuntimeKernel.new()
var settings_state = PlayerSettingsState.new()
const NATIVE_CONFIG_AUDIO := {
	"bgm": ["volBgm", "SetBgmVolume"],
	"se": ["volSe", "SetSeVolume"],
	"system": ["volSysSe", "SetSysSeVolume"],
	"voice": ["volVoice", "SetVoiceVolume"],
}
var runtime_shutdown: bool = false

# UI Nodes
var bg_rect: TextureRect
var bustup_container: Control
var bustup_rects: Array[TextureRect] = []
var adv_cg_layer: Control
var adv_cg_canvas: Control
var adv_cg_rect: TextureRect
var adv_cg_material: ShaderMaterial
var adv_temp_layer: Control
var adv_temp_canvas: Control
var adv_temp_controls: Dictionary[int, TextureRect] = {}
var adv_temp_materials: Dictionary[int, ShaderMaterial] = {}
var runtime_error := ""
var title_label: Label

# Legacy per-character audio state (independent of modal projection).
var voice_char_mutes: Dictionary = {
	"ID_SORA": false,
	"ID_AKIRA": false,
	"ID_NAO": false,
	"ID_KAZUHA": false,
	"ID_MOTOKA": false,
	"ID_KOZUE": false,
	"ID_YAHIRO": false,
	"ID_RYOUHEI": false,
	"ID_OTHER": false
}



# Diagnostics for an authored UI feature unavailable in the current context.

# Title Screen UI Nodes
var title_panel: PanelContainer
var is_title_mode: bool = false
var native_appreciation_mode: bool = false
var start_in_title: bool = false
var start_scenario: String = "00_Z000"
var host_window_layer: Control
var host_window_canvas: Control
var story_window_compositor_active: bool = false
var host_sprite_controls: Dictionary = {}
var host_texture_opacity_cache: Dictionary = {}
var host_texture_opacity_cache_sweep_ticks: int = 0
var last_host_input_was_pointer: bool = false
var _native_input_suspended := false
var _native_pointer_commit_canceled := false
var _native_input_blocked_viewport: WeakRef
var _native_application_running := false
var _presentation_held := false
var _pending_tone_filter: Variant = null
var _presented_activations: Dictionary[int, int] = {}
var host_window_last_layout_bounds := Rect2()
var _android_gesture_insets := Vector4i.ZERO
var _android_layout_bounds := Rect2()
var _android_insets_viewport := Rect2()
var _projected_redraw_window_id: int = 0
var _modal_focus_window_id := -1
var _modal_focus_stack: Array[Dictionary] = []
var _last_projected_native_focus: WeakRef
var _projected_redraw_window_revision: int = -1
var _projected_redraw_host_revision: int = -1
var _projected_modal_cancel := PackedInt64Array()
# null outside synchronous projection, 0 when that projection has no CG.
# Snapshot only identity; do not pin a CSX-authored sprite across frames.
var _projecting_cg_identity: Variant = null

# Temporary nil reference for the independently retired Save/Load overlay.

# Tone Filter Shader
var tone_material: ShaderMaterial
var _cg_coverage_lut: WeakRef
var _cg_coverage_preserves_opaque := false

# Video Player
# FileAccess owns virtual/PCK overlay semantics. One detached task holds
# one bounded compressed read; native admission charges the borrowed
# input and the independent immutable worker copy before taking ownership.
class PackedMeiInput extends RefCounted:
	var task := -1
	var path: String
	var result: Dictionary

	func begin(filename: String) -> bool:
		path = filename
		task = WorkerThreadPool.add_task(_read, false, "Read packed MEI")
		return task >= 0

	func _read() -> void:
		result = BoundedFileReader.read(path, MAX_MEI_FILE_BYTES)

	func ready() -> bool:
		return task >= 0 and WorkerThreadPool.is_task_completed(task)

	func finish() -> Dictionary:
		if task < 0:
			return {}
		var status := WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		var completed := result
		result = {}
		return completed if status == OK else {}


var mei_video_backdrop: ColorRect
var mei_video_rect: TextureRect
var mei_movie_texture: ImageTexture
var mei_movie_image: Image
var _mei_display_reservation: RefCounted
var _mei_anchor_reservation: RefCounted
var mei_audio_player: AudioStreamPlayer
var mei_movie_codec: Object
var mei_movie_open_path := ""
var mei_movie_decoded: Dictionary = {}
var mei_movie_bytes := PackedByteArray()
var mei_movie_frames: Array = []
var mei_movie_queue: Array[Dictionary] = []
var _mei_group_job: MeiGroupDecoder
var _mei_loop_seek_job: MeiSeekDecoder
var _mei_background_generation := 0
var _mei_background_rewind := -1
var _mei_authored_seek_ticket: CsxHostClass.MovieSeekTicket
var _mei_authored_seek_codec: Object
var _mei_authored_previous_rewind := -1

var _mei_retiring_codec: Object
var _mei_open_ticket: CsxHostClass.MovieOpenTicket
var _mei_open_codec: Object
var _mei_open_paths: Array[String] = []
var _mei_open_packed_read: PackedMeiInput
var _mei_open_packed_bytes := PackedByteArray()
var _mei_retiring_packed_read: PackedMeiInput
var _mei_open_generation := 0
var _mei_open_audio_decoded: Dictionary = {}
var _mei_open_stream: MeiPcmController
var _mei_open_busy_since := -1
var _mei_open_prime_deadline := -1
const MEI_STREAM_ADMISSION_TIMEOUT_USEC := 1_500_000
const MEI_STREAM_PRIME_TIMEOUT_USEC := 5_000_000
var _mei_stream_audio: MeiPcmController
var _mei_stream_clock := MeiPresentedSampleClock.new()
var _mei_retiring_stream: MeiPcmController
var _mei_retiring_transport_pcm: MeiPcmController
const MEI_PCM_TRANSPORT_TIMEOUT_USEC := 6_000_000

class MeiPcmTransport extends RefCounted:
	enum Kind { PLAY, RANGE, SEEK, REWIND }
	var kind: Kind
	var control: CsxHostClass.MovieTransportTicket
	var authored_seek: CsxHostClass.MovieSeekTicket
	var decoder: Object
	var old_audio: MeiPcmController
	var audio: MeiPcmController
	var seek: MeiSeekDecoder
	var old_scope := -1
	var owner := -1
	var path := ""
	var deadline := 0
	var cursor := 0
	var loop_first := 0
	var loop_last := 0
	var repeat := false
	var playback_mode := 0
	var flags := 0
	var previous_rewind := -1
	var sample_first := 0
	var sample_end := 0
	var shared_bytes := 0
	var cached_picture := false
	var short_period: MeiPcmController.ShortPeriod
	var short_failed := false
	var short_installed := false

var _mei_pcm_transport: MeiPcmTransport
var _mei_short_loop_observed := 0
var mei_pcm_short_loop_installs := 0
var mei_pcm_short_loop_audible_periods := 0
const MEI_PCM_LOOP_LOOKAHEAD_SECONDS := 1.25
const MEI_PCM_LOOP_RAW_LIMIT := 128 * 1024
const MEI_PCM_LOOP_PICTURE_CACHE_BYTES := 16 * 1024 * 1024

class MeiLoopPictureCheckpoint extends RefCounted:
	var codec: Object
	var path := ""
	var owner := -1
	var width := 0
	var height := 0
	var flags := 0
	var retained_bytes := 0
	var picture: MeiSeekDecoder

var _mei_loop_picture_checkpoint: MeiLoopPictureCheckpoint
var mei_pcm_loop_checkpoint_reuses := 0

class MeiPcmLoopSplice extends RefCounted:
	var owner := -1
	var scope := -1
	var codec: Object
	var path := ""
	var old_audio: MeiPcmController
	var next_audio: MeiPcmController
	var next_seek: MeiSeekDecoder
	var initial_picture := false
	var checkpoint_bytes := 0
	var video_started := false
	var first_frame := 0
	var end_frame := 0
	var first_sample := 0
	var end_sample := 0
	var shared_bytes := 0
	var raw_packets: Array[Dictionary] = []
	var raw_bytes := 0
	var raw_failed := false
	var deadline := 0
	var audible_index := 0
	var uploaded := false

var _mei_pcm_loop_splice: MeiPcmLoopSplice
var mei_pcm_loop_splices := 0
var mei_pcm_loop_buffered_restarts := 0
var _mei_stream_source := false
var _mei_stream_extra_bytes := 0
var mei_adaptive_tiles_enabled := bool(ProjectSettings.get_setting("entis/experimental/mei_adaptive_macroblocks", false))
var _application_lifecycle := NativeApplicationLifecycle.new()
# Older native builds and deterministic tick tests can use the same scalar
# fallback path. OpenMovie and explicit SeekFrame retain their sync contracts.
var mei_movie_background_decode_enabled := true
var mei_movie_anchor_rgba := PackedByteArray()
var mei_movie_first_rgba := PackedByteArray()
var mei_movie_first_reference_rgba := PackedByteArray()
var mei_movie_anchor_index := -1
var mei_movie_displayed_index := -1
var mei_movie_frame_duration := 1.0 / 30.0
var mei_movie_width := 0
var mei_movie_height := 0
var mei_movie_elapsed := 0.0
var mei_movie_audio_clock_frame := 0
var mei_movie_audio_clock_enabled := true
var mei_movie_active := false
var mei_movie_loop := false
var mei_movie_loop_start_frame := 0
var mei_movie_loop_end_frame := -1
var mei_movie_repeat_portion := false
var mei_movie_instance_id := -1
var mei_movie_play_flags := 0
var mei_movie_no_skip_frame := false
var mei_movie_decode_flags := 0
var mei_movie_last_decode_error := ""

# Audio Nodes
var bgm_player: AudioStreamPlayer
var system_player: AudioStreamPlayer
var env_se_player: AudioStreamPlayer
var se_player: AudioStreamPlayer
var voice_player: AudioStreamPlayer
var audio_right_players: Dictionary = {}

# Execution state
var is_initialized := false
var is_running := false
var steps_per_frame := 3000
const STORY_VM_WORK_USEC := 8000
const NATIVE_TITLE_STEPS_PER_FRAME := 600
# Values from Entis Cotopha stdtype.ch MovieSprite::PlayFlag.
const MEI_PLAY_FLAG_LOOP := 0x0002
const MEI_PLAY_FLAG_NO_SKIP_FRAME := 0x0004
const MEI_PLAY_FLAG_NO_LOOP_FILTER := 0x0400
const MEI_PLAY_FLAG_USE_LOOP_FILTER := 0x0800
const MEI_FRAME_LOOP_FILTER_MASK := 0x0c
const MEI_GROUP_DECODE_ERROR := MeiGroupDecoder.ERROR
const MEI_GROUP_END_OF_STREAM := MeiGroupDecoder.END_OF_STREAM
const MEI_GROUP_READY := MeiGroupDecoder.READY


const AndroidGameImport = preload("res://scripts/android_game_import.gd")
const GameResourcePath = preload("res://scripts/game_resource_path.gd")
const AndroidImportScreen = preload("res://scripts/android_import_screen.gd")
var _android_import_screen: AndroidImportScreen
const FontSettings = preload("res://scripts/platform_font_settings.gd")
const FontProfile = preload("res://scripts/custom_font_profile.gd")
const AndroidFontShortcut = preload("res://scripts/android_font_shortcut.gd")
var _font_settings_screen: FontSettings
var _font_revision_on_open := -1
var _font_settings_pending := false


func _ready() -> void:
	_parse_arguments()
	_build_ui()
	_setup_audio()
	resized.connect(_layout_platform_fonts)
	if _uses_android_app_shell():
		AndroidFontShortcut.publish()
		if AndroidFontShortcut.take_request():
			_open_platform_fonts.call_deferred()
		else:
			_android_boot.call_deferred()
	elif OS.get_cmdline_user_args().has("--font-settings"):
		_open_platform_fonts.call_deferred()
	else:
		_start_engine.call_deferred()


func _uses_android_app_shell() -> bool:
	return OS.has_feature("android")


func _android_boot() -> void:
	if runtime_shutdown or not is_inside_tree():
		return
	# An explicit test fixture is separate from Android's remembered grant.
	if not game_dir.is_empty():
		var explicit_root := _normalize_game_root(game_dir)
		if not GameResourcePath.is_saf(explicit_root) and AndroidGameImport.is_usable_root(explicit_root):
			_launch_android_main(explicit_root)
			return
	var selected := AndroidGameImport.selected_root()
	if selected.is_empty():
		_show_android_import()
	elif not AndroidGameImport.has_read_grant(selected):
		_show_android_import("系统目录权限已失效，请重新选择原版目录。")
	else:
		var reason := AndroidGameImport.validate_root(selected)
		if reason.is_empty():
			_launch_android_main(selected)
		else:
			_show_android_import(reason)


func _show_android_import(status: String = "") -> void:

	if _android_import_screen == null:
		_android_import_screen = AndroidImportScreen.new()
		_android_import_screen.name = "AndroidImport"
		_android_import_screen.imported.connect(_launch_android_main)
		_android_import_screen.font_settings_requested.connect(_open_platform_fonts)
		add_child(_android_import_screen)
		android_safe_area_changed.connect(_layout_android_import)
	_layout_android_import()
	_android_import_screen.show_status(status)


func _layout_android_import() -> void:
	if _android_import_screen != null:
		var safe := _native_canvas_safe_rect()
		_android_import_screen.position = safe.position
		_android_import_screen.size = safe.size


func _can_open_platform_fonts() -> bool:
	if not is_inside_tree() or runtime_shutdown:
		return false
	if vm == null:
		return true
	if _presentation_held or not _runtime_is_in_title() or not _native_stack_contains("Title"):
		return false
	var modal := vm.front_native_modal_frame()
	return modal == null or modal.name == "Title"


func _open_platform_fonts() -> void:
	if _font_settings_screen != null:
		return
	if not _can_open_platform_fonts():
		# A warm launcher request must not reflow a line or discard play.
		_font_settings_pending = true
		return
	_font_settings_pending = false
	_clear_native_physical_input()
	_font_revision_on_open = FontProfile.revision()
	if _android_import_screen != null:
		_android_import_screen.hide()
	_font_settings_screen = FontSettings.new()
	_font_settings_screen.name = "PlatformFonts"
	_font_settings_screen.z_index = 100
	_font_settings_screen.closed.connect(_close_platform_fonts)
	add_child(_font_settings_screen)
	_layout_platform_fonts()


func _close_platform_fonts() -> void:
	if _font_settings_screen == null or runtime_shutdown:
		return
	# The Control owns its deletion; defer relaunch so its inputs cannot
	# escape into the original title while the chooser is being removed.
	_font_settings_screen = null
	if vm != null:
		if FontProfile.revision() != _font_revision_on_open:
			for wrapper in host_sprite_controls.values():
				if is_instance_valid(wrapper) and wrapper.has_meta("native_simple_projection"):
					wrapper.remove_meta("native_simple_projection")
			_publish_runtime_canvas()
	elif _android_import_screen != null:
		_android_import_screen.show()
	elif _uses_android_app_shell():
		_android_boot.call_deferred()
	else:
		_start_engine.call_deferred()


func _layout_platform_fonts() -> void:
	if _font_settings_screen != null:
		var safe := _native_canvas_safe_rect()
		_font_settings_screen.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		_font_settings_screen.position = safe.position
		_font_settings_screen.size = safe.size


func _poll_font_shortcut() -> void:
	if is_inside_tree() and not runtime_shutdown and AndroidFontShortcut.take_request():
		_open_platform_fonts()


func _service_platform_font_request() -> void:
	# Only explicit platform shortcuts/settings can open this utility.
	if _font_settings_pending and _can_open_platform_fonts():
		_open_platform_fonts.call_deferred()

func _launch_android_main(imported_root: String) -> void:
	if runtime_shutdown or not is_inside_tree():
		return
	if host != null or vm != null:
		# A previous boot failed after opening the old runtime. Restart the
		# scene with the newly committed slot rather than reusing VM state.
		get_tree().reload_current_scene()
		return
	game_dir = imported_root
	start_in_title = true
	_start_engine()
	if not is_initialized:
		_show_android_import("原版主菜单未能启动。请确认游戏版本并重新选择原版目录。")
		return
	if _android_import_screen != null:
		android_safe_area_changed.disconnect(_layout_android_import)
		_android_import_screen.queue_free()
		_android_import_screen = null


func _parse_arguments() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var a: String = args[i]
		if a == "--title":
			start_in_title = true
		elif a == "--scenario":
			if i + 1 < args.size() and not args[i + 1].begins_with("--"):
				start_scenario = args[i + 1]
				i += 1
		elif a.begins_with("--scenario="):
			start_scenario = a.substr(11)
		elif a == "--game-dir":
			if i + 1 < args.size() and not args[i + 1].begins_with("--"):
				game_dir = args[i + 1]
				i += 1
		elif a.begins_with("--game-dir="):
			game_dir = a.substr(11)
		elif not a.begins_with("--") and game_dir.is_empty():
			game_dir = a
		i += 1


func _normalize_game_root(path: String) -> String:
	if GameResourcePath.is_saf(path):
		return path if GameResourcePath.is_tree(path) else ""
	var root := path.strip_edges().replace("\\", "/").simplify_path()
	if root.get_extension().to_lower() == "csx":
		root = root.get_base_dir()
	if root.get_file().to_lower() == "system":
		root = root.get_base_dir()
	return root


func _resolve_game_script() -> Dictionary:
	var roots: Array[String] = []
	if not game_dir.strip_edges().is_empty():
		roots.append(_normalize_game_root(game_dir))
	# A chosen SAF folder is authoritative. Do not fall back to staged
	# assets or a stale private copy if access disappears mid-launch.
	if not GameResourcePath.is_saf(game_dir):
		var environment_dir := OS.get_environment("YOSUGA_GAME_DIR").strip_edges()
		if not environment_dir.is_empty():
			roots.append(_normalize_game_root(environment_dir))
		roots.append("res://assets")
		roots.append("user://game")

	var attempted_paths: Array[String] = []
	var visited: Dictionary = {}
	for root_path in roots:
		if root_path.is_empty() or visited.has(root_path):
			continue
		visited[root_path] = true
		for relative_path in ["system/yosuga.csx", "yosuga.csx"]:
			var candidate := GameResourcePath.child(root_path, relative_path)
			attempted_paths.append(candidate)
			if FileAccess.file_exists(candidate):
				return {"game_dir": root_path, "script_path": candidate, "attempted_paths": attempted_paths}
	return {"game_dir": "", "script_path": "", "attempted_paths": attempted_paths}


func _build_ui() -> void:
	anchor_right = 1.0
	anchor_bottom = 1.0

	# 1. Background layer
	bg_rect = TextureRect.new()
	bg_rect.name = "Background"
	bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	add_child(bg_rect)
	adv_cg_layer = Control.new()
	adv_cg_layer.name = "AdvCgSpriteLayer"
	adv_cg_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	adv_cg_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(adv_cg_layer)
	adv_cg_canvas = Control.new()
	adv_cg_canvas.name = "AdvCgSpriteCanvas"
	adv_cg_canvas.size = Vector2(800, 600)
	adv_cg_canvas.clip_contents = true
	adv_cg_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	adv_cg_layer.add_child(adv_cg_canvas)
	adv_cg_rect = TextureRect.new()
	adv_cg_rect.name = "NativeAdvCgSprite"
	adv_cg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	adv_cg_rect.stretch_mode = TextureRect.STRETCH_SCALE
	adv_cg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	adv_cg_canvas.add_child(adv_cg_rect)

	# Temporary native sprites are used by original AdvScreen transitions. Keep
	# them in the original 800x600 coordinate space between the background and
	# the bustup/dialogue layers.
	adv_temp_layer = Control.new()
	adv_temp_layer.name = "AdvTemporarySpriteLayer"
	adv_temp_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	adv_temp_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(adv_temp_layer)
	adv_temp_canvas = Control.new()
	adv_temp_canvas.name = "AdvTemporarySpriteCanvas"
	adv_temp_canvas.size = Vector2(800, 600)
	adv_temp_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	adv_temp_layer.add_child(adv_temp_canvas)

	# 2. Bustup container
	bustup_container = Control.new()
	bustup_container.name = "BustupContainer"
	bustup_container.size = Vector2(800, 600)
	bustup_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bustup_container)

	for i in range(5):
		var b_rect := TextureRect.new()
		b_rect.name = "Bustup_%d" % i
		b_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		b_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		b_rect.visible = false
		b_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bustup_container.add_child(b_rect)
		bustup_rects.append(b_rect)

	# Diagnostics are platform status only; never paint gameplay text or controls here.


	# 5. Video Player Layer
	_build_mei_player()

	# 6. Tone Filter Shader
	_setup_tone_shader()

	# Config, Save/Load, Voice Details and History fallback surfaces are
	# constructed only when requested, never just to shadow a native window.

	# Title Screen Overlay
	_build_title_screen_ui()

	# 12. Appreciation / Gallery & Jukebox Overlay

	# 13. Fullscreen CG Viewer Overlay

func _build_mei_player() -> void:
	mei_video_backdrop = ColorRect.new()
	mei_video_backdrop.name = "NativeMeiVideoBackdrop"
	mei_video_backdrop.color = Color.BLACK
	mei_video_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mei_video_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mei_video_backdrop.visible = false
	add_child(mei_video_backdrop)
	mei_video_rect = TextureRect.new()
	mei_video_rect.name = "NativeMeiVideo"
	mei_video_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mei_video_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mei_video_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mei_video_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mei_video_rect.visible = false
	add_child(mei_video_rect)
	mei_audio_player = AudioStreamPlayer.new()
	mei_audio_player.name = "MeiAudioPlayer"
	add_child(mei_audio_player)


func _setup_audio() -> void:
	bgm_player = AudioStreamPlayer.new()
	bgm_player.name = "BgmPlayer"
	add_child(bgm_player)

	system_player = AudioStreamPlayer.new()
	system_player.name = "SystemPlayer"
	add_child(system_player)

	env_se_player = AudioStreamPlayer.new()
	env_se_player.name = "EnvSePlayer"
	add_child(env_se_player)

	se_player = AudioStreamPlayer.new()
	se_player.name = "SePlayer"
	add_child(se_player)

	voice_player = AudioStreamPlayer.new()
	voice_player.name = "VoicePlayer"
	add_child(voice_player)
	for channel in ["bgm", "env_se", "se", "voice", "system"]:
		var right_player := AudioStreamPlayer.new()
		right_player.name = "%sRightPlayer" % channel.capitalize()
		add_child(right_player)
		audio_right_players[channel] = right_player


func _object_has_property(target: Object, property_name: String) -> bool:
	for property: Dictionary in target.get_property_list():
		if str(property.get("name", "")) == property_name:
			return true
	return false


func _report_runtime_error(message: String, fatal := false) -> void:
	# Errors are diagnostics, not invented elements over the authored canvas.
	if fatal:
		runtime_error = message
	push_error("[AdvPlayer] " + message)


func _start_engine() -> void:
	if runtime_shutdown or not is_inside_tree() or host != null or vm != null:
		return
	var game_files := _resolve_game_script()
	csx_script_path = str(game_files.get("script_path", ""))
	if csx_script_path.is_empty():
		_report_runtime_error("未找到原版脚本，无法启动播放器。", true)
		return
	game_dir = str(game_files.get("game_dir", ""))
	print("[AdvPlayer] Using game resources from: %s" % game_dir)

	host = CsxHostClass.new(game_dir)
	host.runtime_monotonic_provider = _foreground_usec
	host.platform_input_events = true
	host.cursor_position_provider = Callable(self, "_get_host_cursor_position")
	if not save_dir_override.is_empty():
		host.save_dir = save_dir_override
		host.use_cotomi_game_saves = use_cotomi_game_saves
		if use_cotomi_game_saves:
			var recovery := CsxHostClass.NativeFileCommit.recover(host.save_dir)
			if not recovery.get("ok", false):
				_report_runtime_error("Cotomi 存档恢复失败：%s" % recovery.get("error", ""), true)
				return
	host.bgm_player = bgm_player
	if _object_has_property(host, "system_player"):
		host.set("system_player", system_player)
	host.env_se_player = env_se_player
	host.se_player = se_player
	host.voice_player = voice_player
	host.audio_right_players = audio_right_players
	_restore_player_settings()
	_apply_config_state(false)

	host.movie_requested.connect(_on_movie_requested)
	host.movie_loop_portion_requested.connect(_on_movie_loop_portion_requested)
	host.movie_open_requested.connect(_on_movie_open_requested)
	host.movie_background_open_provider = _begin_background_movie_open
	host.movie_background_seek_provider = _begin_authored_movie_seek
	host.movie_background_transport_provider = _begin_authored_movie_transport
	host.movie_synchronous_native_seek_provider = _seek_authored_movie_synchronously
	host.movie_stop_requested.connect(_on_movie_stop_requested)
	host.movie_close_requested.connect(_on_movie_close_requested)
	host.movie_seek_requested.connect(_on_movie_seek_requested)
	host.tone_filter_updated.connect(_on_tone_filter_updated)

	vm = CsxVMReader.new(host)

	var csx_path := csx_script_path
	var load_res := vm.load_csx(csx_path)
	if not load_res.get("ok", false):
		_report_runtime_error("加载脚本失败: %s" % load_res.get("error", ""), true)
		return

	var pro_res := vm.execute_prologues()
	if not pro_res.get("ok", false):
		_report_runtime_error("Prologue 执行失败: %s" % pro_res.get("error", ""), true)
		return

	# A player launch runs the authored top-level application. Its CSX
	# dispatcher owns logo, title, new game, load, gallery and exit.
	if start_in_title:
		if _begin_native_application("main", "native-application"):
			is_initialized = true

		return

	var init_res := vm.call_function_sync("Initialize", [], 500_000)
	if not init_res.get("ok", false):
		_report_runtime_error("Initialize() 失败: %s" % init_res.get("error", ""), true)
		return

	var setup_res := vm.call_function_sync("SetupAdvScreen", [], 100_000)
	if not setup_res.get("ok", false):
		_report_runtime_error("SetupAdvScreen() 失败: %s" % setup_res.get("error", ""), true)
		return

	# Shared volumes come from native config; project mute is a separate mixer overlay.
	_sync_fallback_audio_from_native()
	_apply_config_state()
	is_initialized = true



	if not _activate_runtime_entry("ScenarioLoop", [start_scenario], "runtime-start"):
		_report_runtime_error("无法启动主剧情循环: %s" % vm.last_error, true)
		return

	is_running = true
	print("[AdvPlayer] Engine started successfully with ScenarioLoop('%s')." % start_scenario)


func _process(delta: float) -> void:
	run_runtime_frame(delta, Time.get_ticks_usec(), STORY_VM_WORK_USEC)
	_service_platform_font_request()


## Godot supplies ticks in production. Headless replay can supply the same
## sequence of frame instants without changing script or asset data.
func run_runtime_frame(delta: float, now_usec: int, work_usec: int = 0) -> void:
	if runtime_shutdown or _application_lifecycle.is_suspended() or _font_settings_screen != null:
		return
	_run_runtime_frame(_application_lifecycle.frame_delta(delta, now_usec),
		_application_lifecycle.foreground_usec(now_usec), work_usec)
	if not _presentation_held:
		_sync_native_cursor_visibility()


func _foreground_usec() -> int:
	return _application_lifecycle.foreground_usec(Time.get_ticks_usec())


func _run_runtime_frame(delta: float, now_usec: int, work_usec: int) -> void:
	if _mei_retiring_codec != null and _mei_retiring_codec.call("mei_background_idle"):
		_mei_retiring_codec = null
	_reap_packed_mei_reads()
	_reap_mei_stream()
	_advance_background_movie_open()
	_cleanup_abandoned_movie_owner()
	_advance_authored_movie_seek()
	var pending_pcm_control := _mei_pcm_transport
	_advance_mei_pcm_transport()
	var published_pcm_control := pending_pcm_control != null and _mei_pcm_transport == null \
		and (pending_pcm_control.control != null or pending_pcm_control.authored_seek != null)
	# A resolved native control owns this frame's published picture. Let
	# the script consume its returned status before advancing valid debt.
	if not published_pcm_control:
		_advance_mei_pcm_loop_splice()
		_process_mei_movie(delta)
	if not is_initialized:
		return
	# Clock-driven replay supplies no wall-time budget and uses synchronous
	# cache misses so worker completion cannot change its frame sequence.
	vm.allow_background_sprite_loads = work_usec > 0
	if host != null:
		host.advance_audio_envelopes(delta)
	if mei_movie_active:
		# Preserve movie ownership of frame scheduling. An already committed
		# authored seek may publish its suspended result without executing
		# subsequent story bytecode before the movie scheduler yields.
		if vm != null and (not vm.resume_completed_movie_seek() or not vm.resume_completed_movie_transport()):
			is_running = false
			_report_runtime_error(vm.last_error, true)
		return
	if _runtime_is_in_title():
		if not is_running:
			return
		_advance_runtime_animations(delta)
		_process_native_application_menu(now_usec)
		return
	if _is_story_paused():
		return

	_advance_runtime_animations(delta)
	runtime_kernel.settle_completed_reveal(vm, host)
	var slice := runtime_kernel.run_slice(vm, host, now_usec, steps_per_frame, true, Callable(), Callable(), work_usec)
	if slice.reason == NativeRuntimeKernel.Stop.ERROR:
		is_running = false
		_report_runtime_error("VM 执行中断: %s" % vm.last_error, true)
		print("[AdvPlayer] VM halted with error: ", vm.last_error)
		return
	# With the frontend acting as the outer game loop, a normal return from
	# ScenarioLoop (including confirmed ID_TITLE) must resume the original
	# Title entry after CSX runs cleanup. Never convert a VM failure into it.
	if not _native_application_running and is_running and vm.is_halted and vm.completed_entry_name == "ScenarioLoop" and vm.last_error.is_empty():
		_show_title_screen()
		return
	if _native_application_running:
		if vm.is_halted:
			_finish_native_application()
			return
	if _can_publish_after_slice(slice.reason):
		_publish_runtime_canvas()


func _is_story_paused() -> bool:
	# Native modal frames still run their own CSX input and animation loops.
	return not is_running


var _native_cancel_visual_frame: WeakRef
var _scroll_projection_source: WeakRef
var _scroll_projection_scope := -1


func _pending_scroll_projection() -> CsxHostClass.HostSprite:
	if host == null or _scroll_projection_source == null or _scroll_projection_scope != host.current_command_scope():
		return null
	var source := _scroll_projection_source.get_ref() as CsxHostClass.HostSprite
	if source == null or vm == null or source.get_root_window() != vm.native_ui_host_window():
		return null
	return source


func _can_publish_after_slice(slice_reason: int) -> bool:
	# A Story budget stop can interrupt any authored scene update. Keep the
	# existing projection until the continuation reaches a runtime boundary.
	if slice_reason == NativeRuntimeKernel.Stop.RESOURCE_WAIT or (slice_reason == NativeRuntimeKernel.Stop.BUDGET and (
		_presentation_held or not is_title_mode or not _runtime_is_in_title()
		or _pending_scroll_projection() != null
	)):
		_presentation_held = true
		return false
	_presentation_held = false
	_scroll_projection_source = null
	_scroll_projection_scope = -1
	return true


# Godot emits exactly one emulated mouse stream ahead of its raw touch
# events. Keep the normal GUI capture so native forms get first refusal, but
# deliver a bare game-canvas touch only after a valid release.
const NATIVE_TOUCH_TAP_SLOP_DP := 12.0
var _native_touch_down := false
var _native_touch_body := false
var _native_touch_moved := false
var _native_touch_start := Vector2.ZERO
var _native_touch_scope := -1
var _native_touch_window := -1
var _native_touch_modal := -1
var _native_touch_filter := -1
var _native_touch_restore_wait := -1
# The stock Android dispatcher can deliver the key and window callbacks
# on different frames for the same physical Back.
const NATIVE_SYSTEM_BACK_DUPLICATE_USEC := 100_000
var _native_back_accepted_usec := -NATIVE_SYSTEM_BACK_DUPLICATE_USEC


func _native_input_identity(object: Object) -> int:
	return object.get_instance_id() if object != null else -1


func _native_touch_tap_slop() -> Vector2:
	# Screen pixels and the viewport's input coordinates differ under the
	# Android stretch transform. Do not use authored 800×600 units as dp.
	var pixels := NATIVE_TOUCH_TAP_SLOP_DP
	if OS.get_name() == "Android":
		var dpi := DisplayServer.screen_get_dpi()
		if dpi > 0:
			pixels *= float(dpi) / 160.0
	var screen_scale := get_viewport().get_screen_transform().get_scale().abs()
	return Vector2(pixels / maxf(screen_scale.x, 0.001), pixels / maxf(screen_scale.y, 0.001))


func _clear_native_touch() -> void:
	_native_touch_down = false
	_native_touch_body = false
	_native_touch_moved = false
	_native_touch_scope = -1
	_native_touch_window = -1
	_native_touch_modal = -1
	_native_touch_filter = -1
	_native_touch_restore_wait = -1


func _native_touch_context_current() -> bool:
	return (host != null and vm != null
		and host.current_command_scope() == _native_touch_scope
		and _native_input_identity(vm.native_ui_host_window()) == _native_touch_window
		and _native_input_identity(vm.front_native_modal_frame()) == _native_touch_modal)


func _handle_native_touch_pointer(event: InputEventMouse) -> void:
	if event is InputEventMouseMotion:
		# Sliders have captured the emulated mouse. Do not let a motion
		# cross to a different authored window or command scope.
		if _native_touch_down and (host.current_command_scope() != _native_touch_scope
				or _native_input_identity(vm.native_ui_host_window()) != _native_touch_window):
			_abort_native_touch_capture()
		if not _native_touch_down:
			get_viewport().set_input_as_handled()
		elif not _native_touch_moved:
			var from_start := event.position - _native_touch_start
			_native_touch_moved = (from_start / _native_touch_tap_slop()).length_squared() > 1.0
		return
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if event.pressed:
		_clear_native_touch()
		if not _native_pointer_inside_canvas(event.position):
			get_viewport().set_input_as_handled()
			return
		# Budget stops can hold projection during the hidden MessageFrame's
		# actual wait. Lease this gesture to that wait, never to old controls.
		var restore := vm.native_dialogue_restore_wait() if not is_title_mode and is_running else null
		if _presentation_held and restore == null:
			get_viewport().set_input_as_handled()
			return
		_native_touch_down = true
		_native_touch_start = event.position
		_native_touch_scope = host.current_command_scope() if host != null else -1
		_native_touch_window = _native_input_identity(vm.native_ui_host_window()) if vm != null else -1
		_native_touch_modal = _native_input_identity(vm.front_native_modal_frame()) if vm != null else -1
		if restore != null:
			var filter := host.platform_input_filter()
			_native_touch_restore_wait = restore.get_instance_id()
			_native_touch_body = filter != null
			_native_touch_filter = _native_input_identity(filter)
			get_viewport().set_input_as_handled()
		return
	# Let Controls receive the release and clear private grabs. The guard
	# suppresses BaseButton.pressed from canceled/stale releases.
	var restore_tap := _native_touch_restore_wait != -1
	var can_deliver := not _presentation_held
	if restore_tap:
		can_deliver = _native_input_identity(vm.native_dialogue_restore_wait()) == _native_touch_restore_wait
		# There was no GUI press; the release cannot activate a Control.
		get_viewport().set_input_as_handled()
	if not _native_touch_down or not _native_touch_context_current() or not can_deliver or not _native_pointer_inside_canvas(event.position):
		_native_pointer_commit_canceled = true
		_clear_native_pointer_cancel.call_deferred()
	elif _native_touch_body and not event.is_canceled() and not _native_touch_moved:
		var from_start := event.position - _native_touch_start
		var filter := host.platform_input_filter()
		if (from_start / _native_touch_tap_slop()).length_squared() <= 1.0 and _native_input_identity(filter) == _native_touch_filter:
			var edge := event.duplicate() as InputEventMouseButton
			edge.pressed = true
			host.forward_platform_input(edge)
			host.forward_platform_input(event)
	_clear_native_touch()


func _input(event: InputEvent) -> void:
	if _native_input_suspended or runtime_shutdown:
		return
	if event is InputEventKey and (event.keycode == KEY_BACK or event.physical_keycode == KEY_BACK):
		if event.pressed and not event.echo:
			_dispatch_native_system_back()
		get_viewport().set_input_as_handled()
		return
	if _android_import_screen != null or _font_settings_screen != null:
		return
	# Godot can emit BaseButton.pressed for canceled mouse emulation. The
	# control may reset its visual state, but cannot commit a command.
	_native_pointer_commit_canceled = (event is InputEventScreenTouch or event is InputEventMouseButton) and event.is_canceled()
	if _native_pointer_commit_canceled:
		_clear_native_pointer_cancel.call_deferred()
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		last_host_input_was_pointer = true
		if event is InputEventMouseButton and event.pressed:
			_native_cancel_visual_frame = null
		if host != null and vm != null:
			_handle_native_touch_pointer(event)
		return
	# Releases must reach the same physical state even when a projected
	# control now owns the pointer or focus moved during the press.
	if host != null and (event is InputEventKey or event is InputEventMouseButton) and not event.is_pressed():
		host.forward_platform_input(event)
	# Cancel is not keyboard focus navigation and must not choose new art.
	var wants_cancel: bool = (
		(event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_ESCAPE or event.physical_keycode == KEY_ESCAPE))
		or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT)
	)
	if event is InputEventMouse or event is InputEventScreenTouch or event is InputEventScreenDrag:
		last_host_input_was_pointer = true
		if not wants_cancel and event is InputEventMouseButton and event.pressed:
			_native_cancel_visual_frame = null
	elif (event is InputEventKey and event.pressed and not wants_cancel) or (event is InputEventJoypadButton and event.pressed):
		last_host_input_was_pointer = false
		_native_cancel_visual_frame = null

	# Capture a quick cancel tap before the focused Godot Control can eat it.
	if wants_cancel and _deliver_front_modal_cancel(event):
		get_viewport().set_input_as_handled()


func _deliver_front_modal_cancel(event: InputEvent, consume_unbound := false) -> bool:
	if host == null or vm == null:
		return false
	var modal = vm.front_native_modal_frame()
	var window := vm.native_ui_host_window() as CsxHostClass.HostWindow
	if modal == null:
		return false
	if window == null:
		return consume_unbound
	var filter := _modal_input_filter(modal)
	if filter != null:
		var index := filter.authored_button_index_for_press(event)
		if index >= 0:
			_native_cancel_visual_frame = weakref(modal)
			runtime_kernel.submit_modal_cancel(host, window, modal, filter, index)
			return true
	return consume_unbound


# Original script may poll a loaded filter without OpenFilter. Bind to
# the exact instance queried by this continuation, never a lower form.
static func _modal_input_filter(modal: CsxVMReader.StackFrame) -> CsxHostClass.HostInputFilter:
	return modal.authored_input_filter_ref.get_ref() as CsxHostClass.HostInputFilter if modal.authored_input_filter_ref != null else null


# Positive request eligibility on the current projected modal, not a
# promise that script consumes it, closes a page, or exposes all actions.
func observe_modal_cancel_request() -> Dictionary:
	if (_projected_modal_cancel.is_empty() or not is_running or runtime_shutdown
			or not is_inside_tree() or not is_visible_in_tree() or not can_process() or not is_processing_input()
			or _presentation_held or _native_input_suspended or _native_pointer_commit_canceled or _native_touch_down
			or _android_import_screen != null or _font_settings_screen != null or host == null or vm == null
			or vm.host != host or vm.is_halted or host.runtime_shutdown or host.pending_command_count() != 0
			or host.has_pending_scoped_input_press() or not host.native_command_dispatch_windows.is_empty()
			or _pending_scroll_projection() != null or get_viewport().gui_disable_input or get_viewport().gui_is_dragging()
			or Input.is_key_pressed(KEY_ESCAPE) or Input.is_physical_key_pressed(KEY_ESCAPE)):
		return {}
	# These reads must not stamp modal ownership or expire/prune queued input.
	var window := vm.native_ui_host_window()
	var modal := vm.front_native_modal_frame(false)
	if (window == null or modal == null or not _native_window_poll_ready(window) or not window.has_polled_command_scope()
			or _projected_redraw_window_id != window.get_instance_id() or _projected_redraw_window_revision != window.redraw_revision
			or _projected_redraw_host_revision != host.runtime_redraw_revision):
		return {}
	var current := _modal_cancel_projection_stamp(window, modal, vm.native_modal_surfaces(modal, false))
	if current != _projected_modal_cancel:
		return {}
	var filter := _modal_input_filter(modal)
	var platform_filter := host.platform_input_filter()
	if (filter == null or filter.has_buffered_platform_input()
			or (platform_filter != null and platform_filter != filter and platform_filter.has_buffered_platform_input())
			or filter.authored_button_index_for_source("keyboard", KEY_ESCAPE) != modal.authored_input_filter_query):
		return {}
	return {"owner": "entis.front_modal", "scope": "authored_keyboard_request",
		"candidates": PackedStringArray(["cancel_request"]), "catalog_complete": false}


func _modal_cancel_projection_stamp(window: CsxHostClass.HostWindow, modal: CsxVMReader.StackFrame,
		surfaces: Array[CsxHostClass.HostSprite]) -> PackedInt64Array:
	var bound := PackedInt64Array()
	if (host == null or vm == null or window.host != host or not modal.has_native_command_poll
			or surfaces.is_empty() or surfaces.size() > 128 or modal.authored_input_filter_query < 0
			or modal.authored_input_filter_window != window.get_instance_id()
			or modal.authored_input_filter_scope != host.current_command_scope()):
		return bound
	var filter := _modal_input_filter(modal)
	if filter == null or filter.host != host:
		return bound
	var visible_owner := false
	# Include the actual ordered, currently projected owner roots. A new
	# popup or recycled frame/view cannot borrow the old request witness.
	for sprite in surfaces:
		if sprite.get_root_window() != window:
			return PackedInt64Array()
		var id := sprite.get_instance_id()
		var wrapper := host_sprite_controls.get(id) as Control
		if not is_instance_valid(wrapper) or not is_ancestor_of(wrapper):
			return PackedInt64Array()
		var eligible := sprite.is_visible and sprite.transparency < 256 and sprite.is_effectively_input_enabled() and wrapper.is_visible_in_tree()
		visible_owner = visible_owner or eligible
		bound.append(id)
		bound.append(int(eligible))
	if not visible_owner:
		return PackedInt64Array()
	var stamp := PackedInt64Array([vm.get_instance_id(), host.get_instance_id(), host.current_command_scope(),
		window.get_instance_id(), window.redraw_revision, host.runtime_redraw_revision, modal.get_instance_id(),
		filter.get_instance_id(), modal.authored_input_filter_revision])
	stamp.append_array(bound)
	return stamp


func _dispatch_native_system_back() -> void:
	if _native_input_suspended or runtime_shutdown:
		return
	# A backend delivering both a Back key and a window notification must
	# not close a child and then accidentally cancel its parent.
	var now := Time.get_ticks_usec()
	if now - _native_back_accepted_usec < NATIVE_SYSTEM_BACK_DUPLICATE_USEC:
		return
	_native_back_accepted_usec = now
	if _font_settings_screen != null:
		_font_settings_screen.request_cancel()
		return
	if _android_import_screen != null:
		# The OS owns Back while its picker is open. Stay on the chooser
		# if the game has not started.
		return
	if host == null or vm == null:
		return
	_abort_native_touch_capture()
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	if _deliver_front_modal_cancel(escape, true):
		return
	# Without a modal, only an authored input.xml binding may act on Back.
	# Never synthesize title/quit/settings commands in the mobile shell.
	host.forward_platform_input(escape)
	var release := escape.duplicate() as InputEventKey
	release.pressed = false
	host.forward_platform_input(release)


func _clear_native_pointer_cancel() -> void:
	_native_pointer_commit_canceled = false


func _native_window_poll_ready(window: CsxHostClass.HostWindow) -> bool:
	return window.accepts_command_ingress() and (not is_title_mode or window.has_polled_command_scope())


func _native_window_ready_for_input(window: CsxHostClass.HostWindow) -> bool:
	if not _native_window_poll_ready(window):
		return false
	var modal := vm.front_native_modal_frame() if vm != null else null
	# An authored form can paint before its opening command flush. Do not
	# take input on the new surface until its own continuation actually polls.
	return modal == null or modal.has_native_command_poll


func _can_deliver_native_sprite_input(sprite: CsxHostClass.HostSprite) -> bool:
	if _native_input_suspended or runtime_shutdown or _presentation_held:
		return false
	var owner := sprite.get_root_window() as CsxHostClass.HostWindow
	if owner != null and not _native_window_ready_for_input(owner):
		return false
	var modal := vm.front_native_modal_frame() if vm != null else null
	if modal == null:
		return sprite.is_effectively_input_enabled()
	return vm.native_ui_host_window() == sprite.get_root_window() and NativeUiModal.group_accepts_input(vm.native_modal_surfaces(modal), sprite)


func _gui_input(event: InputEvent) -> void:
	# Projected buttons and scroll controls get first refusal. For an
	# unclaimed pointer press, deliver the physical event, not a game ID.
	if _native_input_suspended or _android_import_screen != null or _font_settings_screen != null or host == null or not event is InputEventMouseButton or not event.is_pressed():
		return
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		if _native_touch_down and event.button_index == MOUSE_BUTTON_LEFT:
			var filter := host.platform_input_filter()
			# A bare touch cannot leak from an authored modal to the Story
			# or select a control that appeared during the gesture.
			var modal := vm.front_native_modal_frame() if vm != null else null
			if _native_touch_modal != -1 and (modal == null or modal.authored_input_filter_ref == null
					or modal.authored_input_filter_ref.get_ref() != filter):
				return
			_native_touch_body = filter != null
			_native_touch_filter = _native_input_identity(filter)
			accept_event()
		return
	if host.forward_platform_input(event):
		accept_event()


func _unhandled_input(event: InputEvent) -> void:
	if not _native_input_suspended and _android_import_screen == null and _font_settings_screen == null and event is InputEventKey and event.is_pressed() and not event.is_echo() and host != null and host.forward_platform_input(event):
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_dispatch_native_system_back()
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_clear_native_physical_input()
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_suspend_runtime_application()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_resume_runtime_application()
		_poll_font_shortcut.call_deferred()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_poll_font_shortcut.call_deferred()


func _abort_native_touch_capture() -> void:
	_clear_native_touch()
	for wrapper: Control in host_sprite_controls.values():
		if is_instance_valid(wrapper):
			var slider := wrapper.get_node_or_null("NativeScroll") as Slider
			if slider != null:
				NativeScrollView.cancel_drag(slider)


func _clear_native_physical_input() -> void:
	_abort_native_touch_capture()
	if host != null:
		host.clear_platform_input()
		host.clear_scoped_input_press()
	_native_cancel_visual_frame = null


func _suspend_native_input() -> void:
	if _native_input_suspended:
		return
	_native_input_suspended = true
	_clear_native_physical_input()
	var viewport := get_viewport()
	if viewport != null and not viewport.gui_disable_input:
		# Godot drops its GUI capture. The host guard above prevents a
		# synthetic release from committing an authored press.
		_native_input_blocked_viewport = weakref(viewport)
		viewport.gui_disable_input = true


func _resume_native_input() -> void:
	if not _native_input_suspended:
		return
	_clear_native_physical_input()
	if _native_input_blocked_viewport != null:
		var viewport := _native_input_blocked_viewport.get_ref() as Viewport
		_native_input_blocked_viewport = null
		if viewport != null:
			viewport.gui_disable_input = false
	_native_input_suspended = false


func _suspend_runtime_application() -> void:
	if runtime_shutdown:
		return
	var players: Array[AudioStreamPlayer] = [bgm_player, system_player, env_se_player, se_player, voice_player]
	for player: AudioStreamPlayer in audio_right_players.values():
		players.append(player)
	if not _application_lifecycle.suspend(Time.get_ticks_usec(), players):
		return
	_suspend_native_input()
	# Discard only in-flight pictures; a committed frame and the exact PCM
	# ring/clock survive. Pending original seek/loop ownership requeues its
	# decode when the next foreground frame runs.
	var rewind := _mei_background_rewind
	_cancel_mei_background()
	_mei_background_rewind = rewind
	if _mei_stream_audio != null:
		_mei_stream_audio.pause_application()
		_observe_mei_pcm(MeiPresentedSampleClock.Flow.PAUSED)


func _resume_runtime_application() -> void:
	if runtime_shutdown or not _application_lifecycle.resume(Time.get_ticks_usec()):
		return
	# Playback frozen by an existing transport must remain under its
	# transaction's ownership; only that owner can resume/replace its sink.
	if _mei_stream_audio != null and _mei_authored_seek_ticket == null and _mei_pcm_transport == null:
		_mei_stream_audio.resume_application()
	_resume_native_input()


func _advance_line() -> void:
	if host != null:
		runtime_kernel.advance(host)


func _update_bustups(project_sprite_views: bool = true) -> void:
	if vm == null:
		return
	var adv = vm.globals_by_name.get("adv", null)
	if not (adv is CsxVMReader.CsxInstance):
		return
	var base_sprite: Variant = adv.get_field("sprAdvBase")
	# Adv/HostWindow share tone data. Synchronize this before HostWindow
	# draws so the exact owner still receives the current material parameters.
	var active_tone_filter: CsxHostClass.HostToneFilter = base_sprite.tone_filter if base_sprite is CsxHostClass.HostSprite else null
	if tone_material != null and active_tone_filter != null:
		var lut := active_tone_filter.get_tone_texture()
		if _cg_coverage_lut == null or _cg_coverage_lut.get_ref() != lut:
			_cg_coverage_lut = weakref(lut)
		_cg_coverage_preserves_opaque = active_tone_filter.tone_texture_opaque_endpoint
		tone_material.set_shader_parameter("tone_lut", lut)
		tone_material.set_shader_parameter("tone_flags", active_tone_filter.tone_flags)
		tone_material.set_shader_parameter("use_tone_lut", true)
	elif tone_material != null:
		_cg_coverage_lut = null
		tone_material.set_shader_parameter("use_tone_lut", false)
		tone_material.set_shader_parameter("tone_lut", null)
	if project_sprite_views:
		_sync_adv_cg_sprite(adv.get_field("sprCg"))
		_sync_bustup_sprite_views(adv)
	# The runtime's pre-VM call only prepares tone inputs. The authored window
	# and all fallback views publish together from the completed VM batch.


func _sync_bustup_sprite_views(adv: CsxVMReader.CsxInstance, projected_sprites: Variant = null) -> void:
	var manager: Variant = adv.get_field("bustupMan") if adv != null else null
	var sprites: Variant = manager.get_field("spr") if manager is CsxVMReader.CsxInstance else null
	var viewport_applied := false
	for i in bustup_rects.size():
		var view: TextureRect = bustup_rects[i]
		var source: Variant = sprites[i] if sprites is Array and i < sprites.size() else null
		var needs_fallback := false
		if source is CsxHostClass.HostSprite and source.is_visible and source.texture != null:
			if projected_sprites is Dictionary:
				needs_fallback = not projected_sprites.has(source.get_instance_id())
			else:
				needs_fallback = not (story_window_compositor_active and _host_window_contains_sprite(source))
		if not needs_fallback:
			if view.visible:
				view.hide()
			if view.texture != null:
				view.texture = null
			continue
		if not viewport_applied:
			_sync_bustup_container_transform(adv.get_field("sprAdvBase"))
			viewport_applied = true
		var tex_w: int = source.texture.get_width()
		var tex_h: int = source.texture.get_height()
		var legacy_offset := Vector2.ZERO
		if source.rev_center == Vector2i.ZERO and NativeRenderGeometry.normalized_crossing(source.get_crossing_angle()) == 90.0:
			legacy_offset = Vector2(-float(tex_w) / 2.0, -float(tex_h))
		if not _apply_affine_sprite_control(view, source, legacy_offset):
			view.hide()
			view.texture = null
			continue
		view.show()
		if view.texture != source.texture:
			view.texture = source.texture
		view.size = Vector2(tex_w, tex_h)
		view.modulate.a = 1.0 - (float(source.transparency) / 256.0)


func _sync_bustup_container_transform(base_sprite: Variant) -> void:
	var layout := _native_canvas_layout()
	var placement := layout
	var scale := Vector2.ONE * layout.x.x
	var pivot := Vector2.ZERO
	var crossing := 90.0
	var rotation := 0.0
	bustup_container.modulate.a = 1.0
	if base_sprite is CsxHostClass.HostSprite:
		crossing = base_sprite.get_crossing_angle()
		pivot = Vector2(base_sprite.rev_center)
		scale *= base_sprite.magnification
		if NativeRenderGeometry.normalized_crossing(crossing) == 90.0:
			# Retain the pre-existing orthogonal detached-bustup placement.
			placement = layout * NativeRenderGeometry.sprite_transform(base_sprite.position,
				base_sprite.rev_center, base_sprite.magnification, rotation, crossing)
		else:
			rotation = base_sprite.rotation_degrees
			placement = layout * base_sprite.get_sprite_local_transform()
		bustup_container.modulate.a = 1.0 - clampf(float(base_sprite.transparency) / 256.0, 0.0, 1.0)
	bustup_container.visible = NativeAffineControl.apply(bustup_container, placement, rotation, scale, pivot, crossing)


func _host_window_contains_sprite(target: CsxHostClass.HostSprite) -> bool:
	if vm == null or vm.data_vars.size() <= 4:
		return false
	var window: Variant = vm.data_vars[4].get("value", null)
	if not window is CsxHostClass.HostWindow:
		return false
	for sprite: CsxHostClass.HostSprite in window.root_sprites:
		if _host_tree_contains_sprite(sprite, target):
			return true
	return false


func _host_tree_contains_sprite(sprite: CsxHostClass.HostSprite, target: CsxHostClass.HostSprite) -> bool:
	if sprite == target:
		return true
	for child: CsxHostClass.HostSprite in sprite.children:
		if _host_tree_contains_sprite(child, target):
			return true
	return false


func _sync_adv_temp_sprites(adv: CsxVMReader.CsxInstance, projected_sprites: Variant = null) -> void:
	if adv_temp_canvas == null:
		return
	adv_temp_layer.visible = not is_title_mode
	var temp_value: Variant = adv.get_field("sprTemp")
	if not (temp_value is Dictionary) or temp_value.is_empty():
		if not adv_temp_controls.is_empty() or not adv_temp_materials.is_empty():
			_release_adv_temp_renderer_refs()
		return
	var layout := _native_canvas_layout()
	adv_temp_canvas.scale = Vector2.ONE * layout.x.x
	adv_temp_canvas.position = layout.origin
	var seen: Dictionary = {}
	if temp_value is Dictionary:
		var sprites: Array[CsxHostClass.HostSprite] = []
		for value: Variant in temp_value.values():
			if value is CsxHostClass.HostSprite:
				sprites.append(value)
		sprites.sort_custom(func(a: CsxHostClass.HostSprite, b: CsxHostClass.HostSprite): return a.z_order < b.z_order)
		for sprite: CsxHostClass.HostSprite in sprites:
			var id := sprite.get_instance_id()
			seen[id] = true
			# HostWindow is the sole renderer when the original tree owns this
			# sprite. Keep this fallback only for sprites outside that tree.
			if not is_title_mode:
				var owned_by_host_window: bool = projected_sprites.has(id) if projected_sprites is Dictionary else _host_window_contains_sprite(sprite)
				if owned_by_host_window:
					_release_adv_temp_renderer_entry(id)
					continue
			var node: TextureRect = adv_temp_controls.get(id, null)
			if node == null or not is_instance_valid(node):
				node = TextureRect.new()
				node.name = "NativeTransitionSprite_%d" % id
				node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				node.stretch_mode = TextureRect.STRETCH_SCALE
				node.mouse_filter = Control.MOUSE_FILTER_IGNORE
				adv_temp_canvas.add_child(node)
				adv_temp_controls[id] = node
			if not _apply_affine_sprite_control(node, sprite):
				_release_adv_temp_renderer_entry(id)
				continue
			node.texture = sprite.texture
			node.visible = sprite.is_visible and sprite.texture != null
			var render_size := sprite.get_render_size()
			node.size = Vector2(render_size) if render_size.x > 0 and render_size.y > 0 else Vector2(sprite.size)
			node.modulate.a = 1.0 - clampf(float(sprite.transparency) / 256.0, 0.0, 1.0)
			node.z_index = clampi(sprite.z_order, RenderingServer.CANVAS_ITEM_Z_MIN, RenderingServer.CANVAS_ITEM_Z_MAX)
			var material: ShaderMaterial = adv_temp_materials.get(id, null)
			if material == null:
				material = ShaderMaterial.new()
				material.shader = tone_material.shader if tone_material != null else null
				adv_temp_materials[id] = material
			node.material = material
			if tone_material != null:
				for parameter: String in ["filter_mode", "intensity", "use_tone_lut", "tone_lut", "tone_flags"]:
					material.set_shader_parameter(parameter, tone_material.get_shader_parameter(parameter))
			var active_mask := sprite.alpha_texture != null and sprite.alpha_range > 0 and sprite.alpha_range < 256
			material.set_shader_parameter("alpha_mask_ready", active_mask)
			material.set_shader_parameter("alpha_mask_range", float(sprite.alpha_range))
			material.set_shader_parameter("alpha_mask_blend", float(sprite.blending))
			material.set_shader_parameter("alpha_mask_texture", sprite.alpha_texture if active_mask else null)
	for id: int in adv_temp_controls.keys():
		if not seen.has(id):
			_release_adv_temp_renderer_entry(id)


func _release_adv_temp_renderer_entry(instance_id: int) -> void:
	_release_adv_temp_renderer_node(adv_temp_controls.get(instance_id, null))
	_release_adv_temp_renderer_material(adv_temp_materials.get(instance_id, null))
	adv_temp_controls.erase(instance_id)
	adv_temp_materials.erase(instance_id)


func _release_adv_temp_renderer_node(node_value: Variant) -> void:
	if not (node_value is TextureRect) or not is_instance_valid(node_value):
		return
	var node := node_value as TextureRect
	node.visible = false
	node.texture = null
	node.material = null
	var outer := NativeAffineControl.carrier(node)
	var parent := outer.get_parent()
	if parent != null:
		parent.remove_child(outer)
	if not outer.is_queued_for_deletion():
		outer.queue_free()


func _release_adv_temp_renderer_material(material_value: Variant) -> void:
	if not (material_value is ShaderMaterial) or not is_instance_valid(material_value):
		return
	var material := material_value as ShaderMaterial
	if material.shader == null:
		return
	_clear_shader_material_texture_refs(material)
	material.set_shader_parameter("sprite_tile_image", false)
	material.set_shader_parameter("sprite_repeat_scale", Vector2.ONE)
	material.set_shader_parameter("sprite_scroll_uv", Vector2.ZERO)


func _sync_adv_cg_sprite(sprite: Variant, projected_sprites: Variant = null) -> void:
	if adv_cg_layer == null or adv_cg_canvas == null or adv_cg_rect == null:
		return
	var native_sprite: CsxHostClass.HostSprite = sprite as CsxHostClass.HostSprite
	var visible_sprite := native_sprite != null and native_sprite.is_visible and native_sprite.texture != null
	var effect_type := str(native_sprite.fields.get("effect_type", "")) if native_sprite != null else ""
	var raster_width := maxi(0, int(native_sprite.fields.get("effect_shaking_width", 0))) if effect_type == "RasterScroll" else 0
	if (is_title_mode or not visible_sprite or _host_window_wrapper_renders_sprite(native_sprite, projected_sprites)
		or not _apply_affine_sprite_control(adv_cg_rect, native_sprite, Vector2(-raster_width, 0))):
		# HostWindow is authoritative; never update an inactive fallback.
		if adv_cg_layer.visible or adv_cg_rect.texture != null or adv_cg_rect.material != null or adv_cg_material != null:
			adv_cg_layer.hide()
			_release_adv_cg_renderer_refs()
		return
	var layout := _native_canvas_layout()
	adv_cg_canvas.scale = Vector2.ONE * layout.x.x
	adv_cg_canvas.position = layout.origin
	var render_size: Vector2i = native_sprite.get_render_size()
	adv_cg_rect.size = Vector2(render_size) if render_size.x > 0 and render_size.y > 0 else Vector2(native_sprite.size)
	adv_cg_rect.modulate.a = 1.0 - clampf(float(native_sprite.transparency) / 256.0, 0.0, 1.0)
	adv_cg_layer.visible = true
	adv_cg_rect.texture = native_sprite.texture
	var active_mask: bool = native_sprite.alpha_texture != null and native_sprite.alpha_range > 0 and native_sprite.alpha_range < 256
	var effect_mode := int(NATIVE_SPRITE_EFFECTS.get(effect_type, 0))
	if effect_mode > 1:
		# Use the same offset in the same coordinate space as HostWindow.
		if raster_width > 0:
			adv_cg_rect.size.x += raster_width * 2
		if adv_cg_material != null and adv_cg_material.shader == NATIVE_TONE_SHADER:
			_clear_shader_material_texture_refs(adv_cg_material)
		adv_cg_material = _sync_native_sprite_effect(adv_cg_rect, native_sprite, effect_mode,
			active_mask, _has_cg_tone())
	else:
		_clear_host_native_effect_material_cache(adv_cg_rect)
		if adv_cg_material == null or adv_cg_material.shader != NATIVE_TONE_SHADER:
			adv_cg_material = ShaderMaterial.new()
			adv_cg_material.shader = NATIVE_TONE_SHADER
		_sync_tone_parameters(adv_cg_material, _has_cg_tone())
		_sync_cg_tone_sampling(adv_cg_material, native_sprite, active_mask)
		adv_cg_rect.material = adv_cg_material


func _sync_cg_tone_sampling(material: ShaderMaterial, sprite: CsxHostClass.HostSprite, leaf_mask: bool) -> void:
	var tile_image := str(sprite.fields.get("effect_type", "")) == "TileImage"
	var source_size := Vector2(sprite.texture.get_size())
	var valid_tile := tile_image and source_size.x > 0.0 and source_size.y > 0.0
	var tile_scroll: Vector2i = sprite.fields.get("effect_scroll", Vector2i.ZERO)
	material.set_shader_parameter("sprite_tile_image", valid_tile)
	material.set_shader_parameter("sprite_repeat_scale", Vector2(sprite.get_render_size()) / source_size if valid_tile else Vector2.ONE)
	material.set_shader_parameter("sprite_scroll_uv", Vector2(tile_scroll) / source_size if valid_tile else Vector2.ZERO)
	material.set_shader_parameter("alpha_mask_ready", leaf_mask)
	material.set_shader_parameter("alpha_mask_range", float(sprite.alpha_range))
	material.set_shader_parameter("alpha_mask_blend", float(sprite.blending))
	material.set_shader_parameter("alpha_mask_texture", sprite.alpha_texture if leaf_mask else null)


func _release_adv_cg_renderer_refs() -> void:
	if adv_cg_rect != null and is_instance_valid(adv_cg_rect):
		adv_cg_rect.texture = null
		adv_cg_rect.material = null
		_clear_host_native_effect_material_cache(adv_cg_rect)
	if adv_cg_material != null:
		_clear_shader_material_texture_refs(adv_cg_material)
		adv_cg_material = null


func _release_adv_temp_renderer_refs() -> void:
	var renderer_nodes: Dictionary = {}
	for node_variant: Variant in adv_temp_controls.values():
		if node_variant is TextureRect and is_instance_valid(node_variant):
			var node := node_variant as TextureRect
			renderer_nodes[node.get_instance_id()] = node
	if adv_temp_canvas != null and is_instance_valid(adv_temp_canvas):
		for child: Node in adv_temp_canvas.get_children():
			if child is TextureRect:
				renderer_nodes[child.get_instance_id()] = child
	for node_variant: Variant in renderer_nodes.values():
		_release_adv_temp_renderer_node(node_variant)
	for material_variant: Variant in adv_temp_materials.values():
		_release_adv_temp_renderer_material(material_variant)
	adv_temp_controls.clear()
	adv_temp_materials.clear()


func _on_movie_requested(movie_file: String, play_mode: int = 0, rewind_frame: int = -1, end_frame: int = -1, repeat: bool = false, movie_instance_id: int = -1) -> void:
	if host != null:
		host.movie_play_result = false
	print("[AdvPlayer] Movie playback requested: %s" % movie_file)
	var candidates := _movie_candidate_paths(movie_file)
	if not mei_movie_open_path.is_empty() and candidates.has(mei_movie_open_path):
		candidates.erase(mei_movie_open_path)
		candidates.push_front(mei_movie_open_path)
	for mei_path: String in candidates:
		if FileAccess.file_exists(mei_path) and _start_native_mei_movie(mei_path, play_mode, rewind_frame, end_frame, repeat, movie_instance_id):
			return
	push_warning("MEI playback could not start: %s" % movie_file)
	if host != null and not mei_movie_active:
		host.is_movie_playing = false


func _on_movie_open_requested(movie_file: String) -> void:
	if host != null:
		host.movie_opened = false
	push_warning("MEI OpenMovie requires the cooperative native decoder: %s" % movie_file)


func _movie_candidate_paths(movie_file: String) -> Array[String]:
	var base_name := movie_file.get_file().get_basename()
	return [GameResourcePath.child(game_dir, movie_file), GameResourcePath.child(game_dir, base_name + ".mei"),
		GameResourcePath.child(game_dir, "movie/" + base_name + ".mei")]


func _native_mei_can_open_path(path: String) -> bool:
	# A mounted resource pack can shadow an ordinary file of the same
	# project-relative name. Only FileAccess knows project resource priority.
	if path.begins_with("res://"):
		return false
	var ordinary := ProjectSettings.globalize_path(path)
	if not ordinary.is_absolute_path() or ordinary.contains("://"):
		return false
	# DirAccess witnesses an ordinary absolute/user storage file whose
	# path is not delegated to the project's virtual resource filesystem.
	var directory := DirAccess.open(ordinary.get_base_dir())
	return directory != null and directory.file_exists(ordinary.get_file())


func _has_mei_pcm_transport_abi(codec: Object) -> bool:
	# Capability, not OS name, controls availability of the sole MEI path.
	if codec == null:
		return false
	if not ClassDB.class_exists("YzkMeiPcmReader") or not ClassDB.class_has_method("YzkMeiPcmReader", &"pack_pcm16_stereo"):
		return false
	for method in [&"get_mei_pcm_transport_version", &"create_prepared_pcm_reader", &"queue_mei_open",
			&"queue_mei_open_bytes", &"poll_mei_open", &"queue_mei_background",
			&"poll_mei_background", &"cancel_mei_background"]:
		if not codec.has_method(method):
			return false
	return int(codec.call("get_mei_pcm_transport_version")) == 1


func _reset_mei_open_deadlines() -> void:
	_mei_open_busy_since = -1
	_mei_open_prime_deadline = -1


func _mei_open_busy_expired(now: int, deadline_length: int) -> bool:
	if _mei_open_busy_since < 0:
		_mei_open_busy_since = now
	return now - _mei_open_busy_since >= deadline_length


func _begin_background_movie_open(ticket: CsxHostClass.MovieOpenTicket) -> bool:
	if runtime_shutdown or not mei_movie_background_decode_enabled or not ClassDB.class_exists("YzkCodec"):
		return false
	if _mei_open_ticket != null:
		if _mei_open_ticket.cancelled:
			_cancel_background_movie_open()
		elif _mei_open_ticket.consumed:
			_reset_background_movie_open()
		else:
			return false
	var readable_candidates: Array[String] = []
	for candidate in _movie_candidate_paths(ticket.filename):
		if candidate.contains("://") and not candidate.begins_with("res://") and not candidate.begins_with("user://"):
			# The platform owns URI reconciliation, not the native filesystem.
			return false
		if FileAccess.file_exists(candidate):
			readable_candidates.append(candidate)
			break # Resolve names once; never substitute after a decode failure.
	var codec: Object = ClassDB.instantiate("YzkCodec")
	if codec == null or not codec.has_method("queue_mei_open"):
		return false
	if not mei_movie_open_path.is_empty():
		_close_native_mei_movie()
	_mei_open_ticket = ticket
	_mei_open_codec = codec
	_mei_open_paths = readable_candidates
	_reset_mei_open_deadlines()
	if not _has_mei_pcm_transport_abi(codec):
		push_warning("MEI streaming PCM requires the matching native transport ABI.")
		_mei_open_paths.clear()
	return true


func _reset_background_movie_open() -> void:
	_mei_open_ticket = null
	_mei_open_codec = null
	_mei_open_paths.clear()
	_mei_open_packed_read = null
	_mei_open_packed_bytes = PackedByteArray()
	_mei_open_generation = 0
	_mei_open_audio_decoded = {}
	_mei_open_stream = null
	_reset_mei_open_deadlines()


func _reap_packed_mei_reads(wait: bool = false) -> void:
	if _mei_retiring_packed_read != null and (wait or _mei_retiring_packed_read.ready()):
		_mei_retiring_packed_read.finish()
		_mei_retiring_packed_read = null


func _cancel_background_movie_open() -> void:
	if _mei_open_ticket == null:
		return
	_mei_open_ticket.cancelled = true
	if _mei_open_packed_read != null:
		_mei_retiring_packed_read = _mei_open_packed_read
	_retire_mei_stream(_mei_open_stream)
	if host != null and host.movie_open_pending_owner == _mei_open_ticket.owner_id:
		host.movie_open_pending_owner = -1
	if _mei_open_codec != null and mei_movie_codec == _mei_open_codec:
		_close_native_mei_movie()
	elif _mei_open_codec != null:
		_mei_open_codec.call("cancel_mei_background", false)
		if not _mei_open_codec.call("mei_background_idle"):
			_mei_retiring_codec = _mei_open_codec
	_reset_background_movie_open()


func _advance_background_movie_open() -> void:
	if _mei_open_ticket == null:
		return
	if _mei_open_ticket.consumed:
		_reset_background_movie_open()
		return
	if _mei_open_ticket.cancelled or host == null or host.movie_open_pending_owner != _mei_open_ticket.owner_id:
		_cancel_background_movie_open()
		return
	if _mei_open_ticket.resolved or _mei_retiring_codec != null or _mei_retiring_stream != null or _mei_retiring_transport_pcm != null or _mei_retiring_packed_read != null or _application_lifecycle.is_suspended():
		return
	if _mei_open_paths.is_empty():
		_mei_open_ticket.resolved = true
		return
	var path: String = _mei_open_paths.front()
	if _mei_open_stream != null:
		_mei_open_stream.tick()
		if _mei_open_stream.phase == MeiPcmController.Phase.FAILED:
			_fail_streaming_mei_open(path, _mei_open_stream.fault)
		elif _mei_open_stream.can_commit_prepared():
			var decoded := _mei_open_audio_decoded
			var audio := _mei_open_stream
			_mei_open_stream = null
			_mei_open_audio_decoded = {}
			if not _install_mei_movie(path, _mei_open_codec, PackedByteArray(), decoded):
				_retire_mei_stream(audio)
				_fail_background_movie_open(path, "invalid initial frame")
				return
			_mei_stream_audio = audio
			_mei_stream_source = true
			_mei_stream_extra_bytes += audio.decoder_reserved_bytes + audio.sink.accounted_ring_bytes()
			_mei_open_ticket.succeeded = true
			_mei_open_ticket.resolved = true
		elif _mei_open_prime_deadline >= 0 and _foreground_usec() >= _mei_open_prime_deadline:
			_fail_streaming_mei_open(path, "bounded PCM prime expired")
		return
	if not _mei_open_audio_decoded.is_empty():
		_try_prepare_background_movie_pcm()
		return
	if _mei_open_generation <= 0:
		if not _native_mei_can_open_path(path):
			if _mei_open_packed_bytes.is_empty():
				if _mei_open_packed_read == null:
					_mei_open_packed_read = PackedMeiInput.new()
					if not _mei_open_packed_read.begin(path):
						_mei_open_packed_read = null
						_fail_background_movie_open(path, "cannot schedule packed MEI FileAccess read")
					return
				if not _mei_open_packed_read.ready():
					return
				var pulled := _mei_open_packed_read.finish()
				_mei_open_packed_read = null
				if not pulled.get("ok", false):
					_fail_background_movie_open(path, str(pulled.get("error", "packed MEI FileAccess failed")))
					return
				_mei_open_packed_bytes = pulled.get("data", PackedByteArray())
			_mei_open_generation = int(_mei_open_codec.call("queue_mei_open_bytes", _mei_open_packed_bytes))
		else:
			var ordinary := ProjectSettings.globalize_path(path)
			_mei_open_generation = int(_mei_open_codec.call("queue_mei_open", ordinary, false))
		if _mei_open_generation < 0:
			_fail_background_movie_open(path, "could not schedule decoder")
		elif _mei_open_generation == 0:
			if _mei_open_busy_expired(_foreground_usec(), MEI_STREAM_ADMISSION_TIMEOUT_USEC):
				_fail_background_movie_open(path, "media admission remained busy")
		else:
			_mei_open_packed_bytes = PackedByteArray()
			_mei_open_busy_since = -1
		return
	var result: Dictionary = _mei_open_codec.call("poll_mei_open", _mei_open_generation)
	var status := int(result.get("status", MeiGroupDecoder.ERROR))
	if status == MeiGroupDecoder.PENDING:
		return
	_mei_open_generation = 0
	if status != MeiGroupDecoder.READY:
		_fail_background_movie_open(path, str(result.get("error", "invalid initial frame")))
		return
	var decoded: Dictionary = result["decoded"]
	if not decoded.get("audio_data", PackedByteArray()).is_empty():
		_fail_background_movie_open(path, "native transport unexpectedly returned a complete audio payload")
		return
	if not bool(decoded.get("has_audio", true)):
		_commit_background_movie_open(path, decoded)
	elif not bool(decoded.get("supports_streaming_pcm", true)):
		_fail_background_movie_open(path, "native PCM streaming does not cover this audio format")
	else:
		_mei_open_audio_decoded = decoded
		_try_prepare_background_movie_pcm()


func _try_prepare_background_movie_pcm() -> void:
	var prepared: Dictionary = _mei_open_codec.call("create_prepared_pcm_reader")
	if prepared.get("busy", false):
		if _mei_open_busy_expired(_foreground_usec(), MEI_STREAM_ADMISSION_TIMEOUT_USEC):
			_fail_streaming_mei_open(str(_mei_open_paths.front()), "bounded PCM admission expired")
		return
	_mei_open_busy_since = -1
	_mei_open_stream = MeiPcmController.new()
	_mei_open_stream.autoplay_when_ready = false
	if not _mei_open_stream.open_prepared(mei_audio_player, prepared):
		_fail_streaming_mei_open(str(_mei_open_paths.front()), "could not create the native PCM reader")
		return
	_mei_stream_extra_bytes = -int(prepared["shared_encoded_bytes"])
	_mei_open_prime_deadline = _foreground_usec() + MEI_STREAM_PRIME_TIMEOUT_USEC


func _reap_mei_stream() -> void:
	if _mei_retiring_transport_pcm != null:
		_mei_retiring_transport_pcm.tick(false)
		if not _mei_retiring_transport_pcm.retirement_pending():
			_mei_retiring_transport_pcm = null
	if _mei_retiring_stream == null:
		return
	_mei_retiring_stream.tick(false)
	if not _mei_retiring_stream.retirement_pending():
		_mei_retiring_stream = null


func _finish_retiring_mei_stream() -> void:
	if _mei_retiring_transport_pcm != null:
		_mei_retiring_transport_pcm.finish_retirement()
		_mei_retiring_transport_pcm = null
	if _mei_retiring_stream != null:
		_mei_retiring_stream.finish_retirement()
		_mei_retiring_stream = null


func _retire_mei_stream(audio: MeiPcmController) -> void:
	if audio == null:
		return
	audio.close()
	if audio.retirement_pending():
		_mei_retiring_stream = audio


func _fail_streaming_mei_open(path: String, reason: String) -> void:
	_retire_mei_stream(_mei_open_stream)
	_mei_open_stream = null
	_mei_open_audio_decoded = {}
	_mei_stream_extra_bytes = 0
	_fail_background_movie_open(path, reason)


func _commit_background_movie_open(path: String, decoded: Dictionary) -> void:
	if _install_mei_movie(path, _mei_open_codec, PackedByteArray(), decoded):
		_mei_open_ticket.succeeded = true
		_mei_open_ticket.resolved = true
		return
	_fail_background_movie_open(path, "invalid initial frame")


func _fail_background_movie_open(path: String, reason: String) -> void:
	mei_movie_last_decode_error = "MEI open failed for %s: %s" % [path, reason]
	push_warning(mei_movie_last_decode_error)
	_mei_open_paths.clear()
	_mei_open_packed_bytes = PackedByteArray()
	_reset_mei_open_deadlines()
	if _mei_open_ticket != null:
		_mei_open_ticket.resolved = true


func _install_mei_movie(path: String, codec: Object, bytes: PackedByteArray, decoded: Dictionary) -> bool:
	if not _has_valid_mei_initial_frame(decoded):
		push_warning("MEI file has no decoded initial frame: %s" % path)
		return false
	var frames: Array = decoded.get("video_frame_info", [])
	var first_rgba: PackedByteArray = decoded.get("first_frame_rgba", PackedByteArray())
	var first_reference_rgba: PackedByteArray = decoded.get("first_frame_reference_rgba", first_rgba)
	var width := int(decoded.get("width", 0))
	var height := int(decoded.get("height", 0))
	if str(frames[0].get("picture_type", "")) != "I":
		push_warning("MEI playback currently requires an I-frame at the start")
		return false
	mei_movie_open_path = path
	mei_movie_decoded = decoded
	mei_movie_codec = codec
	mei_movie_bytes = bytes
	mei_movie_frames = frames
	mei_movie_width = width
	mei_movie_height = height
	mei_movie_first_rgba = first_rgba
	mei_movie_first_reference_rgba = first_reference_rgba
	mei_movie_anchor_rgba = first_reference_rgba
	_mei_anchor_reservation = decoded.get("media_reservation")
	mei_movie_anchor_index = 0
	mei_movie_queue.clear()
	_mei_group_job = null
	_mei_loop_seek_job = null
	var frame_count := int(decoded.get("frame_count", frames.size()))
	var duration_ms := int(decoded.get("duration_ms", 0))
	mei_movie_frame_duration = float(duration_ms) / 1000.0 / maxf(1.0, float(frame_count)) if duration_ms > 0 else 1.0 / 30.0
	mei_movie_frame_duration = clampf(mei_movie_frame_duration, 1.0 / 120.0, 1.0)
	mei_movie_audio_clock_frame = 0
	mei_audio_player.stop()
	mei_audio_player.stream = null
	if host != null:
		host.movie_total_frames = frame_count
		host.movie_stored_frame_count = frames.size()
		host.movie_total_time_ms = duration_ms
		host.movie_current_frame = 0
	_show_reserved_mei_frame(first_rgba, mei_movie_width, mei_movie_height, 0, _mei_anchor_reservation)
	mei_video_rect.visible = false
	mei_video_backdrop.visible = false
	return true


func _has_valid_mei_initial_frame(decoded: Dictionary) -> bool:
	if not bool(decoded.get("first_frame_decoded", false)):
		return false
	var frames: Variant = decoded.get("video_frame_info", [])
	var first_rgba: Variant = decoded.get("first_frame_rgba", PackedByteArray())
	var reference_rgba: Variant = decoded.get("first_frame_reference_rgba", first_rgba)
	var width := int(decoded.get("width", 0))
	var height := int(decoded.get("height", 0))
	return (
		frames is Array
		and not frames.is_empty()
		and str(frames[0].get("picture_type", "")) == "I"
		and width > 0
		and height > 0
		and first_rgba is PackedByteArray
		and reference_rgba is PackedByteArray
		and first_rgba.size() == width * height * 4
		and reference_rgba.size() == width * height * 4
	)


func _cleanup_abandoned_movie_owner() -> void:
	if host == null or host.movie_owner_instance_id == -1 or host.movie_owner_ref == null:
		return
	if host.movie_owner_ref.get_ref() != null:
		return
	# HostMovieSprite is RefCounted and the engine owns the decoder. A script
	# may drop its last Sprite reference without calling CloseMovie, so release
	# the engine-side stream when the weak owner expires.
	host.movie_resource_request_instance_id = host.movie_owner_instance_id
	host.emit_signal("movie_stop_requested")
	host.emit_signal("movie_close_requested")
	host.is_movie_playing = false
	host.movie_opened = false
	host.active_movie_instance_id = -1
	host.movie_owner_instance_id = -1
	host.movie_owner_ref = null
	host.movie_current_frame = -1
	host.movie_decoder_cursor = -1
	host.movie_total_frames = 0
	host.movie_stored_frame_count = 0
	host.movie_total_time_ms = 0


func _start_native_mei_movie(path: String, play_mode: int = 0, rewind_frame: int = -1, end_frame: int = -1, repeat_portion: bool = false, movie_instance_id: int = -1) -> bool:
	if host != null and movie_instance_id != -1 and host.movie_owner_instance_id != -1 and host.movie_owner_instance_id != movie_instance_id:
		return false
	if mei_movie_open_path != path or mei_movie_codec == null or _mei_stream_source:
		return false
	var decoded: Dictionary = mei_movie_decoded
	var frame_count := int(decoded.get("frame_count", mei_movie_frames.size()))
	var duration_ms := int(decoded.get("duration_ms", 0))
	var actual_frame_count := mei_movie_frames.size()
	var loop_start := 0 if rewind_frame < 0 else rewind_frame
	# The SDK can declare a terminal frame beyond the stored image records.
	# That declared end is valid and maps to the decoder's natural EOF boundary.
	var requested_loop_end := frame_count if end_frame < 0 else end_frame
	var loop_end := mini(requested_loop_end, actual_frame_count)
	if loop_start < 0 or loop_start >= actual_frame_count or requested_loop_end > frame_count or loop_end <= loop_start:
		push_warning("MovieSprite rewinding portion [%d,%d) is outside the opened movie" % [loop_start, loop_end])
		return false
	var resume_index := mei_movie_displayed_index
	if resume_index < 0 and host != null:
		resume_index = host.movie_current_frame
	resume_index = clampi(resume_index, 0, maxi(0, mei_movie_frames.size() - 1))
	mei_movie_active = false
	_cancel_authored_movie_seek()
	_cancel_mei_background()
	mei_movie_queue.clear()
	_mei_group_job = null
	_mei_loop_seek_job = null
	mei_movie_elapsed = 0.0
	mei_movie_play_flags = play_mode
	mei_movie_instance_id = movie_instance_id
	mei_movie_loop_start_frame = loop_start
	mei_movie_loop_end_frame = loop_end
	mei_movie_repeat_portion = repeat_portion
	mei_movie_loop = ((play_mode & MEI_PLAY_FLAG_LOOP) != 0) or repeat_portion
	mei_movie_no_skip_frame = (play_mode & MEI_PLAY_FLAG_NO_SKIP_FRAME) != 0
	mei_movie_decode_flags = play_mode & (MEI_PLAY_FLAG_NO_LOOP_FILTER | MEI_PLAY_FLAG_USE_LOOP_FILTER)
	var first_frame_flags := int(mei_movie_frames[0].get("operation_flags", 0)) if not mei_movie_frames.is_empty() else 0
	var first_frame_filter_flags := first_frame_flags & MEI_FRAME_LOOP_FILTER_MASK
	var suppress_first_frame_filter := (mei_movie_decode_flags & MEI_PLAY_FLAG_NO_LOOP_FILTER) != 0
	var force_first_frame_filter := (mei_movie_decode_flags & MEI_PLAY_FLAG_USE_LOOP_FILTER) != 0
	var cached_first_frame_matches_play_mode := (
		resume_index == 0
		and (
			(suppress_first_frame_filter and first_frame_filter_flags == 0)
			or (not suppress_first_frame_filter and (not force_first_frame_filter or (first_frame_filter_flags & 0x04) != 0))
		)
	)
	if cached_first_frame_matches_play_mode:
		mei_movie_anchor_index = 0
		mei_movie_anchor_rgba = mei_movie_first_reference_rgba
		_mei_anchor_reservation = mei_movie_decoded.get("media_reservation")
		_show_reserved_mei_frame(mei_movie_first_rgba, mei_movie_width, mei_movie_height, 0, _mei_anchor_reservation)
	else:
		if not _on_movie_seek_requested(resume_index, -1) or mei_movie_displayed_index != resume_index:
			push_error("MEI could not restore frame %d before playback" % resume_index)
			return false
	mei_movie_active = true
	mei_video_backdrop.visible = true
	mei_video_rect.visible = true
	mei_video_backdrop.move_to_front()
	mei_video_rect.move_to_front()
	mei_movie_audio_clock_frame = resume_index
	_queue_mei_background()
	if host != null:
		if movie_instance_id != -1:
			host.active_movie_instance_id = movie_instance_id
			host.movie_owner_instance_id = movie_instance_id
		host.is_movie_playing = true
		host.movie_play_result = true
		host.movie_opened = true
		host.movie_total_frames = frame_count
		host.movie_stored_frame_count = actual_frame_count
		host.movie_total_time_ms = duration_ms
		host.movie_current_frame = resume_index
	print("[AdvPlayer] Native MEI playback started: %s at frame %d/%d (%.3f ms/frame)" % [path, resume_index, frame_count, mei_movie_frame_duration * 1000.0])
	return true


func _on_movie_loop_portion_requested(rewind_frame: int, end_frame: int, repeat_portion: bool, movie_instance_id: int) -> void:
	if not mei_movie_active or movie_instance_id != mei_movie_instance_id or mei_movie_frames.is_empty():
		return
	var loop_start := 0 if rewind_frame < 0 else rewind_frame
	var declared_count := int(mei_movie_decoded.get("frame_count", mei_movie_frames.size()))
	var requested_loop_end := declared_count if end_frame < 0 else end_frame
	var loop_end := mini(requested_loop_end, mei_movie_frames.size())
	if (
		loop_start < 0
		or loop_start >= mei_movie_frames.size()
		or requested_loop_end > declared_count
		or loop_end <= loop_start
	):
		push_warning("MovieSprite rewinding portion [%d,%d) is outside the opened movie" % [loop_start, loop_end])
		return
	if _mei_stream_source:
		return # Authored streaming range mutations use the scoped ticket.
	mei_movie_loop_start_frame = loop_start
	mei_movie_loop_end_frame = loop_end
	mei_movie_repeat_portion = repeat_portion
	# SetRewindingPortion is a live SetLoop call; its explicit repeat argument
	# overrides the playback flag for this active resource.
	mei_movie_loop = repeat_portion


func _mei_frame_position_seconds(frame_index: int) -> float:
	var frame_count := int(mei_movie_decoded.get("frame_count", mei_movie_frames.size()))
	var duration_ms := int(mei_movie_decoded.get("duration_ms", 0))
	if frame_count <= 0 or duration_ms <= 0:
		return maxf(0.0, mei_movie_frame_duration * float(frame_index))
	# Entis SGLMovieFilePlayer::FrameIndexToTime uses integer frameCount/time scaling.
	var position_ms := floori(float(frame_index) * float(duration_ms) / float(frame_count))
	return float(position_ms) / 1000.0


func _bind_mei_pcm_clock() -> bool:
	var sink := _mei_stream_audio.sink
	_mei_short_loop_observed = 0
	return sink._playback != null and _mei_stream_clock.bind(sink._playback.get_instance_id(),
		_mei_stream_audio.rate, sink.first_sample, sink.end_exclusive)


func _observe_mei_pcm(flow: MeiPresentedSampleClock.Flow) -> bool:
	if _mei_stream_audio == null or _mei_stream_audio.sink._playback == null:
		return false
	if _mei_stream_clock.is_source_eof and flow == MeiPresentedSampleClock.Flow.PAUSED:
		return true
	var sink := _mei_stream_audio.sink
	return _mei_stream_clock.observe(sink._playback.get_instance_id(), sink.transport_consumed, flow, sink.loop_first_sample)


func _mei_audio_target_frame() -> int:
	var declared := int(mei_movie_decoded.get("frame_count", 0))
	var duration := int(mei_movie_decoded.get("duration_ms", 0))
	var by_sample := _mei_stream_clock.picture_index(declared, duration)
	if by_sample < 0:
		return mei_movie_audio_clock_frame
	var max_visible := mini(mei_movie_frames.size(), mei_movie_loop_end_frame) - 1
	mei_movie_audio_clock_frame = maxi(mei_movie_audio_clock_frame, clampi(by_sample, 0, maxi(0, max_visible)))
	return mei_movie_audio_clock_frame


func _has_mei_audio_clock() -> bool:
	return mei_movie_audio_clock_enabled and _mei_stream_audio != null and _mei_stream_audio.phase == MeiPcmController.Phase.PLAYING


func _process_mei_movie(delta: float) -> void:
	if _application_lifecycle.is_suspended() or not mei_movie_active or _mei_authored_seek_ticket != null \
			or _mei_retiring_stream != null or _mei_pcm_transport != null:
		return
	if _mei_stream_audio != null:
		_mei_stream_audio.tick()
		var pcm_phase := _mei_stream_audio.phase
		var flow := MeiPresentedSampleClock.Flow.PAUSED
		match pcm_phase:
			MeiPcmController.Phase.PLAYING: flow = MeiPresentedSampleClock.Flow.RUNNING
			MeiPcmController.Phase.ENDED: flow = MeiPresentedSampleClock.Flow.SOURCE_EOF
			MeiPcmController.Phase.STARVED: flow = MeiPresentedSampleClock.Flow.STARVED
		if pcm_phase != MeiPcmController.Phase.FAILED and not _observe_mei_pcm(flow):
			mei_movie_last_decode_error = "MEI PCM clock rejected the committed source interval."
			push_warning(mei_movie_last_decode_error)
			_stop_mei_movie()
			return
		match pcm_phase:
			MeiPcmController.Phase.BUFFERING, MeiPcmController.Phase.STARVED:
				var sink := _mei_stream_audio.sink
				if mei_movie_loop and sink.loop_first_sample >= 0 and sink.consumed_until == sink.end_exclusive \
						and sink.transport_consumed == sink.transport_submitted \
						and (_mei_pcm_loop_splice == null or not _mei_pcm_loop_splice.uploaded):
					_cancel_mei_pcm_loop_splice()
					mei_pcm_loop_buffered_restarts += 1
					_begin_pcm_loop_rewind()
					return
				if not _mei_stream_audio.can_commit_prepared() or not _mei_stream_audio.commit_prepared():
					return
			MeiPcmController.Phase.FAILED:
				mei_movie_last_decode_error = "Streaming PCM failed: %s" % _mei_stream_audio.fault
				push_warning("MEI playback halted: %s" % mei_movie_last_decode_error)
				_stop_mei_movie()
				return
		if _mei_stream_audio.sink._short_loop_period > 0:
			if not mei_movie_loop or mei_movie_loop_end_frame != mei_movie_loop_start_frame + 1 or mei_movie_displayed_index != mei_movie_loop_start_frame:
				mei_movie_last_decode_error = "Cached PCM window lost its single authored picture"
				push_warning(mei_movie_last_decode_error)
				_stop_mei_movie()
				return
			# The immutable picture selected by the scoped transaction
			# is the exact frame for every audible period. Replacing it
			# with an identical texture or decoding beyond END would
			# make visible replay dependent on mixer quantum size.
			var audible := _mei_stream_clock.loop_index
			mei_pcm_short_loop_audible_periods += maxi(0, audible - _mei_short_loop_observed)
			_mei_short_loop_observed = audible
			if _mei_stream_audio.decoder_reserved_bytes == 0:
				_mei_stream_extra_bytes = _mei_stream_audio.sink.accounted_ring_bytes()
			return
		if _publish_mei_pcm_loop_if_audible():
			return
	if _mei_loop_seek_job != null or _mei_background_rewind >= 0:
		_advance_mei_rewind(_new_mei_tick_budget())
		return
	var due_frames := 0
	var audio_clock_active := _has_mei_audio_clock()
	if _mei_stream_clock.is_source_eof and mei_movie_audio_clock_enabled:
		var last_legal := mini(mei_movie_frames.size(), mei_movie_loop_end_frame) - 1
		# Only a genuine video tail beyond source EOF uses elapsed picture
		# time. Do not use that time to mint new consumed PCM samples.
		if _mei_audio_target_frame() >= last_legal:
			if mei_movie_displayed_index >= last_legal:
				if mei_movie_loop:
					_advance_mei_rewind(_new_mei_tick_budget())
				else:
					if host != null:
						host.movie_decoder_cursor = maxi(0, host.movie_total_frames - 1) if mei_movie_loop_end_frame >= mei_movie_frames.size() else mei_movie_displayed_index
					_finish_mei_movie()
				return
			audio_clock_active = true
	if audio_clock_active:
		var audio_target_frame := _mei_audio_target_frame()
		due_frames = maxi(0, audio_target_frame - mei_movie_displayed_index)
	else:
		mei_movie_elapsed += maxf(0.0, delta)
		# Repeated subtraction across ticks may leave exact debt a few ulps
		# short of a whole frame. Do not postpone that frame another tick.
		due_frames = maxi(0, floori(mei_movie_elapsed / mei_movie_frame_duration + 1.0e-9))
	# Keep overdue delta ticks until their frames are consumed. An audio target
	# instead remains outstanding relative to the last presented frame.
	var advance_limit := 1 if mei_movie_no_skip_frame else MEI_MAX_ADVANCES_PER_TICK
	due_frames = mini(due_frames, advance_limit)
	if due_frames <= 0:
		return
	var budget := _new_mei_tick_budget()
	var frame_to_display: Dictionary = {}
	for _step: int in range(due_frames):
		if mei_movie_queue.is_empty():
			var group_status := _prepare_next_mei_group(budget)
			if group_status == MeiGroupDecoder.PENDING:
				break
			if group_status == MEI_GROUP_DECODE_ERROR:
				if not mei_movie_last_decode_error.is_empty():
					push_error("MEI playback halted: %s" % mei_movie_last_decode_error)
				_stop_mei_movie()
				return
			if group_status == MEI_GROUP_END_OF_STREAM:
				if mei_movie_loop:
					_advance_mei_rewind(budget)
					return
				if not frame_to_display.is_empty():
					mei_movie_displayed_index = int(frame_to_display["index"])
					if host != null:
						host.movie_current_frame = mei_movie_displayed_index
				if host != null:
					# The native EOF cursor is the declared terminal position;
					# it need not have a physically stored RGBA picture.
					host.movie_decoder_cursor = maxi(0, host.movie_total_frames - 1)
				_finish_mei_movie()
				return
		if mei_movie_queue.is_empty():
			return
		# Check after preparing a GOP: its first queued frame can already be the
		# exclusive loop/end boundary (including an I-frame at that position).
		if int(mei_movie_queue.front().get("index", -1)) >= mei_movie_loop_end_frame:
			if mei_movie_loop:
				_advance_mei_rewind(budget)
				return
			if not frame_to_display.is_empty():
				_show_reserved_mei_frame(
					frame_to_display["rgba"],
					int(frame_to_display["width"]),
					int(frame_to_display["height"]),
					int(frame_to_display["index"]), frame_to_display.get("media_reservation")
				)
			_finish_mei_movie()
			return
		frame_to_display = mei_movie_queue.pop_front()
		if not audio_clock_active:
			mei_movie_elapsed = maxf(0.0, mei_movie_elapsed - mei_movie_frame_duration)
	if mei_movie_active and not frame_to_display.is_empty():
		_show_reserved_mei_frame(
			frame_to_display["rgba"],
			int(frame_to_display["width"]),
			int(frame_to_display["height"]),
			int(frame_to_display["index"]), frame_to_display.get("media_reservation")
		)


func _new_mei_tick_budget() -> MeiGroupDecoder.TickBudget:
	return MeiGroupDecoder.TickBudget.new(MEI_MAX_DECODES_PER_TICK, MEI_MAX_INDEX_STEPS_PER_TICK, MEI_SOFT_TICK_BUDGET_USEC)


func _on_movie_seek_requested(frame_index: int, authored_clock_cursor: int = -1) -> bool:
	if _mei_stream_source or not _mei_seek_owner_matches():
		return false
	_cancel_authored_movie_seek()
	if host != null:
		host.movie_seek_result = false
	var seek := _new_mei_seek(frame_index)
	if seek == null:
		return false
	# This explicit synchronous API may wait rather than admit work inheriting
	# PCM reservation freed by a reader that is only marked canceled.
	_finish_retiring_mei_stream()
	_cancel_mei_background(true)
	var status := seek.step(mei_movie_codec, mei_movie_bytes, mei_movie_frames, mei_movie_decode_flags)
	if status != MEI_GROUP_READY:
		push_error("MEI seek failed: %s" % seek.error)
		return false
	return _commit_mei_seek(seek, authored_clock_cursor)


func _mei_seek_owner_matches() -> bool:
	return host == null or host.movie_owner_instance_id == -1 or host.movie_resource_request_instance_id == host.movie_owner_instance_id


func _new_mei_seek(frame_index: int) -> MeiSeekDecoder:
	if mei_movie_open_path.is_empty() or mei_movie_codec == null or frame_index < 0 or mei_movie_frames.is_empty():
		return null
	# FileHdr.dwFrameCount may include the first index past the last image.
	var target_index := mini(frame_index, mei_movie_frames.size() - 1)
	return MeiSeekDecoder.new(target_index, mei_movie_width, mei_movie_height, MAX_MEI_GOP_BUFFER_BYTES)


func _advance_mei_rewind(budget: MeiGroupDecoder.TickBudget) -> void:
	if not mei_movie_loop:
		_finish_mei_movie()
		return
	if _mei_stream_source:
		if _mei_pcm_loop_splice != null and _mei_pcm_loop_splice.uploaded:
			return # Matching samples are queued in this same live device ring.
		_cancel_mei_pcm_loop_splice()
		mei_pcm_loop_buffered_restarts += 1
		_begin_pcm_loop_rewind()
		return
	if _mei_background_available() and _mei_loop_seek_job == null:
		if _advance_background_mei_rewind():
			return
	if _mei_loop_seek_job == null or _mei_loop_seek_job.target_index != mei_movie_loop_start_frame:
		mei_movie_queue.clear()
		_mei_group_job = null
		mei_movie_elapsed = 0.0
		if not _mei_seek_owner_matches():
			_stop_mei_movie()
			return
		if host != null:
			host.movie_seek_result = false
		_mei_loop_seek_job = _new_mei_seek(mei_movie_loop_start_frame)
		if _mei_loop_seek_job == null:
			_stop_mei_movie()
			return
	var status := _mei_loop_seek_job.step(mei_movie_codec, mei_movie_bytes, mei_movie_frames, mei_movie_decode_flags, budget)
	if status == MeiGroupDecoder.PENDING:
		# Don't let the old audio timeline play while the new image is pending.
		if mei_audio_player != null and mei_audio_player.playing:
			mei_audio_player.stop()
		return
	if status != MEI_GROUP_READY:
		push_error("MEI rewind failed: %s" % _mei_loop_seek_job.error)
		_stop_mei_movie()
		return
	if not _commit_mei_seek(_mei_loop_seek_job):
		_stop_mei_movie()


func _mei_pcm_sample_at_picture(index: int, count: int, rate: int, available: int) -> int:
	if index >= mei_movie_frames.size():
		# Stored-record EOF can be one before the metadata count.
		return available
	var duration := int(mei_movie_decoded.get("duration_ms", 0))
	if count <= 0 or duration <= 0:
		return clampi(int(float(index) * mei_movie_frame_duration * rate), 0, available)
	@warning_ignore("integer_division")
	var millis := maxi(0, index) * duration / count
	@warning_ignore("integer_division")
	return clampi(millis * rate / 1000, 0, available)


func _begin_authored_movie_transport(ticket: CsxHostClass.MovieTransportTicket) -> bool:
	if not _mei_stream_source:
		return false
	var play := ticket.kind == CsxHostClass.MovieTransportTicket.Kind.PLAY
	if not play and not mei_movie_active:
		return false # Author's initial range configuration has no transport to replace.
	if _mei_pcm_transport != null:
		if _mei_pcm_transport.control != null and not _mei_pcm_transport.control.cancelled:
			ticket.resolved = true
			return true
		_cancel_mei_pcm_transport(true)
	var count := int(mei_movie_decoded.get("frame_count", 0))
	var first := maxi(0, ticket.rewind)
	var last := mini(count if ticket.ending < 0 else ticket.ending, mei_movie_frames.size())
	if ticket.rewind < -1 or ticket.ending < -1 or ticket.ending > count or first >= last:
		ticket.resolved = true
		return true
	var job := MeiPcmTransport.new()
	job.kind = MeiPcmTransport.Kind.PLAY if play else MeiPcmTransport.Kind.RANGE
	job.control = ticket
	job.owner = ticket.owner_id
	job.old_scope = ticket.scope
	job.loop_first = first
	job.loop_last = last
	job.repeat = ticket.repeat
	job.playback_mode = ticket.mode
	job.cursor = maxi(0, mei_movie_displayed_index)
	job.flags = ticket.mode & (MEI_PLAY_FLAG_NO_LOOP_FILTER | MEI_PLAY_FLAG_USE_LOOP_FILTER) if play else mei_movie_decode_flags
	if not _begin_mei_pcm_transport(job):
		ticket.resolved = true
	return true


func _begin_pcm_authored_seek(ticket: CsxHostClass.MovieSeekTicket) -> bool:
	if _mei_pcm_transport != null:
		if _mei_pcm_transport.authored_seek != null and not _mei_pcm_transport.authored_seek.cancelled:
			ticket.resolved = true
			return true
		_cancel_mei_pcm_transport(true)
	var job := MeiPcmTransport.new()
	job.kind = MeiPcmTransport.Kind.SEEK
	job.authored_seek = ticket
	job.owner = ticket.owner_id
	job.old_scope = ticket.scope
	job.cursor = ticket.requested_frame
	job.loop_last = mei_movie_loop_end_frame if mei_movie_active else mei_movie_frames.size()
	job.flags = mei_movie_decode_flags
	host.movie_seek_result = false
	if not _begin_mei_pcm_transport(job):
		ticket.resolved = true
	return true


func _begin_pcm_loop_rewind() -> void:
	var job := MeiPcmTransport.new()
	job.kind = MeiPcmTransport.Kind.REWIND
	job.owner = mei_movie_instance_id
	job.old_scope = host.current_command_scope() if host != null else -1
	job.cursor = mei_movie_loop_start_frame
	job.loop_last = mei_movie_loop_end_frame
	job.flags = mei_movie_decode_flags
	if not _begin_mei_pcm_transport(job):
		push_error("MEI PCM rewind could not start")
		_stop_mei_movie()


func _begin_mei_pcm_transport(job: MeiPcmTransport) -> bool:
	if runtime_shutdown or host == null or host.movie_owner_instance_id != job.owner or not _mei_stream_source or mei_movie_codec == null or _mei_authored_seek_ticket != null or _mei_pcm_transport != null:
		return false
	var count := int(mei_movie_decoded.get("frame_count", 0))
	var samples := int(mei_movie_decoded.get("sample_count_per_channel", 0))
	var rate := int(mei_movie_decoded.get("sample_rate", 0))
	if count <= 0 or samples <= 0 or rate <= 0 or job.cursor < 0 or job.cursor >= count or job.loop_last <= 0:
		return false
	# A not-yet-written speculation may be dropped. If its exact samples
	# are already queued, preserve its state until this newer control
	# actually commits or aborts and restores the original playback.
	if _mei_pcm_loop_splice != null and not _mei_pcm_loop_splice.uploaded:
		_cancel_mei_pcm_loop_splice()
	job.decoder = mei_movie_codec
	job.path = mei_movie_open_path
	job.old_audio = _mei_stream_audio
	job.previous_rewind = _mei_background_rewind
	job.deadline = _foreground_usec() + MEI_PCM_TRANSPORT_TIMEOUT_USEC
	job.sample_end = _mei_pcm_sample_at_picture(job.loop_last, count, rate, samples)
	job.sample_first = mini(job.sample_end, _mei_pcm_sample_at_picture(job.cursor, count, rate, samples))
	if job.kind != MeiPcmTransport.Kind.RANGE:
		var initial_op := int(mei_movie_frames[0].get("operation_flags", 0)) & MEI_FRAME_LOOP_FILTER_MASK
		var suppress := (job.flags & MEI_PLAY_FLAG_NO_LOOP_FILTER) != 0
		var force := (job.flags & MEI_PLAY_FLAG_USE_LOOP_FILTER) != 0
		job.cached_picture = job.cursor == 0 and ((suppress and initial_op == 0) or (not suppress and (not force or (initial_op & 0x04) != 0)))
		if not job.cached_picture:
			job.seek = _new_mei_seek(job.cursor)
			if job.seek == null:
				return false
	_maybe_stage_one_picture_pcm_period(job, count, rate, samples)
	if job.short_period == null and job.kind == MeiPcmTransport.Kind.PLAY and not mei_movie_active and job.old_audio != null and job.old_audio.can_commit_prepared() and job.old_audio.sink.first_sample == job.sample_first and job.old_audio.sink.end_exclusive == job.sample_end:
		job.audio = job.old_audio # Reuse the unchanged, unplayed open prime.
	elif job.old_audio != null:
		job.old_audio.pause_application()
		if job.kind == MeiPcmTransport.Kind.RANGE:
			job.sample_first = mini(job.sample_end, job.old_audio.sink.consumed_until)
	_observe_mei_pcm(MeiPresentedSampleClock.Flow.PAUSED)
	_cancel_mei_background()
	_mei_pcm_transport = job
	return true


func _maybe_stage_one_picture_pcm_period(job: MeiPcmTransport, count: int, rate: int, total_samples: int) -> void:
	if job.kind == MeiPcmTransport.Kind.RANGE:
		return
	var play := job.kind == MeiPcmTransport.Kind.PLAY
	var loop_first := job.loop_first if play else mei_movie_loop_start_frame
	var looping := (job.repeat or (job.playback_mode & MEI_PLAY_FLAG_LOOP) != 0) if play else mei_movie_loop
	if not looping or job.cursor != loop_first or job.loop_last != loop_first + 1 or job.sample_first >= job.sample_end:
		return
	# Don't clamp an early PCM EOF into a purportedly gapless picture loop.
	# The original stored-record endpoint has the declared terminal time.
	var duration := int(mei_movie_decoded.get("duration_ms", 0))
	if duration <= 0:
		return
	@warning_ignore("integer_division")
	var millis := duration if job.loop_last >= mei_movie_frames.size() else job.loop_last * duration / count
	@warning_ignore("integer_division")
	var full_end := millis * rate / 1000
	if full_end > total_samples:
		return
	var period := MeiPcmController.ShortPeriod.new()
	var channels := int(mei_movie_decoded.get("channels", 0))
	# The detached engine ring does not yet exist. Use an upper bound on
	# collection, and independently verify the actual sink capacity at boot.
	if period.configure(job.sample_first, job.sample_end, channels, MeiPcmController.Sink.MAX_SHORT_LOOP_FRAMES * 4):
		job.short_period = period


func _resolve_pcm_transport(job: MeiPcmTransport, status: int) -> void:
	if job.control != null:
		job.control.status = status
		job.control.resolved = true
	if job.authored_seek != null:
		job.authored_seek.status = status
		job.authored_seek.resolved = true


func _cancel_mei_pcm_transport(restore: bool) -> void:
	var job := _mei_pcm_transport
	if job == null:
		return
	_mei_pcm_transport = null
	_cancel_mei_background()
	if job.audio != null and job.short_period != null:
		job.audio._on_pcm = Callable()
		job.short_period = null
	if job.audio != null and job.audio != job.old_audio:
		job.audio.close()
		if job.audio.retirement_pending():
			assert(_mei_retiring_transport_pcm == null)
			_mei_retiring_transport_pcm = job.audio
	_resolve_pcm_transport(job, 1)
	if restore and host != null and host.movie_owner_instance_id == job.owner and job.decoder == mei_movie_codec and job.path == mei_movie_open_path and job.old_audio == _mei_stream_audio:
		_mei_background_rewind = job.previous_rewind
		if job.old_audio != null and not _application_lifecycle.is_suspended():
			job.old_audio.resume_application()
		if mei_movie_active and _mei_background_rewind < 0:
			_queue_mei_background()


func _fail_pcm_transport(job: MeiPcmTransport, reason: String) -> void:
	push_error("MEI PCM transport failed: " + reason)
	var internal_rewind := job.kind == MeiPcmTransport.Kind.REWIND
	_cancel_mei_pcm_transport(not internal_rewind)
	if internal_rewind:
		_stop_mei_movie()


func _advance_mei_pcm_transport() -> void:
	var job := _mei_pcm_transport
	if job == null:
		return
	if host == null or job.owner != host.movie_owner_instance_id or job.old_scope != host.current_command_scope() or job.decoder != mei_movie_codec or job.path != mei_movie_open_path or job.old_audio != _mei_stream_audio or (job.control != null and job.control.cancelled) or (job.authored_seek != null and job.authored_seek.cancelled):
		_cancel_mei_pcm_transport(true)
		return
	if _application_lifecycle.is_suspended():
		return
	if _foreground_usec() >= job.deadline:
		_fail_pcm_transport(job, "bounded decode or media-budget wait expired")
		return
	if _mei_retiring_stream != null or _mei_retiring_transport_pcm != null:
		return
	if job.audio == null:
		var prepared: Dictionary = job.decoder.call("create_prepared_pcm_reader")
		if prepared.get("busy", false):
			return
		var audio := MeiPcmController.new()
		audio.autoplay_when_ready = false
		if not audio.open_prepared(mei_audio_player, prepared, false, job.sample_first, job.sample_end):
			_fail_pcm_transport(job, "could not open a bounded exact PCM reader")
			return
		job.shared_bytes = int(prepared.get("shared_encoded_bytes", 0))
		job.audio = audio
		if job.short_period != null:
			audio._on_pcm = func(_epoch: int, first: int, pcm: PackedByteArray) -> void:
				if not job.short_period.accept_source_block(first, pcm):
					job.short_failed = true
		return
	job.audio.tick()
	if job.audio.phase == MeiPcmController.Phase.FAILED:
		_fail_pcm_transport(job, job.audio.fault)
		return
	if job.short_period != null and job.short_failed:
		_fail_pcm_transport(job, "exact short PCM period was not contiguous")
		return
	if job.short_period != null and not job.short_installed:
		if not job.short_period.is_complete():
			return
		@warning_ignore("integer_division")
		var sink_period_limit := job.audio.sink._capacity / 4
		if job.short_period.end - job.short_period.first > sink_period_limit:
			# Valid playback on an unsupported mixer radius remains the
			# ordinary scoped no-WAV path. Do not claim its short seam.
			job.audio._on_pcm = Callable()
			job.short_period = null
		else:
			var cached := job.audio.begin_exact_cached_loop(job.short_period, job.audio.epoch + 1)
			if cached == MeiPcmController.Sink.Submit.BACK_PRESSURE:
				return
			if cached != MeiPcmController.Sink.Submit.ACCEPTED:
				_fail_pcm_transport(job, "cached PCM writer could not claim the detached exact period")
				return
			job.short_installed = true
			job.audio._on_pcm = Callable()
			job.short_period = null
			# Fill the same mixer ring to its ordinary priming threshold
			# before publishing a short loop; never start with only one
			# sub-quantum period buffered.
			return
	if job.audio.phase != MeiPcmController.Phase.ENDED and not job.audio.can_commit_prepared():
		return
	if job.seek != null and job.seek.selected.is_empty():
		var extra := 0 if job.audio == job.old_audio else maxi(0, job.audio.decoder_reserved_bytes - job.shared_bytes) + job.audio.sink.accounted_ring_bytes()
		var scheduled := _queue_mei_background(job.seek.target_index, job.flags, extra)
		if scheduled == 0:
			return
		if scheduled < 0:
			_fail_pcm_transport(job, "could not schedule the exact video picture")
			return
		var result := _poll_mei_background()
		var status := int(result.get("status", MeiGroupDecoder.ERROR))
		if status == MeiGroupDecoder.PENDING:
			return
		if status != MeiGroupDecoder.READY or not _unpack_detached_mei_seek(job.seek, result):
			_fail_pcm_transport(job, "exact video picture was unavailable")
			return
	_commit_mei_pcm_transport(job)


func _commit_mei_pcm_transport(job: MeiPcmTransport) -> void:
	var play := job.kind == MeiPcmTransport.Kind.PLAY
	var active := play or mei_movie_active
	if job.audio.phase != MeiPcmController.Phase.ENDED and active and not job.audio.commit_prepared():
		_fail_pcm_transport(job, "engine rejected the prepared sample ring")
		# The engine may have replaced the old stream before refusing; do
		# not claim old playback survived an actual sink commit failure.
		_stop_mei_movie()
		return
	_mei_pcm_transport = null
	_cancel_mei_pcm_loop_splice()
	_mei_short_loop_observed = 0
	if job.short_installed:
		mei_pcm_short_loop_installs += 1
	# Retire only after the new ring has been accepted; close checks the
	# old stream's identity before clearing a shared AudioStreamPlayer.
	if job.old_audio != null and job.old_audio != job.audio:
		_retire_mei_stream(job.old_audio)
	if job.old_audio != job.audio:
		_mei_stream_extra_bytes = maxi(0, job.audio.decoder_reserved_bytes - job.shared_bytes) + job.audio.sink.accounted_ring_bytes()
	_mei_stream_audio = job.audio
	if not _bind_mei_pcm_clock():
		mei_movie_last_decode_error = "MEI PCM clock could not bind the committed source interval."
		push_warning(mei_movie_last_decode_error)
		_resolve_pcm_transport(job, 1)
		_stop_mei_movie()
		return
	if play:
		mei_movie_play_flags = job.playback_mode
		mei_movie_instance_id = job.owner
		mei_movie_no_skip_frame = (job.playback_mode & MEI_PLAY_FLAG_NO_SKIP_FRAME) != 0
		mei_movie_decode_flags = job.flags
	if play or job.kind == MeiPcmTransport.Kind.RANGE:
		mei_movie_loop_start_frame = job.loop_first
		mei_movie_loop_end_frame = job.loop_last
		mei_movie_repeat_portion = job.repeat
		mei_movie_loop = job.repeat or (play and (job.playback_mode & MEI_PLAY_FLAG_LOOP) != 0)
		if not _mei_loop_picture_matches(job.loop_first):
			_mei_loop_picture_checkpoint = null
		if not play:
			var owner := job.control.owner_ref.get_ref() as CsxHostClass.HostSprite
			if owner != null:
				owner.movie_rewind_frame = job.control.rewind
				owner.movie_end_frame = job.control.ending
				owner.movie_repeat = job.control.repeat
	if job.seek != null or job.cached_picture:
		mei_movie_elapsed = 0.0
		_mei_group_job = null
		_mei_loop_seek_job = null
		if job.seek != null:
			mei_movie_queue = job.seek.queue
			mei_movie_anchor_index = job.seek.anchor_index
			mei_movie_anchor_rgba = job.seek.anchor_rgba
			_mei_anchor_reservation = job.seek.anchor_reservation
			var picture := job.seek.selected
			_show_reserved_mei_frame(picture["rgba"], int(picture["width"]), int(picture["height"]), job.seek.target_index, picture.get("media_reservation"))
		else:
			mei_movie_queue.clear()
			mei_movie_anchor_index = 0
			mei_movie_anchor_rgba = mei_movie_first_reference_rgba
			_mei_anchor_reservation = mei_movie_decoded.get("media_reservation")
			_show_reserved_mei_frame(mei_movie_first_rgba, mei_movie_width, mei_movie_height, 0, _mei_anchor_reservation)
		mei_movie_audio_clock_frame = job.cursor
		host.movie_decoder_cursor = job.cursor
		if job.authored_seek != null:
			host.movie_seek_result = true
	if play:
		mei_movie_active = true
		mei_video_backdrop.visible = true
		mei_video_rect.visible = true
		mei_video_backdrop.move_to_front()
		mei_video_rect.move_to_front()
		host.active_movie_instance_id = job.owner
		host.is_movie_playing = true
		host.movie_play_result = true
	if mei_movie_active and not job.short_installed:
		_queue_mei_background()
	_resolve_pcm_transport(job, 0)


func _cancel_mei_pcm_loop_splice() -> void:
	var job := _mei_pcm_loop_splice
	if job == null:
		return
	_mei_pcm_loop_splice = null
	if job.video_started:
		_cancel_mei_background()
	if not job.uploaded and job.next_audio != null:
		job.next_audio._on_pcm = Callable()
		job.next_audio.close()
		if job.next_audio.retirement_pending():
			assert(_mei_retiring_transport_pcm == null)
			_mei_retiring_transport_pcm = job.next_audio


func _new_mei_pcm_loop_splice(current: MeiPcmController) -> MeiPcmLoopSplice:
	if not current.phase in [MeiPcmController.Phase.PLAYING, MeiPcmController.Phase.STARVED] or current.rate <= 0 or current.sink._capacity > 32_768:
		return null # Do not stage beyond the qualified second ring quote.
	var now_frame := current.sink.consumed_until
	var end_frame := mei_movie_loop_end_frame
	var count := int(mei_movie_decoded.get("frame_count", 0))
	var duration_ms := int(mei_movie_decoded.get("duration_ms", 0))
	if count <= 0 or duration_ms <= 0:
		return null
	@warning_ignore("integer_division")
	var end_ms := duration_ms if end_frame >= mei_movie_frames.size() else end_frame * duration_ms / count
	@warning_ignore("integer_division")
	if end_ms * current.rate / 1000 > current.frames:
		return null # No cyclic audio before the end of a legitimate silent picture tail.
	var end := _mei_pcm_sample_at_picture(end_frame, count, current.rate, current.frames)
	var first := _mei_pcm_sample_at_picture(mei_movie_loop_start_frame, count, current.rate, current.frames)
	if first >= end or end != current.sink.end_exclusive or float(end - now_frame) / current.rate > MEI_PCM_LOOP_LOOKAHEAD_SECONDS:
		return null
	var job := MeiPcmLoopSplice.new()
	job.owner = mei_movie_instance_id
	job.scope = host.current_command_scope()
	job.codec = mei_movie_codec
	job.path = mei_movie_open_path
	job.old_audio = current
	job.first_frame = mei_movie_loop_start_frame
	job.end_frame = end_frame
	job.first_sample = first
	job.end_sample = end
	job.audible_index = current.sink.queued_loop_index + 1
	job.deadline = _foreground_usec() + MEI_PCM_TRANSPORT_TIMEOUT_USEC
	var original_flags := int(mei_movie_frames[0].get("operation_flags", 0)) & MEI_FRAME_LOOP_FILTER_MASK
	var suppress := (mei_movie_decode_flags & MEI_PLAY_FLAG_NO_LOOP_FILTER) != 0
	var force := (mei_movie_decode_flags & MEI_PLAY_FLAG_USE_LOOP_FILTER) != 0
	job.initial_picture = job.first_frame == 0 and ((suppress and original_flags == 0) or (not suppress and (not force or (original_flags & 0x04) != 0)))
	if not job.initial_picture:
		if _mei_loop_picture_matches(job.first_frame):
			var snapshot := _mei_loop_picture_checkpoint
			job.next_seek = _clone_mei_loop_picture(snapshot.picture)
			job.checkpoint_bytes = snapshot.retained_bytes
		else:
			job.next_seek = _new_mei_seek(job.first_frame)
		if job.next_seek == null:
			return null
	return job


func _advance_mei_pcm_loop_splice() -> void:
	if _mei_pcm_transport != null or _mei_authored_seek_ticket != null or _application_lifecycle.is_suspended() or _mei_retiring_stream != null or _mei_retiring_transport_pcm != null:
		return
	var current := _mei_stream_audio
	if current != null and current.sink._short_loop_period > 0:
		return # The admitted cached source is already the sole ring writer.
	if not mei_movie_active or not mei_movie_loop or not _mei_stream_source or current == null or host == null or mei_movie_codec == null:
		_cancel_mei_pcm_loop_splice()
		return
	var job := _mei_pcm_loop_splice
	if job == null:
		job = _new_mei_pcm_loop_splice(current)
		if job == null:
			return
		_mei_pcm_loop_splice = job
	if job.owner != host.movie_owner_instance_id or job.codec != mei_movie_codec or job.path != mei_movie_open_path:
		_cancel_mei_pcm_loop_splice()
		return
	if job.uploaded:
		return
	if job.scope != host.current_command_scope() or current != job.old_audio or _foreground_usec() >= job.deadline:
		_cancel_mei_pcm_loop_splice()
		return
	if job.next_audio == null:
		var prepared: Dictionary = job.codec.call("create_prepared_pcm_reader")
		if prepared.get("busy", false):
			return
		var next := MeiPcmController.new()
		next.autoplay_when_ready = false
		next.epoch = current.sink.generation # _prepare_epoch increases this once.
		if not next.open_prepared(mei_audio_player, prepared, false, job.first_sample, job.end_sample):
			_cancel_mei_pcm_loop_splice()
			return
		job.shared_bytes = int(prepared.get("shared_encoded_bytes", 0))
		job.next_audio = next
		next._on_pcm = func(epoch: int, start: int, data: PackedByteArray):
			if job.raw_bytes + data.size() > MEI_PCM_LOOP_RAW_LIMIT:
				job.raw_failed = true
				return
			job.raw_bytes += data.size()
			job.raw_packets.append({"epoch": epoch, "first": start, "pcm": data})
		return
	var next := job.next_audio
	if not next.can_commit_prepared():
		next.tick()
		if next.phase == MeiPcmController.Phase.FAILED or job.raw_failed:
			_cancel_mei_pcm_loop_splice()
			return
	if not next.can_commit_prepared():
		return
	if job.next_seek != null and job.next_seek.selected.is_empty():
		if not job.video_started:
			# Claim the sole native video worker only once every remaining
			# old picture is already queued. Never replace a live GOP mid-read.
			if mei_movie_displayed_index < job.end_frame - 1 and (mei_movie_queue.is_empty() or int(mei_movie_queue.back().get("index", -1)) < job.end_frame - 1):
				return
			_cancel_mei_background()
			job.video_started = true
		var extra := maxi(0, next.decoder_reserved_bytes - job.shared_bytes) + next.sink.accounted_ring_bytes() + job.raw_bytes
		var generation := _queue_mei_background(job.next_seek.target_index, mei_movie_decode_flags, extra)
		if generation == 0:
			return
		if generation < 0:
			_cancel_mei_pcm_loop_splice()
			return
		var response := _poll_mei_background()
		var status := int(response.get("status", MeiGroupDecoder.ERROR))
		if status == MeiGroupDecoder.PENDING:
			return
		job.video_started = false
		if status != MeiGroupDecoder.READY or not _unpack_detached_mei_seek(job.next_seek, response):
			_cancel_mei_pcm_loop_splice()
			return
	if not next.can_commit_prepared() or job.raw_packets.is_empty():
		return
	if mei_movie_no_skip_frame and mei_movie_displayed_index < job.end_frame - 1 \
			and (mei_movie_queue.is_empty() or int(mei_movie_queue.back().get("index", -1)) < job.end_frame - 1):
		return
	var sink := current.sink
	@warning_ignore("integer_division")
	var raw_frames := job.raw_bytes / (current.channels * 2)
	if sink.submitted_until != job.end_sample or not sink.can_submit_loop_batch(raw_frames):
		return
	if not sink.arm_loop(job.first_sample):
		_cancel_mei_pcm_loop_splice()
		return
	var pack := Callable(next._reader, "pack_pcm16_stereo")
	var first_packet := true
	for piece in job.raw_packets:
		var epoch := int(piece.epoch)
		var source := int(piece.first)
		var pcm: PackedByteArray = piece.pcm
		var result := sink.submit_loop_start_s16le(epoch, source, pcm, pack) if first_packet else sink.submit_s16le(epoch, source, pcm, pack)
		if result != MeiPcmController.Sink.Submit.ACCEPTED:
			push_error("MEI exact cyclic sink rejected admitted successor PCM")
			_stop_mei_movie()
			return
		first_packet = false
	# All cached packets fit atomically; the playback object is unchanged.
	next._on_pcm = Callable()
	if not next.adopt_cyclic_sink_from(current):
		push_error("MEI exact cyclic sink lost its staged writer")
		_stop_mei_movie()
		return
	job.uploaded = true
	job.raw_packets.clear()
	job.raw_bytes = 0
	_mei_stream_audio = next
	_mei_stream_extra_bytes = maxi(0, next.decoder_reserved_bytes - job.shared_bytes) + sink.accounted_ring_bytes()
	_retire_mei_stream(current)


func _publish_mei_pcm_loop_if_audible() -> bool:
	var job := _mei_pcm_loop_splice
	if job == null or not job.uploaded or _mei_stream_audio != job.next_audio or _mei_stream_clock.loop_index < job.audible_index:
		return false
	# Mixer can dequeue a whole quantum before the corresponding engine
	# frame. Under NoSkip finish old images one by one, never showing END.
	if mei_movie_no_skip_frame and mei_movie_displayed_index < job.end_frame - 1:
		if mei_movie_queue.is_empty() or int(mei_movie_queue.front().get("index", -1)) != mei_movie_displayed_index + 1:
			push_error("MEI exact loop lost an old NoSkip picture")
			_stop_mei_movie()
			return true
		var old: Dictionary = mei_movie_queue.pop_front()
		_show_reserved_mei_frame(old["rgba"], int(old["width"]), int(old["height"]), int(old["index"]), old.get("media_reservation"))
		return true
	_mei_pcm_loop_splice = null
	mei_pcm_loop_splices += 1
	if job.checkpoint_bytes > 0:
		mei_pcm_loop_checkpoint_reuses += 1
	mei_movie_elapsed = 0.0
	_mei_group_job = null
	_mei_loop_seek_job = null
	_cancel_mei_background()
	if job.next_seek == null:
		mei_movie_queue.clear()
		mei_movie_anchor_index = 0
		mei_movie_anchor_rgba = mei_movie_first_reference_rgba
		_mei_anchor_reservation = mei_movie_decoded.get("media_reservation")
		_show_reserved_mei_frame(mei_movie_first_rgba, mei_movie_width, mei_movie_height, 0, _mei_anchor_reservation)
	else:
		var seek := job.next_seek
		mei_movie_queue = seek.queue
		mei_movie_anchor_index = seek.anchor_index
		mei_movie_anchor_rgba = seek.anchor_rgba
		_mei_anchor_reservation = seek.anchor_reservation
		var picture := seek.selected
		_show_reserved_mei_frame(picture["rgba"], int(picture["width"]), int(picture["height"]), seek.target_index, picture.get("media_reservation"))
	mei_movie_audio_clock_frame = job.first_frame
	_queue_mei_background()
	return true


func _commit_mei_seek(seek: MeiSeekDecoder, authored_clock_cursor: int = -1) -> bool:
	var selected := seek.selected
	var target_index := seek.target_index
	_mei_group_job = null
	_mei_loop_seek_job = null
	mei_movie_queue = seek.queue
	mei_movie_anchor_index = seek.anchor_index
	mei_movie_anchor_rgba = seek.anchor_rgba
	_mei_anchor_reservation = seek.anchor_reservation
	mei_movie_elapsed = 0.0
	_show_reserved_mei_frame(selected["rgba"], int(selected["width"]), int(selected["height"]), target_index, selected.get("media_reservation"))
	if mei_movie_displayed_index != target_index:
		return false
	var timeline_index := target_index if authored_clock_cursor < 0 else authored_clock_cursor
	if mei_movie_active:
		mei_movie_audio_clock_frame = timeline_index
	if host != null:
		host.movie_decoder_cursor = timeline_index
		host.movie_seek_result = true
	if mei_movie_active:
		_queue_mei_background()
	return true


func _seek_authored_movie_synchronously(frame_index: int) -> bool:
	return _on_movie_seek_requested(frame_index, frame_index)


func _begin_authored_movie_seek(ticket: CsxHostClass.MovieSeekTicket) -> bool:
	if runtime_shutdown or not mei_movie_background_decode_enabled or mei_movie_codec == null or not mei_movie_codec.has_method("queue_mei_background") or host == null or ticket.owner_id != host.movie_owner_instance_id:
		return false
	if _mei_authored_seek_ticket != null:
		if not _mei_authored_seek_ticket.cancelled:
			return false
		_cancel_authored_movie_seek()
	if _mei_stream_source:
		return _begin_pcm_authored_seek(ticket)
	_mei_authored_previous_rewind = _mei_background_rewind
	_cancel_mei_background()
	_mei_authored_seek_ticket = ticket
	_mei_authored_seek_codec = mei_movie_codec
	host.movie_seek_result = false
	return true


func _finish_authored_movie_seek(status: int, restore_audio: bool) -> void:
	var ticket := _mei_authored_seek_ticket
	if ticket == null:
		return
	_mei_authored_seek_ticket = null
	_mei_authored_seek_codec = null
	if restore_audio:
		_mei_background_rewind = _mei_authored_previous_rewind
	_mei_authored_previous_rewind = -1
	ticket.status = status
	ticket.resolved = true


func _cancel_authored_movie_seek() -> void:
	if _mei_authored_seek_ticket == null:
		return
	_cancel_mei_background()
	_finish_authored_movie_seek(1, true)


func _advance_authored_movie_seek() -> void:
	var ticket := _mei_authored_seek_ticket
	if ticket == null:
		return
	if ticket.cancelled or host == null or ticket.owner_id != host.movie_owner_instance_id or ticket.scope != host.current_command_scope() or _mei_authored_seek_codec != mei_movie_codec:
		_cancel_authored_movie_seek()
		return
	if _application_lifecycle.is_suspended():
		return
	var seek := _new_mei_seek(ticket.requested_frame)
	if seek == null:
		_cancel_authored_movie_seek()
		return
	var requested := _queue_mei_background(seek.target_index)
	if requested == 0:
		return
	if requested < 0:
		_cancel_authored_movie_seek()
		return
	var result := _poll_mei_background()
	var code := int(result.get("status", MeiGroupDecoder.ERROR))
	if code == MeiGroupDecoder.PENDING:
		return
	if code != MeiGroupDecoder.READY or not _unpack_detached_mei_seek(seek, result):
		_cancel_authored_movie_seek()
		return
	if _commit_mei_seek(seek, ticket.requested_frame):
		_finish_authored_movie_seek(0, false)
	else:
		_cancel_authored_movie_seek()


func _unpack_detached_mei_seek(seek: MeiSeekDecoder, result: Dictionary) -> bool:
	if not result.has("frames"):
		return false
	var frames: Array[Dictionary] = result["frames"]
	if seek == null or frames.is_empty() or int(frames.front()["index"]) != seek.target_index:
		return false
	seek.selected = frames.pop_front()
	seek.queue = frames
	seek.anchor_index = int(result["anchor_index"])
	seek.anchor_rgba = result["anchor_rgba"]
	seek.anchor_reservation = result.get("anchor_reservation")
	return true


func _mei_background_available() -> bool:
	return (
		mei_movie_background_decode_enabled
		and not _application_lifecycle.is_suspended()
		and _mei_retiring_codec == null
		and mei_movie_codec != null
		and mei_movie_codec.has_method("queue_mei_background")
	)


func _cancel_mei_background(wait_for_idle: bool = false) -> void:
	if mei_movie_codec != null and mei_movie_codec.has_method("cancel_mei_background"):
		mei_movie_codec.call("cancel_mei_background", wait_for_idle)
	_mei_background_generation = 0
	_mei_background_rewind = -1


func _queue_mei_background(rewind_target: int = -1, flags_override := -1, extra_bytes := 0) -> int:
	# The retired producer can still own its input/chunk reservation until
	# its canceled native read actually returns. Do not start another frame.
	if _mei_retiring_stream != null:
		return 0
	if not _mei_background_available():
		return -1
	if _mei_background_generation > 0:
		return _mei_background_generation
	var is_seek := rewind_target >= 0
	var index := rewind_target if is_seek else mei_movie_anchor_index
	# The native reservation also includes encoded source, predictors,
	# worker scratch and bridge copy. Add held audio, first pixels,
	# current Image plus texture and the queued main-thread frames.
	var rgba_bytes := mei_movie_width * mei_movie_height * 4
	var cache_quote := _mei_loop_picture_checkpoint.retained_bytes if _mei_loop_picture_checkpoint != null else 0
	var stage_quote := _mei_pcm_loop_splice.checkpoint_bytes if _mei_pcm_loop_splice != null else 0
	var retained := rgba_bytes * (5 + mei_movie_queue.size()) + maxi(0, _mei_stream_extra_bytes) + extra_bytes + maxi(cache_quote, stage_quote)
	var reference := PackedByteArray() if is_seek else mei_movie_anchor_rgba
	var generation: int
	var decode_flags := mei_movie_decode_flags if flags_override < 0 else flags_override
	if mei_adaptive_tiles_enabled and OS.get_name() == "Linux" and mei_movie_codec.has_method("get_mei_tile_stats"):
		generation = int(mei_movie_codec.call("queue_mei_background", mei_movie_bytes, index, reference,
			decode_flags, is_seek, MAX_MEI_GOP_BUFFER_BYTES, retained, true))
	else:
		generation = int(mei_movie_codec.call("queue_mei_background", mei_movie_bytes, index, reference,
			decode_flags, is_seek, MAX_MEI_GOP_BUFFER_BYTES, retained))
	if generation < 0 and not is_seek and cache_quote > 0 and stage_quote == 0:
		# Cache eviction must be optional; a previous checkpoint may not
		# induce failure in the normal active decode under tight admission.
		_mei_loop_picture_checkpoint = null
		return _queue_mei_background(rewind_target, flags_override, extra_bytes)
	_mei_background_generation = maxi(0, generation)
	return generation


func _poll_mei_background() -> Dictionary:
	var result: Dictionary = mei_movie_codec.call("poll_mei_background", _mei_background_generation)
	if int(result.get("status", MeiGroupDecoder.ERROR)) != MeiGroupDecoder.PENDING:
		_mei_background_generation = 0
	return result


func _advance_background_mei_rewind() -> bool:
	if _mei_background_rewind != mei_movie_loop_start_frame:
		_cancel_mei_background()
		mei_movie_queue.clear()
		_mei_group_job = null
		mei_movie_elapsed = 0.0
		if not _mei_seek_owner_matches():
			_stop_mei_movie()
			return true
		if host != null:
			host.movie_seek_result = false
		_mei_background_rewind = mei_movie_loop_start_frame
	var requested := _queue_mei_background(_mei_background_rewind)
	if requested < 0:
		_mei_background_rewind = -1
		return false
	if mei_audio_player != null and mei_audio_player.playing:
		mei_audio_player.stop()
	if requested == 0:
		return true # Superseded job has not yet left its native frame.
	var result := _poll_mei_background()
	var status := int(result.get("status", MeiGroupDecoder.ERROR))
	if status == MeiGroupDecoder.PENDING:
		return true
	if status != MeiGroupDecoder.READY or not _mei_seek_owner_matches():
		push_error("MEI asynchronous rewind failed: %s" % result.get("error", "invalid completion"))
		_stop_mei_movie()
		return true
	var seek := _new_mei_seek(_mei_background_rewind)
	_mei_background_rewind = -1
	if not _unpack_detached_mei_seek(seek, result) or not _commit_mei_seek(seek):
		_stop_mei_movie()
	return true


func _prepare_next_mei_group(budget: MeiGroupDecoder.TickBudget = null) -> int:
	mei_movie_last_decode_error = ""
	if _mei_pcm_loop_splice != null and _mei_pcm_loop_splice.video_started:
		return MeiGroupDecoder.PENDING
	if _mei_retiring_stream != null:
		return MeiGroupDecoder.PENDING
	if budget == null and _mei_stream_audio == null:
		# Explicit synchronous diagnostic caller. Invalidate any preview to
		# keep the two paths from publishing the same group.
		_cancel_mei_background(true)
	elif mei_movie_active and _mei_group_job == null and _mei_background_available():
		var request := _queue_mei_background()
		if request == 0:
			return MeiGroupDecoder.PENDING
		if request > 0:
			var result := _poll_mei_background()
			var state := int(result.get("status", MeiGroupDecoder.ERROR))
			if state == MEI_GROUP_READY:
				mei_movie_queue.append_array(result["frames"])
				mei_movie_anchor_index = int(result["anchor_index"])
				mei_movie_anchor_rgba = result["anchor_rgba"]
				_mei_anchor_reservation = result.get("anchor_reservation")
				_queue_mei_background()
			elif state == MEI_GROUP_DECODE_ERROR:
				mei_movie_last_decode_error = str(result.get("error", "invalid completion"))
			return state
	if _mei_stream_audio != null:
		# Refused native admission or a disabled worker does not authorize
		# an unbudgeted scalar decode while the audio reader/ring is live.
		mei_movie_last_decode_error = "Cannot admit a video group with the active streaming PCM reservation."
		return MEI_GROUP_DECODE_ERROR
	if _mei_group_job == null or _mei_group_job.previous_index != mei_movie_anchor_index:
		_mei_group_job = MeiGroupDecoder.new(mei_movie_anchor_index, mei_movie_anchor_rgba, MAX_MEI_GOP_BUFFER_BYTES, _mei_anchor_reservation)
	var status := _mei_group_job.step(mei_movie_codec, mei_movie_bytes, mei_movie_frames, mei_movie_decode_flags, budget)
	if status == MeiGroupDecoder.PENDING:
		return status
	if status == MEI_GROUP_DECODE_ERROR:
		mei_movie_last_decode_error = _mei_group_job.error
	elif status == MEI_GROUP_READY:
		mei_movie_queue.append_array(_mei_group_job.frames)
		mei_movie_anchor_index = _mei_group_job.next_anchor_index
		mei_movie_anchor_rgba = _mei_group_job.next_reference_rgba
		_mei_anchor_reservation = _mei_group_job.next_reference_reservation
	_mei_group_job = null
	return status


func _mei_loop_picture_matches(frame: int) -> bool:
	var snapshot := _mei_loop_picture_checkpoint
	return snapshot != null and mei_movie_loop and snapshot.codec == mei_movie_codec and snapshot.path == mei_movie_open_path and snapshot.owner == mei_movie_instance_id and snapshot.width == mei_movie_width and snapshot.height == mei_movie_height and snapshot.flags == mei_movie_decode_flags and snapshot.picture.target_index == frame


func _clone_mei_loop_picture(origin: MeiSeekDecoder) -> MeiSeekDecoder:
	var copy := _new_mei_seek(origin.target_index)
	if copy == null:
		return null
	copy.selected = origin.selected.duplicate(false)
	copy.queue.assign(origin.queue)
	copy.anchor_index = origin.anchor_index
	copy.anchor_rgba = origin.anchor_rgba
	copy.anchor_reservation = origin.anchor_reservation
	return copy


func _remember_mei_loop_picture(rgba: PackedByteArray, width: int, height: int, frame: int, reservation: RefCounted) -> void:
	if not _mei_stream_source or not mei_movie_loop or frame <= 0 or frame != mei_movie_loop_start_frame or reservation == null or _mei_loop_picture_matches(frame):
		return
	var pixels := width * height * 4
	var bytes := pixels * (2 + mei_movie_queue.size())
	if width != mei_movie_width or height != mei_movie_height or pixels <= 0 or bytes > MEI_PCM_LOOP_PICTURE_CACHE_BYTES or mei_movie_anchor_rgba.size() != pixels or _mei_anchor_reservation == null:
		return
	var expected := frame + 1
	for entry: Dictionary in mei_movie_queue:
		if int(entry.get("index", -1)) != expected or entry.get("media_reservation") == null:
			return
		expected += 1
	if mei_movie_anchor_index != expected - 1:
		return # Predictor cannot jump across any unretained displayed picture.
	var retained := MeiLoopPictureCheckpoint.new()
	retained.codec = mei_movie_codec
	retained.path = mei_movie_open_path
	retained.owner = mei_movie_instance_id
	retained.width = width
	retained.height = height
	retained.flags = mei_movie_decode_flags
	retained.retained_bytes = bytes
	retained.picture = _new_mei_seek(frame)
	if retained.picture == null:
		return
	retained.picture.selected = {"rgba": rgba, "index": frame, "width": width, "height": height, "media_reservation": reservation}
	retained.picture.queue.assign(mei_movie_queue)
	retained.picture.anchor_index = mei_movie_anchor_index
	retained.picture.anchor_rgba = mei_movie_anchor_rgba
	retained.picture.anchor_reservation = _mei_anchor_reservation
	_mei_loop_picture_checkpoint = retained


func _show_reserved_mei_frame(rgba: PackedByteArray, width: int, height: int, frame_index: int, reservation: RefCounted) -> void:
	# Keep the existing rendering hook stable for host/diagnostic subclasses.
	_show_mei_frame(rgba, width, height, frame_index)
	if width > 0 and height > 0 and rgba.size() == width * height * 4:
		_mei_display_reservation = reservation
		_remember_mei_loop_picture(rgba, width, height, frame_index, reservation)


func _show_mei_frame(rgba: PackedByteArray, width: int, height: int, frame_index: int) -> void:
	if width <= 0 or height <= 0 or rgba.size() != width * height * 4:
		return
	if mei_movie_image == null or mei_movie_image.get_width() != width or mei_movie_image.get_height() != height:
		mei_movie_image = Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, rgba)
		mei_movie_texture = ImageTexture.create_from_image(mei_movie_image)
		mei_video_rect.texture = mei_movie_texture
	else:
		mei_movie_image.set_data(width, height, false, Image.FORMAT_RGBA8, rgba)
		mei_movie_texture.update(mei_movie_image)
	_mei_display_reservation = null
	mei_movie_displayed_index = frame_index
	if host != null:
		host.movie_current_frame = frame_index
		host.movie_decoder_cursor = frame_index


func _stop_mei_movie() -> void:
	_mei_stream_clock.clear()
	_mei_short_loop_observed = 0
	_mei_loop_picture_checkpoint = null
	_cancel_mei_pcm_loop_splice()
	_cancel_mei_pcm_transport(false)
	mei_movie_active = false
	_retire_mei_stream(_mei_stream_audio)
	_mei_stream_audio = null
	_cancel_authored_movie_seek()
	_cancel_mei_background()
	mei_movie_queue.clear()
	_mei_group_job = null
	_mei_loop_seek_job = null
	mei_movie_loop = false
	mei_movie_no_skip_frame = false
	if mei_audio_player != null:
		mei_audio_player.stop()
		mei_audio_player.stream_paused = false
	if mei_video_rect != null:
		mei_video_rect.visible = false
	if mei_video_backdrop != null:
		mei_video_backdrop.visible = false
	if host != null:
		host.is_movie_playing = false
	print("[AdvPlayer] Native MEI playback stopped; decoder remains open.")


func _close_native_mei_movie() -> void:
	_stop_mei_movie()
	_mei_stream_source = false
	_mei_stream_extra_bytes = 0
	if mei_audio_player != null:
		mei_audio_player.stream = null
	mei_movie_open_path = ""
	mei_movie_decoded.clear()
	if mei_movie_codec != null and mei_movie_codec.has_method("mei_background_idle") and not mei_movie_codec.call("mei_background_idle"):
		# Close clears visible/PCM state immediately. Retain only the canceled
		# native source until at most its current frame exits; one worker per
		# player remains the invariant even when another owner opens now.
		_mei_retiring_codec = mei_movie_codec
	mei_movie_codec = null
	mei_movie_image = null
	_mei_display_reservation = null
	mei_movie_texture = null
	if mei_video_rect != null:
		mei_video_rect.texture = null
	mei_movie_bytes = PackedByteArray()
	mei_movie_frames.clear()
	mei_movie_queue.clear()
	_mei_group_job = null
	_mei_loop_seek_job = null
	mei_movie_anchor_rgba = PackedByteArray()
	_mei_anchor_reservation = null
	mei_movie_first_rgba = PackedByteArray()
	mei_movie_first_reference_rgba = PackedByteArray()
	mei_movie_anchor_index = -1
	mei_movie_displayed_index = -1
	mei_movie_width = 0
	mei_movie_height = 0
	mei_movie_audio_clock_frame = 0
	mei_movie_decode_flags = 0
	mei_movie_last_decode_error = ""
	if host != null:
		host.movie_opened = false
		host.movie_current_frame = -1
		host.movie_decoder_cursor = -1
		host.movie_total_frames = 0
		host.movie_stored_frame_count = 0
		host.movie_total_time_ms = 0


func _finish_mei_movie() -> void:
	_stop_mei_movie()
	print("[AdvPlayer] Native MEI playback finished; decoder remains open.")


func _restart_mei_movie() -> void:
	_cancel_mei_background()
	mei_movie_queue.clear()
	_mei_group_job = null
	_mei_loop_seek_job = null
	mei_movie_anchor_index = 0
	mei_movie_anchor_rgba = mei_movie_first_reference_rgba
	_mei_anchor_reservation = mei_movie_decoded.get("media_reservation")
	mei_movie_elapsed = 0.0
	mei_movie_audio_clock_frame = 0
	if mei_audio_player != null and mei_audio_player.stream != null:
		mei_audio_player.stop()
		mei_audio_player.play()


func _on_movie_stop_requested() -> void:
	if host != null and host.movie_owner_instance_id != -1 and host.movie_resource_request_instance_id != host.movie_owner_instance_id:
		return
	_stop_mei_movie()
	if host != null:
		host.is_movie_playing = false


func _on_movie_close_requested() -> void:
	if host != null and host.movie_owner_instance_id != -1 and host.movie_resource_request_instance_id != host.movie_owner_instance_id:
		return
	_close_native_mei_movie()


func _escape_native_message_brackets(text: String) -> String:
	var parts := PackedStringArray()
	for character in text:
		if character == "[":
			parts.append("[lb]")
		elif character == "]":
			parts.append("[rb]")
		else:
			parts.append(character)
	return "".join(parts)


func _setup_tone_shader() -> void:
	tone_material = ShaderMaterial.new()
	tone_material.shader = NATIVE_TONE_SHADER
	tone_material.set_shader_parameter("filter_mode", 0)
	tone_material.set_shader_parameter("intensity", 1.0)
	bg_rect.material = tone_material
	for b in bustup_rects:
		b.material = tone_material


func _on_tone_filter_updated(filter_type: String) -> void:
	if host != null and (_presentation_held or host.runtime_slice_now_usec >= 0):
		_pending_tone_filter = filter_type
		return
	_apply_tone_filter(filter_type)


func _apply_tone_filter(filter_type: String) -> void:
	var mode := NativeBitmapCompositor.BitmapTone.preset_mode(filter_type)
	if tone_material != null:
		tone_material.set_shader_parameter("use_tone_lut", false)
		tone_material.set_shader_parameter("tone_lut", null)
		tone_material.set_shader_parameter("filter_mode", mode)
	print("[AdvPlayer] Tone filter set to: %s (mode %d)" % [filter_type, mode])


## Reject calls from retiring project UI; never run an action that lacked
## a user answer. Authored Confirm remains an ordinary CSX function.
func _build_title_screen_ui() -> void:
	title_panel = PanelContainer.new()
	title_panel.name = "TitlePanel"
	title_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	title_panel.visible = false
	title_panel.mouse_filter = Control.MOUSE_FILTER_STOP

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 1.0)
	title_panel.add_theme_stylebox_override("panel", style)
	add_child(title_panel)

	# Authored Title() is the only source of title controls and artwork.
	host_window_layer = Control.new()
	host_window_layer.name = "HostWindowLayer"
	host_window_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host_window_layer.visible = false
	host_window_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(host_window_layer)

	host_window_canvas = Control.new()
	host_window_canvas.name = "HostWindowCanvas"
	host_window_canvas.position = Vector2.ZERO
	host_window_canvas.size = Vector2(800, 600)
	host_window_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host_window_canvas.clip_contents = true
	host_window_layer.add_child(host_window_canvas)


## Change VM and input scope together. A host-owned confirmation cannot outlive
## the suspended frame that requested it.
func _activate_runtime_entry(function_name: String, args: Array, context_id: String) -> bool:
	if runtime_shutdown or host == null or vm == null:
		return false
	if not runtime_kernel.begin_entry(vm, host, function_name, args, context_id):
		return false
	_presentation_held = false
	return true


func _reset_story_interaction_state(context_id: String = "story-transition") -> void:
	runtime_kernel.reset_interaction(host, context_id)


# An explicit developer launch of a scenario can hand the initialized VM
# back to its application loop. A normal game stays inside main throughout.
func _show_title_screen() -> bool:
	return _begin_native_application("Starting", "native-application-resume")


func _begin_native_application(entry: String, context: String) -> bool:
	if not _activate_runtime_entry(entry, [], context):
		_native_application_running = false
		is_running = false
		is_title_mode = false
		_report_runtime_error("Entis 兼容性错误：无法启动原版入口 %s。" % entry, true)
		return false
	_native_application_running = true
	is_running = true
	_update_native_application_presentation()
	return true


func _update_native_application_presentation() -> void:
	if not _native_application_running or vm == null:
		return
	# These flags select existing renderer and input adapters only. No
	# function calls, return values or control flow are chosen here.
	is_title_mode = _runtime_is_in_title()
	native_appreciation_mode = is_title_mode and _native_stack_contains("Appreciation")
	if title_panel != null:
		title_panel.visible = is_title_mode
	if is_title_mode and host_window_layer != null:
		host_window_layer.show()


func _runtime_is_in_title() -> bool:
	return not _native_stack_contains("ScenarioLoop") if _native_application_running else is_title_mode


func _advance_runtime_animations(delta: float) -> void:
	host.advance_sprite_animations(delta, _presented_activations if _presentation_held else null)


func _publish_runtime_canvas() -> void:
	_update_native_application_presentation()
	if _pending_tone_filter != null:
		_apply_tone_filter(_pending_tone_filter)
		_pending_tone_filter = null
	if not is_title_mode:
		_update_bustups(false)
	var projected := _sync_host_window_canvas()
	_presented_activations.clear()
	for sprite_id: int in host.active_sprites:
		var sprite := host.active_sprites[sprite_id].get_ref() as CsxHostClass.HostSprite
		if sprite != null:
			_presented_activations[sprite_id] = sprite.activation_generation
	if projected and not _presentation_held and native_window_projection_committed.has_connections():
		native_window_projection_committed.emit()


func _finish_native_application() -> void:
	is_running = false
	if not vm.last_error.is_empty():
		return
	# The original application completed normally; it has already run
	# its cleanup when launched at main.
	get_tree().quit(0)


func _process_native_application_menu(now_usec: int) -> void:
	if vm == null or host == null:
		return
	var was_held := _presentation_held
	if not was_held and _pending_scroll_projection() == null:
		_sync_host_window_canvas()
	var slice := runtime_kernel.run_slice(vm, host, now_usec, NATIVE_TITLE_STEPS_PER_FRAME, false)
	if slice.reason == NativeRuntimeKernel.Stop.ERROR:
		is_running = false
		_report_runtime_error("原版入口执行中断: %s" % vm.last_error, true)
		var frames: Array[String] = []
		for frame: Variant in vm.call_stack:
			frames.append(str(frame.name))
		push_error("[AdvPlayer] Native application stopped at 0x%X (%s): %s" % [vm.ip, " > ".join(frames), vm.last_error])
		return
	if vm.is_halted:
		_finish_native_application()
		return
	var publish := _can_publish_after_slice(slice.reason)
	if publish and (slice.steps > 0 or was_held):
		_publish_runtime_canvas()


func _sync_host_window_canvas() -> bool:
	_projected_modal_cancel.clear()
	if bg_rect != null and host != null and host.current_bg_texture != null:
		bg_rect.texture = host.current_bg_texture
	if host_window_canvas == null or vm == null or vm.data_vars.size() <= 4:
		_set_story_window_compositor_active(false)
		_remove_stale_host_sprite_wrappers({})
		_sync_current_adv_surfaces({})
		_sync_story_background_visibility()
		return false
	_update_host_window_layout()
	var window_value: Variant = vm.data_vars[4].get("value", null)
	if not (window_value is CsxHostClass.HostWindow):
		_set_story_window_compositor_active(false)
		_remove_stale_host_sprite_wrappers({})
		_sync_current_adv_surfaces({})
		_sync_story_background_visibility()
		return false
	var window: CsxHostClass.HostWindow = window_value as CsxHostClass.HostWindow
	var redraw_host := host.runtime_redraw_revision if host != null else -1
	var window_id := window.get_instance_id()
	if window_id != _projected_redraw_window_id or window.redraw_revision != _projected_redraw_window_revision or redraw_host != _projected_redraw_host_revision:
		_projected_redraw_window_id = window_id
		_projected_redraw_window_revision = window.redraw_revision
		_projected_redraw_host_revision = redraw_host
		for wrapper in host_sprite_controls.values():
			if is_instance_valid(wrapper) and wrapper.has_meta("native_simple_projection"):
				wrapper.remove_meta("native_simple_projection")
	var filter_title_depth := false
	var seen: Dictionary = {}
	var modal_frames: Array = vm.native_modal_frames()
	var restore_focus := _track_native_modal_focus(window, modal_frames)
	var native_surface_has_input := _native_window_ready_for_input(window)
	var front_modal: Variant = modal_frames.back() if not modal_frames.is_empty() else null
	# Resolve weak roots once for this synchronous publish; never cache owning
	# references to authored sprites across frames.
	var live_roots := window.root_sprites
	var prior_cg_identity: Variant = _projecting_cg_identity
	_projecting_cg_identity = 0
	var adv: Variant = vm.globals_by_name.get("adv", null)
	if adv is CsxVMReader.CsxInstance:
		var cg: Variant = adv.get_field("sprCg")
		if cg is CsxHostClass.HostSprite:
			_projecting_cg_identity = cg.get_instance_id()
	var front_surfaces := vm.native_modal_surfaces(front_modal)
	_sync_host_sprite_children(live_roots, host_window_canvas, seen, filter_title_depth, native_surface_has_input, front_surfaces, false, native_surface_has_input, front_modal)
	_projecting_cg_identity = prior_cg_identity
	var has_story_tree := not is_title_mode and not live_roots.is_empty()
	_set_story_window_compositor_active(has_story_tree)
	if not is_title_mode:
		host_window_layer.visible = has_story_tree
	_sync_host_window_focus(window, seen, restore_focus)
	# Every visited ID is also a wrapper-map key. Equal cardinality proves
	# no stale entries after this traversal, not after an arbitrary update.
	if host_sprite_controls.size() != seen.size():
		_remove_stale_host_sprite_wrappers(seen)
	# Reconcile fallback owners against this projection, including mutations
	# made during a VM batch. Outgoing wrappers have already retired.
	_sync_current_adv_surfaces(seen)
	_sync_story_background_visibility(live_roots)
	if not _presentation_held and native_surface_has_input and front_modal != null and front_modal.authored_input_filter_ref != null:
		_projected_modal_cancel = _modal_cancel_projection_stamp(window, front_modal, front_surfaces)
	return true


# A parent focus bookmark is only a fallback when CSX did not choose an
# eligible destination. Weak references never keep retired controls alive.
func _track_native_modal_focus(window: CsxHostClass.HostWindow, frames: Array) -> CsxHostClass.HostSprite:
	if window.get_instance_id() != _modal_focus_window_id:
		_modal_focus_window_id = window.get_instance_id()
		_modal_focus_stack.clear()
		_last_projected_native_focus = null
	var common := 0
	while common < mini(_modal_focus_stack.size(), frames.size()):
		var saved_frame: WeakRef = _modal_focus_stack[common]["frame"]
		if saved_frame.get_ref() != frames[common]:
			break
		common += 1
	var restore_ref: WeakRef
	while _modal_focus_stack.size() > common:
		restore_ref = _modal_focus_stack.pop_back()["previous"]
	var new_scope := common < frames.size()
	for index in range(common, frames.size()):
		var previous := _last_projected_native_focus if index == common else null
		_modal_focus_stack.append({"frame": weakref(frames[index]), "previous": previous})
	return restore_ref.get_ref() as CsxHostClass.HostSprite if not new_scope and restore_ref != null else null


func _projected_native_focus_control(sprite: CsxHostClass.HostSprite, seen: Dictionary) -> Control:
	if sprite == null:
		return null
	var id := sprite.get_instance_id()
	var wrapper: Control = host_sprite_controls.get(id, null) if seen.has(id) else null
	if wrapper == null:
		return null
	var candidate: Control = wrapper.get_node_or_null("NativeButton")
	if candidate == null:
		candidate = wrapper.get_node_or_null("NativeScroll")
	var accepts_focus: bool = (
		(candidate is TextureButton and not (candidate as TextureButton).disabled)
		or (candidate is Slider and (candidate as Slider).editable)
	)
	if accepts_focus and candidate.focus_mode != Control.FOCUS_NONE and candidate.is_visible_in_tree():
		return candidate
	return null


func _sync_host_window_focus(window: CsxHostClass.HostWindow, seen: Dictionary, restore: CsxHostClass.HostSprite = null) -> void:
	var target := window.focused_sprite
	var focus_target := _projected_native_focus_control(target, seen)
	if focus_target == null and restore != null:
		focus_target = _projected_native_focus_control(restore, seen)
		if focus_target != null:
			window.focus_sprite(restore)
			target = restore
	# Script-selected, visible and enabled focus always takes precedence.
	if focus_target != null:
		_last_projected_native_focus = weakref(target)
		if not focus_target.has_focus():
			focus_target.grab_focus()
		return
	_last_projected_native_focus = null
	var current_focus := get_viewport().gui_get_focus_owner()
	if current_focus != null and host_window_canvas.is_ancestor_of(current_focus):
		current_focus.release_focus()


func _remove_stale_host_sprite_wrappers(seen: Dictionary) -> void:
	for instance_id in host_sprite_controls.keys():
		if seen.has(instance_id):
			continue
		var stale_node: Control = host_sprite_controls[instance_id]
		if is_instance_valid(stale_node):
			var outer := NativeAffineControl.carrier(stale_node)
			outer.hide()
			_release_host_sprite_renderer_refs(stale_node)
			var stale_parent := outer.get_parent()
			if stale_parent != null:
				stale_parent.remove_child(outer)
			outer.queue_free()
		host_sprite_controls.erase(instance_id)


func _release_host_sprite_renderer_refs(node: Node) -> void:
	if node is CanvasItem and node.has_meta(NativeGroupMask.MATERIAL_KEY):
		NativeGroupMask.apply(node as CanvasItem, null, Vector2.ZERO, 256, 0)
	if node is TextureRect and node.name == "NativeTexture":
		var native_texture := node as TextureRect
		native_texture.visible = false
		native_texture.texture = null
		native_texture.material = null
		_clear_host_native_effect_material_cache(native_texture)
		_clear_host_native_cg_tone_material(native_texture)
	elif node is MeshInstance2D and node.name == "NativeMeshWarp":
		var native_mesh := node as MeshInstance2D
		native_mesh.visible = false
		native_mesh.texture = null
		native_mesh.mesh = null
		if native_mesh.material is ShaderMaterial:
			_clear_shader_material_texture_refs(native_mesh.material)
		native_mesh.material = null
	elif node is TextureButton and node.name == "NativeButton":
		var native_button := node as TextureButton
		native_button.visible = false
		native_button.texture_normal = null
		native_button.texture_pressed = null
		native_button.texture_hover = null
		native_button.texture_disabled = null
		native_button.texture_focused = null
		_disconnect_projection_input(native_button.pressed)
		_disconnect_projection_input(native_button.focus_entered)
	elif node is NativeScrollView:
		node.release_art()
	elif node is Slider and node.name == "NativeScroll":
		var native_scroll := node as Slider
		native_scroll.visible = false
		native_scroll.editable = false
		_disconnect_projection_input(native_scroll.value_changed)
		_disconnect_projection_input(native_scroll.focus_entered)
		_disconnect_projection_input(native_scroll.drag_started)
		_disconnect_projection_input(native_scroll.drag_ended)
		for icon_name in ["grabber", "grabber_highlight", "grabber_pressed", "grabber_disabled"]:
			if native_scroll.has_theme_icon_override(icon_name):
				native_scroll.remove_theme_icon_override(icon_name)
		if native_scroll.has_theme_stylebox_override("slider"):
			native_scroll.remove_theme_stylebox_override("slider")
		if native_scroll.has_meta("native_scroll_track"):
			native_scroll.remove_meta("native_scroll_track")
	for child: Node in node.get_children():
		_release_host_sprite_renderer_refs(child)


func _disconnect_projection_input(source: Signal) -> void:
	# A queued-for-deletion visual may still be referenced during this frame.
	# Disconnect immediately so its old binding cannot enqueue a new command.
	for connection: Dictionary in source.get_connections():
		source.disconnect(connection["callable"])


func _clear_shader_material_texture_refs(material: ShaderMaterial) -> void:
	if material.shader == null:
		return
	var uniforms: Dictionary = {}
	for uniform_info: Dictionary in material.shader.get_shader_uniform_list():
		uniforms[str(uniform_info.get("name", ""))] = true
	for parameter in ["tone_lut", "alpha_mask_texture", "shading_level_0", "shading_level_1", "shading_level_2", "shading_level_3", "shading_level_4"]:
		if uniforms.has(parameter):
			material.set_shader_parameter(parameter, null)
	for flag in ["use_tone_lut", "alpha_mask_ready", "shading_levels_ready"]:
		if uniforms.has(flag):
			material.set_shader_parameter(flag, false)


const SHADING_BUDGET_RETRY_MSEC := 250
const MAX_SHADING_SOURCE_PIXELS := 8388608


func _clear_host_native_shading_cache(native_texture: TextureRect, effect_material: ShaderMaterial) -> void:
	# Disconnect before dropping the bind record. It uses WeakRefs on both
	# ends so an externally retained texture cannot keep an old surface alive.
	var watch: Array = native_texture.get_meta("native_shading_watch", [])
	if watch.size() == 2:
		var source := (watch[0] as WeakRef).get_ref() as Texture2D
		var callback: Callable = watch[1]
		if source != null and source.changed.is_connected(callback):
			source.changed.disconnect(callback)
		native_texture.remove_meta("native_shading_watch")
	if effect_material != null:
		effect_material.set_shader_parameter("shading_levels_ready", false)
		for parameter in ["shading_level_0", "shading_level_1", "shading_level_2", "shading_level_3", "shading_level_4"]:
			effect_material.set_shader_parameter(parameter, null)
	var shading_levels: Variant = native_texture.get_meta("native_shading_levels", [])
	if shading_levels is Array:
		(shading_levels as Array).clear()
	# Release the logical media charge after unbinding and clearing references.
	for meta_name in ["native_shading_levels", "native_shading_key", "native_shading_retry", "native_shading_reservation"]:
		if native_texture.has_meta(meta_name):
			native_texture.remove_meta(meta_name)


## A Resource ID identifies an object, not the pixels last uploaded to it.
## Retire the old shader binds immediately; the next projection rebuilds
## against the current image and reacquires the shared media reservation.
func _on_host_native_shading_source_changed(target: WeakRef) -> void:
	var native_texture := target.get_ref() as TextureRect
	if native_texture == null:
		return
	var effect_material := native_texture.get_meta("native_effect_material") as ShaderMaterial if native_texture.has_meta("native_effect_material") else null
	var pending_retry: Array = native_texture.get_meta("native_shading_retry", [])
	_clear_host_native_shading_cache(native_texture, effect_material)
	# No cached pixels exist on an admission refusal. Repeated uploads
	# must not turn its per-source backoff into a retry on every frame.
	if pending_retry.size() == 2:
		native_texture.set_meta("native_shading_retry", pending_retry)


func _begin_host_native_shading(sprite: CsxHostClass.HostSprite) -> Dictionary:
	var codec: Object = ClassDB.instantiate("YzkCodec") if ClassDB.class_exists("YzkCodec") else null
	var width := sprite.texture.get_width()
	var height := sprite.texture.get_height()
	if codec == null or not codec.has_method("begin_shading_levels") or width <= 0 or height <= 0 or width * height > MAX_SHADING_SOURCE_PIXELS:
		return {"ok": false, "error": "Native Shading reservation API or supported source unavailable."}
	var prepared: Dictionary = codec.call("begin_shading_levels", width, height)
	if not prepared.get("ok", false):
		return prepared
	var reservation: RefCounted = prepared["reservation"]
	# Preserve rendered texture readback when possible. A genuine HostSprite
	# also owns its source bitmap; the CPU-only renderer can use it without
	# forging a blank texture or mutating the shared decoded image.
	var source_image: Image = null
	if DisplayServer.get_name() != "headless" or sprite.image == null:
		source_image = sprite.texture.get_image()
	if source_image == null or source_image.is_empty():
		source_image = sprite.image
	if source_image == null or source_image.is_empty() or source_image.get_size() != Vector2i(width, height):
		return {"ok": false, "error": "Native Shading source could not be read."}
	if source_image.get_format() != Image.FORMAT_RGBA8 or source_image.has_mipmaps():
		source_image = source_image.duplicate() as Image
		if source_image == null:
			return {"ok": false, "error": "Could not create the Native Shading staging image."}
		source_image.clear_mipmaps()
		source_image.convert(Image.FORMAT_RGBA8)
	var level_data: Array = reservation.call("build_levels", source_image.get_data())
	source_image = null
	var textures: Array = []
	for bytes: PackedByteArray in level_data:
		var level_image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
		var level_texture := ImageTexture.create_from_image(level_image)
		if level_texture == null:
			textures.clear()
			break
		textures.append(level_texture)
	level_data.clear()
	if textures.size() != 5 or not reservation.call("finish_upload"):
		return {"ok": false, "error": "Native Shading did not stage all five levels."}
	return {"ok": true, "textures": textures, "reservation": reservation}


func _host_native_shading_levels(sprite: CsxHostClass.HostSprite, native_texture: TextureRect, effect_material: ShaderMaterial) -> Array:
	var cache_key := [sprite.texture.get_instance_id()]
	if native_texture.get_meta("native_shading_key", []) == cache_key:
		return native_texture.get_meta("native_shading_levels", [])
	var retry: Array = native_texture.get_meta("native_shading_retry", [])
	var now := Time.get_ticks_msec()
	if retry.size() == 2 and retry[0] == cache_key and now < int(retry[1]):
		return []
	_clear_host_native_shading_cache(native_texture, effect_material)
	var callback := _on_host_native_shading_source_changed.bind(weakref(native_texture))
	sprite.texture.changed.connect(callback)
	native_texture.set_meta("native_shading_watch", [weakref(sprite.texture), callback])
	var result := _begin_host_native_shading(sprite)
	if result.get("busy", false):
		# Leave no completed key or uncharged fallback cache. The active
		# presentation retries on its normal ticks, at most four times/sec.
		native_texture.set_meta("native_shading_retry", [cache_key, now + SHADING_BUDGET_RETRY_MSEC])
		return []
	native_texture.set_meta("native_shading_key", cache_key)
	if not result.get("ok", false):
		native_texture.set_meta("native_shading_levels", [])
		push_warning(str(result.get("error", "Native Shading is unavailable.")))
		return []
	native_texture.set_meta("native_shading_reservation", result["reservation"])
	native_texture.set_meta("native_shading_levels", result["textures"])
	return result["textures"]


func _clear_host_native_effect_material_cache(native_texture: TextureRect) -> void:
	var effect_material: ShaderMaterial = native_texture.get_meta("native_effect_material") as ShaderMaterial if native_texture.has_meta("native_effect_material") else null
	if effect_material != null:
		_clear_shader_material_texture_refs(effect_material)
	_clear_host_native_shading_cache(native_texture, effect_material)
	if native_texture.has_meta("native_effect_material"):
		native_texture.remove_meta("native_effect_material")


func _clear_host_native_cg_tone_material(native_texture: TextureRect) -> void:
	var tone_variant: Variant = native_texture.get_meta("native_cg_tone_material") if native_texture.has_meta("native_cg_tone_material") else null
	if tone_variant is ShaderMaterial:
		var cached_material: ShaderMaterial = tone_variant as ShaderMaterial
		_clear_shader_material_texture_refs(cached_material)
		cached_material.set_shader_parameter("sprite_tile_image", false)
		cached_material.set_shader_parameter("sprite_repeat_scale", Vector2.ONE)
		cached_material.set_shader_parameter("sprite_scroll_uv", Vector2.ZERO)
		if native_texture.material == cached_material:
			native_texture.material = null
	if native_texture.has_meta("native_cg_tone_material"):
		native_texture.remove_meta("native_cg_tone_material")


func _is_current_adv_cg_sprite(sprite: CsxHostClass.HostSprite) -> bool:
	if _projecting_cg_identity != null:
		return _projecting_cg_identity == sprite.get_instance_id()
	if vm == null:
		return false
	var adv: Variant = vm.globals_by_name.get("adv", null)
	if not (adv is CsxVMReader.CsxInstance):
		return false
	return adv.get_field("sprCg") == sprite


func _has_cg_tone() -> bool:
	if tone_material == null or tone_material.shader == null:
		return false
	var mode: Variant = tone_material.get_shader_parameter("filter_mode")
	return tone_material.get_shader_parameter("use_tone_lut") == true or ((mode is int or mode is float) and int(mode) != 0)


func _sync_tone_parameters(material: ShaderMaterial, active: bool) -> void:
	var use_tone_lut: bool = active and tone_material.get_shader_parameter("use_tone_lut") == true
	material.set_shader_parameter("filter_mode", tone_material.get_shader_parameter("filter_mode") if active else 0)
	material.set_shader_parameter("intensity", tone_material.get_shader_parameter("intensity") if active else 1.0)
	material.set_shader_parameter("use_tone_lut", use_tone_lut)
	material.set_shader_parameter("tone_flags", tone_material.get_shader_parameter("tone_flags") if active else 0)
	material.set_shader_parameter("tone_lut", tone_material.get_shader_parameter("tone_lut") if use_tone_lut else null)


func _sync_host_native_cg_tone_material(native_texture: TextureRect, sprite: CsxHostClass.HostSprite, leaf_mask: bool) -> void:
	var cg_tone_material := native_texture.get_meta("native_cg_tone_material") as ShaderMaterial if native_texture.has_meta("native_cg_tone_material") else null
	if cg_tone_material == null:
		cg_tone_material = ShaderMaterial.new()
		cg_tone_material.shader = NATIVE_TONE_SHADER
		native_texture.set_meta("native_cg_tone_material", cg_tone_material)
	_sync_tone_parameters(cg_tone_material, true)
	_sync_cg_tone_sampling(cg_tone_material, sprite, leaf_mask)
	native_texture.material = cg_tone_material


func _sync_native_mesh_tone(mesh: MeshInstance2D, sprite: CsxHostClass.HostSprite, leaf_mask: bool, bind_tone: bool) -> void:
	var material := mesh.material as ShaderMaterial
	if not mesh.visible or not (bind_tone or leaf_mask):
		if material != null:
			_clear_shader_material_texture_refs(material)
		mesh.material = null
		return
	if material == null:
		material = ShaderMaterial.new()
		material.shader = NATIVE_TONE_SHADER
		mesh.material = material
	_sync_tone_parameters(material, bind_tone)
	_sync_cg_tone_sampling(material, sprite, leaf_mask)


func _sync_native_sprite_effect(view: TextureRect, sprite: CsxHostClass.HostSprite, mode: int,
		leaf_mask: bool, bind_tone: bool) -> ShaderMaterial:
	var material := view.get_meta("native_effect_material") as ShaderMaterial if view.has_meta("native_effect_material") else null
	if material == null:
		material = ShaderMaterial.new()
		material.shader = NATIVE_SPRITE_EFFECT_SHADER
		view.set_meta("native_effect_material", material)
	var source_size := Vector2(sprite.texture.get_size())
	var valid_tile := mode == 1 and source_size.x > 0.0 and source_size.y > 0.0
	var tile_scroll: Vector2i = sprite.fields.get("effect_scroll", Vector2i.ZERO)
	material.set_shader_parameter("repeat_scale", Vector2(sprite.get_render_size()) / source_size if valid_tile else Vector2.ONE)
	material.set_shader_parameter("scroll_uv", Vector2(tile_scroll) / source_size if valid_tile else Vector2.ZERO)
	material.set_shader_parameter("effect_mode", mode)
	material.set_shader_parameter("blend_degree", clampi(sprite.blending, 0, 256))
	material.set_shader_parameter("alpha_mask_ready", leaf_mask)
	material.set_shader_parameter("alpha_mask_range", float(sprite.alpha_range))
	material.set_shader_parameter("alpha_mask_blend", float(sprite.blending))
	material.set_shader_parameter("alpha_mask_texture", sprite.alpha_texture if leaf_mask else null)
	material.set_shader_parameter("raster_degree", sprite.blending)
	material.set_shader_parameter("raster_shaking_width", float(sprite.fields.get("effect_shaking_width", 0)))
	material.set_shader_parameter("raster_mesh_size", float(sprite.fields.get("effect_mesh_size", 1)))
	material.set_shader_parameter("raster_frequency", float(sprite.fields.get("effect_frequency", 0)))
	material.set_shader_parameter("raster_transition", bool(sprite.fields.get("effect_transition", false)))
	_sync_tone_parameters(material, bind_tone)
	if (mode == 8 or mode == 9) and view.is_visible_in_tree():
		var levels := _host_native_shading_levels(sprite, view, material)
		material.set_shader_parameter("shading_levels_ready", levels.size() == 5)
		if levels.size() == 5:
			for level in range(5):
				material.set_shader_parameter("shading_level_%d" % level, levels[level])
	else:
		_clear_host_native_shading_cache(view, material)
	view.material = material
	return material


func _host_window_wrapper_renders_sprite(sprite: CsxHostClass.HostSprite, projected_sprites: Variant = null) -> bool:
	if sprite == null or is_title_mode or not story_window_compositor_active:
		return false
	if host_window_layer == null or not host_window_layer.visible:
		return false
	var id := sprite.get_instance_id()
	# Exact membership captured while projecting this very VM state. The
	# standalone entry still resolves live topology, never a stale frame map.
	if not (projected_sprites.has(id) if projected_sprites is Dictionary else _host_window_contains_sprite(sprite)):
		return false
	var wrapper: Control = host_sprite_controls.get(id, null)
	if wrapper == null or not is_instance_valid(wrapper) or not wrapper.is_visible_in_tree():
		return false
	var native_texture: TextureRect = wrapper.get_node_or_null("NativeTexture") as TextureRect
	if native_texture != null and native_texture.texture == sprite.texture and native_texture.is_visible_in_tree():
		return true
	var native_mesh: MeshInstance2D = wrapper.get_node_or_null("NativeMeshWarp") as MeshInstance2D
	if native_mesh != null and native_mesh.texture == sprite.texture and native_mesh.is_visible_in_tree():
		return true
	var native_button: TextureButton = wrapper.get_node_or_null("NativeButton") as TextureButton
	if native_button != null and native_button.is_visible_in_tree():
		for button_texture in [native_button.texture_normal, native_button.texture_pressed, native_button.texture_hover, native_button.texture_disabled, native_button.texture_focused]:
			if button_texture == sprite.texture:
				return true
	return false


func _sync_current_adv_surfaces(projected_sprites: Dictionary) -> void:
	var adv: Variant = vm.globals_by_name.get("adv", null) if vm != null else null
	if adv is CsxVMReader.CsxInstance:
		if not is_title_mode:
			_sync_adv_temp_sprites(adv, projected_sprites)
			_sync_bustup_sprite_views(adv, projected_sprites)
		else:
			if adv_temp_layer != null:
				adv_temp_layer.hide()
			_sync_bustup_sprite_views(null)
		_sync_adv_cg_sprite(adv.get_field("sprCg"), projected_sprites)
	else:
		_sync_bustup_sprite_views(null)
		if not adv_temp_controls.is_empty() or not adv_temp_materials.is_empty():
			_release_adv_temp_renderer_refs()
		if adv_cg_layer != null:
			adv_cg_layer.visible = false
		_release_adv_cg_renderer_refs()


func _set_story_window_compositor_active(active: bool) -> void:
	story_window_compositor_active = active


func _sync_story_background_visibility(live_roots: Variant = null) -> void:
	if bg_rect == null:
		return
	if is_title_mode:
		bg_rect.visible = true
		return
	var covered := story_window_compositor_active and _host_window_has_viewport_surface(live_roots)
	if not covered:
		covered = _adv_cg_surface_covers_viewport()
	bg_rect.visible = not covered


func _adv_cg_surface_covers_viewport() -> bool:
	if (adv_cg_layer == null or not adv_cg_layer.visible or adv_cg_canvas == null
		or adv_cg_rect == null or not adv_cg_rect.visible or adv_cg_rect.texture == null
		or host_window_canvas == null):
		return false
	if vm == null:
		return false
	var adv: Variant = vm.globals_by_name.get("adv", null)
	if not adv is CsxVMReader.CsxInstance:
		return false
	var sprite_value: Variant = adv.get_field("sprCg")
	if not sprite_value is CsxHostClass.HostSprite:
		return false
	var sprite: CsxHostClass.HostSprite = sprite_value as CsxHostClass.HostSprite
	if sprite.blending != 0:
		return false
	if not _host_sprite_has_opaque_surface(sprite):
		return false
	var viewport_rect := Rect2(Vector2.ZERO, host_window_canvas.size)
	var inverse: Variant = _native_canvas_inverse_or_null()
	if inverse == null:
		return false
	var local_to_canvas: Transform2D = inverse * adv_cg_rect.get_global_transform_with_canvas()
	return _transformed_rect_covers_rect(local_to_canvas, Rect2(Vector2.ZERO, adv_cg_rect.size), viewport_rect)


func _host_window_has_viewport_surface(live_roots: Variant = null) -> bool:
	if host_window_canvas == null:
		return false
	if live_roots == null:
		if vm == null or vm.data_vars.size() <= 4:
			return false
		var window: Variant = vm.data_vars[4].get("value", null)
		if not window is CsxHostClass.HostWindow:
			return false
		live_roots = window.root_sprites
	var inverse: Variant = _native_canvas_inverse_or_null()
	if inverse == null:
		return false
	var viewport_rect := Rect2(Vector2.ZERO, host_window_canvas.size)
	var canvas_inverse: Transform2D = inverse
	for sprite: CsxHostClass.HostSprite in live_roots:
		if _host_sprite_covers_viewport(sprite, viewport_rect, canvas_inverse):
			return true
	return false


func _native_canvas_inverse_or_null() -> Variant:
	if host_window_canvas == null or not NativeRenderGeometry.has_finite_area(Rect2(Vector2.ZERO, host_window_canvas.size)):
		return null
	return NativeRenderGeometry.inverse_or_null(host_window_canvas.get_global_transform_with_canvas())


static func _host_sprite_has_group_mask(sprite: CsxHostClass.HostSprite) -> bool:
	return not sprite.children.is_empty() and sprite.alpha_texture != null and sprite.alpha_range > 0 and sprite.alpha_range < 256


func _host_sprite_covers_viewport(
	sprite: CsxHostClass.HostSprite,
	viewport_rect: Rect2,
	canvas_inverse: Transform2D,
	parent_visible: bool = true,
	parent_opacity: float = 1.0
) -> bool:
	var wrapper: Control = host_sprite_controls.get(sprite.get_instance_id(), null)
	var wrapper_valid := wrapper != null and is_instance_valid(wrapper)
	var visible_in_tree := parent_visible and sprite.is_visible and wrapper_valid and wrapper.visible
	var opacity := parent_opacity * (1.0 - clampf(float(sprite.transparency) / 256.0, 0.0, 1.0))
	# Child visibility inherits false and opacity can only fall further.
	# No descendant of a nonqualifying ancestor can prove opaque coverage.
	if not visible_in_tree or opacity < 0.9999:
		return false
	# A group can punch holes in even an opaque descendant. Keep checking
	# the actual projected mask until its retirement has been published.
	if _host_sprite_has_group_mask(sprite) or (wrapper_valid and wrapper.has_meta(NativeGroupMask.MATERIAL_KEY)):
		return false
	if wrapper_valid and wrapper.clip_contents:
		# No child can cover what its ancestor has already clipped away.
		var clip_to_canvas := canvas_inverse * wrapper.get_global_transform_with_canvas()
		if not _transformed_rect_covers_rect(clip_to_canvas, Rect2(Vector2.ZERO, wrapper.size), viewport_rect):
			return false
	if sprite.blending == 0:
		var local_rect := Rect2(Vector2.ZERO, wrapper.size)
		var local_to_canvas := canvas_inverse * wrapper.get_global_transform_with_canvas()
		if (_transformed_rect_covers_rect(local_to_canvas, local_rect, viewport_rect)
			and _host_sprite_has_opaque_surface(sprite)):
			return true
	for child: CsxHostClass.HostSprite in sprite.children:
		if _host_sprite_covers_viewport(child, viewport_rect, canvas_inverse, visible_in_tree, opacity):
			return true
	return false


func _cg_tone_preserves_opaque_sample() -> bool:
	if tone_material == null or tone_material.get_shader_parameter("use_tone_lut") != true:
		return true
	# Nearest Tone lookup maps input alpha=255 to the last entry. Only the
	# immutable table actually published by HostToneFilter is known here.
	# Unknown LUTs cannot prove opaque coverage. No GPU readback per frame.
	var lut := tone_material.get_shader_parameter("tone_lut") as Texture2D
	return lut != null and _cg_coverage_lut != null and _cg_coverage_lut.get_ref() == lut and _cg_coverage_preserves_opaque


func _host_sprite_has_opaque_surface(sprite: CsxHostClass.HostSprite) -> bool:
	if _is_current_adv_cg_sprite(sprite) and not _cg_tone_preserves_opaque_sample():
		return false
	# These effects change the drawn geometry/sampling; an opaque source and
	# a full rectangular wrapper no longer prove opaque viewport coverage.
	if sprite.fields.get("effect_type", "") in ["MeshWarp", "RasterScroll", "WaveCircle"]:
		return false
	if sprite.transparency != 0 or (sprite.alpha_texture != null and sprite.alpha_range > 0 and sprite.alpha_range < 256):
		return false
	if sprite.is_button:
		var button_textures: Array[Texture2D] = [
			sprite.btn_normal_tex if sprite.btn_normal_tex != null else sprite.texture,
			sprite.btn_focus_tex,
			sprite.btn_pushed_tex,
			sprite.btn_disabled_tex,
		]
		for art in sprite.button_extra_textures.values():
			if art is Texture2D:
				button_textures.append(art)
		for texture: Texture2D in button_textures:
			if texture == null or not _texture_is_opaque(texture):
				return false
		return true
	if sprite.texture != null:
		# Updates to an attached resource can reach image pixels before
		# rendering-server readback. Prefer the exact host source when known.
		var resource := sprite.attached_resource
		if resource != null and resource.texture == sprite.texture and resource.image == sprite.image:
			return _texture_is_opaque(sprite.texture, resource.image)
		return _texture_is_opaque(sprite.texture)
	return sprite.has_visible_back_fill()


func _texture_is_opaque(texture: Texture2D, source_image: Image = null) -> bool:
	var texture_id := texture.get_instance_id()
	var cached: Dictionary = host_texture_opacity_cache.get(texture_id, {})
	var cached_ref: Variant = cached.get("texture_ref", null)
	var image_ref: Variant = cached.get("image_ref", null)
	if cached_ref is WeakRef and cached_ref.get_ref() == texture:
		if source_image == null or (image_ref is WeakRef and image_ref.get_ref() == source_image):
			return bool(cached.get("opaque", false))
	host_texture_opacity_cache_sweep_ticks += 1
	if host_texture_opacity_cache_sweep_ticks >= 64:
		host_texture_opacity_cache_sweep_ticks = 0
		_prune_host_texture_opacity_cache()
	var image := source_image if source_image != null else texture.get_image()
	var opaque := image != null and not image.is_empty() and image.detect_alpha() == Image.ALPHA_NONE
	host_texture_opacity_cache[texture_id] = {
		"texture_ref": weakref(texture),
		"image_ref": weakref(source_image) if source_image != null else null,
		"opaque": opaque,
	}
	var invalidate := _invalidate_host_texture_opacity.bind(texture_id)
	if not texture.changed.is_connected(invalidate):
		texture.changed.connect(invalidate, CONNECT_ONE_SHOT)
	return opaque


func _invalidate_host_texture_opacity(texture_id: int) -> void:
	host_texture_opacity_cache.erase(texture_id)


func _prune_host_texture_opacity_cache() -> void:
	for texture_id in host_texture_opacity_cache.keys():
		var entry: Dictionary = host_texture_opacity_cache.get(texture_id, {})
		var texture_ref: Variant = entry.get("texture_ref", null)
		if not texture_ref is WeakRef or texture_ref.get_ref() == null:
			host_texture_opacity_cache.erase(texture_id)


static func _transformed_rect_covers_rect(
	local_to_target: Transform2D,
	local_rect: Rect2,
	target_rect: Rect2
) -> bool:
	if not NativeRenderGeometry.has_finite_area(local_rect) or not NativeRenderGeometry.has_finite_area(target_rect):
		return false
	var inverse: Variant = NativeRenderGeometry.inverse_or_null(local_to_target, 0.000001)
	if inverse == null:
		return false
	var target_to_local: Transform2D = inverse
	var local_end := local_rect.position + local_rect.size
	var epsilon := 0.01
	for target_corner in [
		target_rect.position,
		target_rect.position + Vector2(target_rect.size.x, 0.0),
		target_rect.position + target_rect.size,
		target_rect.position + Vector2(0.0, target_rect.size.y),
	]:
		var local_corner: Vector2 = target_to_local * target_corner
		if (not local_corner.is_finite() or local_corner.x < local_rect.position.x - epsilon or local_corner.x > local_end.x + epsilon
			or local_corner.y < local_rect.position.y - epsilon or local_corner.y > local_end.y + epsilon):
			return false
	return true


var _mouse_mode_before_native_window := -1
var _native_cursor_mouse_mode := -1


func _sync_native_cursor_visibility() -> void:
	var cursor_window := vm.native_ui_host_window() if vm != null and not runtime_shutdown else null
	var requested_mode := -1
	if cursor_window != null and cursor_window.host == host:
		requested_mode = Input.MOUSE_MODE_VISIBLE if cursor_window.cursor_visible else Input.MOUSE_MODE_HIDDEN
	if requested_mode == _native_cursor_mouse_mode:
		return
	_native_cursor_mouse_mode = requested_mode
	if DisplayServer.get_name() == "headless":
		return
	if requested_mode < 0:
		if _mouse_mode_before_native_window >= 0:
			Input.mouse_mode = _mouse_mode_before_native_window as Input.MouseMode
			_mouse_mode_before_native_window = -1
		return
	if _mouse_mode_before_native_window < 0:
		_mouse_mode_before_native_window = Input.mouse_mode
	Input.mouse_mode = requested_mode as Input.MouseMode


func _get_host_cursor_position() -> Vector2i:
	return NativeCanvasLayout.cursor_from_fit(_native_canvas_layout(), get_global_mouse_position())


const NativeSpritePaintCache = preload("res://scripts/native_sprite_paint_cache.gd")


func _sync_host_sprite_children(sprites: Array, parent: Control, seen: Dictionary, filter_title_depth: bool, ancestors_enabled: bool = true, modal_surfaces: Array[CsxHostClass.HostSprite] = [], inside_modal: bool = false, native_surface_has_input: bool = true, front_window_modal: Variant = null) -> void:
	# Keep painting and mouse hit order consistent with the source depth.
	var count := sprites.size()
	var indices: Array[int] = []
	if count > 1:
		var paint_order := parent.get_meta("native_paint_order") as NativeSpritePaintCache if parent.has_meta("native_paint_order") else null
		if paint_order == null:
			paint_order = NativeSpritePaintCache.new()
			parent.set_meta("native_paint_order", paint_order)
		indices = paint_order.indices_for(sprites)
	elif parent.has_meta("native_paint_order"):
		parent.remove_meta("native_paint_order")
	if count == 0:
		return
	var next_index := parent.get_child_count()
	# Renderer-local back/text/mesh nodes can shift independently of Host
	# attachments. Locate the first actual wrapper without an array copy.
	for index in next_index:
		if parent.get_child(index).has_meta("native_sprite_id"):
			next_index = index
			break
	for index in count:
		var sprite: CsxHostClass.HostSprite = sprites[indices[index] if count > 1 else index]
		_sync_host_sprite(sprite, parent, seen, filter_title_depth, ancestors_enabled, modal_surfaces, inside_modal, native_surface_has_input)
		var wrapper: Control = host_sprite_controls[sprite.get_instance_id()]
		var outer := NativeAffineControl.carrier(wrapper)
		if outer.get_index() != next_index:
			parent.move_child(outer, next_index)
		next_index += 1


func _sync_host_sprite(sprite: CsxHostClass.HostSprite, parent: Control, seen: Dictionary, filter_title_depth: bool, ancestors_enabled: bool = true, modal_surfaces: Array[CsxHostClass.HostSprite] = [], inside_modal: bool = false, native_surface_has_input: bool = true) -> void:
	var enters_modal := not inside_modal and modal_surfaces.has(sprite)
	var tree_enabled := ancestors_enabled and sprite.is_locally_input_enabled()
	if enters_modal:
		tree_enabled = native_surface_has_input and NativeUiModal.accepts_input(sprite, sprite)
	var modal_allows := modal_surfaces.is_empty() or inside_modal or enters_modal
	var input_enabled := tree_enabled and modal_allows
	var instance_id := sprite.get_instance_id()
	seen[instance_id] = true
	var wrapper: Control = host_sprite_controls.get(instance_id, null)
	if wrapper == null or not is_instance_valid(wrapper):
		wrapper = Control.new()
		wrapper.name = "NativeSprite_%d" % sprite.sprite_id
		wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrapper.z_as_relative = true
		wrapper.set_meta("native_sprite_id", instance_id)
		host_sprite_controls[instance_id] = wrapper
		var back_color_rect := ColorRect.new()
		back_color_rect.name = "NativeBackColor"
		back_color_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		back_color_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrapper.add_child(back_color_rect)
		var label := RichTextLabel.new()
		label.name = "NativeText"
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_font_size_override("normal_font_size", 13)
		label.add_theme_color_override("default_color", Color(1, 1, 1, 0.86))
		label.bbcode_enabled = false
		label.scroll_active = false
		label.fit_content = false
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrapper.add_child(label)
		parent.add_child(wrapper)

	else:
		var outer := NativeAffineControl.carrier(wrapper)
		if outer.get_parent() != parent:
			outer.reparent(parent, false)
			wrapper.remove_meta("native_simple_projection")
	if not _simple_sprite_projection_unchanged(wrapper, sprite, filter_title_depth, input_enabled):
		_apply_host_sprite_projection(wrapper, sprite, parent == host_window_canvas, filter_title_depth, input_enabled)
	# Topology/order and picked-surface ownership must still be reconciled when
	# a local view is unchanged: source arrays can mutate in place during a load.
	if not sprite.children.is_empty():
		_sync_host_sprite_children(sprite.children, wrapper, seen, filter_title_depth, tree_enabled, modal_surfaces, modal_allows, native_surface_has_input)
	elif wrapper.has_meta("native_paint_order"):
		wrapper.remove_meta("native_paint_order")


func _simple_sprite_projection_unchanged(wrapper: Control, sprite: CsxHostClass.HostSprite, filter_title_depth: bool, input_enabled: bool) -> bool:
	# These paths can depend on nested mutable shader/skin metadata, global
	# tone or active animation. Keep them live. Native Title and Gallery
	# use the same simple projection and input contract as Story.
	if (wrapper.has_meta(NativeGroupMask.MATERIAL_KEY)
		or filter_title_depth
		or not str(sprite.fields.get("effect_type", "")).is_empty()
		or sprite.alpha_texture != null
		or (sprite.message_pending and sprite.message_fade_ms > 0)
		or sprite.fields.get("control_type", "") == "scroll_bar"
		# A CG without active Tone has no extra state beyond the simple view.
		# While Tone is live this cache is erased, so its retirement publishes.
		or (_is_current_adv_cg_sprite(sprite) and _has_cg_tone())):
		wrapper.remove_meta("native_simple_projection")
		return false
	# Compare values rather than a hash/dirty flag: public HostSprite members
	# and nested message_style may change through a direct save restore.
	# Take texture IDs, not references, so retired controls retain no assets.
	var key := [
		sprite.position, sprite.rev_center, sprite.magnification, sprite.rotation_degrees, sprite.get_crossing_angle(),
		sprite.get_sprite_geometry_flags(), sprite.size,
		sprite.is_visible, sprite.transparency, sprite.has_visible_back_fill(), sprite.back_color,
		sprite.text_content, sprite.is_message_sprite, sprite.font_bordering, _projection_texture_id(sprite.texture),
		sprite.is_button,
	]
	if sprite.is_message_sprite:
		key.append_array([sprite.message_visible_count, sprite.message_paint_revision, sprite.message_origin])
	if sprite.is_button:
		key.append_array([
			input_enabled, sprite.btn_state, sprite.has_window_focus, sprite.is_button_checked(), last_host_input_was_pointer,
			_projection_texture_id(sprite.btn_normal_tex), _projection_texture_id(sprite.btn_focus_tex),
			_projection_texture_id(sprite.btn_pushed_tex), _projection_texture_id(sprite.btn_disabled_tex),
			_projection_texture_id(sprite.button_extra_textures.get("pushed_focus")),
			_projection_texture_id(sprite.button_extra_textures.get("push_disabled")),
			_projection_texture_id(sprite.button_extra_textures.get("active_pushed")),
			sprite.is_enabled, bool(sprite.fields.get("form_button_backplate", false)),
		])
	var previous: Array = wrapper.get_meta("native_simple_projection", [])
	if previous.size() == 2 and previous[0] == key and previous[1] == sprite.message_style:
		return true
	wrapper.set_meta("native_simple_projection", [key, sprite.message_style.duplicate(true)])
	return false


static func _projection_texture_id(texture: Texture2D) -> int:
	return texture.get_instance_id() if texture != null else 0


func _apply_affine_sprite_control(view: Control, sprite: CsxHostClass.HostSprite, offset: Vector2 = Vector2.ZERO) -> bool:
	return NativeAffineControl.apply(view, sprite.get_sprite_local_transform(), sprite.rotation_degrees,
		sprite.magnification, Vector2(sprite.rev_center), sprite.get_crossing_angle(), offset)


func _apply_host_sprite_projection(wrapper: Control, sprite: CsxHostClass.HostSprite, _is_root: bool, _filter_title_depth: bool, input_enabled: bool) -> void:
	var current_effect_type := str(sprite.fields.get("effect_type", ""))
	var raster_width := maxi(0, int(sprite.fields.get("effect_shaking_width", 0))) if current_effect_type == "RasterScroll" else 0
	if not _apply_affine_sprite_control(wrapper, sprite, Vector2(-raster_width, 0)):
		# Do not publish a singular or nonfinite transform to Godot.
		wrapper.hide()
		return
	_sync_host_sprite_surface(wrapper, sprite)
	var display_text := sprite.display_text()
	var fallback_size := Vector2(72, 22) if not display_text.is_empty() else Vector2.ZERO
	if sprite.is_button:
		fallback_size = Vector2(127, 24)
	elif sprite.fields.get("control_type", "") == "scroll_bar":
		var axis := str(sprite.fields.get("scroll_axis", "horz"))
		fallback_size = Vector2(160, 18) if axis == "horz" else Vector2(18, 160)
	var render_size := sprite.get_render_size()
	wrapper.size = Vector2(render_size) if render_size.x > 0 and render_size.y > 0 else fallback_size
	if raster_width > 0:
		wrapper.size.x += raster_width * 2
	if sprite.fields.get("control_type", "") == "scroll_bar":
		wrapper.size = NativeScrollView.form_size(sprite)
	var native_back_color: ColorRect = wrapper.get_node_or_null("NativeBackColor")
	if native_back_color != null:
		native_back_color.visible = sprite.has_visible_back_fill()
		native_back_color.color = NativeBitmapCompositor.packed_rgb(sprite.back_color)
	wrapper.visible = sprite.is_visible
	wrapper.modulate.a = NativeBitmapCompositor.opacity_for_transparency(sprite.transparency)
	var group_mask := _host_sprite_has_group_mask(sprite)
	NativeGroupMask.apply(wrapper, sprite.alpha_texture if group_mask else null, wrapper.size, sprite.alpha_range, sprite.blending)
	var native_button: TextureButton = wrapper.get_node_or_null("NativeButton")
	if native_button != null:
		NativeButtonView.apply(native_button, sprite, input_enabled, last_host_input_was_pointer)
	var native_texture: TextureRect = wrapper.get_node_or_null("NativeTexture")
	if native_texture != null:
		native_texture.texture = sprite.texture
		var is_mesh_warp := str(sprite.fields.get("effect_type", "")) == "MeshWarp" and sprite.texture != null
		native_texture.visible = sprite.texture != null and not is_mesh_warp
		var native_mesh: MeshInstance2D = wrapper.get_node_or_null("NativeMeshWarp")
		if is_mesh_warp:
			if native_mesh == null:
				native_mesh = MeshInstance2D.new()
				native_mesh.name = "NativeMeshWarp"
				wrapper.add_child(native_mesh)
				# The mesh replaces the hidden texture, never the text/child layer.
				wrapper.move_child(native_mesh, native_texture.get_index() + 1)
			var mesh_state := [int(sprite.fields.get("effect_render_revision", 0)), sprite.blending, sprite.size, sprite.texture.get_instance_id()]
			if native_mesh.get_meta("mesh_state", []) != mesh_state:
				native_mesh.mesh = _build_native_mesh_warp(sprite)
				native_mesh.set_meta("mesh_state", mesh_state)
			native_mesh.texture = sprite.texture
			native_mesh.visible = native_mesh.mesh != null
			native_mesh.modulate.a = _native_mesh_warp_opacity(sprite)
		elif native_mesh != null and native_mesh.has_meta("mesh_state"):
			# Keep the stable view slot, but retire GPU/mesh references at
			# deactivation, not only when the containing sprite detaches.
			_release_host_sprite_renderer_refs(native_mesh)
			native_mesh.remove_meta("mesh_state")
		var effect_type := str(sprite.fields.get("effect_type", ""))
		var effect_mode := int(NATIVE_SPRITE_EFFECTS.get(effect_type, 0))
		var leaf_mask := not group_mask and sprite.alpha_texture != null and sprite.alpha_range > 0 and sprite.alpha_range < 256 and sprite.texture != null
		var bind_tone := _is_current_adv_cg_sprite(sprite) and _has_cg_tone()
		if is_mesh_warp:
			_sync_native_mesh_tone(native_mesh, sprite, leaf_mask, bind_tone)
		var textured := native_texture.visible
		var use_simple_tone := textured and bind_tone and effect_mode <= 1
		if textured and not use_simple_tone and (effect_mode > 0 or leaf_mask):
			_sync_native_sprite_effect(native_texture, sprite, effect_mode, leaf_mask, bind_tone)
		else:
			native_texture.material = null
			# Reuse the empty per-surface material after an effect toggle,
			# but do not retain its LUT, mask, Shading textures or charge.
			if native_texture.has_meta("native_effect_material"):
				var retired: ShaderMaterial = native_texture.get_meta("native_effect_material")
				_clear_shader_material_texture_refs(retired)
				_clear_host_native_shading_cache(native_texture, retired)
		if use_simple_tone:
			_sync_host_native_cg_tone_material(native_texture, sprite, leaf_mask)
		else:
			_clear_host_native_cg_tone_material(native_texture)
	var native_scroll := wrapper.get_node_or_null("NativeScroll") as Slider
	var scroll_art := wrapper.get_node_or_null("NativeScrollArt") as NativeScrollView
	if native_scroll != null and scroll_art != null:
		scroll_art.apply(native_scroll, sprite, input_enabled, last_host_input_was_pointer,
			_native_scroll_retiring(sprite))
	var native_label: RichTextLabel = wrapper.get_node_or_null("NativeText")
	if native_label != null:
		_sync_retained_message_runs(wrapper, sprite, native_label)
		if sprite.is_message_sprite:
			native_label.position = Vector2(sprite.message_origin)
			native_label.size = (wrapper.size - native_label.position).max(Vector2.ONE)
			native_label.bbcode_enabled = true
			native_label.text = _format_host_message(sprite, native_label)
			native_label.visible_characters = sprite.message_visible_count
		else:
			native_label.position = Vector2.ZERO
			native_label.size = wrapper.size
			native_label.bbcode_enabled = false
			native_label.text = display_text
			native_label.visible_characters = -1
		native_label.visible = not display_text.is_empty()
		var displayed_style := sprite.display_message_style()
		var native_style_state := {"style": displayed_style, "border": sprite.font_bordering, "font_revision": FontProfile.revision()}
		if native_label.get_meta("message_style_state", {}) != native_style_state:
			NativeTextStyle.apply(native_label, displayed_style, sprite.font_bordering)
			native_label.set_meta("message_style_state", {"style": displayed_style.duplicate(true), "border": sprite.font_bordering, "font_revision": FontProfile.revision()})
		var reveal := Vector3.ZERO
		if sprite.is_message_sprite and sprite.message_pending:
			reveal = Vector3(sprite.message_elapsed_ms, sprite.message_char_speed_ms, sprite.message_fade_ms)
		NativeGlyphText.bind(native_label, display_text, displayed_style, sprite.font_bordering,
			sprite.message_visible_count if sprite.is_message_sprite else -1, reveal, sprite.is_message_sprite)




func _native_scroll_retiring(sprite: CsxHostClass.HostSprite) -> bool:
	var frame = _native_cancel_visual_frame.get_ref() if _native_cancel_visual_frame != null else null
	if frame != null and vm != null and frame == vm.front_native_modal_frame():
		return true
	var ancestor := sprite
	while ancestor != null:
		if ancestor.has_window_exit_input_guard() or (ancestor.is_activating and ancestor.activation_fade_enabled
			and ancestor.activation_action_type == 0 and ancestor.activation_end_alpha >= 256):
			return true
		ancestor = ancestor.parent_sprite
	return false


func _sync_retained_message_runs(wrapper: Control, sprite: CsxHostClass.HostSprite, current: RichTextLabel) -> void:
	var group := wrapper.get_node_or_null("NativeTextRuns") as Control
	if not sprite.is_message_sprite or sprite.message_retained_runs.is_empty():
		if group != null:
			wrapper.remove_child(group)
			group.queue_free()
		return
	var layout_key := [sprite.message_paint_revision, wrapper.size]
	if group != null and group.get_meta("layout_key", []) == layout_key:
		return
	if group == null:
		group = Control.new()
		group.name = "NativeTextRuns"
		group.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrapper.add_child(group)
		wrapper.move_child(group, current.get_index())
	# Preserve the overlapping suffix when the Host evicts old immutable
	# positioned runs. For restored data, reuse labels positionally instead.
	for i in _retained_run_tail(group, sprite.message_retained_runs):
		var retired := group.get_child(0)
		group.remove_child(retired)
		retired.queue_free()
	for i in sprite.message_retained_runs.size():
		var run: Dictionary = sprite.message_retained_runs[i]
		var label := group.get_child(i) as RichTextLabel if i < group.get_child_count() else null
		if label == null:
			label = RichTextLabel.new()
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			label.scroll_active = false
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			group.add_child(label)
		# Identical text and theme overrides need not trigger reshaping.
		var position := Vector2(run.origin)
		var available := (wrapper.size - position).max(Vector2.ONE)
		if label.position != position:
			label.position = position
		if label.size != available:
			label.size = available
		var text := str(run.content)
		if label.text != text:
			label.text = text
		var style_state := [run.style, run.border, FontProfile.revision()]
		if label.get_meta("native_run_style", []) != style_state:
			NativeTextStyle.apply(label, run.style, run.border)
			label.set_meta("native_run_style", [run.style.duplicate(true), run.border])
		NativeGlyphText.bind(label, text, run.style, run.border, -1, Vector3.ZERO, true)
		label.set_meta("native_run_source", run)
	while group.get_child_count() > sprite.message_retained_runs.size():
		var retired := group.get_child(group.get_child_count() - 1)
		group.remove_child(retired)
		retired.queue_free()
	group.set_meta("layout_key", layout_key)


func _retained_run_tail(group: Control, runs: Array[Dictionary]) -> int:
	var count := group.get_child_count()
	for offset in count:
		if not is_same(group.get_child(offset).get_meta("native_run_source", {}), runs[0]):
			continue
		if count - offset > runs.size():
			return 0
		for i in range(1, count - offset):
			if not is_same(group.get_child(i + offset).get_meta("native_run_source", {}), runs[i]):
				return 0
		return offset
	return 0



## Change the owned input/visual control, not the sprite wrapper or its
## subtree. A staged restore may change kind while retaining HostSprite ID.
func _sync_host_sprite_surface(wrapper: Control, sprite: CsxHostClass.HostSprite) -> void:
	var kind: StringName = &"texture"
	if sprite.is_button:
		kind = &"button"
	elif sprite.fields.get("control_type", "") == "scroll_bar":
		kind = &"scroll_vert" if str(sprite.fields.get("scroll_axis", "horz")) == "vert" else &"scroll_horz"
	if wrapper.get_meta("native_projection_kind", &"") == kind:
		return
	for node_name in ["NativeTexture", "NativeMeshWarp", "NativeButton", "NativeScroll", "NativeScrollArt"]:
		var previous := wrapper.get_node_or_null(node_name)
		if previous != null:
			_release_host_sprite_renderer_refs(previous)
			wrapper.remove_child(previous)
			previous.queue_free()
	var surface: Control
	match kind:
		&"button":
			var button := NativeSpriteButton.new()
			button.sprite_ref = weakref(sprite)
			button.name = "NativeButton"
			button.ignore_texture_size = true
			button.stretch_mode = TextureButton.STRETCH_SCALE
			button.focus_mode = Control.FOCUS_ALL
			button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			button.pressed.connect(_on_host_sprite_button_ref_pressed.bind(button.sprite_ref))
			button.focus_entered.connect(_on_host_sprite_focus_ref_entered.bind(button.sprite_ref))
			surface = button
		&"scroll_horz", &"scroll_vert":
			var scroll: Slider = VSlider.new() if kind == &"scroll_vert" else HSlider.new()
			scroll.name = "NativeScroll"
			# The authored rail direction is not localized by Android.
			scroll.layout_direction = Control.LAYOUT_DIRECTION_LTR
			scroll.step = 1.0
			scroll.focus_mode = Control.FOCUS_ALL
			scroll.mouse_filter = Control.MOUSE_FILTER_STOP
			var sprite_ref: WeakRef = weakref(sprite)
			scroll.value_changed.connect(_on_native_scroll_ref_changed.bind(sprite_ref))
			scroll.focus_entered.connect(_on_host_sprite_focus_ref_entered.bind(sprite_ref))
			scroll.drag_started.connect(func(): scroll.set_meta("native_drag_active", true))
			scroll.drag_ended.connect(func(_changed: bool): scroll.set_meta("native_drag_active", false))
			var scroll_art := NativeScrollView.new()
			scroll_art.name = "NativeScrollArt"
			scroll_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
			scroll_art.apply_input_skin(scroll)
			scroll.gui_input.connect(scroll_art.handle_touch_input.bind(scroll))
			wrapper.add_child(scroll_art)
			wrapper.move_child(scroll_art, 1)
			surface = scroll
		_:
			var texture_rect := TextureRect.new()
			texture_rect.name = "NativeTexture"
			texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			texture_rect.stretch_mode = TextureRect.STRETCH_SCALE
			texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			surface = texture_rect
	# Preserve painting/mouse ordering around the background, label and all
	# subsequent child wrappers. Their geometry/ownership is unchanged.
	if not surface is Slider:
		surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	wrapper.add_child(surface)
	wrapper.move_child(surface, 1)
	wrapper.set_meta("native_projection_kind", kind)


func _format_host_message(sprite: CsxHostClass.HostSprite, label: RichTextLabel) -> String:
	var content := _escape_native_message_brackets(sprite.display_text())
	if sprite.message_pending and sprite.message_fade_ms > 0:
		var fade_effect: NativeMessageFadeEffect
		for effect: RichTextEffect in label.custom_effects:
			if effect is NativeMessageFadeEffect:
				fade_effect = effect
				break
		if fade_effect == null:
			fade_effect = NativeMessageFadeEffect.new()
			label.install_effect(fade_effect)
		fade_effect.follow_host_message(sprite)
		return "[native_fade interval_ms=%d fade_ms=%d]%s[/native_fade]" % [sprite.message_char_speed_ms, sprite.message_fade_ms, content]
	if not label.custom_effects.is_empty():
		label.custom_effects = []
		label.reload_effects()
	return content


func _native_stack_contains(function_name: String) -> bool:
	if vm == null:
		return false
	for frame: Variant in vm.call_stack:
		if frame.name == function_name:
			return true
	return false


# EntisGLS3 ECSSuperSprite::draw_MeshTransformation uses integer
# transparency in 1/256 units, separate from the pose interpolation.
@warning_ignore("integer_division")
func _native_mesh_warp_opacity(sprite: CsxHostClass.HostSprite) -> float:
	if not bool(sprite.fields.get("effect_transition", false)):
		return 1.0
	var degree := clampi(sprite.blending, 0, 256)
	return NativeBitmapCompositor.opacity_for_transparency(degree * degree / 256)


@warning_ignore("integer_division")
func _build_native_mesh_warp(sprite: CsxHostClass.HostSprite) -> ArrayMesh:
	var frames: Array = sprite.fields.get("effect_mesh_frames", [])
	var base: PackedVector2Array = sprite.fields.get("effect_mesh_base", PackedVector2Array())
	var cells_x := int(sprite.fields.get("effect_mesh_width", 0))
	var cells_y := int(sprite.fields.get("effect_mesh_height", 0))
	if frames.is_empty() or base.is_empty() or cells_x <= 0 or cells_y <= 0:
		return null
	var frame_index := 0
	var frame_blend := 0.0
	if frames.size() > 1:
		# The SDK truncates the interval separately from pose selection.
		# A 4-pose warp therefore settles briefly on each pose before the
		# next interval begins. Do not use a continuous normalized lerp.
		var degree := clampi(sprite.blending, 0, 256)
		var intervals := frames.size() - 1
		var interval := 256 / intervals
		frame_index = degree * intervals / 256
		if frame_index < intervals and interval > 0:
			frame_blend = minf(float(degree - frame_index * interval) / float(interval), 1.0)
	var current_frame: PackedVector2Array = frames[frame_index]
	var has_next_frame := frame_index < frames.size() - 1
	var next_frame: PackedVector2Array = frames[frame_index + 1] if has_next_frame else current_frame
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	vertices.resize(base.size())
	uvs.resize(base.size())
	var texture_size := Vector2(sprite.texture.get_size())
	for i in range(base.size()):
		var point := current_frame[i]
		if has_next_frame:
			# SDK vectors store binary32 after subtraction and multiplication,
			# but multiply those deltas by the binary64 phase. Vector2.lerp
			# first narrows its weight to real_t on the standard Godot build.
			var delta := next_frame[i] - point
			point += Vector2(delta.x * frame_blend, delta.y * frame_blend)
		# The completion endpoint holds the authored last pose; do not
		# read any successor for it, even if the interval rounds down.
		vertices[i] = Vector3(point.x, point.y, 0.0)
		uvs[i] = Vector2(base[i].x / maxf(1.0, texture_size.x), base[i].y / maxf(1.0, texture_size.y))
	var indices := PackedInt32Array()
	indices.resize(cells_x * cells_y * 6)
	var write_index := 0
	var row_width := cells_x + 1
	for row in range(1, cells_y + 1):
		for column in range(1, cells_x + 1):
			var top_left := (row - 1) * row_width + column - 1
			var top_right := top_left + 1
			var bottom_left := row * row_width + column - 1
			var bottom_right := bottom_left + 1
			indices[write_index] = top_left
			indices[write_index + 1] = top_right
			indices[write_index + 2] = bottom_left
			indices[write_index + 3] = bottom_right
			indices[write_index + 4] = top_right
			indices[write_index + 5] = bottom_left
			write_index += 6
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Display controls observe a source owned by CSX or by an authored host
# surface. Their signal connections must not keep a retired sprite alive.
func _on_native_scroll_ref_changed(value: float, sprite_ref: WeakRef) -> void:
	var sprite := sprite_ref.get_ref() as CsxHostClass.HostSprite
	if sprite != null:
		_on_native_scroll_changed(value, sprite)


func _on_host_sprite_focus_ref_entered(sprite_ref: WeakRef) -> void:
	var sprite := sprite_ref.get_ref() as CsxHostClass.HostSprite
	if sprite != null:
		_on_host_sprite_focus_entered(sprite)


func _on_host_sprite_button_ref_pressed(sprite_ref: WeakRef) -> void:
	var sprite := sprite_ref.get_ref() as CsxHostClass.HostSprite
	if sprite != null:
		_on_host_sprite_button_pressed(sprite)


func _on_native_scroll_changed(value: float, sprite: CsxHostClass.HostSprite) -> void:
	if not _can_deliver_native_sprite_input(sprite) or _native_scroll_retiring(sprite):
		return
	var axis := str(sprite.fields.get("scroll_axis", "horz"))
	var maximum := maxi(0, int(sprite.fields.get("scroll_%s_range" % axis, 256)))
	var position := NativeScrollView.flip_vertical_value(int(round(value)), maximum, axis == "vert")
	sprite.fields["scroll_%s_pos" % axis] = position
	var id := str(sprite.fields.get("form_item_id", ""))
	if host != null and not id.is_empty():
		var accepted := runtime_kernel.submit_command(
			host, id,
			id,
			4,
			position,
			null,
			sprite.get_root_window(),
			host.current_command_scope(),
			"scroll:%s:%s" % [id, axis],
			sprite
		)
		if accepted and axis == "vert":
			_scroll_projection_source = weakref(sprite)
			_scroll_projection_scope = host.current_command_scope()


func _on_host_sprite_focus_entered(sprite: CsxHostClass.HostSprite) -> void:
	if vm == null or not _can_deliver_native_sprite_input(sprite):
		return
	var window := vm.native_ui_host_window() as CsxHostClass.HostWindow
	if window != null and sprite.get_root_window() == window:
		window.focus_sprite(sprite)


func _on_host_sprite_button_pressed(sprite: CsxHostClass.HostSprite) -> void:
	if _native_pointer_commit_canceled or not _can_deliver_native_sprite_input(sprite) or sprite.btn_state == "disabled":
		return
	if host != null and not sprite.btn_id.is_empty():
		var cursor_position := _host_sprite_logical_center(sprite)
		if last_host_input_was_pointer:
			# Read the physical pointer directly. CsxHost.get_cursor_position()
			# may still hold a one-shot point from the previous CSX GetCommand.
			cursor_position = _get_host_cursor_position()
		_queue_host_sprite_command(sprite, cursor_position)


func _queue_host_sprite_command(sprite: CsxHostClass.HostSprite, cursor: Vector2i) -> bool:
	# During a batched page update, the visible card still belongs to the
	# previous committed page. A click must not select its new backing slot.
	var scrolling := _pending_scroll_projection()
	if scrolling != null and scrolling.parent_sprite != null:
		var ancestor := sprite
		while ancestor != null:
			if ancestor == scrolling.parent_sprite:
				return false
			ancestor = ancestor.parent_sprite
	if host == null or not _can_deliver_native_sprite_input(sprite):
		return false
	var queued := runtime_kernel.submit_command(
		host, sprite.btn_id, sprite.full_btn_id, 0, 0, cursor,
		sprite.get_root_window(), host.current_command_scope(), "", sprite
	)
	if queued and not sprite.apply_form_button_activation():
		# Preserve programmatic selection for older pages without checked groups.
		if not bool(sprite.fields.get("form_button_backplate", false)) and (not sprite.full_btn_id.is_empty() or sprite.btn_id in ["ID_REC", "ID_PAGE1", "ID_PAGE2", "ID_TAG"]):
			sprite.set_button_state("pushed")
	return queued


func _host_sprite_logical_center(sprite: CsxHostClass.HostSprite) -> Vector2i:
	var wrapper: Control = host_sprite_controls.get(sprite.get_instance_id(), null)
	if wrapper != null and is_instance_valid(wrapper) and wrapper.is_inside_tree() and host_window_canvas != null:
		var inverse: Variant = _native_canvas_inverse_or_null()
		if inverse != null:
			var sprite_transform := wrapper.get_global_transform_with_canvas()
			var canvas_position: Vector2 = inverse * (sprite_transform * (wrapper.size * 0.5))
			return NativeRenderGeometry.rounded_point_or_zero(canvas_position)
	var render_size := Vector2(sprite.get_render_size())
	var sprite_to_host := sprite.get_sprite_to_host_transform()
	var logical_center := sprite_to_host * (render_size * 0.5)
	return NativeRenderGeometry.rounded_point_or_zero(logical_center)


func _native_audio_config(channel: String) -> CsxVMReader.CsxInstance:
	if vm == null or not NATIVE_CONFIG_AUDIO.has(channel) or not vm.has_function("SaveConfigData"):
		return null
	var names: Array = NATIVE_CONFIG_AUDIO[channel]
	if not vm.has_function(names[1]):
		return null
	var config: Variant = vm.globals_by_name.get("cnfObj")
	if not config is CsxVMReader.CsxInstance:
		return null
	var v: Variant = config.get_field(names[0])
	if not (v is int or v is float) or not is_finite(float(v)) or float(v) < 0.0 or float(v) > 1.0:
		return null
	return config


func _sync_fallback_audio_from_native() -> void:
	for channel: String in NATIVE_CONFIG_AUDIO:
		var config := _native_audio_config(channel)
		if config != null:
			settings_state.set_audio_volume(channel, float(config.get_field(NATIVE_CONFIG_AUDIO[channel][0])))


func _apply_audio_channel(channel: String, fallback_player: AudioStreamPlayer) -> void:
	var volume := settings_state.audio_volume(channel)
	var muted := settings_state.is_muted(channel)
	var handled_by_host := false
	if host != null and host.has_method("set_audio_total_volume"):
		var effective_volume := 0.0 if muted else volume
		var play_type := int({"BGM": CsxHostClass.AUDIO_PLAY_TYPE_MUSIC, "SE": CsxHostClass.AUDIO_PLAY_TYPE_SOUND, "VOICE": CsxHostClass.AUDIO_PLAY_TYPE_VOICE, "SYSTEM": CsxHostClass.AUDIO_PLAY_TYPE_SYSTEM}.get(channel.to_upper(), CsxHostClass.AUDIO_PLAY_TYPE_NONE))
		if _native_audio_config(channel.to_lower()) != null:
			host.set_project_audio_muted(play_type, muted)
			return
		handled_by_host = bool(host.call("set_audio_total_volume", play_type, effective_volume))
	if handled_by_host:
		return
	var volume_db := -80.0 if (muted or volume <= 0.01) else linear_to_db(volume)
	if fallback_player != null:
		fallback_player.volume_db = volume_db
	if channel == "SE" and env_se_player != null:
		env_se_player.volume_db = volume_db


func _apply_config_state(apply_audio: bool = true) -> void:
	steps_per_frame = settings_state.message_speed()
	if apply_audio:
		_apply_audio_channel("BGM", bgm_player)
		_apply_audio_channel("SE", se_player)
		_apply_audio_channel("SYSTEM", system_player)
		_apply_audio_channel("VOICE", voice_player)


func _restore_player_settings() -> void:
	var snapshot := host.read_save_snapshot(host.get_save_path("player-settings.json"), true, true)
	var values: Dictionary = snapshot.get("payload", {})
	settings_state.restore(values)
	var character_mutes: Variant = values.get("voice_char_mutes")
	if character_mutes is Dictionary:
		# Preserve existing player audio preferences without constructing UI.
		for char_id in voice_char_mutes:
			var muted: Variant = character_mutes.get(char_id)
			if muted is bool:
				voice_char_mutes[char_id] = muted
				host.voice_char_mutes[char_id] = muted


func _exit_tree() -> void:
	_shutdown_runtime_session()


func _shutdown_runtime_session() -> void:
	if runtime_shutdown:
		return
	runtime_shutdown = true
	_sync_native_cursor_visibility()
	# This player owns a terminal runtime session. Stop the scheduler before
	# releasing the host graph so no queued input or deferred frame can resume it.
	is_running = false
	_resume_native_input()
	_application_lifecycle.discard_audio_holds()
	if vm != null:
		vm.is_halted = true
	if host != null:
		host.is_waiting_input = false
		host.yield_for_sprite_activation = false
		host.advance_requested = false
		host.skip_input_pending = false
	if _mei_open_ticket != null:
		_cancel_background_movie_open()
	if not mei_movie_open_path.is_empty() or mei_movie_codec != null:
		_close_native_mei_movie()
	# Module teardown joins the last canceled decoder. Ordinary CloseMovie
	# keeps this reference until it can be dropped without blocking a tick.
	_mei_retiring_codec = null
	_finish_retiring_mei_stream()
	_reap_packed_mei_reads(true)
	if host != null:
		host.cursor_position_provider = Callable()
		host.runtime_monotonic_provider = Callable()
		host.movie_background_open_provider = Callable()
		host.movie_background_seek_provider = Callable()
		host.movie_background_transport_provider = Callable()
		host.movie_synchronous_native_seek_provider = Callable()
		_disconnect_host_callback("movie_requested", "_on_movie_requested")
		_disconnect_host_callback("movie_loop_portion_requested", "_on_movie_loop_portion_requested")
		_disconnect_host_callback("movie_open_requested", "_on_movie_open_requested")
		_disconnect_host_callback("movie_stop_requested", "_on_movie_stop_requested")
		_disconnect_host_callback("movie_close_requested", "_on_movie_close_requested")
		_disconnect_host_callback("movie_seek_requested", "_on_movie_seek_requested")
		_disconnect_host_callback("tone_filter_updated", "_on_tone_filter_updated")
	# HostWindow wrappers own textures and button signal closures. Remove the
	# renderer's strong references before tearing down the CSX HostSprite graph.
	if host_window_canvas != null and is_instance_valid(host_window_canvas):
		for child in host_window_canvas.get_children():
			if child is CanvasItem:
				(child as CanvasItem).visible = false
			_release_host_sprite_renderer_refs(child)
			host_window_canvas.remove_child(child)
			child.queue_free()
	host_sprite_controls.clear()
	host_texture_opacity_cache.clear()
	host_texture_opacity_cache_sweep_ticks = 0
	_release_adv_temp_renderer_refs()
	for bustup: TextureRect in bustup_rects:
		if is_instance_valid(bustup):
			bustup.texture = null
	bustup_rects.clear()
	_release_adv_cg_renderer_refs()
	if adv_cg_layer != null and is_instance_valid(adv_cg_layer):
		adv_cg_layer.visible = false
	if tone_material != null:
		tone_material.set_shader_parameter("tone_lut", null)
		tone_material.set_shader_parameter("alpha_mask_texture", null)
		tone_material.set_shader_parameter("use_tone_lut", false)
		tone_material.set_shader_parameter("alpha_mask_ready", false)
	if bg_rect != null and is_instance_valid(bg_rect):
		bg_rect.texture = null
	if vm != null and vm.has_method("shutdown_runtime"):
		vm.call("shutdown_runtime")
	if host != null and host.has_method("shutdown_runtime"):
		host.call("shutdown_runtime")
	vm = null
	host = null


func _disconnect_host_callback(signal_name: String, method_name: String) -> void:
	if host == null:
		return
	var source_signal := Signal(host, StringName(signal_name))
	var callback := Callable(self, method_name)
	if source_signal.is_connected(callback):
		source_signal.disconnect(callback)


func _exit_title_to_game() -> void:
	is_title_mode = false
	title_panel.visible = false
	if host_window_layer != null:
		host_window_layer.visible = false
	print("[AdvPlayer] Exited Title Screen.")


func _resume_loaded_scenario_from_current_state(context_id: String) -> bool:
	if vm == null or host == null or not vm.functions.has("ScenarioLoop"):
		var error_text := "读档后未找到 ScenarioLoop，无法恢复剧情。"
		push_error("[AdvPlayer] " + error_text)
		_report_runtime_error("%s" % error_text, true)
		is_running = false
		return false
	var sc_obj: Variant = vm.globals_by_name.get("scObj", null)
	var saved_scenario_value: Variant = sc_obj.get_field("scenarioCall") if sc_obj is CsxVMReader.CsxInstance else null
	var saved_scenario_call := str(saved_scenario_value) if saved_scenario_value != null else ""
	if saved_scenario_call.is_empty():
		var error_text := "读档未恢复有效的 scObj.scenarioCall，无法继续原存档剧情。"
		push_error("[AdvPlayer] " + error_text)
		_report_runtime_error("%s" % error_text, true)
		is_running = false
		return false
	var current_sc: String = saved_scenario_call
	_native_application_running = false
	if not _activate_runtime_entry("ScenarioLoop", [current_sc], context_id):
		var error_text := "读档后无法启动 ScenarioLoop: %s" % vm.last_error
		push_error("[AdvPlayer] " + error_text)
		_report_runtime_error("%s" % error_text, true)
		is_running = false
		return false
	if is_title_mode:
		_exit_title_to_game()
	is_running = true
	print("[AdvPlayer] Resumed loaded scenario '%s' via ScenarioLoop (%s)." % [current_sc, context_id])
	return true




func get_slot_info(slot: int) -> Dictionary:
	var info := {
		"slot": slot,
		"exists": false,
		"comment": "",
		"timestamp": "",
		"thumbnail": null
	}
	if host == null:
		return info

	var save_path := _readable_slot_path(slot)
	if save_path.is_empty():
		return info
	info["exists"] = true
	var modified := FileAccess.get_modified_time(save_path)
	var time := Time.get_datetime_dict_from_unix_time(modified)
	info["timestamp"] = "%04d/%02d/%02d %02d:%02d:%02d" % [time.year, time.month, time.day, time.hour, time.minute, time.second]
	if slot == 0:
		info["comment"] = "快速存档 (Quick Save)"

	if slot > 0 and vm != null:
		var sys_obj = vm.globals_by_name.get("sysObj", null)
		if sys_obj is CsxVMReader.CsxInstance:
			var bookmarks: Variant = sys_obj.get_field("bookmark")
			if bookmarks is Array and slot < bookmarks.size():
				var bookmark: Variant = bookmarks[slot]
				if bookmark is CsxVMReader.CsxInstance and bookmark.get_field("fSave") != 0 and not save_path.ends_with(".bak"):
					info["comment"] = str(bookmark.get_field("comment"))

	if not save_path.ends_with(".bak"):
		var thumbnail_result: Dictionary = host.load_thumbnail_image(_slot_save_path(slot).get_file())
		if thumbnail_result.get("ok", false):
			var thumbnail_image: Image = thumbnail_result.get("image")
			if thumbnail_image != null:
				info["thumbnail"] = ImageTexture.create_from_image(thumbnail_image)
	return info


func save_to_slot(slot: int) -> bool:
	if vm == null or not is_running:
		print("[AdvPlayer] Cannot save: engine not running.")
		return false
	if host == null:
		return false
	var save_path := _slot_save_path(slot)
	var res: Dictionary
	# Original Story save routines serialize substantial live CSX state; the old
	# 100k budget timed out on the real Yosuga QuickSave path.
	if slot == 0:
		res = vm.call_function_sync("QuickSave", [], SAVE_LOAD_SYNC_STEP_BUDGET)
	else:
		res = vm.call_function_sync("NormalSave", [slot, [], []], SAVE_LOAD_SYNC_STEP_BUDGET)

	if _is_csx_operation_success(res) and _is_valid_save_document(save_path):
		print("[AdvPlayer] Successfully saved to Slot %02d" % slot)
		return true
	else:
		var error_text := _csx_operation_error(res)
		if not _is_valid_save_document(save_path):
			error_text = "目标存档不存在或内容无效" if error_text.is_empty() else error_text + "；目标存档不存在或内容无效"
		print("[AdvPlayer] Save to Slot %02d failed: %s" % [slot, error_text])
		_report_runtime_error("存档失败: %s" % error_text)
		return false


func load_from_slot(slot: int) -> bool:
	if vm == null or host == null:
		print("[AdvPlayer] Cannot load: VM or host is null.")
		return false
	var save_path := _slot_save_path(slot)
	if _readable_slot_path(slot).is_empty():
		var error_text := "存档不存在或内容无效: %s" % save_path
		print("[AdvPlayer] Load from Slot %02d failed: %s" % [slot, error_text])
		_report_runtime_error("读档失败: %s" % error_text)
		return false

	var res: Dictionary
	if slot == 0:
		res = vm.call_function_sync("QuickLoad", [0], SAVE_LOAD_SYNC_STEP_BUDGET)
	else:
		res = vm.call_function_sync("NormalLoad", [slot], SAVE_LOAD_SYNC_STEP_BUDGET)

	if not _is_csx_operation_success(res):
		var error_text := _csx_operation_error(res)
		print("[AdvPlayer] Load from Slot %02d failed: %s" % [slot, error_text])
		_report_runtime_error("读档失败: %s" % error_text)
		return false

	print("[AdvPlayer] Successfully loaded from Slot %02d" % slot)
	if not _resume_loaded_scenario_from_current_state("load-slot:%d" % slot):
		return false
	return true


func _slot_save_path(slot: int) -> String:
	return host.get_save_path("QSave.dat" if slot == 0 else "Save%03d.dat" % slot)


func _is_csx_operation_success(result: Dictionary) -> bool:
	if not result.get("ok", false) or not result.has("result"):
		return false
	var value: Variant = result["result"]
	if value is bool:
		return value
	if value is int or value is float:
		return is_zero_approx(float(value))
	return false


func _csx_operation_error(result: Dictionary) -> String:
	if not result.get("ok", false):
		return str(result.get("error", "VM 调用失败"))
	if not result.has("result"):
		return "CSX 保存/读取函数没有返回业务状态"
	return "CSX 保存/读取函数返回失败状态 %s" % str(result["result"])


func _readable_slot_path(slot: int) -> String:
	if slot < 0 or slot > 60:
		return ""
	var snapshot := host.read_save_snapshot(_slot_save_path(slot), true, true)
	return str(snapshot.get("path", ""))


func _is_valid_save_document(path: String) -> bool:
	return not host.read_save_snapshot(path, false, true, host.use_cotomi_game_saves).is_empty()


# ==============================================================================
# Appreciation / Gallery & Jukebox Methods
# ==============================================================================


func _enter_tree() -> void:
	if not OS.has_feature("android"):
		return
	get_tree().quit_on_go_back = false
	var refresh := Timer.new()
	refresh.name = "AndroidInsetsRefresh"
	refresh.process_mode = Node.PROCESS_MODE_ALWAYS
	refresh.wait_time = 0.5
	refresh.autostart = true
	refresh.timeout.connect(_poll_android_safe_area)
	add_child(refresh)
	# Defer until the Android surface and the gameplay layers exist.
	_poll_android_safe_area.call_deferred()
	get_viewport().size_changed.connect(_queue_android_safe_area_refresh)


func _queue_android_safe_area_refresh() -> void:
	_apply_android_insets.call_deferred(_android_gesture_insets)


func _poll_android_safe_area() -> void:
	_poll_font_shortcut()
	_apply_android_insets(_android_gesture_insets)
	NativeAndroidInsets.request_gesture_insets(_apply_android_insets)


func _apply_android_insets(gestures: Vector4i) -> void:
	if not is_inside_tree():
		return
	_android_gesture_insets = gestures
	var viewport_rect := get_viewport_rect()
	var bounds := NativeCanvasLayout.safe_rect(viewport_rect, get_viewport().get_final_transform(),
		DisplayServer.window_get_size(), DisplayServer.get_display_safe_area(), _android_gesture_insets)
	_android_insets_viewport = viewport_rect
	if bounds.is_equal_approx(_android_layout_bounds):
		return
	_android_layout_bounds = bounds
	_update_host_window_layout()
	if is_instance_valid(mei_video_rect):
		# Video keeps its own aspect ratio inside the same safe display area.
		mei_video_rect.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		mei_video_rect.position = bounds.position
		mei_video_rect.size = bounds.size
	_layout_platform_fonts()
	android_safe_area_changed.emit()


func _native_canvas_safe_rect() -> Rect2:
	var viewport_rect := get_viewport_rect()
	if OS.has_feature("android") and _android_insets_viewport == viewport_rect and _android_layout_bounds.has_area():
		return _android_layout_bounds
	return viewport_rect


func _native_canvas_layout() -> Transform2D:
	return NativeCanvasLayout.fit_rect(_native_canvas_safe_rect())


func _update_host_window_layout() -> void:
	if not is_instance_valid(host_window_canvas):
		return
	var bounds := _native_canvas_safe_rect()
	if bounds.is_equal_approx(host_window_last_layout_bounds):
		return
	host_window_last_layout_bounds = bounds
	var layout := NativeCanvasLayout.fit_rect(bounds)
	host_window_canvas.scale = Vector2.ONE * layout.x.x
	host_window_canvas.position = layout.origin
	host_window_canvas.size = NativeCanvasLayout.LOGICAL_SIZE


func _native_pointer_inside_canvas(viewport_point: Vector2) -> bool:
	if not OS.has_feature("android"):
		return true
	var layout := _native_canvas_layout()
	var canvas := Rect2(layout.origin, NativeCanvasLayout.LOGICAL_SIZE * layout.x.x)
	return canvas.has_point(viewport_point)
