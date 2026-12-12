extends SceneTree

const GroupMask = preload("res://scripts/native_group_mask.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("Group-mask framebuffer test requires a rendering display")
		quit(77)
		return
	var vp := SubViewport.new()
	vp.size = Vector2i(128, 96)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var bg := ColorRect.new()
	bg.size = Vector2(vp.size)
	bg.color = Color.BLUE
	vp.add_child(bg)
	var group := Control.new()
	group.position = Vector2(18, 17)
	group.scale = Vector2(1.5, 1.5)
	vp.add_child(group)
	for part in [[Vector2(0, 0), Color.RED], [Vector2(0, 24), Color.GREEN]]:
		var child := ColorRect.new()
		child.position = part[0]
		child.color = part[1]
		child.size = Vector2(60, 24)
		group.add_child(child)
	var mask_image := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	mask_image.set_pixel(1, 0, Color.WHITE)
	var mask := ImageTexture.create_from_image(mask_image)
	GroupMask.apply(group, mask, Vector2(60, 48), 8, 128)
	for _f in range(3):
		await RenderingServer.frame_post_draw
	var pixels := vp.get_texture().get_image()
	var colors := [pixels.get_pixel(30, 26), pixels.get_pixel(91, 26), pixels.get_pixel(30, 67), pixels.get_pixel(91, 67)]
	print("GROUP_MASK framebuffer split=", colors)
	var ok := colors == [Color.BLUE, Color.RED, Color.BLUE, Color.GREEN]
	GroupMask.apply(group, null, Vector2.ZERO, 256, 0)
	for _f in range(3):
		await RenderingServer.frame_post_draw
	pixels = vp.get_texture().get_image()
	ok = ok and pixels.get_pixel(30, 26) == Color.RED and pixels.get_pixel(30, 67) == Color.GREEN
	if ok:
		print("PASS transformed group mask affects both visible children and releases")
	else:
		printerr("FAIL native group mask composited pixels")
	quit(int(not ok))
