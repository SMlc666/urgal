extends RefCounted
## One uninterrupted, opt-in owned ingress+CPU window after verified Play.
## No pipe parking, raw export, direct judgment, authored route or chart ID.
const Session := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const R := preload("res://engines/kogado_hy/hy_musicu_renderer.gd")
const Trace := preload("res://tools/runtime_compare/drivers/hy_rhythm_render_trace.gd")
const Mixer := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const M := preload("res://engines/kogado_hy/musicu_controller.gd")
const MAX_CHART_ROWS := 2048
const PROGRESS_LIMIT := 14 * M.AUDIO_UNITS_PER_SEC
const WALL_MS := 18_000
const STALL_MS := 1_300
const MAX_PROBES := 12
const MAX_PROBE_FRAMES := 24
const NEIGHBOR_LIMIT := 512
const BIND_LEAD := M.WIN_BAD - 256
const MAX_GAP_US := 85_000
const MAX_TICKS := 18
const POST_MS := 780
const CLEF_FIRST_STEP := 4
const REFUSALS := [
	"rhythm_unverified", "invalid_window", "owner_changed", "glyph_source_unavailable", "no_manual_note",
	"chart_budget", "note_overlap", "progress_budget", "clock_regressed", "clock_stalled",
	"candidate_stale", "input_unverified", "projection_budget", "note_projection_unobserved",
	"candidate_window_elapsed", "wall_budget", "key_or_paint_unverified",
	"post_hit_owner_changed", "post_hit_paint_gap", "post_hit_competing_input",
	"post_hit_competing_commit", "post_hit_miss_interference", "post_hit_clock_unobserved",
]
const OUTPUTS := {
	"note_motion": ["bounced", "stationary"],
	"treble": ["animated", "animated_prefix", "unchanged_samples"],
	"upper_art": ["matched_samples", "different_samples"],
	"software_mix": ["nonquiet", "quiet_prefix"],
	"key_voice": ["started"],
}

# In-process lifecycle tap: no key, note, position or timestamp leaves it.
signal candidate_bound

var _session: Session
var _player: KogadoHyMainPlayer
var _chart: HyMusicuController
var _renderer: HyMusicuRenderer
var _fb: UrgalFramebuffer
var _owner: Array
var _row: Dictionary
var _index := -1
var _identity: Array = []
var _bound_seq := -1
var _tree_id := 0
var _art: UrgalSurface
var _deadline_ms := 0
var _end_cursor := 0
var _clock_cursor := -1
var _clock_progress_ms := -1
var _clock_refusal := ""
var _hit_cursor := -1
var _post_end_ms := -1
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
var _receipt_ok := true
var _hit_authenticated := false
var _post_refusal := ""
var _keys := 0
var _commits := 0
var _hit_tick := -1
var _commit_us := -1
var _hit_seq := -1
var _last_pose_tick := -1
var _poses: Array[int] = []
var _clef_points: Array[Vector2i] = []
var _clef_bounds := Rect2i()
var _clef_painted_phase := -1
var _clef_pre := PackedInt32Array()
var _clef_neutral_layer := PackedInt32Array()
var _clef_onset_phase := -1
var _clef_prefix: Array[Array] = []
var _clef_changed := false
var _clef_returned := false
var _clef_interrupted := false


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
	_deadline_ms = Time.get_ticks_msec() + WALL_MS
	_end_cursor = _chart.current_pcm_pos + PROGRESS_LIMIT
	var mix := await _mix_prefix(tree)
	if not _live():
		return _unknown("owner_changed")
	_sheet = _renderer.tree.rect("SheetP")
	_clip = _sheet.intersection(Rect2i(_sheet.position + Vector2i(9, 0), Vector2i(477, 180)))
	_art = _renderer.surface_renderer.load_surface("SR/SongAlphabet")
	_tree_id = _renderer.tree.get_instance_id()
	if _art == null or not _art.is_valid() or not _clip.has_area() \
			or _art.image.get_size() != R.LETTER_SIZE * Vector2i(10, 3):
		return _unknown("glyph_source_unavailable")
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
	var admitted := project_window(receipt)
	if admitted.get("status") != "observed":
		return {}
	admitted.erase("status")
	for field: String in OUTPUTS:
		if admitted[field] == "unverified":
			admitted.erase(field)
	return admitted


