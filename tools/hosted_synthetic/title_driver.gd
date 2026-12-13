extends "res://tests/kogado_hy/test_hy_title_return.gd"

# Public synthetic device: pause the runtime's clock at explicit checkpoints.
# The same production supervisor, framebuffer and fixture from the asset-free
# regressions run here; the hosted job observes the X11 root, not these objects.
var _port: KogadoHyMainPlayer
var _phase := 0
var _trace: FileAccess
var _records := 0

class KeyDriver extends Node:
	var step: Callable
	var record: Callable
	var sent := 0
	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.keycode == KEY_F8 and not event.echo:
			get_viewport().set_input_as_handled()
			if event.pressed:
				sent += 1
				record.call("down", sent)
				step.call()
				record.call("phase", sent)
			else:
				record.call("up", sent)


func _mark(part: String, number: int) -> void:
	_records += 1
	if _records > 13 or number > 4:
		quit(4)
		return
	_trace.store_line("%s:%d" % [part, number])
	_trace.flush()


func _run() -> void:
	OS.unset_environment("KOGADO_SR_DIR")
	OS.unset_environment("URGAL_SR_DIR")
	var args := OS.get_cmdline_user_args()
	var ingress_smoke := args == PackedStringArray(["--headless-ingress-smoke"])
	var headless := ingress_smoke or args == PackedStringArray(["--headless-smoke"])
	root.title = "Urgal Synthetic Godot"
	root.borderless = true
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(640, 480)
	if not headless or ingress_smoke:
		_trace = FileAccess.open(OS.get_environment("URGAL_SYNTH_TRACE"), FileAccess.READ_WRITE)
		if _trace == null:
			quit(4)
			return
		_trace.seek_end()
	if not headless:
		root.position = Vector2i.ZERO
	_port = _player("")
	if _port == null:
		quit(2)
		return
	_port.set_process(false)
	_port.open_album_menu()
	if not headless or ingress_smoke:
		var driver := KeyDriver.new()
		driver.step = _step
		driver.record = _mark
		root.add_child(driver)
		_mark("ready", 0)
	if headless:
		var probes := [Vector2i(50, 120), Vector2i(250, 120), Vector2i(550, 120), Vector2i(430, 445)]
		for i in range(5):
			if i and ingress_smoke:
				for held: bool in [true, false]:
					var event := InputEventKey.new()
					event.keycode = KEY_F8
					event.pressed = held
					root.push_input(event, true)
			elif i:
				_step()
			for point in probes:
				var pixel := _port.framebuffer.surface.image.get_pixelv(point)
				print("SAMPLE %d %d %d" % [pixel.r8, pixel.g8, pixel.b8])
		quit(0)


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
