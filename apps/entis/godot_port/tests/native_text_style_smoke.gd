extends SceneTree

const Style = preload("res://scripts/native_text_style.gd")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_check_projection(Label.new(), false)
	_check_projection(RichTextLabel.new(), true)
	_check_authored_layout()
	for failure: String in failures:
		printerr("FAIL ", failure)
	if failures.is_empty():
		print("PASS authored text theme projection and reused label reset")
	quit(0 if failures.is_empty() else 1)


func _check_projection(control: Control, rich: bool) -> void:
	var font_key := "normal_font" if rich else "font"
	var size_key := "normal_font_size" if rich else "font_size"
	var color_key := "default_color" if rich else "font_color"
	var spacing_key := "line_separation" if rich else "line_spacing"
	Style.apply(control, {
		"font": {"face": "sans-serif", "size": 20, "bold": "true", "italic": "true"},
		"arrange": {"align": "center", "line_height": 36},
		"text": {"color": "00123456h", "transparency": 64},
		"shadow": {"color": "00FEDCBAH", "transparency": 128, "x": 3, "y": 5},
	}, true)
	var font := control.get_theme_font(font_key) as SystemFont
	var mode := control.get_class()
	_expect(font != null and font.font_names == PackedStringArray(["sans-serif"]) and font.font_weight == 700 and font.font_italic, mode + " authored font")
	_expect(control.get_theme_font_size(size_key) == 20, mode + " authored size")
	_expect(control.get_theme_color(color_key).is_equal_approx(Color(18.0 / 255, 52.0 / 255, 86.0 / 255, 0.75)), mode + " authored text color")
	var shadow := Color(254.0 / 255, 220.0 / 255, 186.0 / 255, 0.5)
	_expect(control.get_theme_color("font_shadow_color").is_equal_approx(shadow) and control.get_theme_color("font_outline_color").is_equal_approx(shadow), mode + " shadow and outline colors")
	_expect(control.get_theme_constant("shadow_offset_x") == 3 and control.get_theme_constant("shadow_offset_y") == 5 and control.get_theme_constant("outline_size") == 2, mode + " shadow and outline geometry")
	_expect(control.get_theme_constant(spacing_key) == 36 - roundi(control.get_theme_font(font_key).get_height(20)), mode + " line spacing")
	_expect(control.get("horizontal_alignment") == HORIZONTAL_ALIGNMENT_CENTER and control.get("vertical_alignment") == VERTICAL_ALIGNMENT_TOP, mode + " alignment")
	Style.apply(control, {"arrange": {"align": "right"}})
	_expect(not control.has_theme_font_override(font_key) and control.get_theme_font_size(size_key) == 16, mode + " reused font reset and default")
	_expect(control.get_theme_color(color_key) == Color.WHITE and control.get_theme_color("font_shadow_color") == Color.TRANSPARENT and control.get_theme_color("font_outline_color") == Color.TRANSPARENT, mode + " reset colors")
	_expect(control.get_theme_constant(spacing_key) == 0 and control.get_theme_constant("outline_size") == 0 and control.get_theme_constant("shadow_offset_x") == 0 and control.get_theme_constant("shadow_offset_y") == 0, mode + " reset geometry")
	_expect(control.get("horizontal_alignment") == HORIZONTAL_ALIGNMENT_RIGHT, mode + " alignment update")
	control.free()


func _expect(condition: bool, description: String) -> void:
	if not condition:
		failures.append(description)

func _check_authored_layout() -> void:
	var style := {"font": {"face":"ＭＳ 明朝", "size":"-27", "bold":"true", "italic":"true"},
		"arrange": {"line_height": 38}}
	var label := RichTextLabel.new()
	Style.apply(label, style)
	_expect(label.get_theme_font_size("normal_font_size") == 27, "negative authored size is not clamped to one")
	var native := Style.layout_run("ABC", 200, style, true)
	_expect(native.get("em_size") == 27 and native.get("baseline") == 37, "negative em and message baseline are distinct")
	var left := Style.layout_run("日月", 200, style, true)
	var right := Style.layout_run("日月、火", left.caret.x, style, true)
	_expect(right.line_ends.size() >= 2 and right.line_ends[0] == 1, "line-start punctuation moves the previous character with it")
	_expect(right.caret.y >= 38, "wrap uses authored line step")
	var relative := Style.decode_message("\\s;-3:\\h;+2:\\b\\i\\f:本文")
	var offset_style := Style.apply_message_overrides({"font":{"size":27}, "arrange":{"line_height":38}}, relative)
	_expect(offset_style.font.size == 24 and offset_style.arrange.line_height == 40,
		"a signed message escape adjusts active height; it is not a signed LOGFONT request")
	_expect(Style._requested_faces(" ; A ;; B ; A") == PackedStringArray(["A", "B"]), "ordered face candidates")
	var old_families := Style._installed_families
	var old_enum := Style._families_enumerated
	Style._installed_families = {"first":"First", "second":"Second", "ms mincho":"MS Mincho"}
	Style._families_enumerated = true
	_expect(Style._resolved_faces("Absent;Second;First") == PackedStringArray(["Second"]), "select first installed family in authored order")
	_expect(Style._resolved_faces("ＭＳ 明朝;First") == PackedStringArray(["MS Mincho"]), "localized name resolves same installed family")
	_expect(Style._resolved_faces("Absent;Last") == PackedStringArray(["Last"]), "none installed leaves GDI-style final request")
	Style._families_enumerated = old_enum
	Style._installed_families = old_families
	var font: Font = label.get_theme_font("normal_font")
	_expect(Style.Layout.resolve_size(font, 0) == 16, "zero asks for default, not one pixel")
	_expect(Style.Layout.resolve_size(font, 27) <= 27, "positive cell height uses a bounded em")
	label.free()
