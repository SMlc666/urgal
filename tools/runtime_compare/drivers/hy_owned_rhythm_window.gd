extends RefCounted
## One uninterrupted, opt-in owned ingress+CPU window after verified Play.
## No pipe parking, raw export, direct judgment, authored route or chart ID.
const Session := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const R := preload("res://engines/kogado_hy/hy_musicu_renderer.gd")
const Trace := preload("res://tools/runtime_compare/drivers/hy_rhythm_render_trace.gd")
const Mixer := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const M := preload("res://engines/kogado_hy/musicu_controller.gd")
const MAX_CHART_ROWS := 2048
const MAX_LEAD := 2 * M.AUDIO_UNITS_PER_SEC
const MIN_LEAD := M.WIN_GOOD
const MAX_GAP_US := 85_000
const MAX_TICKS := 18
const OUTPUTS := {
	"note_motion": ["bounced", "stationary"],
	"treble": ["animated", "unchanged_samples"],
	"upper_art": ["matched_samples", "different_samples"],
	"software_mix": ["nonquiet", "quiet_prefix"],
	"key_voice": ["started"],
}

var _session: Session
var _player: KogadoHyMainPlayer
var _chart: HyMusicuController
var _renderer: HyMusicuRenderer
var _fb: UrgalFramebuffer
var _owner: Array
var _row: Dictionary
var _key := ""
var _tile := Vector2i.ZERO
var _sheet := Rect2i()
var _clip := Rect2i()
var _glyph: Image
var _points: Array[Vector2i] = []
var _canvas: Image
var _canvas_seq := -1
var _canvas_us := -1
var _paint_cursor := -1
var _paint_seq := -1
var _last_paint_us := -1
var _in_down := false
var _contact := false
var _receipt_ok := true
var _keys := 0
var _commits := 0
var _hit_tick := -1
var _commit_us := -1
var _hit_seq := -1
var _last_pose_tick := -1
var _poses: Array[int] = []
var _clef_points: Array[Vector2i] = []
var _clef_pre := PackedInt32Array()
var _clef_changed := false
var _clef_returned := false


func capture(session: Session) -> Dictionary:
	if _session != null or session._settled_state().get("scene") != "rhythm_ready":
		return _unknown("rhythm_unverified")
	_session = session
	_owner = session._rhythm_owner()
	_player = session._player
	_chart = _player.engine.musicu
	_renderer = _player.musicu_renderer
	_fb = _player.framebuffer
	if not _live():
		return _unknown("rhythm_unverified")
	var tree := _player.get_tree()
	var mix := await _mix_prefix(tree)
	if not _live():
		return _unknown("owner_changed")
	_row = _candidate(_chart)
	if _row.is_empty() or not _prepare_glyph():
		return _unknown("note_unavailable")
	_prepare_clef()
	_fb.canvas_submitted.connect(_cpu)
	_renderer.musicu_cpu_submitted.connect(_painted)
	_chart.key_received.connect(_key_received)
	_chart.note_committed.connect(_note_committed)
	var receipt := await _watch(tree)
	_chart.note_committed.disconnect(_note_committed)
	_chart.key_received.disconnect(_key_received)
	_renderer.musicu_cpu_submitted.disconnect(_painted)
	if is_instance_valid(_fb):
		_fb.canvas_submitted.disconnect(_cpu)
	_canvas = null
	if receipt.get("status") == "observed":
		receipt["software_mix"] = mix
	return receipt


# Independent output domains. A failed ingress or malformed packet admits
# nothing; an unverified domain has no matching/comparison observation.
static func admit_outputs(receipt: Variant) -> Dictionary:
	if typeof(receipt) != TYPE_DICTIONARY or receipt.size() != OUTPUTS.size() + 1 or receipt.get("status") != "observed":
		return {}
	var admitted := {}
	for field: String in OUTPUTS:
		var value: Variant = receipt.get(field)
		if typeof(value) != TYPE_STRING:
			return {}
		if value == "unverified":
			continue
		if value not in OUTPUTS[field]:
			return {}
		admitted[field] = value
	return admitted


func _live() -> bool:
	return not _owner.is_empty() and _session._rhythm_owner() == _owner 		and _player.engine.musicu == _chart and _player.musicu_renderer == _renderer


# First available upcoming manual note in a bounded live chart. The projected
# key, not the source row's key, is what the ordinary controller accepts.
static func _candidate(chart: HyMusicuController) -> Dictionary:
	if chart.full_auto or chart.notes.size() > MAX_CHART_ROWS:
		return {}
	for row in chart.notes:
		var ahead := int(row.pcm_pos) - chart.current_pcm_pos
		if ahead > MAX_LEAD:
			break
		if ahead < MIN_LEAD or row.judged or row.get("automatic", false) 				or HyOriginalLayout.get_qwerty_tile(row.key).x < 0:
			continue
		for other in chart.notes:
			if not is_same(other, row) and not other.judged 					and absi(int(other.pcm_pos) - int(row.pcm_pos)) < 2 * M.WIN_BAD:
				return {} # Do not guess at overlapping judgment/paint opportunities.
		return row
	return {}


