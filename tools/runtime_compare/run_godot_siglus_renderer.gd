extends SceneTree

const UrgalSiglusGodotRendererScript = preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const SiglusReferenceRenderer = preload("res://tests/siglus/siglus_reference_renderer.gd")
const FramebufferScript := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const TexturePacket := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const TextureCapture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const ResidentSessionContract := preload("res://tests/siglus/resident_presentation_session_contract.gd")
const ResidentTargets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")
const CommandBatch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")

## Godot 4.7 runner for UrgalSiglusGodotRendererScript (supports Vulkan RenderingDevice GPU
## execution via `--backend rd_vulkan` as well as headless `--backend software`).
##
## Consumes `manifest.json`, `textures_manifest.json`, `tex_*.rgba`, and
## `frame_{i}_ir.json` (Schema v1 Draw Plan) produced by `siglus_wgpu_oracle`,
## executes `UrgalSiglusGodotRendererScript.execute_draw_plan(...)` on every frame,
## and writes Godot's rendered `frame_{i}_fb.rgba`, `frame_{i}_ir.json`, and
## `manifest.json` to the target output directory for Stage-1/2/3 comparison
## against upstream wgpu.

# Frame-by-frame production texture lease replay for the authored lifecycle
# controls. The oracle exports only its exact translated lease's content keys.
class NativeLeaseFrame:
	extends RefCounted
	var rows: Array = []
	var directory := ""
	var reads := 0
	var frame_index := -1
	func get_frame_index() -> int: return frame_index
	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(i: int) -> String: return String(rows[i].key)
	func get_render_ir_texture_hash(i: int) -> String: return get_render_ir_texture_key(i).substr(4)
	func get_render_ir_texture_width(i: int) -> int: return int(rows[i].width)
	func get_render_ir_texture_height(i: int) -> int: return int(rows[i].height)
	func get_render_ir_texture_rgba8(i: int) -> PackedByteArray:
		reads += 1
		return FileAccess.get_file_as_bytes(directory.path_join(String(rows[i].file)))


