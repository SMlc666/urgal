class_name UrgalPostFilterChain
extends Node

## Multi-pass GPU post-processing filter chain runtime.
## Executes ordered built-in and mpv-hook multi-pass filters over SubViewports
## with RGBA16F (use_hdr_2d) intermediate buffers, per-node compile-error
## degradation, and zero-overhead pass-through when empty.

const Catalog := preload("res://addons/urgal_core/render/filters/filter_catalog.gd")
const Parser := preload("res://addons/urgal_core/render/filters/mpv_hook_parser.gd")
const Transpiler := preload("res://addons/urgal_core/render/filters/mpv_hook_transpiler.gd")

const MAX_RENDER_WIDTH := 3840
const MAX_RENDER_HEIGHT := 2160

var input_texture: Texture2D = null
var input_size := Vector2i(1280, 720)
var output_texture: Texture2D = null
var output_size := Vector2i(1280, 720)

var active_node_ids := PackedStringArray()
var skipped_nodes: Array[Dictionary] = []
var pass_count := 0

var _chain_config: Array[Dictionary] = []
var _pass_records: Array[Dictionary] = []
var _node_records: Array[Dictionary] = []


func configure(chain_config: Array, p_input_texture: Texture2D, p_input_size: Vector2i) -> Dictionary:
	clear()
	input_texture = p_input_texture
	input_size = Vector2i(maxi(1, p_input_size.x), maxi(1, p_input_size.y))
	output_texture = input_texture
	output_size = input_size
	_chain_config.clear()

	for item: Variant in chain_config:
		if item is Dictionary:
			_chain_config.append((item as Dictionary).duplicate(true))

	var current_tex := input_texture
	var current_size := input_size

	for idx in _chain_config.size():
		var cfg: Dictionary = _chain_config[idx]
		if not bool(cfg.get("enabled", true)):
			continue
		var nid := String(cfg.get("id", "")).strip_edges()
		var built := _build_node(idx, cfg, current_tex, current_size)
		if not bool(built.get("ok", false)):
			var reason := String(built.get("error", "Shader build failed"))
			skipped_nodes.append({"id": nid, "index": idx, "reason": reason})
			push_warning("[UrgalPostFilterChain] Skipped filter '%s': %s" % [nid, reason])
			continue

		var committed: Array = built["passes"]
		for rec: Dictionary in committed:
			var vp: SubViewport = rec["vp"]
			add_child(vp)
			_pass_records.append(rec)
		_node_records.append({
			"index": idx,
			"id": nid,
			"passes": committed,
			"scale": float(built.get("scale", 1.0)),
		})
		active_node_ids.append(nid)
		current_tex = built["out_tex"]
		current_size = built["out_size"]

	pass_count = _pass_records.size()
	output_texture = current_tex if current_tex != null else input_texture
	output_size = current_size
	return get_status()


func set_input(p_input_texture: Texture2D, p_input_size: Vector2i) -> void:
	input_texture = p_input_texture
	input_size = Vector2i(maxi(1, p_input_size.x), maxi(1, p_input_size.y))
	if _pass_records.is_empty():
		output_texture = input_texture
		output_size = input_size
		return
	_rebind_all_sizes_and_textures()


func update_node_params(chain_index: int, params: Dictionary) -> void:
	for nrec: Dictionary in _node_records:
		if int(nrec.get("index", -1)) != chain_index:
			continue
		var passes: Array = nrec.get("passes", [])
		for rec: Dictionary in passes:
			var mat: ShaderMaterial = rec.get("mat")
			if mat == null:
				continue
			for k: String in params.keys():
				mat.set_shader_parameter(k, float(params[k]))


