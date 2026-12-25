class_name UrgalRdComputeFilter
extends RefCounted

## Zero-readback GPU-resident Vulkan RenderingDevice Compute Shader executor
## for multi-pass / MRT mpv-hook filters (VN-SR C08/C12/C16 `gles-mrt` and
## Anime4K CNN M/L).
##
## Live rendering runs on Godot's MAIN RenderingDevice:
## - Reads input directly via RenderingServer.texture_get_rd_texture(in_rid)
## - Executes all fused MRT / CNN passes in GPU VRAM (RGBA16F intermediates)
## - Exposes output via Texture2DRD (zero CPU readback, zero ImageTexture upload)
##
## Also provides static plan_file()/plan_passes() for Plan-Before-Allocate VRAM
## and exact-scale SIZE_LIMIT checks, and execute_image_offline() for unit-test
## pixel-accuracy verification against GLES single-output references.

const Parser := preload("res://addons/urgal_core/render/filters/mpv_hook_parser.gd")
const ComputeTranspiler := preload("res://addons/urgal_core/render/filters/mpv_hook_compute_transpiler.gd")
const RenderBackend := preload("res://addons/urgal_core/render/render_backend.gd")

const MAX_RENDER_WIDTH := 3840
const MAX_RENDER_HEIGHT := 2160

