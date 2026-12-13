class_name HyStageTransition
extends RefCounted
## The title profile resolves script selectors before the renderer sees them.
## Asset indexes and supervisor/menu selectors are separate namespaces.

enum Paint { CUT, UNIFORM, RULE, UNSUPPORTED, LEGACY, MISSING_RULE, WATER, MISSING_WATER }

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
		mask: PackedByteArray, tick: int) -> PackedByteArray:
	# Native special endpoints 41172A/4117DE copy a whole source.
	if tick <= 0:
		return old
	if tick >= 32:
		return incoming
	var weights := PackedByteArray()
	weights.resize(256)
	for m in 256:
		# 4C63E6: expand a saturated nibble, then the 32-bit scalar
		# 4C5554 weights incoming by ceil(alpha/2) out of 128.
		var alpha := 17 * clampi(m + 8 * tick - 240, 0, 15)
		weights[m] = (alpha + 1) >> 1
	for i in mask.size():
		var weight := weights[mask[i]]
		if weight == 0:
			continue
		var j := i * 4
		if weight == 128:
			for c in 4:
				old[j + c] = incoming[j + c]
		else:
			for c in 4:
				var before := old[j + c]
				old[j + c] = before + (((incoming[j + c] - before) * weight) >> 7)
	return old
