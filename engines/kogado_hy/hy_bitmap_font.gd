class_name HyBitmapFont
extends RefCounted

## Software Pixel Text Rasterizer for UrgalSurface (MesTextMaker equivalent).
## Renders fixed-pitch Japanese / ASCII text directly into RGBA8 pixels via Godot's
## TextServer glyph atlas (with 1px original drop shadow and 520px word-wrap) —
## ZERO Godot Label/RichTextLabel widgets, works identically in headless & GPU modes.

var _font: SystemFont = null
var _font_rid: RID = RID()
var _font_size: int = 20
var _glyph_cache: Dictionary = {} # int(codepoint) -> Dictionary{img: Image, off: Vector2i, adv: int}
var _tex_cache: Dictionary = {}   # int(tex_idx) -> Image


func _init(font_size: int = 20) -> void:
	_font_size = maxi(8, font_size)
	_font = SystemFont.new()
	_font.font_names = PackedStringArray([
		"MS Gothic",
		"ＭＳ ゴシック",
		"Noto Sans CJK JP",
		"Noto Sans JP",
		"IPAGothic",
		"Droid Sans Fallback",
		"DejaVu Sans",
		"Liberation Sans",
	])
	_font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	var rids := _font.get_rids()
	if not rids.is_empty():
		_font_rid = rids[0]


func is_ready() -> bool:
	return _font_rid.is_valid()


func draw_text_wrapped(
	dst: UrgalSurface,
	text: String,
	rect: Rect2i,
	color: Color = Color(1.0, 1.0, 1.0, 1.0),
	shadow_color: Color = Color(0.0, 0.0, 0.0, 0.85),
	line_height: int = 23,
	max_chars: int = -1
) -> int:
	return _draw_text(dst, text, rect, color, shadow_color, line_height, max_chars, 0)


func draw_text_cells(dst: UrgalSurface, text: String, rect: Rect2i, cell: Vector2i,
		color: Color = Color.WHITE, shadow_color: Color = Color(0, 0, 0, 0.85)) -> int:
	return _draw_text(dst, text, rect, color, shadow_color, cell.y, -1, cell.x)


func _draw_text(dst: UrgalSurface, text: String, rect: Rect2i, color: Color, shadow_color: Color,
		line_height: int, max_chars: int, fixed_cell_width: int) -> int:
	## Rasterizes up to max_chars (or all if < 0) into dst inside rect. Returns drawn char count.
	if dst == null or not dst.is_valid() or text.is_empty():
		return 0
	var cx: int = rect.position.x
	var cy: int = rect.position.y + _font_size - 3
	var right_edge: int = rect.position.x + rect.size.x
	var bottom_edge: int = rect.position.y + rect.size.y
	var drawn: int = 0
	var limit: int = text.length() if max_chars < 0 else mini(max_chars, text.length())

	for i in range(limit):
		var ch := text[i]
		if ch == "\r":
			continue
		if ch == "\n":
			cx = rect.position.x
			cy += line_height
			if cy > bottom_edge:
				break
			continue

		var code := text.unicode_at(i)
		var g := _get_glyph(code)
		var adv: int = fixed_cell_width if fixed_cell_width > 0 else int(g["adv"])
		if fixed_cell_width <= 0 and cx + adv > right_edge and cx > rect.position.x:
			cx = rect.position.x
			cy += line_height
			if cy > bottom_edge:
				break

		var g_img := g["img"] as Image
		if g_img != null and not g_img.is_empty():
			var off: Vector2i = g["off"]
			var gx := cx + off.x
			var gy := cy + off.y
			if shadow_color.a > 0.01:
				_blit_glyph_tinted(dst.image, g_img, gx + 1, gy + 1, shadow_color, rect)
			_blit_glyph_tinted(dst.image, g_img, gx, gy, color, rect)

		cx += adv
		drawn += 1
	return drawn


