extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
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
	var letter := false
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
			var ink := Image.create(26 if letter else 18, 27 if letter else 20, false, Image.FORMAT_RGBA8)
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


# The normal scene loader reads these generated SR01 bytes. Starting text
# comes from real 0x40, with separate 0x49 and viewport gestures.
class LetterPlayer extends KogadoHyMainPlayer:
	var compose_us := 0
	func _render_current_state() -> void:
		var start := Time.get_ticks_usec()
		super._render_current_state()
		compose_us = Time.get_ticks_usec() - start


class LetterSource extends RefCounted:
	var image: PackedByteArray
	func has_entry(path: String) -> bool:
		return path == "letter-test"
	func read_entry(path: String) -> PackedByteArray:
		return image if has_entry(path) else PackedByteArray()


func _letter_script(kind: String, rows: int, cols: int) -> PackedByteArray:
	var body := "01000000000064000100010000004600".hex_decode()
	if kind.begins_with("beat_"):
		body.append_array("01003c0000004500".hex_decode()) # Authored speed 60, not a VM field override.
	body.append_array("01000100000040004900".hex_decode())
	match kind:
		"underlay":
			body.append_array("010000000000630041004100".hex_decode())
		"page":
			body.append_array("42000100040000000100000000004700".hex_decode())
		"row":
			pass
		_:
			body.append_array("41004100".hex_decode())
	body.append_array("010002000000400049000f00".hex_decode())
	var data := "SR01".to_ascii_buffer()
	data.resize(66)
	var code_len := 14 + body.size()
	data.encode_u32(8, 1)
	data.encode_u32(28, 52)
	data.encode_u32(32, code_len)
	data.encode_u32(36, 1)
	data.encode_u32(40, 52 + code_len)
	data.encode_u32(48, 2)
	data.encode_u32(52, code_len)
	data.encode_u16(56, 2)
	data.encode_u32(60, body.size())
	data[64] = 97
	data.append_array(body)
	var row := "82a082a282a482a682a882a9".repeat(4).hex_decode().slice(0, cols * 2)
	var prior := PackedByteArray()
	for i in rows:
		if i > 0:
			prior.append(10)
		prior.append_array(row)
	var table := data.size()
	var appended := "82b182b3" if kind == "beat_rewrite" else "82ab8142"
	if kind.begins_with("long"):
		var line := "82a082a282a482a682a882a9".repeat(4).substr(0, 20 * 4)
		appended = line + "0a" + line + "0a" + line
	for word: PackedByteArray in [prior, appended.hex_decode()]:
		var at := data.size()
		data.resize(at + 2)
		data.encode_u16(at, word.size() + 3)
		data.append_array(word)
		data.append(0)
	data.encode_u32(44, data.size() - table)
	return data