# Closed projection for the trusted owned wire. Unknown is retained as a
# typed field for the receipt, never promoted into an observation.
static func project_window(receipt: Variant) -> Dictionary:
	var reason := admit_refusal(receipt)
	if not reason.is_empty():
		return {"status": "not_run", "reason": reason}
	if typeof(receipt) != TYPE_DICTIONARY or receipt.size() != OUTPUTS.size() + 1 or receipt.get("status") != "observed":
		return {}
	var projected := {"status": "observed"}
	for field: String in OUTPUTS:
		var value: Variant = receipt.get(field)
		if typeof(value) != TYPE_STRING or (value != "unverified" and value not in OUTPUTS[field]):
			return {}
		projected[field] = value
	return projected


static func admit_refusal(receipt: Variant) -> String:
	if typeof(receipt) != TYPE_DICTIONARY or receipt.size() != 2 or receipt.get("status") != "not_run":
		return ""
	var reason: Variant = receipt.get("reason")
	return reason if typeof(reason) == TYPE_STRING and reason in REFUSALS else ""


func _live() -> bool:
	return not _owner.is_empty() and _session._rhythm_owner() == _owner \
		and _player.engine.musicu == _chart and _player.musicu_renderer == _renderer


# Use the transport's live projected chart, not a preselected stock chart.
# Ties or optically overlapping neighbors are skipped before sealing a note.
static func _next_note(chart: HyMusicuController, first: int, cursor: int, end: int) -> Dictionary:
	if chart.full_auto:
		return {"reason": "no_manual_note"}
	if chart.notes.size() > MAX_CHART_ROWS:
		return {"reason": "chart_budget"}
	var saw_overlap := false
	var examined := 0
	for i in range(first, chart.notes.size()):
		var note := chart.notes[i]
		var pcm: int = note.pcm_pos
		if pcm <= cursor or note.judged or note.get("automatic", false):
			continue
		if HyOriginalLayout.get_qwerty_tile(note.key).x < 0:
			continue
		if pcm > end - M.WIN_GREAT:
			return {"reason": "progress_budget"}
		var conflict := false
		for step in [-1, 1]:
			var neighbor: int = i + step
			while neighbor >= 0 and neighbor < chart.notes.size():
				var other := chart.notes[neighbor]
				if absi(int(other.pcm_pos) - pcm) >= 2 * M.WIN_BAD:
					break
				examined += 1
				if examined > NEIGHBOR_LIMIT:
					return {"reason": "chart_budget"}
				if _overlaps(note, other):
					conflict = true
					break
				neighbor += step
			if conflict:
				break
		if not conflict:
			return {"index": i, "row": note}
		saw_overlap = true
	return {"reason": "note_overlap" if saw_overlap else "no_manual_note"}


static func _overlaps(note: Dictionary, other: Dictionary) -> bool:
	if note.key == other.key and not other.judged and not other.get("automatic", false):
		return true # A different eligible row could take the same key in the judgment aperture.
	var lane := HyOriginalLayout.get_qwerty_tile(note.key).x
	var neighbor := HyOriginalLayout.get_qwerty_tile(other.key).x
	if neighbor < 0:
		return false
	var dx := int(int(other.pcm_pos) / R.PCM_PER_PIXEL) - int(int(note.pcm_pos) / R.PCM_PER_PIXEL)
	var first := Trace.glyph_pos(Vector2i.ZERO, lane, 0, 0)
	var second := Trace.glyph_pos(Vector2i.ZERO, neighbor, 0, 0) + Vector2i(dx, 0)
	var extent := R.LETTER_SIZE + Vector2i(0, 16) # Include a neighbor's possible bounce.
	return Rect2i(first, extent).intersects(Rect2i(second, extent))


