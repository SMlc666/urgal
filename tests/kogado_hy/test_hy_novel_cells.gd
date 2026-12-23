extends SceneTree

const SubWin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
const Layout := preload("res://engines/kogado_hy/profiles/sr_original_layout.gd")
var failures := 0
var checks := 0

class ProbePlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass


func _initialize() -> void:
	call_deferred("_run")


func check(actual: Variant, expected: Variant, label: String) -> void:
	checks += 1
	if actual != expected:
		failures += 1
		push_error("%s: expected %s, got %s" % [label, expected, actual])


func _run() -> void:
	var cases: Array = [
		["ASCIIｶﾅ", -1, "", Vector2i.ZERO, "single-byte only"],
		["A雨ｶ音B", -1, "雨音", Vector2i(2, 0), "CP932 mixed cells"],
		["A雨ｶ音B", 3, "雨", Vector2i(2, 0), "reveal counts the original source prefix"],
		["Ａ!\n\n　うｶ終", -1, "Ａ\n\n　う終", Vector2i(3, 2), "explicit newline and indentation"],
		["ｱﾞ①～\n", -1, "①～\n", Vector2i(0, 1), "CP932 extension and trailing newline"],
		["あ".repeat(25) + "い。", -1, "あ".repeat(25), Vector2i(25, 0), "ordinary 26th cell clips packet"],
		["あ".repeat(25) + "1ｶ｝い", -1, "あ".repeat(25) + "｝", Vector2i(26, 0), "native trailing punctuation at cell 26"],
		["あ".repeat(26) + "\nあ", -1, "あ".repeat(25) + "\nあ", Vector2i(1, 1), "width does not silently create more rows"],
	]
	for c in cases:
		var got := SubWin.novel_cell_layout(c[0], c[1])
		check(got["visible"], c[2], c[4])
		check(got["cursor"], c[3], c[4])
	var vm := SR01ScriptVM.new()
	vm.message_buffer = "文字\n続き"
	vm._position_text(2, 3)
	vm.message_buffer += "Ａｶ今"
	var positioned := SubWin.novel_cell_layout(vm.message_buffer)
	check(positioned["cursor"], Vector2i(4, 3), "VM 0x47 position + mixed text")
	check(positioned["visible"], "文字\n続き\n\n　　Ａ今", "VM preserves prior lines")
	for hz in [5, 15, 30, 60, 144]:
		_test_clock(hz)
	_test_paint()
	_test_settled_novel_layout()
	_test_glyph_coverage_vs_clip()
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		await _real(game)
	print("NovelText layout: ", checks, " checks; failures=", failures)
	quit(1 if failures else 0)


func _test_settled_novel_layout() -> void:
	var panel := SubWin.new()
	var text := "あ".repeat(25) + "。\nA雨ｶ音"
	var first := panel._novel_layout_for_draw(text, text.length(), true)
	check(first, SubWin.novel_cell_layout(text), "whole layout preserves punctuation and mixed CP932 cells")
	check(is_same(first, panel._novel_layout_for_draw(text, text.length(), true)), true, "identical completed wait reuses pure layout")
	var prefix := panel._novel_layout_for_draw(text, 3, true)
	check(prefix, SubWin.novel_cell_layout(text, 3), "a restored reveal cannot borrow the full settled text")
	check(is_same(first, prefix), false, "partial source prefix remains outside the cache")
	check(is_same(first, panel._novel_layout_for_draw(text, text.length(), false)), false, "live reveal never consumes a settled entry")
	for replacement in [text + "終", text.replace("雨", "空"), "別頁", "\n　書信"]:
		var next := panel._novel_layout_for_draw(replacement, replacement.length(), true)
		check(next, SubWin.novel_cell_layout(replacement), "append, equal-length edit, page and positioned source preserve the cursor")
		check(is_same(first, next), false, "changed source cannot return the old layout")
	var big := "書".repeat(SubWin.NOVEL_WAIT_LAYOUT_LIMIT + 1)
	var large := panel._novel_layout_for_draw(big, big.length(), true)
	check(is_same(large, panel._novel_layout_for_draw(big, big.length(), true)), false, "oversized malformed pages aren't retained")
	var empty := panel._novel_layout_for_draw("ASCIIｶﾅ", 7, true)
	check(is_same(empty, panel._novel_layout_for_draw("ASCIIｶﾅ", 7, true)), false, "no absent-cell result is negatively cached")
	var live := panel._novel_layout_for_draw(text, text.length(), true)
	panel.clear_novel_wait_layout()
	var reset := panel._novel_layout_for_draw(text, text.length(), true)
	check(is_same(live, reset), false, "scene or slot reset releases the old entry")
	check(reset, live, "reset doesn't change the same valid page's logical layout")
	panel.bind({}, func(_asset: String) -> UrgalSurface: return null)
	check(is_same(reset, panel._novel_layout_for_draw(text, text.length(), true)), false, "form rebinding releases the prior entry")


