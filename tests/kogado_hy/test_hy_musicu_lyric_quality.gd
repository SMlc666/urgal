extends "res://tests/kogado_hy/test_hy_musicu_visual_gaps.gd"
## Runtime-generated raster/control only. The theme's lyric text is not needed.
const LyricRaster := preload("res://engines/kogado_hy/hy_musicu_lyric_raster.gd")
const LYRIC_CHART := "0,0,key1,d\n882,0.01,@,L\n1764,0.02,@,I\n352800,4,key1,s"

class FixtureFont extends HyBitmapFont:
	var normal_draws := 0
	var stable := true

	func draw_text_wrapped(dst: UrgalSurface, text: String, rect: Rect2i, color := Color.WHITE,
			shadow := Color(0, 0, 0, 0.85), line_height := 23, max_chars := -1) -> int:
		normal_draws += 1
		return super.draw_text_wrapped(dst, text, rect, color, shadow, line_height, max_chars)

	func has_stable_glyphs(text: String) -> bool:
		return stable and super.has_stable_glyphs(text)

	func _init(px := 20) -> void:
		super(px, [])
		var glyph := Image.create_empty(3, 4, false, Image.FORMAT_RGBA8)
		glyph.fill(Color.TRANSPARENT)
		glyph.set_pixel(0, 0, Color.WHITE)
		glyph.set_pixel(2, 0, Color.WHITE)
		glyph.set_pixel(0, 2, Color.WHITE)
		var second := glyph.duplicate()
		second.fill(Color.WHITE)
		var y := -39 if px == 48 else -8
		_glyph_cache[76] = {"img": glyph, "off": Vector2i(0, y), "adv": 8}
		_glyph_cache[73] = {"img": second, "off": Vector2i(0, y), "adv": 8}

	func scaled_face(px: int) -> HyBitmapFont:
		return FixtureFont.new(px)


class SoundClock extends "res://engines/kogado_hy/hy_rhythm_playback.gd":
	# Only these two driver observations are modeled; the actual
	# performance clock, chart, and canvas submission stay in use.
	const BASE_DELAY := 0.040
	var mix_head := 0.0
	var output_delay := BASE_DELAY

	func point(pcm: int) -> void:
		mix_head = BASE_DELAY + float(pcm) / HyMusicuController.AUDIO_UNITS_PER_SEC

	func _mixed_seconds() -> float:
		return mix_head

	func _driver_delay() -> float:
		return output_delay


func _check_missing_musicu_owner() -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		_need(false, "fresh player without Musicu")
		p.free()
		return
	p.set_process(false)
	_need(p.engine.musicu == null and not p._performance._owns_track(), "title has no Musicu or owned track")
	p.config_state.word_mode = 1
	p.config_state.voice_vol = 40
	p.apply_config()
	_need(p.engine.musicu == null and is_equal_approx(p.audio_mgr.voice_player.volume_linear, 0.4),
		"Hi-Quality without Musicu must not interrupt unrelated voice configuration")
	p.free()


func _check_arithmetic() -> void:
	var source := Image.create_empty(10, 10, false, Image.FORMAT_RGBA8)
	source.fill(Color.BLACK)
	# A lonely high-res subpixel in the output's (2,2) cell; also include
	# a full adjacent cell, and a corner mark rejected as a shadow source.
	source.set_pixel(4, 4, Color.WHITE)
	source.fill_rect(Rect2i(2, 4, 2, 2), Color.WHITE)
	source.fill_rect(Rect2i(0, 0, 2, 2), Color.WHITE)
	var controls := LyricRaster.reduce_to_planes(source.get_data(), Vector2i(5, 5), Rect2i(0, 0, 5, 5))
	var bg := PackedByteArray([210, 120, 12, 181])
	var center := LyricRaster.compose(bg, Vector2i.ONE, Vector2i(2, 2), controls)
	var edge := LyricRaster.compose(bg, Vector2i.ONE, Vector2i(0, 0), controls)
	var adjacent := LyricRaster.compose(bg, Vector2i.ONE, Vector2i(2, 1), controls)
	var no_diagonal := LyricRaster.compose(bg, Vector2i.ONE, Vector2i(3, 1), controls)
	_need(center == PackedByteArray([63, 63, 63, 181]), "2x one-subpixel floors to 63; subtract saturates before add")
	_need(edge == PackedByteArray([255, 255, 255, 181]), "4/4 bright samples add without changing alpha")
	_need(adjacent == PackedByteArray([147, 57, 0, 181]), "only the expected cardinal shadow subtracts")
	_need(no_diagonal == bg, "diagonal coverage must not cast shadow")
	_need(LyricRaster.compose(bg, Vector2i.ONE, Vector2i(0, 1), controls) == bg,
		"outer source border does not contribute to the generated shadow plane")
	var clipped := LyricRaster.reduce_to_planes(source.get_data(), Vector2i(5, 5), Rect2i(0, 0, 2, 2))
	_need(LyricRaster.compose(bg, Vector2i.ONE, Vector2i(2, 2), clipped) == bg,
		"source plane clipping cannot paint beyond the requested rectangle")


