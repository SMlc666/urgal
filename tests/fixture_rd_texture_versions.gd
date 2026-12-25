extends RefCounted

const Parser := preload("res://addons/urgal_core/render/filters/mpv_hook_parser.gd")
const Transpiler := preload("res://addons/urgal_core/render/filters/mpv_hook_compute_transpiler.gd")
const ComputeFilter := preload("res://addons/urgal_core/render/filters/rd_compute_filter.gd")

# Keep the original red intermediate before the same logical name is
# overwritten by a differently sized green pass. Live and offline must
# preserve the first actual physical texture and read its original extent.
const SHADER := """//!HOOK MAIN
//!BIND MAIN
//!SAVE CACHE
//!WIDTH MAIN.w
//!HEIGHT MAIN.h
vec4 hook() { return MAIN_tex(MAIN_pos).bgra; }
//!HOOK MAIN
//!BIND CACHE
//!SAVE KEEP
//!WIDTH CACHE.w
//!HEIGHT CACHE.h
vec4 hook() { return CACHE_tex(CACHE_pos); }
//!HOOK MAIN
//!BIND MAIN
//!SAVE CACHE
//!WIDTH MAIN.w 2 *
//!HEIGHT MAIN.h 2 *
vec4 hook() { return vec4(0.0, 1.0, 0.0, 1.0); }
//!HOOK MAIN
//!BIND KEEP
//!SAVE MAIN
//!WIDTH KEEP.w
//!HEIGHT KEEP.h
vec4 hook() { return KEEP_tex(KEEP_pos); }
"""


static func verify_plan(check: Callable) -> void:
	var parsed := Parser.parse(SHADER)
	var passes: Array = parsed.get("passes", [])
	check.call(passes.size() == 4, "Repeated SAVE fixture parses four real passes")
	if passes.size() != 4:
		return
	var specs: Array = []
	for i in passes.size():
		var spec := Transpiler.transpile_pass(passes[i], i == 3)
		check.call(bool(spec.get("ok", false)), "Repeated SAVE pass %d transpiles" % i)
		if not spec.get("ok", false):
			return
		specs.append(spec)
	var plan := ComputeFilter.plan_passes(passes, Vector2i(8, 8))
	check.call(plan.get("pass_sizes", []) == [Vector2i(8, 8), Vector2i(8, 8), Vector2i(16, 16), Vector2i(8, 8)], "Repeated SAVE uses distinct physical dimensions")
	var schedule := ComputeFilter._plan_texture_bindings(specs)
	check.call(schedule[0]["out_keys"][0] != schedule[2]["out_keys"][0], "Repeated SAVE allocates a new physical version")
	check.call(schedule[1]["in_keys"][0] == schedule[0]["out_keys"][0], "Earlier reader retains old texture version")
	check.call(schedule[3]["in_keys"][0] == schedule[1]["out_keys"][0], "Final reader retains KEEP version")
	var adversarial := ComputeFilter._plan_texture_bindings([
		{"bindings": PackedStringArray(["MAIN", "__physical_p0_out0"]), "saves": PackedStringArray(["MAIN", "__physical_p0_out0"])},
		{"bindings": PackedStringArray(["MAIN", "__physical_p0_out0"]), "saves": PackedStringArray(["MAIN"])},
		{"bindings": PackedStringArray(["MAIN", "__missing"]), "saves": PackedStringArray(["MAIN"])},
	])
	check.call(adversarial[0]["in_keys"] == PackedStringArray(["MAIN", "MAIN"]), "Unknown logical names cannot bind future physical IDs")
	check.call(adversarial[1]["in_keys"] == adversarial[0]["out_keys"], "MRT aliases resolve separately before self SAVE")
	check.call(adversarial[2]["in_keys"] == PackedStringArray([adversarial[1]["out_keys"][0], "MAIN"]), "Self SAVE resolves new version only for later passes")


static func verify_gpu(tree: SceneTree, check: Callable, read_texture: Callable) -> void:
	var path := "user://rd_texture_versions_%d.hook" % OS.get_process_id()
	var file := FileAccess.open(path, FileAccess.WRITE)
	check.call(file != null, "Generated repeated SAVE shader writable")
	if file == null:
		return
	file.store_string(SHADER)
	file.close()
	var source := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	source.fill(Color.BLUE)
	var expected := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	expected.fill(Color.RED)
	var offline := ComputeFilter.execute_file_offline(path, source)
	check.call(bool(offline.get("ok", false)) and offline.get("image") != null and offline["image"].get_data() == expected.get_data(), "Offline RD preserves all 64 red pixels of first texture version")
	var live := ComputeFilter.new()
	var comp := live.compile_file(path, Vector2i(8, 8))
	check.call(bool(comp.get("ok", false)), "Live RD compiles repeated SAVE shader")
	if comp.get("ok", false):
		var texture := ImageTexture.create_from_image(source)
		var first: WeakRef = weakref(texture)
		check.call(live.schedule_gpu_dispatch(texture), "Live RD schedules repeated SAVE shader")
		texture = null # Drop before a separate render thread consumes the queued work.
		for i in 3:
			await tree.process_frame
		var actual: Image = await read_texture.call(live.output_texture, 8, 8)
		check.call(actual != null and actual.get_data() == expected.get_data(), "Live RD preserves all 64 red pixels of first texture version")
		check.call(first.get_ref() == null, "Completed dispatch does not pin the first borrowed input")

		# A different, immediately released source must survive submission and
		# invalidate the old cached bindings without freeing an already dead set.
		texture = ImageTexture.create_from_image(expected)
		var second: WeakRef = weakref(texture)
		check.call(live.schedule_gpu_dispatch(texture), "Live RD accepts a replacement after the first source is released")
		texture = null
		for i in 3:
			await tree.process_frame
		var replaced: Image = await read_texture.call(live.output_texture, 8, 8)
		check.call(replaced != null and replaced.get_data() == source.get_data(), "Replacement input yields all 64 blue pixels, not stale red")
		check.call(second.get_ref() == null and live.get_dispatch_count() == 2 and not live.has_runtime_error(), "Two submitted inputs release normally without a stale dispatch")
	var state := live._state
	live.dispose()
	var teardown := {"done": false}
	RenderingServer.call_on_render_thread(func() -> void:
		teardown.done = state == null or (state.disposed and state.cached_uniform_sets.is_empty() and state.tex_pool.is_empty())
	)
	for i in 3:
		await tree.process_frame
	check.call(teardown.done, "Released inputs allow complete render-thread teardown")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await tree.process_frame
