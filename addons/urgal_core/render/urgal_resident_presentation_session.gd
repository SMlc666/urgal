class_name UrgalResidentPresentationSession
extends RefCounted

const _Packet := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const _Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")

## Scene-owned presentation session for an independently compiled ordinary
## render plan. The worker borrows the main graph; only immutable source
## data and opaque texture RIDs/epochs cross the rendering thread.
## Two ping-pong targets ensure the displayed image stays untouched until
## the next frame actually renders and its scene binding is accepted.

class RenderOwner:
	extends RefCounted
	var _factory: Callable
	var _source: RefCounted
	var _epoch: RefCounted
	var _renderer: Object
	var _displayed := RID()
	var _displayed_size := Vector2i.ZERO
	var _displayed_generation:=0
	var _last_work_id:=0
	var _spare := RID()
	var _spare_size := Vector2i.ZERO
	var _staged := RID()
	var _staged_size := Vector2i.ZERO
	var _staged_generation := 0
	var _staged_needs_commit := false
	var _staged_committed := false
	var _staged_finalized := false
	var _last_generation := 0
	var _capture_generation := 0
	var _closed := false
	var _mutex := Mutex.new()
	var _mailbox: Dictionary = {}

	func _init(factory: Callable, source: RefCounted, epoch: RefCounted) -> void:
		_factory = factory
		_source = source
		_epoch = epoch

	func _send(kind: String, receipt: Dictionary) -> void:
		receipt.epoch = _epoch
		_mutex.lock()
		_mailbox[kind] = receipt
		_mutex.unlock()

	func take(kind: String) -> Dictionary:
		_mutex.lock()
		var receipt: Dictionary = _mailbox.get(kind, {})
		_mailbox.erase(kind)
		_mutex.unlock()
		return receipt

	func _owns(epoch: RefCounted) -> bool:
		return RenderingServer.is_on_render_thread() and _epoch == epoch and not _closed

	func _ensure_renderer() -> Dictionary:
		if _renderer != null: return {"ok": true}
		if not _factory.is_valid(): return {"ok": false, "error": "Resident renderer factory is unavailable"}
		var candidate: Variant = _factory.call()
		if not candidate is Object: return {"ok": false, "error": "Resident renderer factory returned no renderer"}
		for method: String in ["initialize_resident_on_render_thread", "bind_native_texture_stream",
				"allocate_resident_target", "release_resident_target", "apply_native_texture_packet",
				"execute_resident_draw_plan", "capture_resident_async", "dispose_rd"]:
			if not candidate.has_method(method): return {"ok": false, "error": "Resident renderer lacks " + method}
		var result: Dictionary = candidate.initialize_resident_on_render_thread()
		if not result.ok or not candidate.bind_native_texture_stream(_source):
			candidate.dispose_rd()
			return result if not result.ok else {"ok": false, "error": "Resident renderer refused texture source"}
		_renderer = candidate
		return {"ok": true}

	func _render_failure(generation: int, error: String, fatal := false) -> void:
		_send("render", {"ok": false, "generation": generation, "error": error, "fatal": fatal})

	func _captured(generation: int, bytes: PackedByteArray) -> void:
		if _closed or _capture_generation != generation: return
		_capture_generation = 0
		_send("capture", {"ok": true, "generation": generation, "bytes": bytes})

	func submit(epoch: RefCounted, generation: int, size: Vector2i, plan: Dictionary,
			packet: _Packet, capture: bool) -> void:
		if not _owns(epoch) or _staged.is_valid() or generation <= _last_generation \
				or packet == null or not packet.belongs_to(_source) or packet.native_frame_index() != generation:
			_render_failure(generation, "Resident worker refused stale, foreign or overlapping submission", true)
			return
		_last_generation = generation
		var init := _ensure_renderer()
		if not init.ok: _render_failure(generation, init.get("error", "Resident renderer unavailable")); return
		# Scene detached any incompatible spare wrapper before enqueueing this.
		if _spare.is_valid() and _spare_size != size:
			if not _renderer.release_resident_target(_spare):
				_render_failure(generation, "Resident worker could not retire incompatible spare target", true); return
			_spare = RID()
		if not _spare.is_valid():
			_spare = _renderer.allocate_resident_target(size)
			if not _spare.is_valid(): _render_failure(generation, "Resident worker could not allocate target"); return
			_spare_size = size
		var transfer: Dictionary = _renderer.apply_native_texture_packet(packet)
		if not transfer.ok: _render_failure(generation, transfer.get("error", "Resident texture binding failed")); return
		var result: Dictionary = _renderer.execute_resident_draw_plan(plan, _spare, generation)
		if not result.ok:
			_render_failure(generation, result.get("error", "Resident render failed")); return
		if result.get("texture_rid") != _spare or result.get("generation") != generation \
				or result.get("width") != size.x or result.get("height") != size.y:
			_render_failure(generation, "Resident renderer returned an unrelated submission receipt", true); return
		var needs_commit: Variant = result.get("needs_scene_commit",false)
		if not needs_commit is bool or (needs_commit and not _renderer.has_method("finalize_resident_frame")):
			_render_failure(generation, "Resident renderer returned an invalid scene transaction", true); return
		_staged = _spare
		_staged_size = size
		_staged_generation = generation
		_staged_needs_commit = needs_commit
		_staged_committed = false
		_staged_finalized = false
		_spare = RID()
		var queued := false
		if capture and _capture_generation == 0:
			_capture_generation = generation
			queued = _renderer.capture_resident_async(_staged, generation, _captured)
			if not queued: _capture_generation = 0
		var rendered := {"ok": true, "generation": generation, "size": size,
			"rid": _staged, "capture_queued": queued, "needs_scene_commit": _staged_needs_commit}
		# Optional actual renderer counters, never inferred from a receipt.
		# Copy only a bounded scalar snapshot, not worker/device objects.
		var observed: Variant = result.get("batch_stats")
		if observed is Dictionary and observed.size() <= 32:
			var stats := {}
			for key in observed:
				var count: Variant = observed[key]
				if key is String and ((count is int and count >= 0) or count is bool):
					stats[key] = count
			if stats.size() == observed.size():
				stats.make_read_only()
				rendered.submission_stats = stats
		_send("render", rendered)

	# Texture2DRD's valid-RID setter queues its own render-thread work. This
	# FIFO marker, immediately queued by the scene *after* the setter, proves
	# it executed before the scene attempts to bind/check the actual size.
	func binding_barrier(epoch: RefCounted, generation: int, rid: RID) -> void:
		_send("binding", {"ok": _owns(epoch) and rid == _staged and generation == _staged_generation,
			"generation": generation, "rid": rid})

	# Shutdown has its own exact marker; it cannot accidentally consume a
	# stale/malformed normal binding receipt and forget the queued setter.
	func close_binding_barrier(epoch: RefCounted, generation: int, rid: RID, attempt: int) -> void:
		_send("close_binding", {"ok": _owns(epoch), "generation": generation, "rid": rid, "attempt": attempt})

	# Stateful renderers deliberately retain provisional versions until the
	# scene has actually accepted its new Texture2DRD binding. Keep the old
	# target and wrapper owned until this exact commit receipt returns. This
	# completes a CPU ownership transaction, not a GPU fence or readback.
	func commit_scene(epoch: RefCounted, generation: int, rid: RID, previous: RID) -> void:
		var receipt := {"ok": false,"generation":generation,"rid":rid,"error":"Resident scene commit lost its owned receipt"}
		if not _owns(epoch) or rid != _staged or generation != _staged_generation or previous != _displayed 				or not _staged_needs_commit or _staged_finalized:
			_send("scene_commit",receipt); return
		var result: Variant = _renderer.finalize_resident_frame(rid,generation,true)
		_staged_finalized = result is Dictionary and result.get("finalized") is bool and result.finalized
		if not _staged_finalized or not result.get("ok") is bool or not result.ok:
			receipt.error = "Resident renderer refused accepted history transaction"
			_send("scene_commit",receipt); return
		_staged_committed = true
		var stats := {}
		# The callback may provide bounded observed scalar transaction facts.
		# Never carry renderer objects, versions' image RIDs or pixels across.
		for key: Variant in result:
			if key is String and key not in ["ok","finalized"] and result[key] is int and result[key] >= 0:
				stats[key] = result[key]
		if stats.size() > 16 or stats.size()+2 != result.size():
			receipt.error = "Resident history commit returned unrelated data"
			_send("scene_commit",receipt); return
		stats.make_read_only()
		receipt.ok = true
		receipt.erase("error")
		receipt.stats = stats
		_send("scene_commit",receipt)


	func acknowledge(epoch: RefCounted, generation: int, rid: RID, previous: RID) -> void:
		if not _owns(epoch) or rid != _staged or generation != _staged_generation or previous != _displayed 				or (_staged_needs_commit and (not _staged_finalized or not _staged_committed)):
			_send("control_error", {"ok": false, "error": "Resident target acknowledgment lost its owned receipt"}); return
		if _displayed.is_valid():
			if _displayed_size == _staged_size:
				_spare = _displayed
				_spare_size = _displayed_size
			elif not _renderer.release_resident_target(_displayed):
				_send("control_error", {"ok": false, "error": "Resident worker could not retire detached resize target"}); return
		_displayed = _staged
		_displayed_size = _staged_size
		_displayed_generation=_staged_generation
		_staged = RID()
		_staged_generation = 0
		_staged_needs_commit = false
		_staged_committed = false
		_staged_finalized = false

	func discard(epoch: RefCounted, generation: int, rid: RID) -> void:
		if not _owns(epoch) or rid != _staged or generation != _staged_generation or _staged_committed:
			_send("control_error", {"ok": false, "error": "Resident worker refused unowned/committed discard"}); return
		if _staged_needs_commit and not _staged_finalized:
			var discarded: Variant = _renderer.finalize_resident_frame(rid,generation,false)
			_staged_finalized = discarded is Dictionary and discarded.get("finalized") is bool and discarded.finalized
			if not _staged_finalized or not discarded.get("ok") is bool or not discarded.ok:
				_send("control_error", {"ok":false,"error":"Resident scene refusal could not discard provisional history"}); return
		if _capture_generation == generation: _capture_generation = 0
		var capture := take("capture")
		if not capture.is_empty() and capture.generation != generation:
			_send("capture", capture)
		if not _renderer.release_resident_target(_staged):
			_send("control_error", {"ok": false, "error": "Resident worker could not retire staged target"}); return
		_staged = RID()
		_staged_generation = 0
		_staged_needs_commit = false
		_staged_committed = false
		_staged_finalized = false

	## Synchronous explicitly requested script bitmap, not ordinary frame
	## acceptance. Native core is suspended inside its issuing opcode.
	func bitmap_work(epoch:RefCounted,request_id:int,generation:int,size:Vector2i,plan:Dictionary,packet:_Packet,retained:bool)->void:
		var receipt:Dictionary={"ok":false,"request_id":request_id,"generation":generation}
		if not _owns(epoch) or _staged.is_valid() or request_id<=_last_work_id or generation<=_last_generation:
			_send("bitmap_work",receipt);return
		_last_work_id=request_id
		var init:=_ensure_renderer()
		if not init.ok:
			_send("bitmap_work",receipt);return
		var pixels:=PackedByteArray()
		if retained:
			if _displayed.is_valid() and size==_displayed_size and _renderer.has_method("read_retained_bitmap_work"):
				pixels=_renderer.read_retained_bitmap_work(_displayed,_displayed_generation,size)
		else:
			if packet==null or not packet.belongs_to(_source) or packet.native_frame_index()!=generation \
					or not _renderer.has_method("execute_bitmap_work"):
				_send("bitmap_work",receipt);return
			# The old spare wrapper was detached on its scene owner. The
			# explicit offscreen target is never assigned to the display.
			if _spare.is_valid():
				if not _renderer.release_resident_target(_spare):
					_send("bitmap_work",receipt);return
				_spare=RID();_spare_size=Vector2i.ZERO
			var target:RID=_renderer.allocate_resident_target(size)
			if target.is_valid():
				var transfer:Dictionary=_renderer.apply_native_texture_packet(packet)
				if transfer.ok:pixels=_renderer.execute_bitmap_work(plan,target,generation,size)
				if not _renderer.release_resident_target(target):pixels=PackedByteArray()
		if pixels.size()==size.x*size.y*4:
			receipt["ok"]=true;receipt["bytes"]=pixels
		_send("bitmap_work",receipt)


	func dispose(epoch: RefCounted) -> void:
		if not _owns(epoch):
			_send("disposed", {"ok": false, "error": "Resident worker disposal lost owner"}); return
		_closed = true
		_capture_generation = 0
		var ok := true
		var discarded_versions := 0
		if _renderer != null:
			if _staged.is_valid() and _staged_needs_commit and not _staged_finalized:
				var discarded: Variant = _renderer.finalize_resident_frame(_staged,_staged_generation,false)
				ok = discarded is Dictionary and discarded.get("finalized") is bool and discarded.finalized 					and discarded.get("ok") is bool and discarded.ok
				if ok and discarded.get("discarded_versions") is int:
					discarded_versions = discarded.discarded_versions
			for rid in [_displayed, _spare, _staged]:
				if rid.is_valid(): ok = _renderer.release_resident_target(rid) and ok
			_renderer.dispose_rd()
			_renderer = null
		_displayed = RID()
		_spare = RID()
		_staged = RID()
		_mutex.lock()
		_mailbox.clear()
		_mutex.unlock()
		_send("disposed", {"ok": ok,"discarded_versions":discarded_versions})


