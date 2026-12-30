class_name HyBitmapFont
extends RefCounted

## Software Pixel Text Rasterizer for UrgalSurface (MesTextMaker equivalent).
## Renders fixed-pitch Japanese / ASCII text directly into RGBA8 pixels via Godot's
## TextServer glyph atlas (with 1px original drop shadow and 520px word-wrap) —
## ZERO Godot Label/RichTextLabel widgets, works identically in headless & GPU modes.

const GameFonts := preload("res://addons/urgal_core/text/game_fonts.gd")
var _faces: Array[Font] = [] # Keep every face alive while its TextServer RIDs are in use.
var _rids: Array[RID] = []
var _font_size: int = 20
var _glyph_cache: Dictionary = {}
var _metrics := RID()
var _reference_face: Font
var _glyph_revision := 0
var _faces_dirty := false
var missing: Dictionary = {}


func _init(font_size: int = 20, explicit_faces: Variant = null, reference_face: Font = null) -> void:
	_font_size = maxi(8, font_size)
	if explicit_faces != null:
		_faces.assign(explicit_faces)
	else:
		if OS.has_feature("android"):
			reference_face = GameFonts.bundled()
			_faces = GameFonts.stack(GameFonts.selected())
		var system := SystemFont.new()
		system.font_names = PackedStringArray([
			"MS Gothic", "ＭＳ ゴシック", "Noto Sans CJK JP", "Noto Sans JP",
			"IPAGothic", "Droid Sans Fallback", "DejaVu Sans", "Liberation Sans",
		])
		system.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
		_faces.append(system)
	_reference_face = reference_face
	for face in _faces:
		if not face.changed.is_connected(_on_face_changed):
			face.changed.connect(_on_face_changed)
	_refresh_faces()


func _on_face_changed() -> void:
	_glyph_revision += 1
	_faces_dirty = true


func _refresh_faces() -> void:
	_faces_dirty = false
	_glyph_cache.clear()
	missing.clear()
	_rids.clear()
	_metrics = RID()
	for face in _faces:
		for rid in face.get_rids():
			if rid.is_valid() and not _rids.has(rid):
				_rids.append(rid)
	# The user may change ink, not the reference advances or line breaks.
	if _reference_face != null and _faces.has(_reference_face) and not _reference_face.get_rids().is_empty():
		_metrics = _reference_face.get_rids()[0]


func scaled_face(px: int) -> HyBitmapFont:
	return HyBitmapFont.new(px, _faces, _reference_face)


func glyph_revision() -> int:
	return _glyph_revision


func has_stable_glyphs(text: String) -> bool:
	if _faces_dirty:
		return false
	# A returned placeholder can be a transient failure to read an atlas
	# image. _get_glyph deliberately does not cache those records.
	for i in text.length():
		var cp := text.unicode_at(i)
		if cp != 0x0a and cp != 0x0d and not _glyph_cache.has(cp):
			return false
	return true


func is_ready() -> bool:
	if _faces_dirty:
		_refresh_faces()
	return not _rids.is_empty()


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
		color: Color = Color.WHITE, shadow_color: Color = Color(0, 0, 0, 0.85),
		from_cell := Vector2i.ZERO) -> int:
	return _draw_text(dst, text, rect, color, shadow_color, cell.y, -1, cell.x, from_cell)


func _draw_text(dst: UrgalSurface, text: String, rect: Rect2i, color: Color, shadow_color: Color,
		line_height: int, max_chars: int, fixed_cell_width: int, from_cell := Vector2i.ZERO) -> int:
	## Rasterizes up to max_chars (or all if < 0) into dst inside rect. Returns drawn char count.
	if dst == null or not dst.is_valid() or text.is_empty():
		return 0
	var cx: int = rect.position.x + from_cell.x * fixed_cell_width
	var cy: int = rect.position.y + _font_size - 3 + from_cell.y * line_height
	var right_edge: int = rect.position.x + rect.size.x
	var bottom_edge: int = rect.position.y + rect.size.y
	if from_cell.y > 0 and cy > bottom_edge:
		return 0 # The complete draw would already have stopped at this row.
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
			if _metrics.is_valid() and g.has("ink"):
				# The 20 px JP face places U+FFE3 one row above the
				# original baseline. Keep ink within its own 23/24 px
				# line without moving the baseline, cursor or next line.
				var ink: Rect2i = g.ink
				var top := cy - (_font_size - 3)
				if ink.size.y <= line_height:
					gy = clampi(gy, top - ink.position.y, top + line_height - ink.end.y)
			var coverage: PackedByteArray
			if g.has("coverage_runs"):
				# Atlas crops are owned, immutable glyph snapshots. A wrapped
				# glyph seen only once stays on the original traversal; on a
				# repeat, share the existing bounded index with fixed cells.
				if g.coverage_runs == null:
					if fixed_cell_width > 0 or g.get("wrapped_seen", false):
						g.coverage_runs = _fixed_cell_coverage_runs(g_img)
						g.erase("wrapped_seen")
					else:
						g.wrapped_seen = true
				if g.coverage_runs != null:
					coverage = g.coverage_runs
			if shadow_color.a > 0.01:
				_blit_glyph_tinted(dst.image, g_img, gx + 1, gy + 1, shadow_color, rect, coverage)
			_blit_glyph_tinted(dst.image, g_img, gx, gy, color, rect, coverage)

		cx += adv
		drawn += 1
	return drawn


