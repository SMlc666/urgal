extends SceneTree

func _base_sprite() -> Dictionary:
	return {
		"sorter_order": 0,
		"sorter_layer": 10,
		"visible": true,
		"image_key": "bg_001.g00",
		"fit": "PixelRect",
		"size_mode": "Intrinsic",
		"blend": "Normal",
		"x": 16,
		"y": 32,
		"alpha": 255,
		"tr": 255,
	}

func _assert_all_commands_valid(plan: Dictionary, label: String) -> void:
	var passes: Array = plan["passes"]
	for pi in range(passes.size()):
		var p: Dictionary = passes[pi]
		var cmds: Array = p["commands"]
		for ci in range(cmds.size()):
			var res: Dictionary = UrgalRenderIR.validate_draw_command(cmds[ci], "%s.passes[%d].commands[%d]" % [label, pi, ci])
			assert(res.ok, "validate_draw_command failed on %s: %s" % [label, str(res.get("error", ""))])

func _initialize() -> void:
	print("=== Urgal Render IR Schema v1 & Draw-Plan Determinism Test ===")

	# 0. Defaults aligned with siglus_rs/crates/siglus_scene_vm/src/layer.rs
	var def_res: Dictionary = UrgalRenderIR.validate_render_sprite({})
	assert(def_res.ok, "Empty sprite dict should validate with defaults")
	var def_norm: Dictionary = def_res["normalized"]
	assert(def_norm["visible"] == false, "Default visible must be false (siglus_rs layer.rs)")
	assert(def_norm["fog_far"] == 0.0, "Default fog_far must be 0.0 (siglus_rs layer.rs)")
	assert(def_norm["camera_eye"] == [0.0, 0.0, -1000.0], "Default camera_eye mismatch")
	assert(def_norm["view_angle_deg"] == 45.0, "Default view_angle_deg mismatch")
	assert(def_norm["light_no"] == -1, "Default light_no must be -1")
	assert(def_norm["world_no"] == -1, "Default world_no must be -1")
	assert(def_norm["billboard"] == false, "Default billboard must be false")
	assert(def_norm["shading_type"] == "None", "Default shading_type must be None")
	assert(def_norm["shader_option"] == 0, "Default shader_option must be 0")

	# 1. Exhaustive valid enums: 6 SpriteBlend, 2 SpriteFit, 2 SpriteSizeMode, 10+1 wipe_fx_mode, 4 mesh_kind, 10 MeshLightingType, 2 MeshShadingType, 3 mask_mode
	for blend_name in ["Normal", "Add", "Sub", "Mul", "Screen", "Overlay"]:
		var s: Dictionary = _base_sprite()
		s["blend"] = blend_name
		var r: Dictionary = UrgalRenderIR.validate_render_sprite(s)
		assert(r.ok, "Expected valid SpriteBlend '%s', got error: %s" % [blend_name, str(r.get("error", ""))])

	for fit_name in ["FullScreen", "PixelRect"]:
		var s: Dictionary = _base_sprite()
		s["fit"] = fit_name
		assert(UrgalRenderIR.validate_render_sprite(s).ok, "Expected valid SpriteFit '%s'" % fit_name)

	var s_exp: Dictionary = _base_sprite()
	s_exp["size_mode"] = "Explicit"
	s_exp["explicit_width"] = 320
	s_exp["explicit_height"] = 240
	assert(UrgalRenderIR.validate_render_sprite(s_exp).ok, "Expected valid Explicit size_mode")

	for wfx in [0, 1, 2, 3, 4, 5, 6, 10, 11, 12, 13]:
		var s: Dictionary = _base_sprite()
		s["wipe_fx_mode"] = wfx
		assert(UrgalRenderIR.validate_render_sprite(s).ok, "Expected valid wipe_fx_mode %d" % wfx)

	for mk in [0, 1, 2, 3]:
		var s: Dictionary = _base_sprite()
		s["mesh_kind"] = mk
		assert(UrgalRenderIR.validate_render_sprite(s).ok, "Expected valid mesh_kind %d" % mk)

	for lt in range(10):
		var s: Dictionary = _base_sprite()
		s["lighting_type"] = lt
		assert(UrgalRenderIR.validate_render_sprite(s).ok, "Expected valid MeshLightingType %d" % lt)

	for st in [0, 1]:
		var s: Dictionary = _base_sprite()
		s["shading_type"] = st
		assert(UrgalRenderIR.validate_render_sprite(s).ok, "Expected valid MeshShadingType %d" % st)

	for mm in [0, 1, 2]:
		var s: Dictionary = _base_sprite()
		s["mask_mode"] = mm
		assert(UrgalRenderIR.validate_render_sprite(s).ok, "Expected valid mask_mode %d" % mm)

	# 2. Deterministic normalization, 3D camera/light/material/tex5/tex6, & key-order invariance
	var s_high: Dictionary = _base_sprite()
	s_high["sorter_order"] = 2
	s_high["sorter_layer"] = 5
	s_high["image_key"] = "fg_char.g00"
	s_high["normal_image_key"] = "fg_char_nrm.g00"
	s_high["toon_lut_image_key"] = "toon_lut.g00"
	s_high["dst_clip"] = {"left": 0, "top": 0, "right": 640, "bottom": 360}
	s_high["mesh_kind"] = "skinned_mesh"
	s_high["lighting_type"] = "Toon"
	s_high["shading_type"] = "DepthBuffer"
	s_high["shader_option"] = 1
	s_high["world_no"] = 2
	s_high["billboard"] = false
	s_high["camera_enabled"] = true
	s_high["camera_eye"] = [0.0, 120.0, -800.0]
	s_high["camera_target"] = [0.0, 80.0, 0.0]
	s_high["camera_up"] = [0.0, 1.0, 0.0]
	s_high["view_angle_deg"] = 35.0
	s_high["light_no"] = 0
	s_high["light_kind"] = 1
	s_high["light_diffuse"] = [1.0, 0.95, 0.9, 1.0]
	s_high["light_ambient"] = [0.1, 0.1, 0.15, 1.0]
	s_high["light_specular"] = [0.5, 0.5, 0.5, 1.0]
	s_high["light_pos"] = [100.0, 200.0, -300.0, 1.0]
	s_high["light_dir"] = [0.0, -1.0, 0.0, 0.0]
	s_high["light_atten"] = [1.0, 0.001, 0.0, 4000.0]
	s_high["light_cone"] = [0.5, 0.8, 1.0, 0.0]
	s_high["shadow_cast"] = true
	s_high["shadow_receive"] = true
	s_high["z"] = -0.0000001
	s_high["mesh_runtime_lights"] = [{"id": 1, "kind": 0, "diffuse": [1.0, 0.9, 0.8, 1.0]}]

	var s_low: Dictionary = {
		"alpha": 255,
		"blend": 0,
		"fit": 1,
		"image_key": "bg_001.g00",
		"size_mode": 0,
		"sorter_layer": 1,
		"sorter_order": 0,
		"tr": 255,
		"visible": true,
		"x": 16,
		"y": 32,
	}

	var frame_a: Dictionary = {
		"schema_version": 1,
		"logical_width": 1280,
		"logical_height": 720,
		"sprites": [s_high, s_low],
	}
	var frame_b: Dictionary = {
		"sprites": [s_low, s_high],
		"logical_height": 720,
		"logical_width": 1280,
		"schema_version": 1,
	}
	var dump_a: Dictionary = UrgalRenderIR.dump_normalized_json(frame_a)
	var dump_b: Dictionary = UrgalRenderIR.dump_normalized_json(frame_b)
	assert(dump_a.ok and dump_b.ok, "Normalized dump failed: %s / %s" % [str(dump_a.get("error", "")), str(dump_b.get("error", ""))])
	assert(dump_a["json"] == dump_b["json"], "Normalized draw-plan JSON must be deterministic across input ordering")
	assert(not String(dump_a["json"]).contains("-0.0"), "Canonical float must never emit -0.0")

	var plan_a: Dictionary = UrgalRenderIR.normalize_draw_plan(frame_a)
	assert(plan_a.ok, "normalize_draw_plan failed")
	var plan_a_dict: Dictionary = plan_a["plan"]
	_assert_all_commands_valid(plan_a_dict, "plan_a")
	var passes_a: Array = plan_a_dict["passes"]
	assert(passes_a.size() == 2, "Expected shadow_map + main passes")
	assert(passes_a[0]["name"] == "shadow_map", "Expected shadow_map pre-pass first")
	assert(passes_a[1]["name"] == "main", "Expected main pass second")
	var main_cmds: Array = passes_a[1]["commands"]
	assert(main_cmds[0]["texture_keys"]["tex0"] == "bg_001.g00", "Expected sorter_order ascending")
	assert(main_cmds[1]["kind"] == "mesh_3d", "Expected mesh_3d command kind")
	assert(main_cmds[1]["texture_keys"]["tex5"] == "fg_char_nrm.g00", "Expected tex5 normal map key")
	assert(main_cmds[1]["texture_keys"]["tex6"] == "toon_lut.g00", "Expected tex6 toon LUT key")

	# The native JSON path restores exact integer types in a private parse tree.
	var parsed: Dictionary = UrgalRenderIR.normalize_json_draw_plan(JSON.stringify(plan_a_dict))
	assert(parsed.ok, "Canonical native JSON must still be admitted")
	var parsed_plan: Dictionary = parsed["plan"]
	_assert_all_commands_valid(parsed_plan, "parsed_plan")
	assert(typeof(parsed_plan["schema_version"]) == TYPE_INT)
	assert(typeof(parsed_plan["logical_size"][0]) == TYPE_INT and parsed_plan["logical_size"] == [1280, 720])
	var parsed_mesh: Dictionary = parsed_plan["passes"][1]["commands"][1]
	var diffuse: Array = parsed_mesh["uniforms"]["light_diffuse"]
	assert(typeof(diffuse[0]) == TYPE_INT and diffuse[0] == 1)
	assert(typeof(diffuse[1]) == TYPE_FLOAT and is_equal_approx(diffuse[1], 0.95))
	assert(typeof(parsed_mesh["uniforms"]["shadow_cast"]) == TYPE_BOOL and parsed_mesh["uniforms"]["shadow_cast"])
	assert(parsed_mesh["texture_keys"]["tex0"] == "fg_char.g00")
	assert(parsed_plan["passes"][0]["commands"][0]["scissor_rect"] == null)
	var legacy: Dictionary = UrgalRenderIR.normalize_json_draw_plan(JSON.stringify(frame_a))
	assert(legacy.ok, "Legacy sprite-form JSON must still be admitted")
	_assert_all_commands_valid(legacy["plan"], "legacy_json")
	assert(legacy["plan"]["passes"][1]["commands"][1]["texture_keys"] == parsed_mesh["texture_keys"])
	assert(not UrgalRenderIR.normalize_json_draw_plan("{").ok, "Malformed JSON must be rejected")
	assert(not UrgalRenderIR.normalize_json_draw_plan('{"schema_version":1,"logical_size":[1.5,480],"passes":[]}').ok)
	assert(not UrgalRenderIR.normalize_json_draw_plan('{"schema_version":1,"logical_size":[9007199254740992.0,480],"passes":[]}').ok)

	# 2b. Multi-shadow + multi-E-mote out-of-order determinism test
	var sh1: Dictionary = _base_sprite()
	sh1["sorter_order"] = 1
	sh1["sorter_layer"] = 0
	sh1["mesh_kind"] = "static_mesh"
	sh1["mesh_file_name"] = "mesh_a.x"
	sh1["shadow_cast"] = true

	var sh2: Dictionary = _base_sprite()
	sh2["sorter_order"] = 5
	sh2["sorter_layer"] = 0
	sh2["mesh_kind"] = "skinned_mesh"
	sh2["mesh_file_name"] = "mesh_b.x"
	sh2["shadow_cast"] = true

	var em10: Dictionary = _base_sprite()
	em10["sorter_order"] = 3
	em10["emote_render"] = {
		"render_id": 10,
		"version": 1,
		"width": 256,
		"height": 256,
		"draws": [
			{
				"texture": "em10_body",
				"blend_mode": 0x11,
				"clip_rect": [-100.0, -100.0, 100.0, 100.0],
				"wipe": [1.0, 0.0, 1.0],
			},
		],
	}

	var em42: Dictionary = _base_sprite()
	em42["sorter_order"] = 2
	em42["emote_render"] = {
		"render_id": 42,
		"version": 7,
		"width": 512,
		"height": 512,
		"alpha_readback": true,
		"feedback_valid": true,
		"draws": [
			{
				"texture": "emote_tex_0",
				"blend_mode": "Multiply",
				"stencil_phases": [1, 2],
				"stencil_sources": ["emote_mask_inner", "emote_mask_outer"],
				"stencil_initial_reference": 0,
				"stencil_final_reference": 1,
			},
		],
	}

	var multi_a: Dictionary = {"schema_version": 1, "sprites": [sh2, em42, sh1, em10]}
	var multi_b: Dictionary = {"schema_version": 1, "sprites": [em10, sh1, em42, sh2]}
	var md_a: Dictionary = UrgalRenderIR.dump_normalized_json(multi_a)
	var md_b: Dictionary = UrgalRenderIR.dump_normalized_json(multi_b)
	assert(md_a.ok and md_b.ok, "Multi prepass dump failed: %s / %s" % [str(md_a.get("error", "")), str(md_b.get("error", ""))])
	assert(md_a["json"] == md_b["json"], "Multi-shadow and multi-E-mote draw plan must be order-independent")

	var mp: Dictionary = UrgalRenderIR.normalize_draw_plan(multi_a)
	assert(mp.ok, "Multi prepass normalize failed")
	var mp_plan: Dictionary = mp["plan"]
	_assert_all_commands_valid(mp_plan, "multi_a")
	var mp_passes: Array = mp_plan["passes"]
	assert(mp_passes[0]["name"] == "shadow_map", "Expected shadow_map first")
	assert(mp_passes[0]["commands"][0]["uniforms"]["mesh_file_name"] == "mesh_a.x", "Shadow casters must be sorted by sorter")
	assert(mp_passes[0]["commands"][1]["uniforms"]["mesh_file_name"] == "mesh_b.x", "Second shadow caster mismatch")
	assert(mp_passes[1]["name"] == "emote_compose_10", "E-mote passes must be sorted by render_id ascending")
	assert(mp_passes[2]["name"] == "emote_compose_42", "Second E-mote pass must be render_id 42")
	assert(mp_passes[1]["commands"][0]["blend_state"]["rgb_mul_2"] == true, "E-mote 0x10 flag must set rgb_mul_2")
	assert(mp_passes[1]["commands"][0]["blend_state"]["blend"] == "Add", "E-mote 0x11 base blend must be Add")
	assert(mp_passes[2]["commands"][0]["kind"] == "emote_stencil", "Expected emote_stencil command")
	assert(mp_passes[2]["commands"][0]["texture_keys"]["tex0"] == "emote_mask_inner", "emote_stencil must bind stencil_sources, not sprite texture")
	assert(mp_passes[2]["commands"][1]["texture_keys"]["tex0"] == "emote_mask_outer", "Second emote_stencil must bind second stencil_source")
	assert(mp_passes[2]["commands"][2]["texture_keys"]["tex0"] == "emote_tex_0", "emote_sprite must bind draw texture")

	# 3. Multi-pass WipeRenderPlan + page wipe derivation
	var wipe_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 1280,
		"logical_height": 720,
		"wipe": {
			"under": [_base_sprite()],
			"current": [em42],
			"next": [_base_sprite()],
			"over": [_base_sprite()],
			"wipe_type": 200,
			"option": [1, 2, 3],
			"progress": 0.5,
			"mask_image_key": "wipe_mask.g00",
			"random_seed": 12345,
		},
	}
	var wipe_plan: Dictionary = UrgalRenderIR.normalize_draw_plan(wipe_frame)
	assert(wipe_plan.ok, "Wipe plan normalization failed: %s" % str(wipe_plan.get("error", "")))
	var wp_dict: Dictionary = wipe_plan["plan"]
	_assert_all_commands_valid(wp_dict, "wipe_plan")
	var pass_names: Array = []
	var wp_passes: Array = wp_dict["passes"]
	for p in wp_passes:
		var p_dict: Dictionary = p
		pass_names.append(p_dict["name"])
	assert(pass_names == ["emote_compose_42", "wipe_under", "wipe_current", "wipe_next", "wipe_composite", "wipe_over"], "Unexpected wipe pass order: %s" % str(pass_names))

	var page_wipe_frame: Dictionary = {
		"schema_version": 1,
		"wipe": {
			"wipe_type": 300,
			"progress": 0.25,
		},
	}
	var pw_res: Dictionary = UrgalRenderIR.normalize_draw_plan(page_wipe_frame)
	assert(pw_res.ok, "Page wipe type 300 should auto-derive is_page_wipe=true")
	var pw_passes: Array = pw_res["plan"]["passes"]
	assert(pw_passes[3]["commands"][0]["kind"] == "page_wipe", "wipe_type 300 must emit page_wipe command")

	# 4. Strict fail-closed rejections (NEVER silently default or ignore)
	var bad_cases: Array = [
		{"name": "missing_schema_version", "frame": {"sprites": []}},
		{"name": "wrong_schema_version", "frame": {"schema_version": 2, "sprites": []}},
		{"name": "unknown_frame_field", "frame": {"schema_version": 1, "sprites": [], "rogue": 1}},
		{"name": "unknown_blend_str", "frame": {"schema_version": 1, "sprites": [{"blend": "SoftLight"}]}},
		{"name": "unknown_blend_code", "frame": {"schema_version": 1, "sprites": [{"blend": 99}]}},
		{"name": "unknown_fit", "frame": {"schema_version": 1, "sprites": [{"fit": "Stretch"}]}},
		{"name": "unknown_size_mode", "frame": {"schema_version": 1, "sprites": [{"size_mode": "Auto"}]}},
		{"name": "explicit_missing_dims", "frame": {"schema_version": 1, "sprites": [{"size_mode": "Explicit"}]}},
		{"name": "unknown_wipe_fx_gap", "frame": {"schema_version": 1, "sprites": [{"wipe_fx_mode": 7}]}},
		{"name": "unknown_wipe_fx_str", "frame": {"schema_version": 1, "sprites": [{"wipe_fx_mode": "fake_fx"}]}},
		{"name": "unknown_mesh_kind", "frame": {"schema_version": 1, "sprites": [{"mesh_kind": 4}]}},
		{"name": "unknown_lighting_type", "frame": {"schema_version": 1, "sprites": [{"lighting_type": "PBR"}]}},
		{"name": "unknown_shading_type", "frame": {"schema_version": 1, "sprites": [{"shading_type": 2}]}},
		{"name": "negative_shader_option", "frame": {"schema_version": 1, "sprites": [{"shader_option": -1}]}},
		{"name": "unknown_mask_mode", "frame": {"schema_version": 1, "sprites": [{"mask_mode": 3}]}},
		{"name": "unknown_sprite_field", "frame": {"schema_version": 1, "sprites": [{"extra_unknown": true}]}},
		{"name": "inverted_clip_rect", "frame": {"schema_version": 1, "sprites": [{"dst_clip": {"left": 100, "top": 0, "right": 50, "bottom": 10}}]}},
		{"name": "out_of_range_alpha", "frame": {"schema_version": 1, "sprites": [{"alpha": 256}]}},
		{"name": "nan_scale", "frame": {"schema_version": 1, "sprites": [{"scale_x": NAN}]}},
		{"name": "pos_inf_z", "frame": {"schema_version": 1, "sprites": [{"z": INF}]}},
		{"name": "neg_inf_fog_near", "frame": {"schema_version": 1, "sprites": [{"fog_near": -INF}]}},
		{"name": "wipe_progress_gt_1", "frame": {"schema_version": 1, "wipe": {"wipe_type": 0, "progress": 1.5}}},
		{"name": "wipe_page_contradiction_true", "frame": {"schema_version": 1, "wipe": {"wipe_type": 200, "progress": 0.5, "is_page_wipe": true}}},
		{"name": "wipe_page_contradiction_false", "frame": {"schema_version": 1, "wipe": {"wipe_type": 301, "progress": 0.5, "is_page_wipe": false}}},
		{"name": "wipe_with_nonempty_sprites", "frame": {"schema_version": 1, "sprites": [_base_sprite()], "wipe": {"wipe_type": 0, "progress": 0.5}}},
		{"name": "emote_stencil_sources_missing", "frame": {"schema_version": 1, "sprites": [{"visible": true, "emote_render": {"render_id": 1, "version": 1, "width": 64, "height": 64, "draws": [{"texture": "t", "stencil_phases": [1]}]}}]}},
		{"name": "emote_bad_blend_flag", "frame": {"schema_version": 1, "sprites": [{"visible": true, "emote_render": {"render_id": 1, "version": 1, "width": 64, "height": 64, "draws": [{"texture": "t", "blend_mode": 0x20}]}}]}},
		{"name": "bad_light_id_type", "frame": {"schema_version": 1, "sprites": [{"mesh_runtime_lights": [{"id": "not_int"}]}]}},
	]
	for bc in bad_cases:
		var bc_dict: Dictionary = bc
		var res: Dictionary = UrgalRenderIR.validate_render_frame(bc_dict["frame"])
		assert(not res.ok, "Expected fail-closed rejection for case '%s'" % str(bc_dict["name"]))
		assert(not String(res.get("error", "")).is_empty(), "Expected non-empty error for case '%s'" % str(bc_dict["name"]))

	var bad_cmd: Dictionary = UrgalRenderIR.validate_draw_command({"kind": "bogus", "pass_name": "main", "render_target": "swapchain", "blend_state": {}, "depth_state": {}, "uniforms": {}, "texture_keys": {}})
	assert(not bad_cmd.ok, "Expected fail-closed rejection for unknown DrawCommand kind")

	print("PASS urgal_render_ir: schema_v1 enums=exhaustive determinism=ok fail_closed_cases=%d" % bad_cases.size())
	quit(0)