var _owner_thread := OS.get_thread_caller_id()
var _source: RefCounted
var _epoch := RefCounted.new()
var _display: _Framebuffer
# The parent can retire this session after its display has already exited
# the tree. Remember the actual scene owner weakly while it is attached.
var _scene_owner: WeakRef
var _worker: RenderOwner
var _wrappers: Dictionary = {} # RID -> Texture2DRD; scene thread only
var _sizes: Dictionary = {}
var _displayed := RID()
var _last_generation := 0
var _pending: Dictionary = {}
var _binding: Dictionary = {}
var _scene_commit: Dictionary = {}
var _capture_generation := 0
var _capture_size := Vector2i.ZERO
var _capture_displayed := false
var _broken := false
var _closing := false
var _close_queued := false
var _close_barrier_attempt := 0
var _close_failed := false
var _closed := false
# Optional engine-qualified immutable last physical frame. Retaining it is
# separate from a new GPU receipt, and bounded to a single accepted packet.
var _retain_stateless := false
var _accepted_signature := ""
var _accepted_packet: _Packet
var _accepted_physical_generation := 0


func _init(display: _Framebuffer, renderer_factory: Callable, source: RefCounted, retain_stateless := false) -> void:
	_display = display
	if is_instance_valid(display) and display.is_inside_tree():
		_scene_owner = weakref(display.get_tree())
	_source = source
	_retain_stateless = retain_stateless
	_worker = RenderOwner.new(renderer_factory, source, _epoch)


