extends SceneTree

const Timing = preload("res://core/launcher/mobile/letter_timing.gd")
const Library = preload("res://core/launcher/mobile/library.gd")
const Session = preload("res://core/launcher/mobile/session.gd")
const Main = preload("res://engines/kogado_hy/main_player.gd")

class Panels:
	var tree:
		get: return self
	func _avg_panels():
		return self
	func visible(_name):
		return true

class TouchSink:
	extends Node
	var down: InputEventMouseButton
	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			down = event


var failures := 0

func check(ok: bool) -> void:
	if not ok:
		failures += 1
		print_stack()

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var data := {"input":10,"accepted":20,"resolve":30,"read":40,"decode":340,"play":500,"text":550,"dispatch":580,"credit":900,"ink":1100}
	check(Timing.receipt(data) == "A01 us route=10 resolve=10 read=300 decode=160 text_at=540 dispatch_at=570 credit_at=890 ink_at=1090")
	for key in data:
		var bad := data.duplicate()
		bad.erase(key)
		check(Timing.receipt(bad) == "A01 NOT_RUN")
		bad[key] = false
		check(Timing.receipt(bad) == "A01 NOT_RUN")
	for malformed in [{"extra":"private"}, {"ink":5000011}, {"credit":1101}]:
		var bad := data.duplicate()
		bad.merge(malformed, true)
		check(Timing.receipt(bad) == "A01 NOT_RUN")

	var sink := TouchSink.new()
	root.add_child(sink)
	for down in [true, false]:
		var touch := InputEventScreenTouch.new()
		touch.window_id = root.get_window_id()
		touch.position = Vector2(120,120)
		touch.pressed = down
		Input.parse_input_event(touch)
		Input.flush_buffered_events()
	check(sink.down != null and sink.down.device == InputEvent.DEVICE_ID_EMULATION)
	if sink.down == null:
		quit(1)
		return
	for kind in ["good","stale","control","no_ink","second_press","interrupted","skipped","wrong_script","mouse"]:
		var l := Library.new()
		root.add_child(l)
		var t := Timing.new()
		t.install(l)
		var vm := SR01ScriptVM.new()
		vm.script_id=1
		vm.pc=230
		vm.waiting_click=true
		vm.authored_image_sha = Timing.IMAGE.hex_decode()
		vm.script_checksum=0x306b85e3
		vm.text_speed=60
		vm.novel_mode=true
		var img := Image.create(640,480,false,Image.FORMAT_RGBA8)
		var p := {"engine":{"vm":vm},"framebuffer":{"surface":{"image":img}},"surface_renderer":Panels.new(),
			"avg_skip_mode":false, "avg_auto_mode":false, "avg_menu_open":false,"avg_mes_visible":true,
			"config_state":{"text_speed":100},"avg_visible_chars":0}
		var e := sink.down.duplicate() as InputEventMouseButton
		t.route(p,e)
		check(not t.pending)
		t._button.pressed.emit()
		check(t.armed)
		if kind=="mouse":
			e.device=0
		if kind=="wrong_script":
			vm.script_checksum=2
		t.route(p,e)
		if kind in ["mouse","wrong_script"]:
			check(not t.pending)
			l.free()
			continue
		check(t.pending)
		t.mark("accepted")
		t.mark("resolve")
		t.mark("read")
		t.mark("decode")
		t.mark("play")
		vm.pc=250
		vm.waiting_click=false
		vm.revealing_text=true
		t.text(p)
		t.after_input(p)
		t.paint(p)
		if kind=="stale":
			vm.pc=252
		if kind=="control":
			img.set_pixel(605,268,Color.WHITE)
		if kind=="second_press":
			t.route(p,e)
		if kind=="interrupted":
			t.interrupt()
		if kind!="no_ink":
			img.set_pixel(65,123,Color.WHITE)
		p.avg_visible_chars = 2 if kind=="skipped" else 1
		t.mark("credit")
		t.paint(p)
		check(t.line.begins_with("A01 us ") if kind=="good" else t.line.begins_with("A01 NOT_RUN stage="))
		check(not t.armed and not t.pending and t._baseline.is_empty() and t.marks.is_empty())
		l.free()
	sink.free()
	var retry := Timing.new()
	retry.line = "A01 NOT_RUN stage=ink_gap"
	retry._copied = true
	retry._toggle()
	check(retry.armed and not retry._copied and retry.line.is_empty())
	retry._button.free()
	print("A01 preview controls: ", failures, " failures")
	quit(0 if failures == 0 else 1)
