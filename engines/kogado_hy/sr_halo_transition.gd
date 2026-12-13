extends RefCounted
## Stage selector 15 / k12, fixed outgoing and incoming snapshot RGBA8.
## Colors follow the native scalar interpolation; presentation cadence,
## native dirty-source refresh, RGB565 and MMX are separate observations.

const SIZE := Vector2i(640, 480)
const END_PHASE := 37
const RESOURCE_NAMES := [
	"SR/HaloBack.bmp", "SR/HaloBlueB.bmp", "SR/HaloYellowB.bmp",
	"SR/HaloYellowS.bmp", "SR/HaloBlueS.bmp", "SR/HaloGreen.bmp",
]
const RESOURCE_SIZES := [
	Vector2i(200, 200), Vector2i(180, 180), Vector2i(101, 101),
	Vector2i(72, 72), Vector2i(41, 41), Vector2i(24, 24),
]
const EARLY_WEIGHTS := [0, 32, 43, 64, 128]
const PATH_SLOPES := [240, 84, 366, 160, 292]

# Bind once for this transition. These bytes are never painted into the
# decoded asset or the owner's outgoing stage snapshot.
var _assets: Array[PackedByteArray] = []
var _graded := PackedByteArray()
var _early := PackedByteArray()
var _early_phase := 0


func clear() -> void:
	_assets.clear()
	_graded = PackedByteArray()
	_early = PackedByteArray()
	_early_phase = 0


func bind(load_surface: Callable, names: PackedStringArray) -> bool:
	clear()
	if names.size() != RESOURCE_SIZES.size() or not load_surface.is_valid():
		return false
	var decoded: Array[PackedByteArray] = []
	for i in names.size():
		var sprite := load_surface.call(names[i]) as UrgalSurface
		if sprite == null or not sprite.is_valid() or sprite.image.get_size() != RESOURCE_SIZES[i] \
				or sprite.image.get_format() != Image.FORMAT_RGBA8:
			return false
		decoded.append(sprite.image.get_data())
	_assets = decoded
	return true


# 411A44..411A85 uses a distinct speed and floor-centered full rectangle
# for each sprite. Here phase >=5, size and speed are nonnegative.
static func sprite_origin(index: int, phase: int, size: Vector2i) -> Vector2i:
	var distance := int((phase - 5) * int(PATH_SLOPES[index]) / 32)
	return Vector2i(int(4 * distance / 3) - (size.x >> 1), distance - (size.y >> 1))


# 4CD860 copies additive RGB intensities. Native resources have no alpha
# channel; the fourth RGBA byte belongs to the port's canvas, not the sprite.
static func add_clipped(destination: PackedByteArray, bounds: Vector2i,
		sprite: PackedByteArray, size: Vector2i, origin: Vector2i) -> PackedByteArray:
	var left := maxi(0, -origin.x)
	var top := maxi(0, -origin.y)
	var right := mini(size.x, bounds.x - origin.x)
	var bottom := mini(size.y, bounds.y - origin.y)
	if left >= right or top >= bottom:
		return destination
	for y in range(top, bottom):
		var s := (y * size.x + left) * 4
		var d := ((y + origin.y) * bounds.x + left + origin.x) * 4
		for x in range(left, right):
			destination[d] = mini(255, destination[d] + sprite[s])
			destination[d + 1] = mini(255, destination[d + 1] + sprite[s + 1])
			destination[d + 2] = mini(255, destination[d + 2] + sprite[s + 2])
			d += 4
			s += 4
	return destination


func _grade(old: PackedByteArray) -> PackedByteArray:
	# 4118FB ToneChange(0x404040), followed by 411916 SaturationAdd
	# at 0,0. In the scalar RGB path that tone halves each 8-bit color.
	var pixels := old.duplicate()
	for k in range(0, pixels.size(), 4):
		pixels[k] = pixels[k] >> 1
		pixels[k + 1] = pixels[k + 1] >> 1
		pixels[k + 2] = pixels[k + 2] >> 1
	return add_clipped(pixels, SIZE, _assets[0], RESOURCE_SIZES[0], Vector2i.ZERO)


func frame(old: PackedByteArray, incoming: PackedByteArray, phase: int, blend: Callable) -> PackedByteArray:
	if phase <= 0:
		return old
	if phase >= END_PHASE:
		return incoming
	# Both valid stage surfaces are a precondition of the staged invocation.
	# No invented active transition for a partial or malformed asset binding.
	var bytes := SIZE.x * SIZE.y * 4
	if _assets.size() != RESOURCE_SIZES.size() or old.size() != bytes or incoming.size() != bytes:
		return PackedByteArray()
	if _graded.is_empty():
		_graded = _grade(old)
		_early = old
	if phase <= 4:
		# 411937/411997 -> 4CD834 -> 4CD510: the old target itself is
		# the first source. Draws at p1..4 cumulatively approach graded
		# outgoing; repeated renders of one phase must not reapply it.
		if phase < _early_phase:
			_early = old
			_early_phase = 0
		while _early_phase < phase:
			_early_phase += 1
			var weight := int(EARLY_WEIGHTS[_early_phase])
			_early = _graded if weight == 128 else blend.call(_early.duplicate(), _graded, weight)
		return _early
	# 411A03 blends the fixed graded outgoing and new stage in that order.
	# 411A9A then adds each sprite, clipped against the stage dimensions.
	var weight := 4 * phase - 20
	var pixels: PackedByteArray = _graded.duplicate() if weight == 0 else blend.call(_graded.duplicate(), incoming, weight)
	for i in PATH_SLOPES.size():
		var size: Vector2i = RESOURCE_SIZES[i + 1]
		pixels = add_clipped(pixels, SIZE, _assets[i + 1], size, sprite_origin(i, phase, size))
	return pixels
