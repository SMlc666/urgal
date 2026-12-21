class_name UrgalPostFilterChain
extends Node

## Multi-pass GPU post-processing filter chain runtime.
## Executes ordered built-in and mpv-hook multi-pass filters over SubViewports
## with RGBA16F (use_hdr_2d) intermediate buffers, explicit GPU VRAM budget
## enforcement, display-aware scaling, per-node compile/budget degradation, and
## zero-overhead pass-through when empty.

const Catalog := preload("res://addons/urgal_core/render/filters/filter_catalog.gd")
const Parser := preload("res://addons/urgal_core/render/filters/mpv_hook_parser.gd")
const Transpiler := preload("res://addons/urgal_core/render/filters/mpv_hook_transpiler.gd")
const RenderBackend := preload("res://addons/urgal_core/render/render_backend.gd")
const RdComputeFilter := preload("res://addons/urgal_core/render/filters/rd_compute_filter.gd")

const MAX_RENDER_WIDTH := 3840
const MAX_RENDER_HEIGHT := 2160
const MAX_CHAIN_NODES := 8
const DEFAULT_VRAM_BUDGET_BYTES := 192 * 1024 * 1024 # 192 MiB total RT budget

signal output_changed(status: Dictionary)

var input_texture: Texture2D = null
var input_size := Vector2i(1280, 720)
var display_size := Vector2i(1280, 720)
var output_texture: Texture2D = null
var output_size := Vector2i(1280, 720)

var vram_budget_bytes := DEFAULT_VRAM_BUDGET_BYTES
var used_vram_bytes := 0

var active_node_ids := PackedStringArray()
var compute_node_ids := PackedStringArray()
var skipped_nodes: Array[Dictionary] = []
var pass_count := 0
var execution_backend := "gles_multipass"
var prefer_vulkan_compute := true
var runtime_degraded_to_gles := false

var _chain_config: Array[Dictionary] = []
var _pass_records: Array[Dictionary] = []
var _node_records: Array[Dictionary] = []
var _compute_nodes: Array[Dictionary] = []


func _exit_tree() -> void:
	_dispose_compute_nodes()


func _process(_delta: float) -> void:
	if not _compute_nodes.is_empty():
		step_compute_nodes()


func step_compute_nodes() -> bool:
	var ran_any := false
	var failed_reason := ""
	for crec: Dictionary in _compute_nodes:
		var rd_filter: RdComputeFilter = crec.get("rd_filter")
		var in_tex: Texture2D = crec.get("in_tex")
		if rd_filter == null:
			failed_reason = "Compute filter instance missing"
			break
		if rd_filter.has_runtime_error():
			failed_reason = rd_filter.get_runtime_error()
			break
		if not rd_filter.is_ready() or in_tex == null:
			continue
		if not rd_filter.schedule_gpu_dispatch(in_tex):
			var rerr := rd_filter.get_runtime_error()
			failed_reason = rerr if not rerr.is_empty() else "GPU compute dispatch failed"
			break
		ran_any = true
	if not failed_reason.is_empty():
		push_warning("[UrgalPostFilterChain] Vulkan compute runtime failure (%s); degrading to GLES multi-pass" % failed_reason)
		prefer_vulkan_compute = false
		runtime_degraded_to_gles = true
		configure(_chain_config.duplicate(true), input_texture, input_size, display_size)
		return false
	return ran_any


static func has_enabled_nodes(chain_config: Array) -> bool:
	for item: Variant in chain_config:
		if item is Dictionary and bool((item as Dictionary).get("enabled", true)):
			return true
	return false


static func can_compile_any(chain_config: Array) -> bool:
	for item: Variant in chain_config:
		if not (item is Dictionary):
			continue
		var cfg: Dictionary = item
		if not bool(cfg.get("enabled", true)):
			continue
		var nid := String(cfg.get("id", "")).strip_edges()
		var custom_glsl := String(cfg.get("custom_glsl", ""))
		if not custom_glsl.is_empty():
			var parsed := Parser.parse(custom_glsl)
			if bool(parsed.get("ok", false)) and _can_compile_passes(parsed.get("passes", [])):
				return true
			continue
		var meta := Catalog.get_node(nid)
		if meta.is_empty():
			continue
		if String(meta.get("kind", "")) == "builtin":
			if _compile_shader(Catalog.builtin_shader_code(nid)) != null:
				return true
		else:
			var parsed := Parser.parse_file(String(meta.get("shader_path", "")))
			if bool(parsed.get("ok", false)) and _can_compile_passes(parsed.get("passes", [])):
				return true
	return false


