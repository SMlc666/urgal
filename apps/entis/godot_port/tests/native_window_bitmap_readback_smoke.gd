extends SceneTree
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const Bitmap = preload("res://scripts/native_bitmap_compositor.gd")
var failed := false

func _initialize() -> void:
	_test_visible_dialogue()
	_test_draw_image_bounds()
	_test_tone_readback()
	var host := Host.new()
	var window := Host.HostWindow.new(host)
	window.viewport_size = Vector2i(6, 4)
	var blue := _sprite(host, Vector2i(6, 4), Color.BLUE)
	window.add_sprite(20, blue)
	var red := _sprite(host, Vector2i(2, 2), Color.RED)
	red.position = Vector2i(-2, 1)
	red.magnification = Vector2(2, 1)
	window.add_sprite(10, red)
	var text := Host.HostSprite.new(0, host)
	text.text_content = "VISIBLE"
	text.is_visible = true
	window.add_sprite(1, text)
	var hidden := _sprite(host, Vector2i(6, 4), Color.YELLOW)
	hidden.transparency = 256
	window.add_sprite(-100, hidden)
	var stale := _sprite(host, Vector2i(6, 4), Color.LIME)
	window._root_entries[stale.get_instance_id()] = weakref(stale) # stale, no longer actually owned
	var readback := window.readback_bitmap()
	_expect(readback.status == Bitmap.Status.OK and readback.image != null, "window surface captured")
	if readback.image != null:
		_expect(readback.image.get_size() == Vector2i(6, 4), "uses window viewport extents")
		_expect(readback.image.get_pixel(0, 1) == Color.RED and readback.image.get_pixel(1, 2) == Color.RED, "window root-position, magnification, depth and clip")
		_expect(readback.image.get_pixel(2, 1) == Color.BLUE and readback.image.get_pixel(0, 0) == Color.BLUE, "invisible and foreign roots never painted")
	_expect(readback.omitted_features == Bitmap.Omission.TEXT, "unsupported text is reported")
	var target := _sprite(host, Vector2i(6, 4), Color.WHITE)
	_expect(target.draw_image(window) == 1 and target.image.get_pixel(0, 1) == Color.RED,
		"DrawImage accepts a Window without a subtree flag")
	_expect(target.window_readback_omissions == Bitmap.Omission.TEXT,
		"DrawImage records incomplete software capture")
	window.viewport_size = Vector2i(10000, 10000)
	var checksum := target.image.get_data()
	_expect(target.draw_image(window) == 0 and target.image.get_data() == checksum,
		"over-budget window does not mutate the destination")
	window.detach_sprite(blue)
	window.detach_sprite(red)
	window.detach_sprite(text)
	window.detach_sprite(hidden)
	window.detach_all_sprites()
	host.shutdown_runtime()
	if not failed:
		print("PASS native Window DrawImage surface, transforms, omissions, limits")
	quit(1 if failed else 0)

func _sprite(host: Host, dimensions: Vector2i, color: Color) -> Host.HostSprite:
	var spr := Host.HostSprite.new(0, host)
	spr.create_sprite(0x04000001, dimensions.x, dimensions.y)
	spr.image.fill(color)
	spr.is_visible = true
	return spr

func _expect(ok: bool, msg: String) -> void:
	if not ok:
		failed = true
		printerr("FAIL ", msg)

func _test_visible_dialogue() -> void:
	var host := Host.new()
	var win := Host.HostWindow.new(host)
	win.viewport_size = Vector2i(150, 88)
	var bg := _sprite(host, win.viewport_size, Color.BLACK)
	win.add_sprite(20, bg)
	var label := Host.HostSprite.new(0, host)
	label.is_visible = true
	label.is_message_sprite = true
	label.size = Vector2i(144, 86)
	label.position = Vector2i(3, 1)
	label.message_origin = Vector2i(7, 32)
	label.text_content = "A　Z"
	label.message_visible_count = 1
	var white := {"font": {"size": "24"}, "text": {"color": "00FFFFFFH"}}
	var red := {"font": {"size": "24"}, "text": {"color": "00FF0000H"}}
	label.message_style = white
	label.message_retained_runs = [{"content": "Older", "origin": Vector2i(7, 0), "style": red, "border": false}]
	win.add_sprite(0, label)
	var state := win.readback_bitmap()
	_expect(state.image != null and (state.omitted_features & Bitmap.Omission.TEXT) == 0,
		"the regular CPU font atlas paints authored terms without a text omission")
	if state.image != null:
		var red_pixels := 0
		var lead_pixels := 0
		var hidden_pixels := 0
		for y in range(28):
			for x in range(10, 90):
				if state.image.get_pixel(x, y).r > 0.45 and state.image.get_pixel(x, y).g < 0.1:
					red_pixels += 1
		for y in range(35, 66):
			for x in range(10, 96):
				if state.image.get_pixel(x, y).g > 0.35:
					if x < 34: lead_pixels += 1
					else: hidden_pixels += 1
		_expect(red_pixels > 20 and lead_pixels > 10 and hidden_pixels == 0,
			"retained style/origin and current revealed prefix paint at their own locations")
		label.message_visible_count = -1
		var complete := win.readback_bitmap()
		var end_pixels := 0
		if complete.image != null:
			for y in range(35, 66):
				for x in range(34, 96):
					if complete.image.get_pixel(x, y).g > 0.35:
						end_pixels += 1
		_expect(end_pixels > 10,
			"a second distinct glyph rendered into a cached atlas is visible when revealed")
		_expect(label.readback_bitmap_subtree().omitted_features == Bitmap.Omission.TEXT,
			"sprite-local DrawImage subtree contract is unaltered")
	win.detach_sprite(label)
	win.detach_sprite(bg)
	host.shutdown_runtime()


