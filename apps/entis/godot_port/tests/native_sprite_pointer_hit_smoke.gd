extends SceneTree

const Adv = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")


class ProjectionProbe extends Adv:
	func _ready() -> void:
		# Exercise the actual projection and input queue, without a script VM
		# consuming the commands during the fixture.
		pass


var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var fixture_dir := args[0] if not args.is_empty() else ""
	await _test_synthetic_route()
	if not fixture_dir.is_empty():
		await _test_original_title_texture(fixture_dir)
	if not _failures.is_empty():
		for failure in _failures:
			printerr("FAIL ", failure)
		quit(1)
		return
	print("PASS sprite pointer hit routing with shader-free CPU alpha and independent CSX rectangles")
	quit(0)


func _new_probe(host: Host) -> Array:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(800, 600)
	root.add_child(viewport)
	var player := ProjectionProbe.new()
	viewport.add_child(player)
	player.host = host
	player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return [viewport, player]


func _new_button(host: Host, id: int, name: String, picture: Image) -> Host.HostSprite:
	var button := Host.HostSprite.new(id, host)
	button.is_button = true
	button.is_visible = true
	button.btn_id = name
	button.position = Vector2i(12, 12)
	button.size = Vector2i(64, 32)
	button.btn_normal_img = picture
	button.btn_normal_tex = ImageTexture.create_from_image(picture)
	button.image = picture
	button.texture = button.btn_normal_tex
	return button


func _test_synthetic_route() -> void:
	var host := Host.new()
	var probe := _new_probe(host)
	var viewport: SubViewport = probe[0]
	var player: ProjectionProbe = probe[1]
	var window := Host.HostWindow.new(host)
	var opaque := Image.create(8, 4, false, Image.FORMAT_RGBA8)
	opaque.fill(Color.WHITE)
	var transparent_half := opaque.duplicate() as Image
	transparent_half.fill_rect(Rect2i(4, 0, 4, 4), Color.TRANSPARENT)
	var bottom := _new_button(host, 91, "BELOW", opaque)
	var top := _new_button(host, 92, "ABOVE", transparent_half)
	top.send_command("", '<basic_flag hit_transparency="false"/>')
	# Compose a parent transform for the top GUI and CSX rectangle as well.
	var group := Host.HostSprite.new(93, host)
	group.is_visible = true
	group.fill_back_color = false
	group.position = Vector2i(72, 0)
	group.magnification = Vector2(-1.0, 1.0)
	group.add_sprite(0, top)
	var wrapped_root := _new_button(host, 94, "UNROUTED", opaque)
	wrapped_root.position = Vector2i(360, 12)
	var target_window := Host.HostWindow.new(host)
	target_window.add_sprite(0, wrapped_root)
	window.add_sprite(1, bottom)
	window.add_sprite(0, group)
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	player._sync_host_sprite(wrapped_root, player, {}, false)
	await process_frame
	var top_wrapper: Control = player.host_sprite_controls[top.get_instance_id()]
	var native_top := top_wrapper.get_node("NativeButton") as TextureButton
	var transparent_point := top_wrapper.get_global_transform_with_canvas() * Vector2(48, 8)
	var opaque_point := top_wrapper.get_global_transform_with_canvas() * Vector2(16, 8)
	_assert(top.is_hit_at(roundi(transparent_point.x), roundi(transparent_point.y)), "rectangle-only CSX hit should not change for transparent pixels")
	await _click_and_check(viewport, host, window, transparent_point, "BELOW", "transparent projected pixel must not eat the lower button's hit")
	await _click_and_check(viewport, host, window, opaque_point, "ABOVE", "opaque projected pixel must reach the top button through its reflected parent")
	_assert(not host.has_pending_commands_for_window(target_window.get_instance_id()), "pointer event must stay in the source window")

	top.send_command("", '<basic_flag hit_transparency="true"/>')
	await _click_and_check(viewport, host, window, transparent_point, "ABOVE", "explicit transparent-hit opt-in must use the shaped button's full bounds")
	top.send_command("", '<basic_flag hit_transparency="false"/>')
	await _click_and_check(viewport, host, window, transparent_point, "BELOW", "opt-in changes must take effect even without a visual rebuild")
	group.transparency = 256
	await _click_and_check(viewport, host, window, opaque_point, "BELOW", "fully transparent ancestor must not intercept a projected pointer hit")
	group.transparency = 0

	host.begin_command_scope("keyboard-hits")
	player.last_host_input_was_pointer = false
	native_top.grab_focus()
	for down in [true, false]:
		var event := InputEventAction.new()
		event.action = &"ui_accept"
		event.pressed = down
		viewport.push_input(event, true)
	await process_frame
	var queued := host.peek_last_command_for_window(window.get_instance_id())
	_assert(queued.get("id") == "ABOVE", "keyboard acceptance must not depend on the mouse texel")
	viewport.free()
	host.shutdown_runtime()


