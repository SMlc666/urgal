extends "res://tools/sr_runtime_observer/sr01_port_seed_receiver_transfer.gd"

## Unwired queued handoff of the *parked* writer. It gives transport code
## a one-use receipt, not a gameplay input token or a post-seed VM writer.
## A future hosted caller must independently authenticate the live app
## transport and later open a continuous XRecord+ledger on that same role.
enum Handoff { UNUSED, QUEUED, OFFERED, PARKED, CLOSED }
const QUEUE_MS := 150
signal parked_ready(offer: RefCounted)

var _handoff := Handoff.UNUSED
var _identity: Array
var _outline := PackedInt32Array()
var _receipt: RefCounted
var _verify_receipt: Callable
var _offer: RefCounted
var _expected := 0
var _queued_at := 0
var _checking := false


func _stream_identity() -> Array:
	return [_player,_vm,_window,_dir,_writer,_path,_nonce,_legacy_sequence]


func _lane_live() -> bool:
	return OS.get_thread_caller_id() == _thread and _phase == Phase.SEED \
		and _old_skipped == 1 and not _in_legacy and not _signal.is_null() \
		and _writer != null and is_instance_valid(_player) and is_instance_valid(_window) \
		and _dir != null and _vm != null and _vm.pc == Plan.A01_SEED_WAIT


func _fresh_queued() -> bool:
	var age := Time.get_ticks_msec()-_queued_at
	return age >= 0 and age <= QUEUE_MS


func _matches(generation: int) -> bool:
	# Packet equality is only a transport cross-check. Node, Window, VM,
	# directory, writer and the independently acquired receipt all matter.
	if generation <= _legacy_sequence or not _lane_live() or _stream_identity() != _identity \
			or _writer._waits != _outline or _writer._sequence != generation \
			or _checking or not _verify_receipt.is_valid():
		return false
	var phase := _handoff
	_checking = true
	var trusted: Variant = false
	if _exclusive(_player,_window,_dir,_outline) and _verify_receipt.is_valid():
		trusted = _verify_receipt.call(_receipt,_player,_window,_dir,_expected)
	_checking = false
	if not trusted is bool or not trusted:
		return false
	# A reentrant callback may have invalidated this lease. Do not trust
	# its result across revoke, writer replacement or an intervening write.
	return _handoff == phase and _lane_live() and _stream_identity() == _identity \
		and _writer._waits == _outline and _writer._sequence == generation \
		and _writer._read_current() == "%s %d %s" % [_nonce,generation,_seed]


func queue_parked_batch(generation: int, receipt: RefCounted, verify: Callable) -> bool:
	## Only after the sole old callback fence is complete and a live phase
	## at the seed has already been published. The proof is role-specific;
	## the fixed result from a closed standalone seed run is never a proof.
	if _handoff != Handoff.UNUSED or OS.get_thread_caller_id() != _thread:
		return false
	_handoff = Handoff.QUEUED
	_queued_at = Time.get_ticks_msec()
	_expected = generation
	_receipt = receipt
	_verify_receipt = verify
	if not _lane_live() or receipt == null or not verify.is_valid():
		revoke()
		return false
	_identity = _stream_identity()
	_outline = _writer._waits.duplicate()
	if _outline.size() != Writer.EDGE_COUNT+1 or _outline[0] != Plan.A01_SEED_WAIT \
			or not _matches(generation) or not _fresh_queued():
		revoke()
		return false
	_commit_parked.call_deferred()
	return true


func _commit_parked() -> void:
	if _handoff != Handoff.QUEUED:
		return
	if not _fresh_queued() or not _matches(_expected) or not _fresh_queued():
		revoke()
		parked_ready.emit(null)
		return
	_handoff = Handoff.OFFERED
	_offer = RefCounted.new()
	parked_ready.emit(_offer)


func take_parked(offer: RefCounted) -> Dictionary:
	## Consume once *before* a recorder exists. The resulting scope is
	## still parked; there is no method to enable input or VM continuation.
	if _handoff != Handoff.OFFERED or _checking or OS.get_thread_caller_id() != _thread:
		return {}
	if offer == null or offer != _offer or not _fresh_queued() or not _matches(_expected) or not _fresh_queued():
		revoke()
		return {}
	_handoff = Handoff.PARKED
	return {"offer":_offer,"generation":_expected,"waits":_outline.duplicate()}


func renew_parked(offer: RefCounted) -> int:
	## The original batch writer can heartbeat only the seed. A future
	## workstream must separately prove arming and each input delivery.
	if _handoff != Handoff.PARKED or _checking or OS.get_thread_caller_id() != _thread:
		return 0
	var current: int = _writer._sequence if _writer != null else 0
	if offer != _offer or not _matches(current):
		revoke()
		return 0
	var next := observe_seed()
	if next < current or next > current+1 or not _matches(next):
		revoke()
		return 0
	return next


func revoke() -> void:
	if OS.get_thread_caller_id() != _thread:
		return
	_handoff = Handoff.CLOSED
	_offer = null
	_receipt = null
	_verify_receipt = Callable()
	_identity = []
	_outline = PackedInt32Array()
	super.revoke()