func _test_clock(hz: int) -> void:
	var p := ProbePlayer.new()
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	p._ensure_initialized()
	p.app_state = p.AppState.AVG
	vm.novel_mode = true
	vm.message_visible = true
	vm.waiting_click = true
	for i in hz:
		p._process(1.0 / hz)
		var expected := int((i + 1) * 30 / hz)
		check(p.build_avg_render_state().wait_tick, expected, "visible wait %d Hz sample %d" % [hz, i])
	p.avg_mes_visible = false
	p._process(0.1)
	p.avg_mes_visible = true
	vm.message_visible = false
	p._process(0.1)
	vm.message_visible = true
	vm.waiting_click = false
	p._process(0.1)
	vm.waiting_click = true
	check(p.build_avg_render_state().wait_tick, 30, "hidden and non-wait frames freeze the clock")
	vm.novel_mode = false
	p._process(0.1)
	check(p.build_avg_render_state().wait_tick, 3, "MesWait owns its own clock")
	vm.novel_mode = true
	check(p.build_avg_render_state().wait_tick, 30, "NovelWait phase survives MesWin")
	check(vm.waiting_click, true, "animation never consumes input")
	p.free()


func _test_paint() -> void:
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(UrgalVFS.new(), fb)
	var art := UrgalSurface.new(20, 140, Color.BLACK)
	for i in 7:
		art.image.fill_rect(Rect2i(0, i * 20, 20, 20), Color8(10 + i, 11, 12))
	sr._surface_cache["SR/MesWait"] = art
	var ui := sr._avg_panels()
	var state := {"novel_mode": true, "message": "　雨\n　音", "waiting_click": true, "wait_tick": 0}
	ui.tree.set_rect("NovelWin", Rect2i(2, 4, 636, 472))
	ui.tree.set_rect("NovelText", Rect2i(72, 32, 520, 380))
	for tick in [0, 2, 3, 6, 9, 12, 15, 18, 21, 3]:
		state.wait_tick = tick
		sr.render_avg_frame(state)
		check(ui.tree.rect("NovelWait").position, Vector2i(114, 60), "local cursor and both parent offsets")
		check(fb.surface.image.get_pixel(114, 60).r8, 10 + int(tick / 3) % 7, "atlas frame from snapshot %d" % tick)
	state.waiting_click = false
	sr.render_avg_frame(state)
	check(ui.tree.visible("NovelWait"), false, "no marker while revealing")
	state.waiting_click = true
	state.novel_mode = false
	sr.render_avg_frame(state)
	check(ui.tree.visible("NovelWait"), false, "no stale novel marker")
	check(ui.tree.rect("MesWait").position, Vector2i(612, 452), "ordinary MesWait remains fixed")
	check(fb.surface.image.get_pixel(612, 452).r8, 11, "ordinary wait atlas")
	fb.free()


func _generated_glyph(font: HyBitmapFont, character: String, size: Vector2i, offset: Vector2i) -> void:
	# Seed only the data a font atlas supplies. The game's real glyph lookup,
	# missing-glyph fallback, wrap, clipping and compositing remain active.
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	font._glyph_cache[character.unicode_at(0)] = {"img": image, "off": offset, "adv": 20}