func _letter_click() -> void:
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = Vector2(360.5, 230.5)
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _letter_key(code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.location = KEY_LOCATION_LEFT
	event.pressed = down
	root.push_input(event, true)


class ColdNovelLayout extends SubWin:
	func _novel_layout_for_draw(message: String, visible_chars: int, _settled: bool) -> Dictionary:
		return novel_cell_layout(message, visible_chars)


func _letter_trace(kind: String, cold: bool, benchmark := false) -> Dictionary:
	var p := LetterPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		return {}
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	var fb := p.framebuffer
	fb.set_anchors_preset(Control.PRESET_TOP_LEFT)
	fb.position = Vector2.ZERO
	fb.size = Vector2(800, 600) if kind == "scaled" else Vector2(640, 480)
	p.engine.profile = SrTitleProfile.new()
	p.system_data.authored_reads.load_from(p.saves)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	var vm := p.engine.vm
	var sr := p.surface_renderer
	if cold:
		var uncached := ColdNovelLayout.new()
		uncached.bind(Isolation.Forms.subwin(), sr.load_surface, sr.blend_codec)
		sr._subwin = uncached
	var ui := sr._avg_panels()
	var font := VisitFont.new()
	font.letter = true # oversized alpha ink and shadows overlap on both axes
	font.transient = kind == "fallback"
	sr.font = font
	p.config_state.set_slider_value("text_speed", 50 if kind == "beat_rewrite" else 100)
	var rows := 2 if kind == "short" else 6
	var cols := 12 if kind == "short" else 24
	var source := LetterSource.new()
	source.image = _letter_script(kind, rows, cols)
	p.vfs.mount_provider("Script", source)
	sr._surface_cache["SR/MesWait"] = UrgalSurface.new(20, 140, Color.SADDLE_BROWN)
	_check(p.start_new_game("letter-test"), "generated file-backed letter enters normally")
	for i in 12:
		if vm.revealing_text:
			break
		p._process(1.0 / 30.0)
	p._process(35.0)
	p._process(1.0 / 30.0)
	_check(vm.novel_mode and vm.waiting_click and int(p.avg_visible_chars) == vm.message_buffer.length(),
		"letter is fully visible at its first authored wait")
	if kind == "font":
		font.style = 3
		font.fallback_face.changed.emit()
	elif kind == "restore":
		_letter_key(KEY_H, true)
		_letter_key(KEY_H, false)
		_check(not p.avg_mes_visible, "ordinary hide suppresses the Novel letter")
		font.style = 4
		font.fallback_face.changed.emit()
		var prior := font.glyph_visits
		_letter_key(KEY_H, true)
		_letter_key(KEY_H, false)
		_check(p.avg_mes_visible and vm.waiting_click and font.glyph_visits - prior == rows * cols,
			"restoring the letter with a new font revision redraws all existing glyphs")
	elif kind == "position":
		var node := ui.tree.node("NovelText")
		var area: Rect2i = node.local
		area.position += Vector2i(8, 4)
		ui.tree.set_rect("NovelText", area)
	var cell := Vector2i(cols, rows - 1) if kind == "row" else (Vector2i(4, 0) if kind == "page" else Vector2i(0, rows + 1))
	var bounds := ui.tree.rect("NovelText")
	var spot := bounds.position + cell * Vector2i(20, 24) + Vector2i(12, 8)
	var marks := []
	var times: Array[int] = []
	var images := []
	var submit := func(_seq: int, stamp: int, image: Image) -> void:
		marks.append([vm.pc, int(p.avg_visible_chars), vm.waiting_click, image.get_pixelv(spot)])
		times.append(stamp)
	fb.canvas_submitted.connect(submit)
	if cold:
		ui._clear_mes_text_cache()
	var retained: Image = ui._mes_text_result
	var retained_bytes := 0 if retained == null else retained.get_width() * retained.get_height() * 4
	if benchmark:
		# Exclude synthetic setup from the first measured host delta.
		await process_frame
		await process_frame
	var visits := font.glyph_visits
	var t := Time.get_ticks_usec()
	var pressed := t
	_letter_click()
	var press_us := Time.get_ticks_usec() - t
	var press_compose := p.compose_us
	var press_visits := font.glyph_visits - visits
	var old := fb.surface.image.get_pixelv(spot)
	var before := int(p.avg_visible_chars)
	_check(vm.revealing_text and not vm.waiting_click and marks.size() == 1, "ordinary press starts timed append; release is inert")
	if benchmark:
		p.set_process(true) # Actual host callback delta, not a synthesized reveal tick.
		var deadline := Time.get_ticks_usec() + 1500000
		while marks.size() < 2 and Time.get_ticks_usec() < deadline:
			await process_frame
		p.set_process(false)
		var delivered: bool = marks.size() == 2 and marks[1][1] == before + 1 and marks[1][3] != old
		_check(delivered, "real host delivery observed exactly the first changed uploaded glyph")
		var perf: Array = [press_us, press_compose, p.compose_us, times[1] - pressed] if delivered else []
		fb.canvas_submitted.disconnect(submit)
		p.free()
		return {"us": perf}
	images.append(fb.surface.image.get_data())
	var beat := kind.begins_with("beat_")
	var deliveries := 5 if kind == "beat_rewrite" else 10
	var dt := 1.0 / 60.0
	if beat:
		_check(vm.text_speed == 60, "real authored speed opcode controls this letter")
		for i in deliveries - 1:
			p._process(dt)
	else:
		p._process(0.095)
	_check(int(p.avg_visible_chars) == before and fb.surface.image.get_pixelv(spot) == old and marks.size() == 1,
		"earlier delivery has no first fresh glyph or submit")
	if cold:
		ui._clear_mes_text_cache()
	visits = font.glyph_visits
	if kind == "beat_short":
		p._process(dt - 0.000001)
		p._process(0.0)
		_check(int(p.avg_visible_chars) == before and marks.size() == 1 and fb.surface.image.get_pixelv(spot) == old,
			"a positive delivery one microsecond short, then zero time: no first ink")
		p._process(0.000001)
	else:
		p._process(dt if beat else 0.010)
	var ink_visits := font.glyph_visits - visits
	_check(int(p.avg_visible_chars) == before + 1 and fb.surface.image.get_pixelv(spot) != old and marks.size() == 2,
		"first fresh ink has its own CPU upload at the authored threshold")
	images.append(fb.surface.image.get_data())
	if cold:
		ui._clear_mes_text_cache()
	if beat:
		for i in deliveries:
			p._process(dt)
		_check(marks.size() == 3 and int(p.avg_visible_chars) == before + 2 and not vm.waiting_click
			and vm.pause_phase == SR01ScriptVM.Pause.RELEASED,
			"the last cell, starting from a partially revealed run, has its own upload before WAIT")
		images.append(fb.surface.image.get_data())
		p._process(0.0)
		_check(marks.size() == 3 and not vm.waiting_click, "zero time does not consume the Novel release")
		p._process(1.0 / 30.0)
	elif kind == "skip":
		_letter_key(KEY_CTRL, true)
		p._process(0.0)
		_letter_key(KEY_CTRL, false)
	else:
		_letter_click()
	_check(vm.waiting_click and int(p.avg_visible_chars) == vm.message_buffer.length() and marks.size() == (4 if beat else 3),
		"completed text settles at its explicit wait without consuming it")
	images.append(fb.surface.image.get_data())
	fb.canvas_submitted.disconnect(submit)
	p.free()
	return {"visits": [press_visits, ink_visits], "marks": marks, "images": images, "retained": retained_bytes}



# Optional local timing control with real installed font atlas lookup. CI's
# unconditional pixel proof does not assume the host has CJK fonts.
class CountedSystemLetterFont extends HyBitmapFont:
	var glyph_visits := 0
	func _init() -> void:
		var face := SystemFont.new()
		face.font_names = PackedStringArray(["Noto Sans CJK JP"])
		super(20, [face], face)
	func _get_glyph(codepoint: int) -> Dictionary:
		glyph_visits += 1
		return super._get_glyph(codepoint)


# Ablate only live cache promotion. The same old settled prefix remains
# available, and all real VM, Window and renderer paths stay active.
class WaitOnlyNovelCache extends SubWin:
	func _draw_novel_text(dst: UrgalSurface, font: HyBitmapFont, visible: String, bounds: Rect2i,
			steady_tone: Rect2i, waiting: bool) -> void:
		if waiting or visible.is_empty():
			super._draw_novel_text(dst, font, visible, bounds, steady_tone, waiting)
			return
		var key := _mes_text_key.duplicate()
		var face := _mes_text_font
		var base := _mes_text_base
		var result := _mes_text_result
		super._draw_novel_text(dst, font, visible, bounds, steady_tone, false)
		_mes_text_key = key
		_mes_text_font = face
		_mes_text_base = base
		_mes_text_result = result


func _long_letter_trace(kind: String, ablate: bool, preserve_pixels: bool) -> Dictionary:
	var p := LetterPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		return {}
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	var fb := p.framebuffer
	fb.set_anchors_preset(Control.PRESET_TOP_LEFT)
	fb.position = Vector2.ZERO
	fb.size = Vector2(640, 480)
	p.engine.profile = SrTitleProfile.new()
	p.system_data.authored_reads.load_from(p.saves)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	var vm := p.engine.vm
	var sr := p.surface_renderer
	if ablate:
		var panel := WaitOnlyNovelCache.new()
		panel.bind(Isolation.Forms.subwin(), sr.load_surface, sr.blend_codec)
		sr._subwin = panel
	var ui := sr._avg_panels()
	var font: Variant = CountedSystemLetterFont.new() if kind == "long_actual_font" else VisitFont.new()
	if font is VisitFont:
		font.letter = true # Overlapping semi-transparent ink/shadows, not a byte copy.
	sr.font = font
	p.config_state.set_slider_value("text_speed", 100)
	var source := LetterSource.new()
	source.image = _letter_script(kind, 6, 24)
	p.vfs.mount_provider("Script", source)
	sr._surface_cache["SR/MesWait"] = UrgalSurface.new(20, 140, Color.SADDLE_BROWN)
	_check(p.start_new_game("letter-test"), "generated long letter enters the ordinary scene loader")
	for i in 12:
		if vm.revealing_text:
			break
		p._process(1.0 / 30.0)
	p._process(35.0)
	p._process(1.0 / 30.0)
	_check(vm.novel_mode and vm.waiting_click and int(p.avg_visible_chars) == vm.message_buffer.length(),
		"long letter starts at actual settled WAIT")
	var marks := []
	var pixels: Array[PackedByteArray] = []
	var delivery := [0]
	var submit := func(sequence: int, _stamp: int, image: Image) -> void:
		marks.append([delivery[0], sequence, vm.pc, int(p.avg_visible_chars), vm.waiting_click,
			vm.click_wait_epoch, vm.pause_phase])
		if preserve_pixels:
			pixels.append(image.get_data())
	fb.canvas_submitted.connect(submit)
	fb.perf_sample = true
	var idle_visits: int = font.glyph_visits
	var idle_us: Array[int] = []
	for i in 21:
		delivery[0] += 1
		var previous := marks.size()
		p._process(1.0 / 30.0)
		if marks.size() != previous:
			idle_us.append(p.compose_us)
	idle_visits = font.glyph_visits - idle_visits
	var stable_wait := vm.click_wait_epoch
	var before := int(p.avg_visible_chars)
	var before_visit: int = font.glyph_visits
	delivery[0] += 1
	var begin := Time.get_ticks_usec()
	_letter_click()
	var tap_us := Time.get_ticks_usec() - begin
	_check(vm.revealing_text and not vm.waiting_click and int(p.avg_visible_chars) == before + 2,
		"one physical click releases the old WAIT and positions two authored rows without first new ink")
	before = int(p.avg_visible_chars)
	var tap_visits: int = font.glyph_visits - before_visit
	var next_us: Array[int] = []
	var skip := false
	var changed_font := false
	var changed_underlay := false
	var old_tone_generation := -1
	var active_frames := 0
	for i in 300:
		if vm.waiting_click:
			break
		delivery[0] += 1
		var previous := marks.size()
		var appended := int(p.avg_visible_chars) - before
		if kind == "long_skip" and appended >= 22 and not skip:
			_letter_key(KEY_CTRL, true)
			skip = true
		if kind == "long_font" and appended >= 22 and not changed_font:
			font.style = 3
			font.fallback_face.changed.emit()
			p.avg_dirty = true
			changed_font = true
		if kind == "long_underlay" and appended >= 22 and not changed_underlay:
			old_tone_generation = ui._tone_generation
			vm.active_bg = -2 if vm.active_bg == -3 else -3
			p.avg_dirty = true
			changed_underlay = true
		p._process(0.0 if skip else 1.0 / 30.0)
		if skip:
			_letter_key(KEY_CTRL, false)
		if marks.size() != previous:
			next_us.append(p.compose_us)
			active_frames += 1
	_check(vm.waiting_click and int(p.avg_visible_chars) == vm.message_buffer.length() and vm.click_wait_epoch == stable_wait + 1,
		"long append settles at exactly the next authored WAIT")
	_check(int(p.avg_visible_chars) - before == 62, "complete authored append contains 60 cells and two embedded newlines")
	if kind == "long_skip":
		_check(skip and not p.avg_skip_mode and not p._skip_requested(), "ordinary Ctrl release cannot retain skip")
	if kind == "long_font":
		_check(changed_font, "font revision changed during actual partial reveal")
	if kind == "long_underlay":
		_check(changed_underlay and ui._tone_generation > old_tone_generation,
			"changed underlay actually invalidates the old exact retained tone during reveal")
	if kind == "long_actual_font":
		_check(font.missing.is_empty() and font.has_stable_glyphs(ui._mes_text_key[0]),
			"installed font benchmark used real, stable, covered glyphs rather than missing boxes")
	var count: int = font.glyph_visits - before_visit
	var result := {"marks": marks, "pixels": pixels, "visits": count, "idle_visits": idle_visits,
		"tap_visits": tap_visits, "tap_us": tap_us, "idle_us": idle_us, "next_us": next_us,
		"active_frames": active_frames}
	fb.canvas_submitted.disconnect(submit)
	p.free()
	return result


func _median_time(values: Array) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	if sorted.is_empty():
		return -1.0
	return (sorted[(sorted.size() - 1) / 2] + sorted[sorted.size() / 2]) / 2.0


func _long_letter_prefix() -> void:
	# Compare every full frame, including idle marker, newly painted cell,
	# last cell/released state and next distinct WAIT. Use ablation only for
	# byte proof; the optional benchmark below runs the unmodified production
	# path, so baseline/candidate can be measured as two separate exact builds.
	var kinds := ["long", "long_skip", "long_font", "long_underlay"]
	if OS.get_cmdline_user_args().has("--actual-font"):
		kinds.append("long_actual_font")
	for kind in kinds:
		var old := _long_letter_trace(kind, true, true)
		var next := _long_letter_trace(kind, false, true)
		_check(not old.is_empty() and not next.is_empty() and old.marks == next.marks and old.pixels == next.pixels,
			"long reveal %s exact full RGBA and per-delivery WAIT/PC/order" % kind)
		if old.is_empty() or next.is_empty():
			continue
		_check(old.idle_visits == 0 and next.idle_visits == 0 and old.tap_visits == 0 and next.tap_visits == 0,
			"settled idle and next tap still reuse the same complete prefix")
		if kind == "long":
			_check(old.visits > 1500 and next.visits < 600, "long monotonic reveal scales with bounded appended ink visits, not the triangular suffix")
		print("long Novel ", kind, " exact frames=", next.marks.size(), " glyph visits ", old.visits, " -> ", next.visits,
			" idle=", next.idle_visits, " tap=", next.tap_visits)


func _long_letter_benchmark() -> void:
	var kind := "long_actual_font" if OS.get_cmdline_user_args().has("--actual-font") else "long"
	for i in 4:
		var run := _long_letter_trace(kind, false, false)
		if run.is_empty():
			continue
		print("long Novel production bench round=", i, " frames=", run.active_frames,
			" idle submissions=", run.idle_us.size(), " idle median_us=", _median_time(run.idle_us),
			" tap_us=", run.tap_us, " glyph visits=", run.visits, " reveal median_us=", _median_time(run.next_us),
			" reveal sum_us=", run.next_us.reduce(func(a, b): return a + b, 0))


func _letter_prefix() -> void:
	var near := 152.0 - 1e-12
	_check(HyConfigState.step_typewriter_reveal(near, 0.0, 500) == near,
		"zero delivery does not round a preexisting fractional text position")
	for kind in ["short", "paragraph", "row", "scaled", "skip", "restore", "font", "position", "underlay", "page", "fallback", "beat_exact", "beat_short", "beat_rewrite"]:
		var old: Dictionary = await _letter_trace(kind, true)
		var next: Dictionary = await _letter_trace(kind, false)
		_check(not old.is_empty() and not next.is_empty() and old.marks == next.marks and old.images == next.images,
			"letter %s full RGBA and submit/VM order match cold composition" % kind)
		if old.is_empty() or next.is_empty():
			continue
		if kind in ["short", "paragraph", "row", "scaled", "skip", "restore"] or kind.begins_with("beat_"):
			_check(old.visits[0] >= 24 and old.visits[1] == old.visits[0] + 1 and next.visits == [0, 1],
				"letter %s redundant glyph work should be absent: %s -> %s" % [kind, old.visits, next.visits])
			_check(old.retained == 0 and next.retained == Layout.NOVEL_TEXT_RECT.get_area() * 4,
				"exactly one bounded rendered ROI is available, not a full frame or second underlay")
		else:
			_check(old.visits == next.visits, "letter %s does not reuse the previous text raster" % kind)
		print("novel prefix ", kind, " visits ", old.visits, " -> ", next.visits)
	if not OS.get_cmdline_user_args().has("--letter-bench"):
		return
	var max_fps := Engine.max_fps
	Engine.max_fps = 60
	for kind in ["short", "paragraph"]:
		var distributions := [[], []]
		for i in 12:
			for cold in [i % 2 == 0, i % 2 != 0]:
				var run: Dictionary = await _letter_trace(kind, cold, true)
				if run.us.size() == 4:
					distributions[int(not cold)].append(run.us)
		for label in 2:
			var rounds: Array = distributions[label]
			if rounds.size() != 12:
				continue
			var medians := []
			var p95 := []
			for field in 4:
				var values := rounds.map(func(run): return run[field])
				values.sort()
				medians.append((values[5] + values[6]) / 2)
				p95.append(values[11])
			print("letter bench ", kind, " ", "cold" if label == 0 else "warm",
				" us [dispatch, tap-compose, ink-compose, tap-to-ink] median=", medians, " p95=", p95)
	Engine.max_fps = max_fps



func _run() -> void:
	if OS.get_cmdline_user_args().has("--long-letter-measure"):
		_long_letter_benchmark()
		quit(0 if failures == 0 else 1)
		return
	_long_letter_prefix()
	if OS.get_cmdline_user_args().has("--long-letter-only"):
		quit(0 if failures == 0 else 1)
		return
	var font := VisitFont.new()
	_frame_cache(font)
	_backdrop_live(false)
	_backdrop_live(true)
	await _letter_prefix()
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