static func _can_compile_passes(passes_desc: Array) -> bool:
	if passes_desc.is_empty():
		return false
	for p_idx in passes_desc.size():
		var tr := Transpiler.transpile_pass(passes_desc[p_idx], p_idx == passes_desc.size() - 1)
		if not bool(tr.get("ok", false)):
			return false
		if _compile_shader(String(tr.get("code", ""))) == null:
			return false
	return true


func configure(
	chain_config: Array,
	p_input_texture: Texture2D,
	p_input_size: Vector2i,
	p_display_size := Vector2i.ZERO
) -> Dictionary:
	clear()
	input_texture = p_input_texture
	input_size = Vector2i(maxi(1, p_input_size.x), maxi(1, p_input_size.y))
	display_size = Vector2i(maxi(1, p_display_size.x), maxi(1, p_display_size.y)) \
		if p_display_size.x > 0 and p_display_size.y > 0 else input_size
	output_texture = input_texture
	output_size = input_size
	_chain_config.clear()

	for item: Variant in chain_config:
		if item is Dictionary:
			_chain_config.append((item as Dictionary).duplicate(true))

	var current_tex := input_texture
	var current_size := input_size
	var active_count := 0

	for idx in _chain_config.size():
		var cfg: Dictionary = _chain_config[idx]
		if not bool(cfg.get("enabled", true)):
			continue
		var nid := String(cfg.get("id", "")).strip_edges()
		if active_count >= MAX_CHAIN_NODES:
			var reason := "Chain depth limit (%d) exceeded" % MAX_CHAIN_NODES
			skipped_nodes.append({"id": nid, "index": idx, "reason": reason, "code": "CHAIN_LIMIT"})
			push_warning("[UrgalPostFilterChain] Skipped filter '%s': %s" % [nid, reason])
			continue

		var remaining_budget := (vram_budget_bytes - used_vram_bytes) if vram_budget_bytes > 0 else -1
		var built := _build_node(idx, cfg, current_tex, current_size, remaining_budget)
		if not bool(built.get("ok", false)):
			var reason := String(built.get("error", "Shader build failed"))
			var code := String(built.get("code", "COMPILE_ERROR"))
			skipped_nodes.append({"id": nid, "index": idx, "reason": reason, "code": code})
			push_warning("[UrgalPostFilterChain] Skipped filter '%s': %s" % [nid, reason])
			continue

		var node_bytes := int(built.get("vram_bytes", 0))
		if vram_budget_bytes > 0 and used_vram_bytes + node_bytes > vram_budget_bytes:
			_free_temp_records(built.get("passes", []))
			if built.has("rd_filter") and built["rd_filter"] != null:
				built["rd_filter"].dispose()
			var reason := "GPU VRAM budget exceeded (need %.1f MiB, remaining %.1f MiB)" % [
				float(node_bytes) / 1048576.0,
				float(maxi(0, vram_budget_bytes - used_vram_bytes)) / 1048576.0,
			]
			skipped_nodes.append({"id": nid, "index": idx, "reason": reason, "code": "VRAM_BUDGET"})
			push_warning("[UrgalPostFilterChain] Skipped filter '%s': %s" % [nid, reason])
			continue

		var is_compute := bool(built.get("is_compute", false))
		var committed: Array = built.get("passes", [])
		if is_compute:
			var rd_filter: RdComputeFilter = built["rd_filter"]
			_compute_nodes.append({
				"index": idx,
				"id": nid,
				"rd_filter": rd_filter,
				"in_tex": current_tex,
				"shader_path": String(built.get("shader_path", "")),
				"scale": float(built.get("scale", 1.0)),
			})
			compute_node_ids.append(nid)
			pass_count += rd_filter.pass_count
		else:
			for rec: Dictionary in committed:
				var vp: SubViewport = rec["vp"]
				add_child(vp)
				_pass_records.append(rec)
			pass_count += committed.size()
		_node_records.append({
			"index": idx,
			"id": nid,
			"is_compute": is_compute,
			"rd_filter": built.get("rd_filter"),
			"shader_path": String(built.get("shader_path", "")),
			"passes": committed,
			"scale": float(built.get("scale", 1.0)),
			"scale_to_display": bool(built.get("scale_to_display", false)),
			"vram_bytes": node_bytes,
		})
		used_vram_bytes += node_bytes
		active_count += 1
		active_node_ids.append(nid)
		current_tex = built["out_tex"]
		current_size = built["out_size"]

	execution_backend = "vulkan_compute" if not compute_node_ids.is_empty() else "gles_multipass"
	set_process(not _compute_nodes.is_empty())
	output_texture = current_tex if current_tex != null else input_texture
	output_size = current_size
	var st := get_status()
	output_changed.emit(st)
	return st