func _test_draw_image_bounds() -> void:
	var host := Host.new()
	var source := _sprite(host, Vector2i(2, 1), Color.RED)
	source.image.set_pixel(1, 0, Color.BLUE)
	var dest := _sprite(host, Vector2i(5, 2), Color.TRANSPARENT)
	var params := VM.CsxInstance.new("SpriteParam")
	params.set_field("rHorzUnit", 2.0)
	var reference: Image = source.image.duplicate()
	reference.resize(4, 1, Image.INTERPOLATE_BILINEAR)
	var expected: Image = dest.image.duplicate()
	expected.blend_rect(reference, Rect2i(0, 0, 4, 1), Vector2i.ZERO)
	_expect(dest.draw_image(source, params) == 1 and dest.image.get_data() == expected.get_data(),
		"Bounded DrawImage keeps the exact bilinear/blend result")
	var flip_dest := _sprite(host, Vector2i(5, 2), Color.TRANSPARENT)
	var initial: Image = flip_dest.image.duplicate()
	var point := VM.CsxInstance.new("Point")
	point.set_field("x", 3)
	point.set_field("y", 1)
	var pivot := VM.CsxInstance.new("Point")
	pivot.set_field("x", 1)
	pivot.set_field("y", 0)
	params.set_field("rHorzUnit", -2.0)
	params.set_field("ptDstPos", point)
	params.set_field("ptRevCenter", pivot)
	params.set_field("nTransparency", 128)
	reference.flip_x()
	var faded := reference.get_data()
	for offset in range(3, faded.size(), 4):
		faded[offset] = (int(faded[offset]) * 128 + 128) >> 8
	reference.set_data(4, 1, false, Image.FORMAT_RGBA8, faded)
	initial.blend_rect(reference, Rect2i(0, 0, 4, 1), Vector2i(1, 1))
	_expect(flip_dest.draw_image(source, params) == 1 and flip_dest.image.get_data() == initial.get_data(),
		"Negative scale preserves bilinear output, pivot, flip and opacity")
	var flip_before := flip_dest.image.get_data()
	var flip_texture := flip_dest.texture
	point.set_field("x", -20)
	_expect(flip_dest.draw_image(source, params) == 1 and flip_dest.image.get_data() == flip_before and flip_dest.texture == flip_texture,
		"An offscreen bounded draw skips the temporary and texture upload")
	var before := dest.image.get_data()
	var previous_texture := dest.texture
	params.set_field("rHorzUnit", INF)
	_expect(dest.draw_image(source, params) == 0 and dest.image.get_data() == before and dest.texture == previous_texture,
		"A non-finite scale fails without mutating image or texture")
	params.set_field("rHorzUnit", 1.0)
	params.set_field("rRevAngle", NAN)
	_expect(dest.draw_image(source, params) == 0 and dest.image.get_data() == before and dest.texture == previous_texture,
		"A non-finite angle fails without mutating image or texture")
	params.set_field("rRevAngle", 0.0)
	point.set_field("x", NAN)
	_expect(dest.draw_image(source, params) == 0 and dest.image.get_data() == before and dest.texture == previous_texture,
		"A non-finite anchor fails before integer conversion")
	point.set_field("x", 3.75)
	pivot.set_field("y", INF)
	_expect(dest.draw_image(source, params) == 0 and dest.image.get_data() == before and dest.texture == previous_texture,
		"A non-finite pivot fails before integer conversion")
	pivot.set_field("y", 0)
	var clip := VM.CsxInstance.new("Rectangle")
	clip.set_field("left", -2147483648)
	clip.set_field("top", 0)
	clip.set_field("right", 2147483647)
	clip.set_field("bottom", 1)
	var clipped_dest := _sprite(host, Vector2i(5, 2), Color.TRANSPARENT)
	_expect(clipped_dest.draw_image(source, params, 0, clip) == 1 and clipped_dest.image.get_pixel(2, 1).r > 0.99
		and clipped_dest.image.get_pixel(3, 1).b > 0.99 and clipped_dest.image.get_pixel(4, 1).a == 0.0,
		"Signed clip spans reach the source; fractional anchor truncation and centering remain exact")
	_expect(Bitmap.checked_scaled_extent(Vector2i(800, 600), Vector2(4, 4)) == Vector2i(3200, 2400),
		"7.68-million-pixel resize fits the configured policy")
	_expect(Bitmap.checked_scaled_extent(Vector2i(800, 600), Vector2(5, 5)) == Vector2i.ZERO,
		"Product budget applies independently of the dimension bound")
	_expect(Bitmap.checked_scaled_extent(Vector2i.ONE, Vector2(Bitmap.MAX_SURFACE_EDGE + 1.0, 1)) == Vector2i.ZERO,
		"Few pixels do not exempt a surface from the edge limit")
	_expect(Bitmap.checked_scaled_extent(Vector2i(3, 2), Vector2(-1.5, 1.25)) == Vector2i(5, 3),
		"Dimension rounding and flip semantics stay unchanged")
	host.shutdown_runtime()

