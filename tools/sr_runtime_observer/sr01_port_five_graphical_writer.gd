extends "res://tools/sr_runtime_observer/sr01_port_first_batch_edge.gd"

## The same adopted Writer, with a test-only bounded publish scope.
## Input, IPC receipt and real optical decisions belong to separate owners.
var _batch_publish := false
var _batch_index := -1
var _batch_proof: Callable
var _batch_identity: Array


func bind_batch(offer: RefCounted, proof: Callable) -> bool:
	if _batch_index != -1 or not proof.is_valid() or offer == null or offer != _offer \
			or _handoff != Handoff.PARKED:
		return false
	_batch_index = 0
	_batch_proof = proof
	_batch_identity = _stream_identity()
	return true


func _batch_valid() -> bool:
	return _batch_index >= 0 and _batch_index < _outline.size()-1 \
		and _batch_identity == _stream_identity() and _handoff == Handoff.PARKED \
		and not _signal.is_null() and not _signal.is_connected(legacy_delivery) and not _signal.is_connected(_legacy) \
		and _old_skipped == 1 and _writer != null and _writer._owner() \
		and _batch_proof.is_valid() and _batch_proof.call() == true \
		and _vm.pc >= _outline[_batch_index] and _vm.pc <= _outline[_batch_index+1]


func _exclusive(client: KogadoHyMainPlayer,view: Window,dir: DirAccess,waits: PackedInt32Array) -> bool:
	if not _batch_publish:
		return super._exclusive(client,view,dir,waits)
	return client == _player and view == _window and dir == _dir and waits == _outline and _batch_valid()


func at_source(index: int, gen: int) -> bool:
	if index != _batch_index or not _batch_valid() or _vm.pc != _outline[index] \
			or not _writer._settled() or _writer._sequence != gen:
		return false
	var word := "actor wait %d" if index == 0 else "actor batch wait %d"
	return _writer._read_current() == "%s %d %s" % [_nonce,gen,word % _vm.pc]


func publish(index: int) -> String:
	if index != _batch_index or not _batch_valid():
		return ""
	_batch_publish = true
	var token: String = _writer.observe(_player,_window)
	_batch_publish = false
	return token


func commit(index: int, gen: int) -> bool:
	if index != _batch_index or not _batch_valid() or _vm.pc != _outline[index+1] \
			or not _writer._settled() or _writer._sequence != gen \
			or _writer._read_current() != "%s %d actor batch wait %d" % [_nonce,gen,_vm.pc]:
		return false
	if index+1 < _outline.size()-1:
		_batch_index += 1
	return true


func retire_terminal(index: int, gen: int) -> bool:
	if index != _outline.size()-2 or not commit(index,gen):
		return false
	var path := _path
	var expected := "%s %d other" % [_nonce,gen+1]
	_batch_publish = true
	_writer.close()
	_batch_publish = false
	_batch_proof = Callable()
	_batch_identity = []
	revoke()
	return FileAccess.get_file_as_string(path) == expected


func revoke() -> void:
	_batch_proof = Callable()
	_batch_identity = []
	_batch_index = -1
	super.revoke()
