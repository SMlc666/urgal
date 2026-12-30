class_name UrgalSurface
extends RefCounted

const _MediaDecoder := preload("res://addons/urgal_core/media/urgal_media_decoder.gd")

## Pixel-exact 2D Offscreen Bitmap Surface HAL (DirectDraw / Win32 DIB / TSurface equivalent).
## All emulated game graphics (backgrounds, sprites, original UI bitmaps, fonts, effects)
## composite strictly through pixel surfaces rather than Godot Control widgets.

var image: Image = null
var partial_alpha_codec: Object


func _init(width: int = 0, height: int = 0, fill_color: Color = Color(0, 0, 0, 1)) -> void:
	if width > 0 and height > 0:
		create(width, height, fill_color)


func create(width: int, height: int, fill_color: Color = Color(0, 0, 0, 1)) -> void:
	image = Image.create(maxi(1, width), maxi(1, height), false, Image.FORMAT_RGBA8)
	image.fill(fill_color)


func get_width() -> int:
	return image.get_width() if image != null else 0


func get_height() -> int:
	return image.get_height() if image != null else 0


func is_valid() -> bool:
	return image != null and not image.is_empty()


static func from_image(src_img: Image) -> UrgalSurface:
	var s: UrgalSurface = new()
	if src_img != null and not src_img.is_empty():
		s.image = src_img.duplicate()
		if s.image.get_format() != Image.FORMAT_RGBA8:
			s.image.convert(Image.FORMAT_RGBA8)
	return s


static func from_bytes(raw: PackedByteArray) -> UrgalSurface:
	var img := _MediaDecoder.decode_image(raw)
	if img == null:
		return null
	return from_image(img)


func fill_rect(rect: Rect2i, color: Color) -> void:
	if not is_valid():
		return
	image.fill_rect(rect, color)


func blit_rect(src: UrgalSurface, src_rect: Rect2i, dst_pos: Vector2i) -> void:
	if not is_valid() or src == null or not src.is_valid():
		return
	var sr := src_rect if src_rect.size != Vector2i.ZERO else Rect2i(0, 0, src.get_width(), src.get_height())
	image.blit_rect(src.image, sr, dst_pos)


func blit_alpha(src: UrgalSurface, src_rect: Rect2i, dst_pos: Vector2i, alpha_255: int = 255) -> void:
	if not is_valid() or src == null or not src.is_valid() or alpha_255 <= 0:
		return
	var sr := src_rect if src_rect.size != Vector2i.ZERO else Rect2i(0, 0, src.get_width(), src.get_height())
	if alpha_255 >= 255:
		if _can_copy_opaque_full(src, sr, dst_pos):
			image.blit_rect(src.image, sr, dst_pos)
		else:
			image.blend_rect(src.image, sr, dst_pos)
		return
	var w := mini(sr.size.x, get_width() - dst_pos.x)
	var h := mini(sr.size.y, get_height() - dst_pos.y)
	# Accelerate only wholly contained RGBA8 panels. Keep the reference loop
	# for clipping, self-blits, tiny tiles, and older or missing extensions.
	var codec := partial_alpha_codec
	if codec != null and codec.has_method("partial_alpha_rgba") and src.image != image \
			and image.get_format() == Image.FORMAT_RGBA8 and src.image.get_format() == Image.FORMAT_RGBA8 \
			and sr.has_area() and sr.position.x >= 0 and sr.position.y >= 0 \
			and sr.position.x <= src.get_width() - sr.size.x and sr.position.y <= src.get_height() - sr.size.y \
			and dst_pos.x >= 0 and dst_pos.y >= 0 and w == sr.size.x and h == sr.size.y \
			and sr.get_area() >= 1024:
		var patch := image.get_region(Rect2i(dst_pos, sr.size))
		var raw: PackedByteArray = codec.call("partial_alpha_rgba", patch.get_data(),
			src.image.get_region(sr).get_data(), alpha_255)
		if raw.size() == sr.get_area() * 4:
			patch.set_data(w, h, false, Image.FORMAT_RGBA8, raw)
			image.blit_rect(patch, Rect2i(Vector2i.ZERO, sr.size), dst_pos)
			return
	var a_scale := clampf(float(alpha_255) / 255.0, 0.0, 1.0)
	for y in range(h):
		var dy := dst_pos.y + y
		var sy := sr.position.y + y
		if dy < 0 or sy < 0 or sy >= src.get_height():
			continue
		for x in range(w):
			var dx := dst_pos.x + x
			var sx := sr.position.x + x
			if dx < 0 or sx < 0 or sx >= src.get_width():
				continue
			var sp := src.image.get_pixel(sx, sy)
			var a := sp.a * a_scale
			if a <= 0.001:
				continue
			var dp := image.get_pixel(dx, dy)
			image.set_pixel(dx, dy, Color(
				dp.r + (sp.r - dp.r) * a,
				dp.g + (sp.g - dp.g) * a,
				dp.b + (sp.b - dp.b) * a,
				1.0
			))


