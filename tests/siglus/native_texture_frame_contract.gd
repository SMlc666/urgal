extends RefCounted

## Generated flat frames have the same alias shape as RealLive/AVG32; no game files.
const EngineScript := preload("res://engines/siglus/siglus_engine.gd")
const ReferenceRenderer := preload("res://tests/siglus/siglus_reference_renderer.gd")

class FrameSource:
	extends RefCounted
	var rows: Array = []
	var reads := 0

	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(i: int) -> String: return "img_" + String(rows[i].hash)
	func get_render_ir_texture_hash(i: int) -> String: return rows[i].hash
	func get_render_ir_texture_width(_i: int) -> int: return 8
	func get_render_ir_texture_height(_i: int) -> int: return 4
	func get_render_ir_texture_rgba8(i: int) -> PackedByteArray:
		reads += 1
		return rows[i].pixels


class RetirementRecorder:
	extends RefCounted
	var retired := 0
	func invalidate_texture(_id: Variant) -> void: retired += 1
	func is_ready() -> bool: return false


static func _row(n: int) -> Dictionary:
	var img := Image.create_empty(8, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color8(n * 3 + 7, n * 2 + 11, n + 19, 255))
	return {"hash": "%016x" % n, "pixels": img.get_data()}


static func _plan(keys: Array, hash_hex: String) -> Dictionary:
	var commands: Array = []
	for key: String in keys:
		commands.append({"kind": "sprite_2d", "pass_name": "main", "render_target": "swapchain",
			"blend_state": {"blend": "Normal"}, "depth_state": {}, "uniforms": {},
			"texture_keys": {"image_hash": hash_hex, "tex0": key},
			"transform": {"fit": "FullScreen"}})
	return {"schema_version": 1, "logical_size": [8, 4],
		"passes": [{"name": "main", "render_target": "swapchain", "commands": commands}]}


static func run(check: Callable, vulkan: bool) -> void:
	var host := FrameSource.new()
	var engine := EngineScript.new()
	engine.core_host = host
	if not vulkan:
		engine.renderer = ReferenceRenderer.new()
	else:
		var ready := engine.renderer.set_backend_mode("rd_vulkan")
		check.call(bool(ready.ok), "Siglus texture residency test initialized the real RD backend")
		if not ready.ok:
			return
	var equal_frames := 0
	var residency_ok := true
	var max_bindings := 0
	var max_rd_buffers := 0
	var stale_reads := 0
	for i in 33:
		# Return to an evicted image in the final iteration. 'current' deliberately
		# keeps a stable NAME when the content ID changes.
		var row := _row(i % 32)
		var h := String(row.hash)
		var keys := ["img_" + h, "reallive_" + h, "avg32_" + h, "current"]
		host.rows = [row]
		var res := engine._sync_render_ir_textures(_plan(keys, h))
		if not res.ok:
			residency_ok = false
			break
		residency_ok = residency_ok and int(res.uploaded) == 1
		var bindings: Dictionary = engine.renderer._textures
		max_bindings = maxi(max_bindings, bindings.size())
		residency_ok = residency_ok and bindings.size() == keys.size()
		for key: String in keys:
			residency_ok = residency_ok and is_same(bindings.get(key), bindings.get(keys[0]))
			var frame := engine.renderer.execute_draw_plan(_plan([key], h))
			if frame.get("ok", false) and frame.rgba8 == row.pixels:
				equal_frames += 1
		var before := host.reads
		engine._sync_render_ir_textures(_plan(keys, h))
		stale_reads += host.reads - before
		if vulkan:
			max_rd_buffers = maxi(max_rd_buffers, engine.renderer._rd_backend._tex_rids.size())
	check.call(equal_frames == 33 * 4, "Every alias renders the current native pixels, including after a revisit")
	check.call(residency_ok and (not vulkan or max_rd_buffers == 1),
		"Only this frame's logical names, one shared CPU payload and one physical GPU buffer stay live")
	check.call(host.reads == 33 and stale_reads == 0, "Unchanged frames transfer nothing; a retired image is reacquired")

	# Same physical content; names appear, rotate and disappear independently.
	var hf := String(host.rows[0].hash)
	var canonical := "img_" + hf
	var churn_ok := true
	var base_reads := host.reads
	for aliases: Array in [["A"], ["B"], [], ["A", "B"], ["B"], ["A"], []]:
		var transfer := engine._sync_render_ir_textures(_plan(aliases, hf))
		churn_ok = churn_ok and transfer.ok and engine.renderer._textures.size() == 1 + aliases.size()
		for alias: String in ["A", "B"]:
			churn_ok = churn_ok and engine.renderer._textures.has(alias) == aliases.has(alias)
	check.call(churn_ok and host.reads == base_reads, "Alias churn on a retained backing drops spent names without reacquiring pixels")
	engine._sync_render_ir_textures(_plan(["replacement"], hf))
	var old_entry: Dictionary = engine.renderer._textures[canonical]
	var before_rid: RID
	var recorder := RetirementRecorder.new()
	if not vulkan:
		engine.renderer._rd_backend = recorder
	else:
		before_rid = engine.renderer._rd_backend._ensure_tex_rid(canonical, engine.renderer._textures)
	engine.renderer.register_texture("replacement", 8, 4, _row(7).pixels)
	var kept := engine.renderer.execute_draw_plan(_plan([canonical], hf))
	var replaced := engine.renderer.execute_draw_plan(_plan(["replacement"], hf))
	var keeps_rid: bool = (before_rid == engine.renderer._rd_backend._ensure_tex_rid(canonical, engine.renderer._textures)
		if vulkan else recorder.retired == 0)
	if not vulkan:
		engine.renderer._rd_backend = null
	check.call(is_same(old_entry, engine.renderer._textures[canonical]) and keeps_rid
		and kept.get("rgba8") == host.rows[0].pixels and replaced.get("rgba8") == _row(7).pixels,
		"Replacing one name preserves the original backing, RID and pixels under its other names")
	# Reclaim replacement as native so the empty-frame check leaves only 'ordinary'.
	engine._sync_render_ir_textures(_plan(["replacement"], hf))
	# A malformed replacement must not partially install its good first view.
	var known: Dictionary = engine.renderer._textures.duplicate()
	var bad := _row(35)
	bad.pixels = PackedByteArray([0])
	host.rows = [_row(34), bad]
	var failed := engine._sync_render_ir_textures(_plan([], ""))
	check.call(not failed.ok and known == engine.renderer._textures, "Rejected lease leaves all previous bindings intact")
	engine.renderer.register_texture("ordinary", 8, 4, _row(2).pixels)
	host.rows = []
	var empty := engine._sync_render_ir_textures(_plan([], ""))
	check.call(empty.ok and engine.renderer._textures.keys() == ["ordinary"], "Empty frame retires native images only")
	if vulkan:
		check.call(engine.renderer._rd_backend._tex_rids.is_empty(), "Empty frame released the final native RID")
	engine.renderer.clear_textures()
	host.rows = [_row(0)]
	var reload := engine._sync_render_ir_textures(_plan(["current"], _row(0).hash))
	check.call(reload.ok and engine.renderer._textures.has("current"), "Renderer clear followed by the same lease reloads it")
	_test_emote_feedback(check, engine, host, vulkan)
	_test_emote_missing_materials(check, vulkan)
	engine.renderer.dispose_rd()
	print("[Siglus texture residency] frames=%d/132 peak_bindings=%d peak_RD_buffers=%s transfer_reads=%d" % [
		equal_frames, max_bindings, str(max_rd_buffers) if vulkan else "not_run", host.reads])