func _check_normal_region() -> void:
	# Independent old painter, varying clipping/location/size, font revision,
	# line and temporary glyph readiness; include non-opaque underlay pixels.
	var raster := LyricRaster.new()
	var font := FixtureFont.new()
	var reference := FixtureFont.new()
	for i in range(8):
		var text := "I" if i >= 5 else "L"
		var rect := Rect2i(-2, 1, 18, 22) if i < 2 else Rect2i(1, 1, 9, 21)
		if i == 4:
			for f in [font, reference]:
				f._glyph_revision += 1
				f._glyph_cache[76].off += Vector2i(1, 0)
		if i == 6:
			font._glyph_revision += 1 # Same line after a transient face refresh.
		font.stable = i < 6
		var dst := UrgalSurface.new(12 + int(i >= 3), 22, Color8(16, 42, 83, 131))
		var wanted := UrgalSurface.from_image(dst.image)
		reference.draw_text_wrapped(wanted, text, rect, Color.WHITE, Color(0, 0, 0, 0.9), 24)
		var calls := font.normal_draws
		raster.draw_normal(dst, text, rect, font)
		_need(dst.image.get_data() == wanted.image.get_data(), "Normal memo exact clipped RGBA %d" % i)
		_need(font.normal_draws - calls == int(i != 1),
			"Normal memo revisits on changed region/font/line %d" % i)
	# A qualified High draw and a Normal draw with the same backing may not
	# adopt each other's composed image, even when the identity is unchanged.
	var rect := Rect2i(0, 0, 18, 24)
	var dst := UrgalSurface.new(18, 24, Color.NAVY_BLUE)
	var high := UrgalSurface.from_image(dst.image)
	var normal := UrgalSurface.from_image(dst.image)
	font.stable = true
	raster.draw_normal(dst, "L", rect, font)
	var calls := font.normal_draws
	raster.draw(high, "L", rect, font)
	raster.draw_normal(normal, "L", rect, font)
	_need(font.normal_draws == calls + 1 and normal.image.get_data() == dst.image.get_data()
		and high.image.get_data() != normal.image.get_data(), "Normal/High cannot share composed pixels")


func _open_lyric_song(word_mode: int, sound := false) -> KogadoHyMainPlayer:
	var p := _new_player()
	if p == null:
		_need(false, "isolated actual Musicu player")
		return null
	if sound:
		p._performance = SoundClock.new(p)
	p.surface_renderer.font = FixtureFont.new()
	p.open_config_menu(p.AppState.TITLE)
	_click_config(p, "timing_timer")
	if sound:
		_click_config(p, "timing_sound")
	_click_config(p, "word_off")
	if word_mode != 2:
		_click_config(p, "word_normal" if word_mode == 0 else "word_hiqual")
	_click_config(p, "cfg_exit")
	var saved := HyConfigState.new()
	var timing_mode := 0 if sound else 1
	_need(saved.load_from_sandbox(p.saves) and saved.word_mode == word_mode and saved.timing_mode == timing_mode
		and p.config_state.word_mode == word_mode and p.config_state.timing_mode == timing_mode,
		"real Config clicks and Exit persist the selected lyrics/timing options")
	_need(p.open_song_select() and p.selected_song_code() == SONG, "same fresh Free Play song for each lyric mode")
	_key(KEY_ENTER)
	p._process(33.0 / 30.0)
	if not await _wait_track(p):
		_need(false, "the chosen song owns the real track")
		p.free()
		return null
	p._process(0.0)
	return p