func retirement_tree() -> SceneTree:
	if not _on_scene() or _scene_owner==null: return null
	return _scene_owner.get_ref() as SceneTree


func _on_scene() -> bool: return OS.get_thread_caller_id() == _owner_thread
func is_pending() -> bool: return not _pending.is_empty()
func displayed_rid() -> RID: return _displayed


# Transfer the freshly normalized JSON plan's structure without a deep pixel
# or geometry copy. Validate the whole shape before freezing any container;
# caller explicitly relinquishes mutation and can read the same frozen plan
# on local fallback. Foreign objects/packed arrays are not a JSON plan.
static func _json_tree(value: Variant, freeze: bool, depth := 0) -> bool:
	if depth > 64: return false
	if value is Dictionary:
		for key: Variant in value:
			if not key is String or not _json_tree(value[key], freeze, depth + 1): return false
		if freeze: value.make_read_only()
	elif value is Array:
		for item: Variant in value:
			if not _json_tree(item, freeze, depth + 1): return false
		if freeze: value.make_read_only()
	elif value is float:
		if not is_finite(value): return false
	elif not (value == null or value is String or value is bool or value is int):
		return false
	return true


func _detach(rid: RID) -> void:
	if not _wrappers.has(rid): return
	var wrapper: Texture2DRD = _wrappers[rid]
	if is_instance_valid(_display) and _display.texture == wrapper: _display.texture = null
	wrapper.texture_rd_rid = RID()
	_wrappers.erase(rid)
	_sizes.erase(rid)