# Only this state touches the actual resident renderer on the render thread.
# The main test consumes typed receipts under a mutex, never shared mutable
# renderer state. Every explicit capture carries its own submitted generation.
class ResidentReplay:
	extends RefCounted
	var _mailbox := {}
	var _mutex := Mutex.new()
	var _renderer: UrgalSiglusGodotRendererScript
	var _target := RID()
	var _wrong_size := RID()
	var _last_generation := 0
	var _tested_failed_frame := false
	var _direct := false
	var _tested_direct_under_role := false

	func _send(key: String, value: Dictionary) -> void:
		_mutex.lock()
		_mailbox[key] = value
		_mutex.unlock()

	func take(key: String) -> Dictionary:
		_mutex.lock()
		var result: Dictionary = _mailbox.get(key, {})
		_mailbox.erase(key)
		_mutex.unlock()
		return result

	func initialize(size: Vector2i, static_rows: Array, source_token: RefCounted, direct := false) -> void:
		_direct = direct
		_renderer = UrgalSiglusGodotRendererScript.new(direct)
		var init := _renderer.initialize_resident_on_render_thread()
		if not init.ok:
			_send("init", init)
			return
		if _renderer._rd_backend._rd != RenderingServer.get_rendering_device():
			_send("init", {"ok": false, "error": "Resident renderer did not borrow the actual main device"})
			return
		for row: Dictionary in static_rows:
			var registered := _renderer.register_texture(row.key, row.width, row.height, row.rgba8)
			if not registered.ok:
				_send("init", registered)
				return
		if source_token != null and not _renderer.bind_native_texture_stream(source_token):
			_send("init", {"ok": false, "error": "Resident renderer could not bind the scene-owned packet stream"})
			return
		_target = _renderer.allocate_resident_target(size)
		_wrong_size = _renderer.allocate_resident_target(size + Vector2i(1, 0))
		if _direct and (_target.is_valid() and not _renderer._rd_backend._resident._targets[_target].direct_storage):
			_send("init", {"ok":false,"error":"Main graph direct storage image capability unavailable"})
			return
		var third := _renderer.allocate_resident_target(size)
		if third.is_valid():
			_renderer.release_resident_target(third)
			_send("init", {"ok": false, "error": "Resident owner admitted unbounded presentation targets"})
			return
		if _direct and (not _target.is_valid() or not _wrong_size.is_valid() or not _direct_owner_controls(size)):
			_send("init",{"ok":false,"error":"Direct resident actual owner/lease negative control failed"})
			return
		_send("init", {"ok": _target.is_valid() and _wrong_size.is_valid(),
			"rid": _target, "device": _renderer.get_rd_device_name()})

	# Actual owned RenderingDevice allocation/lease, with no fake GPU
	# dispatch or reported frame. The following real frame must still work.
	func _direct_owner_controls(size: Vector2i) -> bool:
		var backend := _renderer._rd_backend
		if not backend.enable_typed_targets(false).ok or not backend._strict_direct_graph 				or backend._sprite_pipeline.is_valid() or backend._resident._pipeline.is_valid() 				or not backend._sampled_wipe_direct.is_empty(): return false
		var owner: ResidentTargets = backend._resident
		var batch: CommandBatch = backend._batch
		var foreign := CommandBatch.new(RenderingServer.get_rendering_device(),true)
		if not foreign.begin(true): return false
		var foreign_refused: bool = owner.begin_storage(_target,size,1,foreign) == null
		foreign.finish()
		if not foreign_refused or not backend.begin_frame_batch(true): return false
		var wrong_refused: bool = backend.begin_direct_resident(_wrong_size,size,1) == null
		var loan: RefCounted = backend.begin_direct_resident(_target,size,1)
		var refused := false
		if loan != null:
			refused = backend._image_targets.matches(_target,size) 				and not owner.storage_loan_valid(RefCounted.new(),_target,size,1,batch) 				and not owner.storage_loan_valid(loan,_target,size+Vector2i(1,0),1,batch) 				and not owner.storage_loan_valid(loan,_target,size,2,batch) 				and backend.begin_direct_resident(_target,size,2) == null 				and not backend.release_resident_target(_target) 				and not backend._image_targets.retire(_target) 				and backend._image_targets.seal(_target) == null 				and not backend.finish_direct_resident(RefCounted.new(),_target,size,1,true) 				and backend._image_targets.matches(_target,size) 				and not backend.finish_direct_resident(loan,_target,size,1,true) # no actual producer
		backend.finish_frame_batch()
		if not (wrong_refused and refused and not owner._targets[_target].observable 				and owner._targets[_target].loan == null and owner._targets[_target].generation == 0 				and backend._image_targets.transient_count() == 0 and not batch.has_recorded_image_write(_target) 				and batch.snapshot().direct_image_presentations == 0 and batch.snapshot().dispatches == 0):
			return false
		# A genuinely clear-only ordinary output is a valid direct image
		# producer: no fabricated dispatch or copy may be needed for proof.
		var clear_size := size+Vector2i(1,0)
		if not backend.begin_frame_batch(true): return false
		var clear_loan: RefCounted = backend.begin_direct_resident(_wrong_size,clear_size,1)
		var painted: bool = clear_loan != null and backend.clear_rt_image(_wrong_size,clear_size,Color8(19,37,71,255))
		var committed: bool = clear_loan != null and backend.finish_direct_resident(clear_loan,_wrong_size,clear_size,1,painted)
		backend.finish_frame_batch()
		var stats: Dictionary = batch.snapshot()
		return painted and committed and stats.clears == 1 and stats.dispatches == 0 and stats.direct_image_presentations == 1 			and stats.buffer_resolves == 0 and stats.copies == 0 and stats.submits == 0 and stats.syncs == 0 and stats.readbacks == 0 			and _renderer.capture_resident_async(_wrong_size,1,_clear_only_captured)


	# Executed on the real main graph only after an actual complete WIPE.
	# This separate ownership control must not become any frame's work receipt.
	func _direct_under_role_controls() -> bool:
		var backend: Object = _renderer._rd_backend
		var owner: Object = backend._image_targets
		var program: Dictionary = backend._sampled_wipe_direct
		var ordinary: Dictionary = backend._producer_variant("sprite",backend._GLSL_SPRITE_2D,true,true,false)
		if program.is_empty() or not ordinary.ok or not backend.begin_frame_batch(true): return false
		var extent := Vector2i(2,3)
		var under: RID = owner.create_cleared(extent,Color.RED)
		var dest: RID = owner.create_cleared(extent,Color.BLACK)
		var sealed: RID = owner.create_cleared(extent,Color.GREEN)
		var wrong: RID = owner.create_cleared(Vector2i(1,3),Color.BLUE)
		var lease: RefCounted = owner.seal(sealed)
		var passed: bool = under.is_valid() and dest.is_valid() and sealed.is_valid() and wrong.is_valid() and lease!=null
		if passed:
			# Old generic slot-1 rule refused this exact same-frame source.
			passed = not owner.version_binding_valid(under) 				and backend._slot1_image_source_valid(program.shader,program.pipeline,under,extent,dest) 				and not backend._slot1_image_source_valid(program.shader,program.pipeline,dest,extent,dest) 				and not backend._slot1_image_source_valid(program.shader,program.pipeline,wrong,extent,dest) 				and not backend._slot1_image_source_valid(program.shader,program.pipeline,_target,extent,dest) 				and not backend._slot1_image_source_valid(program.shader,program.pipeline,sealed,extent,dest) 				and not backend._slot1_image_source_valid(ordinary.shader,ordinary.pipeline,under,extent,dest) 				and backend._slot1_image_source_valid(ordinary.shader,ordinary.pipeline,sealed,extent,dest) 				and not backend._slot1_image_source_valid(program.shader,ordinary.pipeline,under,extent,dest) 				and not backend._slot1_image_source_valid(ordinary.shader,program.pipeline,under,extent,dest)
		if under.is_valid():
			passed = owner.retire(under) and passed
			passed = not backend._slot1_image_source_valid(program.shader,program.pipeline,under,extent,dest) and passed
		if dest.is_valid(): passed = owner.retire(dest) and passed
		if wrong.is_valid(): passed = owner.retire(wrong) and passed
		if lease!=null: passed = owner.retire_version(lease) and passed
		elif sealed.is_valid(): passed = owner.retire(sealed) and passed
		backend.finish_frame_batch()
		return passed and owner.transient_count()==0 and owner.version_count()==0


	func _clear_only_captured(generation: int, bytes: PackedByteArray) -> void:
		_send("clear_only",{"ok":true,"generation":generation,"bytes":bytes})

	func _captured(generation: int, bytes: PackedByteArray) -> void:
		_send("capture_%d" % generation, {"ok": true, "bytes": bytes})

	func _captured_retained(generation: int, bytes: PackedByteArray) -> void:
		_send("retained_%d" % generation, {"ok": true, "bytes": bytes})

	func _fail_direct_frame(plan: Dictionary, generation: int, valid_dispatches: int) -> bool:
		var rejected := ResidentSessionContract.direct_late_failure(plan)
		if rejected.is_empty() or not _renderer.resident_direct_plan_supported(rejected): return false
		var failure := _renderer.execute_resident_draw_plan(rejected,_target,generation+1)
		var batch: Dictionary = _renderer._rd_backend.get_batch_stats()
		var record: Dictionary = _renderer._rd_backend._resident._targets[_target]
		# The earlier valid capture was already queued, but a newly requested
		# capture of overwritten/failed spare contents must never impersonate
		# either generation. No direct success receipt or resolve was recorded.
		return not failure.ok and "invalid affine transform" in failure.get("error","") \
			and batch.dispatches >= valid_dispatches and not batch.active and not batch.pending and not batch.deferred \
			and not batch.submits and not batch.syncs and not batch.readbacks and not batch.direct_image_presentations and not batch.buffer_resolves \
			and not record.observable and record.loan == null and record.generation == generation \
			and _renderer._rd_backend._image_targets.transient_count() == 0 \
			and not _renderer.capture_resident_async(_target,generation,_captured_retained) \
			and not _renderer.capture_resident_async(_target,generation+1,_captured_retained)


	func _fail_partial_frame(plan: Dictionary, generation: int, valid_dispatches: int) -> bool:
		# Append a malformed affine command after actual successful ordinary
		# draws. Structure is still valid, but the shared packer rejects it
		# before final resolve. This exercises genuine recorded work cleanup
		# while the previously presented generation remains unchanged.
		var rejected := plan.duplicate(true)
		var commands: Array = rejected.passes[0].commands
		var malformed: Dictionary = {}
		for cmd: Dictionary in commands:
			if cmd.kind == "sprite_2d":
				malformed = cmd.duplicate(true)
				break
		if malformed.is_empty(): return false
		malformed.transform = {"scale": [1.0]}
		commands.append(malformed)
		if not _renderer.resident_plan_supported(rejected): return false
		var failure := _renderer.execute_resident_draw_plan(rejected, _target, generation + 1)
		var batch: Dictionary = _renderer._rd_backend.get_batch_stats()
		if failure.ok or "invalid affine transform" not in failure.get("error", "") 				or batch.dispatches < valid_dispatches - 1 or batch.dispatches < 1 				or batch.active or batch.pending or batch.deferred or batch.submits 				or batch.syncs or batch.readbacks or not _renderer._rd_backend._rt_bytes.is_empty():
			return false
		return _renderer.capture_resident_async(_target, generation, _captured_retained)

	func render_pair(items: Array) -> void:
		for item: Dictionary in items:
			var generation: int = item.generation
			var key := "submit_%d" % generation
			if item.has("packet"):
				var transfer := _renderer.apply_native_texture_packet(item.packet)
				if not transfer.ok:
					_send(key, transfer)
					return
			if _last_generation == 0:
				if _renderer.execute_draw_plan(item.plan).ok 						or _renderer.execute_resident_draw_plan(item.plan, _wrong_size, generation + 1).ok 						or _renderer.capture_resident_async(_target, generation, _captured):
					_send(key, {"ok": false, "error": "Unowned/uncaptured resident target was admitted"})
					return
				if not _renderer.release_resident_target(_wrong_size) 						or _renderer.release_resident_target(_wrong_size):
					_send(key, {"ok": false, "error": "Wrong-size target release failed"})
					return
				_wrong_size = RID()
			var submitted := _renderer.execute_resident_draw_plan(item.plan, _target, generation)
			if not submitted.ok:
				_send(key, submitted)
				return
			var batch: Dictionary = submitted.get("batch_stats", {})
			if submitted.texture_rid != _target or submitted.generation != generation 					or submitted.execution_backend != "rd_vulkan_resident" or submitted.has("rgba8") 					or not _renderer.get_last_frame_capture().is_empty() or batch.is_empty() 					or batch.active or batch.pending != 0 or batch.deferred != 0 					or batch.submits != 0 or batch.syncs != 0 or batch.readbacks != 0 					or (batch.dispatches < 1 and (not _direct or batch.clears < 1)) or not _renderer._rd_backend._rt_bytes.is_empty():
				_send(key, {"ok": false, "error": "Resident submission did not close the real main graph"})
				return
			# Schedule the exact request-time snapshot *before* writing the
			# next generation, without a blocking readback or local device.
			if _direct and (batch.direct_image_presentations != 1 or batch.buffer_resolves != 0 or batch.clears != ResidentSessionContract.direct_scene_clears(item.plan) or batch.copies != batch.image_copies or _renderer._rd_backend._image_targets.transient_count() != 0):
				_send(key,{"ok":false,"error":"Actual direct resident output used a resolve or retained transient"})
				return
			if not _renderer.capture_resident_async(_target, generation, _captured) 					or (_last_generation > 0 and (
						_renderer.capture_resident_async(_target, _last_generation, _captured) 						or _renderer.execute_resident_draw_plan(item.plan, _target, _last_generation).ok)):
				_send(key, {"ok": false, "error": "Resident generation or async capture contract failed"})
				return
			if _direct and not _tested_direct_under_role and ResidentSessionContract.direct_scene_clears(item.plan)==3:
				if not _direct_under_role_controls():
					_send(key,{"ok":false,"error":"Actual direct UNDER source role/isolation controls failed"})
					return
				_tested_direct_under_role = true
			var failure_control := false
			if not _tested_failed_frame and batch.dispatches > 1:
				if not (_fail_direct_frame(item.plan,generation,batch.dispatches) if _direct else _fail_partial_frame(item.plan,generation,batch.dispatches)):
					_send(key, {"ok": false, "error": "Actual partial main-graph frame did not close/retain prior output"})
					return
				_tested_failed_frame = true
				failure_control = true
			_last_generation = generation
			_send(key, {"ok": true, "dispatches": batch.dispatches, "copies": batch.copies,
				"image_copies":batch.image_copies,"failure_control": failure_control,"direct":_direct,
				"upstream_reference_fallback":batch.get("upstream_reference_fallback",false)})

	func _budget_captured(generation: int, bytes: PackedByteArray, slot: int) -> void:
		_send("budget_%d" % slot, {"ok": true, "generation": generation, "bytes": bytes})

	# Exercise actual async admission including a released (never displayed)
	# target whose source copy is already in the graph. Its staging request
	# must still count and deliver exactly once after release.
	func exercise_capture_budget(plan: Dictionary, generation: int, size: Vector2i) -> void:
		var extra := _renderer.allocate_resident_target(size)
		if not extra.is_valid():
			_send("budget_admission", {"ok": false, "error": "Capture budget alternate target allocation failed"})
			return
		var submitted := _renderer.execute_resident_draw_plan(plan, extra, 1)
		var admitted: bool = submitted.ok
		if admitted:
			admitted = _renderer.capture_resident_async(_target, generation, _budget_captured.bind(0))
			admitted = _renderer.capture_resident_async(extra, 1, _budget_captured.bind(1)) and admitted
			admitted = _renderer.capture_resident_async(_target, generation, _budget_captured.bind(2)) and admitted
		var released := _renderer.release_resident_target(extra)
		var released_rejected := not _renderer.capture_resident_async(extra, 1, _budget_captured.bind(8))
		var saturated := not _renderer.capture_resident_async(_target, generation, _budget_captured.bind(9))
		_send("budget_admission", {"ok": admitted and released and released_rejected and saturated,
			"error": "Capture budget did not count all outstanding requests across release"})

	func reuse_capture_budget(generation: int) -> void:
		_send("budget_reused", {"ok": _renderer.capture_resident_async(_target, generation, _budget_captured.bind(3)),
			"error": "Completed resident captures did not release admission budget"})

	# Only exercised in the separate-render-thread run after init receipt,
	# with no render work in flight. Foreign main-thread calls must refuse
	# before mutating the actual resident renderer or allocating any RID.
	func rejects_foreign_thread() -> bool:
		if RenderingServer.is_on_render_thread(): return true
		return not _renderer.register_texture("foreign", 1, 1, PackedByteArray([1,2,3,255])).ok 			and not _renderer.allocate_resident_target(Vector2i(1,1)).is_valid() 			and not _renderer.release_resident_target(_target)


	func dispose_on_render_thread() -> void:
		var ok := true
		var direct_legacy_absent := false
		var wipe_compiled := false
		if _renderer != null:
			if _direct and _renderer._rd_backend != null:
				var backend := _renderer._rd_backend
				direct_legacy_absent = backend._strict_direct_graph and not backend._sprite_pipeline.is_valid() 					and not backend._resident._pipeline.is_valid() and not backend._wipe_pipeline.is_valid()
				wipe_compiled = not backend._sampled_wipe_direct.is_empty()
			if _target.is_valid(): ok = _renderer.release_resident_target(_target) and ok
			if _wrong_size.is_valid(): ok = _renderer.release_resident_target(_wrong_size) and ok
			_renderer.dispose_rd()
			ok = ok and _renderer._rd_backend == null
			_renderer = null
		_target = RID()
		_wrong_size = RID()
		_send("disposed", {"ok": ok and RenderingServer.get_rendering_device() != null,
			"direct_legacy_absent":direct_legacy_absent,"wipe_compiled":wipe_compiled,
			"under_role_validated":_tested_direct_under_role})


	func retirement_state() -> void:
		var rd := RenderingServer.get_rendering_device()
		var owned := RenderingServer.is_on_render_thread() and rd != null \
			and _renderer == null and not _target.is_valid() and not _wrong_size.is_valid()
		_send("retirement", {"ok": owned, "frame_delay": rd.get_frame_delay() if owned else 0,
			"capture_budget": ResidentTargets._capture_budget.snapshot() if owned else {}})


