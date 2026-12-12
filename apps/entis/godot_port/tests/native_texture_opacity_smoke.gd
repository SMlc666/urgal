extends SceneTree

const Adv = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var resource := Host.HostResource.new()
	resource.image = Image.create(4, 4, false, Image.FORMAT_RGBA8)
	resource.image.fill(Color.WHITE)
	resource.texture = ImageTexture.create_from_image(resource.image)
	var sprite := Host.HostSprite.new()
	sprite.attach_image(resource)
	var player := Adv.new()
	var status := 0
	if not player._host_sprite_has_opaque_surface(sprite):
		printerr("FAIL initially opaque surface did not classify as opaque")
		status = 1
	elif resource.set_pixel_rect([0x00ffffff], 1, 1, 1, 1) != 1 or sprite.texture != resource.texture:
		printerr("FAIL fixture did not edit the existing attached texture")
		status = 1
	elif player._host_sprite_has_opaque_surface(sprite):
		printerr("FAIL opacity cache stayed opaque after a shared texture update")
		status = 1
	elif resource.set_pixel_rect([0xffffffff], 1, 1, 1, 1) != 1 or not player._host_sprite_has_opaque_surface(sprite):
		printerr("FAIL opacity cache did not observe the second update restoring opacity")
		status = 1
	player.free()
	if status == 0:
		print("PASS attached texture opacity is invalidated by in-place pixel updates")
	quit(status)