func _prepare_glyph() -> bool:
	_key = _row.key
	_tile = HyOriginalLayout.get_qwerty_tile(_key)
	_identity = [_index, _row.pcm_pos, _key, _tile]
	_glyph = _art.image.get_region(Rect2i(_tile * R.LETTER_SIZE, R.LETTER_SIZE))
	_points.clear()
	var points := Trace.glyph_points(_glyph)
	for i in mini(96, points.size()):
		_points.append(points[int(i * points.size() / mini(96, points.size()))])
	return _points.size() >= 20


func _same_projection() -> bool:
	return _index >= 0 and _index < _chart.notes.size() and not _row.judged \
		and not _row.get("automatic", false) and is_same(_chart.notes[_index], _row) \
		and _identity == [_index, _row.pcm_pos, _row.key, HyOriginalLayout.get_qwerty_tile(_row.key)] \
		and _renderer.tree.get_instance_id() == _tree_id and _renderer.tree.rect("SheetP") == _sheet


func _fresh_paint() -> bool:
	return _paint_seq > 0 and _paint_seq == _fb.perf_submit_sequence \
		and _paint_cursor == _chart.current_pcm_pos and Time.get_ticks_usec() - _last_paint_us <= MAX_GAP_US


func _cpu(seq: int, stamp: int, canvas: Image) -> void:
	_canvas_seq = seq
	_canvas_us = stamp
	_canvas = canvas


func _painted(fb: UrgalFramebuffer, chart: HyMusicuController, seq: int) -> void:
	if fb != _fb or chart != _chart or seq != _canvas_seq or seq != _fb.perf_submit_sequence \
		or _canvas == null or _canvas.get_size() != _fb.logical_size or not _live():
		return
	if _hit_tick >= 0:
		var observed_ms := int(_canvas_us / 1000)
		if observed_ms >= _post_end_ms or not _sample_clock(observed_ms, chart.current_pcm_pos):
			return
		if _last_paint_us >= 0 and _canvas_us - _last_paint_us > MAX_GAP_US:
			if _hit_authenticated:
				_refuse_post("post_hit_paint_gap")
			else:
				_receipt_ok = false
			return
		if not _post_refusal.is_empty():
			return
	_paint_seq = seq
	_paint_cursor = chart.current_pcm_pos
	_last_paint_us = _canvas_us
	_clef_painted_phase = chart.clef_phase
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
	if not _clef_pre.is_empty() and not _clef_interrupted:
		var clef := _ink(_clef_points)
		if not _clef_neutral_layer.is_empty() and age >= 0 and age <= CLEF_FIRST_STEP \
				and _clef_prefix.size() <= CLEF_FIRST_STEP:
			var layer := _clef_layer(chart.clef_phase) if age in [0, CLEF_FIRST_STEP] else PackedInt32Array()
			_clef_prefix.append([age, chart.clef_phase, clef, layer])
		if clef != _clef_pre:
			_clef_changed = true
		elif _clef_changed and age >= 4:
			_clef_returned = true


func _dy() -> int:
	var base := Trace.glyph_pos(_sheet.position, _tile.x, int(_row.pcm_pos), _paint_cursor)
	var hits := Trace.displacements(_canvas, _glyph, _points, base,
		_clip.intersection(Rect2i(Vector2i.ZERO, _canvas.get_size())), -16, 16)
	return hits[0] if hits.size() == 1 else -99


func _refuse_post(reason: String) -> void:
	if _post_refusal.is_empty():
		_post_refusal = reason


func _key_received(key: String, _stamp: int) -> void:
	_keys += 1
	if _hit_authenticated:
		_refuse_post("post_hit_competing_input")
	else:
		_receipt_ok = _receipt_ok and _in_down and key == _key and _keys == 1