func _fail_and_quit(msg: String) -> void:
	printerr("[FAIL] run_godot_siglus_renderer: %s" % msg)
	quit(2)


static func _coerce_json_ints(v: Variant) -> Variant:
	var t: int = typeof(v)
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if not is_nan(f) and not is_inf(f) and floor(f) == f and abs(f) <= 9007199254740991.0:
			return int(f)
		return f
	if t == TYPE_ARRAY:
		var arr: Array = v
		var out_arr: Array = []
		out_arr.resize(arr.size())
		for i in range(arr.size()):
			out_arr[i] = _coerce_json_ints(arr[i])
		return out_arr
	if t == TYPE_DICTIONARY:
		var d: Dictionary = v
		var out_dict: Dictionary = {}
		for k in d.keys():
			out_dict[k] = _coerce_json_ints(d[k])
		return out_dict
	return v


func _read_json_file(path: String) -> Variant:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var text: String = f.get_as_text()
	f.close()
	return JSON.parse_string(text)


func _verify_emote_gpu_pass(renderer: Object, require_rd: bool) -> Dictionary:
	# Build a synthetic 2-triangle E-mote sprite pass exercising:
	# - clip_position NDC -> framebuffer mapping
	# - model_position vs clip_rect clipping (right half clipped out)
	# - native_texture_stage rgb_mul_2 (blend_code = 0x10)
	var em_w: int = 32
	var em_h: int = 32
	var tex_bytes: PackedByteArray = PackedByteArray()
	tex_bytes.resize(4 * 4 * 4)
	for i in range(0, tex_bytes.size(), 4):
		tex_bytes[i] = 100
		tex_bytes[i + 1] = 60
		tex_bytes[i + 2] = 40
		tex_bytes[i + 3] = 255
	var reg: Dictionary = renderer.register_texture("emote_gpu_test_tex", 4, 4, tex_bytes)
	if not bool(reg.get("ok", false)):
		return reg

	# Each vertex: 16 floats:
	# [ndc_x, ndc_y, mod_x, mod_y, u, v, r, g, b, a, clip_l, clip_t, clip_r, clip_b, wipe_alpha, use_wipe]
	var clip_l: float = -1.0
	var clip_t: float = -1.0
	var clip_r: float = 0.0 # clip right half (mod_x > 0.0 discarded)
	var clip_b: float = 1.0
	var v0: Array = [-0.5, 0.5, -0.5, 0.5, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, clip_l, clip_t, clip_r, clip_b, 1.0, 0.0]
	var v1: Array = [0.5, 0.5, 0.5, 0.5, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, clip_l, clip_t, clip_r, clip_b, 1.0, 0.0]
	var v2: Array = [0.5, -0.5, 0.5, -0.5, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, clip_l, clip_t, clip_r, clip_b, 1.0, 0.0]
	var v3: Array = [-0.5, -0.5, -0.5, -0.5, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0, clip_l, clip_t, clip_r, clip_b, 1.0, 0.0]
	var emote_verts: Array = [v0, v1, v2, v0, v2, v3]

	var plan: Dictionary = {
		"schema_version": 1,
		"logical_size": [em_w, em_h],
		"passes": [
			{
				"name": "emote_compose_99",
				"render_target": "swapchain",
				"clear_color": [0.0, 0.0, 0.0, 1.0],
				"commands": [
					{
						"kind": "emote_sprite",
						"pass_name": "emote_compose_99",
						"render_target": "swapchain",
						"blend_state": {
							"alpha_blend": true,
							"alpha_test": false,
							"blend": "Normal",
							"blend_code": 16, # 0x10 => Normal + rgb_mul_2
							"culling": false,
							"rgb_mul_2": true,
						},
						"depth_state": {
							"depth_test": false,
							"depth_write": false,
							"stencil_phase": 0,
							"stencil_initial_reference": 0,
							"stencil_final_reference": 0,
						},
						"scissor_rect": null,
						"texture_keys": {"tex0": "emote_gpu_test_tex"},
						"transform": {
							"explicit_width": em_w,
							"explicit_height": em_h,
							"fit": "PixelRect",
							"rotate": 0.0,
							"scale_x": 1.0,
							"scale_y": 1.0,
							"size_mode": "Explicit",
							"src_clip": null,
							"x": 0,
							"y": 0,
							"z": 0.0,
						},
						"uniforms": {
							"frame_index": 0,
							"render_id": 99,
							"version": 1,
							"emote_vertices": emote_verts,
						},
					}
				],
			}
		],
	}

	var exec_res: Dictionary = renderer.execute_draw_plan(plan)
	if not bool(exec_res.get("ok", false)):
		return exec_res
	if require_rd and String(exec_res.get("execution_backend", "")) != "rd_vulkan":
		return {"ok": false, "error": "emote GPU pass did not execute on rd_vulkan"}

	var rgba: PackedByteArray = exec_res["rgba8"]
	# Pixel (12, 16) is inside left half (mod_x < 0): expect rgb_mul_2 => (200, 120, 80, 255)
	var li: int = (16 * em_w + 12) * 4
	var lr: int = rgba[li]
	var lg: int = rgba[li + 1]
	var lb: int = rgba[li + 2]
	if abs(lr - 200) > 2 or abs(lg - 120) > 2 or abs(lb - 80) > 2:
		return {"ok": false, "error": "emote GPU interior pixel mismatch: got (%d,%d,%d), expected ~(200,120,80)" % [lr, lg, lb]}

	# Pixel (20, 16) is in clipped right half (mod_x > 0): expect clear color (0, 0, 0)
	var ri: int = (16 * em_w + 20) * 4
	if rgba[ri] != 0 or rgba[ri + 1] != 0 or rgba[ri + 2] != 0:
		return {"ok": false, "error": "emote GPU clip_rect failed at right half: got (%d,%d,%d)" % [rgba[ri], rgba[ri + 1], rgba[ri + 2]]}

	return {"ok": true, "interior_rgb": [lr, lg, lb]}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	var positional: Array[String] = []
	var backend_mode: String = "software"
	var verify_emote_gpu: bool = false
	var synchronous_dispatch := false
	var balanced_dispatch := false
	var resident_static_check := false
	var resident_direct_check := false
	var resident_ordinary_direct_check := false
	var sampled_wipe_required := false
	var idx: int = 0
	while idx < user_args.size():
		var a: String = user_args[idx]
		if a == "--backend" and idx + 1 < user_args.size():
			backend_mode = user_args[idx + 1]
			idx += 2
		elif a == "--balanced-dispatch":
			balanced_dispatch = true
			idx += 1
		elif a == "--sampled-wipe-required":
			sampled_wipe_required = true
			idx += 1
		elif a == "--resident-direct-check":
			resident_static_check = true
			resident_direct_check = true
			idx += 1
		elif a == "--resident-direct-ordinary-check":
			resident_static_check = true
			resident_direct_check = true
			resident_ordinary_direct_check = true
			idx += 1
		elif a == "--resident-static-check":
			resident_static_check = true
			idx += 1
		elif a == "--synchronous-dispatch":
			synchronous_dispatch = true
			idx += 1
		elif a == "--verify-emote-gpu":
			verify_emote_gpu = true
			idx += 1
		else:
			positional.append(a)
			idx += 1

	if sampled_wipe_required and (backend_mode != "rd_vulkan" or resident_static_check or synchronous_dispatch or balanced_dispatch or verify_emote_gpu):
		_fail_and_quit("Sampled WIPE validation requires its exact existing local Vulkan batch")
		return
	if positional.size() < 2 or (resident_static_check and positional.size() != 3):
		_fail_and_quit("usage: renderer [--backend rd_vulkan|software] [--verify-emote-gpu] [--sampled-wipe-required|--synchronous-dispatch|--balanced-dispatch] <oracle_dir> <out_dir>; or --backend rd_vulkan --resident-static-check <oracle_dir> <verified_local_dir> <report_dir>")
		return

	var oracle_dir: String = positional[0]
	var out_dir: String = positional[1]
	var mk_err: Error = DirAccess.make_dir_recursive_absolute(out_dir)
	if mk_err != OK:
		_fail_and_quit("failed to create output dir %s (err=%d)" % [out_dir, mk_err])
		return

	var manifest_var: Variant = _read_json_file(oracle_dir.path_join("manifest.json"))
	if typeof(manifest_var) != TYPE_DICTIONARY:
		_fail_and_quit("failed to read manifest.json from %s" % oracle_dir)
		return
	var manifest: Dictionary = _coerce_json_ints(manifest_var)
	var frame_count: int = int(manifest.get("frame_count", 0))
	var width: int = int(manifest.get("width", 0))
	var height: int = int(manifest.get("height", 0))
	if frame_count <= 0 or width <= 0 or height <= 0:
		_fail_and_quit("invalid manifest dimensions or frame_count")
		return

	var tex_manifest_var: Variant = _read_json_file(oracle_dir.path_join("textures_manifest.json"))
	if typeof(tex_manifest_var) != TYPE_DICTIONARY:
		_fail_and_quit("failed to read textures_manifest.json from %s" % oracle_dir)
		return
	var tex_manifest: Dictionary = tex_manifest_var
	var textures: Array = tex_manifest.get("textures", [])

	if resident_static_check:
		if backend_mode != "rd_vulkan" or synchronous_dispatch or balanced_dispatch or verify_emote_gpu:
			_fail_and_quit("Resident check requires actual main Vulkan, not another execution mode")
			return
		if await _resident_static_check(oracle_dir, out_dir, positional[2], manifest, textures,resident_direct_check,resident_ordinary_direct_check):
			quit(0)
		return

	if (synchronous_dispatch or balanced_dispatch) and backend_mode != "rd_vulkan":
		_fail_and_quit("dispatch experiments require the real RD Vulkan renderer")
		return
	if balanced_dispatch and (synchronous_dispatch or verify_emote_gpu):
		_fail_and_quit("balanced dispatch owns both modes and exactly the input frame sequence")
		return
	var renderer: Object
	match backend_mode:
		"software":
			renderer = SiglusReferenceRenderer.new()
		"rd_vulkan":
			renderer = UrgalSiglusGodotRendererScript.new()
			renderer._aggregate_rd_commands = not synchronous_dispatch
			var mode_res: Dictionary = renderer.set_backend_mode("rd_vulkan")
			if not bool(mode_res.get("ok", false)):
				renderer.dispose_rd()
				_fail_and_quit("backend init failed: " + String(mode_res.get("error", "")))
				return
		_:
			_fail_and_quit("unknown backend '%s' (expected rd_vulkan or software)" % backend_mode)
			return

	if not balanced_dispatch:
		if not _replay_sequence(renderer, oracle_dir, out_dir, backend_mode, verify_emote_gpu,
				synchronous_dispatch, manifest, textures, "", -1, sampled_wipe_required):
			return
	else:
		# Warm both actual command modes through the complete plan sequence.
		# Reuse exactly one compiled local device, but reset every scene/lease/
		# E-mote history between repeats. Measured order is ABBA (sync/batch,
		# then batch/sync), so both modes are first and second once.
		var modes := [true, false, true, false, false, true]
		var names := ["warm-sync", "warm-batch", "sync-a", "batch-a", "batch-b", "sync-b"]
		var device: RenderingDevice = renderer._rd_backend._rd
		var identity := "%d:%d" % [OS.get_process_id(), device.get_instance_id()]
		for replay in modes.size():
			if renderer._rd_backend._rd != device or not renderer._rd_backend._rt_bytes.is_empty():
				renderer.dispose_rd()
				_fail_and_quit("balanced replay lost its single device or retained a previous frame RT")
				return
			renderer.clear_textures()
			if not renderer._textures.is_empty() or not renderer._emote_targets.is_empty() \
					or not renderer._rd_backend._tex_rids.is_empty() or not renderer._rd_backend._sampled_tex_rids.is_empty():
				renderer.dispose_rd()
				_fail_and_quit("balanced replay retained a previous scene or feedback texture")
				return
			renderer._aggregate_rd_commands = not modes[replay]
			if not _replay_sequence(renderer, oracle_dir, out_dir.path_join(names[replay]), backend_mode,
					false, modes[replay], manifest, textures, identity, replay):
				return
	renderer.dispose_rd()
	quit(0)


