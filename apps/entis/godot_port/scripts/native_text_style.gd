extends RefCounted
## Godot theme projection and logical caret from the same authored text metrics.


const Layout = preload("res://scripts/native_text_layout.gd")
const CustomFontProfile = preload("res://scripts/custom_font_profile.gd")
const DEFAULT_FACE := "ＭＳ Ｐゴシック"
static var _installed_families: Dictionary = {}
static var _families_enumerated := false
static var _fonts: Dictionary = {}
static var _message_style_prefix: RegEx


## Grammar emitted by the game's CreateMessageEscapeSequence. Require its full
## header so literal or unrelated escapes aren't swallowed. Empty numeric and
## face fields inherit the attached style; explicit b/i controls override it.
static func decode_message(content: String) -> Dictionary:
	if not content.begins_with("\\s"):
		return {"content": content}
	if _message_style_prefix == null:
		_message_style_prefix = RegEx.create_from_string(r"^\\s(?:;([+-]?[0-9]{1,3}))?:\\h(?:;([+-]?[0-9]{1,3}))?:(\\b|\\nb)(\\i|\\ni)\\f(?:;([^:\r\n]{1,128}))?:")
	var header := _message_style_prefix.search(content)
	if header == null:
		return {"content": content}
	var overrides := {"content": content.substr(header.get_end()), "bold": header.get_string(3) == "\\b", "italic": header.get_string(4) == "\\i"}
	var size := header.get_string(1)
	var line_height := header.get_string(2)
	var face := header.get_string(5)
	# Unlike a LOGFONT height in a form, signs in message escapes mean
	# a relative change to the active style.
	if not size.is_empty():
		overrides["size_offset" if size.begins_with("+") or size.begins_with("-") else "size"] = size.to_int()
	if not line_height.is_empty() and (line_height.to_int() != 0 or line_height.length() > 1):
		overrides["line_height_offset" if line_height.begins_with("+") or line_height.begins_with("-") else "line_height"] = line_height.to_int()
	if not face.is_empty():
		overrides["face"] = face
	return overrides


static func apply_message_overrides(base: Dictionary, overrides: Dictionary) -> Dictionary:
	if not overrides.has("bold"):
		return base
	var font: Dictionary = base.get("font", {})
	var bold := "true" if overrides["bold"] else "false"
	var italic := "true" if overrides["italic"] else "false"
	if not overrides.has("size") and not overrides.has("size_offset") and not overrides.has("line_height") and not overrides.has("line_height_offset") and not overrides.has("face") and font.get("bold", "false") == bold and font.get("italic", "false") == italic:
		return base
	var result := base.duplicate(true)
	font = result.get("font", {})
	font["bold"] = bold
	font["italic"] = italic
	if overrides.has("size"):
		font["size"] = overrides["size"]
	elif overrides.has("size_offset"):
		font["size"] = int(font.get("size", 16)) + int(overrides["size_offset"])
	if overrides.has("face"):
		font["face"] = overrides["face"]
	result["font"] = font
	if overrides.has("line_height") or overrides.has("line_height_offset"):
		var arrange: Dictionary = result.get("arrange", {})
		arrange["line_height"] = overrides["line_height"] if overrides.has("line_height") else (
			int(arrange.get("line_height", 16)) + int(overrides["line_height_offset"]))
		result["arrange"] = arrange
	return result



static func apply(label: Control, style: Dictionary, font_bordering: bool = false) -> void:
	var font: Dictionary = style.get("font", {})
	var arrange: Dictionary = style.get("arrange", {})
	var text: Dictionary = style.get("text", {})
	var shadow: Dictionary = style.get("shadow", {})
	var rich := label is RichTextLabel
	var font_key := "normal_font" if rich else "font"
	var font_size_key := "normal_font_size" if rich else "font_size"
	var color_key := "default_color" if rich else "font_color"
	var spacing_key := "line_separation" if rich else "line_spacing"
	var resolved_font := _primary_font(font) if style.has("font") else null
	if resolved_font != null:
		label.add_theme_font_override(font_key, resolved_font)
	else:
		label.remove_theme_font_override(font_key)
	var font_size := _font_size(font)
	label.add_theme_font_size_override(font_size_key, font_size)
	label.add_theme_color_override(color_key, _color(text))
	label.add_theme_color_override("font_shadow_color", _color(shadow) if not shadow.is_empty() else Color.TRANSPARENT)
	label.add_theme_constant_override("shadow_offset_x", int(shadow.get("x", 0)))
	label.add_theme_constant_override("shadow_offset_y", int(shadow.get("y", 0)))
	label.add_theme_constant_override("outline_size", 2 if font_bordering else 0)
	label.add_theme_color_override("font_outline_color", _color(shadow) if font_bordering and not shadow.is_empty() else Color.TRANSPARENT)
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	label.horizontal_alignment = _alignment(arrange)
	label.add_theme_constant_override(spacing_key, _line_spacing(arrange, label.get_theme_font(font_key), font_size))


## Host caret, the visible glyph surface and CPU bitmap use exactly
## this run layout. The retained RichTextLabel theme is only an adapter.
static func layout_run(content: String, width: int, style: Dictionary, message: bool = false) -> Dictionary:
	var fonts := layout_fonts(style)
	if fonts[0] == null:
		return {"ok": false}
	var attributes: Dictionary = style.get("font", {})
	var requested := int(attributes.get("size", 16))
	return Layout.build(content, fonts[0], Layout.resolve_size(fonts[0], requested), width, style.get("arrange", {}), message, fonts[1])


