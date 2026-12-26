extends RefCounted

const Fixture := preload("res://tests/siglus/native_texture_frame_contract.gd")
const TARGET := "rt_emote_7"
const HISTORY := "__emote_feedback_rt_emote_7"

class Recorder extends Fixture.EmoteDispatchRecorder:
	var creates := 0
	func create_rt_buffer(data: PackedByteArray) -> RID:
		creates += 1; return super.create_rt_buffer(data)
	func dispatch_sprite_2d(_t: RID, _w: int, _h: int, _c: String, _m: String,
			_catalog: Dictionary, _params: PackedFloat32Array, _overlay: RID = RID(), _wipe_key: String = "") -> Dictionary:
		return {"ok": true}


static func _frame(material: String, version: Variant, show: bool, width := 8) -> Dictionary:
	var plan := Fixture._plan([TARGET] if show else [], "")
	plan.passes[0].clear_color = [0,0,0,0]
	if material == "free": return plan
	var cmd := Fixture._emote_command(1, {"tex0": null if material == "history" else material}, material == "history")
	var pass_plan := {"name": "emote_compose_7", "render_target": TARGET, "clear_color": [0,0,0,0],
		"target_size": [width,4], "commands": [cmd], "target_version": version}
	plan.passes.push_front(pass_plan)
	return plan


static func run(check: Callable, vulkan: bool) -> void:
	var r := UrgalSiglusGodotRenderer.new()
	var trace := Recorder.new()
	if not vulkan: r._rd_backend = trace
	var a := Fixture._row(2)
	var b := Fixture._row(12)
	r.register_texture("a", 8, 4, a.pixels); r.register_texture("b", 8, 4, b.pixels)
	var first := r.execute_draw_plan(_frame("a", "1", true))
	var original: Dictionary = r._textures.get(TARGET, {})
	check.call(first.ok and not original.is_empty() and (not vulkan or original.rgba8 == a.pixels), "E-mote first live target")
	if not first.ok or original.is_empty(): return
	var count := trace.creates
	var held := r.execute_draw_plan(_frame("a", "1", false))
	check.call(held.ok and is_same(original,r._textures.get(TARGET)) and (vulkan or (trace.stages.size() == 1
		and trace.creates == count + 1)), "Same hidden packet retains its exact output, with no E-mote dispatch/upload")
	var changed := r.execute_draw_plan(_frame("b", "2", false))
	var updated: Dictionary = r._textures.get(TARGET, {})
	var visible := r.execute_draw_plan(_frame("b", "2", true))
	check.call(changed.ok and visible.ok and not is_same(original,updated) and is_same(updated,r._textures.get(HISTORY))
		and (visible.rgba8 == b.pixels if vulkan else trace.stages.size() == 2), "Hidden update takes effect once; reappearing reuses that update")
	var invalid := _frame("a","3", true)
	var bad: Dictionary = _frame("absent","4", true).passes[0]
	bad.render_target = "rt_emote_99"; bad.name = "emote_compose_99"
	invalid.passes.append(bad)
	var refused := r.execute_draw_plan(invalid)
	check.call(not refused.ok and is_same(updated,r._textures.get(HISTORY)) and not r._textures.has("rt_emote_99"),
		"Failure after a provisional composition cannot replace prior committed history")
	var cleared := r.execute_draw_plan(_frame("free", null, false))
	check.call(cleared.ok and not r._textures.has(TARGET) and not r._textures.has(HISTORY)
		and r._textures.has("a") and r._textures.has("b"), "FREE retires only the departed compositor target/alias")
	var prior_calls := trace.stages.size()
	var fresh := r.execute_draw_plan(_frame("history","2", true))
	var zero := PackedByteArray(); zero.resize(8 * 4 * 4)
	check.call(fresh.ok and (fresh.rgba8 == zero if vulkan else trace.stages.size() == prior_calls),
		"A new owner using the same name/version cannot consume old feedback")
	r.execute_draw_plan(_frame("a","3", true))
	prior_calls = trace.stages.size()
	var resized := r.execute_draw_plan(_frame("history","3", false, 4))
	var smaller: Dictionary = r._textures.get(TARGET, {})
	var small_zero := PackedByteArray(); small_zero.resize(4 * 4 * 4)
	check.call(resized.ok and smaller.get("width") == 4 and (smaller.rgba8 == small_zero if vulkan else trace.stages.size() == prior_calls),
		"A target resize creates empty history even when its version is unchanged")
	r.register_texture(TARGET, 8, 4, b.pixels)
	var manual: Dictionary = r._textures[TARGET]
	r.execute_draw_plan(_frame("free", null, false))
	check.call(is_same(manual, r._textures.get(TARGET)) and not r._textures.has(HISTORY),
		"Retiring a compositor never deletes a name rebound by a manual registration")
	prior_calls = trace.stages.size()
	var initial_zero := r.execute_draw_plan(_frame("a","0",true))
	check.call(initial_zero.ok and not r._textures.has(HISTORY) and (initial_zero.rgba8 == zero if vulkan else trace.stages.size() == prior_calls),
		"Fresh upstream version zero is transparent and has no valid feedback")
	for token: Variant in ["0","18446744073709551615","",null,1,"01","-1","+1","２","18446744073709551616","999999999999999999999"]:
		var decoded := UrgalRenderIR.normalize_json_draw_plan(JSON.stringify(_frame("a",token,false)))
		var validated := r.build_rd_pass_descriptors(decoded.plan)
		check.call(validated.ok == (token in ["0","18446744073709551615"]), "Canonical u64 target version: %s" % str(token))
	if vulkan: r.dispose_rd()
