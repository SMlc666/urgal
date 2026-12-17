extends RefCounted

## Exactly 11 fixed framed records, taken one at a time from inherited stdin.
## No scene access on the blocking worker; parent closes the pipe on refusal.
const COUNT := 11
var _mutex := Mutex.new()
var _wake := Semaphore.new()
var _ready := false
var _data := PackedByteArray()
var _eof := false
var _closed := false
var _cancel := false


func run() -> void:
	var complete := true
	for _i in range(COUNT):
		var h := OS.read_buffer_from_stdin(4)
		var body := PackedByteArray()
		if h.size() == 4 and h.decode_u32(0) >= 88 and h.decode_u32(0) <= 192:
			var n := h.decode_u32(0)
			body = OS.read_buffer_from_stdin(n)
			if body.size() != n:
				body = PackedByteArray()
		_mutex.lock()
		_data = body
		_ready = true
		_mutex.unlock()
		_wake.wait()
		_mutex.lock()
		var canceled := _cancel
		_mutex.unlock()
		if canceled or body.is_empty():
			complete = false
			break
	var eof := complete and OS.read_buffer_from_stdin(1).is_empty()
	_mutex.lock()
	_eof = eof
	_closed = true
	_mutex.unlock()


func view() -> Array:
	_mutex.lock()
	var result := [_ready,_data.duplicate(),_closed,_eof]
	_mutex.unlock()
	return result


func take() -> PackedByteArray:
	_mutex.lock()
	var value := PackedByteArray()
	if _ready and not _cancel:
		value = _data.duplicate()
		_ready = false
		_wake.post()
	_mutex.unlock()
	return value


func stop_wait() -> void:
	_mutex.lock()
	_cancel = true
	_wake.post()
	_mutex.unlock()
