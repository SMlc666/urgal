extends RefCounted
## One real, no-key first-timeout window on the already accepted owned Play.
## This does not create a launcher, retime the live chart, or export media.
const Session := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const Trace := preload("res://tools/runtime_compare/drivers/hy_rhythm_render_trace.gd")
const M := preload("res://engines/kogado_hy/musicu_controller.gd")
const PROFILE := "res://tools/runtime_compare/profiles/hy_sr_rhythm_port.json"
const WALL_MS := 18_000
const TRACE_TAIL_MS := 400
const REFUSALS := ["rhythm_unverified", "fixture", "chart", "render", "playback",
	"owner_changed", "clock_regressed", "competing_input", "pre_timeout",
	"timeout_unverified", "timeout_unobserved"]

var _game := ""
var _profile := {}
var _comparable := false
var _fixture_verified := false
var _track := ""
var _session: Session
var _owner: Array
var _player: KogadoHyMainPlayer
var _chart: HyMusicuController
var _renderer: HyMusicuRenderer
var _fb: UrgalFramebuffer
var _stream: AudioStreamWAV
var _trace: Trace
var _trace_completed := false
var _keys := 0
var _commits := 0
var _commit: Array = []
var _target := {}
var _duplicate_target := false
var _wire_nonce := ""
var _wire_step := 0
var _window_open := false


# The ordinary wire always calls the one-argument constructor. A generated
# in-process test may bind its own existing authored fixture/profile; it can
# never produce the comparison profile or be admitted by project_window.
func _init(game: String, generated_profile: Dictionary = {}) -> void:
	_game = UrgalResourcePath.canonical(game)
	_comparable = generated_profile.is_empty()
	var profile: Variant = JSON.parse_string(FileAccess.get_file_as_string(PROFILE)) \
		if _comparable else generated_profile
	if (not profile is Dictionary or profile.get("tag") != "SR01"
			or not profile.get("rows") is Array or profile.rows.size() != 2
			or typeof(profile.get("packed_sha256")) != TYPE_STRING or profile.packed_sha256.length() != 64
			or typeof(profile.get("track_sha256")) != TYPE_STRING or profile.track_sha256.length() != 64):
		return
	_profile = profile.duplicate(true)
	# Use the exact same checked, canonical path spelling as the ordinary
	# launcher and HyRhythmPlayback. Python's Windows Path uses backslashes;
	# String.path_join alone preserves those, breaking live stream identity.
	var song := UrgalResourcePath.child(_game, "Song/%s" % _profile.tag)
	_track = UrgalResourcePath.child(song, "song.adp")
	var pack := UrgalResourcePath.child(song, "Song.pak")
	# Verify the admitted chart and song before the retained Play starts its
	# audio clock. No asset content or hash crosses the child wire.
	_fixture_verified = (not pack.is_empty() and not _track.is_empty()
		and FileAccess.get_sha256(pack) == _profile.packed_sha256
		and FileAccess.get_sha256(_track) == _profile.track_sha256)


# Shared with the existing standalone no-key and keyed natural probes.
static func anchored(mc: HyMusicuController, profile: Dictionary) -> bool:
	if (mc == null or mc.performance_rank != 1 or mc.full_auto or mc.notes.size() < 2
			or mc.notes.size() + mc.lyrics.size() != int(profile.count)
			or (not mc.lyrics.is_empty() and int(mc.lyrics[0].pcm_pos) <= int(profile.rows[1].clock))):
		return false
	for i in range(2):
		var row: Dictionary = mc.notes[i]
		var expected: Dictionary = profile.rows[i]
		if (int(row.pcm_pos) != int(expected.clock) or row["automatic"] or row.judged
				or HyOriginalLayout.get_qwerty_tile(row.key) != Vector2i(int(expected.lane), 0)):
			return false
	return true


