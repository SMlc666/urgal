extends "res://tests/smoke_test_base.gd"
const Player = preload("res://scripts/adv_player.gd")

class AssetFreePlayer extends Player:
	func _start_engine() -> void:
		pass


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var player := AssetFreePlayer.new()
	root.add_child(player)
	player.set_process(false)
	var node_count := _subtree_count(player)
	# Unbound input must not invent a Story command without an authored filter.
	for key: Key in [KEY_H, KEY_C, KEY_L, KEY_V]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = true
		root.push_input(event)
	expect(not player._begin_native_application("main", "missing-original-entry"),
		"Application without a native script must fail closed")
	expect(_subtree_count(player) == node_count, "Missing authored UI must not allocate its own controls")
	for name in [
		"TitleMenu", "DialogueBox", "AdvMenuBox", "BacklogPanel",
		"ConfigPanel", "ConfigModal", "VoiceDetailsPanel", "SaveLoadPanel",
		"ConfirmModal", "AppreciationPanel", "CgFullscreenPanel",
	]:
		expect(player.find_child(name, true, false) == null, "Retired substitute window must not exist: " + name)
	for fn in [
		"_build_backlog_ui", "_build_config_ui", "_build_voice_details_ui",
		"_build_save_load_ui", "_build_confirm_dialog", "_build_appreciation_ui",
		"_build_cg_fullscreen_viewer", "_show_confirm_dialog",
		"_try_open_native_story_menu", "_request_native_history",
		"_open_config_modal", "_open_save_load_modal",
	]:
		expect(not player.has_method(fn), "Do not leave a dormant fallback builder: " + fn)
	player.free()
	await process_frame
	finish_success("PASS unavailable authored UI never constructs a project replacement")


func _subtree_count(node: Node) -> int:
	var total := 1
	for child: Node in node.get_children():
		total += _subtree_count(child)
	return total
