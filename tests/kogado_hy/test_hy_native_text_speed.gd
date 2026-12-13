extends SceneTree
## Exact speed math and the real mouse input path, no original game resources.
var failures := 0
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TEXT := "おはようございます。つづきがまだあります。"


class Probe extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass


func _initialize() -> void:
	call_deferred("_run")


func check(value: bool, label: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: ", label)


func click(pos: Vector2, pressed: bool) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = pos
	mouse.pressed = pressed
	root.push_input(mouse, true)


func setup(p: KogadoHyMainPlayer, raw: int, speed: int, force: bool, text: String = TEXT) -> SR01ScriptVM:
	var vm := p.engine.vm
	vm.reset_execution()
	vm.strings = PackedStringArray(["", text, "一", "二"])
	vm.code = PackedByteArray([1,0,1,0,0,0, 0x40,0, 0x49,0, 1,0,2,0,0,0, 1,0,3,0,0,0,
		1,0,0,0,0,0, 1,0,0,0,0,0, 0x78,0, 0x49,0])
	vm.dispatch_override = force
	vm.text_speed = speed
	p.config_state.set_slider_value("text_speed", raw)
	p._step_vm_until_pause()
	return vm


func _run() -> void:
	var p := Probe.new()
	if not Isolation.attach(root, p):
		p.free()
		quit(1)
		return
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2.ZERO
	p.framebuffer.size = Vector2(640, 480)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var center := Vector2(20, 220)
	var vm := setup(p, 100, 100, false)
	check(vm.pc == 8 and vm.revealing_text, "authored print pauses separately from 0x49")
	p._process(0.2)
	check(is_equal_approx(p.avg_visible_chars, 2.0) and vm.pc == 8,
		"zero-point-two seconds at script 100 and raw Config 100 reveals two, not the whole line")
	p.config_state.set_slider_value("text_speed", 0)
	p._process(0.2)
	check(is_equal_approx(p.avg_visible_chars, 4.0) and vm.pc == 8,
		"changing config cannot retime an already authored run")
	click(center, true)
	check(not vm.revealing_text and vm.waiting_click and vm.pc == 10
		and int(p.avg_visible_chars) == TEXT.length(), "first actual mouse down reveals but cannot consume explicit WAIT")
	click(center, false)
	check(vm.waiting_click and vm.pc == 10, "release is inert after an advance press")
	click(center, true)
	click(center, false)
	check(not vm.waiting_click and vm.waiting_choice and vm.pc == 36, "second complete click reaches intact choices")
	click(center, true)
	click(center, false)
	check(vm.waiting_choice and vm.pc == 36, "background press cannot confirm an authored choice")
	var row := p.surface_renderer.subwin_rect("SelText")
	click(Vector2(row.position + Vector2i(4, 24)) + Vector2(0.5, 0.5), true)
	check(not vm.waiting_choice and vm.waiting_click and vm.pc == 38, "actual enabled choice dispatches normally")
	click(Vector2(row.position + Vector2i(4, 24)) + Vector2(0.5, 0.5), false)

	vm = setup(p, 0, 100, true)
	click(center, true)
	click(center, false)
	check(vm.revealing_text and vm.pc == 8 and p.avg_visible_chars == 0.0,
		"dispatch-protected reveal ignores unsupported manual acceleration and does not advance the PC")
	p._process(0.2)
	check(p.avg_visible_chars == 2.0 and vm.pc == 8, "protected uses unscaled authored timing even at instant config")
	vm = setup(p, 50, 200, false)
	p._process(0.2)
	check(p.avg_visible_chars == 8.0 and vm.pc == 8, "script 200 × delay percentage 50 => 40 cells/s")
	vm = setup(p, 0, 100, false)
	p._process(0.0)
	check(p.avg_visible_chars == TEXT.length() and vm.waiting_click and vm.pc == 10,
		"zero config is instant and does not consume WAIT")
	vm = setup(p, 100, 0, false)
	p._process(0.0)
	check(p.avg_visible_chars == TEXT.length() and vm.waiting_click and vm.pc == 10,
		"zero script speed is instant even with max raw duration")
	vm = setup(p, 100, 100, false, "【章】")
	p._process(0.0)
	check(p.avg_visible_chars == 3.0 and vm.waiting_click and vm.pc == 10,
		"native leading CP932 8179 path disables delay without itself advancing the WAIT")
	var cfg := HyConfigState.new()
	check(cfg.text_speed == 100, "fresh config uses authored delay")
	cfg.from_sr_ini("[SR]\nVolumeBGM=42")
	check(cfg.text_speed == 100, "missing UserTextSpeed uses the authored default in a fresh profile")
	for raw in ["-1", "101", "invalid", "37ms", "-0x25", "0x65", ""]:
		cfg.text_speed = 33
		cfg.from_sr_ini("[SR]\nUserTextSpeed=" + raw)
		check(cfg.text_speed == 100, "out-of-range or invalid INI setting falls back to 100: " + raw)
	for token in ["$25", "0x25", "X25", "037", "+37"]:
		cfg.from_sr_ini("[SR]\nUserTextSpeed=" + token)
		check(cfg.text_speed == 37, "native integer token is accepted: " + token)
	for raw in [0, 1, 50, 73, 100]:
		var old_profile := JSON.stringify({"text_speed": raw}).to_utf8_buffer()
		check(p.saves.write_bytes_atomic(HyConfigState.CONFIG_FILENAME, old_profile) == OK, "write isolated test profile")
		var restored := HyConfigState.new()
		check(restored.load_from_sandbox(p.saves) and restored.text_speed == raw, "old raw JSON percentage keeps its exact value")
		check(p.saves.read_bytes(HyConfigState.CONFIG_FILENAME) == old_profile, "reading old JSON never rewrites it")
		var imported := HyConfigState.new()
		imported.from_sr_ini("[SR]\nUserTextSpeed=%d" % raw)
		check(imported.text_speed == raw, "native in-range INI percentage keeps its exact value")
	check(cfg.has_method("typewriter_delay_units"), "native integer delay API")
	if cfg.has_method("typewriter_delay_units"):
		cfg.from_sr_ini("[SR]\nUserTextSpeed=33")
		check(cfg.call("typewriter_delay_units", 128, false) == 77
			and cfg.call("typewriter_delay_units", 128, true) == 234,
			"truncate authored division and scaled division separately")
		cfg.from_sr_ini("[SR]\nUserTextSpeed=1")
		check(cfg.call("typewriter_delay_units", 3000, false) == 1,
			"positive subunit intervals clamp to one, not instant")
		cfg.from_sr_ini("[SR]\nUserTextSpeed=0")
		check(cfg.text_speed == 0 and cfg.call("typewriter_delay_units", 128, false) == 0,
			"retain raw original 0 and do not remap it")
	p.free()
	print("SR authored typewriter and pointer: failures=", failures)
	quit(1 if failures > 0 else 0)
