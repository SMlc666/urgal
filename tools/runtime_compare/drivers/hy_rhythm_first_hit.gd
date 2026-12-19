extends "res://tools/runtime_compare/drivers/hy_rhythm_natural.gd"
## Authored SR01, software audio clock, viewport key input, CPU framebuffer.
## Test-only. The original observer and its output schema are not changed.
const R := preload("res://engines/kogado_hy/hy_musicu_renderer.gd")
const MOTION_SETTLED := 0
const MOTION_FIRST_DRAW := 16
const LAST_OBSERVABLE_TICK := 6
const PAINT_PROFILE := "hy-sr01-first-l-v1"

func _end(stage: String, receipt: Dictionary = {}) -> void:
	if _host != null:
		_host.stop_game()
	print("HY_RHYTHM_PORT_KEY=" + (stage if receipt.is_empty() else JSON.stringify(receipt)))
	quit(2 if receipt.is_empty() else 0)


func _observe(p: KogadoHyMainPlayer, profile: Dictionary, track: String,
		capture: AudioEffectCapture) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 30000
	var mc: HyMusicuController
	var pcm_ready := false
	var last_sample := -1
	var last_submit := -1
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if p.app_state != S.MUSICU or not p._performance.error.is_empty():
			return {"stage": "playback"}
		var player := p.audio_mgr.bgm_player
		if not (p._performance.can_judge() and player.playing
				and player.stream is AudioStreamWAV and p.audio_mgr.last_bgm_path == track):
			capture.clear_buffer()
			if mc != null:
				return {"stage": "playback"}
			continue
		if mc == null:
			mc = p.engine.musicu
			if not _anchored(mc, profile) or mc.notes[0].key != "l":
				return {"stage": "chart"}
			if not p.musicu_renderer.uses_authored_form:
				return {"stage": "authored_form"}
			capture.clear_buffer()
		if p.engine.musicu != mc or not mc.is_playing or mc.is_finished:
			return {"stage": "session"}
		var row: Dictionary = mc.notes[0]
		var sample := mc.current_pcm_pos
		var latest_submit := p.framebuffer.perf_submit_sequence
		var advanced := sample > last_sample and latest_submit > last_submit
		if sample < last_sample or row.judged or mc.notes[1].judged or mc.last_judgment != -1:
			return {"stage": "prior_note"}
		last_sample = sample
		last_submit = latest_submit
		if sample < 22050:
			capture.clear_buffer()
		elif not pcm_ready and capture.get_frames_available() > 0:
			for frame in capture.get_buffer(capture.get_frames_available()):
				if maxf(absf(frame.x), absf(frame.y)) > 0.0001:
					pcm_ready = true
					break
		# Wait for the live clock to enter the best bucket, with time on
		# both sides; never write the clock or press twice on a late draw.
		var diff := sample - int(row.pcm_pos)
		if diff >= M.WIN_GREAT:
			return {"stage": "great_window_unobserved"}
		if not advanced or not pcm_ready or diff < -M.WIN_GREAT + 100 or diff > 1000:
			continue
		return await _keyed_frame(p, mc, row, sample)
	return {"stage": "key_unobserved"}


func _keyed_frame(p: KogadoHyMainPlayer, mc: HyMusicuController,
		row: Dictionary, sample: int) -> Dictionary:
	var tile := HyOriginalLayout.get_qwerty_tile(String(row.key))
	var render := p.musicu_renderer
	var sheet := render.tree.rect("SheetP")
	var glyph_src := render.surface_renderer.load_surface("SR/SongAlphabet")
	if (tile.x < 0 or not sheet.has_area() or glyph_src == null or not glyph_src.is_valid()
			or glyph_src.image.get_size() != R.LETTER_SIZE * Vector2i(10, 3)
			or mc.score != 0 or row.has("hit_visual_tick")):
		return {"stage": "glyph_or_state"}
	# Build the expected opaque glyph mask independently from the original
	# atlas tile (top-left colour key), not the composited framebuffer.
	var glyph := glyph_src.image.get_region(Rect2i(tile * R.LETTER_SIZE, R.LETTER_SIZE))
	var points: Array[Vector2i] = []
	var key_color := glyph.get_pixel(0, 0)
	for y in glyph.get_height():
		for x in glyph.get_width():
			var color := glyph.get_pixel(x, y)
			if color != key_color and color.a > 0.999:
				points.append(Vector2i(x, y))
	if points.size() < 20:
		return {"stage": "glyph_mask"}
	var base := _glyph_pos(sheet.position, tile.x, int(row.pcm_pos), sample)
	var clip := sheet.intersection(Rect2i(sheet.position + Vector2i(9, 0), Vector2i(477, 180)))
	var before := _positions(p.framebuffer.surface.image, glyph, points, base, clip)
	if before != Vector2i(MOTION_SETTLED, -1):
		return {"stage": "glyph_before_unresolved"}
	var seq := p.framebuffer.perf_submit_sequence
	var hit_tick := mc._visual_tick
	var score := mc.score
	for edge: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_L
		key.physical_keycode = KEY_L
		key.unicode = 108
		key.pressed = edge
		root.push_input(key, true)
	var awards := 0
	for count: int in mc.counts.values():
		awards += count
	if (p.engine.musicu != mc or not row.judged or int(row.judgment) != M.Judgment.GREAT
			or mc.notes[1].judged or awards != 1 or mc.last_judgment != M.Judgment.GREAT
			or int(mc.counts.get(M.Judgment.GREAT, 0)) != 1 or mc.score - score != 35):
		return {"stage": "same_row_award_unverified"}
	var armed := int(row.get("hit_visual_tick", -1)) == hit_tick and mc._visual_tick == hit_tick
	if p.framebuffer.perf_submit_sequence <= seq:
		return {"stage": "draw_unsubmitted"}
	# The native chart clock can advance at dispatch. Realign x from the
	# newly sampled cursor; any horizontal scroll can't be called bounce.
	var after_base := _glyph_pos(sheet.position, tile.x, int(row.pcm_pos), mc.current_pcm_pos)
	var moved := _positions(p.framebuffer.surface.image, glyph, points, after_base, clip)
	var motion := "unresolved"
	if moved == Vector2i(MOTION_FIRST_DRAW, -1) and armed:
		motion = "bounced"
	elif moved == Vector2i(MOTION_SETTLED, -1):
		motion = "stationary_first_draw"
	var score_after := mc.score
	var tier := int(row.judgment)
	var submit_delta := p.framebuffer.perf_submit_sequence - seq
	var window := {"samples": [], "end": "not_armed"}
	if armed:
		window = await _paint_window(p, mc, row, hit_tick, seq, moved, glyph, points, clip, sheet.position, tile.x)
	window["schema"] = 1
	window["profile"] = PAINT_PROFILE
	return {"trigger": "key", "tier": tier,
		"score_before": score, "score_after": score_after, "bounce_armed": armed,
		"motion": motion, "first_draw_dy": moved.x if moved.y == -1 else -1,
		"submit_delta": submit_delta, "paint_evidence": window}