func _clear_retention() -> void:
	_accepted_signature = ""
	_accepted_packet = null
	_accepted_physical_generation = 0


func _record_retention(rendered: Dictionary) -> void:
	if not _retain_stateless or _pending.retention_signature.is_empty() \
			or not rendered.get("needs_scene_commit") is bool or rendered.needs_scene_commit: return
	var stats: Variant = rendered.get("submission_stats")
	if not stats is Dictionary or not stats.get("direct_image_presentations") is int \
			or stats.direct_image_presentations != 1 or not stats.get("upstream_reference_fallback") is bool \
			or stats.upstream_reference_fallback: return
	for field in ["history_candidate_versions","history_reused_versions","history_retiring_versions","history_prior_versions",
			"copies","image_copies","buffer_resolves","readbacks","submits","syncs"]:
		if not stats.get(field) is int or stats[field] != 0: return
	_accepted_signature = _pending.retention_signature
	_accepted_packet = _pending.packet
	_accepted_physical_generation = _pending.generation


## Keep the exact already accepted image only. Engine supplies a strict
## exact source-specific stateless plan signature after qualifying its actual VM
## state. No new draw, texture bind, renderer call, acknowledgment or capture.
## A refused optimization simply takes the ordinary complete render path.
func matches_retained_signature(generation: int, signature: String) -> bool:
	return _on_scene() and _retain_stateless and not _closed and not _closing and not _broken and not is_pending() \
		and _capture_generation==0 and _accepted_packet!=null and _accepted_physical_generation>0 \
		and generation>_last_generation and not signature.is_empty() and signature==_accepted_signature


