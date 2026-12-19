extends SceneTree

const SubWin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
const Layout := preload("res://engines/kogado_hy/profiles/sr_original_layout.gd")
const MESSAGE := "ABCDEFGHIJKLMNOPQRSTUV"
const BASE := Color8(109, 128, 160, 123)
const STATE := {"waiting_click": true, "visible_chars": 22, "message": MESSAGE}

var failures := 0
var assets := {}


class VisitFont extends HyBitmapFont:
	var visits := 0
	var glyph_visits := 0
	var style := 0
	var transient := false
	var fixture_face := SystemFont.new()
	var fallback_face := SystemFont.new()

	func _init() -> void:
		super(20, [fixture_face, fallback_face])

	func _get_glyph(codepoint: int) -> Dictionary:
		glyph_visits += 1
		if _faces_dirty:
			_refresh_faces()
		if not _glyph_cache.has(codepoint):
			# Generated semi-transparent glyphs with shadow/ink overlap.
			var ink := Image.create(18, 20, false, Image.FORMAT_RGBA8)
			ink.fill(Color8(255, 255, 255, 80 if transient else 165))
			ink.fill_rect(Rect2i(3 + (codepoint + style) % 5, 4, 7, 12), Color8(255, 255, 255, 240))
			var rec := {"img": ink, "off": Vector2i(-3, -17), "adv": 19}
			if transient:
				return rec # Same cache contract as an unreadable atlas.
			_glyph_cache[codepoint] = rec
		return _glyph_cache[codepoint]

	func draw_text_wrapped(dst: UrgalSurface, msg: String, rect: Rect2i, tint := Color.WHITE,
			shadow := Color(0, 0, 0, 0.85), h := 23, chars := -1) -> int:
		visits += 1
		return super.draw_text_wrapped(dst, msg, rect, tint, shadow, h, chars)


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _asset(name: String) -> UrgalSurface:
	return assets.get(name)


func _panel() -> RefCounted:
	var panel := SubWin.new()
	panel.bind({}, _asset)
	return panel


func _frame(color: Color = BASE, actor := false, alpha := -1, exterior := false) -> UrgalSurface:
	var frame := UrgalSurface.new(640, 480, color)
	if actor:
		frame.image.set_pixel(63, 341, Color8(29, 178, 99, 123))
	if alpha >= 0:
		frame.image.set_pixel(575, 425, Color8(109, 128, 160, alpha))
	if exterior:
		frame.image.set_pixel(1, 1, Color8(4, 117, 74, 92))
	return frame


func _pair(panel: RefCounted, font: VisitFont, make_frame: Callable, state: Dictionary,
		expect_paint: bool, label: String) -> void:
	var hot: UrgalSurface = make_frame.call()
	var fresh: UrgalSurface = make_frame.call()
	var before := font.visits
	var glyphs := font.glyph_visits
	panel.draw(hot, font, state)
	_check(font.visits - before == int(expect_paint), label + ": measured real paint")
	_check((font.glyph_visits > glyphs) == expect_paint, label + ": measured glyph visits")
	_panel().draw(fresh, font, state)
	_check(hot.image.get_data() == fresh.image.get_data(), label + ": full RGBA8 cold/hot identical")


class FrameVisitSurface extends UrgalSurface:
	var visited := 0
	func blit_alpha(src: UrgalSurface, area: Rect2i, dest: Vector2i, alpha := 255) -> void:
		if src != null and src.has_meta("mes_frame_probe"):
			visited += 1
		super.blit_alpha(src, area, dest, alpha)


func _frame_pair(panel: RefCounted, font: VisitFont, state: Dictionary, color: Color, expected: int,
		label: String, width: int = 640) -> void:
	var hot := FrameVisitSurface.new(width, 480, color)
	var fresh := FrameVisitSurface.new(width, 480, color)
	panel.draw(hot, font, state)
	var reference := _panel()
	reference.tree.set_rect("MesFrame", panel.tree.node("MesFrame").local)
	reference.draw(fresh, font, state)
	_check(hot.visited == expected and fresh.visited == 1, label + ": actual cover blend visit")
	_check(hot.image.get_data() == fresh.image.get_data(), label + ": whole alpha and RGB exact")


func _frame_cache(font: VisitFont) -> void:
	var art := UrgalSurface.new(545, 120, Color8(107, 154, 216, 85))
	art.set_meta("mes_frame_probe", true)
	art.image.fill_rect(Rect2i(20, 31, 52, 30), Color8(78, 46, 118, 0))
	assets[Layout.MES_FRAME_RES] = art
	var panel := _panel()
	_frame_pair(panel, font, STATE, BASE, 1, "first frame")
	_frame_pair(panel, font, STATE, BASE, 1, "confirm repeated base")
	_frame_pair(panel, font, STATE, BASE, 0, "settled frame")
	_frame_pair(panel, font, STATE, Color8(BASE.r8, BASE.g8, BASE.b8, 19), 1, "base alpha-only change")
	_frame_pair(panel, font, STATE, BASE, 1, "returned base")
	_frame_pair(panel, font, STATE, BASE, 1, "returned base confirmation")
	_frame_pair(panel, font, STATE, BASE, 0, "returned base warm")
	art.image.set_pixel(13, 14, Color8(107, 154, 216, 224))
	_frame_pair(panel, font, STATE, BASE, 1, "same art object source alpha mutation")
	_frame_pair(panel, font, STATE, BASE, 1, "new source confirmation")
	_frame_pair(panel, font, STATE, BASE, 0, "new source warm")
	var no_wait := STATE.merged({"waiting_click": false}, true)
	_frame_pair(panel, font, no_wait, BASE, 1, "revealing path always paints")
	_frame_pair(panel, font, STATE, BASE, 1, "clipped frame stays on standard compositor", 580)
	var rect: Rect2i = panel.tree.node("MesFrame").local
	rect.position.x -= 2
	panel.tree.set_rect("MesFrame", rect)
	_frame_pair(panel, font, STATE, BASE, 1, "geometry change")
	_frame_pair(panel, font, STATE, BASE, 1, "geometry confirms")
	_frame_pair(panel, font, STATE, BASE, 0, "geometry warm")
	panel.bind({}, _asset)
	_frame_pair(panel, font, STATE, BASE, 1, "new form resets frame output")
	assets.erase(Layout.MES_FRAME_RES)



