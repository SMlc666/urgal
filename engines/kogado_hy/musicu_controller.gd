class_name HyMusicuController
extends RefCounted

## Clean-room Kogado Musicu Rhythm Engine (Symphonic Rain).
## Derived verbatim from SR.exe Musicu (FUN_00440fd4, FUN_004410e8, FUN_00441200):
## - Clock: 88,200 units/s (44,100 Hz * 2)
## - Judgment windows: Great < 0x6E5 (20.01ms), Good < 0x1B91 (80.01ms), Bad < 0x3721 (160.01ms), else Miss
## - Groove Gauge: 0..59 (Angel Lights & Pass threshold >= 40)
## - Score: Great => streak=min(10,streak+1), pts = streak*20 + (111 if already at 59 else 15);
##          Good  => streak=0, pts = 8;
##          Bad/Miss => streak=0, pts = 0; cap = 999,999,999

const AUDIO_UNITS_PER_SEC := 88200
const WIN_GREAT := 0x6E5    # 1765 units -> 20.01 ms
const WIN_GOOD := 0x1B91    # 7057 units -> 80.01 ms
const WIN_BAD := 0x3721     # 14113 units -> 160.01 ms
const GAUGE_MIN := 0
const GAUGE_INIT := 20
const GAUGE_MAX := 59       # 0x3B
const GAUGE_ANGEL_THRESH := 40
const SCORE_CAP := 999999999

enum Judgment { MISS = 0, BAD = 1, GOOD = 2, GREAT = 3 }
enum ManualTimeoutScope { NONE, BEYOND, WITHIN }

## Optional diagnostics at the engine's input and score-commit boundaries.
signal key_received(key: String, t_us: int)
signal note_committed(pcm_pos: int, key: String, tier: int, score_delta: int, t_us: int)
## Independent actual natural miss; never carries a chart row, key or timestamp.
signal natural_miss_committed(tier: int, before: Array, after: Array)

var song_title: String = ""
# Only a successfully parsed chart establishes nondecreasing PCM order.
# Gameplay changes judgment/key fields, never the authored PCM positions.
# Independently supplied/changed-size arrays keep the old linear rule.
var _sorted_chart_count := -1
var notes: Array[Dictionary] = []:
	set(value):
		notes = value
		_sorted_chart_count = -1
var lyrics: Array[Dictionary] = []

var gauge: int = GAUGE_INIT
var max_gauge: int = 0
var score: int = 0
var streak: int = 0
var combo: int = 0
var max_combo: int = 0
var counts: Dictionary = {Judgment.GREAT: 0, Judgment.GOOD: 0, Judgment.BAD: 0, Judgment.MISS: 0}

# Real-time playable session state
var is_playing: bool = false
var is_finished: bool = false
var current_pcm_pos: int = 0
var _judgment_start := 0
# Timer integrates elapsed units before rounding; Wave owns an absolute
# integer sample instead. Fractional credit is scoped to this session.
var _timer_unit_fraction := 0.0
var duration_pcm: int = 0
var show_lyrics := true
var lyric_high_quality := false
var automatic_sounds: Array[String] = []
var performance_rank := 1
var full_auto := false
var active_lyric: String = ""
var last_judgment: int = -1
var hit_lamp_timer: float = 0.0

# Musicu visual steps are separate from the chart's PCM timebase.
const VISUAL_TICKS_PER_SECOND := 30.0
var _visual_fraction := 0.0
var _visual_tick := 0
var _clef_hold := 0
var clef_phase := 2


func advance_visual(delta: float) -> void:
	if not is_playing or is_finished:
		return
	_visual_fraction += maxf(delta, 0.0) * VISUAL_TICKS_PER_SECOND
	var steps := floori(_visual_fraction + 0.000001)
	_visual_fraction = maxf(0.0, _visual_fraction - steps)
	_visual_tick += steps
	if clef_phase == 2:
		return
	# 43F128: each four elapsed steps move one stage toward neutral.
	var elapsed := _clef_hold + steps
	var stages := mini(int(elapsed / 4), absi(clef_phase - 2))
	clef_phase += signi(2 - clef_phase) * stages
	_clef_hold = 0 if clef_phase == 2 else elapsed % 4


func _set_clef(judgment: int) -> void:
	# 44190B passes 0 (like MISS) to 43F108 for the BAD visual reaction,
	# then independently passes 1 to score/gauge. Same size does not reset its hold.
	var wanted := 0 if judgment <= Judgment.BAD else 2 * judgment
	if wanted != clef_phase:
		clef_phase = wanted
		_clef_hold = 0