func _get_glyph(codepoint: int) -> Dictionary:
	if _glyph_cache.has(codepoint):
		return _glyph_cache[codepoint]

	var fallback_adv := _font_size if codepoint >= 0x80 else int(_font_size / 2)
	var rec := {"img": null, "off": Vector2i.ZERO, "adv": fallback_adv}
	if not _font_rid.is_valid():
		_glyph_cache[codepoint] = rec
		return rec

	var ts := TextServerManager.get_primary_interface()
	var size_key := Vector2i(_font_size, 0)
	var glyph_idx := ts.font_get_glyph_index(_font_rid, _font_size, codepoint, 0)
	if glyph_idx == 0:
		# Try fallback RIDs from SystemFont if primary doesn't have CJK glyph
		for rid in _font.get_rids():
			var gi := ts.font_get_glyph_index(rid, _font_size, codepoint, 0)
			if gi != 0:
				return _extract_glyph_from_rid(ts, rid, size_key, gi, codepoint, fallback_adv)
		_glyph_cache[codepoint] = rec
		return rec

	return _extract_glyph_from_rid(ts, _font_rid, size_key, glyph_idx, codepoint, fallback_adv)


func _extract_glyph_from_rid(ts: TextServer, rid: RID, size_key: Vector2i, glyph_idx: int, codepoint: int, fallback_adv: int) -> Dictionary:
	var adv_vec := ts.font_get_glyph_advance(rid, _font_size, glyph_idx)
	var adv := maxi(1, int(round(adv_vec.x))) if adv_vec.x > 0.5 else fallback_adv
	var rec := {"img": null, "off": Vector2i.ZERO, "adv": adv}

	var tex_idx := ts.font_get_glyph_texture_idx(rid, size_key, glyph_idx)
	if tex_idx >= 0:
		var uv := ts.font_get_glyph_uv_rect(rid, size_key, glyph_idx)
		var off := ts.font_get_glyph_offset(rid, size_key, glyph_idx)
		var atlas := ts.font_get_texture_image(rid, size_key, tex_idx)
		if atlas != null and not atlas.is_empty() and uv.size.x > 0 and uv.size.y > 0:
			var rx := clampi(int(floor(uv.position.x)), 0, atlas.get_width() - 1)
			var ry := clampi(int(floor(uv.position.y)), 0, atlas.get_height() - 1)
			var rw := clampi(int(ceil(uv.size.x)), 1, atlas.get_width() - rx)
			var rh := clampi(int(ceil(uv.size.y)), 1, atlas.get_height() - ry)
			var sub := atlas.get_region(Rect2i(rx, ry, rw, rh))
			rec["img"] = sub
			rec["off"] = Vector2i(int(round(off.x)), int(round(off.y)))
	_glyph_cache[codepoint] = rec
	return rec


static func _blit_glyph_tinted(dst: Image, glyph: Image, dst_x: int, dst_y: int, tint: Color, clip: Rect2i) -> void:
	var gw := glyph.get_width()
	var gh := glyph.get_height()
	var dw := dst.get_width()
	var dh := dst.get_height()
	var x0 := maxi(clip.position.x, 0)
	var y0 := maxi(clip.position.y, 0)
	var x1 := mini(clip.position.x + clip.size.x, dw)
	var y1 := mini(clip.position.y + clip.size.y, dh)
	var fmt := glyph.get_format()

	for y in range(gh):
		var py := dst_y + y
		if py < y0 or py >= y1:
			continue
		for x in range(gw):
			var px := dst_x + x
			if px < x0 or px >= x1:
				continue
			var gp := glyph.get_pixel(x, y)
			var cov := gp.a if (fmt == Image.FORMAT_RGBA8 or fmt == Image.FORMAT_LA8) else gp.r
			var a := cov * tint.a
			if a <= 0.01:
				continue
			var dp := dst.get_pixel(px, py)
			dst.set_pixel(px, py, Color(
				dp.r + (tint.r - dp.r) * a,
				dp.g + (tint.g - dp.g) * a,
				dp.b + (tint.b - dp.b) * a,
				1.0
			))
