extends Node
## Generated-only passive observer, attached by the temporary test override.
## The default scene, normal CLI boot, VM clock and input remain untouched.

var _fixture := ""
var _next_ms := 0
var _owner := 0
var _consecutive := 0
var _samples := 0
var _max_red := 0
var _max_dark := 0
var _passed := false


func _ready() -> void:
	_fixture = UrgalResourcePath.canonical(OS.get_environment("URGAL_WINDOWS_SIGLUS_FIXTURE"))
	if _fixture.is_empty() or DisplayServer.get_name() == "headless" \
			or UrgalResourcePath.canonical(UrgalLauncher._parse_cli_game_dir()) != _fixture:
		return
	RenderingServer.frame_post_draw.connect(_observe)


func _observe() -> void:
	var now := Time.get_ticks_msec()
	if now < _next_ms:
		return
	_next_ms = now + 200
	var launcher := get_tree().current_scene as UrgalLauncher
	if launcher == null or launcher.scene_file_path != ProjectSettings.get_setting("application/run/main_scene"):
		_consecutive = 0
		return
	var engine := launcher.active_engine as UrgalSiglusEngine
	if engine == null or UrgalResourcePath.canonical(engine.game_dir) != _fixture:
		_consecutive = 0
		return
	var status := engine.get_runtime_status()
	if not bool(status.get("running", false)) or not bool(status.get("core_active", false)) \
			or status.get("family") != "siglus" or engine.framebuffer == null \
			or not engine.framebuffer.is_visible_in_tree() \
			or engine.framebuffer.logical_size != Vector2i(160, 120):
		_consecutive = 0
		return

	var image := get_tree().root.get_texture().get_image()
	if image == null or image.is_empty() or launcher.active_engine != engine:
		_consecutive = 0
		return
	var red := 0
	var dark := 0
	# Known generated 64x64 red rectangle at the left of a 160x120 black
	# canvas. Sample the actual root viewport, not the native CPU image.
	for y in range(1, 10):
		for x in range(1, 10):
			var pixel := image.get_pixel(floori(x * image.get_width() * 0.1), floori(y * image.get_height() * 0.1))
			if x <= 4 and pixel.r >= 0.63 and pixel.r - pixel.g >= 0.31 and pixel.r - pixel.b >= 0.31:
				red += 1
			elif x >= 6 and maxf(pixel.r, maxf(pixel.g, pixel.b)) <= 0.1:
				dark += 1
	_samples += 1
	_max_red = maxi(_max_red, red)
	_max_dark = maxi(_max_dark, dark)
	var frame_owner := engine.get_instance_id()
	_consecutive = (_consecutive + 1 if _owner == frame_owner else 1) if red >= 4 and dark >= 4 else 0
	_owner = frame_owner
	if _consecutive >= 2:
		_passed = true
		RenderingServer.frame_post_draw.disconnect(_observe)
		print("SIGLUS_NORMAL_VIEWPORT=PASS MAIN=DEFAULT NATIVE=RUNNING FIXTURE=BOUND POST_DRAW=2")


func _exit_tree() -> void:
	if not _passed and not _fixture.is_empty():
		print("SIGLUS_NORMAL_VIEWPORT=NOT_OBSERVED SAMPLES=%d MAX_RED=%d MAX_DARK=%d" % [_samples, _max_red, _max_dark])