func _paint_window(p: KogadoHyMainPlayer, mc: HyMusicuController, row: Dictionary,
		hit_tick: int, pre_submit: int, initial: Vector2i, glyph: Image,
		points: Array[Vector2i], clip: Rect2i, origin: Vector2i, lane: int) -> Dictionary:
	# Read only fresh CPU submissions. An unmatched glyph is unknown,
	# not evidence that the renderer omitted the note.
	var samples: Array[Dictionary] = []
	var seen := {}
	var submit := p.framebuffer.perf_submit_sequence
	var sample := mc.current_pcm_pos
	var tick := 0
	var match_y := initial
	var deadline := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < deadline:
		if match_y.x >= 0 and match_y.y == -1:
			if tick == 0 and not seen.has(0) and submit != pre_submit + 1:
				return {"samples": samples, "end": "ambiguous_same_tick"}
			if seen.has(tick) and seen[tick] != match_y.x:
				return {"samples": samples, "end": "ambiguous_same_tick"}
			if not seen.has(tick):
				samples.append({"tick": tick, "submit": submit - pre_submit, "dy": match_y.x})
				seen[tick] = match_y.x
			if tick >= 4 and match_y.x == 0:
				return {"samples": samples, "end": "return_observed"}
		await process_frame
		if (p.app_state != S.MUSICU or p.engine.musicu != mc or not mc.is_playing
				or mc.is_finished or not p._performance.can_judge() or not row.judged
				or mc.notes[1].judged or mc.score != 35):
			return {"samples": samples, "end": "session_changed"}
		var fresh := p.framebuffer.perf_submit_sequence
		var now_sample := mc.current_pcm_pos
		var step := mc._visual_tick - hit_tick
		if fresh < submit or now_sample < sample or step < tick:
			return {"samples": samples, "end": "clock_or_submit_rewound"}
		if step > LAST_OBSERVABLE_TICK:
			return {"samples": samples, "end": "window_elapsed"}
		if fresh == submit:
			match_y = Vector2i(-1, -1)
			continue
		submit = fresh
		sample = now_sample
		tick = step
		var base := _glyph_pos(origin, lane, int(row.pcm_pos), sample)
		match_y = _positions(p.framebuffer.surface.image, glyph, points, base, clip)
	return {"samples": samples, "end": "deadline"}


func _glyph_pos(origin: Vector2i, lane: int, note: int, clock: int) -> Vector2i:
	var x := int(note / R.PCM_PER_PIXEL) - int(clock / R.PCM_PER_PIXEL) + R.NOTE_ORIGIN_X
	var pattern := HyOriginalLayout.MUSIC_NOTE_PATTERN[lane]
	var y := int(HyOriginalLayout.MUSIC_NOTE_Y[lane])
	if pattern < 5:
		y += R.NOTE_SIZE.y - R.LETTER_SIZE.y
	return origin + Vector2i(x, y)


func _positions(frame: Image, glyph: Image, points: Array[Vector2i],
		base: Vector2i, clip: Rect2i) -> Vector2i:
	# Resolve a unique offset, never a nearest guess. Both endpoints
	# must be in the staff clip with strong ink and no duplicate match.
	var hits := Vector2i(-1, -1)
	for dy in range(0, MOTION_FIRST_DRAW + 1):
		var pos := base + Vector2i(0, dy)
		if not clip.encloses(Rect2i(pos, glyph.get_size())):
			continue
		var matched := 0
		for q in points:
			var expected := glyph.get_pixelv(q)
			var actual := frame.get_pixelv(pos + q)
			if maxf(absf(expected.r - actual.r),
					maxf(absf(expected.g - actual.g), absf(expected.b - actual.b))) <= 1.0 / 255.0:
				matched += 1
		if matched * 100 < points.size() * 95:
			continue
		if hits.x < 0:
			hits.x = dy
		else:
			hits.y = dy
			break
	return hits