func _replay_sequence(renderer: Object, oracle_dir: String, out_dir: String, backend_mode: String,
		verify_emote_gpu: bool, synchronous_dispatch: bool, manifest: Dictionary, textures: Array,
		series_identity: String, replay_index: int, sampled_wipe_required := false) -> bool:
	var frame_count: int = int(manifest["frame_count"])
	var width: int = int(manifest["width"])
	var height: int = int(manifest["height"])
	var mk_err := DirAccess.make_dir_recursive_absolute(out_dir)
	if mk_err != OK:
		renderer.dispose_rd()
		_fail_and_quit("failed to create replay directory %s" % out_dir)
		return false

	var native_frames: Variant = manifest.get("native_texture_frames")
	if native_frames != null and (backend_mode != "rd_vulkan" or not native_frames is Array or native_frames.size() != frame_count):
		renderer.dispose_rd()
		_fail_and_quit("invalid native texture frame manifest")
		return false
	var descriptors: Dictionary = {}
	var lease_host := NativeLeaseFrame.new()
	lease_host.directory = oracle_dir
	var lease_uploads: Array[int] = []
	var lease_retirements: Array[int] = []
	var lease_sampled_masks: Array[int] = []
	var batch_frames: Array[Dictionary] = []
	for entry_var in textures:
		if typeof(entry_var) != TYPE_DICTIONARY:
			renderer.dispose_rd()
			_fail_and_quit("invalid texture manifest entry")
			return false
		var entry: Dictionary = entry_var
		var key: String = String(entry["key"])
		if native_frames != null:
			if descriptors.has(key) or not key.begins_with("img_"):
				renderer.dispose_rd()
				_fail_and_quit("invalid native texture descriptor key")
				return false
			descriptors[key] = entry
			continue
		var tw: int = int(entry["width"])
		var th: int = int(entry["height"])
		var tfile: String = oracle_dir.path_join(String(entry["file"]))
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(tfile)
		var reg_res: Dictionary = renderer.register_texture(key, tw, th, bytes)
		if not bool(reg_res.get("ok", false)):
			renderer.dispose_rd()
			_fail_and_quit("register_texture(%s) failed: %s" % [key, String(reg_res.get("error", ""))])
			return false

	for i in range(frame_count):
		var ir_path: String = oracle_dir.path_join("frame_%d_ir.json" % i)
		var ir_text: String = FileAccess.get_file_as_string(ir_path)
		if ir_text.is_empty():
			renderer.dispose_rd()
			_fail_and_quit("empty IR json at %s" % ir_path)
			return false
		var raw_ir: Variant = JSON.parse_string(ir_text)
		if typeof(raw_ir) != TYPE_DICTIONARY:
			renderer.dispose_rd()
			_fail_and_quit("invalid IR json at %s" % ir_path)
			return false

		var plan: Dictionary = _coerce_json_ints(raw_ir)
		if native_frames != null:
			var previous_ids: Dictionary = {}
			for key: String in renderer._textures:
				previous_ids[key] = int(renderer._textures[key].id)
			lease_host.rows = []
			var wanted: Dictionary = {}
			if not native_frames[i] is Array:
				renderer.dispose_rd()
				_fail_and_quit("invalid native texture frame %d" % i)
				return false
			for key: Variant in native_frames[i]:
				if not key is String or wanted.has(key) or not descriptors.has(key):
					renderer.dispose_rd()
					_fail_and_quit("unknown or duplicate native texture frame key")
					return false
				wanted[key] = true
				lease_host.rows.append(descriptors[key])
			var reads_before := lease_host.reads
			var expected_uploads := 0
			for key: String in wanted:
				if not previous_ids.has(key): expected_uploads += 1
			var synced: Dictionary = renderer.replace_native_texture_frame(lease_host, {})
			if not synced.get("ok", false) or synced.uploaded != expected_uploads or lease_host.reads - reads_before != expected_uploads or renderer._textures.size() != wanted.size():
				renderer.dispose_rd()
				_fail_and_quit("native texture lease replacement failed at frame %d: %s" % [i, str(synced)])
				return false
			for key: String in wanted:
				if not renderer._textures.has(key):
					renderer.dispose_rd()
					_fail_and_quit("native texture lease missing expected binding")
					return false
			var retired := 0
			for key: String in previous_ids:
				var old_id: int = previous_ids[key]
				if wanted.has(key):
					if int(renderer._textures[key].id) != old_id:
						renderer.dispose_rd()
						_fail_and_quit("native unchanged texture was replaced")
						return false
				else:
					if renderer._textures.has(key) or renderer._rd_backend._tex_rids.has(old_id) or renderer._rd_backend._sampled_tex_rids.has(old_id):
						renderer.dispose_rd()
						_fail_and_quit("native retired texture or RID survived frame replacement")
						return false
					retired += 1
			lease_uploads.append(expected_uploads)
			lease_retirements.append(retired)
		var rich_typed := sampled_wipe_required and manifest.has("sampled_rich_selected_indices")
		var under_typed := sampled_wipe_required and manifest.has("sampled_under_selected_indices")
		var feedback_rollback := false
		var feedback_preflight := false
		var previous_versions: Dictionary = renderer._emote_image_versions.duplicate() if rich_typed else {}
		if rich_typed and _has_typed_feedback(plan):
			var prior := _typed_feedback_snapshot(renderer)
			if previous_versions.is_empty() or prior.size() != previous_versions.size():
				renderer.dispose_rd()
				_fail_and_quit("Rich feedback control lacks previous actual owned image version")
				return false
			# Native option constants now have an explicit early qualification
			# gate. Keep the original malformed effect as a stronger negative:
			# refuse before any new batch, and keep every accepted physical lease.
			var invalid_options: Dictionary = plan.duplicate(true)
			for p: Dictionary in invalid_options.passes:
				for cmd: Dictionary in p.commands:
					if cmd.kind == "wipe_composite": cmd.uniforms.effect_option3 = [0,0,0,0]
			var before_batch: Dictionary = renderer._rd_backend.get_batch_stats()
			var failed: Dictionary = renderer.execute_sampled_wipe_validation(invalid_options)
			feedback_preflight = not failed.ok and "Unexpected native WIPE effect constants" in failed.get("error","") \
				and renderer._rd_backend.get_batch_stats() == before_batch \
				and _typed_feedback_preserved(renderer,previous_versions,prior)
			if not feedback_preflight:
				renderer.dispose_rd()
				_fail_and_quit("Malformed native WIPE effect preflight changed accepted typed history or performed new GPU work")
				return false
			# The distinct malformed final ordinary producer is structurally
			# admitted, then fails only after the actual freshly staged feedback
			# prepass and completed WIPE. Do not let an early rejection pass this.
			var broken := ResidentSessionContract.direct_late_failure(plan)
			if broken.is_empty():
				renderer.dispose_rd()
				_fail_and_quit("Rich feedback control lacks a real late source producer")
				return false
			failed = renderer.execute_sampled_wipe_validation(broken)
			var failed_batch: Dictionary = renderer._rd_backend.get_batch_stats()
			feedback_rollback = not failed.ok and "invalid affine transform" in failed.get("error","") \
				and _typed_feedback_preserved(renderer,previous_versions,prior) \
				and failed_batch.clears >= 3 and failed_batch.dispatches >= 2 and failed_batch.readbacks == 0 \
				and failed_batch.get("active",true) == false and failed_batch.get("pending",-1) == 0 \
				and failed_batch.get("deferred",-1) == 0
			if not feedback_rollback:
				renderer.dispose_rd()
				_fail_and_quit("Actual late typed feedback failure did not preserve accepted physical version: %s; batch=%s" % [str(failed),str(failed_batch)])
				return false
		var start_us := Time.get_ticks_usec()
		var exec_res: Dictionary = renderer.execute_sampled_wipe_validation(plan) if sampled_wipe_required else renderer.execute_draw_plan(plan)
		var elapsed_us := Time.get_ticks_usec() - start_us
		if not bool(exec_res.get("ok", false)):
			renderer.dispose_rd()
			_fail_and_quit("frame %d execute_draw_plan failed: %s" % [i, String(exec_res.get("error", ""))])
			return false
		if bool(exec_res.get("page_geometry_approximate", false)):
			renderer.dispose_rd()
			_fail_and_quit("frame %d page wipe lacks actual native planner geometry" % i)
			return false
		if backend_mode == "rd_vulkan" and String(exec_res.get("execution_backend", "")) != "rd_vulkan":
			renderer.dispose_rd()
			_fail_and_quit("frame %d expected rd_vulkan execution, got '%s'" % [i, String(exec_res.get("execution_backend", ""))])
			return false

		if backend_mode == "rd_vulkan":
			var batch: Dictionary = exec_res.get("batch_stats", {})
			if batch.is_empty() or batch.get("active", true) or batch.get("pending", -1) != 0 or batch.get("deferred", -1) != 0:
				renderer.dispose_rd()
				_fail_and_quit("frame %d did not close the actual RD command batch" % i)
				return false
			if sampled_wipe_required:
				if exec_res.get("sampled_wipe_targets",0) != 2 or batch.readbacks != 1 \
						or renderer._rd_backend._image_targets.transient_count() != 0 or not renderer._emote_targets.is_empty():
					renderer.dispose_rd()
					_fail_and_quit("Typed WIPE frame %d lacks direct image ownership/retirement receipt" % i)
					return false
				batch["sampled_wipe_targets"] = exec_res.sampled_wipe_targets
				batch["typed_emote_targets"] = exec_res.typed_emote_targets
				batch["retained_image_versions"] = exec_res.retained_image_versions
				if not rich_typed and not under_typed and (batch.clears != 2 or batch.copies != 0 or batch.image_copies != 0
						or exec_res.typed_emote_targets != 0 or exec_res.retained_image_versions != 0):
					renderer.dispose_rd()
					_fail_and_quit("Simple sampled WIPE acquired an unqualified history/copy")
					return false
				if rich_typed:
					for name: String in previous_versions:
						if renderer._emote_image_versions.get(name,{}) != previous_versions[name] \
								and renderer._rd_backend._image_targets._versions.has(previous_versions[name].image_lease):
							renderer.dispose_rd()
							_fail_and_quit("Replaced or inactive image version survived acceptance")
							return false
					if feedback_preflight: batch["feedback_preflight_refusal"] = true
					if feedback_rollback: batch["feedback_failure_rollback"] = true
					if exec_res.typed_emote_targets > 0:
						var accepted_versions: Dictionary = renderer._emote_image_versions.duplicate()
						var repeated: Dictionary = renderer.execute_sampled_wipe_validation(plan)
						if not repeated.ok or repeated.rgba8 != exec_res.rgba8 or repeated.batch_stats.clears != 2 \
								or repeated.batch_stats.readbacks != 1 or repeated.retained_targets.size() != exec_res.typed_emote_targets \
								or renderer._emote_image_versions != accepted_versions or renderer._rd_backend._image_targets.transient_count() != 0:
							renderer.dispose_rd()
							_fail_and_quit("Repeated exact E-mote version did not reuse accepted image")
							return false
						batch["same_version_reuse"] = true
			batch["elapsed_us"] = elapsed_us
			batch_frames.append(batch)
		if native_frames != null:
			lease_sampled_masks.append(renderer._rd_backend._sampled_tex_rids.size())
		var rgba: PackedByteArray = exec_res["rgba8"]
		var out_fb: FileAccess = FileAccess.open(out_dir.path_join("frame_%d_fb.rgba" % i), FileAccess.WRITE)
		if out_fb == null:
			renderer.dispose_rd()
			_fail_and_quit("failed to open output framebuffer for frame %d" % i)
			return false
		out_fb.store_buffer(rgba)
		out_fb.close()

		var out_ir: FileAccess = FileAccess.open(out_dir.path_join("frame_%d_ir.json" % i), FileAccess.WRITE)
		if out_ir == null:
			renderer.dispose_rd()
			_fail_and_quit("failed to open output IR for frame %d" % i)
			return false
		out_ir.store_string(ir_text)
		out_ir.close()

	if verify_emote_gpu:
		var em_res: Dictionary = _verify_emote_gpu_pass(renderer, backend_mode == "rd_vulkan")
		if not bool(em_res.get("ok", false)):
			renderer.dispose_rd()
			_fail_and_quit("emote GPU pass check failed: %s" % String(em_res.get("error", "")))
			return false
		print("[OK] emote GPU pass verified on %s (interior_rgb=%s)" % [renderer.get_last_execution_backend(), str(em_res.get("interior_rgb", []))])

	# This isolated renderer consumes the reference's plan on purpose; its
	# pixel diff is useful, but its JSON output is not an independent trace.
	var out_manifest_dict: Dictionary = {
		"width": width,
		"height": height,
		"frame_count": frame_count,
		"capture_origin": "reference_plan_replay",
		"frame_indices": manifest.get("frame_indices", []),
		"execution_backend": renderer.get_last_execution_backend(),
		"rd_device_name": renderer.get_rd_device_name(),
	}
	if backend_mode == "rd_vulkan":
		out_manifest_dict["rd_dispatch_mode"] = "synchronous" if synchronous_dispatch else "batch"
		out_manifest_dict["rd_batch_frames"] = batch_frames
		if sampled_wipe_required: out_manifest_dict["sampled_wipe_required"] = true
		if not series_identity.is_empty():
			out_manifest_dict["rd_dispatch_session"] = series_identity
			out_manifest_dict["rd_dispatch_replay_index"] = replay_index
	if native_frames != null:
		out_manifest_dict["native_texture_uploads"] = lease_uploads
		out_manifest_dict["native_texture_retirements"] = lease_retirements
		out_manifest_dict["native_sampled_masks"] = lease_sampled_masks
	var out_mf: FileAccess = FileAccess.open(out_dir.path_join("manifest.json"), FileAccess.WRITE)
	if out_mf == null:
		renderer.dispose_rd()
		_fail_and_quit("failed to write output manifest.json")
		return false
	out_mf.store_string(JSON.stringify(out_manifest_dict, "  ") + "\n")
	out_mf.close()

	print(
		"[OK] run_godot_siglus_renderer: rendered %d frames (%dx%d) via backend=%s device='%s' to %s" % [
			frame_count,
			width,
			height,
			renderer.get_last_execution_backend(),
			renderer.get_rd_device_name(),
			out_dir,
		]
	)
	return true


