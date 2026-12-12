extends "res://tests/native_modal_focus_smoke.gd"

var found := false
var styled_sprite: WeakRef
var projected_metrics := false
var metrics_observed := false

func _run() -> void:
	Engine.max_fps = 90
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game.is_empty():
		printerr("FAIL missing original readonly game directory")
		quit(2)
		return
	var before := _original_hashes(game)
	player = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = game
	player.start_in_title = false
	player.start_scenario = "00_B014"
	save_dir = TestSupport.configure_player_saves(player, "native_font_live")
	root.add_child(player)
	if await _wait(func() -> bool: return player.is_initialized and player.host != null, 750):
		player.host.message_output.connect(_capture)
		for step in range(1250):
			await process_frame
			if found:
				projected_metrics = _check_projected_metrics()
				if metrics_observed:
					break
			if not found and step % 6 == 0 and player.host.is_waiting_input:
				player._advance_line()
	await _teardown()
	if found and projected_metrics and before == _original_hashes(game):
		print("PASS original styled dialogue Font(36), 38px authored line height and Host/projected glyph geometry")
		quit(0)
	else:
		printerr("FAIL original styled dialogue not verified")
		quit(1)

func _capture(sprite: Host.HostSprite) -> void:
	if sprite.text_content.begins_with("\\s;36:\\h;38:"):
		var style := sprite.display_message_style()
		found = not sprite.display_text().begins_with("\\s") and style.font.size == 36 and style.arrange.line_height == 38
		if found:
			styled_sprite = weakref(sprite)


func _check_projected_metrics() -> bool:
	var sprite := styled_sprite.get_ref() as Host.HostSprite if styled_sprite != null else null
	if sprite == null:
		return false
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var label := wrapper.get_node_or_null("NativeText") as RichTextLabel if wrapper != null else null
	if label == null or label.get_parsed_text() != sprite.display_text():
		return false
	var surface := label.get_node_or_null("AuthoredGlyphs")
	if surface == null or not surface._layout.get("ok", false) or label.get_theme_font_size("normal_font_size") != 36:
		return false
	var layout: Dictionary = surface._layout
	var measured_line_height: int = layout.line_step
	var projected: Vector2i = layout.caret + sprite.message_origin
	var logical := sprite.get_message_cursor_pos()
	metrics_observed = true
	print("FONT_METRICS request=36 em=%d line_height=%d chars=%d lines=%d logical=%s projected=%s" %
		[layout.em_size, measured_line_height, sprite.display_text().length(), layout.line_ends.size(), logical, projected])
	return measured_line_height == 38 and layout.baseline == 37 and projected == logical