func note_visual_y(note: Dictionary) -> int:
	# 44189F/4416E3: draw state 5, then each intermediate state down to 1.
	# Judged notes remain in the ordinary scrolling list until clipped out.
	var hit := int(note.get("hit_visual_tick", -1))
	return maxi(4 - (_visual_tick - hit), 0) * 4 if hit >= 0 else 0


func reset_play_state() -> void:
	gauge = GAUGE_INIT
	max_gauge = GAUGE_INIT
	score = 0
	streak = 0
	combo = 0
	max_combo = 0
	counts = {Judgment.GREAT: 0, Judgment.GOOD: 0, Judgment.BAD: 0, Judgment.MISS: 0}
	is_playing = false
	is_finished = false
	current_pcm_pos = 0
	_judgment_start = 0
	_timer_unit_fraction = 0.0
	active_lyric = ""
	automatic_sounds.clear()
	last_judgment = -1
	hit_lamp_timer = 0.0
	_visual_fraction = 0.0
	_visual_tick = 0
	_clef_hold = 0
	clef_phase = 2
	for n in notes:
		n.erase("hit_visual_tick")
		n["judged"] = false
		n["judgment"] = -1


func load_chart_bytes(chart_bytes: PackedByteArray, meta_bytes: PackedByteArray = PackedByteArray()) -> bool:
	_sorted_chart_count = -1
	notes.clear()
	lyrics.clear()
	song_title = ""
	duration_pcm = 0
	reset_play_state()
	var chart_notes: Array[Dictionary] = []
	var chart_lyrics: Array[Dictionary] = []

	if not meta_bytes.is_empty():
		var meta_lines := UrgalCp932Decoder.decode(meta_bytes).split("\n")
		if meta_lines.size() > 2:
			song_title = meta_lines[2].strip_edges()

	var text := UrgalCp932Decoder.decode(chart_bytes)
	var max_pcm := 0
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var parts := line.split(",")
		# Do not silently turn corrupt rows into time-zero notes or play only
		# the valid prefix of a damaged chart.
		if parts.size() < 4 or not parts[0].strip_edges().is_valid_int():
			return false
		var pcm_pos := int(parts[0].strip_edges())
		if pcm_pos < max_pcm:
			return false
		var sec := float(parts[1].strip_edges())
		var kind := parts[2].strip_edges()
		var arg := parts[3].strip_edges()
		if pcm_pos > max_pcm:
			max_pcm = pcm_pos
		if kind == "@":
			chart_lyrics.append({"pcm_pos": pcm_pos, "sec": sec, "text": arg})
		else:
			if kind.is_empty() or arg.length() != 1:
				return false
			chart_notes.append({
				"pcm_pos": pcm_pos,
				"sec": sec,
				"keysound": kind,
				"chart_key": arg.to_lower(),
				"key": arg.to_lower(),
				"judged": false,
				"judgment": -1,
			})
	notes = chart_notes
	_sorted_chart_count = notes.size()
	lyrics = chart_lyrics
	duration_pcm = max_pcm + AUDIO_UNITS_PER_SEC * 3
	return not notes.is_empty()


func project_chart(rank: int, auto_play: bool) -> void:
	# Easy, Normal and Hard map to native modes 2, 0 and 1.
	# The public configuration and score array are ordered Easy/Normal/Hard.
	performance_rank = rank
	full_auto = auto_play
	for note in notes:
		var tile := HyOriginalLayout.get_qwerty_tile(note.chart_key)
		if tile.x < 0:
			continue
		# Normal folds native columns 8/9 to 3/4, not QWERTY
		# positions. Render and judge the same effective key; retain source.
		if rank != 2:
			tile.y = 0
			if tile.x > 7:
				tile.x -= 5
		note.key = HyOriginalLayout.MUSIC_QWERTY_ROWS[tile.y][tile.x]
		# An automatic note is not eligible for manual input.
		note.automatic = auto_play or (rank == 0 and (tile.x < 2 or tile.x > 5))


func start_session() -> void:
	reset_play_state()
	is_playing = true
	is_finished = false


func advance_clock(delta_sec: float) -> Array[Dictionary]:
	## Timer/post-roll: quantize the accumulated elapsed 88,200-unit clock,
	## not every individual delivery. Keep the signed rounding remainder so
	## 144/240 Hz and uneven deliveries cannot bias the judgment position.
	if not is_playing or is_finished:
		return []
	var total := _timer_unit_fraction + maxf(delta_sec, 0.0) * AUDIO_UNITS_PER_SEC
	var step := maxi(0, roundi(total))
	_timer_unit_fraction = total - float(step)
	return _advance_clock_units(step, delta_sec)


