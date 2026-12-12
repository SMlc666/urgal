extends SceneTree
const Style = preload("res://scripts/native_text_style.gd")
const Surface = preload("res://scripts/native_glyph_text.gd")
const Readback = preload("res://scripts/native_window_text_readback.gd")

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(90, 90)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var label := RichTextLabel.new()
	viewport.add_child(label)
	label.size = Vector2(viewport.size)
	label.scroll_active = false
	var authored := {"font":{"face":"DejaVu Sans", "size":"-25"}, "arrange":{"line_height":"32"}}
	var content := "ABC,\nXYZ"
	# Keep a deliberately different text in the metadata label. No part of
	# it may reach the actual framebuffer.
	label.text = "WRONG"
	Style.apply(label, authored)
	Surface.bind(label, content, authored, false, 3, Vector3.ZERO, true)
	var cpu := Image.create(90, 90, false, Image.FORMAT_RGBA8)
	var complete := Readback.paint(cpu, content, Vector2i.ZERO, authored, false, 3, Vector3.ZERO, Readback.Budget.new(), true)
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var screen := viewport.get_texture().get_image()
	var hits := 0
	var divergent := 0
	if screen != null:
		for y in screen.get_height():
			for x in screen.get_width():
				var a := cpu.get_pixel(x, y).a > 0.25
				var b := screen.get_pixel(x, y).a > 0.25
				if a and b:
					hits += 1
				if a != b:
					divergent += 1
	viewport.queue_free()
	await process_frame
	await process_frame
	if not complete or hits < 100 or divergent > 5:
		printerr("FAIL font glyph screen/CPU overlap=%d divergent=%d complete=%s" % [hits, divergent, complete])
		quit(1)
		return
	print("font screen/CPU overlap=%d divergent=%d" % [hits, divergent])
	print("PASS native glyph framebuffer and CPU readback")
	quit()
