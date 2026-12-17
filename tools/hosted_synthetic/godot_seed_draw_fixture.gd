extends SceneTree

## Asset-free graphical main-loop fixture; no script VM, game or input.
const TITLE := "Urgal Seed Pipe Fixture"
const OLD_GENERATION := 19
const MARK_MS := 70

class Reader:
	var mutex := Mutex.new()
	var arrived := false
	var packet := PackedByteArray()
	var done := false
	var eof := false

	func run() -> void:
		var header := OS.read_buffer_from_stdin(4)
		var data := PackedByteArray()
		if header.size() == 4:
			var size := header.decode_u32(0)
			if size >= 78 and size <= 160:
				data = OS.read_buffer_from_stdin(size)
				if data.size() != size:
					data = PackedByteArray()
		mutex.lock()
		packet = data
		arrived = true
		mutex.unlock()
		var clean := not data.is_empty() and OS.read_buffer_from_stdin(1).is_empty()
		mutex.lock()
		eof = clean
		done = true
		mutex.unlock()

	func view() -> Array:
		mutex.lock()
		var row := [arrived,packet.duplicate(),done,eof]
		mutex.unlock()
		return row


class Canvas:
	extends Control
	var phase := 1
	var serial := 1
	var generation := 19
	var challenge := PackedByteArray()
	var drawn_phase := 0
	var drawn_generation := 0

	func bits(value: int,count: int,x: int,y: int) -> void:
		for i in range(count):
			draw_rect(Rect2(x+i*12,y,8,8),Color.WHITE if ((value >> i) & 1) != 0 else Color.BLACK)

	func _draw() -> void:
		draw_rect(Rect2(0,0,640,480),Color.BLACK)
		draw_rect(Rect2(80,130,480,220),Color.BLUE)
		draw_rect(Rect2(95,165,150,155),Color.RED)
		draw_rect(Rect2(390,165,150,155),Color(0,1,0,1))
		bits(phase,2,35,22)
		bits(serial,8,35,50)
		bits(generation,8,35,75)
		for i in range(16):
			var value := int(challenge[i]) if challenge.size()==16 else 0
			@warning_ignore("integer_division")
			var row := i / 4
			bits(value,8,35+(i%4)*104,382+row*14)
		drawn_phase = phase
		drawn_generation = generation


var _reader := Reader.new()
var _thread := Thread.new()
var _scene: Canvas
var _nonce := ""
var _token := ""
var _portable := false
var _freeze := false
var _bound := false
var _ready := false
var _ack := false
var _error := ""
var _last_mark := 0
var _started := 0
var _custody := false
var _leak := false
var _fenced := false
var _old_serial := 0
var _old_frame := 0
var _old_path := ""
var _writer_acked := false
var _scene_owner: Canvas
var _vm := RefCounted.new() # Generated identity only, no game VM.
var _vm_owner: RefCounted
var _root_owner: Window
var _anchor_xid := 0


static func _hex32(value: String) -> bool:
	if value.length()!=32:
		return false
	for digit in value:
		if not "0123456789abcdef".contains(digit):
			return false
	return true


func _initialize() -> void:
	_nonce = OS.get_environment("URGAL_SYNTHETIC_SEED_NONCE")
	var mode := OS.get_cmdline_user_args()
	_portable = mode == PackedStringArray(["--portable"])
	_freeze = mode == PackedStringArray(["--freeze-control"])
	_leak = mode == PackedStringArray(["--custody-still-writing"])
	_custody = mode == PackedStringArray(["--custody"]) or _leak
	if not _hex32(_nonce) or OS.get_stdin_type()!=OS.STD_HANDLE_PIPE or OS.get_stdout_type()!=OS.STD_HANDLE_PIPE \
 \
			or (_portable and DisplayServer.get_name()!="headless") \
 \
			or (not _portable and DisplayServer.get_name().to_lower()!="x11") \
 \
			or (not mode.is_empty() and not _portable and not _freeze and not _custody):
		quit(2)
		return
	root.title = TITLE
	root.size = Vector2i(640,480)
	root.position = Vector2i.ZERO
	root.unresizable = true
	_scene = Canvas.new()
	root.add_child(_scene)
	if _custody:
		_scene_owner = _scene
		_vm_owner = _vm
		_root_owner = root
		_old_path = ProjectSettings.globalize_path("res://fixture-writer")
		if FileAccess.file_exists(_old_path) or FileAccess.file_exists(_old_path + ".next"):
			quit(2)
			return
		RenderingServer.frame_post_draw.connect(_old_delivery)
	_scene.queue_redraw()
	if not _portable:
		RenderingServer.frame_post_draw.connect(_draw_complete)
	if _thread.start(_reader.run)!=OK:
		quit(2)
		return
	_started = Time.get_ticks_msec()
	process_frame.connect(_step)


func _binding_marker() -> void:
	if _portable or _bound:
		return
	var xid := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if xid <= 1:
		return
	_bound = true
	if _custody:
		_anchor_xid = xid
	print("FX_SEED_BIND %s %d %d %d %d" % [
		_nonce,OS.get_process_id(),OLD_GENERATION,root.get_instance_id(),xid])