func _prepare_glyph() -> bool:
	_key = _row.key
	_tile = HyOriginalLayout.get_qwerty_tile(_key)
	_sheet = _renderer.tree.rect("SheetP")
	_clip = _sheet.intersection(Rect2i(_sheet.position + Vector2i(9, 0), Vector2i(477, 180)))
	var alpha := _renderer.surface_renderer.load_surface("SR/SongAlphabet")
	if alpha == null or not alpha.is_valid() or not _clip.has_area() 			or alpha.image.get_size() != R.LETTER_SIZE * Vector2i(10, 3):
		return false
	_glyph = alpha.image.get_region(Rect2i(_tile * R.LETTER_SIZE, R.LETTER_SIZE))
	var points := Trace.glyph_points(_glyph)
	for i in mini(96, points.size()):
		_points.append(points[int(i * points.size() / mini(96, points.size()))])
	return _points.size() >= 20


func _cpu(seq: int, stamp: int, canvas: Image) -> void:
	_canvas_seq = seq
	_canvas_us = stamp
	_canvas = canvas


func _painted(fb: UrgalFramebuffer, chart: HyMusicuController, seq: int) -> void:
	if fb != _fb or chart != _chart or seq != _canvas_seq or seq != _fb.perf_submit_sequence 			or _canvas == null or _canvas.get_size() != _fb.logical_size or not _live():
		return
	if _hit_tick >= 0 and _last_paint_us >= 0 and _canvas_us - _last_paint_us > MAX_GAP_US:
		_receipt_ok = false
	_paint_seq = seq
	_paint_cursor = chart.current_pcm_pos
	_last_paint_us = _canvas_us
	if _hit_tick < 0:
		return
	var age := chart._visual_tick - _hit_tick
	if age == _last_pose_tick or age > MAX_TICKS:
		return
	if _hit_seq < 0:
		_hit_seq = seq
		_receipt_ok = _receipt_ok and _in_down and age == 0 and _canvas_us >= _commit_us
	_last_pose_tick = age
	if age <= 4:
		# Capture only distinct visual opportunities; -99 means the glyph
		# could not be uniquely registered at its horizontally scrolled X.
		while _poses.size() < age:
			_poses.append(-99)
		_poses.append(_dy())
	if not _clef_pre.is_empty():
		var clef := _ink(_clef_points)
		if clef != _clef_pre:
			_clef_changed = true
		elif _clef_changed and age >= 4:
			_clef_returned = true


func _dy() -> int:
	var base := Trace.glyph_pos(_sheet.position, _tile.x, int(_row.pcm_pos), _paint_cursor)
	var hits := Trace.displacements(_canvas, _glyph, _points, base,
		_clip.intersection(Rect2i(Vector2i.ZERO, _canvas.get_size())), -16, 16)
	return hits[0] if hits.size() == 1 else -99


func _key_received(key: String, _stamp: int) -> void:
	_keys += 1
	_receipt_ok = _receipt_ok and _in_down and key == _key and _keys == 1


func _note_committed(pcm: int, key: String, tier: int, points: int, stamp: int) -> void:
	_commits += 1
	_receipt_ok = _receipt_ok and _in_down and _commits == 1 and _keys == 1 		and pcm == _row.pcm_pos and key == _key and tier in [M.Judgment.GREAT, M.Judgment.GOOD] and points > 0
	if _receipt_ok:
		_hit_tick = _chart._visual_tick
		_commit_us = stamp


