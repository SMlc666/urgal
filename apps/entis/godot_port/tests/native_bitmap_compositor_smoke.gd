extends SceneTree

const BitmapCompositor = preload("res://scripts/native_bitmap_compositor.gd")
const Geometry = preload("res://scripts/native_render_geometry.gd")

var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_same_depth_attachment_order()
	_test_masked_group()
	_test_scene_and_omissions()
	_test_bounds_and_budgets()
	_test_plain_affine()
	_test_byte_tone()
	if failures > 0:
		quit(1)
		return
	print("PASS scene-free bitmap compositor: shared paint order, pixels, omissions, limits, and affine DrawImage")
	quit(0)


func _test_byte_tone() -> void:
	var tone := BitmapCompositor.BitmapTone.new()
	var source := PackedByteArray()
	for i in range(256):
		tone.red.append(255 - i)
		tone.green.append((i + 109) % 256)
		tone.blue.append(i ^ 170)
		tone.alpha.append((i + 1) % 256)
		source.append_array(PackedByteArray([i, 255 - i, i ^ 85, i]))
	for flags: int in [0, 2]:
		tone.flags = flags
		var crop := Image.create_from_data(256, 1, false, Image.FORMAT_RGBA8, source)
		var expected := PackedByteArray()
		for i in range(256):
			var mapped := tone.quantize(tone.apply(crop.get_pixel(i, 0)))
			expected.append_array(PackedByteArray([mapped.r8, mapped.g8, mapped.b8, mapped.a8]))
		tone.remap_bytes(crop)
		_expect(crop.get_data() == expected, "RGBA8 remap matches the scalar tone including alpha and premultiplication")


func _test_same_depth_attachment_order() -> void:
	var parent := BitmapCompositor.Layer.new()
	parent.extent = Vector2i(2, 1)
	var first := _bitmap(Vector2i(2, 1), Color.RED, Vector2i.ZERO, 20)
	var farther := _bitmap(Vector2i(2, 1), Color.BLUE, Vector2i.ZERO, 50)
	var second := _bitmap(Vector2i(2, 1), Color.LIME, Vector2i.ZERO, 20)
	var nearer := _bitmap(Vector2i.ONE, Color.WHITE, Vector2i.RIGHT, -1)
	var third := _bitmap(Vector2i(2, 1), Color.YELLOW, Vector2i.ZERO, 20)
	parent.children = [first, farther, second, nearer, third]
	var order := BitmapCompositor.ordered_for_paint(parent.children)
	_expect(order == [farther, third, second, first, nearer],
		"Paint reverses equal-depth attachment order but preserves the signed native depth order")
	_expect(parent.children == [first, farther, second, nearer, third],
		"Paint does not modify the native source array")
	var result := BitmapCompositor.compose(parent)
	if _expect(result.status == BitmapCompositor.Status.OK and result.image != null, "Compose overlap test"):
		_expect(result.image.get_pixel(0, 0) == Color.RED and result.image.get_pixel(1, 0) == Color.WHITE,
			"First attachment at an equal depth stays above later attachments; smaller depths remain above it")


func _test_scene_and_omissions() -> void:
	var source := BitmapCompositor.Layer.new()
	source.extent = Vector2i(6, 6)
	source.visible = false
	source.transparency = 256
	source.transform = Geometry.sprite_transform(Vector2i(25, 37), Vector2i(3, 1), Vector2.ONE, 0.0, 90.0)
	source.background_enabled = true
	source.background = BitmapCompositor.packed_rgb(0x0000ff)
	var group := BitmapCompositor.Layer.new()
	group.z_order = 20
	group.transform = Geometry.sprite_transform(Vector2i(3, 1), Vector2i.ZERO, Vector2.ONE, 90.0, 90.0)
	group.transparency = 64
	group.children.append(_bitmap(Vector2i(2, 1), Color.RED, Vector2i.ZERO, 0))
	group.omitted_features = BitmapCompositor.Omission.SHADER
	var front := _bitmap(Vector2i.ONE, Color.LIME, Vector2i(2, 2), 7)
	var hidden := _bitmap(Vector2i.ONE, Color.BLACK, Vector2i(2, 2), 3)
	hidden.visible = false
	hidden.omitted_features = BitmapCompositor.Omission.TEXT
	var masked := _bitmap(Vector2i(2, 1), Color.YELLOW, Vector2i(4, 3), 5)
	masked.mask = Image.create(2, 1, false, Image.FORMAT_RGBA8)
	masked.mask.set_pixel(0, 0, Color.BLACK)
	masked.mask.set_pixel(1, 0, Color.RED)
	masked.mask_range = 1
	masked.mask_blend = 128
	source.children = [front, hidden, group, masked]
	var result := BitmapCompositor.compose(source)
	if not _expect(result.status == BitmapCompositor.Status.OK and result.image != null, "Standalone data can compose without a HostWindow or Godot View"):
		return
	var rotated := result.image.get_pixel(2, 1)
	_expect(result.image.get_pixel(0, 0) == Color.BLUE and absf(rotated.r - 0.75) < 0.02 and absf(rotated.b - 0.25) < 0.02
		and result.image.get_pixel(2, 2) == Color.LIME,
		"Root is local; nested rotation and inherited opacity precede the foremost sibling")
	_expect(result.image.get_pixel(4, 3) == Color.BLUE and result.image.get_pixel(5, 3) == Color.YELLOW,
		"Image alpha and per-pixel masking use the same composition pass")
	_expect(result.omitted_features == BitmapCompositor.Omission.SHADER, "Visible unsupported overlays are flagged without inventing pixels for hidden text")
	_expect(source.children == [front, hidden, group, masked] and masked.bitmap.get_pixel(0, 0) == Color.YELLOW,
		"Shared paint order must not mutate source order or source pixels")