func _ready_marker() -> void:
	if _ready:
		return
	# A native handle is a candidate for administrative focus, not a
	# rendering receipt. Keep READY dependent on a completed first draw.
	if not _portable:
		_binding_marker()
		if not _bound:
			return
	var xid := 0 if _portable else DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if not _portable and xid <= 1:
		_error = "drawable"
		return
	if _custody and _old_serial == 0:
		_old_delivery()
		if not _error.is_empty() or _old_serial == 0:
			return
	_ready = true
	print("FX_SEED_READY %s %d %d %d %d" % [
		_nonce,OS.get_process_id(),OLD_GENERATION,root.get_instance_id(),xid])
	if _custody:
		print("FX_CUSTODY_READY " + _identity())


func _identity() -> String:
	return "%s %d %d %d %d %d" % [
		_nonce,OS.get_process_id(),root.get_instance_id(),_anchor_xid,
		_scene.get_instance_id(),_vm.get_instance_id()]


func _same_owner() -> bool:
	return root == _root_owner and _scene == _scene_owner and _vm == _vm_owner \
		and _scene.get_parent() == root and _anchor_xid > 1 \
		and _anchor_xid == DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE) \
		and root.position == Vector2i.ZERO and root.size == Vector2i(640,480)


func _old_write() -> void:
	_old_serial += 1
	if not _same_owner() or _old_serial > 255 or FileAccess.file_exists(_old_path + ".next"):
		_error = "writer"
		return
	var dst := FileAccess.open(_old_path + ".next", FileAccess.WRITE)
	if dst == null:
		_error = "writer"
		return
	var stored := dst.store_string("FX_CUSTODY_OLD %s %d\n" % [_identity(),_old_serial])
	dst.flush()
	var status := dst.get_error()
	dst.close()
	if not stored or status != OK or FileAccess.set_unix_permissions(_old_path + ".next",384) != OK \
			or DirAccess.rename_absolute(_old_path + ".next",_old_path) != OK:
		_error = "writer"


func _old_delivery() -> void:
	if _fenced or not _bound or _old_frame == _scene.serial:
		return
	_old_frame = _scene.serial
	_old_write()


func _fence() -> bool:
	if _fenced or not _same_owner() or not root.has_focus() or _old_serial == 0 \
			or not RenderingServer.frame_post_draw.is_connected(_old_delivery):
		return false
	_fenced = true # Blocks queued invocations before disconnection.
	RenderingServer.frame_post_draw.disconnect(_old_delivery)
	if RenderingServer.frame_post_draw.is_connected(_old_delivery):
		return false
	# Exercise the actual callback after the fence, as if already queued.
	# No writes from this deferred invocation are authorized.
	_old_delivery.call_deferred()
	return true


func _ack_marker() -> void:
	if _ack or _token.is_empty():
		return
	_ack = true
	var xid := 0 if _portable else DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	print("FX_SEED_ACK %s %s %d %d %d %d %d" % [
		_token,_nonce,OS.get_process_id(),OLD_GENERATION,_scene.generation,root.get_instance_id(),xid])
	if _custody and _fenced and _same_owner() and root.has_focus():
		print("FX_CUSTODY_FENCED %s %s %d" % [_token,_identity(),_old_serial])
		_writer_acked = true


func _draw_complete() -> void:
	if _scene.drawn_phase == 1 and _scene.drawn_generation == OLD_GENERATION:
		_ready_marker()
	elif _scene.drawn_phase == 2 and _scene.drawn_generation == OLD_GENERATION+1:
		_ack_marker()
		if _leak and _writer_acked:
			_old_write() # Deliberate fixture-only still-writing counterexample.


func _step() -> void:
	if _portable:
		_ready_marker()
	else:
		_binding_marker()
	var row := _reader.view()
	if not _error.is_empty():
		if row[2] and not _thread.is_alive():
			_thread.wait_to_finish()
			print("FX_SEED_REFUSED ",_error)
			quit(1)
		return
	if _ready and row[0] and _token.is_empty():
		var bytes: PackedByteArray = row[1]
		var fields := bytes.get_string_from_ascii().split(" ",true,6)
		if fields.size()!=7 or not _hex32(fields[1]):
			_error = "request"
			return
		var xid := 0 if _portable else DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
		var expected := "SEED2 %s %s %d %d %d %d\n" % [
			fields[1],_nonce,OS.get_process_id(),OLD_GENERATION,root.get_instance_id(),xid]
		if bytes!=expected.to_ascii_buffer():
			_error = "identity"
			return
		if _custody and not _fence():
			_error = "fence"
			return
		_token = fields[1]
		_scene.phase = 2
		_scene.generation = OLD_GENERATION+1
		_scene.serial = 1
		_scene.challenge = _token.hex_decode()
		_last_mark = Time.get_ticks_msec()
		_scene.queue_redraw()
		if _portable:
			_ack_marker() # Framing only; not a render assertion.
	if not (_scene.phase==2 and _freeze) and Time.get_ticks_msec()-_last_mark >= MARK_MS:
		_last_mark = Time.get_ticks_msec()
		_scene.serial = mini(255,_scene.serial+1)
		_scene.queue_redraw()
	if row[2] and not _thread.is_alive():
		_thread.wait_to_finish()
		if _ack and row[3] and (not _custody or (_writer_acked and _same_owner() and root.has_focus())):
			print("FX_SEED_DONE")
			quit()
		else:
			print("FX_SEED_REFUSED eof")
			quit(1)
	elif Time.get_ticks_msec()-_started > 10000:
		# Parent closes the request fd and owns the bounded child watchdog.
		_error = "watchdog"
