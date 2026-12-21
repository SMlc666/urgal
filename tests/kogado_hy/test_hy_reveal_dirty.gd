extends SceneTree

## Actual AVG renderer and Window ingress; no original art, timing wall clock
## or actual display assumptions.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const STATIC_TEXT := "ABCDEFGHIJKLMNOP"
const NOVEL_TEXT := "あいうえお\nかきくけこ"
const CENTER := Vector2(20, 220)
const FIXTURE_GLYPH_OFFSET := Vector2i(1, -4)

var failures := 0


class Probe extends KogadoHyMainPlayer:
	var render_count := 0

	func _render_current_state() -> void:
		if app_state == AppState.AVG:
			render_count += 1
		super._render_current_state()


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _install_fixture_glyphs(font: HyBitmapFont, text: String) -> void:
	# Seed this test's glyph cache with owned coverage bitmaps, bypassing
	# only SystemFont/TextServer glyph lookup (hosted Linux may lack CJK).
	# Keep the actual wrapping, Novel CP932 layout, tint/shadow and blit.
	for i in text.length():
		var cp := text.unicode_at(i)
		if cp == 0x0a or cp == 0x0d or font._glyph_cache.has(cp):
			continue
		var ink := Image.create_empty(4, 5, false, Image.FORMAT_RGBA8)
		ink.fill_rect(Rect2i(0, 0, 1, 5), Color.WHITE)
		ink.set_pixel(3, 1 + cp % 4, Color.WHITE)
		font._glyph_cache[cp] = {"img": ink, "off": FIXTURE_GLYPH_OFFSET, "adv": 8}


func _open(text: String, novel: bool = false, protected: bool = false, raw: int = 100) -> Probe:
	var p := Probe.new()
	if not Isolation.attach(root, p):
		p.free()
		return null
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2.ZERO
	p.framebuffer.size = Vector2(640, 480)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var vm := p.engine.vm
	vm.strings = PackedStringArray(["", text])
	vm.code = PackedByteArray([1,0,1,0,0,0, 0x40,0, 0x49,0, 0x49,0])
	vm.novel_mode = novel
	vm.message_visible = true # Measure a settled panel, not its opening transition.
	vm.dispatch_override = protected
	vm.text_speed = 100
	p.config_state.set_slider_value("text_speed", raw)
	_install_fixture_glyphs(p.surface_renderer.font, text)
	p._step_vm_until_pause()
	p._render_current_state()
	p.render_count = 0
	return p


func _click(pressed: bool) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = CENTER
	mouse.pressed = pressed
	root.push_input(mouse, true)


