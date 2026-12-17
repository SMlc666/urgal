extends RefCounted

## Fixed, private inherited stdin only. This worker does no scene work and
## accepts no pathname/command/event. A stock Godot pipe can block; keep
## all reads in this dedicated worker. The parent owns bounded disposal.
const CAP := 192
var _mutex := Mutex.new()
var _ack := PackedByteArray()
var _end := PackedByteArray()
var _got_ack := false
var _got_end := false
var _closed := false
var _eof := false


static func packet(phase: String, challenge: String, nonce: String, pid: int, window: int,
		vm: int, seed: int, generation: int) -> PackedByteArray:
	return ("A01%s %s %s %d %d %d %d %d\n" % [
		phase,challenge,nonce,pid,window,vm,seed,generation]).to_ascii_buffer()


func _frame() -> PackedByteArray:
	var header := OS.read_buffer_from_stdin(4)
	if header.size() != 4:
		return PackedByteArray()
	var size := header.decode_u32(0)
	if size < 80 or size > CAP:
		return PackedByteArray()
	var raw := OS.read_buffer_from_stdin(size)
	return raw if raw.size() == size else PackedByteArray()


func run() -> void:
	var ack := _frame()
	_mutex.lock()
	_ack = ack
	_got_ack = true
	_mutex.unlock()
	var end := _frame() if not ack.is_empty() else PackedByteArray()
	_mutex.lock()
	_end = end
	_got_end = true
	_mutex.unlock()
	var eof := not end.is_empty() and OS.read_buffer_from_stdin(1).is_empty()
	_mutex.lock()
	_eof = eof
	_closed = true
	_mutex.unlock()


func view() -> Array:
	_mutex.lock()
	var row := [_got_ack,_ack.duplicate(),_got_end,_end.duplicate(),_closed,_eof]
	_mutex.unlock()
	return row