func retain_unchanged(logical_size: Vector2i, packet: _Packet, generation: int, signature: String) -> Dictionary:
	if not matches_retained_signature(generation,signature) or not is_instance_valid(_display) or not _displayed.is_valid() \
			or packet == null or packet.native_frame_index() != generation \
			or not packet.shares_exact_owned_payloads(_accepted_packet,_source):
		return {}
	var size: Variant = _sizes.get(_displayed)
	var wrapper: Texture2DRD = _wrappers.get(_displayed)
	if not size is Vector2i or logical_size != size \
			or wrapper == null or wrapper.texture_rd_rid != _displayed \
			or _display.texture != wrapper or _display.surface != null or _display.logical_size != size:
		return {}
	_last_generation = generation # logical only; render owner remains at physical generation
	return {"retained":true,"native_generation":generation,"physical_generation":_accepted_physical_generation,"size":size}


## Explicit synchronous game bitmap operation. RenderingServer force_sync
## drains the owner callback; the callback itself only reads the requested
## bitmap. Never re-enter the native core or submit a CPU scene.
func execute_bitmap_work(request_id:int,generation:int,size:Vector2i,plan:Dictionary,packet:_Packet,retained:bool)->PackedByteArray:
	if not _on_scene() or _closed or _closing or _broken or is_pending() or not is_instance_valid(_display) \
			or request_id<=0 or generation<=_last_generation or size.x<=0 or size.y<=0:return PackedByteArray()
	if retained:
		if packet!=null or not plan.is_empty():return PackedByteArray()
	else:
		if packet==null or not packet.belongs_to(_source) or packet.native_frame_index()!=generation or not _json_tree(plan,false):
			return PackedByteArray()
		_json_tree(plan,true)
		for rid:RID in _wrappers.keys():
			if rid!=_displayed:_detach(rid)
		_clear_retention()
	if RenderingServer.is_on_render_thread():
		_worker.bitmap_work(_epoch,request_id,generation,size,plan,packet,retained)
	else:
		RenderingServer.call_on_render_thread(_worker.bitmap_work.bind(_epoch,request_id,generation,size,plan,packet,retained))
		RenderingServer.force_sync()
	var receipt:=_worker.take("bitmap_work")
	if not receipt.get("ok",false) or receipt.get("epoch")!=_epoch or receipt.get("request_id")!=request_id \
			or receipt.get("generation")!=generation or not receipt.get("bytes") is PackedByteArray:
		return PackedByteArray()
	return receipt.bytes