# Snapshot immutable accepted version identity as scalar data and real lease
# / backing RID. A shallow copy of dictionaries alone would conceal any
# in-place mutation, so record the exact owner mapping independently.
static func _typed_feedback_snapshot(renderer: UrgalSiglusGodotRendererScript) -> Dictionary:
	var result := {}
	for name: String in renderer._emote_image_versions:
		var entry: Dictionary = renderer._emote_image_versions[name]
		var lease: RefCounted = entry.get("image_lease")
		if lease == null or not renderer._rd_backend.owns_image_version(lease): return {}
		var rid: RID = renderer._rd_backend._image_targets._versions.get(lease,RID())
		if not rid.is_valid(): return {}
		result[name] = [lease,rid,entry.get("version"),entry.get("width"),entry.get("height"),entry.get("feedback_ready")]
	return result


static func _typed_feedback_preserved(renderer: UrgalSiglusGodotRendererScript, prior_entries: Dictionary, prior: Dictionary) -> bool:
	if renderer._emote_image_versions != prior_entries or renderer._rd_backend._image_targets.transient_count() != 0 \
			or renderer._rd_backend.image_version_count() != prior.size() or _typed_feedback_snapshot(renderer) != prior:
		return false
	for name: String in prior_entries:
		if not is_same(renderer._emote_image_versions.get(name),prior_entries[name]): return false
	return true