func _probe(word_mode: int, skip_first := false) -> Dictionary:
	var p := await _open_lyric_song(word_mode)
	if p == null:
		return {}
	var mc := p.engine.musicu
	var pixels := p.framebuffer.surface.image
	var word := p.musicu_renderer.tree.rect("WordP")
	_need(word == Rect2i(32, 262, 576, 26) and mc.lyrics.size() == 2 and mc.current_pcm_pos == 0,
		"same chart, exact lyric panel and start cursor")
	var initial := pixels.get_region(word).get_data()
	_key(KEY_D)
	_need(mc.notes[0].judged and mc.score == 35 and mc.note_visual_y(mc.notes[0]) == 16
		and mc.clef_phase == 6 and p.audio_mgr._keysound_ids.count("key1") == 1,
		"actual Window D still scores GREAT with bounce, clef and one assigned voice")
	if skip_first:
		p._process(1764.0 / HyMusicuController.AUDIO_UNITS_PER_SEC)
		_need(mc.active_lyric == "I" and mc.current_pcm_pos == 1764,
			"one batched logical delivery reaches the latest of two covered lyric rows")
		var result := {"second": pixels.get_region(word).get_data()}
		p._performance.retire()
		p.audio_mgr.stop_all()
		p.free()
		return result
	p._process(881.0 / HyMusicuController.AUDIO_UNITS_PER_SEC)
	_need(mc.current_pcm_pos == 881 and mc.active_lyric.is_empty()
		and pixels.get_region(word).get_data() == initial, "lyric must not appear one unit early")
	p._process(1.0 / HyMusicuController.AUDIO_UNITS_PER_SEC)
	var live := pixels.get_region(word).get_data()
	_need(mc.current_pcm_pos == 882 and mc.active_lyric == ("" if word_mode == 2 else "L")
		and ((live == initial) == (word_mode == 2)), "onset and OFF use the same exact chart boundary")
	if word_mode == 1:
		# The generated L yields 63 ink and 126 combined shadow at this
		# native-centered position; subtraction floors before addition.
		_need(pixels.get_pixel(315, 266) == Color8(63, 63, 83),
			"Hi-Quality paints the centered 2x ink/shadow result, not the Normal raster")
	var staff := pixels.get_region(Rect2i(0, 300, 640, 180)).get_data()
	var unrelated := pixels.get_region(Rect2i(0, 0, 640, 240)).get_data()
	var score := mc.score
	var font := p.surface_renderer.font as FixtureFont
	var calls := font.normal_draws
	p.framebuffer.perf_sample = true
	var sequence := p.framebuffer.perf_submit_sequence
	p._process(0.0)
	_need(pixels.get_region(word).get_data() == live
		and p.framebuffer.perf_submit_sequence == sequence + 1,
		"unchanged lyrics still reach the next actual CPU texture submit")
	if word_mode == 0:
		_need(font.normal_draws == calls, "Normal lyric does not redraw identical ink on identical pixels")
		# Paint a legitimate change to the loaded upper layer at the quiet
		# end of WordP. Reusing old composition would hide this new pixel.
		var marker := word.end - Vector2i(4, 12)
		var bg := p.musicu_renderer.song_bg_surface.image
		var old := bg.get_pixelv(marker)
		bg.set_pixelv(marker, Color.CORAL)
		p._process(0.0)
		_need(font.normal_draws == calls + 1 and pixels.get_pixelv(marker) == Color.CORAL,
			"changed upper layer invalidates the same lyric's memo and gets submitted")
		bg.set_pixelv(marker, old)
		p._process(0.0)
		_need(font.normal_draws == calls + 2 and pixels.get_region(word).get_data() == live,
			"restored layer cannot inherit the old alternate pixels")
	p._process(882.0 / HyMusicuController.AUDIO_UNITS_PER_SEC)
	_need(mc.active_lyric == ("" if word_mode == 2 else "I") and mc.current_pcm_pos == 1764
		and ((pixels.get_region(word).get_data() != live) == (word_mode != 2)),
		"second word replaces old masks at its own boundary")
	var second := pixels.get_region(word).get_data()
	p._performance.retire()
	p.audio_mgr.stop_all()
	p.free()
	return {"initial": initial, "live": live, "staff": staff, "unrelated": unrelated, "score": score,
		"second": second}