static func layout_fonts(style: Dictionary) -> Array[Font]:
	var attributes: Dictionary = style.get("font", {})
	var authored := _authored_font(attributes) if style.has("font") else null
	var custom := CustomFontProfile.replacement_font(_resolved_family(authored)) if authored != null else null
	var font: Font = custom if custom != null else authored
	if font == null:
		font = ThemeDB.get_default_theme().get_font("normal_font", "RichTextLabel")
	return [font, authored if custom != null else CustomFontProfile.fallback_font()]


static func revision() -> int:
	return CustomFontProfile.revision()


static func preview_run(content: String, width: int, attributes: Dictionary, candidate: Font, mode: String, family: String) -> Dictionary:
	var authored := _authored_font(attributes)
	var replace := candidate != null and mode == CustomFontProfile.MODE_REPLACE and family == _resolved_family(authored)
	var font: Font = candidate if replace else authored
	var missing: Font = authored if replace else candidate if mode == CustomFontProfile.MODE_MISSING else null
	return Layout.build(content, font, Layout.resolve_size(font, int(attributes.get("size", -24))), width, {"line_height": 31}, false, missing)


static func _resolved_family(authored: SystemFont) -> String:
	var key := _family_key(authored.font_names[0])
	match key:
		"ms pゴシック": return CustomFontProfile.FACE_GOTHIC
		"ms 明朝": return CustomFontProfile.FACE_MINCHO
		_: return key


static func _primary_font(attributes: Dictionary) -> Font:
	var authored := _authored_font(attributes)
	var replacement := CustomFontProfile.replacement_font(_resolved_family(authored))
	return replacement if replacement != null else authored


static func message_end(content: String, width: int, style: Dictionary) -> Vector2i:
	return layout_run(content, width, style, true).get("caret", Vector2i.ZERO)


static func _family_key(face: String) -> String:
	var normalized := ""
	for i in face.length():
		var c := face.unicode_at(i)
		if c >= 0xff01 and c <= 0xff5e:
			c -= 0xfee0
		normalized += String.chr(32 if c == 0x3000 else c)
	return normalized.strip_edges().to_lower()


static func _requested_faces(face: String) -> PackedStringArray:
	var names := PackedStringArray()
	for entry: String in face.split(";", false):
		var name := entry.strip_edges()
		if not name.is_empty() and not names.has(name):
			names.append(name)
	return names


static func _resolved_faces(face: String) -> PackedStringArray:
	# Use aliases for the same family, not a per-game font substitution.
	var aliases := {
		"ms ゴシック": "MS Gothic", "ms pゴシック": "MS PGothic",
		"ms 明朝": "MS Mincho", "ms p明朝": "MS PMincho",
	}
	var requested := _requested_faces(face)
	if requested.is_empty():
		requested.append(DEFAULT_FACE)
	if not _families_enumerated:
		_families_enumerated = true
		for family: String in OS.get_system_fonts():
			_installed_families[_family_key(family)] = family
	for family: String in requested:
		var key := _family_key(family)
		if _installed_families.has(key):
			return PackedStringArray([_installed_families[key]])
		var alias := str(aliases.get(key, ""))
		if not alias.is_empty() and _installed_families.has(_family_key(alias)):
			return PackedStringArray([_installed_families[_family_key(alias)]])
	# Keep GDI's last-candidate request; Godot's platform mapper and
	# missing-glyph fallback are not claimed to reproduce Windows here.
	var last: String = requested[-1]
	return PackedStringArray([str(aliases.get(_family_key(last), last))])


static func _authored_font(attributes: Dictionary) -> SystemFont:
	var face := str(attributes.get("face", DEFAULT_FACE))
	var weight := 700 if str(attributes.get("bold", "false")) == "true" else 400
	var italic: bool = str(attributes.get("italic", "false")) == "true"
	var key := [face, weight, italic]
	if _fonts.has(key):
		return _fonts[key] as SystemFont
	var font := SystemFont.new()
	font.font_names = _resolved_faces(face)
	font.font_weight = weight
	font.font_italic = italic
	if _fonts.size() >= 16:
		_fonts.erase(_fonts.keys()[0])
	_fonts[key] = font
	return font


static func _font_size(attributes: Dictionary) -> int:
	var value := clampi(int(attributes.get("size", 16)), -256, 256)
	return absi(value) if value != 0 else 16


static func _line_spacing(arrange: Dictionary, font: Font, size: int) -> int:
	return int(arrange["line_height"]) - roundi(font.get_height(size)) if arrange.has("line_height") else 0


static func _alignment(arrange: Dictionary) -> HorizontalAlignment:
	match arrange.get("align", "left"):
		"center": return HORIZONTAL_ALIGNMENT_CENTER
		"right": return HORIZONTAL_ALIGNMENT_RIGHT
		_: return HORIZONTAL_ALIGNMENT_LEFT


static func _color(attributes: Dictionary) -> Color:
	var value := str(attributes.get("color", "00FFFFFFH")).to_upper().trim_suffix("H")
	var color := Color.hex(((value.hex_to_int() & 0xffffff) << 8) | 0xff)
	color.a = 1.0 - clampf(float(attributes.get("transparency", 0)) / 256.0, 0.0, 1.0)
	return color
