extends SceneTree

## Actual AVG renderer and Window ingress; no original art, timing wall clock
## or actual display assumptions.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const WaitForm := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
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


func _click(pressed: bool, position := CENTER) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = position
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


func _check_wrapped_coverage_index() -> void:
	# Indexed and dense controls own independent atlas crops with the same
	# low-alpha samples, overlapping positions and proportional advances.
	var indexed := HyBitmapFont.new(20, [])
	var dense := HyBitmapFont.new(20, [])
	var sample := "雨Aあ中文Я Ａ𠀀"
	for i in sample.length():
		var cp := sample.unicode_at(i)
		var fmt := Image.FORMAT_LA8 if i % 2 == 0 else Image.FORMAT_RGBA8
		var atlas := Image.create_empty(32, 28, false, fmt)
		for y: int in [1, 4, 8, 18, 22]:
			var opacities := [1, 2, 3, 4, 8, 127, 255]
			for x in opacities.size():
				atlas.set_pixel(x * 3 + 3, y, Color8(255, 255, 255, opacities[x]))
		# get_region owns the crop; later changes to the atlas cannot
		# mutate the glyph record or its future sparse index.
		var glyph := atlas.get_region(Rect2i(2, 1, 25, 23))
		indexed._glyph_cache[cp] = {"img": glyph, "off": Vector2i(-3, -17), "adv": 5 + i,
			"coverage_runs": null}
		dense._glyph_cache[cp] = {"img": glyph.duplicate(), "off": Vector2i(-3, -17), "adv": 5 + i}
		atlas.fill(Color.WHITE)
	var first: Dictionary = indexed._glyph_cache[sample.unicode_at(0)]
	for pass_index in 6:
		var text := sample.substr(0, 1) if pass_index < 2 else (sample + "\r\n" + sample).repeat(2)
		var rect := Rect2i(-2, -4, 46, 73) if pass_index % 2 == 1 else Rect2i(4, 3, 55, 75)
		var a := UrgalSurface.new(67, 68, Color8(91, 121, 151, 97))
		var b := UrgalSurface.from_image(a.image)
		var tint: Color = [Color.WHITE, Color8(255, 32, 170, 127), Color8(18, 210, 156, 3)][pass_index % 3]
		var shade := Color(0, 0, 0, 0.85) if pass_index % 2 else Color.TRANSPARENT
		var limit := 12 if pass_index == 5 else -1
		var count := indexed.draw_text_wrapped(a, text, rect, tint, shade, 20, limit)
		var reference_count := dense.draw_text_wrapped(b, text, rect, tint, shade, 20, limit)
		check(count == reference_count and a.image.get_data() == b.image.get_data(),
			"wrapped cold/warm glyph order, alpha threshold, clipping and advance %d" % pass_index)
		if pass_index == 0:
			check(first.coverage_runs == null, "one cold wrapped glyph does not scan an index")
		elif pass_index == 1:
			check(first.coverage_runs is PackedByteArray and not first.coverage_runs.is_empty(),
				"repeat prepares one bounded existing atlas coverage index")
	# Fixed and wrapped ink use the same glyph record. The font revision
	# clears snapshots rather than reusing an index after face changes.
	var old_index: Variant = first.coverage_runs
	var cells := UrgalSurface.new(40, 40, Color.BLACK)
	indexed.draw_text_cells(cells, sample.substr(0, 1), Rect2i(0, 0, 40, 40), Vector2i(20, 20))
	check(first.coverage_runs == old_index, "fixed cells reuse the same wrapped glyph index")
	var revision := indexed.glyph_revision()
	indexed._on_face_changed()
	indexed.draw_text_wrapped(cells, sample.substr(0, 1), Rect2i(0, 0, 40, 40))
	check(indexed.glyph_revision() == revision + 1 and indexed._glyph_cache[sample.unicode_at(0)] != first
		and not indexed._glyph_cache[sample.unicode_at(0)].has("coverage_runs"),
		"face refresh cannot reuse retired atlas coverage")