func submit_owned(plan: Dictionary, packet: _Packet, generation: int, capture := false, retention_signature := "") -> bool:
	if not _on_scene() or _closed or _closing or _broken or not is_instance_valid(_display) or is_pending() \
			or generation <= _last_generation or packet == null or not packet.belongs_to(_source) \
			or packet.native_frame_index() != generation or not _json_tree(plan, false):
		return false
	var logical: Variant = plan.get("logical_size")
	if not logical is Array or logical.size() != 2 or not logical[0] is int or not logical[1] is int \
			or logical[0] < 1 or logical[1] < 1 or logical[0] > 8192 or logical[1] > 8192:
		return false
	var size := Vector2i(logical[0], logical[1])
	_json_tree(plan, true)
	# Incompatible and no longer displayed wrapper must detach before worker
	# may retire its spare target. The old displayed wrapper remains attached.
	for rid: RID in _wrappers.keys():
		if rid != _displayed and _sizes[rid] != size: _detach(rid)
	_clear_retention()
	var requested := capture and _capture_generation == 0
	if requested:
		_capture_generation = generation
		_capture_size = size
		_capture_displayed = false
	_pending = {"generation": generation, "size": size, "plan": plan, "packet": packet,
		"capture_wanted": capture, "capture_requested": requested,
		"retention_signature": retention_signature}
	_last_generation = generation
	RenderingServer.call_on_render_thread(_worker.submit.bind(_epoch, generation, size, plan, packet, requested))
	return true


func _refused(error: String, fatal := false) -> Dictionary:
	_clear_retention()
	if fatal: _broken = true
	var receipt := {"ok": false, "generation": _pending.generation, "error": error, "fatal": fatal,
		"plan": _pending.plan, "packet": _pending.packet, "capture_status": "unavailable"}
	if _capture_generation == _pending.generation:
		_capture_generation = 0
		_capture_displayed = false
	_pending = {}
	_binding = {}
	_scene_commit = {}
	return receipt


func _present(rendered: Dictionary) -> Dictionary:
	var rid: RID = rendered.rid
	var size: Vector2i = rendered.size
	var wrapper: Texture2DRD = _wrappers[rid]
	var before := {}
	var needs_commit: bool = rendered.get("needs_scene_commit",false)
	if needs_commit and is_instance_valid(_display):
		# Borrow prior presentation references, not pixel copies. A failed
		# stateful commit must not lose either an old resident or CPU frame.
		before = {"texture":_display.texture,"surface":_display.surface,"size":_display.logical_size,
			"projection":_display.submitted_input_projection,"pending_projection":_display._pending_projection}
	if not is_instance_valid(_display) or wrapper.texture_rd_rid != rid or Vector2i(wrapper.get_size()) != size 			or not _display.present_resident(wrapper, size):
		_detach(rid)
		RenderingServer.call_on_render_thread(_worker.discard.bind(_epoch, _pending.generation, rid))
		var refused := _refused("Actual Texture2DRD binding could not be accepted on the scene")
		# Preserve the real recorded work receipt as rejection evidence;
		# this is explicitly not an accepted scene or capture.
		if rendered.has("submission_stats"): refused.submission_stats = rendered.submission_stats
		return refused
	if needs_commit:
		_scene_commit = {"rendered":rendered,"before":before,"previous":_displayed}
		_binding = {}
		RenderingServer.call_on_render_thread(_worker.commit_scene.bind(_epoch,_pending.generation,rid,_displayed))
		return {}
	return _complete_present(rendered)


