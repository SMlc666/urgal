extends RefCounted

## Unwired in-process seed transfer. Wrap the sole legacy post-draw entry
## before it is ever connected; this object cannot seize an active worker.
## Does not load a scene, generate input, publish remote results or advance A01.
const Writer := preload("res://tools/sr_runtime_observer/sr01_port_batch_projection_writer.gd")
const Plan := preload("res://tools/sr_runtime_observer/sr01_ordinary_wait_batch.gd")
enum Phase { UNUSED, LEGACY, FENCED, ADOPTING, SEED, REVOKED }

var _phase := Phase.UNUSED
var _signal: Signal
var _legacy: Callable
var _thread := -1
var _in_legacy := false
var _old_skipped := 0
var _window: Window
var _player: KogadoHyMainPlayer
var _vm: SR01ScriptVM
var _dir: DirAccess
var _path := ""
var _nonce := ""
var _legacy_sequence := 0
var _owner_proof: Callable
var _writer: RefCounted
var _seed := "actor wait %d" % Plan.A01_SEED_WAIT


func bind_legacy(draw_signal: Signal, callback: Callable) -> bool:
	if _phase != Phase.UNUSED or draw_signal.is_null() or not callback.is_valid() \
			or OS.get_thread_caller_id() != OS.get_main_thread_id() or draw_signal.is_connected(callback):
		return false
	_thread = OS.get_thread_caller_id()
	_signal = draw_signal
	_legacy = callback
	_phase = Phase.LEGACY
	if _signal.connect(legacy_delivery) != OK:
		_drop()
		return false
	return true


func legacy_delivery() -> void:
	# The supported rendering callback is on the main thread. A queued
	# bound callable may still execute after disconnect; the first gate
	# is its authority, not successful disconnection alone.
	if OS.get_thread_caller_id() != _thread:
		return
	if _phase != Phase.LEGACY or _in_legacy:
		_old_skipped += 1
		return
	_in_legacy = true
	_legacy.call()
	_in_legacy = false


func legacy_skips() -> int:
	return _old_skipped


func fence() -> bool:
	if OS.get_thread_caller_id() != _thread or _phase != Phase.LEGACY:
		return false
	# Fence new entries before touching the signal connection.
	_phase = Phase.FENCED
	var attached := _signal.is_connected(legacy_delivery)
	if attached:
		_signal.disconnect(legacy_delivery)
	if not attached or _in_legacy or _signal.is_connected(legacy_delivery) or _signal.is_connected(_legacy):
		_drop()
		return false
	return true


func _exclusive(player: KogadoHyMainPlayer,window: Window,dir: DirAccess,waits: PackedInt32Array) -> bool:
	return OS.get_thread_caller_id() == _thread and _phase in [Phase.ADOPTING,Phase.SEED] \
		and not _in_legacy and not _signal.is_connected(legacy_delivery) and not _signal.is_connected(_legacy) \
		and player == _player and player.is_inside_tree() and player.engine.vm == _vm and _vm.pc == Plan.A01_SEED_WAIT \
		and window == _window and player.get_window() == window and dir == _dir \
		and dir.get_current_dir().path_join("letter-state") == _path \
		and _owner_proof.is_valid() and _owner_proof.call(player,window,dir,waits.duplicate()) == true


func adopt(player: KogadoHyMainPlayer,window: Window,dir: DirAccess,nonce: String,
		legacy_sequence: int,owned_after_close: Callable) -> bool:
	## owned_after_close must independently bind the specific role, accepted
	## PassiveClose, exact producer and process/window earlier in the route.
	if _phase != Phase.FENCED or OS.get_thread_caller_id() != _thread:
		return false
	_phase = Phase.ADOPTING
	if not is_instance_valid(player) or not is_instance_valid(window) or dir == null \
			or not player.is_inside_tree() or player.get_window() != window \
			or player.engine.vm == null or player.engine.vm.pc != Plan.A01_SEED_WAIT:
		_drop()
		return false
	_player = player
	_window = window
	_vm = player.engine.vm
	_dir = dir
	_path = dir.get_current_dir().path_join("letter-state")
	_nonce = nonce
	_legacy_sequence = legacy_sequence
	_owner_proof = owned_after_close
	_writer = Writer.new()
	if not _writer.adopt(player,window,dir,nonce,legacy_sequence,_exclusive):
		_drop()
		return false
	_phase = Phase.SEED
	return true


func observe_seed() -> int:
	## Zero is not qualified (including unchanged/old packet). On success
	## the private generation is a cross-check, not proof of visibility.
	if _phase != Phase.SEED or OS.get_thread_caller_id() != _thread:
		return 0
	if not _exclusive(_player,_window,_dir,_writer._waits) or _writer.observe(_player,_window) != _seed:
		revoke()
		return 0
	var fresh: int = _writer._sequence
	if fresh <= _legacy_sequence:
		return 0
	if _writer._read_current() != "%s %d %s" % [_nonce,fresh,_seed] or _vm.pc != Plan.A01_SEED_WAIT:
		revoke()
		return 0
	return fresh


func revoke() -> void:
	if OS.get_thread_caller_id() != _thread:
		return
	if _phase == Phase.LEGACY:
		fence()
	if _phase in [Phase.ADOPTING,Phase.SEED] and _writer != null:
		_writer.close()
	_drop()


func _drop() -> void:
	_phase = Phase.REVOKED
	if not _signal.is_null() and _signal.is_connected(legacy_delivery):
		_signal.disconnect(legacy_delivery)
	_signal = Signal()
	_legacy = Callable()
	_owner_proof = Callable()
	_writer = null
	_player = null
	_window = null
	_vm = null
	_dir = null
