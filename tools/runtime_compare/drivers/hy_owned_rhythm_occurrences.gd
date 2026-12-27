extends RefCounted
## A bounded local profile scope, not a pipe action or an original adapter.
## Each occurrence uses the existing accepted-key/CPU-frame witness. Never
## park playback, redirect a failed later candidate, or export chart data.
const Session := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const One := preload("res://tools/runtime_compare/drivers/hy_owned_rhythm_window.gd")
const Mix := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const M := preload("res://engines/kogado_hy/musicu_controller.gd")
const COUNT := 2
const MAX_AUTHORED_NOTES := 4
const FRAMES := 3072

var first_window := {}
var _used := false


class Occurrence extends One:
	var required_index := -1
	var authored_source := []
	var deadline := 0
	var end_cursor := 0
	var key_bus: StringName
	var cue := Mix.new()
	var cue_span := {}
	var audio_slot := -1
	var sampled_slot := -1
	var grade := -1
	var points := -1
	var score_before := -1
	var score_after := -1
	var in_great_aperture := false
	var cue_ready := false
	var visual_scope := false
	var pose_count := 0
	var observe_absence := false
	var proven_visible := false
	var absent_frames := 0

	func _watch(tree: SceneTree) -> Dictionary:
		_deadline_ms = mini(_deadline_ms, deadline)
		_end_cursor = mini(_end_cursor, end_cursor)
		return await super._watch(tree)

	func _prepare_glyph() -> bool:
		return (required_index < 0 or _index == required_index) and _source_matches() and super._prepare_glyph()

	func _same_projection() -> bool:
		return super._same_projection() and _source_matches()

	func _source_matches() -> bool:
		return authored_source.is_empty() or matches_source(_row, authored_source)

	static func matches_source(row: Dictionary, src: Array) -> bool:
		return src.size() == 4 and row.get("pcm_pos") == src[0] and row.get("chart_key") == src[1] \
			and row.get("key") == src[2] and row.get("keysound") == src[3]

	func _fire(tree: SceneTree) -> Dictionary:
		var audio := _player.audio_mgr
		var isolated := not audio.keysound_pool.is_empty()
		for player: AudioStreamPlayer in [audio.bgm_player, audio._fading_bgm, audio.ui_se_player,
				audio.voice_player, audio.se_player, audio.env_player, audio.rain_player, audio.video_player]:
			isolated = isolated and (player == null or player.bus != key_bus)
		for player: AudioStreamPlayer in audio.keysound_pool:
			isolated = isolated and player.bus == key_bus and not player.playing
		if not isolated or not cue.attach(key_bus, 0.25):
			cue.close()
			return {"status": "not_run", "reason": "key_mix_unobserved"}
		cue_ready = true
		audio_slot = audio._pool_cursor
		score_before = _chart.score
		proven_visible = observe_absence and _blank_note_footprint() == 0
		var receipt := await super._fire(tree)
		score_after = _chart.score
		cue.close()
		return receipt

	func _key_received(key: String, stamp: int) -> void:
		super._key_received(key, stamp)
		if cue_ready and _receipt_ok and _in_down and _keys == 1 and cue.mark_receiver():
			var pcm := int(_row.pcm_pos)
			var at := clampi(pcm, _chart._judgment_start, _chart.current_pcm_pos)
			in_great_aperture = absi(pcm - at) < M.WIN_GREAT

	func _observe_key_voice_started(pool_cursor: int) -> void:
		if cue_ready and _hit_authenticated and _live() and pool_cursor == audio_slot + 1 \
				and cue.mark_playback_submission():
			_read_cue(_player.get_tree())

	func _read_cue(tree: SceneTree) -> void:
		cue_span = await cue.read_after_submission(tree, FRAMES)
		if _live():
			sampled_slot = _player.audio_mgr._pool_cursor

	func _note_committed(pcm: int, key: String, tier: int, delta: int, stamp: int) -> void:
		super._note_committed(pcm, key, tier, delta, stamp)
		if _receipt_ok and _in_down and _commits == 1:
			grade = tier
			points = delta

	func _painted(fb: UrgalFramebuffer, chart: HyMusicuController, seq: int) -> void:
		var prior_age := _last_pose_tick
		super._painted(fb, chart, seq)
		if visual_scope and _last_pose_tick != prior_age:
			pose_count = pose_count + 1 if _last_pose_tick == pose_count else -1
			if proven_visible and _last_pose_tick == absent_frames and absent_frames < 5 \
					and _poses.size() == absent_frames + 1 and _poses[absent_frames] == -99 \
					and _blank_note_footprint() == 1:
				absent_frames += 1

	func _note_footprint(row: Dictionary) -> Rect2i:
		var lane := HyOriginalLayout.get_qwerty_tile(row.key).x
		if lane < 0:
			return Rect2i()
		var x := One.Trace.glyph_pos(_sheet.position, lane, row.pcm_pos, _paint_cursor).x
		return Rect2i(Vector2i(x, _sheet.position.y + HyOriginalLayout.MUSIC_NOTE_Y[lane]),
			One.R.NOTE_SIZE + Vector2i(0, 16))

	# This separate profile qualifies the whole possible stem/letter area in
	# actual submitted CPU pixels, not a failed template match. Exact opaque
	# authored sheet bytes supply an independent local backing oracle.
	func _blank_note_footprint() -> int:
		var box := _note_footprint(_row)
		if _canvas == null or _canvas.get_format() != Image.FORMAT_RGBA8 or not box.has_area() or not _clip.encloses(box) \
				or not Rect2i(Vector2i.ZERO, _canvas.get_size()).encloses(box):
			return -1
		var tree := _renderer.tree
		var paint_index := tree.order.find("SheetP")
		var sheet := tree.node("SheetP")
		var state: Dictionary = sheet.get("state", {})
		var tile := Rect2i(Vector2i.ZERO, _sheet.size)
		if paint_index < 0 or sheet.get("class") != "THyRGBPanel" or not tree.visible("SheetP") \
				or tree.rect("SheetP") != _sheet or tree.frame("SheetP") != 0 \
				or tree.event_name("SheetP", "OnDraw") != "SheetPDraw" or state.get("asset") != "SR/SongSheet" \
				or state.get("blocks") != 1 or state.get("offset", Vector2i.ZERO) != Vector2i.ZERO \
				or state.get("alpha", 255) != 255 or state.get("tile", tile) != tile or state.has("blit"):
			return -1
		for other: Dictionary in _chart.notes:
			if not is_same(other, _row) and _note_footprint(other).intersects(box):
				return -1
		for i in range(paint_index + 1, tree.order.size()):
			var id: String = tree.order[i]
			if not tree.visible(id):
				continue
			var node: Dictionary = tree.node(id)
			var panel: Dictionary = node.state
			if node["class"] != "THyRGBPanel" or not tree.event_name(id, "OnDraw").is_empty() \
					or (panel.has("blit") and (not One.R.Binding.KEYS.has(id) or panel.blit.get_method() != &"_keyed")):
				return -1
			var area := tree.rect(id)
			area.position += Vector2i(panel.get("offset", Vector2i.ZERO))
			var overlap := area.intersection(box)
			if not overlap.has_area():
				continue
			var clef := _clef_authored_surface(_clef_painted_phase) if id == "GClef" else null
			if clef == null or not clef.image.get_region(
					Rect2i(overlap.position - area.position, overlap.size)).is_invisible():
				return -1
		var backing := _renderer.surface_renderer.load_surface("SR/SongSheet")
		if backing == null or not backing.is_valid() or backing.image.get_size() != _sheet.size \
				or backing.image.get_format() != Image.FORMAT_RGBA8:
			return -1
		var expected := backing.image.get_region(Rect2i(box.position - _sheet.position, box.size)).get_data()
		for i in range(3, expected.size(), 4):
			if expected[i] != 255:
				return -1
		return int(expected == _canvas.get_region(box).get_data())

	func visual_fields(receipt: Dictionary, partial_visual: bool) -> Dictionary:
		var treble: String = receipt.get("treble", "unverified")
		var art: String = receipt.get("upper_art", "unverified")
		var clef_known := not _clef_interrupted and _known_neutral(_clef_pre, _clef_neutral_layer)
		if treble == "unchanged_samples":
			# Observing no changes requires the whole uninterrupted age span.
			clef_known = clef_known and pose_count == MAX_TICKS + 1
		else:
			# Actual distinct owned clef pixels and later neutral return.
			clef_known = clef_known and treble == "animated" and _proved_clef_prefix(
				_clef_pre, _clef_neutral_layer, _clef_onset_phase, _clef_prefix)
		var art_known: bool = art in One.OUTPUTS.upper_art
		if not partial_visual and (not clef_known or not art_known):
			return {}
		return {"treble": treble if clef_known else "unverified", "upper_art": art if art_known else "unverified"}

	static func _known_neutral(frame: PackedInt32Array, layer: PackedInt32Array) -> bool:
		if frame.size() != layer.size():
			return false
		var ink := 0
		for i in frame.size():
			if (layer[i] & 255) == 255:
				if layer[i] != frame[i]:
					return false
				ink += 1
		return ink >= 4

	func fields(receipt: Dictionary) -> Dictionary:
		var motion: String = receipt.get("note_motion", "unverified")
		if motion == "unverified" and absent_frames == 5:
			motion = "absent_samples"
		if receipt.get("status") != "observed" or not in_great_aperture \
				or points <= 0 or score_after != score_before + points \
				or grade not in [M.Judgment.GREAT, M.Judgment.GOOD] \
				or (motion not in One.OUTPUTS.note_motion and motion != "absent_samples") \
				or receipt.get("key_voice") != "started" or sampled_slot != audio_slot + 1 \
				or _player.audio_mgr._pool_cursor != sampled_slot \
				or cue_span.get("status") != "observed" or cue_span.get("boundary") != Mix.BOUNDARY \
				or cue_span.get("post_submission_frames") != FRAMES or cue_span.get("frames", 0) < FRAMES \
				or cue_span.get("sample_rate") != roundi(AudioServer.get_mix_rate()):
			return {}
		var peak: Vector2 = cue_span.peak
		var level := maxf(peak.x, peak.y)
		if not peak.is_finite() or (level > 0.003 and level < 0.05):
			return {}
		return {"judge": "great" if grade == M.Judgment.GREAT else "good", "points": points,
			"motion": motion, "key_mix": "present" if level >= 0.05 else "quiet"}


