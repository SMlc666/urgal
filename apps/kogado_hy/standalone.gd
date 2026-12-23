extends KogadoHyMainPlayer

## Standalone entry only. The player, codec and all game logic belong to the
## root Urgal project. Do not change launcher settings when embedded in a test.
const VIEWPORT_SIZE := Vector2i(640, 480)
const DesktopMode := preload("res://addons/urgal_core/platform/desktop_window_mode.gd")
var _desktop_mode := DesktopMode.new()


static func resolve_game_dir(args: PackedStringArray, kogado_dir: String, urgal_dir: String) -> String:
	for arg in args:
		if arg.begins_with("--game-dir="):
			return arg.trim_prefix("--game-dir=")
	return kogado_dir if not kogado_dir.is_empty() else urgal_dir


func _ready() -> void:
	_ensure_initialized()
	if get_tree().current_scene != self:
		return
	exit_requested.connect(get_tree().quit, CONNECT_ONE_SHOT)
	var window := get_window()
	window.content_scale_size = VIEWPORT_SIZE
	window.title = "Kogado Hy Godot Runtime (Symphonic Rain)"
	var game_dir := resolve_game_dir(OS.get_cmdline_user_args(),
		OS.get_environment("KOGADO_SR_DIR"), OS.get_environment("URGAL_SR_DIR"))
	if game_dir.is_empty() or not bool(engine.probe_game_dir(game_dir).get("matched", false)):
		push_error("Kogado Hy: pass --game-dir=<game directory> or set KOGADO_SR_DIR")
		get_tree().quit(2)
		return
	var err := boot_game(game_dir)
	if err != OK or not is_title_boot_ready():
		push_error("Kogado Hy: could not load the title and entry script from the selected directory")
		get_tree().quit(1)
		return
	engine.desktop_fullscreen_requested.connect(_select_desktop_mode, CONNECT_DEFERRED)
	print("[Kogado Hy] Standalone title ready: %s (%dx%d)" % [
		engine.profile.get_game_id(), framebuffer.logical_size.x, framebuffer.logical_size.y])


func _select_desktop_mode(fullscreen: bool) -> void:
	if is_inside_tree() and get_tree().current_scene == self:
		_desktop_mode.select(DesktopMode.x11_root(self), fullscreen)


func _exit_tree() -> void:
	_desktop_mode.restore()