static func _has_typed_feedback(plan: Dictionary) -> bool:
	for p: Dictionary in plan.passes:
		for cmd: Dictionary in p.commands:
			if cmd.kind != "emote_sprite": continue
			if bool(cmd.uniforms.get("is_feedback",false)): return true
			for group: Dictionary in cmd.uniforms.get("stencil_groups",[]):
				for source: Dictionary in group.get("sources",[]):
					if bool(source.get("is_feedback",false)): return true
	return false


func _wait_resident(replay: ResidentReplay, key: String) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		var result := replay.take(key)
		if not result.is_empty(): return result
		await process_frame
	return {"ok": false, "error": "Timed out waiting for actual render-thread receipt: " + key}


# Godot's main graph defers physical RID destruction to a later frame slot.
# An owned disposal receipt is not that retirement. With every test viewport
# destroyed, wait a full real frame ring plus the current frame. This is only
# the fixture's final teardown, never a stall in an ordinary render step.
func _drain_resident_graph(replay: ResidentReplay) -> Dictionary:
	RenderingServer.call_on_render_thread(replay.retirement_state)
	var before := await _wait_resident(replay, "retirement")
	var delay: int = int(before.get("frame_delay", 0))
	if not before.ok or delay <= 0:
		return {"ok": false, "error": "Actual retired main graph unavailable"}
	var draws := [0]
	var count_draw := func() -> void: draws[0] += 1
	# Godot emits frame_post_draw on the scene thread after rasterizer end;
	# one signal is one actual completed draw, not one process callback.
	RenderingServer.frame_post_draw.connect(count_draw)
	var deadline := Time.get_ticks_msec() + 8000
	while draws[0] < delay + 1 and Time.get_ticks_msec() < deadline:
		await process_frame
	RenderingServer.frame_post_draw.disconnect(count_draw)
	if draws[0] < delay + 1:
		return {"ok": false, "error": "Actual main graph retirement draws timed out"}
	RenderingServer.call_on_render_thread(replay.retirement_state)
	var after := await _wait_resident(replay, "retirement")
	if not after.ok or after.frame_delay != delay or after.capture_budget != {"count": 0, "bytes": 0}:
		return {"ok": false, "error": "Actual graph retirement or capture budget did not close"}
	return {"ok": true, "frame_delay": delay, "post_draws": draws[0], "capture_budget": after.capture_budget}


func _resident_static_check(oracle_dir: String, local_dir: String, report_dir: String,
		manifest: Dictionary, textures: Array, direct := false, ordinary_only := false) -> bool:
	var size := Vector2i(int(manifest.width), int(manifest.height))
	var local: Variant = _read_json_file(local_dir.path_join("manifest.json"))
	if not local is Dictionary or local.get("execution_backend") != "rd_vulkan" 			or int(local.get("width", 0)) != size.x or int(local.get("height", 0)) != size.y 			or int(local.get("frame_count", 0)) != int(manifest.frame_count):
		_fail_and_quit("Missing matching already-verified actual local RD reference")
		return false
	if ordinary_only:
		if not direct or int(manifest.frame_count) != 59 or local.get("sampled_wipe_required",false) 				or manifest.has("sampled_rich_selected_indices"):
			_fail_and_quit("Ordinary direct requires the unmodified full actual ordinary reference")
			return false
	elif direct and local.get("sampled_wipe_required") != true:
		_fail_and_quit("Direct main graph requires independently verified strict local typed reference")
		return false
	var descriptors := {}
	var static_rows := []
	var native_frames: Variant = manifest.get("native_texture_frames")
	for row: Dictionary in textures:
		if native_frames != null:
			if descriptors.has(row.key):
				_fail_and_quit("Duplicate native resident descriptor")
				return false
			descriptors[row.key] = row
		else:
			static_rows.append({"key": String(row.key), "width": int(row.width), "height": int(row.height),
				"rgba8": FileAccess.get_file_as_bytes(oracle_dir.path_join(String(row.file)))})
	if native_frames != null and (not native_frames is Array or native_frames.size() != int(manifest.frame_count)):
		_fail_and_quit("Invalid native owned texture sequence")
		return false

	# Discover eligible ordinary passes from actual input plans, not fixed
	# game/frame identities. The previous independent Stage 1/2/3 local gate
	# already compared these same native plans to WGPU.
	var validator := UrgalSiglusGodotRendererScript.new()
	var frames: Array = []
	var distinct: Dictionary = {}
	var history_indices: Array = []
	var history_series: Array = []
	var outside_ordinary: Array = []
	var rich_direct := direct and (ordinary_only or manifest.has("sampled_rich_selected_indices"))
	for i in int(manifest.frame_count):
		var ir_text := FileAccess.get_file_as_string(oracle_dir.path_join("frame_%d_ir.json" % i))
		var plan: Variant = _coerce_json_ints(JSON.parse_string(ir_text))
		var source_history := false
		if direct:
			var prepared := validator._prepare_plan(plan,false)
			if not prepared.ok:
				_fail_and_quit("Unexpected invalid actual direct source frame %d: %s" % [i,str(prepared)])
				return false
			var has_wipe := false
			for pass_row: Dictionary in prepared.rd_passes:
				if validator._is_wipe_pass(pass_row.pass_kind): has_wipe = true
			if ordinary_only and has_wipe:
				# Raw ordinary-only owner must not compile its WIPE pipeline,
				# but the chronological normal scene owner below must run
				# all actual plans (including these real transition masks).
				outside_ordinary.append(i)
			var qualification := validator._resident_direct_scope(plan,prepared)
			if not qualification.ok:
				_fail_and_quit("Unexpected unqualified direct source frame %d: %s" % [i,str(qualification)])
				return false
			for pass_row: Dictionary in prepared.rd_passes:
				if pass_row.pass_kind == "emote_compose": source_history = true
			if source_history and not rich_direct:
				_fail_and_quit("Unexpected versioned source outside chronological rich scene matrix")
				return false
		elif not validator.resident_plan_supported(plan):
			continue
		if ir_text != FileAccess.get_file_as_string(local_dir.path_join("frame_%d_ir.json" % i)):
			_fail_and_quit("Resident input plan differs from verified local plan")
			return false
		var expected := FileAccess.get_file_as_bytes(local_dir.path_join("frame_%d_fb.rgba" % i))
		if expected.size() != size.x * size.y * 4:
			_fail_and_quit("Incomplete actual local reference frame")
			return false
		distinct[hash(expected)] = true
		var rows := []
		if native_frames != null:
			var seen := {}
			for key: Variant in native_frames[i]:
				if not key is String or not descriptors.has(key) or seen.has(key):
					_fail_and_quit("Invalid resident native texture ownership")
					return false
				seen[key] = true
				rows.append(descriptors[key])
		var frame_row := {"plan":plan,"generation":i+1,"index":i,"textures":rows,"expected":expected}
		if rich_direct:
			history_series.append(frame_row)
		if ordinary_only and outside_ordinary.has(i):
			# Real mixed scene coverage is accounted for separately.
			continue
		if source_history:
			history_indices.append(i) # versioned draws must use the scene-owned transaction, never raw replay
		else:
			frames.append(frame_row)
	if direct:
		var history_wanted := 4 if rich_direct else 0
		var wanted_frames := int(manifest.frame_count)-outside_ordinary.size()
		if (ordinary_only and (outside_ordinary.size()!=8 or wanted_frames!=51)) 				or history_indices.size()!=history_wanted or frames.size()+history_indices.size()!=wanted_frames 				or (rich_direct and history_series.size()!=int(manifest.frame_count)):
			# Chronological mixed scene coverage includes native WIPE; raw ordinary count does not.
			_fail_and_quit("Incomplete direct main-graph qualified source coverage")
			return false
	if frames.size() < 2 or distinct.size() < 2:
		_fail_and_quit("Resident matrix requires at least two genuinely different ordinary frames")
		return false

	# Historical generated VM sequences have ordinary complete per-frame
	# texture leases on disk. Capture on the scene owner here, never carry a
	# native host (or even the replay file reader) into the render-thread job.
	var stream: TextureCapture
	var lease: NativeLeaseFrame
	if native_frames != null:
		stream = TextureCapture.new()
		lease = NativeLeaseFrame.new()
		lease.directory = oracle_dir
	var replay := ResidentReplay.new()
	RenderingServer.call_on_render_thread(replay.initialize.bind(size, static_rows,
		stream.source() if stream != null else null,direct))
	var init := await _wait_resident(replay, "init")
	if direct and init.ok:
		var clear_result := await _wait_resident(replay,"clear_only")
		var clear_bytes := PackedByteArray()
		clear_bytes.resize((size.x+1)*size.y*4)
		for i in range(0,clear_bytes.size(),4):
			clear_bytes[i]=19
			clear_bytes[i+1]=37
			clear_bytes[i+2]=71
			clear_bytes[i+3]=255
		if not clear_result.ok or clear_result.generation != 1 or clear_result.bytes != clear_bytes:
			init = {"ok":false,"error":"Actual ordinary clear-only resident image differs from independent RGBA"}
	var display: FramebufferScript
	var surface_tex: Texture2DRD
	var viewport: SubViewport
	var summary: Dictionary
	if init.ok and not replay.rejects_foreign_thread():
		init = {"ok": false, "error": "Foreign main thread mutated the resident renderer"}
	if init.ok:
		surface_tex = Texture2DRD.new()
		surface_tex.texture_rd_rid = init.rid
		viewport = SubViewport.new()
		viewport.size = size
		viewport.disable_3d = true
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(viewport)
		display = FramebufferScript.new()
		viewport.add_child(display)
		display.size = Vector2(size)
		display.configure(size.x, size.y) # actual prior CPU texture, reused on fallback
		summary = await _compare_resident_pairs(replay, frames, size, display, surface_tex, viewport,
			static_rows, stream, lease,direct)
	else:
		summary = init
	# Detach the real Texture2DRD before retiring owned global target RIDs.
	if display != null: display.texture = null
	if surface_tex != null: surface_tex.texture_rd_rid = RID()
	surface_tex = null
	RenderingServer.call_on_render_thread(replay.dispose_on_render_thread)
	var disposed := await _wait_resident(replay, "disposed")
	var viewport_retired := await ResidentSessionContract.retire_viewports(self, [viewport]) if viewport != null else false
	if direct and int(manifest.frame_count)==637 and summary.get("reference_fallback_frames")!=36:
		summary = {"ok":false,"error":"Complete actual native reference fallback receipt count differs"}
	if not summary.get("ok", false) or not disposed.ok or not viewport_retired:
		_fail_and_quit("Resident matrix failed: %s; disposal=%s; viewport retired=%s" % [str(summary), str(disposed), viewport_retired])
		return false
	if direct and (not disposed.get("direct_legacy_absent",false) or disposed.get("wipe_compiled") == ordinary_only
			or disposed.get("under_role_validated") == ordinary_only):
		_fail_and_quit("Strict direct owner compiled a legacy/unrelated WIPE or lacked actual UNDER role controls")
		return false
	var retired_viewports: int = int(summary.retired_viewports) + 1
	if native_frames != null or direct:
		var session_lease := NativeLeaseFrame.new()
		session_lease.directory = oracle_dir
		# The ordinary direct-static controls also go through the existing
		# scene-owned ping-pong session; static fixtures export their full
		# immutable descriptor set, not a live native-source frame lease.
		var scene_frames := frames
		if native_frames == null:
			scene_frames = []
			for row: Dictionary in frames:
				var scene_row := row.duplicate()
				scene_row.textures = textures
				scene_frames.append(scene_row)
		var session_result := await ResidentSessionContract.verify(self, scene_frames, session_lease, size,direct)
		if not session_result.ok:
			_fail_and_quit("Actual resident presentation session failed: " + str(session_result))
			return false
		session_result["source_binding"] = "generated_static_descriptor_set" if native_frames == null else "native_frame_lease"
		summary["session"] = session_result
		retired_viewports += int(session_result.retired_viewports)
	if rich_direct:
		var history_lease := NativeLeaseFrame.new()
		history_lease.directory = oracle_dir
		var history_rows := []
		for row: Dictionary in history_series:
			var scene_row := row.duplicate()
			if native_frames == null: scene_row.textures = textures
			history_rows.append(scene_row)
		var history_result := await ResidentSessionContract.verify_history_series(self,history_rows,history_lease,size)
		if not history_result.ok:
			_fail_and_quit("Actual chronological history scene failed: "+str(history_result))
			return false
		summary["history_scene"] = history_result
		retired_viewports += int(history_result.retired_viewports)
	var retirement := await _drain_resident_graph(replay)
	if not retirement.ok or retired_viewports != (5 if rich_direct else (3 if direct else (4 if native_frames != null else 2))):
		_fail_and_quit("Actual resident teardown did not close: %s" % str(retirement))
		return false
	summary["retired_viewports"] = retired_viewports
	summary["retirement"] = retirement
	summary["device"] = init.device
	summary["width"] = size.x
	summary["height"] = size.y
	summary["actual_main_graph"] = true
	if direct:
		summary["direct_resident_storage"] = true
		summary["clear_only_direct_exact"] = true
		summary["clear_only_explicit_capture"] = 1
		summary["direct_legacy_pipeline_absent"] = disposed.direct_legacy_absent
		summary["direct_wipe_pipeline_compiled"] = disposed.wipe_compiled
		summary["direct_under_role_validated"] = disposed.under_role_validated
		summary["history_scene_only_indices"] = history_indices
		summary["unqualified_history_indices"] = []
		if ordinary_only:
			summary["direct_ordinary_source_frames"] = int(manifest.frame_count)-outside_ordinary.size()
			summary["direct_mixed_source_frames"] = history_series.size()
			summary["outside_ordinary_wipe_indices"] = outside_ordinary
	if DirAccess.make_dir_recursive_absolute(report_dir) != OK:
		_fail_and_quit("Cannot create resident result directory")
		return false
	var report := FileAccess.open(report_dir.path_join("manifest.json"), FileAccess.WRITE)
	if report == null:
		_fail_and_quit("Cannot write resident scalar report")
		return false
	report.store_string(JSON.stringify(summary, "  ") + "\n")
	report.close()
	print("[RESIDENT] " + JSON.stringify(summary))
	return true


