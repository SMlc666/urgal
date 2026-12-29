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


static func replace_frame_refs(frames: Array[Image], previous: Image, replacement: Image) -> Array[Image]:
	if not frames.has(previous):
		return frames
	var owned_frames := frames.duplicate()
	for index in owned_frames.size():
		if owned_frames[index] == previous:
			owned_frames[index] = replacement
	return owned_frames