static func timeout_receipt(mc: HyMusicuController, before: Dictionary, submit: int) -> Dictionary:
	var row: Dictionary = mc.notes[0]
	var judged := 0
	for count: int in mc.counts.values():
		judged += count
	if (before.is_empty() or mc.notes[1].judged or judged != 1
			or mc._judgment_start - int(row.pcm_pos) < M.WIN_BAD
			or row.has("hit_visual_tick") or mc.last_judgment != row.judgment
			or int(mc.counts.get(row.judgment, 0)) != 1 or submit <= before.submit):
		return {"stage": "timeout_unverified"}
	return {"trigger": "timeout", "tier": int(row.judgment),
		"score_before": before.score, "score_after": mc.score, "motion": "unresolved"}


static func attach_trace(p: KogadoHyMainPlayer, mc: HyMusicuController, profile: Dictionary,
		natural_followup := false) -> Trace:
	var render := p.musicu_renderer
	var atlas := render.surface_renderer.load_surface("SR/SongAlphabet")
	var key := String(mc.notes[0].key)
	var tile := HyOriginalLayout.get_qwerty_tile(key)
	if (atlas == null or not atlas.is_valid() or tile.x < 0
			or atlas.image.get_size() != Trace.R.LETTER_SIZE * Vector2i(10, 3)):
		return null
	var glyph := atlas.image.get_region(Rect2i(tile * Trace.R.LETTER_SIZE, Trace.R.LETTER_SIZE))
	var trace := Trace.new()
	return trace if trace.attach(p.framebuffer, mc, render.tree.rect("SheetP"), glyph,
		tile.x, int(profile.rows[0].clock), int(profile.rows[1].clock), key, natural_followup, render) else null


static func _unknown(reason: String) -> Dictionary:
	return {"status": "not_run", "reason": reason}


# Called only by the trusted owned wire after validating its actual offer.
func bind_wire(nonce: String, step: int, action: String) -> bool:
	if action != "play":
		return true
	if not _comparable or nonce.length() != 32 or step <= 0 or _wire_step != 0:
		return false
	_wire_nonce = nonce
	_wire_step = step
	return true


func _mark_window(phase: String) -> void:
	if _wire_step > 0:
		print("HY_POINTER_CHANNEL_V1 " + JSON.stringify({"kind": "rhythm_natural_window",
			"nonce": _wire_nonce, "step": _wire_step, "phase": phase}))


func _live() -> bool:
	return (not _owner.is_empty() and _session._busy and _session._rhythm_owner() == _owner
		and _player.engine.musicu == _chart and _player.musicu_renderer == _renderer
		and _player.framebuffer == _fb and _player.audio_mgr.bgm_player.stream == _stream
		and _player._performance._track == _stream and _player.audio_mgr.last_bgm_path == _track
		and (_target.is_empty() or (not _chart.notes.is_empty() and is_same(_chart.notes[0], _target))))


func _key(_symbol: String, _stamp: int) -> void:
	_keys += 1


func _committed(pcm: int, key: String, tier: int, delta: int, _stamp: int) -> void:
	_commits += 1
	if _commits == 1:
		_commit = [pcm, key, tier, delta]
	elif pcm == _commit[0] and key == _commit[1]:
		_duplicate_target = true


