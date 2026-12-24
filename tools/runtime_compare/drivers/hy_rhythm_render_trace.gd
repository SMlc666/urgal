extends RefCounted
## SR01 port profile only: final CPU canvas at ImageTexture submission.
## Keep owned small ROIs until the window closes; no capture thread, GPU
## readback, image export or glyph matching on the render/input hot path.
const R := preload("res://engines/kogado_hy/hy_musicu_renderer.gd")
const PROFILE := "hy_sr01_first_l"
const ACTION := "first_l"
const FIRST_BOUNCE_PX := 16
const MIN_CAPTURE_DY := -24
const MAX_CAPTURE_DY := 24
const PRE_UNITS := 9200
const MAX_FRAMES := 80

var _fb: UrgalFramebuffer
var _mc: HyMusicuController
var _glyph: Image
var _points: Array[Vector2i]
var _clip: Rect2i
var _origin: Vector2i
var _lane: int
var _note: int
var _key := "l"
var _next: int
var _samples: Array[Dictionary] = []
var _frame_count := 0
var _first_seq := -1
var _overflow := false
var _closed := false


func attach(fb: UrgalFramebuffer, mc: HyMusicuController, sheet: Rect2i,
		glyph: Image, lane: int, note: int, next: int, key := "l") -> bool:
	if not sheet.has_area() or glyph == null or glyph.get_size() != R.LETTER_SIZE or next <= note:
		return false
	var points := glyph_points(glyph)
	if points.size() < 20:
		return false
	_fb = fb
	_mc = mc
	_glyph = glyph
	_points = points
	_clip = sheet.intersection(Rect2i(sheet.position + Vector2i(9, 0), Vector2i(477, 180)))
	_origin = sheet.position
	_lane = lane
	_note = note
	_next = next
	_key = key
	_fb.canvas_submitted.connect(_on_submit)
	_mc.key_received.connect(_on_key)
	_mc.note_committed.connect(_on_commit)
	return true


func _on_submit(seq: int, t_us: int, image: Image) -> void:
	# Before row 2's authored cursor (not a claim about its eligibility).
	# Risk of same/gapped frames is reported, never interpolated.
	var cursor := _mc.current_pcm_pos
	if cursor < _note - PRE_UNITS or cursor >= _next:
		return
	if _first_seq == -1:
		_first_seq = seq
	seq -= _first_seq
	if _frame_count >= MAX_FRAMES:
		if not _overflow:
			_samples.append({"kind": "gap", "t_us": t_us})
			_overflow = true
		return
	_frame_count += 1
	var out := {"kind": "frame", "seq": seq, "t_us": t_us}
	var pos := glyph_pos(_origin, _lane, _note, cursor)
	var bounds := Rect2i(pos + Vector2i(0, MIN_CAPTURE_DY),
		_glyph.get_size() + Vector2i(0, MAX_CAPTURE_DY - MIN_CAPTURE_DY))
	if _clip.encloses(bounds) and Rect2i(Vector2i.ZERO, image.get_size()).encloses(bounds):
		out["crop"] = image.get_region(bounds)
	_samples.append(out)


func _on_key(key: String, t_us: int) -> void:
	if key.to_lower() == _key and _mc.current_pcm_pos >= _note - PRE_UNITS and _mc.current_pcm_pos < _next:
		_anchor("input_received", t_us)


func _on_commit(pcm_pos: int, key: String, _tier: int, score_delta: int, t_us: int) -> void:
	if pcm_pos == _note and key == _key:
		_anchor("judgment", t_us, {"score_delta": score_delta})


func _anchor(name: String, t_us: int, values: Dictionary = {}) -> void:
	var out := {"kind": "anchor", "name": name, "action_id": ACTION, "t_us": t_us}
	out.merge(values)
	_samples.append(out)


func has_frames() -> bool:
	return _frame_count > 0


func collecting() -> bool:
	return not _closed and _mc != null and _mc.is_playing and not _mc.is_finished \
		and _mc.current_pcm_pos < _next


func finish() -> Array[Dictionary]:
	if _closed or _mc == null:
		return []
	_closed = true
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(_on_submit):
		_fb.canvas_submitted.disconnect(_on_submit)
	if _mc.key_received.is_connected(_on_key):
		_mc.key_received.disconnect(_on_key)
	if _mc.note_committed.is_connected(_on_commit):
		_mc.note_committed.disconnect(_on_commit)
	_anchor("window_end", Time.get_ticks_usec())
	for record in _samples:
		var crop: Image = record.get("crop")
		if crop == null:
			continue
		var hits := displacements(crop, _glyph, _points, Vector2i(0, -MIN_CAPTURE_DY),
			Rect2i(Vector2i.ZERO, crop.get_size()), MIN_CAPTURE_DY, MAX_CAPTURE_DY)
		record.erase("crop")
		if hits.size() == 1:
			record["note_dy"] = hits[0]
	return _samples


static func glyph_points(glyph: Image) -> Array[Vector2i]:
	var points: Array[Vector2i] = []
	var key_color := glyph.get_pixel(0, 0)
	for y in glyph.get_height():
		for x in glyph.get_width():
			var color := glyph.get_pixel(x, y)
			if color != key_color and color.a > 0.999:
				points.append(Vector2i(x, y))
	return points


static func glyph_pos(origin: Vector2i, lane: int, note: int, clock: int) -> Vector2i:
	var x := int(note / R.PCM_PER_PIXEL) - int(clock / R.PCM_PER_PIXEL) + R.NOTE_ORIGIN_X
	var pattern := HyOriginalLayout.MUSIC_NOTE_PATTERN[lane]
	var y := int(HyOriginalLayout.MUSIC_NOTE_Y[lane])
	if pattern < 5:
		y += R.NOTE_SIZE.y - R.LETTER_SIZE.y
	return origin + Vector2i(x, y)


static func displacements(frame: Image, glyph: Image, points: Array[Vector2i],
		base: Vector2i, clip: Rect2i, lo := 0, hi := FIRST_BOUNCE_PX) -> Array[int]:
	# Authored opaque non-colorkey atlas pixels, with fixed RGB tolerance.
	# Do not infer absence if the glyph is obscured, cropped, or ambiguous.
	var hits: Array[int] = []
	for dy in range(lo, hi + 1):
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
		hits.append(dy)
		if hits.size() == 2:
			break
	return hits