func _sound_delivery(p: KogadoHyMainPlayer, frames: Array[PackedByteArray],
		pcm: int, line: String, expected: PackedByteArray, label: String, paint := true) -> void:
	var count := frames.size()
	# This large host delta would reach both words if Timer were used.
	p._process(0.20)
	var mc := p.engine.musicu
	_need(mc.current_pcm_pos == pcm and mc.active_lyric == line, "Sound High chart: " + label)
	_need(frames.size() == count + int(paint) and not frames.is_empty() and frames.back() == expected,
		"Sound High submitted WordP: " + label)


func _check_sound(high: Dictionary) -> void:
	var p := await _open_lyric_song(1, true)
	if p == null:
		return
	var wave := p._performance as SoundClock
	var word := p.musicu_renderer.tree.rect("WordP")
	var frames: Array[PackedByteArray] = []
	p.framebuffer.canvas_submitted.connect(func(_seq: int, _t_us: int, image: Image) -> void:
		frames.append(image.get_region(word).get_data()))
	wave.point(881)
	_sound_delivery(p, frames, 881, "", high.initial, "one audio unit before first line")
	wave.point(882)
	_sound_delivery(p, frames, 882, "L", high.live, "first line on the exact audio unit")
	_sound_delivery(p, frames, 882, "L", high.live, "repeated mix sample")
	wave.point(880)
	_sound_delivery(p, frames, 882, "L", high.live, "backward mix sample")
	wave.point(1764)
	p.audio_mgr.bgm_player.stream_paused = true
	_sound_delivery(p, frames, 882, "L", high.live, "paused with mix head past the next line", false)
	p.audio_mgr.bgm_player.stream_paused = false
	# More buffering after resume: the same mix head is now 441 units earlier.
	wave.output_delay = 0.045
	_sound_delivery(p, frames, 1323, "L", high.live, "resume with refreshed output delay")
	wave.point(2204)
	_sound_delivery(p, frames, 1763, "L", high.live, "one audio unit before the second line")
	wave.point(2205)
	_sound_delivery(p, frames, 1764, "I", high.second, "second line replaces first on the exact audio unit")
	p._performance.retire()
	p.audio_mgr.stop_all()
	p.free()


func _run() -> void:
	_check_missing_musicu_owner()
	_check_arithmetic()
	_check_normal_region()
	if not ClassDB.class_exists("UrgalHyCodec") or not _make_suite():
		_need(false, "fixture needs the built native codec")
	else:
		var song := _fixtures.get_current_dir().path_join("Song").path_join(SONG).path_join("Song.pak")
		var img := UrgalSurface.new(640, 300, FREE_BG)
		if not _pack(song, {"Song.txt": "Synthetic\nTitle\nOwned".to_ascii_buffer(),
				"song.csv": LYRIC_CHART.to_ascii_buffer(), "songbg.png": img.image.save_png_to_buffer()}):
			_need(false, "lyric fixture archive")
		else:
			var normal := await _probe(0)
			var high := await _probe(1)
			var off := await _probe(2)
			var batch := await _probe(1, true)
			if normal.is_empty() or high.is_empty() or off.is_empty() or batch.is_empty():
				_need(false, "all three modes reached the same authored fixture boundary")
			else:
				_need(normal.live != high.live and off.initial == off.live, "same-stage Normal/High distinction and Off")
				_need(high.second == batch.second, "batched lyric delivery must not leave previously presented ink")
				for field in ["initial", "staff", "unrelated", "score"]:
					_need(normal[field] == high[field] and high[field] == off[field],
						"music lyric mode must not change " + field)
				await _check_sound(high)
	await create_timer(0.15).timeout
	print("Musicu lyric quality: failures=", failures)
	quit(int(failures > 0))
