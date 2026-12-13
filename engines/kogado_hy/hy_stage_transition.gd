class_name HyStageTransition
extends RefCounted
## The title profile resolves script selectors before the renderer sees them.
## Asset indexes and supervisor/menu selectors are separate namespaces.

enum Paint { CUT, UNIFORM, RULE, UNSUPPORTED, LEGACY, MISSING_RULE, WATER, MISSING_WATER, HALO, MISSING_HALO }

const BYTE_LANES := 0x00ff00ff

var paint: Paint
var kernel: int
var ticks: int
var mask_path: String
var resources: PackedStringArray
var draw_stepped: bool


func _init(kind: Paint, native_kernel := -1, tick_count := 0, asset := "",
		resource_paths := PackedStringArray(), step_on_draw := false) -> void:
	paint = kind
	kernel = native_kernel
	ticks = tick_count
	mask_path = asset
	resources = resource_paths
	draw_stepped = step_on_draw


static func legacy(selector: int) -> HyStageTransition:
	return HyStageTransition.new(Paint.LEGACY, -1, 0, HyOriginalLayout.get_fade_mask_path(selector))


# Native Stage kernel 14. LoadAlpha takes floor((R+G+B)/3) of the BMP
# palette color. The same extraction yields a soft edge, not red <= tick.
static func rule_mask_values(image: Image) -> PackedByteArray:
	var rgba := image.get_data()
	var mask := PackedByteArray()
	mask.resize(image.get_width() * image.get_height())
	for i in mask.size():
		var j := i * 4
		mask[i] = floori((rgba[j] + rgba[j + 1] + rgba[j + 2]) / 3.0)
	return mask


static func blend_rule_rgba(old: PackedByteArray, incoming: PackedByteArray,
		mask: PackedByteArray, tick: int, rule_kernel := 14, codec: Object = null) -> PackedByteArray:
	# Native special endpoints 41172A/4117DE copy a whole source.
	if tick <= 0:
		return old
	if tick >= 32:
		return incoming
	var weights := PackedByteArray()
	weights.resize(256)
	var progress := (16 if rule_kernel == 13 else 8) * tick
	for m in 256:
		var alpha: int
		if rule_kernel == 13:
			# 4123FC visits only 16-step values: 240 subtracts 15,
			# 256 uses the mask unchanged, 272 adds 16. At the
			# terminal 511 boundary the whole destination is copied.
			var pivot := 255 if progress < 256 else 256
			alpha = clampi(m + progress - pivot, 0, 255)
		else:
			# 4C63E6 expands a saturated nibble.
			alpha = 17 * clampi(m + progress - 240, 0, 15)
		# 32-bit scalar 4C5554 weights incoming by ceil(alpha/2)/128.
		weights[m] = (alpha + 1) >> 1
	if codec != null and codec.has_method("masked_crossfade_q7_rgba"):
		var accelerated: PackedByteArray = codec.call("masked_crossfade_q7_rgba", old, incoming, mask, weights)
		if accelerated.size() == old.size():
			return accelerated
	var src := old.to_int32_array()
	var dst := incoming.to_int32_array()
	for i in mask.size():
		var weight := weights[mask[i]]
		if weight == 0:
			continue
		var target := dst[i]
		if weight == 128:
			src[i] = target
			continue
		var inverse := 128 - weight
		var base := src[i]
		# c + floor((d-c)*w/128) = floor((c*(128-w)+d*w)/128).
		# Each pre-shift channel is <= 255*128, so it cannot carry into
		# the adjoining 16-bit lane. RGBA data uses two lane pairs.
		var rb := (((base & BYTE_LANES) * inverse + (target & BYTE_LANES) * weight) >> 7) & BYTE_LANES
		var ga := ((((base >> 8) & BYTE_LANES) * inverse + ((target >> 8) & BYTE_LANES) * weight) >> 7) & BYTE_LANES
		src[i] = rb | (ga << 8)
	return src.to_byte_array()
