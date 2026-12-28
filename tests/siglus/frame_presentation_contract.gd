extends RefCounted

const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const Fixture := preload("res://tests/siglus/native_texture_frame_contract.gd")


static func run(check: Callable, vulkan: bool) -> void:
	var exact := true
	# Exhaust each byte value and the double-precision neighbors of each
	# half-byte boundary; the previous byte loop is the independent expectation.
	for n in 256:
		for offset: float in [0.0, 0.5 - 1e-8, 0.5, 0.5 + 1e-8]:
			var r := (float(n) + offset) / 255.0
			var channels := [r, 1.0 - r, r * 1.125 - 0.0625, r * 0.5]
			var pixel := PackedByteArray()
			for c: float in channels:
				pixel.append(clampi(int(round(c * 255.0)), 0, 255))
			var want := PackedByteArray()
			for i in 6: want.append_array(pixel)
			exact = exact and Renderer._clear_rgba8_buffer(3, 2, channels) == want
	check.call(exact, "Native clear fill preserves all 1024 old scalar quantization cases byte-for-byte")
	check.call(Renderer._clear_rgba8_buffer(1, 1, null) == PackedByteArray([0, 0, 0, 255]), "Missing clear remains opaque black")
	var a := Renderer.new()
	if not vulkan:
		a._rd_backend = Fixture.EmoteDispatchRecorder.new()
	var fb := Framebuffer.new()
	var plan := Fixture._plan([], "")
	plan.passes[0].clear_color = [0.0, 1.0, 0.0, 1.0]
	check.call(a.resident_plan_supported(plan) and a.resident_plan_supported(Fixture._plan(["img_ordinary"], ""))
		and not a.execute_resident_draw_plan(plan, RID(), 1).ok,
		"Only the real global backend, not an unowned renderer, may accept an ordinary resident plan")
	var history := Fixture._plan(["rt_emote_17"], "")
	var wrong_target := plan.duplicate(true)
	wrong_target.passes[0].render_target = "rt_other"
	var oversized := plan.duplicate(true)
	oversized.logical_size = [8192,8192]
	var many := Fixture._plan([], "")
	for i in 256:
		many.passes[0].commands.append(Fixture._plan(["img_ordinary"], "").passes[0].commands[0])
	check.call(not a.resident_plan_supported(history) and not a.resident_plan_supported(wrong_target)
		and not a.resident_plan_supported(oversized) and not a.resident_plan_supported(many),
		"Resident scope rejects owned history, foreign output and unbounded target/command resources")
	var submitted_images: Array[PackedByteArray] = []
	fb.canvas_submitted.connect(func(_seq: int, _time: int, image: Image): submitted_images.append(image.get_data()))
	var first := a.execute_draw_plan(plan, fb, false)
	check.call(first == {"ok": true} and not a._last_capture.has("sha256"), "Normal presentation omits inspector descriptors and does not hash the frame")
	var want_frame := Image.create_empty(8, 4, false, Image.FORMAT_RGBA8)
	want_frame.fill(Color.GREEN)
	check.call(fb.surface != null and fb.surface.image.get_data() == want_frame.get_data(), "Normal presentation delivers every clear pixel to the framebuffer")
	check.call(submitted_images == [want_frame.get_data()], "First actual local frame is published once, with no provisional black frame")
	var capture := a.get_last_frame_capture()
	var expected_hash := HashingContext.new()
	expected_hash.start(HashingContext.HASH_SHA256)
	expected_hash.update(want_frame.get_data())
	check.call(capture.get("sha256", "") == expected_hash.finish().hex_encode() and capture.get("rgba8") == want_frame.get_data(), "Requested digest belongs to the exact submitted bytes")
	plan.passes[0].clear_color = [0.0, 0.0, 1.0, 1.0]
	# An absent CPU surface has the same local handoff condition as a
	# bound resident GPU texture. Actual Texture2DRD is tested by the GPU gate.
	var prior_texture := fb.texture
	fb.surface = null
	submitted_images.clear()
	var next := a.execute_draw_plan(plan, fb, true)
	check.call(submitted_images.size() == 1 and submitted_images[0] == next.get("rgba8"),
		"Local handoff from absent CPU surface emits only the complete actual frame")
	check.call(fb.texture == prior_texture, "Same-size completed local handoff reuses the existing CPU texture")
	check.call(next.get("ok", false) and next.get("rd_passes", []).size() == 1 and next.get("rgba8") != want_frame.get_data()
		and next.get("frame_capture", {}).get("sha256", "") != capture.get("sha256", ""), "Detailed execution retains descriptors and a fresh capture")
	var malformed := Fixture._plan(["a"], "")
	malformed.passes[0].commands[0]["scissor_rect"] = {"left": 2, "top": 0, "right": 1, "bottom": 2}
	var retained := fb.texture
	fb.surface = null
	submitted_images.clear()
	var fail := a.execute_draw_plan(malformed, fb, false)
	check.call(submitted_images.is_empty() and fb.texture == retained and fb.surface == null,
		"Rejected local handoff leaves the prior display and emits no provisional frame")
	check.call(not fail.ok and "inverted clip rect" in fail.error and a.get_last_frame_capture().is_empty(), "Lightweight execution rejects the same malformed clip before presenting")
	check.call(not fb.present_rgba8(Vector2i(7, 5), PackedByteArray([1,2,3,4]))
		and not fb.present_rgba8(Vector2i(-1, 5), PackedByteArray()) and fb.texture == retained
		and fb.surface == null and submitted_images.is_empty(),
		"Malformed CPU framebuffer handoff retains the actual old display")
	var resized := plan.duplicate(true)
	resized.logical_size = [7, 5]
	var actual_resize := a.execute_draw_plan(resized, fb, true)
	check.call(actual_resize.ok and submitted_images.size() == 1 and submitted_images[0] == actual_resize.get("rgba8")
		and fb.logical_size == Vector2i(7, 5) and fb.texture != retained,
		"Local resize binds exactly one complete new frame after successful rendering")
	fb.free()
	if vulkan: a.dispose_rd()
