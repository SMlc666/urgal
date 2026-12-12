extends SceneTree

const CsxHostClass = preload("res://scripts/csx_host.gd")
const CsxVMClass = preload("res://scripts/csx_vm.gd")


func _initialize() -> void:
	var host := CsxHostClass.new()
	var sprite := CsxHostClass.HostSprite.new(0, host)
	sprite.set_transparency(256)
	sprite.set_blending_envelope(0)
	sprite.begin_activation(500)
	host.advance_sprite_animations(0.125)
	if sprite.transparency != 192 or sprite.is_activation() != -1:
		_fail("Fade must interpolate before its deadline")
		return
	host.advance_sprite_animations(0.375)
	if sprite.transparency != 0 or sprite.is_activation() != 0 or not host.active_sprites.is_empty():
		_fail("Fade must finish at its target and unregister")
		return
	sprite.set_blending_envelope(256)
	sprite.begin_activation(200)
	host.advance_sprite_animations(0.1)
	sprite.set_blending_envelope(64)
	sprite.begin_activation(0)
	if sprite.transparency != 64 or sprite.is_activation() != 0 or not host.active_sprites.is_empty():
		_fail("A zero-duration activation must immediately replace an active fade")
		return
	sprite.set_blending_envelope(256)
	sprite.begin_activation(200)
	sprite.flush_activation()
	if sprite.transparency != 256 or sprite.is_activation() != 0 or not host.active_sprites.is_empty():
		_fail("Flushing must finish an activation without waiting for another frame")
		return
	var mask := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
	mask.image = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	sprite.set_alpha_image(mask, 8)
	sprite.set_transparency(32)
	sprite.set_blend_degree(0)
	sprite.set_blending_envelope(256)
	sprite.begin_activation(200)
	host.advance_sprite_animations(0.1)
	if sprite.blending != 128 or sprite.transparency != 32:
		_fail("Masked fading must animate blend degree without changing sprite transparency")
		return
	sprite.flush_activation()
	if sprite.blending != 256 or sprite.transparency != 32:
		_fail("Flushing a masked fade must preserve independent transparency")
		return
	var vm := CsxVMClass.new(host)
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, [0.0, 30.0, 60.0, 90.0]])
	sprite.begin_activation(200)
	host.advance_sprite_animations(0.1)
	if not is_equal_approx(sprite.rotation_degrees, 45.0):
		_fail("Sprite rotation must follow the native scalar Bezier curve")
		return
	sprite.flush_activation()
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, [0.0, 10.0, 20.0, 30.0, 40.0, 50.0, 60.0]])
	sprite.begin_activation(200)
	host.advance_sprite_animations(0.15)
	if not is_equal_approx(sprite.rotation_degrees, 45.0):
		_fail("Sprite rotation must evaluate the second segment of a native Bezier curve")
		return
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, []])
	if not sprite.activation_curves[1].is_empty():
		_fail("An empty native Bezier array must clear the corresponding curve")
		return
	sprite.flush_activation()
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, [0.0, 30.0, 60.0, 90.0]])
	sprite.begin_activation(200)
	host.advance_sprite_animations(0.1)
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, null, []])
	if not is_equal_approx(sprite.rotation_degrees, 45.0) or not is_zero_approx(sprite.activation_elapsed_ms):
		_fail("Replacing an unrelated curve must split the active rotation at its current value")
		return
	host.advance_sprite_animations(0.1)
	if not is_equal_approx(sprite.rotation_degrees, 67.5):
		_fail("A split curve must continue along its remaining segment")
		return
	sprite.flush_activation()
	sprite.set_transparency(77)
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, [0.0, 30.0, 60.0, 90.0]])
	sprite.begin_activation(100)
	host.advance_sprite_animations(0.1)
	if sprite.transparency != 77:
		_fail("A movement-only activation must preserve sprite transparency")
		return
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, [0.0, 30.0, 60.0, 90.0]])
	sprite.begin_activation([100, 300], 2)
	host.advance_sprite_animations(0.1)
	if not is_equal_approx(sprite.rotation_degrees, 45.0):
		_fail("Duration arrays must assign equal curve ranges to each timed interval")
		return
	host.advance_sprite_animations(0.5)
	if not sprite.is_activating or not is_equal_approx(sprite.rotation_degrees, 60.0):
		_fail("Turn-loop activation must reverse after the forward duration")
		return
	var loop_elapsed := sprite.activation_elapsed_ms
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, null, []])
	if sprite.activation_elapsed_ms != loop_elapsed or sprite.activation_curves[1].size() != 4:
		_fail("Replacing a curve during turn-loop activation must not divide or reset other curves")
		return
	sprite.flush_activation()
	vm._dispatch_sprite_method(sprite, "SetBezierCurve", [null, [0.0, 30.0, 60.0, 90.0]])
	sprite.begin_activation(1000)
	host.sprite_animation_flags &= ~2
	host.advance_sprite_animations(0.01)
	if sprite.is_activating or not is_equal_approx(sprite.rotation_degrees, 90.0):
		_fail("Disabling animeAction must finish a normal activation at its endpoint")
		return
	host.sprite_animation_flags |= 2
	sprite.set_alpha_image(null)
	sprite.set_transparency(256)
	sprite.set_blending_envelope(0)
	sprite.activation_curves[0] = [Vector2.ZERO, Vector2(20, 0), Vector2(40, 0), Vector2(60, 0)]
	sprite.begin_activation(200, 1)
	host.advance_sprite_animations(0.1)
	var cancelled_position := sprite.position
	var cancelled_alpha := sprite.transparency
	if cancelled_position != Vector2i(30, 0) or cancelled_alpha != 128:
		_fail("Loop must actually have reached its intermediate pose before cancellation")
		return
	var cancelled_generation := sprite.activation_generation
	sprite.fields["activation_position"] = Vector2i(99, 88)
	if vm._dispatch_sprite_method(sprite, "CancelActivation", []) != 0 or not vm.last_error.is_empty():
		_fail("Original CancelActivation must be a supported sprite call")
		return
	host.advance_sprite_animations(1.0)
	if sprite.is_activation() != 0 or host.active_sprites.has(sprite.get_instance_id()) or sprite.activation_generation <= cancelled_generation:
		_fail("Cancellation must release the scheduler and invalidate the old activation lease")
		return
	if sprite.position != cancelled_position or sprite.transparency != cancelled_alpha or sprite.fields.has("activation_position"):
		_fail("CancelActivation must preserve the displayed pose and discard the pending endpoint")
		return
	if vm._dispatch_sprite_method(sprite, "CancelActivation", []) != 0:
		_fail("CancelActivation must also succeed when inactive")
		return
	sprite.set_blending_envelope(256)
	sprite.begin_activation(100)
	host.advance_sprite_animations(0.05)
	if sprite.position != cancelled_position or sprite.transparency != 192:
		_fail("Replacement fade must begin at the cancelled pose without orphaned motion")
		return
	sprite.flush_activation()
	print("PASS Sprite activation")
	quit(0)


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	quit(1)
