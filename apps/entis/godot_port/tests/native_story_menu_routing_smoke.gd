extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const TestSupport = preload("res://tests/test_support.gd")
const ROUTES := {
	"ID_HISTORY": ["HistoryWindow::run", "ID_PAGE_HISTORY", KEY_H],
	"ID_CONFIG": ["ConfigWindow::run", "ID_PAGE_CONFIG", KEY_C],
	"ID_SAVE": ["LoadSaveWindow::run", "ID_PAGE_SAVE", KEY_V],
	"ID_LOAD": ["LoadSaveWindow::run", "ID_PAGE_LOAD", KEY_L],
}

var player: Variant = null
var save_dir := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var command := OS.get_environment("Y2K_STORY_MENU_TEST_COMMAND")
	if command.is_empty():
		command = "ID_CONFIG"
	var game_dir := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game_dir.is_empty() or not ROUTES.has(command):
		printerr("FAIL Pass the original game directory and select ID_CONFIG, ID_SAVE or ID_LOAD")
		quit(2)
		return

	var scene := load("res://scenes/adv_player.tscn") as PackedScene
	if scene == null:
		printerr("FAIL Could not load the AdvPlayer scene")
		quit(1)
		return
	player = scene.instantiate()
	player.game_dir = game_dir
	player.start_in_title = false
	player.start_scenario = "00_Z000"
	save_dir = TestSupport.configure_player_saves(player, "story_menu_route")
	root.add_child(player)

	var window: Host.HostWindow = null
	for frame in range(900):
		await process_frame
		if player.is_initialized and player.host.is_waiting_input and player._native_stack_contains("AdvScreen::hitret"):
			window = player.vm.data_vars[4].get("value", null) as Host.HostWindow
			break
	if window == null or not TestSupport.uses_isolated_saves(player.host, save_dir):
		await _finish("Story menu did not reach the original input wait with isolated saves")
		return
	if command == "ID_HISTORY":
		# The original History command has nothing to open at the very
		# first wait. Fill the genuine CSX history before testing the menu.
		for index in range(4):
			player._advance_line()
			for frame in range(120):
				await process_frame
				if player.host.is_waiting_input and player._native_stack_contains("AdvScreen::hitret"):
					break
	if player.find_child("ConfigPanel", true, false) != null or player.find_child("SaveLoadPanel", true, false) != null or player.find_child("BacklogPanel", true, false) != null or player.find_child("VoiceDetailsPanel", true, false) != null:
		await _finish("Native Story startup eagerly allocated a compatibility panel")
		return
	_request(command)
	if player.host.pending_command_count() != 0 or not player.host.has_pending_platform_input():
		await _finish("Physical shortcut must queue only an InputFilter edge, not fabricate a HostWindow command")
		return

	var modal: String = ROUTES[command][0]
	var page: String = ROUTES[command][1]
	var modal_visible := false
	for frame in range(600):
		await process_frame
		if player._native_stack_contains(modal) and _has_visible_page(window.root_sprites, page):
			modal_visible = true
			break
	if not modal_visible:
		await _finish("Native %s did not reach visible %s (vm error=%s; host error=%s)" % [command, page, player.vm.last_error, player.host.last_error])
		return
	_tap_key(KEY_C)
	_tap_key(KEY_L)
	if player.find_child("ConfigPanel", true, false) != null or player.find_child("SaveLoadPanel", true, false) != null:
		await _finish("Project Config/Save/Load fallback opened over the native %s modal" % command)
		return
	if player.find_child("BacklogPanel", true, false) != null:
		await _finish("Original Story menus must not stack a Godot backlog")
		return
	# Let the native opener finish activation and flush input before tapping.
	await create_timer(0.4).timeout
	_tap_key(KEY_ESCAPE)
	for frame in range(240):
		await process_frame
		if not player._native_stack_contains(modal):
			break
	if player._native_stack_contains(modal) or not player._native_stack_contains("AdvScreen::hitret"):
		await _finish("Escape must close only the original %s and return to Story (pc=%d; error=%s)" % [command, player.vm.ip, player.vm.last_error])
		return
	await _finish("", command, page)


func _request(command: String) -> void:
	_tap_key(ROUTES[command][2])


func _tap_key(key: Key) -> void:
	var press := InputEventKey.new()
	press.keycode = key
	press.pressed = true
	root.push_input(press)
	var release := press.duplicate() as InputEventKey
	release.pressed = false
	root.push_input(release)


func _has_visible_page(sprites: Array, page: String) -> bool:
	for sprite: Host.HostSprite in sprites:
		if str(sprite.fields.get("form_page_id", "")) == page:
			var wrapper := player.host_sprite_controls.get(sprite.get_instance_id(), null) as Control
			if wrapper != null and wrapper.is_visible_in_tree():
				return true
		if _has_visible_page(sprite.children, page):
			return true
	return false


func _finish(error: String, command: String = "", page: String = "") -> void:
	player._shutdown_runtime_session()
	player.free()
	player = null
	await process_frame
	await create_timer(0.25).timeout
	TestSupport.remove_test_saves(save_dir)
	if not error.is_empty():
		printerr("FAIL ", error)
		quit(1)
		return
	print("PASS Story shortcut %s passes the original InputFilter and shows %s without fallback overlay" % [command, page])
	quit(0)

func _has_replacement_settings() -> bool:
	return player.find_child("ConfigModal", true, false) != null or player.find_child("VoiceDetailsPanel", true, false) != null