func _wait_timeline(novel: bool, variant: String) -> void:
	var p := _open("あい" if novel else "AB", novel)
	if p == null:
		check(false, "isolated wait replay")
		return
	p.engine.profile = SrTitleProfile.new()
	var sr := p.surface_renderer
	var id := "NovelWait" if novel else "MesWait"
	var vm := p.engine.vm
	# The second ordinary click stages white using 0x64 and reaches its own
	# 0x49, independently of whether the wait icon can animate.
	vm.code = vm.code.slice(0, 10) + PackedByteArray([1, 0, 0, 0, 0, 0, 0x64, 0, 0x49, 0])
	var tiles: Array[Color] = []
	for i in 7:
		tiles.append(Color8(12 + i * 19, 131, 64))
	if variant == "single":
		var form := WaitForm._fallback()
		form["class"] = "TSubWinUnit"
		for node in form.children:
			if node.name == id:
				node.props.NumBlock = 1
				node.props.PatNormal = 1
		sr.set_subwin_form(form)
	if variant != "missing":
		var height := 20 if variant == "single" else (6 if variant == "bad" else 140)
		var icon := UrgalSurface.new(20, height, tiles[0])
		if variant == "cycle":
			for i in 7:
				icon.image.fill_rect(Rect2i(0, i * 20, 20, 20), tiles[i])
		sr._surface_cache["SR/MesWait"] = icon
	_click(true)
	_click(false)
	check(vm.waiting_click and vm.pc == 10 and sr.wait_tick(novel) == 0,
		"real input completes text and reaches the first explicit wait exactly once")
	var point := sr.subwin_rect(id).position
	var fb := p.framebuffer
	var first := fb.surface.image.get_pixelv(point)
	if variant in ["cycle", "single"]:
		check(first == tiles[0], "initial real CPU paint contains the authored wait tile")
	else:
		check(first != tiles[0], "missing or invalid atlas cannot paint the wait marker")
	var actual := []
	var expected := []
	var uploads := [0]
	var texture_changed := func() -> void: uploads[0] += 1
	var submitted := func(_seq: int, _stamp: int, image: Image) -> void:
		actual.append([sr.wait_tick(novel), image.get_pixelv(point)])
	fb.texture.changed.connect(texture_changed)
	fb.canvas_submitted.connect(submitted)
	var tick := 0
	var last := first
	for ticks in [2, 1, 21, 3, 0, 24, 9, 21]:
		tick += ticks
		var color := tiles[int(tick / 3) % 7] if variant == "cycle" else first
		if color != last:
			expected.append([tick, color])
		var prior := fb.surface.image.get_data()
		p._process(float(ticks) / 30.0)
		check(sr.wait_tick(novel) == tick and vm.waiting_click and vm.pc == 10,
			"only the wait clock advances at a settled authored wait")
		check(fb.surface.image.get_pixelv(point) == color and (color != last or fb.surface.image.get_data() == prior),
			"every observed raster preserves the wait marker and all same-tile pixels")
		last = color
	fb.canvas_submitted.disconnect(submitted)
	fb.texture.changed.disconnect(texture_changed)
	check(actual == expected and uploads[0] == expected.size(),
		"actual CPU and texture wait submissions: novel=%s %s: got %s, expected %s" % [novel, variant, actual, expected])
	print("wait submissions novel=", novel, " ", variant, ": ", actual.size(), "/", expected.size())
	if variant == "missing":
		sr._surface_cache["SR/MesWait"] = UrgalSurface.new(20, 140, tiles[0])
		var count := p.render_count
		p._process(3.0 / 30.0)
		check(p.render_count == count + 1 and sr.wait_tick(novel) == tick + 3
			and fb.surface.image.get_pixelv(point) == tiles[0],
			"late art becomes visible on the next changed tile without restarting the wait clock")
	var before := fb.surface.image.get_pixel(0, 0)
	_click(true)
	_click(false)
	check(vm.pc == 20 and vm.waiting_click and vm.active_bg == -3
		and fb.surface.image.get_pixel(0, 0) != before,
		"an unrelated authored stage commit still paints and advances exactly one wait")
	if not novel and variant == "cycle":
		# Same wait tile over 21 ticks, but the independently selected
		# Auto tile changes and must still publish exactly one CPU canvas.
		var auto_art := UrgalSurface.new(17, 119, Color.BLACK)
		auto_art.image.fill_rect(Rect2i(0, 3 * 17, 17, 17), Color.GREEN)
		sr._surface_cache["SR/MesAuto.png"] = auto_art
		var button := sr.subwin_rect("MesAuto")
		var xy := Vector2(button.get_center()) + Vector2(0.5, 0.5)
		_click(true, xy)
		_click(false, xy)
		check(p.avg_auto_mode, "a real Auto release selects the independent animation")
		var guard := fb.surface.image.get_pixelv(point)
		var auto_before := fb.surface.image.get_pixelv(button.get_center())
		var count := p.render_count
		p._process(21.0 / 30.0)
		check(p.render_count == count + 1 and sr.wait_tick(novel) == tick + 21
			and auto_before != Color.GREEN and fb.surface.image.get_pixelv(button.get_center()) == Color.GREEN
			and fb.surface.image.get_pixelv(point) == guard,
			"visible Auto change owns its submit on a whole-period wait no-op")
	p.free()