# Scalar diagnostics for these generated reference controls, never raw
# commercial frame data. Distinguish an incomplete transfer from a byte error.
static func _resident_diff(expected: PackedByteArray, actual: Variant) -> Dictionary:
	if not actual is PackedByteArray:
		return {"expected_bytes": expected.size(), "actual_bytes": 0}
	if actual.size() != expected.size():
		return {"expected_bytes": expected.size(), "actual_bytes": actual.size()}
	var unequal := 0
	var first := -1
	var largest := 0
	for i in expected.size():
		if actual[i] == expected[i]: continue
		if first < 0: first = i
		unequal += 1
		largest = maxi(largest, absi(int(actual[i]) - int(expected[i])))
	return {"unequal_bytes": unequal, "first_byte": first, "max_delta": largest,
		"expected_first": int(expected[first]) if first >= 0 else -1,
		"actual_first": int(actual[first]) if first >= 0 else -1}


# Keep only the bounded pair's complete captures alive for handoff. The
# original manifest row stays on the scene side; a recipient has no way to
# re-read the native lease or file payload from the previous provider frame.
func _packet_rows(rows: Array, stream: TextureCapture, lease: NativeLeaseFrame) -> Dictionary:
	if stream == null: return {"ok": true, "rows": rows}
	var packet_rows := []
	for row: Dictionary in rows:
		lease.rows = row.textures
		var captured := stream.capture(lease, {})
		if not captured.ok: return captured
		var packet_row := row.duplicate()
		packet_row.erase("textures")
		packet_row.packet = captured.packet
		packet_rows.append(packet_row)
	return {"ok": true, "rows": packet_rows}


# Exercise the actual ordinary local renderer, not a hand-written presentation
# of reference bytes. The old resident target must remain bound on failure;
# the next complete local frame must perform exactly one CPU submission.
func _render_local_fallback(row: Dictionary, display: FramebufferScript, surface_tex: Texture2DRD,
		static_rows: Array, packet: TexturePacket, source_token: RefCounted,
		observations: Array) -> Dictionary:
	var local := UrgalSiglusGodotRendererScript.new()
	var result := local.set_backend_mode("rd_vulkan")
	if result.ok:
		for entry: Dictionary in static_rows:
			result = local.register_texture(entry.key, entry.width, entry.height, entry.rgba8)
			if not result.ok: break
	if result.ok and source_token != null:
		if packet == null or not local.bind_native_texture_stream(source_token):
			result = {"ok": false, "error": "Local fallback lost the same immutable source packet"}
		else:
			result = local.apply_native_texture_packet(packet)
	if result.ok:
		var invalid: Dictionary = row.plan.duplicate(true)
		invalid.schema_version = -1
		var rejected := local.execute_draw_plan(invalid, display, false)
		if rejected.ok or display.texture != surface_tex or display.surface != null or observations[0] != 0:
			result = {"ok": false, "error": "Rejected local fallback replaced the displayed resident generation"}
		else:
			result = local.execute_draw_plan(row.plan, display, true)
			if result.ok and (local.get_last_execution_backend() != "rd_vulkan" \
					or result.get("rgba8") != row.expected or observations[0] != 1 \
					or observations[1] != row.expected or not display.texture is ImageTexture \
					or display.surface == null or display.surface.image.get_data() != row.expected):
				result = {"ok": false, "error": "Actual local fallback did not atomically submit the complete verified frame"}
	local.dispose_rd()
	return {"ok": true} if result.ok else result


