extends "res://tests/kogado_hy/test_hy_opening_story_prefix_live.gd"

## Authored software Handoff rehearsal only. Uses the real legacy _observe
## and _write on this same SceneTree before stopping that callback path.
## No RenderingServer hookup, X input, protected workflow or new route.
enum Phase { LEGACY, DRAINED, TRANSFERRING, BATCH, REVOKED }
const PRIVATE_DIR := 448 # 0700
const PRIVATE_FILE := 384 # 0600
var _phase := Phase.LEGACY
var _legacy_busy := false
var _legacy_writes := 0
var _blocked_old := 0
var _scope: DirAccess
var _receiver: KogadoHyMainPlayer
var _receiver_vm: SR01ScriptVM
var _receiver_window: Window
var _path := ""
var _nonce := ""
var _prior := 0
var _token := ""
var _seed_raw := ""
var _waits := PackedInt32Array()
var _plan_writer: RefCounted
var _negative := ""


func _initialize() -> void:
	_negative = OS.get_environment("URGAL_TEST_A01_HANDOFF_NEGATIVE")
	if OS.get_cmdline_user_args() != PackedStringArray(["--actor-batch-writer"]) \
			or _negative not in ["","changed_generation","lost_receiver"]:
		quit(2)
		return
	_scope = DirAccess.create_temp("urgal-test-a01-handoff")
	if _scope == null or FileAccess.set_unix_permissions(_scope.get_current_dir(),PRIVATE_DIR) != OK:
		quit(2)
		return
	_path = _scope.get_current_dir().path_join("letter-state")
	output = _path
	test_legacy_write_file = true # Explicit authored-test hook only.
	super._initialize()


func _write(value: String) -> void:
	if _phase != Phase.LEGACY or _legacy_busy:
		_blocked_old += 1
		return
	_legacy_busy = true
	var old_generation := sequence
	super._write(value) # The test hook delegates to the real old implementation.
	if sequence > old_generation:
		_legacy_writes += 1
	_legacy_busy = false


func _drain(vm: SR01ScriptVM, decoded: Dictionary) -> bool:
	# This local path invokes only synchronous _observe callbacks. The
	# phase flip prevents new entries; _legacy_busy checks the callback
	# has returned. A real host may not substitute these two checks for a
	# drain of queued RenderingServer callbacks and producer ownership.
	if _phase != Phase.LEGACY or _legacy_busy or _legacy_writes < 2 or p.engine.vm != vm \
			or not p.is_inside_tree() or p.get_window() != root or output != _path \
			or vm.pc != decoded.plan.seed_wait_pc or not _batch_wait(vm,vm.pc,vm.calendar_remainder_ms) \
			or not _batch_optics(p.framebuffer.surface.image,p.framebuffer.surface.image):
		return false
	_token = "actor wait %d" % vm.pc
	if received_projection != _token or last != _token or sequence < 2 \
			or FileAccess.get_unix_permissions(_path) != PRIVATE_FILE:
		# The old implementation relies on the caller's private umask.
		# Do not chmod after observing to make an invalid publication pass.
		return false
	_receiver = p
	_receiver_vm = vm
	_receiver_window = root
	_nonce = clear_pair_nonce
	_prior = sequence
	_seed_raw = FileAccess.get_file_as_string(_path)
	if _seed_raw != "%s %d %s" % [_nonce,_prior,_token]:
		return false
	_waits = PackedInt32Array([decoded.plan.seed_wait_pc])
	for edge in decoded.plan.edges:
		_waits.append(edge.next_wait_pc)
	_phase = Phase.DRAINED
	return true


func _exclusive(client: KogadoHyMainPlayer, view: Window, scope: DirAccess, waits: PackedInt32Array,
		writer: RefCounted) -> bool:
	return _phase in [Phase.TRANSFERRING,Phase.BATCH] and not _legacy_busy \
		and is_instance_valid(writer) and writer == _plan_writer \
		and client == _receiver and client == p and client.is_inside_tree() and client.engine.vm == _receiver_vm \
		and view == _receiver_window and view == root and client.get_window() == view \
		and scope == _scope and scope.get_current_dir().path_join("letter-state") == _path \
		and output == _path and clear_pair_nonce == _nonce and sequence == _prior and waits == _waits