func set_input(p_input_texture: Texture2D, p_input_size: Vector2i, p_display_size := Vector2i.ZERO) -> void:
	var next_in_size := Vector2i(maxi(1, p_input_size.x), maxi(1, p_input_size.y))
	var next_disp_size := Vector2i(maxi(1, p_display_size.x), maxi(1, p_display_size.y)) 		if p_display_size.x > 0 and p_display_size.y > 0 else next_in_size
	if _chain_config.is_empty():
		input_texture = p_input_texture
		input_size = next_in_size
		display_size = next_disp_size
		output_texture = input_texture
		output_size = input_size
		return
	var size_changed := (next_in_size != input_size) or (next_disp_size != display_size)
	input_texture = p_input_texture
	input_size = next_in_size
	display_size = next_disp_size
	if size_changed:
		configure(_chain_config.duplicate(true), input_texture, input_size, display_size)
		return
	if _pass_records.is_empty() and _compute_nodes.is_empty():
		output_texture = input_texture
		output_size = input_size
		return
	_rebind_all_sizes_and_textures()
	output_changed.emit(get_status())


func update_node_params(chain_index: int, params: Dictionary) -> void:
	if chain_index >= 0 and chain_index < _chain_config.size():
		var cfg_params: Dictionary = _chain_config[chain_index].get("params", {}) if _chain_config[chain_index].get("params") is Dictionary else {}
		for k: String in params.keys():
			cfg_params[k] = clampf(float(params[k]), 1.0, 2.0) if k == "scale" else float(params[k])
		_chain_config[chain_index]["params"] = cfg_params
	if params.has("scale"):
		configure(_chain_config.duplicate(true), input_texture, input_size, display_size)
		return
	for nrec: Dictionary in _node_records:
		if int(nrec.get("index", -1)) != chain_index:
			continue
		var passes: Array = nrec.get("passes", [])
		for rec: Dictionary in passes:
			var mat: ShaderMaterial = rec.get("mat")
			if mat == null:
				continue
			for k: String in params.keys():
				if k != "scale":
					mat.set_shader_parameter(k, float(params[k]))


func get_status() -> Dictionary:
	return {
		"active_nodes": active_node_ids.duplicate(),
		"compute_nodes": compute_node_ids.duplicate(),
		"skipped_nodes": skipped_nodes.duplicate(true),
		"pass_count": pass_count,
		"execution_backend": execution_backend,
		"render_backend": RenderBackend.get_active_backend(),
		"runtime_degraded_to_gles": runtime_degraded_to_gles,
		"output_size": output_size,
		"display_size": display_size,
		"used_vram_bytes": used_vram_bytes,
		"vram_budget_bytes": vram_budget_bytes,
		"has_active_filters": not active_node_ids.is_empty(),
	}


func clear() -> void:
	for rec: Dictionary in _pass_records:
		var vp: Variant = rec.get("vp")
		if vp is Node and is_instance_valid(vp):
			var vp_node: Node = vp
			if vp_node.get_parent() != null:
				vp_node.get_parent().remove_child(vp_node)
			vp_node.queue_free()
	_dispose_compute_nodes()
	_pass_records.clear()
	_node_records.clear()
	active_node_ids = PackedStringArray()
	compute_node_ids = PackedStringArray()
	skipped_nodes.clear()
	pass_count = 0
	used_vram_bytes = 0
	execution_backend = "gles_multipass"
	set_process(false)
	output_texture = input_texture
	output_size = input_size


