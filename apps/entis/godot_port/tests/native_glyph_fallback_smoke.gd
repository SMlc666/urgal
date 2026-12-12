extends SceneTree
const Layout = preload("res://scripts/native_text_layout.gd")
const Surface = preload("res://scripts/native_glyph_text.gd")
const Readback = preload("res://scripts/native_window_text_readback.gd")

const PRIMARY_PATH := "res://tests/fixtures/fonts/EntisCJKCoverageFixture-Regular.otf"
const RESTORED := "２０４，。"
const SIZE := 24
const STEP := 34
const EXTENT := Vector2i(780, 112)


func _initialize() -> void:
	_run.call_deferred()


func _font(path: String) -> FontFile:
	var file := FontFile.new()
	file.load_dynamic_font(path)
	# load_dynamic_font resets preferences, so disable system substitution
	# afterwards to make the partial-coverage case independent of the OS.
	file.allow_system_fallback = false
	return file


func _run() -> void:
	var primary := _font(PRIMARY_PATH)
	var symbols := Layout._symbol_font()
	var server := TextServerManager.get_primary_interface()
	var witness := "重量的话绝对是２０斤以上。\n连上网之后，估计这家伙就会２４小时宅在房间里了吧。\n斤 　\u200d\ufe0f" + String.chr(0xf0000)
	var valid := symbols != null and primary.has_char(0x65a4) and not primary.has_char(0xff12)
	if not valid:
		printerr("FAIL glyph fallback fixture or bundled font is unavailable")
		quit(1)
		return
	var plan := Layout.build(witness, primary, SIZE, EXTENT.x, {"line_height": STEP}, true)
	var cpu := Image.create(EXTENT.x, EXTENT.y, false, Image.FORMAT_RGBA8)
	valid = Readback._paint_layout(cpu, plan, Vector2i.ZERO, {}, false, -1, Vector3.ZERO, Readback.Budget.new()) and valid
	var layout_by_index := {}
	var restored := 0
	for entry: Dictionary in plan.placements:
		var index: int = entry.index
		var cp := witness.unicode_at(index)
		var glyph: Dictionary = entry.glyph
		layout_by_index[index] = entry
		if RESTORED.contains(witness[index]):
			restored += 1
			valid = (symbols.get_rids().has(glyph.font_rid)
				and glyph.index == server.font_get_glyph_index(glyph.font_rid, SIZE, cp, 0)
				and _cell_has_pixels(cpu, entry.at)) and valid
		elif cp == 0xf0000:
			valid = (symbols.get_rids().has(glyph.font_rid)
				and glyph.index == server.font_get_glyph_index(glyph.font_rid, SIZE, Layout.MISSING_GLYPH, 0)
				and _cell_has_pixels(cpu, entry.at)) and valid
		else:
			valid = primary.get_rids().has(glyph.font_rid) and valid
	# Source-index accounting includes whitespace and format controls. The
	# shape glyph index may differ but the original Unicode and reveal
	# indices stay intact. Every restored digit occupies exactly one em.
	var start := witness.find("２０斤")
	var quote := witness.find("２４小时")
	valid = restored == 7 and valid
	valid = layout_by_index[start + 2].at.x - layout_by_index[start].at.x == 2 * SIZE and valid
	valid = layout_by_index[quote + 2].at.x - layout_by_index[quote].at.x == 2 * SIZE and valid
	valid = not layout_by_index.has(witness.find("\u200d")) and valid
	valid = not layout_by_index.has(witness.find("\ufe0f")) and valid
	var custom := _font(Layout.SYMBOL_FONT_PATH) if FileAccess.file_exists(Layout.SYMBOL_FONT_PATH) else null
	if custom != null:
		var mixed := Layout.build("斤２", primary, SIZE, EXTENT.x, {}, false, custom)
		valid = primary.get_rids().has(mixed.placements[0].glyph.font_rid) and valid
		valid = custom.get_rids().has(mixed.placements[1].glyph.font_rid) and valid
	# Where the platform supplies a glyph, retain it even when only the
	# secondary (authored, in replace mode) allows system fallback.
	var platform_secondary := _font(PRIMARY_PATH)
	platform_secondary.allow_system_fallback = true
	var platform_glyph := Layout._shape(0x3002, platform_secondary, SIZE, server, TextLine.new()).glyph as Dictionary
	if Layout._has_glyph(platform_glyph):
		var mixed := Layout.build("。", primary, SIZE, EXTENT.x, {}, false, platform_secondary)
		valid = mixed.placements[0].glyph.font_rid == platform_glyph.font_rid and valid
		print("secondary platform fallback selected before bundled fallback")
	var partial := Image.create(EXTENT.x, EXTENT.y, false, Image.FORMAT_RGBA8)
	valid = Readback._paint_layout(partial, plan, Vector2i.ZERO, {}, false, start + 1, Vector3.ZERO, Readback.Budget.new()) and valid
	valid = _cell_has_pixels(partial, layout_by_index[start].at) and not _cell_has_pixels(partial, layout_by_index[start + 1].at) and valid

	if "--require-render" in OS.get_cmdline_user_args():
		valid = (await _check_framebuffer(plan, cpu)) and valid
	if not valid:
		printerr("FAIL glyph fallback does not preserve glyphs, source placements, width, priority or visible pixels")
		quit(1)
		return
	print("PASS per-codepoint glyph fallback with fullwidth spacing, private-use marker and CPU readback")
	quit(0)


func _cell_has_pixels(image: Image, at: Vector2i) -> bool:
	for y in range(at.y - STEP + 1, at.y + 2):
		for x in range(at.x, at.x + SIZE):
			if image.get_pixel(x, y).a > 0.25:
				return true
	return false


func _check_framebuffer(plan: Dictionary, cpu: Image) -> bool:
	var viewport := SubViewport.new()
	viewport.size = EXTENT
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var view: Control = Surface.new()
	view.size = Vector2(EXTENT)
	view._layout = plan
	viewport.add_child(view)
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var screen := viewport.get_texture().get_image()
	var overlap := 0
	var divergent := 0
	if screen != null:
		for y in EXTENT.y:
			for x in EXTENT.x:
				var a := cpu.get_pixel(x, y).a > 0.25
				var b := screen.get_pixel(x, y).a > 0.25
				if a and b:
					overlap += 1
				if a != b:
					divergent += 1
	viewport.queue_free()
	await process_frame
	print("fallback framebuffer/CPU alpha overlap=%d divergent=%d" % [overlap, divergent])
	return overlap > 2000 and divergent <= 5