## 100% render-thread-owned execution state for Godot's main RenderingDevice.
## Creation (init_on_render_thread), per-frame dispatch (dispatch_on_render_thread),
## and teardown (dispose_on_render_thread) ALL run strictly on the render thread via
## FIFO `RenderingServer.call_on_render_thread(...)`, making it safe under both
## `--render-thread safe` and `--render-thread separate`.
class _RenderState:
	extends RefCounted
	var rd: RenderingDevice = null
	var sampler_rid: RID = RID()
	var pass_pipelines: Array[Dictionary] = []
	var tex_pool: Dictionary = {} # pool_key -> {"rid": RID, "size": Vector2i, "is_hdr": bool}
	var uniform_buffers: Array[RID] = []
	var cached_in_rd_rid: RID = RID()
	var cached_uniform_sets: Array[RID] = []
	var out_tex_ref: Texture2DRD = null
	var input_size := Vector2i(1280, 720)
	var initialized := false
	var disposed := false
	var cancelled := false
	var dispatch_count := 0
	var runtime_error := ""

	func init_on_render_thread(pass_specs: Array, p_input_size: Vector2i, p_out_tex: Texture2DRD) -> void:
		if disposed:
			return
		out_tex_ref = p_out_tex
		input_size = p_input_size
		rd = RenderingServer.get_rendering_device()
		if rd == null:
			runtime_error = "Main RenderingServer.get_rendering_device() is unavailable on render thread"
			return

		var sampler_state := RDSamplerState.new()
		sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler_state.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler_rid = rd.sampler_create(sampler_state)
		if not sampler_rid.is_valid():
			runtime_error = "Failed to create RD sampler"
			dispose_on_render_thread()
			return

		var final_target_name := ""
		for p_idx in pass_specs.size():
			var spec: Dictionary = pass_specs[p_idx]
			var is_last: bool = bool(spec["is_last"])
			var pass_size: Vector2i = spec["out_size"]
			var is_mrt: bool = bool(spec["is_mrt"])

			var shader_src := RDShaderSource.new()
			shader_src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
			shader_src.set_stage_source(RenderingDevice.SHADER_STAGE_COMPUTE, String(spec["code"]))
			var spirv := rd.shader_compile_spirv_from_source(shader_src)
			if spirv == null or not spirv.compile_error_compute.is_empty():
				var cerr := spirv.compile_error_compute if spirv != null else "null SPIR-V"
				runtime_error = "Pass %d GLSL 450 compile error: %s" % [p_idx, cerr]
				dispose_on_render_thread()
				return

			var shader_rid := rd.shader_create_from_spirv(spirv)
			if not shader_rid.is_valid():
				runtime_error = "Pass %d shader_create_from_spirv failed" % p_idx
				dispose_on_render_thread()
				return

			var pipe_rid := rd.compute_pipeline_create(shader_rid)
			if not pipe_rid.is_valid():
				rd.free_rid(shader_rid)
				runtime_error = "Pass %d compute_pipeline_create failed" % p_idx
				dispose_on_render_thread()
				return

			var out_keys: PackedStringArray = spec["out_keys"]
			for pool_key in out_keys:
				if not _alloc_texture(pool_key, pass_size, not is_last):
					rd.free_rid(pipe_rid)
					rd.free_rid(shader_rid)
					dispose_on_render_thread()
					return
			var in_keys: PackedStringArray = spec["in_keys"]
			if is_last:
				final_target_name = out_keys[0]

			var ubo_bytes := _build_pass_ubo(pass_size, in_keys)
			var ubo_rid := rd.uniform_buffer_create(ubo_bytes.size(), ubo_bytes)
			if not ubo_rid.is_valid():
				rd.free_rid(pipe_rid)
				rd.free_rid(shader_rid)
				runtime_error = "Pass %d uniform_buffer_create failed" % p_idx
				dispose_on_render_thread()
				return
			uniform_buffers.append(ubo_rid)

			pass_pipelines.append({
				"shader_rid": shader_rid,
				"pipeline_rid": pipe_rid,
				"ubo_rid": ubo_rid,
				"in_keys": in_keys,
				"out_keys": out_keys,
				"out_size": pass_size,
				"is_mrt": is_mrt,
			})

		var final_entry: Dictionary = tex_pool[final_target_name]
		if out_tex_ref != null and not cancelled:
			call_deferred("_bind_out_tex_on_main_thread", out_tex_ref, final_entry["rid"])
		initialized = true

	func _bind_out_tex_on_main_thread(tex: Texture2DRD, rid: RID) -> void:
		if not cancelled and not disposed and tex != null and rid.is_valid():
			tex.texture_rd_rid = rid

	func _alloc_texture(key: String, sz: Vector2i, is_hdr: bool) -> bool:
		if tex_pool.has(key):
			runtime_error = "Duplicate physical RD texture '%s'" % key
			return false
		var fmt := RDTextureFormat.new()
		fmt.width = sz.x
		fmt.height = sz.y
		fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT if is_hdr else RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
		fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D
		fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
			| RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		var rid := rd.texture_create(fmt, RDTextureView.new())
		if not rid.is_valid():
			runtime_error = "Failed to allocate RDTexture '%s' (%dx%d)" % [key, sz.x, sz.y]
			return false
		tex_pool[key] = {"rid": rid, "size": sz, "is_hdr": is_hdr}
		return true

	func _build_pass_ubo(out_sz: Vector2i, in_keys: PackedStringArray) -> PackedByteArray:
		var floats := PackedFloat32Array()
		floats.resize((1 + ComputeTranspiler.MAX_BINDS) * 4)
		floats[0] = float(out_sz.x)
		floats[1] = float(out_sz.y)
		floats[2] = 1.0 / float(maxi(1, out_sz.x))
		floats[3] = 1.0 / float(maxi(1, out_sz.y))
		for i in mini(in_keys.size(), ComputeTranspiler.MAX_BINDS):
			var key := in_keys[i]
			var sz: Vector2i = input_size if key == "MAIN" else tex_pool[key]["size"]
			var base := (1 + i) * 4
			floats[base] = float(sz.x)
			floats[base + 1] = float(sz.y)
			floats[base + 2] = 1.0 / float(maxi(1, sz.x))
			floats[base + 3] = 1.0 / float(maxi(1, sz.y))
		return floats.to_byte_array()

	func dispatch_on_render_thread(in_tex_rid: RID, _source_lifetime: Texture2D) -> void:
		if disposed or not initialized or rd == null or pass_pipelines.is_empty():
			return
		var in_rd_rid := RenderingServer.texture_get_rd_texture(in_tex_rid)
		if not in_rd_rid.is_valid():
			runtime_error = "RenderingServer.texture_get_rd_texture() returned invalid RID"
			return
		if in_rd_rid != cached_in_rd_rid or cached_uniform_sets.size() != pass_pipelines.size():
			if not _rebuild_uniform_sets(in_rd_rid):
				return

		var cl := rd.compute_list_begin()
		for idx in pass_pipelines.size():
			var prec: Dictionary = pass_pipelines[idx]
			var sz: Vector2i = prec["out_size"]
			var gx := int(ceil(float(sz.x) / float(ComputeTranspiler.LOCAL_SIZE_X)))
			var gy := int(ceil(float(sz.y) / float(ComputeTranspiler.LOCAL_SIZE_Y)))
			rd.compute_list_bind_compute_pipeline(cl, prec["pipeline_rid"])
			rd.compute_list_bind_uniform_set(cl, cached_uniform_sets[idx], 0)
			rd.compute_list_dispatch(cl, maxi(1, gx), maxi(1, gy), 1)
			if idx < pass_pipelines.size() - 1:
				rd.compute_list_add_barrier(cl)
		rd.compute_list_end()
		dispatch_count += 1

	func _rebuild_uniform_sets(in_rd_rid: RID) -> bool:
		_free_cached_uniform_sets()
		for prec: Dictionary in pass_pipelines:
			var uniforms: Array[RDUniform] = []
			var u_ubo := RDUniform.new()
			u_ubo.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
			u_ubo.binding = 0
			u_ubo.add_id(prec["ubo_rid"])
			uniforms.append(u_ubo)

			var in_keys: PackedStringArray = prec["in_keys"]
			for i in in_keys.size():
				var key := in_keys[i]
				var tex_rid: RID = in_rd_rid if key == "MAIN" else tex_pool[key]["rid"]
				var u_sam := RDUniform.new()
				u_sam.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				u_sam.binding = 1 + i
				u_sam.add_id(sampler_rid)
				u_sam.add_id(tex_rid)
				uniforms.append(u_sam)

			var out_keys: PackedStringArray = prec["out_keys"]
			var out_base := 1 + in_keys.size()
			for j in out_keys.size():
				var out_rid: RID = tex_pool[out_keys[j]]["rid"]
				var u_img := RDUniform.new()
				u_img.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
				u_img.binding = out_base + j
				u_img.add_id(out_rid)
				uniforms.append(u_img)

			var uset := rd.uniform_set_create(uniforms, prec["shader_rid"], 0)
			if not uset.is_valid():
				_free_cached_uniform_sets()
				runtime_error = "uniform_set_create failed on live GPU input RID"
				return false
			cached_uniform_sets.append(uset)
		cached_in_rd_rid = in_rd_rid
		return true

	func _free_cached_uniform_sets() -> void:
		if rd != null:
			for uset: RID in cached_uniform_sets:
				# Free only sets that the device still owns. Dropping a
				# borrowed input can already invalidate its dependent sets.
				if rd.uniform_set_is_valid(uset):
					rd.free_rid(uset)
		cached_uniform_sets.clear()
		cached_in_rd_rid = RID()

	func dispose_on_render_thread() -> void:
		if disposed:
			return
		disposed = true
		initialized = false
		out_tex_ref = null
		if rd != null:
			_free_cached_uniform_sets()
			for ubo: RID in uniform_buffers:
				if ubo.is_valid():
					rd.free_rid(ubo)
			for prec: Dictionary in pass_pipelines:
				var p: RID = prec.get("pipeline_rid", RID())
				var s: RID = prec.get("shader_rid", RID())
				if p.is_valid():
					rd.free_rid(p)
				if s.is_valid():
					rd.free_rid(s)
			for k: Variant in tex_pool.keys():
				var entry: Variant = tex_pool[k]
				if entry is Dictionary and entry.has("rid"):
					var rid: RID = entry["rid"]
					if rid.is_valid():
						rd.free_rid(rid)
			if sampler_rid.is_valid():
				rd.free_rid(sampler_rid)
		rd = null
		sampler_rid = RID()
		pass_pipelines.clear()
		tex_pool.clear()
		uniform_buffers.clear()