func _ctrl(pressed: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_CTRL
	key.physical_keycode = KEY_CTRL
	key.location = KEY_LOCATION_LEFT
	key.pressed = pressed
	root.push_input(key, true)


func _sample(text: String, novel: bool, eager: bool) -> Dictionary:
	var p := _open(text, novel)
	if p == null:
		check(false, "isolated reveal replay")
		return {}
	var renders: Array[int] = []
	var cells: Array[int] = []
	var pc: Array[int] = []
	var fractions: Array[float] = []
	var images: Array[String] = []
	var frame_hash := HashingContext.new()
	var prev_data: PackedByteArray = p.framebuffer.surface.image.get_data()
	var text_rect := p.surface_renderer.subwin_rect("NovelText" if novel else "MesText")
	var baseline := Vector2i(0, p.surface_renderer.font._font_size - 3)
	var first_ink := text_rect.position + baseline + FIXTURE_GLYPH_OFFSET
	var before_ink := p.framebuffer.surface.image.get_pixelv(first_ink)
	check(text_rect.has_point(first_ink) and before_ink != Color.WHITE, "first glyph marker starts unpainted")
	for i in 60:
		# Anchor just beyond the exact 1-second mathematical boundary to
		# avoid platform floating point ties in the last nominal tick.
		var dt := 1.0 / 60.0 + (0.000001 if i == 0 else 0.0)
		if eager:
			p.avg_dirty = true
		var previous := p.render_count
		p._process(dt)
		renders.append(p.render_count - previous)
		cells.append(p.build_avg_render_state().visible_chars)
		pc.append(p.engine.vm.pc)
		fractions.append(p.avg_visible_chars)
		var expected_ink := before_ink if cells[-1] == 0 else Color.WHITE
		check(p.framebuffer.surface.image.get_pixelv(first_ink) == expected_ink,
			"first glyph coverage pixel follows visible prefix (novel=%s tick=%d)" % [novel, i])
		var current := p.framebuffer.surface.image.get_data()
		frame_hash.start(HashingContext.HASH_SHA256)
		frame_hash.update(current)
		images.append(frame_hash.finish().hex_encode())
		if i == 0:
			check(current == prev_data, "first fractional tick cannot change raster")
	var out := {"renders": renders, "count": p.render_count, "cells": cells,
		"pc": pc, "fractions": fractions, "images": images}
	if eager:
		p.avg_dirty = true
	p._process(2.0)
	if novel:
		check(p.engine.vm.pc == 8 and not p.engine.vm.waiting_click
			and p._presented_avg.visible_chars == text.length(),
			"NovelWin presents the completed line before the explicit click wait")
		p._process(1.0 / 30.0)
	frame_hash.start(HashingContext.HASH_SHA256)
	frame_hash.update(p.framebuffer.surface.image.get_data())
	out.final_wait = [p.engine.vm.pc, p.engine.vm.waiting_click, p.avg_visible_chars,
		frame_hash.finish().hex_encode()]
	p.free()
	return out


func _check_novel_submission() -> void:
	# The generated _open script executes 0x40 and a separate 0x49.
	# This witnesses only the port CPU frame/texture upload, not stock A01
	# timing or what a display scanned out.
	var p := _open("あい", true)
	check(p != null, "generated Novel submit route")
	if p == null:
		return
	var vm := p.engine.vm
	vm.active_bg = -3 # Built-in white; no original letter art.
	var rect := p.surface_renderer.subwin_rect("NovelText")
	var first := rect.position + Vector2i(0, p.surface_renderer.font._font_size - 3) + FIXTURE_GLYPH_OFFSET
	var second := first + Vector2i(20, 0)
	var marker := rect.position + Vector2i(40, 0)
	var control := marker + Vector2i(24, 0)
	var marker_color := Color8(43, 137, 81)
	p.surface_renderer._surface_cache["SR/MesWait"] = UrgalSurface.new(20, 140, marker_color)

	# The Image is borrowed; copy the independent generated masks and blank
	# controls inside the callback, before a later draw can change it.
	var stencil := func(image: Image) -> Array:
		return [image.get_pixelv(first), image.get_pixelv(first + Vector2i(3, 3)),
			image.get_pixelv(first + Vector2i(3, 1)), image.get_pixelv(second),
			image.get_pixelv(marker), image.get_pixelv(control)]
	var blank := []
	blank.resize(6)
	blank.fill(Color8(123, 125, 123)) # RGB565 half-tone of the white stage.
	var samples := []
	var uploads := [0]
	var initial_seq := p.framebuffer.perf_submit_sequence
	var changed := func() -> void: uploads[0] += 1
	var submitted := func(seq: int, _stamp: int, image: Image) -> void:
		samples.append([seq - initial_seq, uploads[0], vm.pc, int(p.avg_visible_chars), vm.waiting_click, stencil.call(image)])
	p.framebuffer.texture.changed.connect(changed)
	p.framebuffer.canvas_submitted.connect(submitted)

	p._render_current_state() # Observe the already prepared, zero-glyph canvas.
	p._process(0.050)
	check(samples.size() == 1, "fractional no-ink tick does not submit a new canvas")
	p._process(0.055) # Cross the first cell without reaching the second.
	p._process(0.100) # The last glyph has its own submit before 0x49.
	p._process(0.0)
	check(samples.size() == 3, "zero delivery cannot consume the first NovelWait")
	p._process(1.0 / 30.0)

	p.framebuffer.canvas_submitted.disconnect(submitted)
	p.framebuffer.texture.changed.disconnect(changed)
	var first_ink: Array = blank.duplicate()
	first_ink[0] = Color.WHITE
	first_ink[1] = Color.WHITE
	var full_ink: Array = first_ink.duplicate()
	full_ink[3] = Color.WHITE
	var wait_ink: Array = full_ink.duplicate()
	wait_ink[4] = marker_color
	check(samples == [
		[1, 1, 8, 0, false, blank], [2, 2, 8, 1, false, first_ink],
		[3, 3, 8, 2, false, full_ink], [4, 4, 10, 2, true, wait_ink]],
		"fresh uploaded Novel canvases must show blank, first glyph, full line, then wait marker")
	p.free()


func _novel_followup_trace(indexed: bool) -> Array:
	var p := _open("あい\nうえ", true)
	if p == null:
		return []
	var vm := p.engine.vm
	vm.active_bg = -3
	vm.strings.append("おか")
	vm.code = vm.code.slice(0, 10) + PackedByteArray([0x41, 0, 1, 0, 2, 0, 0, 0, 0x40, 0, 0x49, 0])
	var font := p.surface_renderer.font
	var atlas := "あいうえおか"
	for i in atlas.length():
		# Both formats used by atlas crops; negative origin and adjacent
		# shadows overlap. Dim ink must not be mistaken for transparent.
		var fmt := Image.FORMAT_LA8 if i % 2 == 0 else Image.FORMAT_RGBA8
		var ink := Image.create_empty(26, 21, false, fmt)
		for y: int in [0, 2, 7, 20]:
			for x: int in [0, 1, 5, 6, 7, 23, 24, 25]:
				ink.set_pixel(x, y, Color8(255, 255, 255, 255 if x == 5 else (8 + i * 7)))
		var glyph := {"img": ink, "off": Vector2i(-2, -15), "adv": 20}
		if indexed:
			glyph.coverage_runs = null
		font._glyph_cache[atlas.unicode_at(i)] = glyph
	var fb := p.framebuffer
	var point := p.surface_renderer.subwin_rect("NovelText").position + Vector2i(3, 52)
	var trace := []
	var uploads := [0]
	var changed := func() -> void: uploads[0] += 1
	var submitted := func(_seq: int, _stamp: int, image: Image) -> void:
		trace.append([vm.pc, int(p.avg_visible_chars), vm.waiting_click, uploads[0], image.get_data()])
	fb.texture.changed.connect(changed)
	fb.canvas_submitted.connect(submitted)
	p._process(10.0)
	p._process(1.0 / 30.0)
	check(vm.pc == 10 and vm.waiting_click, "generated Novel script is at the first genuine WAIT")
	var old_pixel := fb.surface.image.get_pixelv(point)
	_click(true)
	_click(false)
	check(vm.pc == 20 and vm.revealing_text and fb.surface.image.get_pixelv(point) == old_pixel,
		"real click preserves earlier lines before first new ink")
	p._process(0.050)
	check(fb.surface.image.get_pixelv(point) == old_pixel, "no first appended ink yet")
	p._process(0.055)
	check(old_pixel != Color.WHITE and fb.surface.image.get_pixelv(point) == Color.WHITE,
		"first appended cell is visible after its own positive delivery")
	p._process(0.100)
	p._process(1.0 / 30.0)
	check(vm.pc == 22 and vm.waiting_click, "new text reaches its own WAIT")
	var before := fb.surface.image.get_pixel(0, 0)
	vm.active_bg = -2
	p._render_current_state()
	check(fb.surface.image.get_pixel(0, 0) != before, "changed stage must reach the texture beneath the same ink")
	check(uploads[0] == trace.size() and trace.size() >= 6, "every Novel CPU frame still updates the texture")
	for i in atlas.length():
		var glyph: Dictionary = font._glyph_cache[atlas.unicode_at(i)]
		if indexed:
			var data: PackedByteArray = glyph.coverage_runs
			check(data.size() > 0 and data.size() <= 26 * 21,
				"real Novel draw prepared the bounded index for this glyph")
	fb.canvas_submitted.disconnect(submitted)
	fb.texture.changed.disconnect(changed)
	p.free()
	return trace


func _check_novel_coverage_index() -> void:
	var dense := _novel_followup_trace(false)
	var sparse := _novel_followup_trace(true)
	check(not dense.is_empty() and dense == sparse,
		"old and sparse glyph traversal agree on each RGBA8 frame, upload, and VM state")
	var solid := Image.create_empty(20, 20, false, Image.FORMAT_RGBA8)
	solid.fill(Color.WHITE)
	check(HyBitmapFont._fixed_cell_coverage_runs(solid).is_empty(), "dense glyph stays on dense traversal")
	check(HyBitmapFont._fixed_cell_coverage_runs(Image.create_empty(20, 20, false, Image.FORMAT_L8)).is_empty(),
		"unverified atlas format stays on dense traversal")


func _run() -> void:
	_check_novel_submission()
	_check_novel_coverage_index()
	for novel: bool in [false, true]:
		var text: String = NOVEL_TEXT if novel else STATIC_TEXT
		var gated := _sample(text, novel, false)
		var eager := _sample(text, novel, true)
		check(not gated.is_empty() and not eager.is_empty(), "paired replay")
		if gated.is_empty() or eager.is_empty():
			continue
		check(gated.cells == eager.cells and gated.pc == eager.pc and gated.fractions == eager.fractions
			and gated.images == eager.images, "RGBA and VM/fractional timeline match eager renderer for every sample")
		check(gated.images[0] != gated.images[-1], "text renderer paints nontrivial visible pixels")
		check(gated.final_wait == eager.final_wait and gated.final_wait[0] == 10
			and gated.final_wait[1] and gated.final_wait[2] == text.length(),
			"natural completion presents the same full raster at the explicit WAIT")
		check(gated.cells[0] == 0 and gated.cells[-1] == 10 and gated.pc.count(8) == 60,
			"elapsed second is still ten cells in same 0x40 wait")
		var previous := 0
		var schedule: Array[int] = []
		for visible: int in gated.cells:
			schedule.append(int(visible != previous))
			previous = visible
		check(gated.renders == schedule and gated.count == 10 and eager.count == 60,
			"exactly one render for each changed integer reveal state, not each host frame (novel=%s: %s→%s)" %
			[novel, eager.count, gated.count])
		print("reveal redraw novel=", novel, " eager=", eager.count, " actual=", gated.count)

	var p := _open(STATIC_TEXT)
	if p == null:
		quit(1)
		return
	var vm := p.engine.vm
	var button_art := UrgalSurface.new(17, 119, Color.BLACK)
	button_art.fill_rect(Rect2i(0, 3 * 17, 17, 17), Color.GREEN)
	p.surface_renderer._surface_cache["SR/MesAuto.png"] = button_art
	p.avg_auto_mode = true
	p._render_current_state()
	p.render_count = 0
	p.avg_anim_tick = 2
	p.avg_anim_accum = 1.0 / 30.0 - 0.001
	p._process(0.002)
	check(p.render_count == 1 and p.avg_anim_tick == 3 and p.build_avg_render_state().visible_chars == 0,
		"a changed Auto atlas tile owns a render even when integer reveal did not change")
	p.avg_auto_mode = false
	p.avg_dirty = true
	p._process(0.005)
	check(p.render_count == 2, "reveal never clears an already queued redraw")
	_click(true)
	check(vm.waiting_click and vm.pc == 10 and p.avg_visible_chars == STATIC_TEXT.length(),
		"real first press paints all text and stops at WAIT")
	_click(false)
	check(vm.waiting_click and vm.pc == 10, "release is inert")
	_click(true)
	_click(false)
	check(vm.waiting_click and vm.pc == 12, "second gesture reaches only next WAIT")
	p.free()

	p = _open(STATIC_TEXT)
	vm = p.engine.vm
	vm.rain_active = true
	vm.rain_level = 1
	p._process(0.01)
	p._process(0.01)
	check(p.render_count == 2 and is_equal_approx(p.avg_rain_time, 0.02)
		and p.build_avg_render_state().visible_chars == 0,
		"rain renders on each scheduled update even with a static text prefix")
	p.free()

	p = _open(STATIC_TEXT)
	vm = p.engine.vm
	p._process(0.01)
	_ctrl(true)
	p._process(0.01)
	check(vm.waiting_click and vm.pc == 10 and p.avg_visible_chars == STATIC_TEXT.length()
		and p._presented_avg.visible_chars == STATIC_TEXT.length(),
		"Ctrl-triggered finish publishes across a sub-cell delta")
	_ctrl(false)
	check(not p.avg_skip_mode, "Ctrl release does not latch")
	p.free()

	p = _open(STATIC_TEXT, false, true)
	vm = p.engine.vm
	_click(true)
	_click(false)
	p._process(0.025)
	check(vm.revealing_text and vm.pc == 8 and is_equal_approx(p.avg_visible_chars, 0.25),
		"protected reveal remains fractional and ignores a click")
	p._process(2.0)
	check(vm.waiting_click and vm.pc == 10 and p._presented_avg.visible_chars == STATIC_TEXT.length(),
		"protected natural completion still draws and reaches WAIT")
	p.free()

	p = _open(STATIC_TEXT, false, false, 0)
	vm = p.engine.vm
	p._process(0.0)
	check(vm.waiting_click and vm.pc == 10 and p._presented_avg.visible_chars == STATIC_TEXT.length(),
		"instant reveal completes with zero elapsed and draws WAIT")
	p.free()
	print("reveal redraw: failures=", failures)
	quit(1 if failures else 0)
