extends "res://tests/smoke_test_base.gd"

const Adv = preload("res://scripts/adv_player.gd")
const AndroidFontShortcut = preload("res://scripts/android_font_shortcut.gd")

class BootProbe extends Adv:
	var native_starts := 0

	func _start_engine() -> void:
		native_starts += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	expect(not AndroidFontShortcut.take_request(), "No launcher intent may be consumed on Linux")
	var player := BootProbe.new()
	player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(player)
	await process_frame
	expect(player.native_starts == 1 and player.get_node_or_null("PlatformFonts") == null,
		"Normal startup goes directly to the original entry, not font setup")

	player._show_android_import()
	var chooser := player.get_node("AndroidImport") as Adv.AndroidImportScreen
	expect(chooser.is_visible_in_tree(), "The pre-game setup is initially visible")
	chooser.font_settings_requested.emit()
	await process_frame
	expect(player.get_node_or_null("PlatformFonts") != null and not chooser.is_visible_in_tree(),
		"A dedicated setup control opens font options without replacing a native game screen")
	expect(player._font_settings_screen.request_cancel(), "Cancel is handled within the platform panel")
	await process_frame
	expect(chooser.is_visible_in_tree() and player.get_node_or_null("PlatformFonts") == null and player.native_starts == 1,
		"Closing font options returns to setup without launching the game")
	player.queue_free()
	await process_frame
	finish_success("PASS platform fonts entry is optional and returns to directory setup")
