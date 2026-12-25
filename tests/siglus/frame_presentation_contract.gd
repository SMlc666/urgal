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
	var first := a.execute_draw_plan(plan, fb, false)
	check.call(first == {"ok": true} and not a._last_capture.has("sha256"), "Normal presentation omits inspector descriptors and does not hash the frame")
	var want_frame := Image.create_empty(8, 4, false, Image.FORMAT_RGBA8)
	want_frame.fill(Color.GREEN)
	check.call(fb.surface != null and fb.surface.image.get_data() == want_frame.get_data(), "Normal presentation delivers every clear pixel to the framebuffer")
	var capture := a.get_last_frame_capture()
	var expected_hash := HashingContext.new()
	expected_hash.start(HashingContext.HASH_SHA256)
	expected_hash.update(want_frame.get_data())
	check.call(capture.get("sha256", "") == expected_hash.finish().hex_encode() and capture.get("rgba8") == want_frame.get_data(), "Requested digest belongs to the exact submitted bytes")
	plan.passes[0].clear_color = [0.0, 0.0, 1.0, 1.0]
	var next := a.execute_draw_plan(plan, fb, true)
	check.call(next.get("ok", false) and next.get("rd_passes", []).size() == 1 and next.get("rgba8") != want_frame.get_data()
		and next.get("frame_capture", {}).get("sha256", "") != capture.get("sha256", ""), "Detailed execution retains descriptors and a fresh capture")
	var malformed := Fixture._plan(["a"], "")
	malformed.passes[0].commands[0]["scissor_rect"] = {"left": 2, "top": 0, "right": 1, "bottom": 2}
	var fail := a.execute_draw_plan(malformed, fb, false)
	check.call(not fail.ok and "inverted clip rect" in fail.error and a.get_last_frame_capture().is_empty(), "Lightweight execution rejects the same malformed clip before presenting")
	fb.free()
	if vulkan: a.dispose_rd()