# A trusted generated profile may qualify the whole *short* source, not
# prescribe inputs. Each actual row still needs its own live CPU/key lease.
static func _qualify_chart(chart: HyMusicuController, source: Array, cursor: int, end: int) -> Dictionary:
	if source.size() != chart.notes.size() or source.size() > MAX_AUTHORED_NOTES or chart.full_auto:
		return {"reason": "unverified_scope"}
	var prior := cursor
	for i in chart.notes.size():
		var row := chart.notes[i]
		if not source[i] is Array or not Occurrence.matches_source(row, source[i]) or row.judged \
				or row.get("automatic", false) or HyOriginalLayout.get_qwerty_tile(row.key).x < 0:
			return {"reason": "unverified_scope"}
		if int(row.pcm_pos) <= prior:
			return {"reason": "note_overlap" if int(row.pcm_pos) == prior and i > 0 else "unverified_scope"}
		prior = row.pcm_pos
	for i in chart.notes.size():
		var option := One._next_note(chart, i, cursor, end)
		if option.get("index", -1) != i:
			return {"reason": option.get("reason", "note_overlap")}
	return {"rows": chart.notes.duplicate(), "duration": chart.duration_pcm}


static func _same_chart(chart: HyMusicuController, bound: Dictionary, source: Array) -> bool:
	if bound.is_empty():
		return true # Original two-eligible-note scope.
	if chart.notes.size() != bound.rows.size() or chart.duration_pcm != bound.duration or chart.full_auto:
		return false
	for i in chart.notes.size():
		if not is_same(chart.notes[i], bound.rows[i]) or not Occurrence.matches_source(chart.notes[i], source[i]):
			return false
	return true


