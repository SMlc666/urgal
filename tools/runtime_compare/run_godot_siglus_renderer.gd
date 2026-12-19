extends SceneTree

const UrgalSiglusGodotRendererScript = preload("res://addons/urgal_core/render/urgal_siglus_godot_renderer.gd")

## Headless Godot 4.7 runner for UrgalSiglusGodotRenderer.
##
## Consumes `manifest.json`, `textures_manifest.json`, `tex_*.rgba`, and
## `frame_{i}_ir.json` (Schema v1 Draw Plan) produced by `siglus_wgpu_oracle`,
## executes `UrgalSiglusGodotRenderer.execute_draw_plan(...)` on every frame,
## and writes Godot's rendered `frame_{i}_fb.rgba`, `frame_{i}_ir.json`, and
## `manifest.json` to the target output directory for Stage-1/2/3 comparison
## against upstream wgpu.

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


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	if user_args.size() < 2:
		_fail_and_quit("usage: godot --headless --path . --script res://tools/runtime_compare/run_godot_siglus_renderer.gd -- <oracle_dir> <out_dir>")
		return

	var oracle_dir: String = user_args[0]
	var out_dir: String = user_args[1]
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

	var renderer: Object = UrgalSiglusGodotRendererScript.new()
	for entry_var in textures:
		if typeof(entry_var) != TYPE_DICTIONARY:
			_fail_and_quit("invalid texture manifest entry")
			return
		var entry: Dictionary = entry_var
		var key: String = String(entry["key"])
		var tw: int = int(entry["width"])
		var th: int = int(entry["height"])
		var tfile: String = oracle_dir.path_join(String(entry["file"]))
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(tfile)
		var reg_res: Dictionary = renderer.register_texture(key, tw, th, bytes)
		if not bool(reg_res.get("ok", false)):
			_fail_and_quit("register_texture(%s) failed: %s" % [key, String(reg_res.get("error", ""))])
			return

	for i in range(frame_count):
		var ir_path: String = oracle_dir.path_join("frame_%d_ir.json" % i)
		var ir_text: String = FileAccess.get_file_as_string(ir_path)
		if ir_text.is_empty():
			_fail_and_quit("empty IR json at %s" % ir_path)
			return
		var raw_ir: Variant = JSON.parse_string(ir_text)
		if typeof(raw_ir) != TYPE_DICTIONARY:
			_fail_and_quit("invalid IR json at %s" % ir_path)
			return

		var plan: Dictionary = _coerce_json_ints(raw_ir)
		var exec_res: Dictionary = renderer.execute_draw_plan(plan)
		if not bool(exec_res.get("ok", false)):
			_fail_and_quit("frame %d execute_draw_plan failed: %s" % [i, String(exec_res.get("error", ""))])
			return

		var rgba: PackedByteArray = exec_res["rgba8"]
		var out_fb: FileAccess = FileAccess.open(out_dir.path_join("frame_%d_fb.rgba" % i), FileAccess.WRITE)
		if out_fb == null:
			_fail_and_quit("failed to open output framebuffer for frame %d" % i)
			return
		out_fb.store_buffer(rgba)
		out_fb.close()

		var out_ir: FileAccess = FileAccess.open(out_dir.path_join("frame_%d_ir.json" % i), FileAccess.WRITE)
		if out_ir == null:
			_fail_and_quit("failed to open output IR for frame %d" % i)
			return
		out_ir.store_string(ir_text)
		out_ir.close()

	var out_manifest_dict: Dictionary = {
		"width": width,
		"height": height,
		"frame_count": frame_count,
		"frame_indices": manifest.get("frame_indices", []),
	}
	var out_mf: FileAccess = FileAccess.open(out_dir.path_join("manifest.json"), FileAccess.WRITE)
	if out_mf == null:
		_fail_and_quit("failed to write output manifest.json")
		return
	out_mf.store_string(JSON.stringify(out_manifest_dict, "  ") + "\n")
	out_mf.close()

	print("[OK] run_godot_siglus_renderer: rendered %d frames (%dx%d) to %s" % [frame_count, width, height, out_dir])
	quit(0)
