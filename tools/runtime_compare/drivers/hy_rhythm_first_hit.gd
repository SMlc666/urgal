extends "res://tools/runtime_compare/drivers/hy_rhythm_natural.gd"
## Authored SR01, software audio clock, viewport key input, CPU framebuffer.
## Test-only. The original observer and its output schema are not changed.
const R := preload("res://engines/kogado_hy/hy_musicu_renderer.gd")
const MOTION_SETTLED := 0
const MOTION_FIRST_DRAW := 16
var _hit_phase := -1
var _hit_phase_seq := -1
var _hit_phase_judgment_us := -1

func _emit_trace(records: Array[Dictionary]) -> void:
	if _hit_phase >= 0 and not RenderTrace.hit_phase_frame_matches(records, _hit_phase_seq, _hit_phase_judgment_us):
		_hit_phase = -1
	super._emit_trace(records)

func _end(stage: String, receipt: Dictionary = {}) -> void:
	if _host != null:
		_host.stop_game()
	if not receipt.is_empty() and _paired_open and OS.get_environment("URGAL_HY_PAIR_FIRST_L_GREAT") == "1":
		print("HY_PAIR_FIRST_L_RECEIPT=viewport_edge")
		if _hit_phase >= 0:
			print("HY_PAIR_CHILD=hit_phase:godot:%d:0" % _hit_phase)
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
			if not _arm_trace(p, mc, profile):
				return {"stage": "render_trace_unavailable"}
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
		if not _paired_dir.is_empty() and not _paired_open and _render_trace != null and _render_trace.has_frames():
			_paired_open = true
			print("HY_PAIR_WINDOW=open")
		# Wait for the live clock to enter the best bucket, with time on
		# both sides; never write the clock or press twice on a late draw.
		var diff := sample - int(row.pcm_pos)
		if diff >= M.WIN_GREAT:
			return {"stage": "great_window_unobserved"}
		if not advanced or not pcm_ready or diff < -M.WIN_GREAT + 100 or diff > 1000 \
				or (not _paired_dir.is_empty() and not _paired_open):
			continue
		return _keyed_frame(p, mc, row, sample)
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
	var points := RenderTrace.glyph_points(glyph)
	if points.size() < 20:
		return {"stage": "glyph_mask"}
	var base := RenderTrace.glyph_pos(sheet.position, tile.x, int(row.pcm_pos), sample)
	var clip := sheet.intersection(Rect2i(sheet.position + Vector2i(9, 0), Vector2i(477, 180)))
	var before := RenderTrace.displacements(p.framebuffer.surface.image, glyph, points, base, clip)
	if before != [MOTION_SETTLED]:
		return {"stage": "glyph_before_unresolved"}
	var seq := p.framebuffer.perf_submit_sequence
	var hit_tick := mc._visual_tick
	var score := mc.score
	var phase := {"commits": 0, "credit": -1, "submit": -1}
	var diagnose := (_paired_open and _render_trace != null
		and OS.get_environment("URGAL_HY_PAIR_FIRST_L_OBSERVATION") == "1")
	var on_commit := func(pcm: int, key: String, tier: int, delta: int, t_us: int) -> void:
		phase.commits += 1
		phase.credit = RenderTrace.hit_phase_credit(mc, row, pcm, key, tier, delta)
		phase.judgment_us = t_us
	var on_layout := func(fb: UrgalFramebuffer, chart: HyMusicuController, submitted: int, layout: Dictionary) -> void:
		if (phase.commits == 1 and phase.credit >= 0 and fb == p.framebuffer and chart == mc
				and submitted == seq + 1 and layout.get("source_chart") == mc
				and _render_trace.retained_hit_frame(submitted, phase.judgment_us)):
			var scope := RenderTrace.note_crop_scope(layout, row, fb.surface.image.get_size())
			if scope.has("bounds"):
				phase.submit = submitted
				phase.bounds = scope.bounds
	if diagnose:
		mc.note_committed.connect(on_commit)
		render.musicu_note_layout_submitted.connect(on_layout)
	for edge: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_L
		key.physical_keycode = KEY_L
		key.unicode = 108
		key.pressed = edge
		root.push_input(key, true)
	if diagnose:
		mc.note_committed.disconnect(on_commit)
		render.musicu_note_layout_submitted.disconnect(on_layout)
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
	var after_base := RenderTrace.glyph_pos(sheet.position, tile.x, int(row.pcm_pos), mc.current_pcm_pos)
	var moved := RenderTrace.displacements(p.framebuffer.surface.image, glyph, points, after_base, clip)
	var motion := "unresolved"
	if moved == [MOTION_FIRST_DRAW] and armed:
		motion = "bounced"
		var retained_bounds := Rect2i(after_base + Vector2i(0, RenderTrace.MIN_CAPTURE_DY),
			glyph.get_size() + Vector2i(0, RenderTrace.MAX_CAPTURE_DY - RenderTrace.MIN_CAPTURE_DY))
		if (diagnose and phase.commits == 1 and phase.credit >= 0
				and phase.submit == p.framebuffer.perf_submit_sequence and phase.get("bounds") == retained_bounds):
			_hit_phase = phase.credit
			_hit_phase_seq = phase.submit - _render_trace._first_seq
			_hit_phase_judgment_us = phase.judgment_us
	elif moved == [MOTION_SETTLED]:
		motion = "stationary_first_draw"
	return {"trigger": "key", "tier": int(row.judgment),
		"score_before": score, "score_after": mc.score, "bounce_armed": armed,
		"motion": motion, "first_draw_dy": moved[0] if moved.size() == 1 else -1,
		"submit_delta": p.framebuffer.perf_submit_sequence - seq}