func _test_bounds_and_budgets() -> void:
	var layer := _bitmap(Vector2i(4, 4), Color.WHITE, Vector2i.ZERO, 0)
	var child := _bitmap(Vector2i(4, 4), Color.RED, Vector2i(3, 3), 0)
	layer.children.append(child)
	var limits := BitmapCompositor.Budget.new()
	limits.surface_pixels = 15
	_expect_status(BitmapCompositor.compose(layer, Callable(), limits), BitmapCompositor.Status.SURFACE_LIMIT, "Canvas limit fails before allocating")
	limits.surface_pixels = 16
	limits.layer_pixels = 16
	_expect_status(BitmapCompositor.compose(layer, Callable(), limits), BitmapCompositor.Status.WORK_LIMIT, "Partial rasters are not returned when the layer budget expires")
	limits.layer_pixels = 17
	var clipped := BitmapCompositor.compose(layer, Callable(), limits)
	_expect(clipped.status == BitmapCompositor.Status.OK and clipped.image != null and clipped.image.get_pixel(3, 3) == Color.RED,
		"Work budget charges one visible pixel, not the 4×4 portion clipped off canvas")
	_expect(limits.layer_pixels == 17, "Each compose gets fresh limits for deterministic repeated captures")
	limits.nodes = 1
	_expect_status(BitmapCompositor.compose(layer, Callable(), limits), BitmapCompositor.Status.NODE_LIMIT, "Root's children must fit the bounded walk")
	limits.nodes = 2
	limits.depth = 1
	_expect_status(BitmapCompositor.compose(layer, Callable(), limits), BitmapCompositor.Status.DEPTH_LIMIT, "Maximum graph depth is enforced")
	limits.depth = 2
	child.transform.origin.x = INF
	_expect_status(BitmapCompositor.compose(layer, Callable(), limits), BitmapCompositor.Status.INVALID_TRANSFORM, "Non-finite source transform cannot produce partial snapshots")
	_expect_status(BitmapCompositor.compose(BitmapCompositor.Layer.new()), BitmapCompositor.Status.EMPTY, "An empty root lacks bitmap dimensions")


func _test_plain_affine() -> void:
	var bitmap := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	bitmap.set_pixel(0, 0, Color.RED)
	bitmap.set_pixel(1, 0, Color.BLUE)
	var dest := Image.create(6, 5, false, Image.FORMAT_RGBA8)
	var placement := Geometry.sprite_transform(Vector2i(4, 1), Vector2i.ZERO, Vector2.ONE, 90.0, 90.0)
	BitmapCompositor.draw_affine_bitmap(dest, bitmap, placement, 128)
	var first := dest.get_pixel(3, 1)
	var second := dest.get_pixel(3, 2)
	_expect(first.r > 0.99 and second.b > 0.99 and absf(first.a - 0.5) < 0.02 and dest.get_pixel(4, 2).a < 0.01,
		"Plain rotated DrawImage retains its existing nearest sample and requested alpha")
	var before := dest.get_data()
	var invalid := Transform2D.IDENTITY
	invalid.origin.x = INF
	_expect(BitmapCompositor.draw_affine_bitmap(dest, bitmap, invalid, 0) == BitmapCompositor.Status.INVALID_TRANSFORM
		and dest.get_data() == before, "Rejected affine DrawImage is atomic")
	var offscreen := Transform2D.IDENTITY
	offscreen.origin = Vector2(1000000000, 1000000000)
	_expect(BitmapCompositor.draw_affine_bitmap(dest, bitmap, offscreen, 0) == BitmapCompositor.Status.OK
		and dest.get_data() == before, "Far-offscreen affine draw is clipped before coordinate narrowing")
	var oversized := BitmapCompositor.Layer.new()
	oversized.extent = Vector2i(BitmapCompositor.MAX_SURFACE_EDGE + 1, 1)
	_expect_status(BitmapCompositor.compose(oversized), BitmapCompositor.Status.SURFACE_LIMIT, "Readback edge limit applies to narrow surfaces")



func _bitmap(extent: Vector2i, color: Color, position: Vector2i, depth: int) -> BitmapCompositor.Layer:
	var layer := BitmapCompositor.Layer.new()
	layer.extent = extent
	layer.z_order = depth
	layer.transform.origin = Vector2(position)
	layer.bitmap = Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)
	layer.bitmap.fill(color)
	return layer


func _expect_status(result: BitmapCompositor.Readback, expected: int, description: String) -> void:
	_expect(result.status == expected and result.image == null, "%s (status=%d expected=%d)" % [description, result.status, expected])


func _expect(ok: bool, description: String) -> bool:
	if not ok:
		failures += 1
		printerr("FAIL ", description)
	return ok

func _test_masked_group() -> void:
	var group := BitmapCompositor.Layer.new()
	group.extent = Vector2i(4, 2)
	group.mask = Image.create(2, 1, false, Image.FORMAT_RGBA8)
	group.mask.fill(Color.BLACK)
	group.mask.set_pixel(1, 0, Color.WHITE)
	group.mask_range = 8
	group.mask_blend = 128
	group.children = [
		_bitmap(Vector2i(4, 2), Color.RED, Vector2i.ZERO, 1),
		_bitmap(Vector2i(4, 1), Color.LIME, Vector2i(0, 1), 0),
	]
	var result := BitmapCompositor.compose(group)
	if _expect(result.image != null, "group readback exists"):
		var a := result.image
		_expect(a.get_pixel(0, 0).a == 0 and a.get_pixel(0, 1).a == 0
			and a.get_pixel(3, 0) == Color.RED and a.get_pixel(3, 1) == Color.LIME,
			"range mask clips both descendants after shared paint order")