# Source alpha one makes replacement and source-over identical. Require an
# exact native scan of the current RGBA bytes; Image.detect_alpha is not exact
# at the near-opaque boundary. No cached opacity or mutable asset assumption.
func _can_copy_opaque_full(src: UrgalSurface, sr: Rect2i, pos: Vector2i) -> bool:
	var codec := partial_alpha_codec
	if codec == null or not codec.has_method("rgba8_is_fully_opaque") or src.image == image \
			or sr.position != Vector2i.ZERO or sr.size != src.image.get_size() \
			or sr.get_area() < 32768 or sr.get_area() > 16 * 1024 * 1024 \
			or image.get_format() != Image.FORMAT_RGBA8 or src.image.get_format() != Image.FORMAT_RGBA8 \
			or pos.x < 0 or pos.y < 0 or pos.x > get_width() - sr.size.x or pos.y > get_height() - sr.size.y:
		return false
	var raw := src.image.get_data()
	if raw.size() != sr.get_area() * 4: # No mip or extra data in the proof.
		return false
	var proof: Variant = codec.call("rgba8_is_fully_opaque", raw)
	return proof is bool and proof


func blit_colorkey(src: UrgalSurface, src_rect: Rect2i, dst_pos: Vector2i, key_color: Color = Color(1, 0, 1, 1), tolerance: float = 0.02) -> void:
	## Exact legacy 24-bit BMP ColorKey transparency blit (e.g. magenta 0xFF00FF or top-left pixel key).
	if not is_valid() or src == null or not src.is_valid():
		return
	var sr := src_rect if src_rect.size != Vector2i.ZERO else Rect2i(0, 0, src.get_width(), src.get_height())
	var w := mini(sr.size.x, get_width() - dst_pos.x)
	var h := mini(sr.size.y, get_height() - dst_pos.y)
	for y in range(h):
		var dy := dst_pos.y + y
		var sy := sr.position.y + y
		if dy < 0 or sy < 0 or sy >= src.get_height():
			continue
		for x in range(w):
			var dx := dst_pos.x + x
			var sx := sr.position.x + x
			if dx < 0 or sx < 0 or sx >= src.get_width():
				continue
			var sp := src.image.get_pixel(sx, sy)
			if absf(sp.r - key_color.r) <= tolerance and absf(sp.g - key_color.g) <= tolerance and absf(sp.b - key_color.b) <= tolerance:
				continue
			image.set_pixel(dx, dy, Color(sp.r, sp.g, sp.b, 1.0))


func blit_mask_wipe(src: UrgalSurface, mask: UrgalSurface, progress_0_255: int) -> void:
	## Exact grayscale rule-mask transition for image-authored wipes.
	if not is_valid() or src == null or not src.is_valid() or mask == null or not mask.is_valid():
		return
	var w := mini(get_width(), mini(src.get_width(), mask.get_width()))
	var h := mini(get_height(), mini(src.get_height(), mask.get_height()))
	var thresh := float(clampi(progress_0_255, 0, 255)) / 255.0
	for y in range(h):
		for x in range(w):
			var mv := mask.image.get_pixel(x, y).r
			if mv <= thresh:
				image.set_pixel(x, y, src.image.get_pixel(x, y))