func sync_audible_clock(sample: int, positive_delivery: bool) -> void:
	# Wave owns an absolute integer audible sample, not Timer's fractional
	# credit. Preserve the same exclusive scoring interval; a backward
	# sample cannot rewind, and input-only equal sampling cannot expire it.
	_timer_unit_fraction = 0.0
	if not is_playing or is_finished:
		return
	var ahead := sample - current_pcm_pos
	if ahead > 0:
		_advance_clock_units(ahead, float(ahead) / AUDIO_UNITS_PER_SEC)
	elif ahead == 0 and sample > 0 and positive_delivery:
		settle_wave_interval()


func _advance_clock_units(step: int, delta_sec: float) -> Array[Dictionary]:
	# SR 00441385: a live tick covers (previous, current] in PCM units.
	var previous := current_pcm_pos
	current_pcm_pos += step
	_judgment_start = mini(previous + 1, current_pcm_pos)
	if hit_lamp_timer > 0.0:
		hit_lamp_timer = maxf(0.0, hit_lamp_timer - delta_sec)
	return _sync_clock_state()


func settle_wave_interval() -> void:
	# Without a newer audible sample, only a previously open scoring
	# interval needs to be settled. A repeated point cannot expire anything new.
	if not is_playing or is_finished or _judgment_start >= current_pcm_pos:
		return
	_judgment_start = current_pcm_pos
	_sync_clock_state()


func set_clock_pcm(pcm_pos: int) -> Array[Dictionary]:
	## Jumps/syncs sample clock directly (e.g. from audio stream position or deterministic tests).
	current_pcm_pos = maxi(0, pcm_pos)
	_timer_unit_fraction = 0.0
	_judgment_start = current_pcm_pos
	if not is_playing or is_finished:
		return []
	return _sync_clock_state()


# Read-only eligibility for the normal MISS branch. Do not expose any chart
# fields, count or timestamp. The caller supplies a horizon on this owner's
# PCM clock; WITHIN means its actual judgment cursor *could* expire a pending
# manual event there. It does not advance the cursor, adjudicate or predict
# physical clock delivery. Keep the grace predicate identical to the ordinary
# _sync_clock_state branch (the boundary is exercised by generated tests).
func pending_manual_timeout_scope(horizon_pcm: int) -> int:
	var pending := false
	for n in notes:
		if bool(n["judged"]) or bool(n.get("automatic", false)):
			continue
		pending = true
		if horizon_pcm - int(n["pcm_pos"]) >= WIN_BAD:
			return ManualTimeoutScope.WITHIN
	return ManualTimeoutScope.BEYOND if pending else ManualTimeoutScope.NONE


func _sync_clock_state() -> Array[Dictionary]:
	var missed: Array[Dictionary] = []
	# 1. Auto-miss notes that passed beyond WIN_BAD
	var all_judged := true
	for n in notes:
		if not bool(n["judged"]):
			if n.get("automatic", false) and current_pcm_pos >= int(n["pcm_pos"]):
				# Automatic notes play their sound and grant gauge, but no manual score.
				n.judged = true
				n.judgment = Judgment.GREAT
				n.hit_visual_tick = _visual_tick # 44140B, no manual clef reaction
				automatic_sounds.append(n.keysound)
				gauge = mini(GAUGE_MAX, gauge + 1)
				max_gauge = maxi(max_gauge, gauge)
			elif _judgment_start - int(n["pcm_pos"]) >= WIN_BAD:
				n["judged"] = true
				n["judgment"] = Judgment.MISS
				last_judgment = Judgment.MISS
				_set_clef(Judgment.MISS)
				var previous_score := score
				var natural_before := [score, gauge, streak] if natural_miss_committed.has_connections() else []
				var res := apply_judgment(Judgment.MISS)
				if not natural_before.is_empty():
					natural_miss_committed.emit(Judgment.MISS, natural_before, [score, gauge, streak])
				_observe_note_commit(n, Judgment.MISS, previous_score)
				missed.append(res)
			else:
				all_judged = false

	# 2. Update active lyric line
	active_lyric = ""
	for ly in lyrics:
		if show_lyrics and int(ly["pcm_pos"]) <= current_pcm_pos:
			active_lyric = String(ly["text"])
		else:
			break

	# 3. Check song completion
	if all_judged and current_pcm_pos >= duration_pcm:
		is_playing = false
		is_finished = true

	return missed


