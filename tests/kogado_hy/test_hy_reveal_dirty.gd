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
	frame_hash.start(HashingContext.HASH_SHA256)
	frame_hash.update(p.framebuffer.surface.image.get_data())
	out.final_wait = [p.engine.vm.pc, p.engine.vm.waiting_click, p.avg_visible_chars,
		frame_hash.finish().hex_encode()]
	p.free()
	return out


class InkProbe extends HyBitmapFont:
	var lookups := 0
	var transient := false

	func _get_glyph(codepoint: int) -> Dictionary:
		lookups += 1
		if transient and not _glyph_cache.has(codepoint):
			return {"img": null, "off": Vector2i.ZERO, "adv": 8}
		return super._get_glyph(codepoint)


func _settled_ink() -> void:
	const Subwin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
	var ui := Subwin.new()
	var wait := UrgalSurface.new(20, 140, Color.BLUE)
	wait.fill_rect(Rect2i(0, 20, 20, 20), Color.RED)
	var loader := func(path: String) -> UrgalSurface: return wait if path.get_basename() == "SR/MesWait" else null
	ui.bind({}, loader)
	var state := {"message": "AB\nBA", "waiting_click": true, "wait_tick": 0}
	var font := InkProbe.new(20, [])
	_install_fixture_glyphs(font, "AB")
	font._glyph_cache[65].img.set_pixel(0, 1, Color(1, 1, 1, 0.5))
	var bounds: Rect2i = ui.tree.rect("MesText")
	var actual := UrgalSurface.new(640, 480)
	var expected := UrgalSurface.new(640, 480)
	var backdrop := Color(0.3, 0.4, 0.5, 0.7)
	for frame in 10:
		match frame:
			1: state.wait_tick = 3
			2: backdrop.a = 0.6
			3: state.message = "BA\nAB"
			4: state.visible_chars = 1
			5: state.visible_chars = 5
			6:
				font = InkProbe.new(20, [])
				_install_fixture_glyphs(font, "AB")
				font._glyph_cache[65].img.fill(Color.TRANSPARENT)
			7:
				var moved: Rect2i = ui.tree.node("MesText").local
				moved.position.y += 2
				ui.tree.set_rect("MesText", moved)
			8:
				state.message = "C"
				font.transient = true
			9:
				font.transient = false
				_install_fixture_glyphs(font, "C")
		for surface in [actual, expected]:
			surface.image.fill(backdrop)
			surface.image.set_pixel(10, 10, Color8(frame, 0, 0))
			if frame >= 2:
				surface.image.set_pixelv(bounds.position + Vector2i(1, 14), Color.CYAN)
		font.lookups = 0
		ui.draw(actual, font, state)
		check((font.lookups == 0) == (frame in [1, 5]), "settled ink reuse frame %d" % frame)
		var fresh := Subwin.new()
		fresh.bind({}, loader)
		fresh.tree.set_rect("MesText", ui.tree.node("MesText").local)
		fresh.draw(expected, font, state)
		check(actual.image.get_data() == expected.image.get_data(), "fresh ink RGBA frame %d" % frame)
		if frame <= 1:
			check(actual.image.get_pixel(612, 452) == (Color.BLUE if frame == 0 else Color.RED),
				"wait animation remains live alongside settled ink")


func _novel_prefix_ink() -> void:
	const Subwin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
	var ui := Subwin.new()
	var wait := UrgalSurface.new(20, 140, Color.BLUE)
	wait.fill_rect(Rect2i(0, 20, 20, 20), Color.RED)
	var loader := func(path: String) -> UrgalSurface: return wait if path.get_basename() == "SR/MesWait" else null
	ui.bind({}, loader)
	var font := InkProbe.new(20, [])
	_install_fixture_glyphs(font, "A雨音")
	# A suffix can overhang the previous cell. Retain the full clip and
	# composite it over the actual prefix rather than a transparent layer.
	font._glyph_cache["音".unicode_at(0)].off.x = 19
	font._glyph_cache["雨".unicode_at(0)].img.set_pixel(0, 1, Color(1, 1, 1, 0.5))
	var actual := UrgalSurface.new(640, 480)
	var expected := UrgalSurface.new(640, 480)
	var state := {"novel_mode": true, "novel_step": 0, "message": "A雨\n\n音雨",
		"visible_chars": 2, "novel_unicode_mask": PackedByteArray([1])}
	var backdrop := Color(0.3, 0.4, 0.5, 0.7)
	var lookups := [2, 1, 1, 0, 0, 4, 3, 1, 2, 2, 1, 1, 0, 0, 3, 3, 3, 3, 0]
	for frame in lookups.size():
		match frame:
			1: state.visible_chars = 5
			2: state.visible_chars = 6
			3: state.waiting_click = true
			4: state.wait_tick = 3
			6: state.novel_unicode_mask = PackedByteArray() # CP932 discards ASCII.
			7: state.visible_chars = 2 # Backward seek cannot restore later ink.
			8:
				state.message = "雨音"
				state.visible_chars = -1
				var moved: Rect2i = ui.tree.node("NovelText").local
				moved.position.x += 2
				ui.tree.set_rect("NovelText", moved)
			9:
				font = InkProbe.new(20, [])
				_install_fixture_glyphs(font, "雨音")
				font._glyph_cache["雨".unicode_at(0)].img.fill(Color.TRANSPARENT)
			10:
				state.message = "雨音雪"
				font.transient = true
			11:
				font.transient = false
				_install_fixture_glyphs(font, "雪")
			12: state.wait_tick = 0
			13: state.message = "\n\n" # A cleared page has no prior ink.
			14:
				state.message = "雨音雪"
				backdrop = Color.TRANSPARENT
			15, 17:
				var shifted: Rect2i = ui.tree.node("NovelText").local
				shifted.position.x = -2 if frame == 15 else 62
				ui.tree.set_rect("NovelText", shifted)
				if frame == 17:
					backdrop = Color.NAVY_BLUE
		for surface in [actual, expected]:
			surface.image.fill(backdrop)
			if frame >= 5 and frame < 14:
				# Change exactly one channel byte under the same text plane.
				var marker := Vector2i(105, 110)
				var pixel: Color = surface.image.get_pixelv(marker)
				pixel.r8 += 1
				surface.image.set_pixelv(marker, pixel)
		font.lookups = 0
		ui.draw(actual, font, state)
		check(font.lookups == lookups[frame], "Novel prefix glyph work at frame %d: %d" % [frame, font.lookups])
		var fresh := Subwin.new()
		fresh.bind({}, loader)
		fresh.tree.set_rect("NovelText", ui.tree.node("NovelText").local)
		fresh.draw(expected, font, state)
		check(actual.image.get_data() == expected.image.get_data(), "Novel fresh RGBA at frame %d" % frame)
		if frame in [3, 4]:
			check(actual.image.get_pixelv(ui.tree.rect("NovelWait").position) == (Color.BLUE if frame == 3 else Color.RED),
				"NovelWait independently advances above the reused prefix")


func _run() -> void:
	_settled_ink()
	_novel_prefix_ink()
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
	p.avg_auto_mode = true
	p.avg_anim_accum = 0.049
	p._process(0.01)
	check(p.render_count == 1 and p.avg_anim_tick == 1 and p.build_avg_render_state().visible_chars == 0,
		"Auto owns a render even when integer reveal did not change")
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