func _last_white_ink(image: Image, box: Rect2i) -> int:
	# Ignore the stock black drop shadow. Count neither rendered characters
	# nor non-transparent pixels belonging to an adjacent row.
	for y in range(box.end.y - 1, box.position.y - 1, -1):
		for x in range(box.position.x, box.end.x):
			var pixel := image.get_pixel(x, y)
			if pixel.a > 0.9 and pixel.r > 0.9:
				return y
	return -1


func _show_text(ui: SubWin, font: HyBitmapFont, line: String, choice: bool) -> Image:
	var dst := UrgalSurface.new(Layout.SCREEN_W, Layout.SCREEN_H, Color.TRANSPARENT)
	var state := {"message": "" if choice else line, "mes_visible": not choice,
		"choices": PackedStringArray([line]) if choice else PackedStringArray()}
	ui.draw(dst, font, state)
	return dst.image


func _test_glyph_coverage_vs_clip() -> void:
	# The explicit empty stack excludes all host fonts. The uniquely seeded
	# glyphs fit regardless of platform; absent glyphs use production fallback.
	var font := HyBitmapFont.new(Layout.MES_FONT_SIZE, [])
	_generated_glyph(font, "汉", Vector2i(7, 10), Vector2i(0, -10))
	_generated_glyph(font, "あ", Vector2i(8, 11), Vector2i(0, -11))
	_generated_glyph(font, "A", Vector2i(6, 9), Vector2i(0, -9))
	var ui := SubWin.new()
	var form := SubWin._fallback()
	form["class"] = "TSubWinUnit"
	ui.bind(form, func(_path: String) -> UrgalSurface: return null)
	check(ui.authored, true, "production TSubWinUnit binds generated layout")
	var absent := 0x10fffd
	for choice in [false, true]:
		var name := "choice" if choice else "Mes"
		var box := ui._row(0) if choice else ui.tree.rect("MesText")
		for letter in ["汉", "あ", "A"]:
			var positive := _show_text(ui, font, letter, choice)
			check(_last_white_ink(positive, box), box.position.y + Layout.MES_FONT_SIZE - 4,
				name + " positive fixture visibly paints " + letter)
			check(font.missing.has(letter.unicode_at(0)), false, name + " resolved glyph is covered")
		var missing := _show_text(ui, font, String.chr(absent), choice)
		var hollow := box.position + Vector2i(1, 1)
		check(missing.get_pixelv(hollow).r > 0.9 and missing.get_pixelv(hollow + Vector2i(2, 2)).a < 0.01,
			true, name + " missing glyph paints an explicitly hollow box")
		check(font.missing.has(absent), true, name + " placeholder is not coverage")
		var spaces := _show_text(ui, font, " 　", choice)
		check(spaces.get_used_rect().has_area() or font.missing.has(32) or font.missing.has(0x3000),
			false, name + " half/full-width spaces are intentional blanks")
		var procedural := _show_text(ui, font, "≒", choice)
		check(_last_white_ink(procedural, box) >= 0 and not font.missing.has(0x2252),
			true, name + " known procedural symbol is neither blank nor a missing glyph")
	# Exactly the same resolved, generated ink goes through the same font
	# painter and baseline. Only the actual SelText row clips the final pixel.
	_generated_glyph(font, "层", Vector2i(6, 19), Vector2i(0, -15))
	var slot := ui._row(0)
	var expanded := Rect2i(slot.position, slot.size + Vector2i(0, 4))
	var reference := UrgalSurface.new(Layout.SCREEN_W, Layout.SCREEN_H, Color.TRANSPARENT)
	font.draw_text_wrapped(reference, "层", expanded, Color.WHITE, Color(0, 0, 0, 0.85), Layout.SEL_ROW_HEIGHT)
	var clipped := _show_text(ui, font, "层", true)
	check(font.missing.has("层".unicode_at(0)), false, "clip-only fixture is a covered glyph")
	check(_last_white_ink(clipped, expanded), slot.end.y - 1, "actual choice clip retains the visible interior")
	check(_last_white_ink(reference.image, expanded), slot.end.y, "same uncut glyph has ink beyond choice clip")
	check(clipped.get_region(slot).get_data(), reference.image.get_region(slot).get_data(),
		"identical overlapping choice pixels isolate geometry as the only difference")