var _state: _RenderState = null

var input_size := Vector2i(1280, 720)
var output_size := Vector2i(1280, 720)
var node_scale := 1.0
var pass_count := 0
var mrt_pass_count := 0
var total_outputs := 0
var estimated_vram_bytes := 0
var device_name := ""
var last_error := ""
var runtime_error := ""
var is_gpu_resident := false

var output_texture: Texture2DRD = null


static func _plan_texture_bindings(specs: Array) -> Array[Dictionary]:
	# Every SAVE creates a physical texture, even when a logical name repeats.
	# Resolve this pass's BINDs before publishing its new aliases. Physical
	# names are internal and cannot collide with shader names.
	var aliases := {}
	var schedule: Array[Dictionary] = []
	for p_idx in specs.size():
		var spec: Dictionary = specs[p_idx]
		var in_keys := PackedStringArray()
		for b: String in spec["bindings"]:
			in_keys.append(String(aliases.get(b, "MAIN")))
		var out_keys := PackedStringArray()
		var saves: PackedStringArray = spec["saves"]
		for j in saves.size():
			var key := "__physical_p%d_out%d" % [p_idx, j]
			out_keys.append(key)
			aliases[saves[j]] = key
		schedule.append({"in_keys": in_keys, "out_keys": out_keys})
	return schedule