func _fill_press(down: bool, touch: bool) -> void:
	if not touch:
		_click(down)
		return
	var event := InputEventScreenTouch.new()
	event.index = 0
	# Feed a native-space event before the Window's actual stretch mapping.
	event.position = root.get_final_transform() * CENTER
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _check_manual_reveal_submit(p: Probe, touch: bool = false) -> void:
	var vm := p.engine.vm
	var fb := p.framebuffer
	var mode := "NovelWin / Godot emulated touch" if touch else "MesWin / mouse"
	var width := 20 if vm.novel_mode else 8
	var rect := p.surface_renderer.subwin_rect("NovelText" if vm.novel_mode else "MesText")
	var prefix := rect.position + Vector2i(0, p.surface_renderer.font._font_size - 3) + FIXTURE_GLYPH_OFFSET
	var glyphs := vm.message_buffer.length()
	var tail := prefix + Vector2i(width * (glyphs - 1), 0)
	p._process(0.22)
	check(fb.texture is ImageTexture and vm.revealing_text and not vm.waiting_click
		and p.avg_visible_chars > 0.0 and p.avg_visible_chars < glyphs
		and fb.surface.image.get_pixelv(prefix) == Color.WHITE and fb.surface.image.get_pixelv(tail) != Color.WHITE,
		mode + ": real prefix already paints; the last glyph is still absent")

	var samples := []
	var uploads := [0]
	var initial_seq := fb.perf_submit_sequence
	var initial_epoch := vm.click_wait_epoch
	var changed := func() -> void: uploads[0] += 1
	var submitted := func(seq: int, _stamp: int, image: Image) -> void:
		samples.append([seq - initial_seq, uploads[0], vm.pc, vm.click_wait_epoch - initial_epoch,
			vm.waiting_click, image.get_pixelv(prefix), image.get_pixelv(tail)])
	fb.texture.changed.connect(changed)
	fb.canvas_submitted.connect(submitted)
	_fill_press(true, touch)
	var first := [1, 1, 10, 1, true, Color.WHITE, Color.WHITE]
	check(samples == [first] and vm.pc == 10 and p.avg_visible_chars == glyphs,
		mode + ": first down uploads the full line immediately and exposes only its own WAIT")
	_fill_press(false, touch)
	p._process(0.0)
	check(samples == [first] and uploads[0] == 1 and vm.pc == 10,
		mode + ": release and zero-time delivery neither upload nor consume the explicit WAIT")
	_fill_press(true, touch)
	_fill_press(false, touch)
	check(samples == [first, [2, 2, 12, 2, true, Color.WHITE, Color.WHITE]] and uploads[0] == 2,
		mode + ": a separate gesture consumes exactly one WAIT and submits its successor")
	fb.canvas_submitted.disconnect(submitted)
	fb.texture.changed.disconnect(changed)
	print("Manual fill ", mode, " canvas submissions=", samples.size())


func _check_mes_next_ink_boundaries() -> void:
	for schedule in [[30, false], [60, false], [60, true], [120, false]]:
		var hz := int(schedule[0])
		var early := bool(schedule[1])
		var p := _open("AB")
		if p == null:
			check(false, "ordinary MesWin reveal fixture")
			continue
		var vm := p.engine.vm
		var fb := p.framebuffer
		var sr := p.surface_renderer
		# Existing WAIT, then CLR, user-authored speed 60, TEXT and its own WAIT.
		vm.strings.append("CD")
		vm.code = vm.code.slice(0, 10) + "420001003c000000450001000200000040004900".hex_decode()
		_install_fixture_glyphs(sr.font, "CD")
		sr._surface_cache["SR/MesWait"] = UrgalSurface.new(20, 140, Color.MAGENTA)
		_fill_press(true, true)
		_fill_press(false, true)
		var book := sr.subwin_rect("MesWait").get_center()
		check(vm.waiting_click and vm.pc == 10 and fb.surface.image.get_pixelv(book) == Color.MAGENTA,
			"ordinary gesture finishes old line at its actual book/WAIT before next tap")
		fb.perf_sample = true
		_fill_press(true, true)
		_fill_press(false, true)
		var spot := sr.subwin_rect("MesText").position + Vector2i(0, sr.font._font_size - 3) + FIXTURE_GLYPH_OFFSET
		var ink := fb.surface.image.get_pixelv(spot)
		var seq := fb.perf_submit_sequence
		var epoch := vm.click_wait_epoch
		check(vm.pc == 28 and vm.revealing_text and not vm.waiting_click and ink != Color.WHITE,
			"next real tap begins its own authored reveal without any new ink")
		var dt := 1.0 / float(hz)
		for _tick in int(hz / 6.0) - 1:
			p._process(dt)
		if early:
			p._process(dt - 0.000001)
			p._process(0.0)
			check(fb.perf_submit_sequence == seq and fb.surface.image.get_pixelv(spot) == ink,
				"an actual delivery 1us early then zero time cannot paint the next glyph")
			p._process(0.000001)
		else:
			p._process(dt)
		check(fb.perf_submit_sequence == seq + 1 and fb.surface.image.get_pixelv(spot) == Color.WHITE
			and int(p.avg_visible_chars) == 1 and vm.revealing_text and vm.click_wait_epoch == epoch,
			"exact 1/6-second normal tap-to-ink boundary submits the first glyph at %d Hz" % hz)
		p.free()


func _run() -> void:
	_check_mes_next_ink_boundaries()
	_check_novel_submission()
	_check_novel_coverage_index()
	_check_wrapped_coverage_index()
	for is_novel: bool in [false, true]:
		for variant: String in ["cycle", "single", "missing", "bad"]:
			_wait_timeline(is_novel, variant)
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
	_check_manual_reveal_submit(p)
	p.free()
	p = _open("あいうえ", true)
	if p == null:
		quit(1)
		return
	check(Input.emulate_mouse_from_touch, "the configured touch ingress produces mouse emulation")
	_check_manual_reveal_submit(p, true)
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