# Native E-mote normally composes to an offscreen texture, then the main pass
# draws it. Its previous-frame input is tex0:null, not a newly leased source.
static func _emote_command(right: float, keys: Dictionary, feedback: bool) -> Dictionary:
	var vertices: Array = []
	for point: Vector2 in [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1),
			Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		vertices.append_array([point.x, point.y, point.x, point.y,
			(point.x + 1.0) / 2.0, (1.0 - point.y) / 2.0, 1, 1, 1, 1,
			0, -1, -1, right, 1, 1, 0, 0])
	return {"kind": "emote_sprite", "pass_name": "emote_compose_7", "render_target": "rt_emote_7",
		"blend_state": {"blend": "Normal"}, "depth_state": {}, "texture_keys": keys,
		"uniforms": {"is_feedback": feedback, "vertices": vertices}}


static func _test_emote_feedback(check: Callable, engine: UrgalSiglusEngine, host: FrameSource, vulkan: bool) -> void:
	const TARGET := "rt_emote_7"
	const FEEDBACK := "__emote_feedback_rt_emote_7"
	var a := _row(8)
	var b := _row(28)
	var split: PackedByteArray = b.pixels.duplicate()
	for y in 4:
		for x in 4:
			var offset := (y * 8 + x) * 4
			for ch in 4:
				split[offset + ch] = a.pixels[offset + ch]
	var prev: Dictionary = {}
	for step in 3:
		var cmds: Array = []
		if step < 2:
			var source: Dictionary = a if step == 0 else b
			host.rows = [source]
			cmds.append(_emote_command(1, {"tex0": "material", "image_hash": source.hash}, false))
		else:
			host.rows = [] # Feedback outlives the native material.
		if step > 0:
			cmds.append(_emote_command(0 if step == 1 else 1, {"tex0": null}, true))
		var plan := _plan([TARGET], "")
		plan.passes.push_front({"name": "emote_compose_7", "render_target": TARGET,
			"target_size": [8, 4], "clear_color": [0, 0, 0, 0], "commands": cmds})
		var lease := engine._sync_render_ir_textures(plan)
		var valid: Dictionary = engine.renderer.build_rd_pass_descriptors(plan)
		check.call(lease.get("ok", false) and valid.ok, "Native E-mote material/nullable feedback IR accepted at frame %d" % step)
		if not lease.get("ok", false) or not valid.ok:
			return
		if step > 0:
			var packed: Dictionary = engine.renderer._pack_emote_sprite_rd_params(8, 4, cmds.back(), 0, engine.renderer._textures, TARGET)
			check.call(not packed.get("skip", true) and packed.get("tex_key") == FEEDBACK
				and is_same(prev, engine.renderer._textures.get(FEEDBACK)), "E-mote binds the previous frame after native lease replacement")
		var expected: PackedByteArray = a.pixels if step == 0 else split
		if vulkan:
			var result: Dictionary = engine.renderer.execute_draw_plan(plan)
			check.call(result.get("execution_backend") == "rd_vulkan" and result.get("rgba8") == expected,
				"E-mote Vulkan: A, then left A over B, then feedback-only reproduces the split (%d)" % step)
		else:
			# Validate input packing and ownership on headless; don't simulate GPU draw acceptance.
			engine.renderer.register_texture(TARGET, 8, 4, expected, FEEDBACK)
		var current: Dictionary = engine.renderer._textures.get(TARGET, {})
		check.call(not current.is_empty() and is_same(current, engine.renderer._textures.get(FEEDBACK))
			and current.get("rgba8") == expected and not is_same(current, prev),
			"Composition publishes one new shared target/feedback backing")
		if current.is_empty():
			return
		if vulkan:
			var rd: Object = engine.renderer._rd_backend
			var target_id: RID = rd._ensure_tex_rid(TARGET, engine.renderer._textures)
			check.call(target_id.is_valid() and target_id == rd._ensure_tex_rid(FEEDBACK, engine.renderer._textures)
				and (prev.is_empty() or not rd._tex_rids.has(prev.id)),
				"Composition retires its previous GPU allocation and both current names share one RID")
		prev = current