# key_bus must be a dedicated owned software bus installed by the caller's
# profile for this capture. Never apply bus overrides to an installed game.
func capture(session: Session, key_bus: StringName, visual := false, partial_visual := false,
		authored_chart := [], observe_absence := false) -> Dictionary:
	if _used or (partial_visual and not visual) or key_bus.is_empty() or AudioServer.get_bus_index(key_bus) <= 0 \
			or session._settled_state().get("scene") != "rhythm_ready":
		return _unknown("unverified_scope")
	_used = true
	var player := session._player
	var owner := session._rhythm_owner()
	var chart := player.engine.musicu
	var cursor := chart.current_pcm_pos
	var end := cursor + One.PROGRESS_LIMIT
	var deadline := Time.get_ticks_msec() + One.WALL_MS
	var bound := _qualify_chart(chart, authored_chart, cursor, end) if not authored_chart.is_empty() else {}
	if bound.has("reason"):
		return _unknown(bound.reason)
	var rows := []
	var prior := -1
	var count: int = COUNT if bound.is_empty() else bound.rows.size()
	for ordinal in range(1, count + 1):
		if owner.is_empty() or session._rhythm_owner() != owner or chart.current_pcm_pos < cursor \
				or not _same_chart(chart, bound, authored_chart):
			return _unknown("unverified_scope")
		if Time.get_ticks_msec() >= deadline:
			return _unknown("wall_budget")
		if chart.current_pcm_pos >= end:
			return _unknown("progress_budget")
		var note := Occurrence.new()
		note.required_index = prior + 1 if prior >= 0 or not bound.is_empty() else -1
		if not bound.is_empty():
			note.authored_source = authored_chart[ordinal - 1]
		note.deadline = deadline
		note.end_cursor = end
		note.key_bus = key_bus
		note.visual_scope = visual
		note.observe_absence = observe_absence and visual and not bound.is_empty()
		var receipt := await note.capture(session)
		if ordinal == 1:
			first_window = receipt
		if receipt.get("status") != "observed":
			return _unknown(receipt.get("reason", "unverified_note"))
		if session._rhythm_owner() != owner or chart.current_pcm_pos < cursor \
				or (note.required_index >= 0 and note._index != note.required_index) \
				or not _same_chart(chart, bound, authored_chart):
			return _unknown("unverified_scope")
		var fields := note.fields(receipt)
		if fields.is_empty():
			return _unknown("unverified_note")
		if visual:
			var pixels := note.visual_fields(receipt, partial_visual)
			if pixels.is_empty():
				return _unknown("visual_unverified")
			fields.merge(pixels)
		fields["ordinal"] = ordinal
		# Observation order, not access to a hardware clock or chart timing.
		rows.append({"event": "rhythm.note", "t_us": 0, "fields": fields})
		prior = note._index
		cursor = chart.current_pcm_pos
	return {"status": "observed", "rows": rows, "end": true}


static func _unknown(reason: String) -> Dictionary:
	return {"status": "not_run", "reason": reason if reason in One.REFUSALS or reason in [
		"unverified_scope", "unverified_note", "key_mix_unobserved", "visual_unverified"] else "unverified_note", "end": true}
