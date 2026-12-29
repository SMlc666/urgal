extends RefCounted

const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")
const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const BG := [51, 85, 153, 255]
const A := [255, 0, 255, 255]
const B := [0, 255, 0, 255]
const FIXED_RESULT := [34, 113, 119, 255]

# Actual RenderingDevice, with ownership bookkeeping only in the test.
class TraceBackend extends Backend:
	var copies := 0
	var allocations := 0
	var releases := 0
	var attempts := 0
	var reject_copy_at := -1
	var reject_overlay_draw := false
	var live: Dictionary = {}

	func snapshot_overlay_backdrop(source_rid: RID, width: int, height: int, reuse: RID = RID()) -> Dictionary:
		attempts += 1
		if attempts == reject_copy_at:
			return {"ok": false, "error": "test copy refusal"}
		var res := super.snapshot_overlay_backdrop(source_rid, width, height, reuse)
		if res.ok:
			copies += 1
			if not reuse.is_valid():
				allocations += 1
				live[res.rid] = true
		return res

	func free_rt_buffer(rt_rid: RID) -> void:
		if live.erase(rt_rid): releases += 1
		super.free_rt_buffer(rt_rid)

	func dispatch_sprite_2d(target_rid: RID, fb_w: int, fb_h: int, tex_key: String, mask_key: String,
			textures: Dictionary, params_f32: PackedFloat32Array, overlay_backdrop: RID = RID()) -> Dictionary:
		if reject_overlay_draw and overlay_backdrop.is_valid():
			return {"ok": false, "error": "test dispatch refusal"}
		return super.dispatch_sprite_2d(target_rid, fb_w, fb_h, tex_key, mask_key, textures, params_f32, overlay_backdrop)

static func _sprite(key: String, overlay := false, alpha := 255, pass_name := "main") -> Dictionary:
	return {"kind": "sprite_2d", "pass_name": pass_name, "render_target": "swapchain",
		"blend_state": {"blend": "Overlay" if overlay else "Normal"}, "depth_state": {},
		"uniforms": {"alpha": alpha}, "texture_keys": {"tex0": key}, "transform": {"fit": "FullScreen"}}

static func _plan(size: Vector2i, commands: Array) -> Dictionary:
	return {"schema_version": 1, "logical_size": [size.x, size.y], "passes": [
		{"name": "main", "render_target": "swapchain", "clear_color": [0, 0, 0, 1], "commands": commands}]}

static func _clear_command() -> Dictionary:
	return {"kind": "clear", "pass_name": "main", "render_target": "swapchain",
		"blend_state": {"blend": "Normal"}, "depth_state": {}, "uniforms": {"clear_color": [0, 0, 0, 1]}, "texture_keys": {}}

static func _fill(size: Vector2i, color: Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	for _i in size.x * size.y: bytes.append_array(PackedByteArray(color))
	return bytes

static func _register(r: Renderer) -> bool:
	return r.register_texture("bg", 1, 1, PackedByteArray(BG)).ok \
		and r.register_texture("a", 1, 1, PackedByteArray(A)).ok \
		and r.register_texture("b", 1, 1, PackedByteArray(B)).ok

static func _counts(b: TraceBackend) -> Array:
	return [b.copies, b.allocations, b.releases]

static func _delta(b: TraceBackend, earlier: Array, expected: Array) -> bool:
	return b.live.is_empty() and _counts(b) == [earlier[0]+expected[0], earlier[1]+expected[1], earlier[2]+expected[2]]

static func run(check: Callable, vulkan: bool) -> void:
	if not vulkan: return
	var r := Renderer.new()
	var trace := TraceBackend.new(r._texture_bindings)
	r._rd_backend = trace
	var ready := r.set_backend_mode("rd_vulkan")
	check.call(ready.ok and _register(r), "Overlay lifecycle initializes real GPU textures")
	if not ready.ok: r.dispose_rd(); return
	var size := Vector2i(2, 1)
	var bg := _sprite("bg")
	var a := _sprite("a", true, 170)
	var b := _sprite("b", true, 85)
	var group := _plan(size, [bg, a, b])
	var start := _counts(trace)
	var first := r.execute_draw_plan(group)
	check.call(first.ok and first.rgba8 == _fill(size, FIXED_RESULT) and _delta(trace, start, [1,1,1]),
		"Consecutive overlapping Overlay draws share one exact GPU snapshot and release it once")

	start = _counts(trace)
	var cleared := r.execute_draw_plan(_plan(size, [bg, a, _clear_command(), b]))
	check.call(cleared.ok and cleared.rgba8 == _fill(size, [0,0,0,255]) and _delta(trace, start, [2,1,1]),
		"Clear resets Overlay grouping and refreshes the same allocation from the cleared target")

	start = _counts(trace)
	var separated := r.execute_draw_plan(_plan(size, [bg, a, bg, b]))
	check.call(separated.ok and separated.rgba8 == _fill(size, FIXED_RESULT) and _delta(trace,start,[2,1,1]),
		"An intervening ordinary draw starts a fresh snapshot without another allocation")

	start = _counts(trace)
	var two_passes := _plan(size, [bg, a])
	two_passes.passes.append({"name":"main_scene", "render_target":"swapchain", "clear_color":null,
		"commands":[_sprite("b", true, 85, "main_scene")]})
	var crossed := r.execute_draw_plan(two_passes)
	check.call(crossed.ok and crossed.rgba8 == _fill(size, [57,37,210,255]) and _delta(trace,start,[2,2,2]),
		"Independent passes consume the previous pass output, owning and freeing separate snapshots")

	start = _counts(trace)
	trace.reject_overlay_draw = true
	var refused := r.execute_draw_plan(group)
	trace.reject_overlay_draw = false
	check.call(not refused.ok and r.get_last_frame_capture().is_empty() and _delta(trace,start,[1,1,1]),
		"A draw refusal after a successful GPU copy retires the uncommitted snapshot")

	start = _counts(trace)
	trace.reject_copy_at = trace.attempts + 2
	var copy_refused := r.execute_draw_plan(_plan(size,[bg,a,bg,b]))
	trace.reject_copy_at = -1
	check.call(not copy_refused.ok and r.get_last_frame_capture().is_empty() and _delta(trace,start,[1,1,1]),
		"A later group-copy refusal still releases the prior allocation")

	start = _counts(trace)
	size = Vector2i(3,2)
	var resized := r.execute_draw_plan(_plan(size,[bg,a,b]))
	check.call(resized.ok and resized.rgba8 == _fill(size,FIXED_RESULT) and _delta(trace,start,[1,1,1]),
		"A different logical size obtains a fresh snapshot after refusal and exact new-size pixels")
	r.clear_textures()
	check.call(trace.live.is_empty() and _register(r), "Texture retirement clears no live Overlay allocation")
	r.dispose_rd()
	check.call(trace.live.is_empty() and not trace.is_ready(), "Disposal retains no unfreed Overlay snapshot")
	var restored := TraceBackend.new(r._texture_bindings)
	r._rd_backend = restored
	var reopened := r.execute_draw_plan(_plan(size,[bg,a,b]))
	check.call(reopened.ok and reopened.rgba8 == _fill(size,FIXED_RESULT) and _delta(restored,[0,0,0],[1,1,1]),
		"Reopened RenderingDevice has independent Overlay lifetime and exact pixels")
	r.dispose_rd()