func _dispose_compute_nodes() -> void:
	for crec: Dictionary in _compute_nodes:
		var rd_filter: Variant = crec.get("rd_filter")
		if rd_filter != null and rd_filter.has_method("dispose"):
			rd_filter.dispose()
	_compute_nodes.clear()


func _compute_builtin_out_size(in_size: Vector2i, node_scale: float, scale_to_display: bool) -> Vector2i:
	var target_w := int(round(float(in_size.x) * node_scale))
	var target_h := int(round(float(in_size.y) * node_scale))
	if scale_to_display and display_size.x > target_w and display_size.y > target_h:
		target_w = display_size.x
		target_h = display_size.y
	return _clamp_size(Vector2i(target_w, target_h))


func _build_node(chain_index: int, cfg: Dictionary, node_in_tex: Texture2D, node_in_size: Vector2i, remaining_budget := -1) -> Dictionary:
	var nid := String(cfg.get("id", "")).strip_edges()
	var custom_glsl := String(cfg.get("custom_glsl", ""))
	var meta := Catalog.get_node(nid) if custom_glsl.is_empty() else {
		"id": nid if not nid.is_empty() else "custom_%d" % chain_index,
		"kind": "mpv_hook",
		"scale": float(cfg.get("scale", 1.0)),
		"scale_to_display": false,
		"params": [],
	}
	if meta.is_empty():
		return {"ok": false, "error": "Unknown filter node id: %s" % nid, "code": "UNKNOWN_NODE"}

	var kind := String(meta.get("kind", ""))
	var user_params: Dictionary = cfg.get("params", {}) if cfg.get("params") is Dictionary else {}
	var base_scale := float(meta.get("scale", 1.0))
	var node_scale := maxf(0.25, float(user_params.get("scale", base_scale)))
	var scale_to_display := bool(meta.get("scale_to_display", false))

	if kind == "builtin":
		var code := Catalog.builtin_shader_code(nid)
		if code.is_empty():
			return {"ok": false, "error": "Missing built-in shader code for %s" % nid, "code": "MISSING_SHADER"}
		var sh := _compile_shader(code)
		if sh == null:
			return {"ok": false, "error": "Built-in shader failed to compile: %s" % nid, "code": "COMPILE_ERROR"}
		var out_sz := _compute_builtin_out_size(node_in_size, node_scale, scale_to_display)
		var est_bytes := _estimate_pass_bytes(out_sz, false)
		if remaining_budget >= 0 and est_bytes > remaining_budget:
			return {
				"ok": false,
				"error": "GPU VRAM budget exceeded (need %.1f MiB, remaining %.1f MiB)" % [
					float(est_bytes) / 1048576.0, float(maxi(0, remaining_budget)) / 1048576.0
				],
				"code": "VRAM_BUDGET",
			}
		var rec := _make_pass_record(sh, out_sz, false, PackedStringArray(["MAIN"]), "", "", "", node_scale, true)
		_apply_pass_bindings(rec, {"MAIN": node_in_tex}, {"MAIN": Vector2(node_in_size)})
		var defaults := Catalog.default_params_for(nid)
		for k: String in defaults.keys():
			if k != "scale":
				rec["mat"].set_shader_parameter(k, float(user_params.get(k, defaults[k])))
		return {
			"ok": true,
			"passes": [rec],
			"out_tex": rec["vp"].get_texture(),
			"out_size": out_sz,
			"scale": node_scale,
			"scale_to_display": scale_to_display,
			"vram_bytes": _estimate_pass_bytes(out_sz, false),
		}

	# Vulkan RenderingDevice Compute / MRT GPU-resident path (Plan-Before-Allocate)
	if prefer_vulkan_compute and custom_glsl.is_empty() and bool(meta.get("compute_eligible", false)) and RenderBackend.supports_compute():
		var mrt_path := String(meta.get("mrt_shader_path", ""))
		var compute_path := mrt_path if (not mrt_path.is_empty() and FileAccess.file_exists(mrt_path)) else String(meta.get("shader_path", ""))
		var plan := RdComputeFilter.plan_file(compute_path, node_in_size, node_scale)
		if not bool(plan.get("ok", false)):
			if String(plan.get("code", "")) == "SIZE_LIMIT":
				return plan
		else:
			var planned_vram := int(plan.get("vram_bytes", 0))
			if remaining_budget >= 0 and planned_vram > remaining_budget:
				return {
					"ok": false,
					"error": "GPU VRAM budget exceeded (need %.1f MiB, remaining %.1f MiB)" % [
						float(planned_vram) / 1048576.0, float(maxi(0, remaining_budget)) / 1048576.0
					],
					"code": "VRAM_BUDGET",
				}
			var rd_filter := RdComputeFilter.new()
			var rd_res := rd_filter.compile_file(compute_path, node_in_size, node_scale)
			if bool(rd_res.get("ok", false)):
				return {
					"ok": true,
					"is_compute": true,
					"rd_filter": rd_filter,
					"shader_path": compute_path,
					"passes": [],
					"out_tex": rd_filter.output_texture,
					"out_size": rd_filter.output_size,
					"scale": node_scale,
					"scale_to_display": false,
					"vram_bytes": rd_filter.estimated_vram_bytes,
				}
			push_warning("[UrgalPostFilterChain] Compute path failed for '%s', falling back to GLES multi-pass: %s" % [nid, String(rd_res.get("error", ""))])

	# mpv-hook multi-pass shader (GLES3 single-output path or custom GLSL)
	var parsed := Parser.parse(custom_glsl) if not custom_glsl.is_empty() else Parser.parse_file(String(meta.get("shader_path", "")))
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "error": String(parsed.get("error", "mpv-hook parse error")), "code": "PARSE_ERROR"}

	var passes_desc: Array = parsed.get("passes", [])
	var plan_dim_map: Dictionary = {"MAIN": Vector2(node_in_size)}
	var planned_sizes: Array[Vector2i] = []
	var planned_bytes := 0
	for p_idx in passes_desc.size():
		var pdesc: Dictionary = passes_desc[p_idx]
		var is_last := (p_idx == passes_desc.size() - 1)
		var w_expr := String(pdesc.get("width_expr", ""))
		var h_expr := String(pdesc.get("height_expr", ""))
		var pass_w := Parser.eval_dim_expr(w_expr, plan_dim_map, float(node_in_size.x))
		var pass_h := Parser.eval_dim_expr(h_expr, plan_dim_map, float(node_in_size.y))
		if is_last and node_scale > 1.01 and pass_w == node_in_size.x and pass_h == node_in_size.y:
			pass_w = int(round(float(node_in_size.x) * node_scale))
			pass_h = int(round(float(node_in_size.y) * node_scale))
		if node_scale > 1.01 and (pass_w > MAX_RENDER_WIDTH or pass_h > MAX_RENDER_HEIGHT):
			return {
				"ok": false,
				"error": "Exact %.1fx output (%dx%d) exceeds max render size (%dx%d)" % [
					node_scale, pass_w, pass_h, MAX_RENDER_WIDTH, MAX_RENDER_HEIGHT
				],
				"code": "SIZE_LIMIT",
			}
		var pass_sz := _clamp_size(Vector2i(pass_w, pass_h))
		planned_sizes.append(pass_sz)
		planned_bytes += _estimate_pass_bytes(pass_sz, not is_last)
		var save_name := String(pdesc.get("save", "")).strip_edges()
		if save_name.is_empty() or save_name == "MAIN" or save_name == "HOOKED":
			plan_dim_map["MAIN"] = Vector2(pass_sz)
		else:
			plan_dim_map[save_name] = Vector2(pass_sz)
	if remaining_budget >= 0 and planned_bytes > remaining_budget:
		return {
			"ok": false,
			"error": "GPU VRAM budget exceeded (need %.1f MiB, remaining %.1f MiB)" % [
				float(planned_bytes) / 1048576.0, float(maxi(0, remaining_budget)) / 1048576.0
			],
			"code": "VRAM_BUDGET",
		}
	var temp_records: Array[Dictionary] = []
	var tex_map: Dictionary = {"MAIN": node_in_tex}
	var dim_map: Dictionary = {"MAIN": Vector2(node_in_size)}
	var last_tex := node_in_tex
	var last_size := node_in_size
	var total_bytes := 0

	for p_idx in passes_desc.size():
		var pdesc: Dictionary = passes_desc[p_idx]
		var is_last := (p_idx == passes_desc.size() - 1)
		var tr := Transpiler.transpile_pass(pdesc, is_last)
		if not bool(tr.get("ok", false)):
			_free_temp_records(temp_records)
			return {"ok": false, "error": "Transpile failed on pass %d: %s" % [p_idx, String(tr.get("error", ""))], "code": "TRANSPILE_ERROR"}

		var sh := _compile_shader(String(tr.get("code", "")))
		if sh == null:
			_free_temp_records(temp_records)
			return {"ok": false, "error": "Shader compile failed on pass %d (%s)" % [p_idx, String(pdesc.get("desc", ""))], "code": "COMPILE_ERROR"}

		var w_expr := String(pdesc.get("width_expr", ""))
		var h_expr := String(pdesc.get("height_expr", ""))
		var pass_sz := planned_sizes[p_idx]

		var bindings: PackedStringArray = tr.get("bindings", PackedStringArray(["MAIN"]))
		var save_name := String(pdesc.get("save", "")).strip_edges()
		var use_hdr := not is_last
		total_bytes += _estimate_pass_bytes(pass_sz, use_hdr)

		var rec := _make_pass_record(sh, pass_sz, use_hdr, bindings, save_name, w_expr, h_expr, node_scale, is_last)
		_apply_pass_bindings(rec, tex_map, dim_map)
		temp_records.append(rec)

		var out_vp: SubViewport = rec["vp"]
		var pass_tex := out_vp.get_texture()
		if save_name.is_empty() or save_name == "MAIN" or save_name == "HOOKED":
			tex_map["MAIN"] = pass_tex
			dim_map["MAIN"] = Vector2(pass_sz)
		else:
			tex_map[save_name] = pass_tex
			dim_map[save_name] = Vector2(pass_sz)
		last_tex = pass_tex
		last_size = pass_sz

	return {
		"ok": true,
		"passes": temp_records,
		"out_tex": last_tex,
		"out_size": last_size,
		"scale": node_scale,
		"scale_to_display": false,
		"vram_bytes": total_bytes,
	}


