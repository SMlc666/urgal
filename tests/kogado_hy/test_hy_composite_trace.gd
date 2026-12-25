extends SceneTree
## Generated canvas and controller only. The existing authored driver owns
## real title/Free Play navigation and actual note glyph qualification.
const Trace := preload("res://tools/runtime_compare/drivers/hy_rhythm_render_trace.gd")
const M := preload("res://engines/kogado_hy/musicu_controller.gd")
const SHEET := Rect2i(64, 300, 486, 180)
const NOTE := 44100
const NEXT := NOTE + 18899
const LANE := 6
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_case("miss")
	_case("hit")
	_case("flat")
	_case("reverse")
	_case("overshoot")
	print("Hy CPU composite trace generated controls: ", "PASS" if _failures == 0 else "FAIL")
	quit(0 if _failures == 0 else 1)


func _case(kind: String) -> void:
	var fb := UrgalFramebuffer.new()
	root.add_child(fb)
	fb.configure(640, 480)
	var mc := M.new()
	mc.notes.assign([{"pcm_pos": NOTE, "key": "l", "keysound": "", "judged": false, "judgment": -1},
		{"pcm_pos": NEXT, "key": "a", "keysound": "", "judged": false, "judgment": -1}])
	mc.duration_pcm = NEXT * 2
	mc.start_session()
	var glyph := Image.create_empty(Trace.R.LETTER_SIZE.x, Trace.R.LETTER_SIZE.y, false, Image.FORMAT_RGBA8)
	glyph.fill(Color.GREEN)
	glyph.fill_rect(Rect2i(4, 3, 8, 3), Color8(103, 31, 147))
	glyph.fill_rect(Rect2i(11, 15, 7, 2), Color8(255, 20, 147))
	var trace := Trace.new()
	_need(trace.attach(fb, mc, SHEET, glyph, LANE, NOTE, NEXT), kind + " attaches")
	mc.set_clock_pcm(NOTE)
	_draw(fb, glyph, mc.current_pcm_pos, 0)
	fb.present()
	var phase := {"credit": -1, "commit_us": -1}
	var target := mc.notes[0]
	var on_commit := func(pcm: int, key: String, tier: int, delta: int, t_us: int) -> void:
		phase.credit = Trace.hit_phase_credit(mc, target, pcm, key, tier, delta)
		phase.commit_us = t_us
		_need(Trace.hit_phase_credit(mc, target.duplicate(true), pcm, key, tier, delta) == -1,
			"Equal copy is not actual chart-row occurrence")
	if kind == "hit":
		mc.advance_visual(0.5 / 30.0)
		mc.note_committed.connect(on_commit)
	if kind != "miss":
		mc.handle_key_press("l")
	else:
		mc.set_clock_pcm(NOTE + M.WIN_BAD)
	if kind == "hit":
		mc.note_committed.disconnect(on_commit)
		_need(phase.credit == 16666 and phase.commit_us >= 0, "Actual commit fractional phase (half tick)")
		_need(not trace.retained_hit_frame(fb.perf_submit_sequence, phase.commit_us), "Pre-hit CPU frame cannot certify a hit")
	var offsets := {
		"hit": [16, 12, 8, 4, 0], "reverse": [-16, -12, -8, -4, 0],
		"overshoot": [24, 16, 8, 4, 0],
	}.get(kind, [0, 0, 0, 0, 0]) as Array
	for dy: int in offsets:
		if kind == "hit":
			_need(mc.note_visual_y(target) == dy, "Actual 30Hz controller state matches generated pose")
		_draw(fb, glyph, mc.current_pcm_pos, dy)
		fb.present()
		if kind == "hit":
			_need(trace.retained_hit_frame(fb.perf_submit_sequence, phase.commit_us), "Fresh actual CPU frame after commit")
			_need(not trace.retained_hit_frame(fb.perf_submit_sequence + 1, phase.commit_us), "Never credit an unsubmitted frame")
			mc.advance_visual(1.0 / 30.0)
	# A mutation after the last present must not rewrite any retained frame.
	_draw(fb, glyph, mc.current_pcm_pos, 13)
	var frames: Array[Dictionary] = trace.finish()
	if kind == "hit":
		_need(Trace.hit_phase_frame_matches(frames, 1, phase.commit_us), "Exact final retained hit pixels qualify")
		_need(not Trace.hit_phase_frame_matches(frames, 0, phase.commit_us), "Pre-hit frame cannot certify")
		_need(not Trace.hit_phase_frame_matches(frames, 2, phase.commit_us), "Later pose cannot certify first draw")
		var tampered: Array[Dictionary] = frames.duplicate(true)
		for item in tampered:
			if item.kind == "frame" and item.seq == 1:
				item.erase("note_dy")
		_need(not Trace.hit_phase_frame_matches(tampered, 1, phase.commit_us), "Unmatched pixels cannot inherit layout credit")
	fb.present()
	_need(trace.finish().is_empty(), kind + " disconnects")
	_need(frames.size() == (8 if kind == "miss" else 9), kind + " bounded record count")
	var observed: Array[int] = []
	var input_count := 0
	var commits := 0
	var prior := -1
	var judgment_seen := false
	for f: Dictionary in frames:
		_need(f.t_us >= prior, kind + " monotonic timestamp")
		prior = f.t_us
		_need(not f.has("crop"), kind + " does not export a pixel crop")
		if f.kind == "frame":
			_need(f.seq == observed.size(), kind + " submit sequence and no next-frame aliasing")
			observed.append(int(f.get("note_dy", -1)))
		elif f.name == "input_received":
			_need(not judgment_seen and observed.size() == 1, kind + " input after one baseline, before commit")
			input_count += 1
		elif f.name == "judgment":
			_need(observed.size() == 1 and not judgment_seen and f.score_delta == (0 if kind == "miss" else 35)
				and mc.notes[0].judgment == (M.Judgment.MISS if kind == "miss" else M.Judgment.GREAT), kind + " same row score commit")
			judgment_seen = true
			commits += 1
	_need(input_count == (0 if kind == "miss" else 1) and commits == 1, kind + " separates key from natural")
	_need(observed == [0] + offsets, kind + " retained actual submitted frames: " + str(observed))
	_need(not frames.is_empty() and frames[-1].name == "window_end", kind + " closes after frames")
	fb.free()


func _draw(fb: UrgalFramebuffer, glyph: Image, clock: int, dy: int) -> void:
	var frame := fb.surface.image
	frame.fill(Color.WHITE)
	frame.blit_rect(glyph, Rect2i(Vector2i.ZERO, glyph.get_size()),
		Trace.glyph_pos(SHEET.position, LANE, NOTE, clock) + Vector2i(0, dy))


func _need(ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL: ", detail)