static func _post_commit_issue(tier: int, points: int, pcm: int, target: int, start: int,
		note_sealed: bool) -> String:
	if tier != M.Judgment.MISS or points != 0:
		return "post_hit_competing_commit"
	if pcm <= target or start - pcm < M.WIN_BAD or not note_sealed:
		return "post_hit_miss_interference"
	return ""


func _note_committed(pcm: int, key: String, tier: int, points: int, stamp: int) -> void:
	if _hit_authenticated:
		# A natural later MISS is independent of note pixels already
		# submitted, but does change the shared clef. No other commit is
		# covered, and this branch cannot certify any part of the hit.
		var issue := _post_commit_issue(tier, points, pcm, int(_row.pcm_pos),
			_chart._judgment_start, _motion() != "unverified")
		if issue.is_empty():
			_clef_interrupted = true
		else:
			_refuse_post(issue)
		return
	# Expired earlier rows may be naturally missed while seeking a visible
	# candidate. After binding, no competing commit can certify our action.
	if _bound_seq < 0 and not _in_down and tier == M.Judgment.MISS:
		return
	_commits += 1
	_receipt_ok = _receipt_ok and _in_down and _commits == 1 and _keys == 1 \
		and pcm == _row.pcm_pos and key == _key and tier in [M.Judgment.GREAT, M.Judgment.GOOD] and points > 0
	if _receipt_ok:
		_hit_tick = _chart._visual_tick
		_clef_onset_phase = 2 * tier
		_commit_us = stamp
		_hit_cursor = _chart.current_pcm_pos
		var committed_ms := int(stamp / 1000)
		_post_end_ms = mini(_deadline_ms, committed_ms + POST_MS)
		_sample_clock(committed_ms, _hit_cursor)


func _watch(tree: SceneTree) -> Dictionary:
	_clock_cursor = _chart.current_pcm_pos
	_clock_progress_ms = Time.get_ticks_msec()
	var first := 0
	var probes := 0
	var frames := 0
	var probe_seq := -1
	var unpainted := false
	while Time.get_ticks_msec() < _deadline_ms:
		await tree.process_frame
		if not _live():
			return _unknown("candidate_stale" if _bound_seq >= 0 else "owner_changed")
		var cursor := _chart.current_pcm_pos
		if not _sample_clock(Time.get_ticks_msec(), cursor):
			return _unknown(_clock_refusal)
		if not _receipt_ok:
			return _unknown("candidate_stale" if _bound_seq >= 0 else "input_unverified")
		if _index < 0:
			if probes >= MAX_PROBES:
				return _unknown("projection_budget")
			var option := _next_note(_chart, first, cursor, _end_cursor)
			if option.has("reason"):
				if unpainted and option.reason in ["no_manual_note", "note_overlap"]:
					return _unknown("note_projection_unobserved")
				return _unknown(option.reason)
			_index = option.index
			_row = option.row
			first = _index + 1
			probes += 1
			frames = 0
			if not _prepare_glyph():
				unpainted = true
				_index = -1
				continue
		if not _same_projection():
			if _bound_seq >= 0:
				return _unknown("candidate_stale")
			_index = -1
			unpainted = true
			continue
		var diff := cursor - int(_row.pcm_pos)
		if diff >= M.WIN_GOOD:
			if _bound_seq >= 0:
				return _unknown("candidate_window_elapsed")
			_index = -1
			unpainted = true
			continue
		if diff < -BIND_LEAD or not _fresh_paint():
			continue
		if _bound_seq < 0:
			if _paint_seq <= probe_seq:
				continue
			probe_seq = _paint_seq
			frames += 1
			if _dy() == 0:
				_bound_seq = _paint_seq
				candidate_bound.emit()
			elif frames >= MAX_PROBE_FRAMES:
				_index = -1
				unpainted = true
			continue
		# A sealed candidate must survive a later fresh CPU submission and
		# revalidation. Never redirect a spent identity to another note.
		if diff >= -M.WIN_GREAT and _paint_seq > _bound_seq:
			if _dy() != 0:
				return _unknown("candidate_stale")
			return await _fire(tree)
	return _unknown("wall_budget")