func _rebind_all_sizes_and_textures() -> void:
	var current_tex := input_texture
	var current_size := input_size
	used_vram_bytes = 0

	for nrec: Dictionary in _node_records:
		if bool(nrec.get("is_compute", false)):
			var rd_filter: RdComputeFilter = nrec.get("rd_filter")
			if rd_filter != null:
				for crec: Dictionary in _compute_nodes:
					if crec.get("rd_filter") == rd_filter:
						crec["in_tex"] = current_tex
				used_vram_bytes += rd_filter.estimated_vram_bytes
				current_tex = rd_filter.output_texture
				current_size = rd_filter.output_size
			continue
		var passes: Array = nrec.get("passes", [])
		var node_scale := float(nrec.get("scale", 1.0))
		var scale_to_display := bool(nrec.get("scale_to_display", false))
		var tex_map: Dictionary = {"MAIN": current_tex}
		var dim_map: Dictionary = {"MAIN": Vector2(current_size)}
		var last_tex := current_tex
		var last_size := current_size
		var node_bytes := 0

		for rec_var: Variant in passes:
			var rec: Dictionary = rec_var
			var is_last := bool(rec.get("is_last", false))
			var w_expr := String(rec.get("width_expr", ""))
			var h_expr := String(rec.get("height_expr", ""))
			var pass_sz: Vector2i
			if passes.size() == 1 and w_expr.is_empty() and h_expr.is_empty():
				pass_sz = _compute_builtin_out_size(current_size, node_scale, scale_to_display)
			else:
				var pass_w := Parser.eval_dim_expr(w_expr, dim_map, float(current_size.x))
				var pass_h := Parser.eval_dim_expr(h_expr, dim_map, float(current_size.y))
				if is_last and node_scale > 1.01 and pass_w == current_size.x and pass_h == current_size.y:
					pass_w = int(round(float(current_size.x) * node_scale))
					pass_h = int(round(float(current_size.y) * node_scale))
				pass_sz = _clamp_size(Vector2i(pass_w, pass_h))
			var vp: SubViewport = rec["vp"]
			var rect: ColorRect = rec["rect"]
			vp.size = pass_sz
			rect.size = Vector2(pass_sz)
			node_bytes += _estimate_pass_bytes(pass_sz, vp.use_hdr_2d)
			_apply_pass_bindings(rec, tex_map, dim_map)
			var pass_tex := vp.get_texture()
			var save_name := String(rec.get("save", ""))
			if save_name.is_empty() or save_name == "MAIN" or save_name == "HOOKED":
				tex_map["MAIN"] = pass_tex
				dim_map["MAIN"] = Vector2(pass_sz)
			else:
				tex_map[save_name] = pass_tex
				dim_map[save_name] = Vector2(pass_sz)
			last_tex = pass_tex
			last_size = pass_sz

		nrec["vram_bytes"] = node_bytes
		used_vram_bytes += node_bytes
		current_tex = last_tex
		current_size = last_size

	output_texture = current_tex if current_tex != null else input_texture
	output_size = current_size