func _restore_before_commit() -> void:
	if not is_instance_valid(_display) or _scene_commit.is_empty(): return
	var rid: RID = _scene_commit.rendered.rid
	if not _wrappers.has(rid) or _display.texture != _wrappers[rid]: return
	var before: Dictionary = _scene_commit.before
	_display.texture = before.texture
	_display.surface = before.surface
	_display.logical_size = before.size
	_display.submitted_input_projection = before.projection
	_display._pending_projection = before.pending_projection


func _complete_present(rendered: Dictionary, commit_stats: Dictionary = {}) -> Dictionary:
	var rid: RID = rendered.rid
	var size: Vector2i = rendered.size
	var previous := _displayed
	_displayed = rid
	if previous.is_valid() and previous != rid and _sizes.get(previous) != size:
		_detach(previous)
	# Physical hand-off follows the accepted scene and stateful commit.
	# The non-displayed same-size wrapper remains for the next spare.
	RenderingServer.call_on_render_thread(_worker.acknowledge.bind(_epoch, _pending.generation, rid, previous))
	var status := "not_requested"
	if _pending.capture_wanted:
		status = "busy" if not _pending.capture_requested else ("pending" if rendered.capture_queued else "unavailable")
	if _pending.capture_requested:
		if rendered.capture_queued: _capture_displayed = true
		else: _capture_generation = 0
	var receipt := {"ok": true, "generation": _pending.generation, "size": size, "rid": rid,
		"capture_status": status, "execution_backend": "rd_vulkan_resident"}
	if rendered.has("submission_stats"): receipt.submission_stats = rendered.submission_stats
	if rendered.get("needs_scene_commit",false): receipt.scene_commit_stats = commit_stats
	_record_retention(rendered)
	_pending = {}
	_binding = {}
	_scene_commit = {}
	return receipt

## Empty means no completed receipt; never advances an owner frame. A failed
## receipt returns the exact same frozen plan and packet for local fallback.
func poll() -> Dictionary:
	if not _on_scene() or _closing or _closed: return {}
	if _broken: return {"ok": false, "fatal": true, "error": "Broken resident session must be closed"}
	var control := _worker.take("control_error")
	if not control.is_empty():
		_broken = true
		# Do not lose a queued Texture2DRD setter marker on a fatal path.
		if not _binding.is_empty(): return {"ok": false, "fatal": true, "error": control.error}
		if not _scene_commit.is_empty(): _restore_before_commit()
		return _refused(control.error, true) if is_pending() else {"ok": false, "fatal": true, "error": control.error}
	if not is_pending(): return {}
	if not _scene_commit.is_empty():
		var committed := _worker.take("scene_commit")
		if committed.is_empty(): return {}
		var rendered: Dictionary = _scene_commit.rendered
		if committed.get("epoch") != _epoch or committed.get("generation") != _pending.generation or committed.get("rid") != rendered.rid 				or not committed.get("ok") is bool or not committed.ok or not committed.get("stats") is Dictionary 				or not is_instance_valid(_display) or not _wrappers.has(rendered.rid) 				or _display.texture != _wrappers[rendered.rid]:
			# An unverified commit is fatal: keep both targets alive until
			# close (worker may already own committed history). Rebind the
			# borrowed previous display if this scene still owns the attempt.
			_restore_before_commit()
			return _refused("Resident scene transaction did not acknowledge the exact binding",true)
		return _complete_present(rendered,committed.stats)
	if not _binding.is_empty():
		var ready := _worker.take("binding")
		if ready.is_empty(): return {}
		if ready.epoch != _epoch or ready.generation != _pending.generation or ready.rid != _binding.rid or not ready.ok:
			_detach(_binding.rid)
			RenderingServer.call_on_render_thread(_worker.discard.bind(_epoch, _pending.generation, _binding.rid))
			return _refused("Resident texture binding barrier lost its owner", true)
		return _present(_binding)
	var rendered := _worker.take("render")
	if rendered.is_empty(): return {}
	if rendered.epoch != _epoch or rendered.generation != _pending.generation:
		return _refused("Resident render receipt lost its owner", true)
	if not rendered.ok: return _refused(rendered.error, rendered.get("fatal", false))
	var rid: RID = rendered.rid
	if not rid.is_valid() or rid == _displayed or rendered.size != _pending.size:
		return _refused("Resident worker returned an unrelated or displayed target", true)
	if _wrappers.has(rid): return _present(rendered)
	var wrapper := Texture2DRD.new()
	wrapper.texture_rd_rid = rid
	_wrappers[rid] = wrapper
	_sizes[rid] = rendered.size
	_binding = rendered
	RenderingServer.call_on_render_thread(_worker.binding_barrier.bind(_epoch, _pending.generation, rid))
	return {}