func _watch(tree: SceneTree) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 2800
	var audio := _player.audio_mgr
	while _live() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
		if not _live() or _row.judged or not _receipt_ok:
			return _unknown("owner_or_note_changed")
		var diff := _chart.current_pcm_pos - int(_row.pcm_pos)
		if diff >= M.WIN_GOOD:
			break
		if diff < -M.WIN_GREAT or _paint_seq != _fb.perf_submit_sequence or _paint_seq <= 0 				or _paint_cursor != _chart.current_pcm_pos or Time.get_ticks_usec() - _last_paint_us > MAX_GAP_US:
			continue
		if _dy() != 0:
			return _unknown("pre_hit_pixels_unverified")
		var art := _background()
		_clef_pre = _ink(_clef_points)
		var seq := _paint_seq
		var score := _chart.score
		var voice_cursor := audio._pool_cursor
		var expected_stream := audio.get_keysound_stream(_row.keysound)
		var event := InputEventKey.new()
		event.keycode = _key.to_upper().unicode_at(0) as Key
		event.physical_keycode = event.keycode
		event.unicode = _key.unicode_at(0)
		event.pressed = true
		_in_down = true
		_session._viewport.push_input(event, true)
		_in_down = false
		var up := event.duplicate() as InputEventKey
		up.pressed = false
		_session._viewport.push_input(up, true)
		if not _live() or not _receipt_ok or _keys != 1 or _commits != 1 or _hit_seq != seq + 1 				or not _row.judged or _chart.score <= score:
			return _unknown("key_or_paint_unverified")
		var slot := voice_cursor % audio.keysound_pool.size() if not audio.keysound_pool.is_empty() else -1
		var voice_started := expected_stream != null and slot >= 0 and audio._pool_cursor == voice_cursor + 1 			and audio.keysound_pool[slot].playing and audio.keysound_pool[slot].stream == expected_stream
		var end := Time.get_ticks_msec() + 780
		while _live() and _receipt_ok and _last_pose_tick < MAX_TICKS and Time.get_ticks_msec() < end:
			await tree.process_frame
		if not _live() or not _receipt_ok:
			return _unknown("post_hit_unverified")
		var treble := "animated" if _clef_changed and _clef_returned else "unverified"
		if not _clef_pre.is_empty() and not _clef_changed and _last_pose_tick >= MAX_TICKS:
			treble = "unchanged_samples"
		return {"status": "observed", "note_motion": _motion(), "treble": treble, "upper_art": art,
			"key_voice": "started" if voice_started else "unverified"}
	return _unknown("note_window_unobserved")


func _motion() -> String:
	if _poses.size() != 5 or _poses.has(-99):
		return "unverified"
	if _poses == [0, 0, 0, 0, 0]:
		return "stationary"
	if _poses[0] <= 0 or _poses[4] != 0:
		return "unverified"
	for i in range(1, 5):
		if _poses[i] < 0 or _poses[i] >= _poses[i - 1]:
			return "unverified"
	return "bounced"


func _uncovered(point: Vector2i, allow: Array, include_hidden := false) -> bool:
	for id: String in _renderer.tree.order:
		if id not in allow and (include_hidden or _renderer.tree.visible(id)) and _renderer.tree.rect(id).has_point(point):
			return false
	return true


func _prepare_clef() -> void:
	var art := _renderer.surface_renderer.load_surface("SR/SongGclef")
	if art == null or not art.is_valid() or not _renderer.tree.visible("GClef"):
		return
	var bounds := _renderer.tree.rect("GClef").intersection(Rect2i(Vector2i.ZERO, _fb.logical_size))
	# Sample only portions of the authored clef backing no scrolling note
	# or other visible authored panel can reach.
	for y in range(bounds.position.y, bounds.end.y, 3):
		for x in range(bounds.position.x, bounds.end.x, 3):
			var point := Vector2i(x, y)
			if not _clip.has_point(point) and _uncovered(point, ["MusicPanel", "BGPanel", "SheetP", "GClef"], true):
				_clef_points.append(point)
				if _clef_points.size() >= 512:
					return


func _ink(points: Array[Vector2i]) -> PackedInt32Array:
	var ink := PackedInt32Array()
	for point in points:
		ink.append(_canvas.get_pixelv(point).to_rgba32())
	return ink


func _background() -> String:
	var source := _renderer.song_bg_surface
	if source == null or not source.is_valid() or not _renderer.tree.visible("BGPanel"):
		return "unverified"
	var panel := _renderer.tree.rect("BGPanel")
	var size := panel.size.min(source.image.get_size())
	if size.x < 7 or size.y < 7 or _renderer.tree.event_name("BGPanel", "OnDraw") != "BGPanelDraw":
		return "unverified"
	var distinct := 0
	var matched := 0
	for y in range(1, 7):
		for x in range(1, 7):
			var offset := Vector2i(int(size.x * x / 7), int(size.y * y / 7))
			var point := panel.position + offset
			if not Rect2i(Vector2i.ZERO, _canvas.get_size()).has_point(point) 					or not _uncovered(point, ["MusicPanel", "BGPanel"]):
				continue
			var pixel := source.image.get_pixelv(offset)
			if pixel.a < 0.999 or pixel == Color.BLACK:
				continue
			distinct += 1
			if pixel.to_rgba32() == _canvas.get_pixelv(point).to_rgba32():
				matched += 1
	if distinct < 4:
		return "unverified"
	return "matched_samples" if matched == distinct else "different_samples"


func _mix_prefix(tree: SceneTree) -> String:
	var window := Mixer.new()
	var receipt := {}
	if window.attach(_player.audio_mgr.bgm_player.bus, 0.25) and window.mark_receiver():
		receipt = await window.read(tree, 3072)
	window.close()
	if receipt.get("status") != "observed" or not _live():
		return "unverified"
	var peak: Vector2 = receipt.peak
	# Mixer energy only, never attribution to a particular source or cue.
	return "nonquiet" if maxf(peak.x, peak.y) > 0.0001 else "quiet_prefix"


static func _unknown(reason: String) -> Dictionary:
	return {"status": "not_run", "reason": reason}