# Inclusive cutoffs: a frame that arrives exactly on a deadline cannot send a key.
static func _clock_stop(now: int, deadline: int, cursor: int, end: int, previous: int, progressed: int) -> String:
	if now >= deadline:
		return "wall_budget"
	if cursor >= end:
		return "progress_budget"
	if cursor < previous:
		return "clock_regressed"
	if cursor == previous and now - progressed >= STALL_MS:
		return "clock_stalled"
	return ""


# One monotonic sequence across seek, dispatch, and the actual submitted
# post-hit frames. A later increase cannot erase a previously observed fault.
func _sample_clock(now: int, cursor: int) -> bool:
	if not _clock_refusal.is_empty():
		return false
	_clock_refusal = _clock_stop(now, _deadline_ms, cursor, _end_cursor, _clock_cursor, _clock_progress_ms)
	if not _clock_refusal.is_empty():
		return false
	if cursor > _clock_cursor:
		_clock_cursor = cursor
		_clock_progress_ms = now
	return true


func _post_clock_issue() -> String:
	if not _clock_refusal.is_empty():
		return _clock_refusal
	return "post_hit_clock_unobserved" if _paint_cursor <= _hit_cursor else ""


func _observe_key_voice_started(_pool_cursor: int) -> void:
	# Optional owned sidecar, invoked only after the ordinary actual key
	# receiver/commit and the expected new playing pool stream are proved.
	pass


func _fire(tree: SceneTree) -> Dictionary:
	var audio := _player.audio_mgr
	var art := _background()
	_clef_pre = _ink(_clef_points)
	if not _clef_pre.is_empty() and _clef_painted_phase == 2:
		_clef_neutral_layer = _clef_layer(2)
	if not _live() or not _same_projection() or not _fresh_paint():
		return _unknown("candidate_stale")
	if Time.get_ticks_msec() >= _deadline_ms:
		return _unknown("wall_budget")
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
	if not _clock_refusal.is_empty():
		return _unknown(_clock_refusal)
	if not _live() or not _receipt_ok or _keys != 1 or _commits != 1 or _hit_seq != seq + 1 \
		or not _row.judged or _chart.score <= score:
		return _unknown("key_or_paint_unverified")
	_hit_authenticated = true
	var slot := voice_cursor % audio.keysound_pool.size() if not audio.keysound_pool.is_empty() else -1
	var voice_started := expected_stream != null and slot >= 0 and audio._pool_cursor == voice_cursor + 1 \
		and audio.keysound_pool[slot].playing and audio.keysound_pool[slot].stream == expected_stream
	if voice_started:
		_observe_key_voice_started(audio._pool_cursor)
	while _live() and _post_refusal.is_empty() and _last_pose_tick < MAX_TICKS and Time.get_ticks_msec() < _post_end_ms:
		await tree.process_frame
		var now := Time.get_ticks_msec()
		if _live() and now < _post_end_ms and not _sample_clock(now, _chart.current_pcm_pos):
			return _unknown(_clock_refusal)
	if not _live():
		return _unknown("post_hit_owner_changed")
	if not _post_refusal.is_empty():
		return _unknown(_post_refusal)
	var issue := _post_clock_issue()
	if not issue.is_empty():
		return _unknown(issue)
	var treble := "unverified"
	if not _clef_interrupted:
		if _clef_changed and _clef_returned:
			treble = "animated"
		elif not _clef_pre.is_empty() and not _clef_changed and _last_pose_tick >= MAX_TICKS:
			treble = "unchanged_samples"
	elif _proved_clef_prefix(_clef_pre, _clef_neutral_layer, _clef_onset_phase, _clef_prefix):
		treble = "animated_prefix" # Only the portion sealed before the independent MISS.
	return {"status": "observed", "note_motion": _motion(), "treble": treble, "upper_art": art,
		"key_voice": "started" if voice_started else "unverified"}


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
	_clef_bounds = _renderer.tree.rect("GClef")
	var bounds := _clef_bounds.intersection(Rect2i(Vector2i.ZERO, _fb.logical_size))
	# Sample only portions of the authored clef backing no scrolling note
	# or other visible authored panel can reach.
	for y in range(bounds.position.y, bounds.end.y, 3):
		for x in range(bounds.position.x, bounds.end.x, 3):
			var point := Vector2i(x, y)
			if not _clip.has_point(point) and _uncovered(point, ["MusicPanel", "BGPanel", "SheetP", "GClef"], true):
				_clef_points.append(point)
				if _clef_points.size() >= 512:
					return