## Requested capture is independently owned and admitted only for the actual
## accepted scene frame. Empty is still pending; no observation is fabricated
## from a CPU image or an unaccepted/stale resident submission.
func take_capture(generation: int) -> Dictionary:
	if not _on_scene() or _closing or _closed or generation != _capture_generation or not _capture_displayed:
		return {"ok": false, "error": "No accepted resident capture for this generation"}
	var receipt := _worker.take("capture")
	if receipt.is_empty(): return {}
	_capture_generation = 0
	_capture_displayed = false
	if receipt.epoch != _epoch or receipt.generation != generation \
			or receipt.bytes.size() != _capture_size.x * _capture_size.y * 4:
		return {"ok": false, "error": "Resident capture was incomplete or belonged to another generation"}
	return {"ok": true, "generation": generation, "bytes": receipt.bytes}


func _queue_close() -> void:
	_clear_retention()
	for rid: RID in _wrappers.keys(): _detach(rid)
	_displayed = RID()
	_display = null
	_pending = {}
	_binding = {}
	_scene_commit = {}
	_capture_generation = 0
	_capture_displayed = false
	_close_queued = true
	RenderingServer.call_on_render_thread(_worker.dispose.bind(_epoch))


func _request_close_barrier() -> void:
	_close_barrier_attempt += 1
	RenderingServer.call_on_render_thread(_worker.close_binding_barrier.bind(
		_epoch, _pending.generation, _binding.rid, _close_barrier_attempt))


## Scene caller MUST retain the session until poll_close returns a receipt,
## including after any fatal normal receipt. An independent FIFO marker is
## queued after the pending Texture2DRD setter before detach/worker disposal.
func begin_close() -> bool:
	if not _on_scene() or _closing or _closed: return false
	_closing = true
	if _binding.is_empty(): _queue_close()
	else: _request_close_barrier()
	return true


func poll_close() -> Dictionary:
	if not _on_scene() or not _closing or _closed: return {}
	if _close_failed:
		return {"ok": false, "fatal": true, "error": "Unverified close barrier; retain targets rather than free an in-flight wrapper"}
	if not _close_queued:
		var marker := _worker.take("close_binding")
		if marker.is_empty(): return {}
		# The separate FIFO barrier proves the queued setter finished even
		# if its normal presentation receipt was unverified. Retry one lost
		# marker, then fail closed explicitly instead of waiting indefinitely
		# for a marker that was already consumed.
		if marker.epoch != _epoch or marker.generation != _pending.generation or marker.rid != _binding.rid \
				or marker.attempt != _close_barrier_attempt or not marker.ok:
			if _close_barrier_attempt < 2:
				_request_close_barrier()
				return {}
			_close_failed = true
			return {"ok": false, "fatal": true, "error": "Unverified close barrier; retain targets rather than free an in-flight wrapper"}
		_queue_close()
	var receipt := _worker.take("disposed")
	if receipt.is_empty(): return {}
	_closed = true
	return {"ok": receipt.epoch == _epoch and receipt.ok,"discarded_versions":receipt.get("discarded_versions",0)}