func handle_key_press(key_char: String) -> Dictionary:
	## Judges a live QWERTY key press against the highest tier, preserving chart order on ties.
	if not is_playing or is_finished:
		return {"matched": false}
	if key_received.has_connections():
		key_received.emit(key_char, Time.get_ticks_usec())
	var target := key_char.to_lower()
	var tile := HyOriginalLayout.get_qwerty_tile(target)
	if tile.x >= 0:
		target = HyOriginalLayout.MUSIC_QWERTY_ROWS[tile.y][tile.x]
	var best_idx := -1
	var j := Judgment.MISS
	var best_diff := 0

	for i in range(notes.size()):
		var n := notes[i]
		if bool(n["judged"]) or n.get("automatic", false):
			continue
		if String(n["key"]) != target:
			continue
		var pos := int(n["pcm_pos"])
		var diff := clampi(pos, _judgment_start, current_pcm_pos) - pos
		var tier := judge_diff_units(diff)
		if tier > j:
			j = tier
			best_diff = diff
			best_idx = i
			if j == Judgment.GREAT:
				break

	if best_idx < 0:
		return {"matched": false, "key": target}

	var note := notes[best_idx]
	note["judged"] = true
	note["judgment"] = j
	note.hit_visual_tick = _visual_tick
	_set_clef(j)
	last_judgment = j
	if j == Judgment.GREAT or j == Judgment.GOOD:
		hit_lamp_timer = 0.14
	var previous_score := score
	var res := apply_judgment(j)
	_observe_note_commit(note, j, previous_score)
	res["matched"] = true
	res["keysound"] = String(note["keysound"])
	res["key"] = target
	res["diff_units"] = best_diff
	return res


func _observe_note_commit(note: Dictionary, tier: int, previous_score: int) -> void:
	if note_committed.has_connections():
		note_committed.emit(int(note.pcm_pos), String(note.key), tier,
			score - previous_score, Time.get_ticks_usec())


func get_visible_notes(lookahead_units: int = 264600, lookbehind_units: int = 44100) -> Array[Dictionary]:
	## Returns notes currently inside the horizontal SheetP scrolling window.
	var out: Array[Dictionary] = []
	var min_pcm := current_pcm_pos - lookbehind_units
	var max_pcm := current_pcm_pos + lookahead_units
	if min_pcm > max_pcm:
		return out
	if _sorted_chart_count != notes.size():
		for n in notes:
			var p := int(n["pcm_pos"])
			if p >= min_pcm and p <= max_pcm:
				out.append(n)
		return out
	# No cached cursor: a seek/restart can change the clock without
	# changing the chart. Both bounds are inclusive, with a shallow,
	# ordered slice retaining the exact old dictionary references.
	return notes.slice(_chart_bound(min_pcm, false), _chart_bound(max_pcm, true), 1, false)


func _chart_bound(pcm: int, after_equal: bool) -> int:
	var first := 0
	var end := notes.size()
	while first < end:
		var mid := (first + end) / 2
		var pos := int(notes[mid]["pcm_pos"])
		if pos < pcm or (after_equal and pos == pcm):
			first = mid + 1
		else:
			end = mid
	return first


static func judge_diff_units(diff_units: int) -> int:
	var ad := absi(diff_units)
	if ad < WIN_GREAT:
		return Judgment.GREAT
	if ad < WIN_GOOD:
		return Judgment.GOOD
	if ad < WIN_BAD:
		return Judgment.BAD
	return Judgment.MISS


func apply_judgment(j: int) -> Dictionary:
	counts[j] = int(counts.get(j, 0)) + 1
	var pts := 0
	if j == Judgment.GREAT:
		streak = mini(10, streak + 1)
		combo += 1
		if combo > max_combo:
			max_combo = combo
		# Scoring reads the gauge before this note fills it.
		pts = streak * 20 + (111 if gauge == GAUGE_MAX else 15)
		gauge = clampi(gauge + 1, GAUGE_MIN, GAUGE_MAX)
	elif j == Judgment.GOOD:
		streak = 0
		combo += 1
		if combo > max_combo:
			max_combo = combo
		pts = 8
	else:
		streak = 0
		combo = 0
		gauge = clampi(gauge - 1, GAUGE_MIN, GAUGE_MAX)
		pts = 0

	score = mini(SCORE_CAP, score + pts)
	if gauge > max_gauge:
		max_gauge = gauge
	return {
		"judgment": j,
		"points": pts,
		"score": score,
		"gauge": gauge,
		"combo": combo,
		"angel_lights": gauge >= GAUGE_ANGEL_THRESH,
	}


func simulate_perfect_autoplay() -> Dictionary:
	reset_play_state()
	for _n in notes:
		apply_judgment(Judgment.GREAT)
	return get_summary()


func get_summary() -> Dictionary:
	return {
		"title": song_title,
		"note_count": notes.size(),
		"lyric_count": lyrics.size(),
		"score": score,
		"gauge": gauge,
		"max_gauge": max_gauge,
		"passed": gauge >= GAUGE_ANGEL_THRESH,
		"angel_lights": gauge >= GAUGE_ANGEL_THRESH,
		"max_combo": max_combo,
		"counts": counts.duplicate(),
	}