func capture(session: Session) -> Dictionary:
	if _session != null or not session._busy or session._settled_state().get("scene") != "rhythm_ready":
		return _unknown("rhythm_unverified")
	_session = session
	_owner = session._rhythm_owner()
	_player = session._player
	if (_owner.is_empty() or not _fixture_verified
			or UrgalResourcePath.canonical(_player.engine.game_dir) != _game
			or _owner[1] != _profile.get("tag")):
		return _unknown("fixture")
	_chart = _player.engine.musicu
	_renderer = _player.musicu_renderer
	_fb = _player.framebuffer
	_stream = _player.audio_mgr.bgm_player.stream as AudioStreamWAV
	if _stream == null or not _live():
		return _unknown("playback")
	if (_player.config_state.rank != 1 or _player.config_state.auto_free != 0
			or _player.config_state.timing_mode != 0 or not anchored(_chart, _profile)):
		return _unknown("chart")
	if not _renderer.uses_authored_form or not _renderer.tree.rect("SheetP").has_area():
		return _unknown("render")
	_target = _chart.notes[0]
	# Missing/too-late optics cannot certify absence of motion, but need
	# not suppress an independently verified native score receipt.
	if _chart.current_pcm_pos < int(_chart.notes[0].pcm_pos) - Trace.PRE_UNITS:
		_trace = attach_trace(_player, _chart, _profile, true)
	var capture := AudioEffectCapture.new()
	AudioServer.add_bus_effect(0, capture)
	capture.clear_buffer()
	_chart.key_received.connect(_key)
	_chart.note_committed.connect(_committed)
	var receipt := await _watch(_player.get_tree(), capture)
	if _window_open:
		_mark_window("closed")
	_chart.key_received.disconnect(_key)
	_chart.note_committed.disconnect(_committed)
	for i in range(AudioServer.get_bus_effect_count(0) - 1, -1, -1):
		if AudioServer.get_bus_effect(0, i) == capture:
			AudioServer.remove_bus_effect(0, i)
			break
	var records: Array[Dictionary] = []
	if _trace != null:
		records = _trace.finish()
	if receipt.has("status"):
		return receipt
	var profile_id := Trace.PROFILE if _comparable else "hy_generated_natural"
	var packet: Variant = {"schema": 1, "profile": profile_id,
		"source": "godot", "surface": "final_game_canvas", "clock": "monotonic_us", "records": records}
	if not _trace_completed or not _trace_packet_ok(packet, profile_id, receipt.score_after - receipt.score_before):
		packet = null
	var result := {"status": "observed", "receipt": receipt, "trace": packet}
	if packet != null and not _trace.natural_optics.is_empty():
		result["optics"] = _trace.natural_optics
	if not _comparable:
		result["generated"] = true # Never admit even a generated score-only receipt on the stock wire.
	return result


func _watch(tree: SceneTree, capture: AudioEffectCapture) -> Dictionary:
	var deadline := Time.get_ticks_msec() + WALL_MS
	var prior_submit := _fb.perf_submit_sequence
	var before := {}
	var pcm_ready := false
	var previous_sample := _chart.current_pcm_pos
	while Time.get_ticks_msec() < deadline:
		await tree.process_frame
		if not _live():
			return _unknown("owner_changed")
		if _keys != 0:
			return _unknown("competing_input")
		if not _window_open and _trace != null and _trace.has_frames():
			_window_open = true
			_mark_window("open")
		var row: Dictionary = _chart.notes[0]
		var sample := _chart.current_pcm_pos
		if sample < previous_sample:
			return _unknown("clock_regressed")
		if _chart.notes[1].judged and not row.judged:
			return _unknown("timeout_unverified")
		previous_sample = sample
		# Same nonquiet owned-song and actual CPU submit evidence as the
		# existing natural probe. Samples are used only within this child.
		if sample < 22050:
			capture.clear_buffer()
		elif not pcm_ready and capture.get_frames_available() > 0:
			var frames := capture.get_buffer(capture.get_frames_available())
			for frame in frames:
				if maxf(absf(frame.x), absf(frame.y)) > 0.0001:
					pcm_ready = true
					break
		if not row.judged:
			if _chart._judgment_start - int(row.pcm_pos) >= M.WIN_BAD or _chart.last_judgment != -1:
				return _unknown("pre_timeout")
			if (sample > 0 and _player.audio_mgr.bgm_player.get_playback_position() > 0.0
					and pcm_ready and _fb.perf_submit_sequence > prior_submit):
				before = {"score": _chart.score, "submit": _fb.perf_submit_sequence}
			continue
		var receipt := timeout_receipt(_chart, before, _fb.perf_submit_sequence)
		# A different genuine score/tier is comparison evidence, not a
		# reason to suppress a receipt. The actual commit must corroborate it.
		if (receipt.has("stage") or not _score_receipt_ok(receipt) or _commits != 1
				or _commit != [int(row.pcm_pos), String(row.key), receipt.tier, receipt.score_after - receipt.score_before]):
			return _unknown("timeout_unverified")
		# Keep real submissions from the same live owner through the
		# judgment-relative horizon. Later rows can still play/judge
		# normally; they are not the target score receipt or optical anchor.
		var tail_deadline := mini(deadline, Time.get_ticks_msec() + TRACE_TAIL_MS)
		while _trace != null and _trace.collecting() and Time.get_ticks_msec() < tail_deadline:
			await tree.process_frame
			if not _live():
				return _unknown("owner_changed")
			if _keys != 0:
				return _unknown("competing_input")
			if not _window_open and _trace.has_frames():
				_window_open = true
				_mark_window("open")
			if _duplicate_target:
				return _unknown("timeout_unverified")
			if _chart.current_pcm_pos < previous_sample:
				return _unknown("clock_regressed")
			previous_sample = _chart.current_pcm_pos
		if not _live():
			return _unknown("owner_changed")
		_trace_completed = _trace != null and _trace.natural_tail_completed()
		return receipt
	return _unknown("timeout_unobserved")


