extends SceneTree
const Probe := preload("res://engines/kogado_hy/mobile/hy_perf_probe.gd")
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failed := 0

class TouchSink extends Node:
	var emulated: InputEventMouseButton
	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.is_pressed() and event.device == InputEvent.DEVICE_ID_EMULATION:
			emulated = event

func _initialize() -> void:
	call_deferred("_run")

func need(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
		printerr("FAIL ", label)

func _player() -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		return null
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2.ZERO
	p.framebuffer.size = Vector2(640, 480)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var vm := p.engine.vm
	vm.message_visible = true
	vm.waiting_click = true
	return p

func _room() -> void:
	var p := _player()
	need(p != null, "room fixture")
	if p == null:
		return
	var vm := p.engine.vm
	vm.script_id = 2
	vm.date_month = 11
	vm.date_day = 28
	vm.time_hour = 9
	vm.time_minute = 0
	vm.message_buffer = "idle"
	p.avg_visible_chars = 4
	var probe := Probe.new()
	probe.bind_player(p)
	need(p.perf_probe == null and not p.framebuffer.perf_sample, "default off")
	probe.arm = true
	probe.bind_player(p)
	probe.delivery(p, 100_000)
	var now := Time.get_ticks_usec()
	p.framebuffer.perf_submit_begin = now
	p.framebuffer.perf_submit_end = now + 1
	probe.submitted(p, now, p.framebuffer.perf_submit_sequence)
	need(probe._compose.is_empty(), "stale texture update cannot count as a submission")
	probe.break_capture()
	for i in 31:
		probe.delivery(p, 100_000 + i * 100_000)
		if i % 3 == 0 and probe.idle.is_empty():
			p._render_current_state() # Actual Urgal framebuffer update.
	need(probe.idle.begins_with("idle ticks=31 submit=10 tick_p95=100000"), "idle update vs submit counts")
	need(probe._delivery.is_empty() and probe._compose.is_empty(), "aggregated, no sample retained")
	probe.idle = ""
	for i in 30:
		probe.delivery(p, 100_000 + i * 100_000)
	probe.route_in(p, _mouse(), 3_000_000)
	probe.delivery(p, 3_100_000)
	need(probe.idle.is_empty(), "interrupt must not report a quiet window")
	for i in range(1, 31):
		probe.delivery(p, 3_100_000 + i * 100_000)
	need(probe.idle.begins_with("idle ticks=31 submit=0"), "valid quiet-window non-submission")
	probe.idle = ""
	for i in 601:
		probe.delivery(p, 10_000_000 + i * 5000)
	need(probe.idle.begins_with("idle ticks=601 submit=0 tick_p95=-1 tick_max=-1"),
		"bounded samples cannot undercount or report truncated high-rate quantiles")
	p.free()
	probe.returned()
	probe._switch.free()
	probe._copy.free()

func _mouse() -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.pressed = true
	e.position = Vector2(370, 270)
	e.button_index = MOUSE_BUTTON_LEFT
	e.device = InputEvent.DEVICE_ID_EMULATION
	return e

func _tap(instant: bool = false) -> void:
	var p := _player()
	need(p != null, "tap fixture")
	if p == null:
		return
	var vm := p.engine.vm
	vm.script_id = 1
	vm.authored_image_sha = Probe.A01_SHA.hex_decode() # Generated, not an authored script.
	vm.script_checksum = 0x306b85e3
	vm.code.resize(254)
	vm.code.encode_u16(230, 0x41)
	vm.code.encode_u16(242, 0x01)
	vm.code.encode_s32(244, 1)
	vm.code.encode_u16(248, 0x40)
	vm.code.encode_u16(250, 0x49)
	vm.strings = PackedStringArray(["", "【つづき】" if instant else "つづき"])
	vm.message_buffer = "しょ"
	p.avg_visible_chars = 2
	vm.pc = 230
	vm.novel_mode = true
	vm.text_speed = 60
	p.config_state.set_slider_value("text_speed", 100)
	p._render_current_state()
	var probe := Probe.new()
	probe.arm = true
	probe.bind_player(p)
	var reject := _mouse()
	reject.device = 0
	probe.route_in(p, reject, 123)
	need(probe._route == Probe.NONE, "hardware mouse not Android emulated touch")
	var sink := TouchSink.new()
	root.add_child(sink)
	p.set_process_input(false) # Route one captured engine-emulated event explicitly below.
	var e := InputEventScreenTouch.new()
	e.window_id = root.get_window_id()
	e.position = _mouse().position
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	need(sink.emulated != null, "Godot translated screen touch into emulated pointer")
	if sink.emulated != null:
		# The headless Window stretches injected coordinates. Take the
		# engine-generated event and deliver at an exact fixture coordinate.
		var input := sink.emulated.duplicate() as InputEventMouseButton
		input.position = e.position
		p._input(input)
	if not instant:
		need(vm.pc == 250 and probe._accept >= 0 and probe._text >= probe._accept
			and probe._dispatch >= probe._text and probe._logical == Probe.NONE, "emulated touch consumes completed wait only")
	else:
		need(vm.pc == 250 and not probe.tap.is_empty(), "instant logical output submits during routing")
	for i in range(1, 15):
		p._process((1.0 / 60.0) + (0.000001 if i == 1 else 0.0))
		if not probe.tap.is_empty():
			break
	need(probe.tap.begins_with("tap route=") and probe.tap.contains(" logical_at=")
		and probe.tap.contains(" submit_at="), "first logical count increase has actual submission receipt")
	if probe.tap.begins_with("tap route="):
		var fields := probe.tap.split(" ")
		var logical := int(fields[4].get_slice("=", 1))
		var submitted := int(fields[5].get_slice("=", 1))
		need(submitted >= logical and logical >= 0, "ordered marks")
	need(probe._prefix == Probe.NONE and probe._route == Probe.NONE, "timing state released")
	e = e.duplicate() as InputEventScreenTouch
	e.pressed = false
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	sink.free()
	p.free()
	probe.returned()
	probe._switch.free()
	probe._copy.free()

func _run() -> void:
	_room()
	_tap()
	_tap(true)
	print("HyPerf generated failures=", failed)
	quit(0 if failed == 0 else 1)
