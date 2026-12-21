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
	var back_visits := 0
	func blit_alpha(src: UrgalSurface, area: Rect2i, dest: Vector2i, alpha := 255) -> void:
		if src != null and src.has_meta("mes_frame_probe"):
			visited += 1
		if src != null and src.has_meta("mes_back_probe"):
			back_visits += 1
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



func _backdrop_fixture(legacy: bool, font: VisitFont, room: UrgalSurface, changed_room: UrgalSurface,
		use_codec: bool) -> HySurfaceRenderer:
	var renderer := HySurfaceRenderer.new()
	var buffer := UrgalFramebuffer.new()
	renderer.configure(null, buffer)
	buffer.surface = FrameVisitSurface.new(640, 480)
	if use_codec:
		renderer.blend_codec = ClassDB.instantiate("UrgalHyCodec")
	buffer.perf_sample = true
	renderer.font = font
	renderer._subwin = _panel()
	if legacy:
		# An explicit whole-image tile paints exactly like the default,
		# but keeps this arm on the prior MesBack + MesFrame path.
		renderer._subwin.tree.set_state("MesBack", {"tile": Rect2i(0, 0, 540, 120)})
	renderer._surface_cache["EvBG/srbg267"] = room
	renderer._surface_cache["EvBG/srbg277"] = changed_room
	renderer.set_window_weather_stage({"stage_asset": 267, "masked_window_rain": true})
	return renderer