func _compare_resident_pairs(replay: ResidentReplay, frames: Array, size: Vector2i,
		display: FramebufferScript, surface_tex: Texture2DRD, viewport: SubViewport,
		static_rows: Array, stream: TextureCapture, lease: NativeLeaseFrame, direct := false) -> Dictionary:
	var observations := [0, PackedByteArray()]
	display.canvas_submitted.connect(func(_seq: int, _time: int, image: Image) -> void:
		observations[0] += 1
		observations[1] = image.get_data())
	var indices := []
	var dispatches := 0
	var copies := 0
	var image_copies := 0
	var failed_frame_controls := 0
	var reference_fallback_frames := 0
	for first in range(0, frames.size(), 2):
		var pair := frames.slice(first, mini(first + 2, frames.size()))
		var prepared := _packet_rows(pair, stream, lease)
		if not prepared.ok: return prepared
		# Two real writes can be queued on the same global graph before either
		# captured generation completes. The first complete CPU packet stays
		# valid after the source reader advances to the second.
		RenderingServer.call_on_render_thread(replay.render_pair.bind(prepared.rows))
		for row: Dictionary in pair:
			var submitted := await _wait_resident(replay, "submit_%d" % row.generation)
			if not submitted.ok: return submitted
			var captured := await _wait_resident(replay, "capture_%d" % row.generation)
			if not captured.ok or captured.get("bytes") != row.expected:
				return {"ok": false, "error": "Actual main-graph RGBA mismatch at frame %d" % row.index,
					"diff": _resident_diff(row.expected, captured.get("bytes"))}
			if submitted.failure_control and direct:
				failed_frame_controls += 1
			elif submitted.failure_control:
				var retained := await _wait_resident(replay, "retained_%d" % row.generation)
				if not retained.ok or retained.get("bytes") != row.expected:
					return {"ok": false, "error": "Failed actual frame replaced the prior resident generation",
						"diff": _resident_diff(row.expected, retained.get("bytes"))}
				failed_frame_controls += 1
			indices.append(row.index)
			dispatches += int(submitted.dispatches)
			copies += int(submitted.copies)
			image_copies += int(submitted.image_copies)
			if submitted.get("upstream_reference_fallback",false): reference_fallback_frames += 1
		if first == 0 and not direct:
			for i in 3: await process_frame
			if not display.present_resident(surface_tex, size):
				return {"ok": false, "error": "Actual Texture2DRD could not bind the presentation surface"}
		if not direct and (display.texture != surface_tex or display.surface != null or observations[0] != 0):
			return {"ok": false, "error": "Resident submission exposed stale CPU presentation"}
	if failed_frame_controls != 1:
		return {"ok": false, "error": "Resident matrix lacks a genuine partial-frame cleanup control"}
	# All earlier captures completed, including the separate failed-frame
	# snapshot. Prove the real bound across target release and its recovery.
	var last: Dictionary = frames.back()
	RenderingServer.call_on_render_thread(replay.exercise_capture_budget.bind(last.plan, last.generation, size))
	var bounded := await _wait_resident(replay, "budget_admission")
	if not bounded.ok: return bounded
	for slot in 3:
		var captured := await _wait_resident(replay, "budget_%d" % slot)
		var expected_generation := 1 if slot == 1 else int(last.generation)
		if not captured.ok or captured.get("generation") != expected_generation or captured.get("bytes") != last.expected:
			return {"ok": false, "error": "Admitted actual capture budget request did not retain its own generation",
				"diff": _resident_diff(last.expected, captured.get("bytes"))}
	RenderingServer.call_on_render_thread(replay.reuse_capture_budget.bind(last.generation))
	var reused := await _wait_resident(replay, "budget_reused")
	if not reused.ok: return reused
	var captured_again := await _wait_resident(replay, "budget_3")
	if not captured_again.ok or captured_again.get("generation") != last.generation or captured_again.get("bytes") != last.expected:
		return {"ok": false, "error": "Resident capture budget failed to admit fresh exact request after retirement"}
	if direct:
		# Raw capture matrix never binds the repeatedly overwritten target to
		# the displayed scene. Actual canvas/ping-pong transactions, with
		# old displayed target protected, are run through the shared session.
		if observations[0] != 0 or display.texture == surface_tex:
			return {"ok":false,"error":"Direct raw capture was exposed as a displayed frame"}
		return {"ok":true,"exact_frames":indices.size(),"frame_indices":indices,"dispatches":dispatches,"copies":copies,"image_copies":image_copies,
			"explicit_async_captures":indices.size()+4,"capture_bound_verified":true,
			"failed_spare_generation_invalidated":failed_frame_controls,"ordinary_cpu_readbacks":0,"explicit_local_submits":0,"explicit_local_syncs":0,
			"direct_raw_capture_not_displayed":true,"cpu_fallback_rebound":false,"direct_image_presentations":indices.size(),
			"buffer_resolves":0,"native_packet_handoff":stream != null,"retired_viewports":0,
			"reference_fallback_frames":reference_fallback_frames}
	# Independently present two genuinely different already-verified
	# ordinary reference frames through the old ImageTexture and the same
	# resident Texture2DRD. These additional presentation checks are not
	# counted as extra chronological VM/output coverage. A blank canvas
	# on both sides cannot pass the distinct-visible-frame requirement.
	var reference := SubViewport.new()
	reference.size = size
	reference.disable_3d = true
	reference.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(reference)
	var expected_display := FramebufferScript.new()
	reference.add_child(expected_display)
	expected_display.size = Vector2(size)
	expected_display.configure(size.x, size.y)
	var choices: Array = [frames[0]]
	for row: Dictionary in frames:
		if row.expected != choices[0].expected:
			choices.append(row)
			break
	var generation: int = frames.back().generation
	var previous_canvas := PackedByteArray()
	var final_bytes := PackedByteArray()
	var exact_canvas_frames := 0
	var fallback_packet: TexturePacket
	for candidate: Dictionary in choices:
		generation += 1
		var row := candidate.duplicate()
		row.generation = generation
		var prepared := _packet_rows([row], stream, lease)
		if not prepared.ok:
			reference.queue_free()
			return prepared
		if exact_canvas_frames == 0 and stream != null:
			fallback_packet = prepared.rows[0].packet
		RenderingServer.call_on_render_thread(replay.render_pair.bind(prepared.rows))
		var submitted := await _wait_resident(replay, "submit_%d" % generation)
		if not submitted.ok:
			reference.queue_free()
			return submitted
		var captured := await _wait_resident(replay, "capture_%d" % generation)
		if not captured.ok or captured.get("bytes") != row.expected:
			reference.queue_free()
			return {"ok": false, "error": "Resident visible control differs from actual reference"}
		final_bytes = row.expected
		expected_display.surface.image.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, final_bytes)
		expected_display.present()
		for i in 3: await process_frame
		await RenderingServer.frame_post_draw
		var actual_canvas := viewport.get_texture().get_image()
		var expected_canvas := reference.get_texture().get_image()
		var exact_display := actual_canvas != null and expected_canvas != null 			and actual_canvas.get_size() == expected_canvas.get_size() 			and actual_canvas.get_format() == expected_canvas.get_format() 			and actual_canvas.get_data() == expected_canvas.get_data() 			and actual_canvas.get_data() != previous_canvas
		if not exact_display:
			reference.queue_free()
			return {"ok": false, "error": "Actual resident canvas differs or failed to display a changed frame",
				"diff": _resident_diff(expected_canvas.get_data() if expected_canvas != null else PackedByteArray(),
					actual_canvas.get_data() if actual_canvas != null else null)}
		previous_canvas = actual_canvas.get_data()
		exact_canvas_frames += 1
	if exact_canvas_frames != 2 or display.present_resident(surface_tex, size + Vector2i(1,0)):
		reference.queue_free()
		return {"ok": false, "error": "Resident canvas or size-ownership mismatch"}


	# The first choice is independently known to differ from the last
	# displayed resident frame, so a stale resident image cannot pass.
	var before_fallback_reads := lease.reads if lease != null else 0
	# Actual local renderer consumes the very same first visible native
	# packet after the stream has advanced, not a freshly reread source.
	var fallback := _render_local_fallback(choices[0], display, surface_tex, static_rows,
		fallback_packet, stream.source() if stream != null else null, observations)
	if fallback.ok and lease != null and lease.reads != before_fallback_reads:
		fallback = {"ok": false, "error": "Local fallback reread the native source packet"}
	if not fallback.ok:
		reference.queue_free()
		return fallback
	expected_display.surface.image.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, choices[0].expected)
	expected_display.present()
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	var cpu_canvas := viewport.get_texture().get_image()
	var reference_canvas := reference.get_texture().get_image()
	var reference_retired := await ResidentSessionContract.retire_viewports(self, [reference])
	if not reference_retired: return {"ok": false, "error": "Resident reference viewport did not retire"}
	if cpu_canvas == null or reference_canvas == null or cpu_canvas.get_size() != reference_canvas.get_size() \
			or cpu_canvas.get_format() != reference_canvas.get_format() \
			or cpu_canvas.get_data() != reference_canvas.get_data() or cpu_canvas.get_data() == previous_canvas \
			or observations[0] != 1:
		return {"ok": false, "error": "Actual local fallback canvas stayed resident or differed from reference",
			"diff": _resident_diff(reference_canvas.get_data() if reference_canvas != null else PackedByteArray(),
				cpu_canvas.get_data() if cpu_canvas != null else null)}
	return {"ok": true, "exact_frames": indices.size(), "frame_indices": indices,
		"dispatches": dispatches, "copies": copies, "explicit_async_captures": indices.size() + exact_canvas_frames + failed_frame_controls + 4,
		"capture_bound_verified": true,
		"failed_frame_retained": failed_frame_controls, "ordinary_cpu_readbacks": 0, "explicit_local_submits": 0, "explicit_local_syncs": 0,
		"exact_canvas_frames": exact_canvas_frames, "cpu_fallback_rebound": true,
		"native_packet_handoff": stream != null, "packet_source_reads": before_fallback_reads, "retired_viewports": 1}