# Read the authored keyed layer already built by the real renderer. Never
# ask it to draw, alter the phase, or substitute its layer for the CPU frame.
func _clef_authored_surface(phase: int) -> UrgalSurface:
	var tree := _renderer.tree
	var state: Dictionary = tree.node("GClef").get("state", {})
	var tile := Rect2i(Vector2i.ZERO, _clef_bounds.size)
	if not tree.visible("GClef") or tree.rect("GClef") != _clef_bounds or tree.frame("GClef") != 0 \
			or state.get("asset") != "SR/SongGclef" or state.get("blocks") != 1 \
			or state.get("offset", Vector2i.ZERO) != Vector2i.ZERO or state.get("alpha", 255) != 255 \
			or state.get("tile", tile) != tile or state.has("blit"):
		return null
	var art: UrgalSurface = _renderer._clef_cache.get(phase)
	return art if art != null and art.is_valid() and art.image.get_size() == _clef_bounds.size else null


func _clef_layer(phase: int) -> PackedInt32Array:
	var art := _clef_authored_surface(phase)
	if art == null:
		return PackedInt32Array()
	var rgba := PackedInt32Array()
	for point in _clef_points:
		rgba.append(art.image.get_pixelv(point - _clef_bounds.position).to_rgba32())
	return rgba


# At least four unoccluded points must separate a pair in both the known
# drawn layer and the actual composited CPU frames. Transparent edges can
# expose the background; wherever the layer is opaque its color must match.
static func _clef_edge(a: PackedInt32Array, a_layer: PackedInt32Array,
		b: PackedInt32Array, b_layer: PackedInt32Array) -> bool:
	if a.size() != a_layer.size() or a.size() != b.size() or a.size() != b_layer.size():
		return false
	var matches := 0
	for i in a.size():
		var la := a_layer[i] & 255
		var lb := b_layer[i] & 255
		if (la != 0 and la != 255) or (lb != 0 and lb != 255) or (la == 0 and lb == 0) \
				or a_layer[i] == b_layer[i] or a[i] == b[i]:
			continue
		if (la == 255 and a[i] != a_layer[i]) or (lb == 255 and b[i] != b_layer[i]):
			continue
		matches += 1
		if matches == 4:
			return true
	return false


static func _proved_clef_prefix(neutral: PackedInt32Array, neutral_layer: PackedInt32Array,
		onset: int, frames: Array[Array]) -> bool:
	if onset not in [2 * M.Judgment.GOOD, 2 * M.Judgment.GREAT] or frames.size() != CLEF_FIRST_STEP + 1:
		return false
	var raised: Array = frames[0]
	var step: Array = frames[CLEF_FIRST_STEP]
	for i in frames.size():
		var sample: Array = frames[i]
		if sample[0] != i or sample[1] != onset - int(i == CLEF_FIRST_STEP):
			return false
		if i < CLEF_FIRST_STEP and sample[2] != raised[2]:
			return false
	return _clef_edge(neutral, neutral_layer, raised[2], raised[3]) \
		and _clef_edge(raised[2], raised[3], step[2], step[3]) \
		and _clef_edge(neutral, neutral_layer, step[2], step[3])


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
			if not Rect2i(Vector2i.ZERO, _canvas.get_size()).has_point(point) \
		or not _uncovered(point, ["MusicPanel", "BGPanel"]):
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
	return {"status": "not_run", "reason": reason if reason in REFUSALS else "invalid_window"}