# Closed scalar-only wire projection. All detailed sequence, clock and
# qualification checks are additionally performed by compare.validate in
# the trusted host. The generated internal profile cannot cross this wire.
static func project_window(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	if value.get("status") == "not_run":
		return value if value.size() == 2 and value.get("reason") in REFUSALS else {}
	if (value.get("status") != "observed" or value.size() != (4 if value.has("optics") else 3)
			or not value.has("trace")):
		return {}
	var receipt: Variant = value.get("receipt")
	var packet: Variant = value.get("trace")
	if not _score_receipt_ok(receipt):
		return {}
	if value.has("optics") and (packet == null or Trace.project_natural_optics(value.optics).is_empty()):
		return {}
	return value if packet == null or _trace_packet_ok(packet, Trace.PROFILE, receipt.score_after - receipt.score_before) else {}


static func _score_receipt_ok(receipt: Variant) -> bool:
	return (receipt is Dictionary and receipt.size() == 5 and receipt.get("trigger") == "timeout"
		and receipt.get("motion") == "unresolved" and typeof(receipt.get("tier")) == TYPE_INT
		and receipt.tier in [M.Judgment.MISS, M.Judgment.BAD, M.Judgment.GOOD, M.Judgment.GREAT]
		and typeof(receipt.get("score_before")) == TYPE_INT and typeof(receipt.get("score_after")) == TYPE_INT
		and receipt.score_before >= 0 and receipt.score_before <= M.SCORE_CAP
		and receipt.score_after >= 0 and receipt.score_after <= M.SCORE_CAP)


static func _trace_packet_ok(packet: Variant, profile_id: String, score_delta: int) -> bool:
	if (score_delta < 0 or not packet is Dictionary or packet.size() != 6 or packet.get("schema") != 1
			or packet.get("profile") != profile_id or packet.get("source") != "godot"
			or packet.get("surface") != "final_game_canvas" or packet.get("clock") != "monotonic_us"
			or not packet.get("records") is Array or packet.records.size() > Trace.MAX_FRAMES + 3):
		return false
	var frames := 0
	var judgment := 0
	var ending := 0
	for row: Variant in packet.records:
		if not row is Dictionary or typeof(row.get("t_us")) != TYPE_INT or row.t_us < 0:
			return false
		match row.get("kind"):
			"frame":
				if (typeof(row.get("seq")) != TYPE_INT or row.seq < 0
						or row.size() != (4 if row.has("note_dy") else 3)
						or (row.has("note_dy") and (typeof(row.note_dy) != TYPE_INT or absi(row.note_dy) > 24))):
					return false
				frames += 1
			"gap":
				if row.size() != 2:
					return false
			"anchor":
				if row.get("action_id") != Trace.ACTION:
					return false
				if (row.get("name") == "judgment" and row.size() == 5
						and typeof(row.get("score_delta")) == TYPE_INT and row.score_delta == score_delta):
					judgment += 1
				elif row.get("name") == "window_end" and row.size() == 4:
					ending += 1
				else:
					return false # A natural window may not carry any input anchor.
			_:
				return false
	return frames > 0 and judgment == 1 and ending == 1