func _backdrop_live(simple: bool) -> void:
	var frame_art := UrgalSurface.new(545, 120, Color8(100, 140, 201, 63))
	frame_art.set_meta("mes_frame_probe", true)
	var back_art := UrgalSurface.new(540, 120, Color8(74, 102, 119, 155))
	back_art.set_meta("mes_back_probe", true)
	back_art.image.fill_rect(Rect2i(12, 15, 40, 29), Color8(118, 23, 129, 0))
	assets[Layout.MES_FRAME_RES] = frame_art
	assets[Layout.MES_BACK_RES] = back_art
	var wait := Layout.MES_WAIT_SPR
	var wait_art := UrgalSurface.new(wait.w, wait.h * wait.blocks, Color.BLACK)
	for i in range(wait.blocks):
		wait_art.image.fill_rect(Rect2i(0, i * wait.h, wait.w, wait.h), Color8(17 + i * 30, 20, 52))
	assets[wait.res] = wait_art
	assets["SR/CalColon"] = UrgalSurface.new(11, 21, Color8(235, 49, 78))
	var room := UrgalSurface.new(640, 480, Color8(53, 72, 116, 0))
	# Type5 has genuine changing pixels outside the backdrop rectangle.
	room.image.fill_rect(Rect2i(30, 54, 300, 216), Color8(53, 72, 116, 139))
	var changed_room := UrgalSurface.from_image(room.image)
	changed_room.image.set_pixel(180, 344, Color8(212, 40, 29, 0))
	var native := not simple and ClassDB.class_exists("UrgalHyCodec")
	var opt := _backdrop_fixture(false, VisitFont.new(), room, changed_room, native)
	var ref := _backdrop_fixture(true, VisitFont.new(), room, changed_room, native)
	var opt_pixels := opt.framebuffer.surface as FrameVisitSurface
	var ref_pixels := ref.framebuffer.surface as FrameVisitSurface
	var opt_crc := HashingContext.new()
	var ref_crc := HashingContext.new()
	opt_crc.start(HashingContext.HASH_SHA256)
	ref_crc.start(HashingContext.HASH_SHA256)
	var state := STATE.merged({"bg_id": 260, "stage_asset": 267, "masked_window_rain": true, "rain_level": 0,
		"date_month": 11, "date_day": 28, "time_hour": 9, "time_minute": 0,
		"effect_mode": int(simple), "mes_alpha": 191, "wait_tick": 0}, true)
	const DT := 1.0 / 60.0
	var samples := 0
	var weather_steps := 0
	var wait_steps := 0
	var sep_steps := 0
	var weather_first := PackedByteArray()
	var weather_changed := false
	var wait_colors := {}
	var separator_colors := {}
	for frame in range(100):
		var ov := opt.advance_window_weather(DT, simple)
		var rv := ref.advance_window_weather(DT, simple)
		var ow := opt.advance_wait(false, DT)
		var rw := ref.advance_wait(false, DT)
		var os := opt.tick_time_separator(DT)
		var rs := ref.tick_time_separator(DT)
		_check(ov == rv and ow == rw and os == rs and opt.wait_tick(false) == ref.wait_tick(false),
			"same Window/Wait/colon logical cadence")
		weather_steps += int(ov)
		wait_steps += int(ow)
		sep_steps += int(os)
		state.wait_tick = opt.wait_tick(false)
		state.time_separator_visible = opt.time_separator_visible()
		var invalidate := frame in [46, 60, 72]
		if frame == 46:
			state.bg_id = 270
			state.stage_asset = 277
			opt.set_window_weather_stage(state)
			ref.set_window_weather_stage(state)
		elif frame == 60:
			state.mes_alpha = 129
		elif frame == 72:
			back_art.image.set_pixel(38, 35, Color8(18, 245, 94, 228))
		if frame > 0 and not (ov or ow or os or invalidate):
			continue
		var prior_back_calls := opt_pixels.back_visits
		var orig_pre := opt.framebuffer.perf_submit_sequence
		var old_pre := ref.framebuffer.perf_submit_sequence
		_check(opt.render_avg_frame(state) and ref.render_avg_frame(state) \
			and opt.framebuffer.perf_submit_sequence == orig_pre + 1 \
			and ref.framebuffer.perf_submit_sequence == old_pre + 1, "both texture submits on same delivery")
		var opt_bytes := opt_pixels.image.get_data()
		var ref_bytes := ref_pixels.image.get_data()
		_check(opt_bytes == ref_bytes, "full canvas RGBA exact at frame %d Simple=%s" % [frame, simple])
		opt_crc.update(opt_bytes)
		ref_crc.update(ref_bytes)
		wait_colors[opt_pixels.image.get_pixel(wait.x, wait.y)] = true
		var separator := opt._subwin.tree.rect("TimeSep").get_center()
		separator_colors[opt_pixels.image.get_pixelv(separator)] = true
		if invalidate:
			_check(opt_pixels.back_visits == prior_back_calls + 1,
				"underlay, opacity, or asset edit must invalidate at %d" % frame)
		if frame < 46:
			var weather_pixels := opt_pixels.image.get_region(Rect2i(30, 54, 300, 216)).get_data()
			if weather_first.is_empty():
				weather_first = weather_pixels
			else:
				weather_changed = weather_changed or weather_pixels != weather_first
		samples += 1
	var sha := opt_crc.finish().hex_encode()
	var old_sha := ref_crc.finish().hex_encode()
	_check(sha == old_sha and samples > 12 and sep_steps > 0 and wait_steps > 0 \
		and wait_colors.size() > 1 and separator_colors.size() == 2,
		"exact rendered sequence with visibly changing wait and clock")
	_check((weather_changed and weather_steps > 0) if not simple else (not weather_changed and weather_steps == 0),
		"Normal visibly changes weather while Simple preserves the same hold")
	_check(ref_pixels.back_visits == samples and opt_pixels.back_visits == 8 \
		and opt_pixels.visited == 8 and ref_pixels.visited == 8,
		"two warmup paints per exact underlay/opacity/source epoch, with unchanged MesFrame hit count")
	print("mes_backdrop Simple=", simple, " native=", native, " frames=", samples, " rgba=", sha,
		" back_blends=", ref_pixels.back_visits, "->", opt_pixels.back_visits,
		" frame_blends=", ref_pixels.visited, "->", opt_pixels.visited,
		" weather_steps=", weather_steps, " wait_steps=", wait_steps, " separator_steps=", sep_steps)
	opt.framebuffer.free()
	ref.framebuffer.free()
	assets.clear()


func _run() -> void:
	var font := VisitFont.new()
	_frame_cache(font)
	_backdrop_live(false)
	_backdrop_live(true)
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
