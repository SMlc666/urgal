extends SceneTree

const UrgalSiglusGodotRendererScript = preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const SiglusReferenceRenderer = preload("res://tests/siglus/siglus_reference_renderer.gd")

## Godot 4.7 runner for UrgalSiglusGodotRenderer (supports Vulkan RenderingDevice GPU
## execution via `--backend rd_vulkan` as well as headless `--backend software`).
##
## Consumes `manifest.json`, `textures_manifest.json`, `tex_*.rgba`, and
## `frame_{i}_ir.json` (Schema v1 Draw Plan) produced by `siglus_wgpu_oracle`,
## executes `UrgalSiglusGodotRenderer.execute_draw_plan(...)` on every frame,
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
	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(i: int) -> String: return String(rows[i].key)
	func get_render_ir_texture_hash(i: int) -> String: return get_render_ir_texture_key(i).substr(4)
	func get_render_ir_texture_width(i: int) -> int: return int(rows[i].width)
	func get_render_ir_texture_height(i: int) -> int: return int(rows[i].height)
	func get_render_ir_texture_rgba8(i: int) -> PackedByteArray:
		reads += 1
		return FileAccess.get_file_as_bytes(directory.path_join(String(rows[i].file)))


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
	var idx: int = 0
	while idx < user_args.size():
		var a: String = user_args[idx]
		if a == "--backend" and idx + 1 < user_args.size():
			backend_mode = user_args[idx + 1]
			idx += 2
		elif a == "--balanced-dispatch":
			balanced_dispatch = true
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

	if positional.size() < 2:
		_fail_and_quit("usage: godot --path . --script res://tools/runtime_compare/run_godot_siglus_renderer.gd -- [--backend rd_vulkan|software] [--verify-emote-gpu] [--synchronous-dispatch|--balanced-dispatch] <oracle_dir> <out_dir>")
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
				synchronous_dispatch, manifest, textures, "", -1):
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
		series_identity: String, replay_index: int) -> bool:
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
		var start_us := Time.get_ticks_usec()
		var exec_res: Dictionary = renderer.execute_draw_plan(plan)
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
