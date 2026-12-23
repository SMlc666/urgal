extends RefCounted
## SR High lyrics: 2x ink, four-cardinal subtractive shadow, then additive ink.
## Font availability/ink comes from the host's selected Hy face rather than GDI.
const EM := 48
const MAX_NORMAL_PIXELS := 16384
var _source_font: HyBitmapFont
var _font: HyBitmapFont
var _source_revision := -1
var _label := ""
var _bounds := Vector2i.ZERO
var _x_clip := Rect2i()
var _prepared := false
var _pixels := PackedInt32Array() # x, y, subtract, add
var _base := PackedByteArray()
var _result: Image
var _result_rect := Rect2i()
var _normal_key: Array = []


func draw(dst: UrgalSurface, label: String, rect: Rect2i, source_font: HyBitmapFont) -> void:
	if label.is_empty() or rect.size.x < 3 or rect.size.y < 3 or source_font == null \
		or not dst.is_valid() or dst.image.get_format() != Image.FORMAT_RGBA8:
		return
	# Normal and High own the same one previous composed region, not a
	# collection of song/line images. Their glyph/shadow rules differ.
	if not _normal_key.is_empty():
		_normal_key.clear()
		_result = null
	if source_font != _source_font or source_font.glyph_revision() != _source_revision:
		_source_font = source_font
		_source_revision = source_font.glyph_revision()
		_font = source_font.scaled_face(EM)
		_prepared = false
	if not _prepared or label != _label or rect.size != _bounds:
		_prepare(label, rect.size)
	if _pixels.is_empty():
		return
	var requested := Rect2i(rect.position + _x_clip.position, _x_clip.size)
	var target := requested.intersection(Rect2i(Vector2i.ZERO, dst.image.get_size()))
	if not target.has_area():
		return
	var before := dst.image.get_region(target).get_data()
	if _result == null or _base != before or target != _result_rect:
		_base = before
		_result_rect = target
		_result = Image.create_from_data(target.size.x, target.size.y, false, Image.FORMAT_RGBA8,
			compose(before, target.size, target.position - rect.position, _pixels))
	dst.image.blit_rect(_result, Rect2i(Vector2i.ZERO, target.size), target.position)


func draw_normal(dst: UrgalSurface, label: String, rect: Rect2i, font: HyBitmapFont) -> void:
	if font == null or not dst.is_valid() or label.is_empty():
		return
	var size := dst.image.get_size()
	var target := rect.intersection(Rect2i(Vector2i.ZERO, size))
	if not target.has_area() or target.get_area() > MAX_NORMAL_PIXELS \
			or dst.image.get_format() != Image.FORMAT_RGBA8 or dst.image.has_mipmaps():
		font.draw_text_wrapped(dst, label, rect, Color.WHITE, Color(0, 0, 0, 0.9), 24)
		return
	var rev := font.glyph_revision()
	var key := [font, rev, label, rect, target, size]
	var before := dst.image.get_region(target).get_data()
	if _normal_key == key and _result != null and _base == before:
		dst.image.blit_rect(_result, Rect2i(Vector2i.ZERO, target.size), target.position)
		return
	# The lower layers (including a hit-clef crossing WordP) can change.
	# Rasterize into the actual destination unless those bytes match.
	font.draw_text_wrapped(dst, label, rect, Color.WHITE, Color(0, 0, 0, 0.9), 24)
	if rev == font.glyph_revision() and font.has_stable_glyphs(label):
		_normal_key = key
		_base = before
		_result = dst.image.get_region(target)
	else:
		_normal_key.clear()
		_result = null


func _prepare(label: String, size: Vector2i) -> void:
	_label = label
	_bounds = size
	_result = null
	var doubled := size * 2
	var raster := Image.create_empty(doubled.x, doubled.y, false, Image.FORMAT_RGBA8)
	raster.fill(Color.BLACK)
	var byte_lengths := PackedInt32Array()
	var byte_count := 0
	for i in label.length():
		var codepoint := label.unicode_at(i)
		var byte_len := 2 if UrgalCp932Decoder.has_double_byte_glyph(codepoint) else 1
		byte_lengths.append(byte_len)
		byte_count += byte_len
	var center := int((size.x - byte_count * 12) / 2)
	var x := size.x - byte_count * 12 + 2
	var clip := Rect2i(Vector2i.ZERO, doubled)
	for i in label.length():
		var glyph := _font._get_glyph(label.unicode_at(i))
		var ink: Image = glyph.img
		if ink != null and not ink.is_empty():
			var offset: Vector2i = glyph.off
			HyBitmapFont._blit_glyph_tinted(raster, ink, x + offset.x, EM - 1 + offset.y, Color.WHITE, clip)
		x += byte_lengths[i] * 24
	var pad := maxi(0, center - 4)
	_x_clip = Rect2i(pad, 0, size.x - 2 * pad, size.y)
	_pixels = reduce_to_planes(raster.get_data(), size, _x_clip)
	# A temporary font-atlas read failure must not pin fallback ink.
	_prepared = _font.has_stable_glyphs(label)


static func reduce_to_planes(rgba_2x: PackedByteArray, size: Vector2i, clip: Rect2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	if size.x < 3 or size.y < 3 or rgba_2x.size() != size.x * size.y * 16:
		return out
	var coverage := PackedByteArray()
	coverage.resize(size.x * size.y)
	var stride := size.x * 8
	for y in size.y:
		var row := 2 * y * stride
		for x in size.x:
			var j := row + 8 * x
			coverage[y * size.x + x] = (rgba_2x[j] + rgba_2x[j+4] + rgba_2x[j+stride] + rgba_2x[j+stride+4]) >> 2
	var domain := clip.intersection(Rect2i(Vector2i.ZERO, size))
	for y in range(domain.position.y, domain.end.y):
		var row := y * size.x
		for x in range(domain.position.x, domain.end.x):
			var at := row + x
			var ink := coverage[at]
			var shadow := 0
			if x > 0 and x < size.x - 1:
				if y < size.y - 2:
					shadow += coverage[at + size.x]
				if y > 1:
					shadow += coverage[at - size.x]
			if y > 0 and y < size.y - 1:
				if x < size.x - 2:
					shadow += coverage[at + 1]
				if x > 1:
					shadow += coverage[at - 1]
			if ink + shadow > 0:
				out.append(x)
				out.append(y)
				out.append(mini(255, shadow))
				out.append(ink)
	return out


static func compose(background: PackedByteArray, size: Vector2i, origin: Vector2i, pixels: PackedInt32Array) -> PackedByteArray:
	var rgba := background.duplicate()
	for i in range(0, pixels.size(), 4):
		var x := pixels[i] - origin.x
		var y := pixels[i+1] - origin.y
		if x < 0 or y < 0 or x >= size.x or y >= size.y:
			continue
		var at := (y * size.x + x) * 4
		var subtract := pixels[i+2]
		var add := pixels[i+3]
		for channel in 3:
			rgba[at + channel] = mini(255, maxi(0, rgba[at + channel] - subtract) + add)
	return rgba