static func _estimate_pass_bytes(sz: Vector2i, use_hdr: bool) -> int:
	# RGBA16F = 8 bytes/px, RGBA8 = 4 bytes/px
	var bpp := 8 if use_hdr else 4
	return maxi(1, sz.x) * maxi(1, sz.y) * bpp


static func _make_pass_record(
	sh: Shader,
	pass_sz: Vector2i,
	use_hdr: bool,
	bindings: PackedStringArray,
	save_name: String,
	width_expr: String,
	height_expr: String,
	node_scale: float,
	is_last: bool
) -> Dictionary:
	var vp := SubViewport.new()
	vp.size = pass_sz
	vp.use_hdr_2d = use_hdr
	vp.transparent_bg = false
	vp.disable_3d = true
	vp.handle_input_locally = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER

	var mat := ShaderMaterial.new()
	mat.shader = sh

	var rect := ColorRect.new()
	rect.position = Vector2.ZERO
	rect.size = Vector2(pass_sz)
	rect.color = Color.WHITE
	rect.material = mat
	vp.add_child(rect)

	return {
		"vp": vp,
		"rect": rect,
		"mat": mat,
		"bindings": bindings,
		"save": save_name,
		"width_expr": width_expr,
		"height_expr": height_expr,
		"scale": node_scale,
		"is_last": is_last,
	}


