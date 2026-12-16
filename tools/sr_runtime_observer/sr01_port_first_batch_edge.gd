extends "res://tools/sr_runtime_observer/sr01_port_parked_batch_handoff.gd"

## Test-side app producer for *one* first authored edge. Nothing in this
## class sends or produces a delivered-input receipt. Existing parked and
## protected paths do not instantiate it. No second-edge writer is exposed.
enum First { UNUSED, ARMING, ARMED, SENT, DELIVERED, TARGET, CLOSED }
const ARM_MS := 150
const ACK_MS := 200
const SETTLE_MS := 9000

var _first := First.UNUSED
var _edge_proof: RefCounted
var _edge_verify: Callable
var _edge_offer: RefCounted
var _edge_id: Array
var _source_generation := 0
var _target := 0
var _cutoff := 0
var _checking_first := false
var _publishing_first := false
var _pending_seen := false


func _within() -> bool:
	return Time.get_ticks_msec() <= _cutoff


func _same_stream() -> bool:
	return OS.get_thread_caller_id() == _thread and _phase == Phase.SEED \
		and _handoff == Handoff.PARKED and _old_skipped == 1 and not _in_legacy \
		and not _signal.is_null() and not _signal.is_connected(legacy_delivery) and not _signal.is_connected(_legacy) \
		and is_instance_valid(_player) and is_instance_valid(_window) and _player.is_inside_tree() \
		and _player.get_window() == _window and _player.engine.vm == _vm and _dir != null \
		and _writer != null and _stream_identity() == _edge_id and _writer._waits == _outline \
		and _outline.size() == Writer.EDGE_COUNT+1 and _outline[1] == _target \
		and Plan.A01_SEED_WAIT <= _vm.pc and _vm.pc <= _target


func _verify(stage: String, receipt: RefCounted) -> bool:
	if receipt == null or _checking_first or not _edge_verify.is_valid() or not _same_stream():
		return false
	var phase := _first
	_checking_first = true
	var value: Variant = _edge_verify.call(stage,receipt,_player,_window,_dir,_source_generation,_target)
	_checking_first = false
	return value is bool and value and _first == phase and _same_stream()


func _exclusive(client: KogadoHyMainPlayer,view: Window,dir: DirAccess,waits: PackedInt32Array) -> bool:
	if not _publishing_first:
		return super._exclusive(client,view,dir,waits)
	# Widen only for the private writer call bounded by an acknowledged
	# release. The old gate, unused modes and normal heartbeat remain seed-only.
	return client == _player and view == _window and dir == _dir and waits == _outline \
		and _verify("owns",_edge_proof)


func observe_seed() -> int:
	return super.observe_seed() if _first == First.UNUSED else 0


func begin_first(parked: RefCounted, initial_proof: RefCounted, verify_live: Callable) -> RefCounted:
	if _first != First.UNUSED or _checking_first or OS.get_thread_caller_id() != _thread:
		return null
	_first = First.ARMING
	_cutoff = Time.get_ticks_msec()+ARM_MS
	var generation: int = _writer._sequence if _writer != null else 0
	if _handoff != Handoff.PARKED or parked == null or parked != _offer or not verify_live.is_valid() \
			or not _matches(generation) or _outline.size() < 2:
		revoke()
		return null
	_edge_proof = initial_proof
	_edge_verify = verify_live
	_edge_id = _stream_identity()
	_source_generation = generation
	_target = _outline[1]
	if not _verify("source",_edge_proof) or not _within() or not _matches(generation):
		revoke()
		return null
	_first = First.ARMED
	_edge_offer = RefCounted.new()
	return _edge_offer


func preflight_first(ticket: RefCounted) -> bool:
	if _first != First.ARMED or _checking_first or OS.get_thread_caller_id() != _thread:
		return false
	if ticket == null or ticket != _edge_offer or not _within() \
			or not _matches(_source_generation) or not _verify("preflight",_edge_proof) \
			or not _within() or not _matches(_source_generation):
		revoke()
		return false
	_first = First.SENT
	_cutoff = Time.get_ticks_msec()+ACK_MS
	return true


func confirm_first_pair(ticket: RefCounted, independent_pair: RefCounted) -> bool:
	if _first != First.SENT or _checking_first or OS.get_thread_caller_id() != _thread:
		return false
	if ticket == null or ticket != _edge_offer or independent_pair == _edge_proof or independent_pair == ticket \
			or not _within() or not _verify("delivered",independent_pair) or not _within() \
			or _writer._sequence != _source_generation \
			or _writer._read_current() != "%s %d %s" % [_nonce,_source_generation,_seed]:
		revoke()
		return false
	_first = First.DELIVERED
	_cutoff = Time.get_ticks_msec()+SETTLE_MS
	return true


func observe_first(ticket: RefCounted) -> String:
	if _first not in [First.DELIVERED,First.TARGET] or _checking_first \
			or OS.get_thread_caller_id() != _thread:
		return ""
	if ticket == null or ticket != _edge_offer or not _within() or not _verify("owns",_edge_proof) \
			or not _writer._owner() or (_first == First.TARGET and (_vm.pc != _target or not _writer._settled())) \
			or (_vm.pc == _target and _writer._settled() and not _pending_seen):
		revoke()
		return ""
	var previous: int = _writer._sequence
	var target_text := "actor batch wait %d" % _target
	_publishing_first = true
	var token: String = _writer.observe(_player,_window)
	_publishing_first = false
	if not _same_stream() or not _within() or _writer._sequence not in [previous,previous+1] \
			or _writer._read_current() != "%s %d %s" % [_nonce,_writer._sequence,token] \
			or token not in [_seed,"other",target_text] or (token == _seed and _pending_seen):
		revoke()
		return ""
	if token == "other":
		_pending_seen = true
	elif token == target_text:
		_first = First.TARGET
	return token


func finish_first(ticket: RefCounted, independent_settled: RefCounted) -> bool:
	if _first != First.TARGET or _checking_first or OS.get_thread_caller_id() != _thread:
		return false
	var good: bool = ticket != null and ticket == _edge_offer and independent_settled != _edge_proof \
		and independent_settled != ticket and _within() and _verify("settled",independent_settled) \
		and _within() and _vm.pc == _target and _writer._settled() \
		and _writer._read_current() == "%s %d actor batch wait %d" % [_nonce,_writer._sequence,_target]
	if not good:
		revoke()
		return false
	var path := _path
	var revoked := "%s %d other" % [_nonce,_writer._sequence+1]
	revoke()
	return FileAccess.get_file_as_string(path) == revoked


func revoke() -> void:
	if OS.get_thread_caller_id() != _thread:
		return
	# Close the same writer *before* the parked base erases identity. If
	# the independent owner is lost, skip the edit and let scope disposal
	# invalidate this receipt; never overwrite an unowned stream.
	if not _checking_first and not _publishing_first and _first in [First.DELIVERED,First.TARGET] and _same_stream():
		_publishing_first = true
		_writer.close()
		_publishing_first = false
	_first = First.CLOSED
	_edge_proof = null
	_edge_verify = Callable()
	_edge_offer = null
	_edge_id = []
	super.revoke()