func _real(game: String) -> void:
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p) or (not p.engine.is_booted and p.boot_game(game) != OK):
		check(false, true, "isolated boot")
		p.free()
		return
	p.set_process(false)
	await process_frame
	var bounds := p.framebuffer.get_global_rect()
	var ratio := minf(bounds.size.x / 640.0, bounds.size.y / 480.0)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = bounds.get_center() + (Vector2(p.surface_renderer.title_rect("start").get_center()) - Vector2(320, 240)) * ratio
		root.push_input(event, true)
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_title_entry(p), true, "window Start finishes the title entry")
	check(p.app_state, p.AppState.AVG, "window Start")
	var vm := p.engine.vm
	var ui := p.surface_renderer._avg_panels()
	check(ui.authored, true, "native TSubWinUnit")
	var checkpoints := [
		[134, true, Vector2i(23, 8), [0, 0, 0, 0, 0, 0, 0, 0, 23]],
		[174, false, Vector2i(23, 0), [23]],
		[210, true, Vector2i(18, 0), [18]],
		[230, true, Vector2i(23, 1), [18, 23]],
		[272, true, Vector2i(3, 5), [18, 23, 0, 25, 25, 3]],
	]
	for c in checkpoints:
		for _tick in range(600):
			if vm.waiting_click and not vm.revealing_text:
				break
			p._process(0.25)
		var confirmed: bool = vm.current_scene_alias == "a01" and vm.pc == c[0] and vm.waiting_click and not vm.revealing_text
		check(confirmed, true, "a01 wait %d" % c[0])
		if not confirmed:
			break
		check(vm.novel_mode, c[1], "mode %d" % c[0])
		var id := "NovelWait" if vm.novel_mode else "MesWait"
		var pos := Vector2i(60, 48) + Vector2i(c[2]) * Vector2i(20, 24) if vm.novel_mode else Vector2i(612, 452)
		check(ui.tree.visible(id), true, "visible wait %d" % vm.pc)
		check(ui.tree.rect(id).position, pos, "live wait %d" % vm.pc)
		print("A01 ", vm.pc, " ", id, " ", ui.tree.rect(id).position)
		if vm.novel_mode:
			var layout := SubWin.novel_cell_layout(vm.message_buffer)
			var widths: Array[int] = []
			for row in layout["rows"]:
				widths.append(row.length())
			check(layout["cursor"], c[2], "native cell expectation %d" % c[0])
			check(widths, c[3], "port row lengths %d" % c[0])
		var strip := p.surface_renderer.load_surface("SR/MesWait")
		if strip == null or strip.image.get_size() != Vector2i(20, 140):
			check(false, true, "real wait strip")
			break
		var shot := p.framebuffer.surface.image.get_region(Rect2i(pos, Vector2i(20, 20)))
		var without := p.build_avg_render_state()
		without.waiting_click = false
		p.surface_renderer.render_avg_frame(without)
		var expected := UrgalSurface.new(20, 20)
		expected.image.blit_rect(p.framebuffer.surface.image, Rect2i(pos, Vector2i(20, 20)), Vector2i.ZERO)
		check(shot.get_data() != expected.image.get_data(), true, "wait makes a visible difference")
		expected.blit_alpha(strip, Rect2i(0, ui.tree.frame(id) * 20, 20, 20), Vector2i.ZERO)
		check(shot.get_data() == expected.image.get_data(), true, "native wait atlas at live cursor")
		p._render_current_state()
		if vm.pc == 134:
			var snapshot := p.build_avg_render_state()
			var tile := ui.tree.frame(id)
			p._process(0.1)
			check(ui.tree.frame(id), (tile + 1) % 7, "live DFM wait advances once in 100ms")
			p.surface_renderer.render_avg_frame(snapshot)
			check(ui.tree.frame(id), tile, "rendering an earlier snapshot restores its phase")
			p._render_current_state()
			check(ui.tree.frame(id), (tile + 1) % 7, "repainting did not advance the clock")
		if vm.pc != 272:
			p.advance_or_confirm()
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