static func _apply_pass_bindings(rec: Dictionary, tex_map: Dictionary, dim_map: Dictionary) -> void:
	var mat: ShaderMaterial = rec["mat"]
	var bindings: PackedStringArray = rec["bindings"]
	for bname: String in bindings:
		var tex: Texture2D = tex_map.get(bname, tex_map.get("MAIN"))
		var dim: Vector2 = dim_map.get(bname, dim_map.get("MAIN", Vector2(1280.0, 720.0)))
		var sx := maxf(1.0, dim.x)
		var sy := maxf(1.0, dim.y)
		if tex != null:
			mat.set_shader_parameter("u_tex_%s" % bname, tex)
		mat.set_shader_parameter("u_size_%s" % bname, Vector2(sx, sy))
		mat.set_shader_parameter("u_pt_%s" % bname, Vector2(1.0 / sx, 1.0 / sy))


static func _compile_shader(code: String) -> Shader:
	if code.strip_edges().is_empty():
		return null
	var sh := Shader.new()
	sh.code = code
	if sh.get_shader_uniform_list().is_empty():
		return null
	return sh


static func _free_temp_records(records: Array) -> void:
	for rec: Dictionary in records:
		var vp: Variant = rec.get("vp")
		if vp is Node and is_instance_valid(vp):
			(vp as Node).free()


static func _clamp_size(sz: Vector2i) -> Vector2i:
	return Vector2i(
		clampi(sz.x, 1, MAX_RENDER_WIDTH),
		clampi(sz.y, 1, MAX_RENDER_HEIGHT)
	)
