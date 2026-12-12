extends SceneTree

const CsxVMReader = preload("res://scripts/csx_vm.gd")
const CsxHostClass = preload("res://scripts/csx_host.gd")


func _initialize() -> void:
	var host := CsxHostClass.new("")
	var vm := CsxVMReader.new(host)
	var sprite := CsxHostClass.HostSprite.new(0, host)
	var default_parameter: Variant = vm.create_object("SpriteParam")
	if default_parameter.get_field("rHorzUnit") != 1.0 or default_parameter.get_field("rCrossingAngle") != 90.0 or default_parameter.get_field("rgbLightColor") != 0xffffff or default_parameter.get_field("ptDstPos") == null:
		_fail("SpriteParam must initialize its SDK defaults and Point members")
		return
	var parameter := CsxVMReader.CsxInstance.new("SpriteParam")
	sprite.magnification = Vector2(1.5, 0.75)
	sprite.rotation_degrees = 30.0
	if not is_same(vm._dispatch_sprite_method(sprite, "GetParameter", [parameter]), parameter) or parameter.get_field("rHorzUnit") != 1.5 or parameter.get_field("rRevAngle") != 30.0:
		_fail("Sprite.GetParameter must return and populate the supplied SpriteParam")
		return
	parameter.set_field("rCrossingAngle", 67.0)
	parameter.set_field("rgbLightColor", 0x123456)
	sprite.set_parameter(parameter)
	var parameter_copy := CsxVMReader.CsxInstance.new("SpriteParam")
	sprite.get_parameter(parameter_copy)
	if parameter_copy.get_field("rCrossingAngle") != 67.0 or parameter_copy.get_field("rgbLightColor") != 0x123456:
		_fail("SpriteParam fields must survive SetParameter and GetParameter")
		return
	var window := CsxHostClass.HostWindow.new(host)
	if not is_same(vm._dispatch_window_method(window, "GetParameter", [parameter]), parameter):
		_fail("Window.GetParameter must return the supplied SpriteParam")
		return
	var source := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
	source.image = Image.create(2, 2, false, Image.FORMAT_RGBA8)
	source.image.fill(Color.RED)
	var destination := CsxHostClass.HostSprite.new(0, host)
	destination.create_sprite(0, 8, 8)
	var draw_param: Variant = vm.create_object("SpriteParam")
	draw_param.get_field("ptDstPos").set_field("x", 2)
	draw_param.get_field("ptDstPos").set_field("y", 1)
	draw_param.set_field("rHorzUnit", 2.0)
	draw_param.set_field("rVertUnit", 2.0)
	if vm._dispatch_sprite_method(destination, "DrawImage", [source, draw_param]) != 0 or destination.image.get_pixel(5, 4).r < 0.9 or destination.image.get_pixel(6, 4).a > 0.1:
		_fail("DrawImage must scale source pixels at the requested destination")
		return
	destination.image.fill(Color.TRANSPARENT)
	source.image.set_pixel(0, 0, Color.RED)
	source.image.set_pixel(1, 0, Color.BLUE)
	draw_param.get_field("ptDstPos").set_field("x", 4)
	draw_param.set_field("rHorzUnit", -1.0)
	draw_param.set_field("rVertUnit", 1.0)
	draw_param.set_field("nTransparency", 128)
	if destination.draw_image(source, draw_param) != 1 or destination.image.get_pixel(2, 1).b < 0.9 or destination.image.get_pixel(3, 1).r < 0.9 or absf(destination.image.get_pixel(2, 1).a - 0.5) > 0.02:
		_fail("DrawImage must flip negative scale and apply transparency")
		return
	destination.image.fill(Color.TRANSPARENT)
	draw_param.get_field("ptDstPos").set_field("x", 4)
	draw_param.get_field("ptDstPos").set_field("y", 2)
	draw_param.set_field("rHorzUnit", 1.0)
	draw_param.set_field("nTransparency", 0)
	draw_param.set_field("rRevAngle", 90.0)
	if destination.draw_image(source, draw_param) != 1 or destination.image.get_pixel(3, 2).r < 0.9 or destination.image.get_pixel(3, 3).b < 0.9:
		_fail("DrawImage must rotate the source around its native destination anchor")
		return
	if not _test_sprite_subtree_readback(host, vm):
		return
	if vm._dispatch_sprite_method(sprite, "CreateMessage", [640, 120]) != 0:
		_fail("Sprite.CreateMessage success must return Entis Error 0")
		return
	if vm._dispatch_sprite_method(sprite, "CreateMessage", [0, 120]) != 1:
		_fail("Sprite.CreateMessage failure must return Entis Error 1")
		return
	if vm._dispatch_sprite_method(sprite, "OutputMessage", ["native message"]) != 0 or sprite.text_content != "native message":
		_fail("MessageSprite.OutputMessage must update text and return Error 0")
		return
	if vm._dispatch_sprite_method(sprite, "SetSpriteText", ["", "sprite text"]) != 0:
		_fail("Sprite.SetSpriteText success must return Entis Error 0")
		return
	if vm._dispatch_sprite_method(sprite, "SetBackColor", [0x123456, -1]) != 0 or sprite.back_color != 0x123456 or not sprite.fill_back_color:
		_fail("Sprite.SetBackColor must preserve RGB and enable flags")
		return
	if vm._dispatch_sprite_method(sprite, "SetHorzScrollRange", [400, "ID_LIST"]) != 0:
		_fail("Sprite.SetHorzScrollRange success must return Entis Error 0")
		return
	if vm._dispatch_sprite_method(sprite, "SetHorzScrollPos", [80, "ID_LIST"]) != 0 or vm._dispatch_sprite_method(sprite, "GetHorzScrollPos", ["ID_LIST"]) != 80:
		_fail("Sprite horizontal scrolling must preserve state and use Error 0")
		return
	if vm._dispatch_sprite_method(sprite, "IsMoviePlaying", []) != 0:
		_fail("MovieSprite.IsMoviePlaying false must return Entis Boolean false 0")
		return
	# Model an active movie playback owned by this MovieSprite; the host's
	# playback flag alone is not enough to identify the caller's media stream.
	host.is_movie_playing = true
	host.movie_opened = true
	host.movie_owner_instance_id = sprite.get_instance_id()
	host.active_movie_instance_id = sprite.get_instance_id()
	if vm._dispatch_sprite_method(sprite, "IsMoviePlaying", []) != -1:
		_fail("MovieSprite.IsMoviePlaying true must return Entis Boolean true -1")
		return
	print("PASS native Sprite and MovieSprite Error/Boolean return conventions")
	quit(0)