func get_status() -> Dictionary:
	return {
		"active_nodes": active_node_ids.duplicate(),
		"skipped_nodes": skipped_nodes.duplicate(true),
		"pass_count": pass_count,
		"output_size": output_size,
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
	_pass_records.clear()
	_node_records.clear()
	active_node_ids = PackedStringArray()
	skipped_nodes.clear()
	pass_count = 0
	output_texture = input_texture
	output_size = input_size


func _build_node(chain_index: int, cfg: Dictionary, node_in_tex: Texture2D, node_in_size: Vector2i) -> Dictionary:
	var nid := String(cfg.get("id", "")).strip_edges()
	var custom_glsl := String(cfg.get("custom_glsl", ""))
	var meta := Catalog.get_node(nid) if custom_glsl.is_empty() else {
		"id": nid if not nid.is_empty() else "custom_%d" % chain_index,
		"kind": "mpv_hook",
		"scale": float(cfg.get("scale", 1.0)),
		"params": [],
	}
	if meta.is_empty():
		return {"ok": false, "error": "Unknown filter node id: %s" % nid}

	var kind := String(meta.get("kind", ""))
	var node_scale := maxf(0.25, float(meta.get("scale", 1.0)))
	var user_params: Dictionary = cfg.get("params", {}) if cfg.get("params") is Dictionary else {}

	if kind == "builtin":
		var code := Catalog.builtin_shader_code(nid)
		if code.is_empty():
			return {"ok": false, "error": "Missing built-in shader code for %s" % nid}
		var sh := _compile_shader(code)
		if sh == null:
			return {"ok": false, "error": "Built-in shader failed to compile: %s" % nid}
		var out_sz := _clamp_size(Vector2i(
			int(round(float(node_in_size.x) * node_scale)),
			int(round(float(node_in_size.y) * node_scale))
		))
		var rec := _make_pass_record(sh, out_sz, false, PackedStringArray(["MAIN"]), "", "", "", node_scale, true)
		_apply_pass_bindings(rec, {"MAIN": node_in_tex}, {"MAIN": Vector2(node_in_size)})
		var defaults := Catalog.default_params_for(nid)
		for k: String in defaults.keys():
			rec["mat"].set_shader_parameter(k, float(user_params.get(k, defaults[k])))
		return {
			"ok": true,
			"passes": [rec],
			"out_tex": rec["vp"].get_texture(),
			"out_size": out_sz,
			"scale": node_scale,
		}

	# mpv-hook multi-pass shader (bundled or custom)
	var parsed := Parser.parse(custom_glsl) if not custom_glsl.is_empty() else Parser.parse_file(String(meta.get("shader_path", "")))
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "error": String(parsed.get("error", "mpv-hook parse error"))}

	var passes_desc: Array = parsed.get("passes", [])
	var temp_records: Array[Dictionary] = []
	var tex_map: Dictionary = {"MAIN": node_in_tex}
	var dim_map: Dictionary = {"MAIN": Vector2(node_in_size)}
	var last_tex := node_in_tex
	var last_size := node_in_size

	for p_idx in passes_desc.size():
		var pdesc: Dictionary = passes_desc[p_idx]
		var is_last := (p_idx == passes_desc.size() - 1)
		var tr := Transpiler.transpile_pass(pdesc, is_last)
		if not bool(tr.get("ok", false)):
			_free_temp_records(temp_records)
			return {"ok": false, "error": "Transpile failed on pass %d: %s" % [p_idx, String(tr.get("error", ""))]}

		var sh := _compile_shader(String(tr.get("code", "")))
		if sh == null:
			_free_temp_records(temp_records)
			return {"ok": false, "error": "Shader compile failed on pass %d (%s)" % [p_idx, String(pdesc.get("desc", ""))]}

		var w_expr := String(pdesc.get("width_expr", ""))
		var h_expr := String(pdesc.get("height_expr", ""))
		var pass_w := Parser.eval_dim_expr(w_expr, dim_map, float(node_in_size.x))
		var pass_h := Parser.eval_dim_expr(h_expr, dim_map, float(node_in_size.y))
		# For 2X super-resolution shaders (e.g. VN-SR GLES target where the final
		# subpixel shuffle pass specifies MAIN.w/MAIN.h), scale the final pass by node_scale.
		if is_last and node_scale > 1.01 and pass_w == node_in_size.x and pass_h == node_in_size.y:
			pass_w = int(round(float(node_in_size.x) * node_scale))
			pass_h = int(round(float(node_in_size.y) * node_scale))
		var pass_sz := _clamp_size(Vector2i(pass_w, pass_h))

		var bindings: PackedStringArray = tr.get("bindings", PackedStringArray(["MAIN"]))
		var save_name := String(pdesc.get("save", "")).strip_edges()
		var use_hdr := not is_last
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
	}


func _rebind_all_sizes_and_textures() -> void:
	var current_tex := input_texture
	var current_size := input_size

	for nrec: Dictionary in _node_records:
		var passes: Array = nrec.get("passes", [])
		var node_scale := float(nrec.get("scale", 1.0))
		var tex_map: Dictionary = {"MAIN": current_tex}
		var dim_map: Dictionary = {"MAIN": Vector2(current_size)}
		var last_tex := current_tex
		var last_size := current_size

		for rec_var: Variant in passes:
			var rec: Dictionary = rec_var
			var is_last := bool(rec.get("is_last", false))
			var w_expr := String(rec.get("width_expr", ""))
			var h_expr := String(rec.get("height_expr", ""))
			var pass_w := Parser.eval_dim_expr(w_expr, dim_map, float(current_size.x))
			var pass_h := Parser.eval_dim_expr(h_expr, dim_map, float(current_size.y))
			if is_last and node_scale > 1.01 and pass_w == current_size.x and pass_h == current_size.y:
				pass_w = int(round(float(current_size.x) * node_scale))
				pass_h = int(round(float(current_size.y) * node_scale))
			var pass_sz := _clamp_size(Vector2i(pass_w, pass_h))
			var vp: SubViewport = rec["vp"]
			var rect: ColorRect = rec["rect"]
			vp.size = pass_sz
			rect.size = Vector2(pass_sz)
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

		current_tex = last_tex
		current_size = last_size

	output_texture = current_tex if current_tex != null else input_texture
	output_size = current_size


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
	# In Godot 4, a shader with compile errors exposes an empty uniform list.
	if sh.get_shader_uniform_list().is_empty():
		return null
	return sh


static func _free_temp_records(records: Array[Dictionary]) -> void:
	for rec: Dictionary in records:
		var vp: Variant = rec.get("vp")
		if vp is Node and is_instance_valid(vp):
			(vp as Node).free()


static func _clamp_size(sz: Vector2i) -> Vector2i:
	return Vector2i(
		clampi(sz.x, 1, MAX_RENDER_WIDTH),
		clampi(sz.y, 1, MAX_RENDER_HEIGHT)
	)
