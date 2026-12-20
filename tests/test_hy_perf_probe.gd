extends SceneTree
const Probe := preload("res://engines/kogado_hy/mobile/hy_perf_probe.gd")
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failed := 0

class TouchSink extends Node:
	var emulated: InputEventMouseButton
	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.is_pressed() and event.device == InputEvent.DEVICE_ID_EMULATION:
			emulated = event

class VoiceFixture extends HyAudioManager:
	var delay := 0
	var stream_available := false
	var calls := 0
	func play_voice_id(_id: int, _dir: String, _sid: int = 1, _profile: HyTitleProfile = null,
			_pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
		calls += 1
		if delay > 0:
			OS.delay_msec(delay)
		return AudioStreamWAV.new() if stream_available else null


func _initialize() -> void:
	call_deferred("_run")

func need(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
		printerr("FAIL ", label)

func _player(voice: HyAudioManager = null) -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if voice != null:
		p.audio_mgr.free()
		p.audio_mgr = voice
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

func _tap(instant: bool = false, modified: bool = false) -> void:
	var voice := VoiceFixture.new()
	voice.delay = 25 if not instant else 0
	voice.stream_available = not instant
	var p := _player(voice)
	need(p != null, "tap fixture")
	if p == null:
		return
	var vm := p.engine.vm
	vm.script_id = 1
	vm.authored_image_sha = ("12".repeat(32) if modified else Probe.A01_SHA).hex_decode() # Generated.
	vm.script_checksum = 12 if modified else 0x306b85e3
	vm.code.resize(254)
	vm.code.encode_u16(228, 0x49)
	vm.code.encode_u16(230, 0x41)
	vm.code.encode_u16(232, 0x41)
	vm.code.encode_u16(234, 0x01)
	vm.code.encode_s32(236, 1004)
	vm.code.encode_u16(240, 0x4b)
	vm.code.encode_u16(242, 0x01)
	vm.code.encode_s32(244, 1)
	vm.code.encode_u16(248, 0x40)
	vm.code.encode_u16(250, 0x49)
	vm.strings = PackedStringArray(["", "下一句" if modified else ("【つづき】" if instant else "つづき")])
	vm.message_buffer = "上一" if modified else "しょ"
	p.avg_visible_chars = 2
	vm.pc = 230
	vm.novel_mode = true
	vm.text_speed = 60
	p.config_state.set_slider_value("text_speed", 100)
	p._render_current_state()
	var probe := Probe.new()
	probe._toggle(modified)
	probe.bind_player(p)
	if modified:
		probe._allow_modified = false
		probe.route_in(p, _mouse(), 123)
		need(probe._route == Probe.NONE, "authored mode refuses a changed image")
		probe._allow_modified = true
		var saved := vm.code.duplicate()
		for offset in [228, 230, 232, 234, 236, 240, 242, 244, 248]:
			vm.code[offset] = vm.code[offset] ^ 1
			probe.route_in(p, _mouse(), 123)
			need(probe._route == Probe.NONE, "modified edge rejects changed opcode/operand at %d" % offset)
			vm.code = saved.duplicate()
		vm.code.resize(249)
		probe.route_in(p, _mouse(), 123)
		need(probe._route == Probe.NONE, "modified edge rejects truncated TEXT")
		vm.code = saved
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
		var accepted := int(fields[1].get_slice("=", 1))
		var text_at := int(fields[2].get_slice("=", 1))
		var update_call := int(fields[6].get_slice("=", 1))
		var compose := int(fields[7].get_slice("=", 1))
		var voice_call := int(fields[9].get_slice("=", 1))
		need(fields[8] == ("source=modified_a01_edge" if modified else "source=authored_a01"),
			"modified edge cannot report exact original scope")
		need(voice.calls == 1 and voice_call >= voice.delay * 1000 and text_at - accepted >= voice_call,
			"controlled synchronous voice time is in pre-TEXT dispatch")
		need(fields[10] == ("voice=no_stream" if instant else "voice=stream_returned")
			and compose >= 0 and update_call >= 0, "voice outcome and both CPU submission stages")
	need(probe._prefix == Probe.NONE and probe._route == Probe.NONE and probe._voice_us == Probe.NONE,
		"timing state released")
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
	_tap(false, true)
	print("HyPerf generated failures=", failed)
	quit(0 if failed == 0 else 1)
