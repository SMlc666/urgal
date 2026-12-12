extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const Style = preload("res://scripts/native_text_style.gd")

func _initialize() -> void:
	var sprite := Host.HostSprite.new()
	sprite.is_message_sprite = true
	sprite.size = Vector2i(300, 120)
	sprite.message_style = {"font": {"size": "16"}, "arrange": {"line_height": "20"}}
	sprite.message_char_speed_ms = 20
	sprite.message_fade_ms = 10
	var marked := "\\s;36:\\h;38:\\nb\\ni\\f:文字\n[TEST]"
	sprite.output_message(marked)
	var effective := sprite.display_message_style()
	var passed: bool = (
		sprite.text_content == marked and sprite.display_text() == "文字\n[TEST]"
		and effective.font.size == 36 and effective.arrange.line_height == 38
		and sprite.message_style.font.size == "16"
		and sprite.get_message_cursor_pos() == Style.message_end("文字\n[TEST]", 300, effective)
		and sprite.message_visible_count == 0
	)
	sprite.advance_message(21)
	passed = passed and sprite.message_visible_count == 2
	sprite.advance_message(149)
	passed = passed and not sprite.message_pending and sprite.message_visible_count == 9
	sprite.move_message_cursor_pos(0, 40)
	sprite.output_message("\\s:\\h:\\b\\i\\f;Serif:next")
	passed = passed and sprite.message_retained_runs.size() == 1
	if not sprite.message_retained_runs.is_empty():
		var retained: Dictionary = sprite.message_retained_runs[0]
		passed = passed and retained.content == "文字\n[TEST]" and retained.style.font.size == 36
	effective = sprite.display_message_style()
	passed = passed and effective.font.bold == "true" and effective.font.italic == "true" and effective.font.face == "Serif"
	passed = passed and Style.decode_message("\\s;36: literal").content == "\\s;36: literal"
	sprite.is_message_sprite = false
	passed = passed and sprite.display_text() == sprite.text_content
	if not passed:
		push_error("native_message_font_escape_smoke failed")
	else:
		print("PASS authored font escapes in reveal, caret, retained text and literal boundaries")
	quit(0 if passed else 1)