static func plan_file(shader_path: String, p_input_size: Vector2i, p_scale := 1.0) -> Dictionary:
	var parsed := Parser.parse_file(shader_path)
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "code": "PARSE_ERROR", "error": String(parsed.get("error", "Parse failed"))}
	return plan_passes(parsed.get("passes", []), p_input_size, p_scale)


static func plan_passes(passes_desc: Array, p_input_size: Vector2i, p_scale := 1.0) -> Dictionary:
	if passes_desc.is_empty():
		return {"ok": false, "code": "EMPTY_PASSES", "error": "No passes to plan"}
	var in_sz := Vector2i(maxi(1, p_input_size.x), maxi(1, p_input_size.y))
	var scale := maxf(0.25, p_scale)
	var dims := {
		"MAIN": Vector2(in_sz.x, in_sz.y),
		"HOOKED": Vector2(in_sz.x, in_sz.y),
		"NATIVE": Vector2(in_sz.x, in_sz.y),
	}
	var pass_sizes: Array[Vector2i] = []
	var total_bytes := 0
	var out_sz := in_sz

	for p_idx in passes_desc.size():
		var pdesc: Dictionary = passes_desc[p_idx]
		var is_last := (p_idx == passes_desc.size() - 1)
		var w_expr := String(pdesc.get("width_expr", ""))
		var h_expr := String(pdesc.get("height_expr", ""))
		var fallback_w := float(in_sz.x) * (scale if is_last else 1.0)
		var fallback_h := float(in_sz.y) * (scale if is_last else 1.0)
		var pw := Parser.eval_dim_expr(w_expr, dims, fallback_w)
		var ph := Parser.eval_dim_expr(h_expr, dims, fallback_h)
		if is_last and scale > 1.01 and pw == in_sz.x and ph == in_sz.y:
			pw = int(round(float(in_sz.x) * scale))
			ph = int(round(float(in_sz.y) * scale))
		if scale > 1.01 and (pw > MAX_RENDER_WIDTH or ph > MAX_RENDER_HEIGHT):
			return {
				"ok": false,
				"code": "SIZE_LIMIT",
				"error": "Exact %.1fx output (%dx%d) exceeds max render size (%dx%d)" % [
					scale, pw, ph, MAX_RENDER_WIDTH, MAX_RENDER_HEIGHT
				],
			}
		var pass_sz := _clamp_size(Vector2i(pw, ph))
		pass_sizes.append(pass_sz)
		var saves := ComputeTranspiler._collect_saves(pdesc)
		var bpp := 4 if is_last else 8
		total_bytes += pass_sz.x * pass_sz.y * bpp * maxi(1, saves.size())
		for sname: String in saves:
			dims[sname] = Vector2(pass_sz.x, pass_sz.y)
			if sname == "MAIN":
				dims["HOOKED"] = Vector2(pass_sz.x, pass_sz.y)
		if is_last:
			out_sz = pass_sz

	return {
		"ok": true,
		"pass_count": passes_desc.size(),
		"pass_sizes": pass_sizes,
		"output_size": out_sz,
		"vram_bytes": total_bytes,
	}


func is_ready() -> bool:
	return _state != null and not _state.disposed and pass_count > 0 and not has_runtime_error()