# Records dispatch routing, never pretends to render pixels. Vulkan CI repeats
# the same absent-color/stencil cases against an actual local RenderingDevice.
class EmoteDispatchRecorder:
	extends RefCounted
	var buffers := {}
	var stages := []
	func initialize() -> Dictionary: return {"ok": true}
	func get_device_name() -> String: return "record-only"
	func invalidate_texture(_key: int) -> void: pass
	func create_rt_buffer(data: PackedByteArray) -> RID:
		var id := rid_from_int64(rid_allocate_id())
		buffers[id] = data
		return id
	func create_stencil_buffer(_w: int, _h: int, _ref: int) -> RID: return create_rt_buffer(PackedByteArray())
	func readback_rt_buffer(id: RID) -> PackedByteArray: return buffers[id]
	func free_rt_buffer(id: RID) -> void: buffers.erase(id)
	func dispatch_emote_sprite(_rt: RID, _w: int, _h: int, key: String, _t: Dictionary,
			_verts: PackedFloat32Array, params: PackedFloat32Array, _st: RID = RID()) -> Dictionary:
		stages.append([int(params[6]), int(params[7]), key]); return {"ok": true}


static func _test_emote_missing_materials(check: Callable, vulkan: bool) -> void:
	var renderer := UrgalSiglusGodotRenderer.new()
	var recorder := EmoteDispatchRecorder.new()
	if not vulkan:
		renderer._rd_backend = recorder
	renderer.register_texture("present", 8, 4, _row(9).pixels)
	var feedback := _emote_command(1, {"tex0": null}, true)
	var first := renderer._pack_emote_sprite_rd_params(8, 4, feedback, 0, {}, "fresh_target")
	check.call(first.ok and first.get("skip", false), "Unavailable history on a new E-mote target is a valid empty draw")
	feedback.uniforms.is_feedback = false
	var missing := renderer._pack_emote_sprite_rd_params(8, 4, feedback, 0, {}, "fresh_target")
	check.call(not missing.ok, "A null ordinary E-mote material is not empty target history")
	for absent in [0, 1, 2, -1]: # -1 is the complete positive control.
		recorder.stages.clear()
		var cmd := _emote_command(1, {"tex0": "absent_color" if absent == 0 else "present"}, false)
		cmd.render_target = "swapchain"
		cmd.depth_state = {"stencil_initial_reference": 254, "stencil_final_reference": 255}
		var groups := []
		for phase in [2, 1, 1]:
			groups.append({"phase": phase, "sources": [{"tex0": "absent_mask" if absent == phase else "present",
				"vertices": cmd.uniforms.vertices}]})
		cmd.uniforms.stencil_groups = groups
		var plan := {"schema_version": 1, "logical_size": [8, 4], "passes": [{"name": "emote_compose_7",
			"render_target": "swapchain", "clear_color": [0, 0, 0, 0], "commands": [cmd]}]}
		var result := renderer.execute_draw_plan(plan)
		if absent >= 0:
			check.call(not result.ok and ("absent_color" if absent == 0 else "absent_mask") in result.get("error", "")
				and renderer.get_last_frame_capture().is_empty(), "Missing E-mote layer refuses frame; no fabricated color/stencil at phase %d" % absent)
		else:
			check.call(result.ok and (vulkan or recorder.stages == [[1,254,"present"],[1,255,"present"],
				[2,255,"present"],[3,255,"present"]]), "Complete E-mote inputs preserve two phase references, clamping and final color order")
		check.call(vulkan or recorder.buffers.is_empty(), "E-mote released frame and stencil resources (missing layer %d)" % absent)
	if vulkan:
		renderer.dispose_rd()