func _test_sprite_subtree_readback(host: CsxHostClass, vm: CsxVMReader) -> bool:
	var source := CsxHostClass.HostSprite.new(0, host)
	source.create_sprite(0, 6, 5)
	source.image.set_pixel(0, 0, Color.BLUE)
	source.position = Vector2i.ONE
	source.transparency = 64
	source.is_visible = true
	source.fill_back_color = false
	var window := CsxHostClass.HostWindow.new(host)
	window.add_sprite(100, source)
	window.add_sprite(1, _layer(host, Vector2i.ZERO, Vector2i(6, 5), Color.WHITE))
	var group := CsxHostClass.HostSprite.new(0, host)
	group.size = Vector2i(2, 1)
	group.position = Vector2i(2, 1)
	group.rotation_degrees = 90.0
	group.transparency = 64
	group.is_visible = true
	group.fill_back_color = false
	var rotated := _layer(host, Vector2i.ZERO, Vector2i(2, 1), Color.LIME)
	rotated.image.set_pixel(1, 0, Color.RED)
	group.add_sprite(2, rotated)
	source.add_sprite(40, group)
	var overlay := _layer(host, Vector2i(4, 1), Vector2i(2, 2), Color.CYAN)
	source.add_sprite(7, overlay)
	source.add_sprite(8, _layer(host, Vector2i(4, 1), Vector2i(2, 2), Color.YELLOW))
	var invisible := _layer(host, Vector2i(4, 1), Vector2i.ONE, Color.RED)
	invisible.is_visible = false
	source.add_sprite(6, invisible)
	var transparent := _layer(host, Vector2i(4, 1), Vector2i.ONE, Color.MAGENTA)
	transparent.transparency = 256
	source.add_sprite(5, transparent)
	var removed := _layer(host, Vector2i(4, 1), Vector2i.ONE, Color.WHITE)
	source.add_sprite(4, removed)
	source.detach_sprite(removed)
	var clipped := _layer(host, Vector2i(5, 4), Vector2i(2, 2), Color.YELLOW)
	source.add_sprite(1, clipped)
	var masked := _layer(host, Vector2i(4, 3), Vector2i(2, 1), Color.WHITE)
	var mask := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
	mask.image = Image.create(2, 1, false, Image.FORMAT_RGBA8)
	mask.image.set_pixel(0, 0, Color.BLACK)
	mask.image.set_pixel(1, 0, Color.RED)
	masked.set_alpha_image(mask, 1)
	masked.blending = 128
	source.add_sprite(3, masked)
	var param: Variant = vm.create_object("SpriteParam")
	source.get_parameter(param)
	var destination := CsxHostClass.HostSprite.new(0, host)
	destination.create_sprite(0, 8, 7)
	if destination.draw_image(source, param) != 1 or destination.image.get_pixel(2, 2).a > 0.01 or destination.image.get_pixel(1, 1).b < 0.99:
		_fail("An ordinary Sprite draw must not include its descendants")
		return false
	destination.image.fill(Color.TRANSPARENT)
	param.set_field("nFlags", 0x10)
	if vm._dispatch_sprite_method(destination, "DrawImage", [source, param]) != 0:
		_fail("DrawImage with flag 0x10 must capture the source-local tree")
		return false
	var bitmap := destination.image
	var root_pixel := bitmap.get_pixel(1, 1)
	var nested_pixel := bitmap.get_pixel(2, 2)
	if (root_pixel.b < 0.99 or absf(root_pixel.a - 0.75) > 0.02
			or nested_pixel.g < 0.99 or absf(nested_pixel.a - 0.5625) > 0.02 or bitmap.get_pixel(2, 3).r < 0.99):
		_fail("Readback must compose nested placement/transparency and apply the outer SpriteParam exactly once")
		return false
	var front := bitmap.get_pixel(5, 2)
	if (front.g < 0.99 or front.b < 0.99 or front.r > 0.01 or bitmap.get_pixel(3, 1).a > 0.01
			or bitmap.get_pixel(7, 5).a > 0.01 or bitmap.get_pixel(6, 6).a > 0.01 or bitmap.get_pixel(6, 5).r < 0.99):
		_fail("Readback must choose the foremost attached visible layer, clip to the source bounds and ignore Window siblings")
		return false
	if bitmap.get_pixel(5, 4).a > 0.01 or bitmap.get_pixel(6, 4).a < 0.73:
		_fail("Readback must combine the visible layer with its current alpha mask")
		return false
	if source.image.get_pixel(1, 1).a > 0.01 or overlay.image.get_pixel(0, 0) != Color.CYAN or removed.parent_sprite != null:
		_fail("Snapshot must leave live images and attachment state untouched")
		return false
	return true


func _layer(host: CsxHostClass, position: Vector2i, size: Vector2i, color: Color) -> CsxHostClass.HostSprite:
	var sprite := CsxHostClass.HostSprite.new(0, host)
	sprite.create_sprite(0, size.x, size.y)
	sprite.image.fill(color)
	sprite.position = position
	sprite.is_visible = true
	sprite.fill_back_color = false
	return sprite


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	quit(1)
