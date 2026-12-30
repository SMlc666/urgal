extends RefCounted
## Cached or batched ERI decodes are shared read-only. Keep ownership on the
## Image identity itself: a live sprite can outlast eviction of its cache key.
const SHARED_DECODE := &"_entis_shared_decoded_image"


static func mark_shared(image: Image, frames: Array) -> void:
	image.set_meta(SHARED_DECODE, true)
	for frame: Image in frames:
		frame.set_meta(SHARED_DECODE, true)


static func owned_copy(source: Image) -> Image:
	var copy := source.duplicate() as Image
	if copy.has_meta(SHARED_DECODE):
		copy.remove_meta(SHARED_DECODE)
	return copy


static func writable(source: Image) -> Image:
	return owned_copy(source) if source.has_meta(SHARED_DECODE) else source


static func create_transparent(width: int, height: int) -> Dictionary:
	# Allocate the entire private image/texture owner before a caller retires
	# its live source. Preserve CreateSprite's historical 1px minimum.
	var w := maxi(1, width)
	var h := maxi(1, height)
	if w > Image.MAX_WIDTH or h > Image.MAX_HEIGHT:
		return {}
	var image := Image.create(w, h, false, Image.FORMAT_RGBA8)
	if image == null or image.is_empty():
		return {}
	image.fill(Color(0, 0, 0, 0))
	var texture := ImageTexture.create_from_image(image)
	if texture == null:
		return {}
	return {"image": image, "texture": texture}


static func replace_frame_refs(frames: Array[Image], previous: Image, replacement: Image) -> Array[Image]:
	if not frames.has(previous):
		return frames
	var owned_frames := frames.duplicate()
	for index in owned_frames.size():
		if owned_frames[index] == previous:
			owned_frames[index] = replacement
	return owned_frames