func _claim(view: Window) -> Dictionary:
	if _phase != Phase.DRAINED:
		return {}
	# Transfer is one-use even on refusal. No legacy rollback and no
	# fresh nonce/sequence or another attempt in the same receiver.
	_phase = Phase.TRANSFERRING
	var writer := BatchWriter.new()
	_plan_writer = writer
	if not writer.adopt(p,view,_scope,_nonce,_prior,_exclusive.bind(writer)):
		_phase = Phase.REVOKED
		_plan_writer = null
		return {}
	_phase = Phase.BATCH
	return {"writer":writer,"scope":_scope,"path":_path,"nonce":_nonce,"seq":_prior,"token":_token}


func _batch_writer_case(vm: SR01ScriptVM, decoded: Dictionary) -> Dictionary:
	if not _drain(vm,decoded):
		return {}
	# A new invocation of the old callback after drain must not overwrite
	# the old seed or advance its generation; this attempt has no input.
	_write("other")
	if _blocked_old != 1 or sequence != _prior or FileAccess.get_file_as_string(_path) != _seed_raw:
		return {}
	var witness := _claim(root)
	if witness.is_empty() or not _claim(root).is_empty() or _writer_packet(witness) != _token:
		return {}
	# Once the successor owns the stream, another legacy callback can
	# neither write nor revive after the newer producer has published.
	var snapshot := FileAccess.get_file_as_string(_path)
	_write("other")
	if _blocked_old != 2 or FileAccess.get_file_as_string(_path) != snapshot:
		return {}
	return witness


func _check_actor_batch(vm: SR01ScriptVM, decoded: Dictionary, test_writer := false) -> bool:
	if not test_writer:
		return false
	# Model an already-entered old callback without invoking either
	# producer. Drain may not admit this outstanding work.
	var before := FileAccess.get_file_as_string(_path)
	_legacy_busy = true
	var busy_refused := not _drain(vm,decoded)
	_legacy_busy = false
	if not busy_refused or _phase != Phase.LEGACY or FileAccess.get_file_as_string(_path) != before:
		return _batch_fail("handoff_busy_admission",0)
	if _negative.is_empty():
		return super._check_actor_batch(vm,decoded,test_writer)
	if not _drain(vm,decoded):
		return _batch_fail("handoff_negative_seed",0)
	var view := root
	var expect := _seed_raw
	if _negative == "changed_generation":
		# Intentional private fixture interference after drain; the original
		# generation's one-use authority must not be transferable now.
		expect = "%s %d %s" % [_nonce,_prior+1,_token]
		var file := FileAccess.open(_path,FileAccess.WRITE)
		if file == null or not file.store_string(expect):
			return _batch_fail("handoff_negative_file",0)
		file.close()
	else:
		view = Window.new()
	var refused := _claim(view).is_empty()
	if view != root:
		view.free()
	_write("other")
	if not refused or _phase != Phase.REVOKED or not _claim(root).is_empty() \
			or _blocked_old != 1 or sequence != _prior or FileAccess.get_file_as_string(_path) != expect \
			or vm.pc != int(_waits[0]) or not vm.waiting_click:
		return _batch_fail("handoff_negative_admission",0)
	print("PORT_ACTOR_BATCH_HANDOFF=EXPECTED_REFUSAL case=",_negative," new_route_input=false original=NOT_RUN")
	return true


func _writer_terminal(witness: Dictionary,vm: SR01ScriptVM,end: int) -> bool:
	# Parent test already checks the unchanged terminal controller and
	# deliberately revokes on out-of-scope cursor without an input/tick.
	if not super._writer_terminal(witness,vm,end):
		return false
	_phase = Phase.REVOKED
	_plan_writer = null
	var final := FileAccess.get_file_as_string(_path)
	_write("other")
	if _blocked_old != 3 or sequence != _prior or not _claim(root).is_empty() \
			or FileAccess.get_file_as_string(_path) != final or vm.pc != end:
		return false
	print("PORT_ACTOR_BATCH_HANDOFF=PASS legacy_drain=PASS same_stream=PASS transfer_once=true terminal_input=false host=NOT_RUN original=NOT_RUN")
	return true