func _test_original_title_texture(fixture_dir: String) -> void:
	var archive_path := fixture_dir.path_join("system/title.noa")
	var initial_hash := FileAccess.get_sha256(archive_path)
	_assert(not initial_hash.is_empty(), "original title archive must be readable")
	if initial_hash.is_empty():
		return
	var host := Host.new()
	host.game_dir = fixture_dir
	var res_mgr := Host.HostResourceManager.new(host)
	if res_mgr.load_resource("title.noa") != 1:
		_assert(false, "original title resources must load: %s" % host.last_error)
		host.shutdown_runtime()
		return
	var page := Host.HostSprite.new(101, host)
	if res_mgr.create_form_page(page, "ID_PAGE_MENU_FULL") != 1:
		_assert(false, "original title page must create: %s" % host.last_error)
		host.shutdown_runtime()
		return
	var selected: Host.HostSprite
	var transparent_texel := Vector2i(-1, -1)
	var opaque_texel := Vector2i(-1, -1)
	for child: Host.HostSprite in page.children:
		var img := child.btn_normal_img
		if img == null or img.is_empty():
			continue
		transparent_texel = _find_texel(img, false)
		opaque_texel = _find_texel(img, true)
		if transparent_texel.x >= 0 and opaque_texel.x >= 0:
			selected = child
			break
	if selected == null:
		_assert(false, "no original title image exposed both transparent and opaque texels")
		host.shutdown_runtime()
		return
	page.detach_sprite(selected)
	selected.is_visible = true
	selected.position = Vector2i(140, 120)
	selected.btn_state = "normal"
	var probe := _new_probe(host)
	var viewport: SubViewport = probe[0]
	var player: ProjectionProbe = probe[1]
	var window := Host.HostWindow.new(host)
	var background_image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	background_image.fill(Color.WHITE)
	var backdrop := _new_button(host, 102, "TEST_BELOW", background_image)
	backdrop.position = selected.position
	backdrop.size = selected.size
	window.add_sprite(1, backdrop)
	window.add_sprite(0, selected)
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	await process_frame
	var projection: Control = player.host_sprite_controls[selected.get_instance_id()]
	var transform := projection.get_global_transform_with_canvas()
	var scale := projection.size / Vector2(selected.btn_normal_img.get_size())
	var transparent_point := transform * ((Vector2(transparent_texel) + Vector2(0.5, 0.5)) * scale)
	var opaque_point := transform * ((Vector2(opaque_texel) + Vector2(0.5, 0.5)) * scale)
	await _click_and_check(viewport, host, window, transparent_point, selected.btn_id, "untagged original title button must keep its rectangular click target")
	selected.send_command("", '<basic_flag hit_transparency="false"/>')
	await _click_and_check(viewport, host, window, transparent_point, "TEST_BELOW", "an opted-in original title zero-alpha texel must pass through")
	await _click_and_check(viewport, host, window, opaque_point, selected.btn_id, "original title's opaque texel must queue its original command")
	print("Original title pointer probe: %s, source image %dx%d, both alpha regions" % [selected.btn_id, selected.btn_normal_img.get_width(), selected.btn_normal_img.get_height()])
	viewport.free()
	host.shutdown_runtime()
	_assert(FileAccess.get_sha256(archive_path) == initial_hash, "original title archive changed")


func _find_texel(img: Image, opaque: bool) -> Vector2i:
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			var alpha := img.get_pixel(x, y).a
			if (opaque and alpha >= 0.5) or (not opaque and alpha == 0.0):
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _click_and_check(viewport: SubViewport, host: Host, window: Host.HostWindow, point: Vector2, expected: String, label: String) -> void:
	host.begin_command_scope(label)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	viewport.push_input(motion, true)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		viewport.push_input(event, true)
	await process_frame
	var queued := host.peek_last_command_for_window(window.get_instance_id())
	_assert(queued.get("id") == expected and host.pending_command_count() == 1, "%s (got %s, count %d)" % [label, queued.get("id", "<none>"), host.pending_command_count()])


func _assert(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