func has_runtime_error() -> bool:
	return not runtime_error.is_empty() or (_state != null and not _state.runtime_error.is_empty())


func get_runtime_error() -> String:
	if not runtime_error.is_empty():
		return runtime_error
	if _state != null:
		return _state.runtime_error
	return ""


func get_dispatch_count() -> int:
	return _state.dispatch_count if _state != null else 0


func compile_file(shader_path: String, p_input_size: Vector2i, p_scale := 1.0) -> Dictionary:
	var parsed := Parser.parse_file(shader_path)
	if not bool(parsed.get("ok", false)):
		last_error = String(parsed.get("error", "Parse failed"))
		return {"ok": false, "code": "PARSE_ERROR", "error": last_error}
	return compile_passes(parsed.get("passes", []), p_input_size, p_scale)


func compile_passes(passes_desc: Array, p_input_size: Vector2i, p_scale := 1.0) -> Dictionary:
	dispose()
	last_error = ""
	runtime_error = ""
	if not RenderBackend.supports_compute():
		last_error = "Vulkan RenderingDevice compute is unavailable on active backend (%s)" % RenderBackend.get_active_backend()
		return {"ok": false, "code": "UNAVAILABLE", "error": last_error}

	var plan := plan_passes(passes_desc, p_input_size, p_scale)
	if not bool(plan.get("ok", false)):
		last_error = String(plan.get("error", "Plan failed"))
		return plan

	input_size = _clamp_size(p_input_size)
	node_scale = maxf(0.25, p_scale)
	var planned_sizes: Array = plan["pass_sizes"]
	var pass_specs: Array = []
	mrt_pass_count = 0
	total_outputs = 0

	for p_idx in passes_desc.size():
		var pdesc: Dictionary = passes_desc[p_idx]
		var is_last := (p_idx == passes_desc.size() - 1)
		var tr := ComputeTranspiler.transpile_pass(pdesc, is_last)
		if not bool(tr.get("ok", false)):
			last_error = "Pass %d compute transpile failed: %s" % [p_idx, String(tr.get("error", ""))]
			return {"ok": false, "code": "TRANSPILE_ERROR", "error": last_error}
		var saves: PackedStringArray = tr["saves"]
		var is_mrt := bool(tr.get("is_mrt", false))
		if is_mrt:
			mrt_pass_count += 1
		total_outputs += saves.size()
		pass_specs.append({
			"code": String(tr["code"]),
			"saves": saves,
			"bindings": tr["bindings"],
			"out_size": planned_sizes[p_idx],
			"is_last": is_last,
			"is_mrt": is_mrt,
		})

	var texture_schedule := _plan_texture_bindings(pass_specs)
	for p_idx in pass_specs.size():
		pass_specs[p_idx]["in_keys"] = texture_schedule[p_idx]["in_keys"]
		pass_specs[p_idx]["out_keys"] = texture_schedule[p_idx]["out_keys"]

	pass_count = pass_specs.size()
	output_size = plan["output_size"]
	estimated_vram_bytes = int(plan["vram_bytes"])
	device_name = String(RenderBackend.get_adapter_info().get("device_name", ""))
	is_gpu_resident = true

	# Allocate Texture2DRD wrapper on main thread; all RD resource creation,
	# SPIR-V compilation, and texture_rd_rid binding run strictly on the render thread.
	var out_tex := Texture2DRD.new()
	output_texture = out_tex
	var st := _RenderState.new()
	_state = st
	RenderingServer.call_on_render_thread(st.init_on_render_thread.bind(pass_specs, input_size, out_tex))

	return {
		"ok": true,
		"pass_count": pass_count,
		"mrt_pass_count": mrt_pass_count,
		"total_outputs": total_outputs,
		"output_size": output_size,
		"vram_bytes": estimated_vram_bytes,
		"device_name": device_name,
		"is_gpu_resident": true,
	}


