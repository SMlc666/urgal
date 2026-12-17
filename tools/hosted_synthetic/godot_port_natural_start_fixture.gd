extends SceneTree

## Generated app input endpoint only: no Urgal scene, assets, VM or game.
class Sink:
	extends Node
	var trace := ""
	var invalid := false

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			return
		if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT \
				or event.position != Vector2(80,48) or event.alt_pressed or event.ctrl_pressed \
				or event.meta_pressed or event.shift_pressed or event.is_canceled() \
				or trace.length() >= 4:
			invalid = true
			return
		trace += "D" if event.pressed else "U"

class ReadCommand:
	var lock := Mutex.new()
	var command := PackedByteArray()

	func run() -> void:
		var raw := OS.read_buffer_from_stdin(1)
		lock.lock()
		command = raw if raw == PackedByteArray([0x51]) else PackedByteArray([0])
		lock.unlock()

	func current() -> PackedByteArray:
		lock.lock()
		var out := command.duplicate()
		lock.unlock()
		return out

var _nonce := ""
var _xid := 0
var _sink := Sink.new()
var _reader := ReadCommand.new()
var _thread := Thread.new()

func _initialize() -> void:
	_nonce = OS.get_environment("URGAL_SYNTHETIC_PORT_START")
	if _nonce.length() != 32 or DisplayServer.get_name().to_lower() != "x11" \
			or OS.get_stdin_type() != OS.STD_HANDLE_PIPE or OS.get_stdout_type() != OS.STD_HANDLE_PIPE:
		quit(2)
		return
	for d in _nonce:
		if not "0123456789abcdef".contains(d):
			quit(2)
			return
	root.title = "Generated Urgal Start Receiver"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.unresizable = true
	root.size = Vector2i(640,480)
	root.position = Vector2i.ZERO
	var fill := ColorRect.new()
	fill.color = Color(0.17, 0.25, 0.48)
	fill.size = Vector2(640,480)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(fill)
	root.add_child(_sink)
	if _thread.start(_reader.run) != OK:
		quit(2)
		return
	call_deferred("_ready_and_report")

func _ready_and_report() -> void:
	await RenderingServer.frame_post_draw
	_xid = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if _xid <= 1 or root.size != Vector2i(640,480) or root.position != Vector2i.ZERO:
		quit(2)
		return
	print("FX_PORT_START_READY %s %d %d" % [_nonce,OS.get_process_id(),_xid])
	var deadline := Time.get_ticks_msec()+5000
	var request := _reader.current()
	while request.is_empty() and Time.get_ticks_msec()<deadline:
		await process_frame
		request = _reader.current()
	if not _thread.is_alive():
		_thread.wait_to_finish()
	if request != PackedByteArray([0x51]):
		quit(2)
		return
	await process_frame
	var events := "INVALID" if _sink.invalid else "NONE" if _sink.trace.is_empty() else _sink.trace
	print("FX_PORT_START_REPORT %s %d %d %s" % [_nonce,OS.get_process_id(),_xid,events])
	quit()
