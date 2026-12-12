extends "res://tests/smoke_test_base.gd"
## Read-only real-game exercise for the Android bootstrap policy. Linux
## supplies the already-installed folder; it does not emulate the SAF picker.

const Player = preload("res://scripts/adv_player.gd")
const TestSupport = preload("res://tests/test_support.gd")

class AndroidBootProbe extends Player:
	func _uses_android_app_shell() -> bool:
		return true


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.is_empty() or arguments[0].strip_edges().is_empty():
		expect(false, "Pass an explicit original game directory after --")
		return
	var player := AndroidBootProbe.new()
	player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	player.game_dir = arguments[0]
	player.start_in_title = false
	var saves: String = TestSupport.configure_player_saves(player, "android_native_main")
	root.add_child(player)
	var reached_main := false
	var deadline := Time.get_ticks_msec() + 35_000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not player.is_initialized:
			continue
		var frames: Array[String] = []
		for frame: Variant in player.vm.call_stack:
			frames.push_back(str(frame.name))
		if frames.has("main") and frames.has("Title") and (" ".join(frames)).contains("GetCommand"):
			reached_main = true
			break
	expect(reached_main and player.start_in_title and player.is_title_mode,
		"Android cold start follows the original main / Title dispatcher, not direct Story")
	expect(player.get_node_or_null("AndroidImport") == null, "An already installed version does not prompt for import again")
	expect(player.host != null and TestSupport.uses_isolated_saves(player.host, saves),
		"The bootstrap opens only an isolated test save slot")
	player._shutdown_runtime_session()
	player.queue_free()
	await process_frame
	TestSupport.remove_test_saves(saves)
	finish_success("PASS Android bootstrap reaches original main menu with installed resources")
