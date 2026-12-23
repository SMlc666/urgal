extends SceneTree

const CsxHostClass = preload("res://scripts/csx_host.gd")
const CsxVMScript = preload("res://scripts/csx_vm.gd")
const AdvPlayerScript = preload("res://scripts/adv_player.gd")
const MessageRun = preload("res://scripts/native_message_run.gd")
const Style = preload("res://scripts/native_text_style.gd")
const Layout = preload("res://scripts/native_text_layout.gd")
const FontProfile = preload("res://scripts/custom_font_profile.gd")

const MESSAGE_STYLE_ID := "ID_FONT_MESSAGE"
const MESSAGE_TEXTS := [
	"[",
	"]",
	"[]",
	"[[]]",
	"left[ middle ]right [x]",
	"[lb]",
	"[rb]",
	"tokens [lb] and [rb] stay literal",
	"[color=red]literal[/color]",
	"日本語[文字]と🙂",
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var player: Variant = Control.new()
	root.add_child(player)
	# Attach after entering the tree to avoid AdvPlayer._ready() starting the game runtime.
	player.set_script(AdvPlayerScript)
	player.host_window_canvas = Control.new()
	player.host_window_canvas.name = "TestHostWindowCanvas"
	root.add_child(player.host_window_canvas)
	player.is_initialized = true

	for source: String in MESSAGE_TEXTS:
		var sprite := _message_sprite(source)
		var nested_label := RichTextLabel.new()
		nested_label.bbcode_enabled = true
		var nested_formatted: String = player._format_host_message(sprite, nested_label)
		nested_label.text = nested_formatted
		if not _expect(nested_label.get_parsed_text() == source, "Nested formatter did not preserve literal text %s: %s" % [source, nested_label.get_parsed_text()]):
			quit(1)
			return
		nested_label.free()

	var fade_sprite := _message_sprite("fade [bracket]")
	fade_sprite.message_pending = true
	fade_sprite.message_char_speed_ms = 30
	fade_sprite.message_fade_ms = 120
	var fade_label := RichTextLabel.new()
	fade_label.bbcode_enabled = true
	fade_label.text = player._format_host_message(fade_sprite, fade_label)
	if not _expect(fade_label.get_parsed_text() == fade_sprite.display_text(), "Fade wrapper did not preserve literal bracket payload: %s" % fade_label.get_parsed_text()):
		quit(1)
		return
	fade_label.free()

	if not _test_caret_layout(player):
		quit(1)
		return
	if not await _test_retained_run_reconciliation(player):
		quit(1)
		return
	if not _test_fade_uses_host_timeline(player):
		quit(1)
		return
	if not _test_nested_outline_and_reuse(player):
		quit(1)
		return
	if not await _test_wrapper_cleanup_and_reuse(player) or not await _test_layout_handoff():
		quit(1)
		return
	player.free()
	print("PASS native message bracket escaping and outline invalidation")
	quit(0)


func _message_sprite(text: String) -> CsxHostClass.HostSprite:
	var sprite := CsxHostClass.HostSprite.new()
	sprite.is_message_sprite = true
	sprite.text_content = text
	sprite.message_style = {"id": MESSAGE_STYLE_ID, "font": {"size": "18"}, "shadow": {"color": "000000H"}}
	return sprite


func _test_caret_layout(player: Node) -> bool:
	var sprite := _message_sprite("")
	sprite.size = Vector2i(320, 140)
	sprite.message_style["arrange"] = {"line_height": 30}
	sprite.message_char_speed_ms = 20
	sprite.output_message("Alpha [Beta]!")
	var first := sprite.get_message_cursor_pos()
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	var wrapper := player.host_sprite_controls[sprite.get_instance_id()] as Control
	var label := wrapper.get_node("NativeText") as RichTextLabel
	if not _expect(sprite.message_visible_count == 0 and first.x > 0 and first.y == 0, "A synchronous caret is required before the first reveal tick"):
		return false
	label.visible_characters = -1
	if not _expect(label.get_node("AuthoredGlyphs")._layout.caret == first, "The measured end must match the projected text width including literal brackets"):
		return false
	sprite.output_message("Alpha [Beta]!\n尾")
	var new_line := sprite.get_message_cursor_pos()
	if not _expect(new_line.x > 0 and new_line.x < first.x and absi(new_line.y - 30) <= 1, "Explicit CJK tail line needs its own logical caret and authored line height"):
		return false
	sprite.size.x = 48
	sprite.output_message("Alpha [Beta]! More words.")
	var wrapped := sprite.get_message_cursor_pos()
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	label.visible_characters = -1
	var projected: Dictionary = label.get_node("AuthoredGlyphs")._layout
	if not _expect(projected.line_ends.size() >= 2 and projected.caret == wrapped,
		"Wrapped caret must agree with the glyph surface's final line: %s" % wrapped):
		return false
	sprite.move_message_cursor_pos(3, 7)
	sprite.flush_message()
	if not _expect(sprite.get_message_cursor_pos() == Vector2i(3, 7), "Explicit MoveCursorPos survives a reveal flush"):
		return false
	sprite.clear_message()
	if not _expect(sprite.get_message_cursor_pos() == Vector2i.ZERO, "Clearing a message resets its insertion point"):
		return false
	sprite.size = Vector2i(320, 140)
	sprite.move_message_cursor_pos(0, 37)
	sprite.output_message("Body")
	sprite.message_style = {"id": "ID_FONT_NAME", "font": {"size": 24}}
	sprite.move_message_cursor_pos(5, 6)
	sprite.output_message("Speaker")
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	var retained := wrapper.get_node_or_null("NativeTextRuns") as Control
	if not _expect(sprite.message_retained_runs.size() == 1 and retained != null and retained.get_child_count() == 1,
		"A new positioned output retains the earlier draw on the same message surface"):
		return false
	var prior := retained.get_child(0) as RichTextLabel
	if not _expect(prior.position == Vector2(0, 37) and prior.text == "Body" and prior.get_theme_font_size("normal_font_size") == 18
		and label.position == Vector2(5, 6) and label.get_theme_font_size("normal_font_size") == 24,
		"Retained output must keep its own position and authored font when the next run changes style"):
		return false
	sprite.clear_message()
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	return _expect(not wrapper.has_node("NativeTextRuns") and label.position == Vector2.ZERO, "Clearing a page retires all positioned runs")


func _test_retained_run_reconciliation(player: Node) -> bool:
	var sprite := _message_sprite("first")
	sprite.size = Vector2i(320, 220)
	var seen := {}
	sprite.move_message_cursor_pos(5, 0)
	sprite.output_message("Line 0")
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	var wrapper: Control = player.host_sprite_controls[sprite.get_instance_id()]
	var retained := wrapper.get_node("NativeTextRuns") as Control
	var first := retained.get_child(0)
	for i in range(1, 64):
		sprite.move_message_cursor_pos(5, i)
		sprite.output_message("Line %d" % i)
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(retained.get_child_count() == 64 and retained.get_child(0) == first,
		"Append does not rebuild existing labels"):
		return false
	var shared := retained.get_child(24) as RichTextLabel
	sprite.move_message_cursor_pos(4, 68)
	sprite.output_message("Append")
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(first.is_queued_for_deletion() and retained.get_child_count() == 64
		and retained.get_child(0).text == "Line 0" and retained.get_child(23) == shared and shared.text == "Line 23",
		"Bounded append evicts one label and preserves the order and identity of survivors"):
		return false
	sprite.size.x = 420
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(retained.get_child(23) == shared and shared.size.x == 415.0,
		"Resizing must relayout retained labels without recreating them"):
		return false
	var restored := sprite.message_retained_runs.slice(0, 3, 1, true)
	sprite.message_retained_runs.assign(restored)
	sprite.message_retained_runs[0] = {"content": "Restored", "origin": Vector2i(7, 12),
		"style": {"font": {"size": 29}}, "border": true}
	sprite.message_paint_revision += 1
	var reused := retained.get_child(0) as RichTextLabel
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(retained.get_child_count() == 3 and retained.get_child(0) == reused and reused.text == "Restored"
		and reused.position == Vector2(7, 12) and reused.get_theme_font_size("normal_font_size") == 29
		and reused.get_theme_constant("outline_size") == 2,
		"Replacing restores retire excess labels and update retained content and style"):
		return false
	sprite.clear_message()
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	await process_frame
	return _expect(not wrapper.has_node("NativeTextRuns") and not is_instance_valid(reused),
		"Clearing the page releases the retained labels")


func _test_fade_uses_host_timeline(player: Node) -> bool:
	var sprite := _message_sprite("scene already showing")
	sprite.message_char_speed_ms = 30
	sprite.message_fade_ms = 90
	sprite.output_message(sprite.text_content)
	sprite.advance_message(75.0)
	var replacement_label := RichTextLabel.new()
	replacement_label.bbcode_enabled = true
	var first_label := RichTextLabel.new()
	first_label.bbcode_enabled = true
	first_label.text = player._format_host_message(sprite, first_label)
	replacement_label.text = player._format_host_message(sprite, replacement_label)
	var passes := true
	for label: RichTextLabel in [first_label, replacement_label]:
		var x := CharFXTransform.new()
		x.env = {"interval_ms": 30, "fade_ms": 90}
		x.relative_index = 1
		x.elapsed_time = 0.001
		x.color = Color(1.0, 1.0, 1.0, 0.8)
		var effect: RichTextEffect = label.custom_effects[0]
		effect.call("_process_custom_fx", x)
		if not _expect(is_equal_approx(x.color.a, 0.4), "A new message label must not restart a half-faded original glyph (alpha=%f)" % x.color.a):
			passes = false
	sprite.advance_message(22.5)
	var next := CharFXTransform.new()
	next.env = {"interval_ms": 30, "fade_ms": 90}
	next.relative_index = 1
	next.color = Color(1.0, 1.0, 1.0, 0.8)
	replacement_label.custom_effects[0].call("_process_custom_fx", next)
	if not _expect(is_equal_approx(next.color.a, 0.6), "Existing glyph effect must advance with HostSprite even without reformatting"):
		passes = false
	var sprite_ref: WeakRef = weakref(sprite)
	sprite = null
	if not _expect(sprite_ref.get_ref() == null, "Text projection must not own the faded HostSprite"):
		passes = false
	replacement_label.free()
	first_label.free()
	return passes


func _test_nested_outline_and_reuse(player: Node) -> bool:
	var sprite := _message_sprite("nested")
	var seen := {}
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	var wrapper: Control = player.host_sprite_controls[sprite.get_instance_id()]
	var label: RichTextLabel = wrapper.get_node("NativeText")
	if not _expect(label.get_theme_constant("outline_size") == 0, "Nested outline should start disabled"):
		return false
	sprite.font_bordering = true
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(label.get_theme_constant("outline_size") == 2, "Nested false-to-true border change was not applied"):
		return false
	sprite.font_bordering = false
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(label.get_theme_constant("outline_size") == 0, "Nested true-to-false border change was not applied"):
		return false
	sprite.message_style = {"id": MESSAGE_STYLE_ID, "font": {"size": "24"}, "shadow": {"color": "FF0000H"}}
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(label.get_theme_font_size("normal_font_size") == 24, "Nested style-only change was not applied"):
		return false
	# Keep bordering enabled so resetting style must clear the previous red outline color.
	sprite.font_bordering = true
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(label.get_theme_constant("outline_size") == 2, "Nested border enable before style reset was not applied"):
		return false
	if not _expect(label.get_theme_color("font_outline_color") == Color.RED, "Nested outline did not adopt the pre-reset style color"):
		return false
	sprite.message_style = {}
	player._sync_host_sprite(sprite, player.host_window_canvas, seen, false)
	if not _expect(label.get_theme_constant("outline_size") == 2, "Style reset while bordering should preserve outline size"):
		return false
	return _expect(label.get_theme_color("font_outline_color") == Color.TRANSPARENT, "Style reset while bordering retained stale outline color")


func _test_wrapper_cleanup_and_reuse(player: Node) -> bool:
	player.is_title_mode = false
	player.host_window_layer = Control.new()
	root.add_child(player.host_window_layer)
	player.vm = CsxVMScript.new()
	player.vm.data_vars.resize(5)
	for i in range(player.vm.data_vars.size()):
		player.vm.data_vars[i] = {"name": "test_%d" % i, "value": null}
	var window := CsxHostClass.HostWindow.new(null)
	player.vm.data_vars[4].value = window
	var sprite := _message_sprite("lifecycle")
	window.add_sprite(0, sprite)
	if not _expect(player._sync_host_window_canvas(), "Synthetic HostWindow did not sync"):
		return false
	var sprite_id := sprite.get_instance_id()
	var old_wrapper: Control = player.host_sprite_controls.get(sprite_id, null)
	if not _expect(old_wrapper != null and is_instance_valid(old_wrapper), "Initial production wrapper was not created"):
		return false
	window.detach_sprite(sprite)
	if not _expect(player._sync_host_window_canvas(), "HostWindow did not sync after sprite removal"):
		return false
	if not _expect(not player.host_sprite_controls.has(sprite_id), "Production sync did not erase removed sprite wrapper"):
		return false
	if not _expect(is_instance_valid(old_wrapper) and old_wrapper.is_queued_for_deletion(), "Production sync did not queue stale wrapper for deletion"):
		return false
	await process_frame
	if not _expect(not is_instance_valid(old_wrapper), "Queued wrapper remained valid after frame"):
		return false
	window.add_sprite(0, sprite)
	if not _expect(player._sync_host_window_canvas(), "HostWindow did not sync after sprite re-add"):
		return false
	var fresh_wrapper: Control = player.host_sprite_controls.get(sprite_id, null)
	if not _expect(fresh_wrapper != null and is_instance_valid(fresh_wrapper) and fresh_wrapper != old_wrapper, "Re-added sprite did not receive a fresh wrapper"):
		return false
	window.detach_sprite(sprite)
	if not _expect(player._sync_host_window_canvas(), "HostWindow did not sync after final sprite removal"):
		return false
	if not _expect(not player.host_sprite_controls.has(sprite_id), "Final production sync did not erase fresh wrapper"):
		return false
	if not _expect(is_instance_valid(fresh_wrapper) and fresh_wrapper.is_queued_for_deletion(), "Final production sync did not queue fresh wrapper for deletion"):
		return false
	await process_frame
	return _expect(not is_instance_valid(fresh_wrapper), "Fresh wrapper remained valid after final cleanup frame")


func _test_layout_handoff() -> bool:
	var parent := Control.new()
	root.add_child(parent)
	var view := Control.new()
	parent.add_child(view)
	var replacement := Control.new()
	parent.add_child(replacement)
	var run := MessageRun.new()
	var content := "Latin [β] 全角・文字
Next line"
	var style := {"font": {"size": -18}, "arrange": {"line_height": 21}}
	var regular := Style.message_end(content, 120, style)
	var ok := _expect(run.take(view, content, 120, style, 1).is_empty(), "A new renderer cannot inherit an initial layout")
	var caret := MessageRun.measure(content, 120, style, run, 1)
	var prepared: Dictionary = run._prepared.back()
	ok = _expect(caret == regular and is_same(run.take(view, content, 120, style, 1), prepared)
		and run.take(view, content, 120, style, 1).is_empty(), "Only the same current caret layout is transferred once") and ok
	for change: String in ["width", "style", "content", "paint", "font_revision", "font_resource", "fallback", "hidden", "rebind", "frame"]:
		MessageRun.measure(content, 120, style, run, 1)
		var renderer := view
		var text := content
		var width := 120
		var paint := 1
		var fallback := Layout.host_fallback
		var revision := FontProfile.revision()
		var cached_fonts := Style._fonts
		match change:
			"width": width = 119
			"style": style.arrange.line_height = 22
			"content": text += "!"
			"paint": paint = 2
			"font_revision": FontProfile._revision += 1
			"font_resource": Style._fonts = {}
			"fallback": Layout.host_fallback = FontVariation.new()
			"hidden": parent.modulate.a = 0.0
			"rebind": renderer = replacement
			"frame": await process_frame
		ok = _expect(run.take(renderer, text, width, style, paint).is_empty() and run._prepared.is_empty(),
			"No stale caret handoff after " + change) and ok
		style.arrange.line_height = 21
		Layout.host_fallback = fallback
		FontProfile._revision = revision
		Style._fonts = cached_fonts
		parent.modulate.a = 1.0
		run.take(view, content, 120, style, 1)
	parent.free()
	return ok


func _expect(condition: bool, message: String) -> bool:
	if not condition:
		printerr("FAIL ", message)
	return condition