func _test_tone_readback() -> void:
	var host := Host.new()
	var vm := VM.new(host)
	var adv := VM.CsxInstance.new("AdvScreen")
	vm.globals_by_name["adv"] = adv
	var win := Host.HostWindow.new(host)
	win.viewport_size = Vector2i(4, 2)
	var scene_base := Host.HostSprite.new(0, host)
	scene_base.size = win.viewport_size
	scene_base.is_visible = true
	win.add_sprite(0, scene_base)
	var cg := _sprite(host, Vector2i(2, 1), Color8(128, 128, 128))
	scene_base.add_sprite(10, cg)
	var sibling := _sprite(host, Vector2i.ONE, Color8(128, 128, 128))
	sibling.position = Vector2i(2, 0)
	scene_base.add_sprite(0, sibling)
	adv.set_field("sprAdvBase", scene_base)
	adv.set_field("sprCg", cg)
	var original_bytes := cg.image.get_data()
	var flt := Host.HostToneFilter.new(host)
	flt.set_general_tone(-128, 0, 64, 0, 32, 2, 0, 0)
	scene_base.attach_tone_filter(flt)
	var state := win.readback_bitmap()
	_expect(state.image != null and state.omitted_features == 0, "Supported Tone does not mark a shader omission")
	if state.image != null:
		_expect(state.image.get_pixel(0, 0) == Color8(64, 159, 160), "authored ADV LUT reaches the CPU window CG")
		_expect(state.image.get_pixel(2, 0) == Color8(128, 128, 128), "ADV CG Tone does not leak to unrelated siblings")
	var target := _sprite(host, win.viewport_size, Color.TRANSPARENT)
	_expect(target.draw_image(win) == 1 and target.image.get_pixel(0, 0) == Color8(64, 159, 160)
		and target.window_readback_omissions == 0, "Window DrawImage transfers Tone pixels")
	var params := VM.CsxInstance.new("SpriteParam")
	params.set_field("nFlags", Host.HostSprite.DRAW_SPRITE_SUBTREE)
	flt.set_general_tone(0, 0, 0, 0, 0, 0, -256, 0)
	_expect(cg.readback_bitmap_subtree().image.get_pixel(0, 0).a == 0.0,
		"CPU resolves a new alpha LUT immediately, without a projector or another frame")
	flt.set_general_tone(-128, 0, 64, 0, 32, 2, 0, 0)
	target.image.fill(Color.TRANSPARENT)
	_expect(target.draw_image(scene_base, params) == 1 and target.image.get_pixel(0, 0) == Color8(64, 159, 160),
		"the copy-ADV subtree DrawImage also transfers Tone")
	cg.fields["effect_type"] = "MeshWarp"
	_expect(target.draw_image(scene_base, params) == 1
		and target.window_readback_omissions == Bitmap.Omission.SHADER,
		"unsupported effect still reports a shader omission on subtree DrawImage")
	cg.fields.erase("effect_type")
	_expect(cg.image.get_data() == original_bytes, "Tone readback does not write source pixels")

	scene_base.attach_tone_filter(null)
	host.set_tone_filter("INVERT")
	_expect(win.readback_bitmap().image.get_pixel(0, 0) == Color8(127, 127, 127),
		"an authored ADV CG without a LUT uses the selected global Tone preset")
	host.set_tone_filter("NORMAL")
	sibling.attach_tone_filter(flt)
	_expect(win.readback_bitmap().image.get_pixel(2, 0) == Color8(64, 159, 160),
		"directly attached Tone changes its own bitmap")
	var mask := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	mask.fill(Color8(128, 0, 0))
	sibling.alpha_image = mask
	sibling.alpha_range = 1
	sibling.blending = 128
	flt.set_general_tone(0, 0, 0, 0, 0, 0, -128, 0)
	var pixel := win.readback_bitmap().image.get_pixel(2, 0)
	_expect(absi(pixel.a8 - 63) <= 1, "separate mask multiplies alpha after the Tone alpha lookup")
	win.detach_all_sprites()
	vm.shutdown_runtime()
	host.shutdown_runtime()