func _get_glyph(codepoint: int) -> Dictionary:
	if _faces_dirty:
		_refresh_faces()
	if _glyph_cache.has(codepoint):
		return _glyph_cache[codepoint]
	var ts := TextServerManager.get_primary_interface()
	var size_key := Vector2i(_font_size, 0)
	var advance := _font_size if codepoint >= 0x80 else int(_font_size / 2)
	if _metrics.is_valid():
		var reference := ts.font_get_glyph_index(_metrics, _font_size, codepoint, 0)
		if reference != 0:
			advance = maxi(1, roundi(ts.font_get_glyph_advance(_metrics, _font_size, reference).x))
	var blank := codepoint <= 0x20 or codepoint in [0xa0, 0x3000, 0x200b, 0xfeff]
	var transient := false
	for rid in _rids:
		var index := ts.font_get_glyph_index(rid, _font_size, codepoint, 0)
		if index == 0:
			continue
		var glyph := _extract_glyph_from_rid(ts, rid, size_key, index, advance)
		if _metrics.is_valid():
			glyph.adv = advance
		if blank or glyph.img != null and _has_ink(glyph.img):
			if _metrics.is_valid() and not blank:
				glyph.ink = glyph.img.get_used_rect()
			missing.erase(codepoint)
			_glyph_cache[codepoint] = glyph
			return glyph
		transient = true
	var rec := {"img": null, "off": Vector2i.ZERO, "adv": advance}
	if codepoint == 0x2252:
		# The one non-private CP932 symbol absent from the pinned face:
		# approximately equal to (≒), two bars and opposing dots.
		var width := maxi(6, advance - 4)
		var height := maxi(6, _font_size - 6)
		var symbol := Image.create(width, height, false, Image.FORMAT_RGBA8)
		symbol.fill(Color.TRANSPARENT)
		for y in [height / 3, 2 * height / 3]:
			symbol.fill_rect(Rect2i(0, y, width, 1), Color.WHITE)
		symbol.fill_rect(Rect2i(1, 0, 2, 2), Color.WHITE)
		symbol.fill_rect(Rect2i(width - 3, height - 2, 2, 2), Color.WHITE)
		rec.img = symbol
		rec.off = Vector2i(2, -height)
	elif not blank:
		# Exhausted coverage: distinguish a missing glyph from authored whitespace.
		missing[codepoint] = true
		var box := Image.create(maxi(4, advance - 2), _font_size - 4, false, Image.FORMAT_RGBA8)
		box.fill(Color.WHITE)
		box.fill_rect(Rect2i(1, 1, box.get_width() - 2, box.get_height() - 2), Color.TRANSPARENT)
		rec.img = box
		rec.off = Vector2i(1, -box.get_height())
	if not transient:
		_glyph_cache[codepoint] = rec
	return rec


static func _has_ink(image: Image) -> bool:
	if image.get_format() in [Image.FORMAT_RGBA8, Image.FORMAT_LA8]:
		return image.get_used_rect().has_area()
	for value in image.get_data():
		if value > 2:
			return true
	return false


func _extract_glyph_from_rid(ts: TextServer, rid: RID, size_key: Vector2i, glyph_idx: int, fallback_adv: int) -> Dictionary:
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
			rec["coverage_runs"] = null
	return rec


# Store (row, first column, past-end column) for exactly nonzero alpha.
# Sparse coverage only removes transparent samples; the blitter still
# reads every retained Color and uses the same alpha threshold and rounding.
static func _fixed_cell_coverage_runs(glyph: Image) -> PackedByteArray:
	var bpp := 2 if glyph.get_format() == Image.FORMAT_LA8 else (
		4 if glyph.get_format() == Image.FORMAT_RGBA8 else 0)
	var size := glyph.get_size()
	var area := size.x * size.y
	if bpp == 0 or glyph.has_mipmaps() or size.x > 64 or size.y > 64 or area < 64:
		return PackedByteArray()
	var data := glyph.get_data()
	var runs := PackedByteArray()
	var covered := 0
	for y in size.y:
		var first := -1
		for x in size.x:
			if data[(y * size.x + x) * bpp + bpp - 1] > 0:
				if first < 0:
					first = x
			elif first >= 0:
				runs.append(y)
				runs.append(first)
				runs.append(x)
				covered += x - first
				first = -1
		if first >= 0:
			runs.append(y)
			runs.append(first)
			runs.append(size.x)
			covered += size.x - first
		if runs.size() > area or covered * 5 > area * 4:
			return PackedByteArray() # Dense/pathological masks use the original scan.
	return runs


static func _blit_glyph_tinted(dst: Image, glyph: Image, dst_x: int, dst_y: int, tint: Color, clip: Rect2i,
		coverage := PackedByteArray()) -> void:
	var gw := glyph.get_width()
	var gh := glyph.get_height()
	var dw := dst.get_width()
	var dh := dst.get_height()
	var x0 := maxi(clip.position.x, 0)
	var y0 := maxi(clip.position.y, 0)
	var x1 := mini(clip.position.x + clip.size.x, dw)
	var y1 := mini(clip.position.y + clip.size.y, dh)
	var fmt := glyph.get_format()

	var sparse := dst != glyph and not coverage.is_empty() and is_finite(tint.a)
	for row in (int(coverage.size() / 3) if sparse else gh):
		var y := int(coverage[row * 3]) if sparse else row
		var py := dst_y + y
		if py < y0 or py >= y1:
			continue
		var first := int(coverage[row * 3 + 1]) if sparse else 0
		var end := int(coverage[row * 3 + 2]) if sparse else gw
		for x in range(maxi(first, x0 - dst_x), mini(end, x1 - dst_x)):
			var px := dst_x + x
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
