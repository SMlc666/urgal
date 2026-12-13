extends "res://tests/kogado_hy/test_hy_title_return.gd"

# Public synthetic device: pause the runtime's clock at explicit checkpoints.
# The same production supervisor, framebuffer and fixture from the asset-free
# regressions run here; the hosted job observes the X11 root, not these objects.
var _port: KogadoHyMainPlayer
var _phase := 0

class KeyDriver extends Node:
	var step: Callable
	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.keycode == KEY_F8 and event.pressed and not event.echo:
			get_viewport().set_input_as_handled()
			step.call()


func _run() -> void:
	OS.unset_environment("KOGADO_SR_DIR")
	OS.unset_environment("URGAL_SR_DIR")
	var headless := OS.get_cmdline_user_args() == PackedStringArray(["--headless-smoke"])
	root.title = "Urgal Synthetic Godot"
	root.borderless = true
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(640, 480)
	if not headless:
		root.position = Vector2i.ZERO
	_port = _player("")
	if _port == null:
		quit(2)
		return
	_port.set_process(false)
	_port.open_album_menu()
	if headless:
		var probes := [Vector2i(50, 120), Vector2i(250, 120), Vector2i(550, 120), Vector2i(430, 445)]
		for i in range(5):
			if i:
				_step()
			for point in probes:
				var pixel := _port.framebuffer.surface.image.get_pixelv(point)
				print("SAMPLE %d %d %d" % [pixel.r8, pixel.g8, pixel.b8])
		quit(0)
	else:
		var driver := KeyDriver.new()
		driver.step = _step
		root.add_child(driver)


func _step() -> void:
	_phase += 1
	match _phase:
		1:
			var leave := Vector2(_port.extra_ui_renderer.component_rect("TAlbumMenu", "ExitBtn").get_center())
			_button(leave, true)
			_button(leave, false)
			_port._process(32.0 / 30.0)
		2: _port._process(1.0)
		3: _port._process(16.0 / 30.0)
		4: _port._process(16.0 / 30.0)