func schedule_gpu_dispatch(in_texture: Texture2D) -> bool:
	var st := _state
	if st == null or st.disposed or pass_count <= 0 or has_runtime_error() or in_texture == null:
		return false
	var tex_rid := in_texture.get_rid()
	if not tex_rid.is_valid():
		runtime_error = "Input Texture2D RID is invalid"
		return false
	# Keep the source alive until the queued lookup and submission, not for
	# the life of the cached uniform sets.
	RenderingServer.call_on_render_thread(st.dispatch_on_render_thread.bind(tex_rid, in_texture))
	return true


static func execute_file_offline(shader_path: String, src_image: Image, p_scale := 1.0) -> Dictionary:
	## Test-only offline execution on a short-lived local RD for exact pixel-diff verification.
	if not RenderBackend.supports_compute() or src_image == null:
		return {"ok": false, "error": "Compute unavailable or null image"}
	var parsed := Parser.parse_file(shader_path)
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "error": String(parsed.get("error", "Parse failed"))}
	var passes_desc: Array = parsed.get("passes", [])
	var img := src_image
	if img.get_format() != Image.FORMAT_RGBA8:
		img = img.duplicate()
		img.convert(Image.FORMAT_RGBA8)
	var in_sz := Vector2i(img.get_width(), img.get_height())
	var plan := plan_passes(passes_desc, in_sz, p_scale)
	if not bool(plan.get("ok", false)):
		return plan

	var transpiled: Array[Dictionary] = []
	for p_idx in passes_desc.size():
		var tr := ComputeTranspiler.transpile_pass(passes_desc[p_idx], p_idx == passes_desc.size() - 1)
		if not bool(tr.get("ok", false)):
			return {"ok": false, "error": String(tr.get("error", "Transpile failed"))}
		transpiled.append(tr)
	var texture_schedule := _plan_texture_bindings(transpiled)

	# A local device belongs to its caller thread, not the global render
	# thread. Allocate, execute and free it here even with a separate renderer.
	var local_rd := RenderingServer.create_local_rendering_device()
	if local_rd == null:
		return {"ok": false, "error": "create_local_rendering_device returned null"}

	var cleanup_rids: Array[RID] = []
	var sampler_state := RDSamplerState.new()
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	var sampler_rid := local_rd.sampler_create(sampler_state)
	cleanup_rids.append(sampler_rid)

	var pool := {}
	var main_fmt := RDTextureFormat.new()
	main_fmt.width = in_sz.x
	main_fmt.height = in_sz.y
	main_fmt.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	main_fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	main_fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var main_rid := local_rd.texture_create(main_fmt, RDTextureView.new(), [img.get_data()])
	cleanup_rids.append(main_rid)
	pool["MAIN"] = {"rid": main_rid, "size": in_sz}

	var planned_sizes: Array = plan["pass_sizes"]
	var final_rid := main_rid
	var out_sz := in_sz
	var dispatches: Array[Dictionary] = []

	for p_idx in passes_desc.size():
		var is_last := (p_idx == passes_desc.size() - 1)
		var tr: Dictionary = transpiled[p_idx]

		var pass_sz: Vector2i = planned_sizes[p_idx]
		var ssrc := RDShaderSource.new()
		ssrc.language = RenderingDevice.SHADER_LANGUAGE_GLSL
		ssrc.set_stage_source(RenderingDevice.SHADER_STAGE_COMPUTE, String(tr["code"]))
		var spirv := local_rd.shader_compile_spirv_from_source(ssrc)
		if spirv == null or not spirv.compile_error_compute.is_empty():
			var cerr := spirv.compile_error_compute if spirv != null else "null SPIR-V"
			for r: RID in cleanup_rids:
				if r.is_valid():
					local_rd.free_rid(r)
			local_rd.free()
			return {"ok": false, "error": cerr}

		var sh_rid := local_rd.shader_create_from_spirv(spirv)
		var pipe_rid := local_rd.compute_pipeline_create(sh_rid)
		cleanup_rids.append(sh_rid)
		cleanup_rids.append(pipe_rid)

		var out_keys: PackedStringArray = texture_schedule[p_idx]["out_keys"]
		for key in out_keys:
			var tf := RDTextureFormat.new()
			tf.width = pass_sz.x
			tf.height = pass_sz.y
			tf.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM if is_last else RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
			tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
			tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
			var trid := local_rd.texture_create(tf, RDTextureView.new())
			cleanup_rids.append(trid)
			pool[key] = {"rid": trid, "size": pass_sz}
		var in_keys: PackedStringArray = texture_schedule[p_idx]["in_keys"]
		if is_last:
			final_rid = pool[out_keys[0]]["rid"]
			out_sz = pass_sz

		var floats := PackedFloat32Array()
		floats.resize((1 + ComputeTranspiler.MAX_BINDS) * 4)
		floats[0] = float(pass_sz.x)
		floats[1] = float(pass_sz.y)
		floats[2] = 1.0 / float(maxi(1, pass_sz.x))
		floats[3] = 1.0 / float(maxi(1, pass_sz.y))
		for i in mini(in_keys.size(), ComputeTranspiler.MAX_BINDS):
			var sz: Vector2i = pool[in_keys[i]]["size"]
			var base := (1 + i) * 4
			floats[base] = float(sz.x)
			floats[base + 1] = float(sz.y)
			floats[base + 2] = 1.0 / float(maxi(1, sz.x))
			floats[base + 3] = 1.0 / float(maxi(1, sz.y))
		var ub_bytes := floats.to_byte_array()
		var ubo_rid := local_rd.uniform_buffer_create(ub_bytes.size(), ub_bytes)
		cleanup_rids.append(ubo_rid)

		var uniforms: Array[RDUniform] = []
		var u0 := RDUniform.new()
		u0.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		u0.binding = 0
		u0.add_id(ubo_rid)
		uniforms.append(u0)
		for i in in_keys.size():
			var us := RDUniform.new()
			us.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
			us.binding = 1 + i
			us.add_id(sampler_rid)
			us.add_id(pool[in_keys[i]]["rid"])
			uniforms.append(us)
		for j in out_keys.size():
			var ui := RDUniform.new()
			ui.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
			ui.binding = 1 + in_keys.size() + j
			ui.add_id(pool[out_keys[j]]["rid"])
			uniforms.append(ui)
		var uset_rid := local_rd.uniform_set_create(uniforms, sh_rid, 0)
		cleanup_rids.append(uset_rid)
		dispatches.append({"pipe": pipe_rid, "uset": uset_rid, "size": pass_sz})

	var cl := local_rd.compute_list_begin()
	for idx in dispatches.size():
		var d: Dictionary = dispatches[idx]
		var sz: Vector2i = d["size"]
		local_rd.compute_list_bind_compute_pipeline(cl, d["pipe"])
		local_rd.compute_list_bind_uniform_set(cl, d["uset"], 0)
		local_rd.compute_list_dispatch(
			cl,
			maxi(1, int(ceil(float(sz.x) / float(ComputeTranspiler.LOCAL_SIZE_X)))),
			maxi(1, int(ceil(float(sz.y) / float(ComputeTranspiler.LOCAL_SIZE_Y)))),
			1
		)
		if idx < dispatches.size() - 1:
			local_rd.compute_list_add_barrier(cl)
	local_rd.compute_list_end()
	local_rd.submit()
	local_rd.sync()

	var out_bytes := local_rd.texture_get_data(final_rid, 0)
	var out_img := Image.create_from_data(out_sz.x, out_sz.y, false, Image.FORMAT_RGBA8, out_bytes)

	cleanup_rids.reverse()
	for r: RID in cleanup_rids:
		if r.is_valid():
			local_rd.free_rid(r)
	local_rd.free()
	return {"ok": true, "image": out_img, "output_size": out_sz, "pass_count": passes_desc.size()}


func dispose() -> void:
	if output_texture != null:
		output_texture.texture_rd_rid = RID()
		output_texture = null
	var st := _state
	_state = null
	pass_count = 0
	mrt_pass_count = 0
	total_outputs = 0
	estimated_vram_bytes = 0
	is_gpu_resident = false
	runtime_error = ""
	if st != null:
		st.cancelled = true
		RenderingServer.call_on_render_thread(st.dispose_on_render_thread)


static func _clamp_size(sz: Vector2i) -> Vector2i:
	return Vector2i(
		clampi(sz.x, 1, MAX_RENDER_WIDTH),
		clampi(sz.y, 1, MAX_RENDER_HEIGHT)
	)