func _run() -> void:
	var font := VisitFont.new()
	_frame_cache(font)
	var panel := _panel()
	var original := _frame.bind(BASE, false, -1, false)
	_pair(panel, font, original, STATE, true, "first fill")
	_pair(panel, font, original, STATE, false, "settled repeated wait")
	_pair(panel, font, _frame.bind(BASE, false, -1, true), STATE, false, "animation outside text ROI")
	_pair(panel, font, _frame.bind(BASE, true, -1, false), STATE, true, "changed actor RGB beneath ink")
	var alpha := _frame.bind(BASE, false, 38, false)
	_pair(panel, font, alpha, STATE, true, "new alpha despite unchanged background RGB")
	_pair(panel, font, _frame.bind(BASE, false, 75, false), STATE, true, "alpha-only change")
	var partial := STATE.merged({"visible_chars": 5}, true)
	_pair(panel, font, original, partial, true, "partial reveal")
	_pair(panel, font, original, partial, true, "partial reveal again")
	var not_waiting := STATE.merged({"waiting_click": false}, true)
	_pair(panel, font, original, not_waiting, true, "non-wait frame")
	_pair(panel, font, original, STATE, true, "refill settled base")
	var wait := Layout.MES_WAIT_SPR
	var wait_art := UrgalSurface.new(wait.w, wait.h * wait.blocks, Color.BLACK)
	wait_art.image.fill_rect(Rect2i(0, wait.h * 2, wait.w, wait.h), Color.RED)
	assets[wait.res] = wait_art
	var later_wait := STATE.merged({"wait_tick": 6}, true)
	_pair(panel, font, original, later_wait, false, "wait marker tick independent")
	var early := original.call() as UrgalSurface
	var late := original.call() as UrgalSurface
	panel.draw(early, font, STATE)
	panel.draw(late, font, later_wait)
	_check(early.image.get_pixel(wait.x, wait.y) == Color.BLACK
		and late.image.get_pixel(wait.x, wait.y) == Color.RED, "cached text cannot suppress wait sprite animation")
	# Same font object, changed fallback resource. The new advance/ink source
	# must be observed even if the base and the message are identical.
	font.style = 2
	font.fallback_face.changed.emit()
	_pair(panel, font, original, STATE, true, "same renderer changed fallback")
	_pair(panel, font, original, STATE, false, "fallback replacement settles")
	var replacement := VisitFont.new()
	_pair(panel, replacement, original, STATE, true, "different renderer, same revision")

	# Baseline and scratch key differ only in MesBack opacity; an outside
	# state hash cannot know what the late blended panel actually contributed.
	var alpha_panel := UrgalSurface.new(540, 120, Color8(15, 49, 91, 154))
	assets[Layout.MES_BACK_RES] = alpha_panel
	_pair(panel, font, original, STATE, true, "config panel base")
	_pair(panel, font, original, STATE, false, "config panel repeats")
	var high_alpha := STATE.merged({"mes_alpha": 230}, true)
	_pair(panel, font, original, high_alpha, true, "changed config opacity")
	_pair(panel, font, original, high_alpha, false, "changed opacity repeats")
	assets.clear()

	var atlas := VisitFont.new()
	atlas.transient = true
	_pair(panel, atlas, original, STATE, true, "transient atlas")
	_pair(panel, atlas, original, STATE, true, "transient atlas response never cached")
	atlas.transient = false
	_pair(panel, atlas, original, STATE, true, "atlas recovery has fresh glyphs")
	_pair(panel, atlas, original, STATE, false, "real atlas now reused")
	var hot: Array[int] = []
	var cold: Array[int] = []
	var glyph_visits := atlas.glyph_visits
	for i in 70:
		var warm_frame := _frame(BASE, false, -1, i % 2 == 0)
		var cold_frame := _frame(BASE, false, -1, i % 2 == 0)
		var cold_panel := _panel()
		var start := Time.get_ticks_usec()
		panel.draw(warm_frame, atlas, STATE)
		hot.append(Time.get_ticks_usec() - start)
		start = Time.get_ticks_usec()
		cold_panel.draw(cold_frame, atlas, STATE)
		cold.append(Time.get_ticks_usec() - start)
		_check(warm_frame.image.get_data() == cold_frame.image.get_data(), "sample %d exact RGBA8" % i)
	_check(atlas.glyph_visits - glyph_visits == 70 * MESSAGE.length(), "70 hot actual traversals never rasterized text")
	hot.sort()
	cold.sort()
	print("mes_text_cache frames=70 cold_us_p50=", cold[35], " p95=", cold[66],
		" hot_us_p50=", hot[35], " p95=", hot[66], " failures=", failures)
	quit(0 if failures == 0 else 1)
