class_name HyMusicuController
extends RefCounted

## Clean-room Kogado Musicu Rhythm Engine (Symphonic Rain).
## Derived verbatim from SR.exe Musicu (FUN_00440fd4, FUN_004410e8, FUN_00441200):
## - Clock: 88,200 units/s (44,100 Hz * 2)
## - Judgment windows: Great < 0x6E5 (20.01ms), Good < 0x1B91 (80.01ms), Bad < 0x3721 (160.01ms), else Miss
## - Groove Gauge: 0..59 (Angel Lights & Pass threshold >= 40)
## - Score: Great => streak=min(10,streak+1), pts = streak*20 + (111 if gauge==59 else 15);
##          Good  => streak=0, pts = 8;
##          Bad/Miss => streak=0, pts = 0; cap = 999,999,999

const AUDIO_UNITS_PER_SEC := 88200
const WIN_GREAT := 0x6E5    # 1765 units -> 20.01 ms
const WIN_GOOD := 0x1B91    # 7057 units -> 80.01 ms
const WIN_BAD := 0x3721     # 14113 units -> 160.01 ms
const GAUGE_MIN := 0
const GAUGE_INIT := 30
const GAUGE_MAX := 59       # 0x3B
const GAUGE_ANGEL_THRESH := 40
const SCORE_CAP := 999999999

enum Judgment { MISS = 0, BAD = 1, GOOD = 2, GREAT = 3 }

var song_title: String = ""
var notes: Array[Dictionary] = []
var lyrics: Array[Dictionary] = []

var gauge: int = GAUGE_INIT
var max_gauge: int = 0
var score: int = 0
var streak: int = 0
var combo: int = 0
var max_combo: int = 0
var counts: Dictionary = {Judgment.GREAT: 0, Judgment.GOOD: 0, Judgment.BAD: 0, Judgment.MISS: 0}


func reset_play_state() -> void:
	gauge = GAUGE_INIT
	max_gauge = GAUGE_INIT
	score = 0
	streak = 0
	combo = 0
	max_combo = 0
	counts = {Judgment.GREAT: 0, Judgment.GOOD: 0, Judgment.BAD: 0, Judgment.MISS: 0}


func load_chart_bytes(chart_bytes: PackedByteArray, meta_bytes: PackedByteArray = PackedByteArray()) -> bool:
	notes.clear()
	lyrics.clear()
	reset_play_state()

	if not meta_bytes.is_empty():
		var meta_lines := UrgalCp932Decoder.decode(meta_bytes).split("\n")
		if meta_lines.size() > 2:
			song_title = meta_lines[2].strip_edges()

	var text := UrgalCp932Decoder.decode(chart_bytes)
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var parts := line.split(",")
		if parts.size() < 4:
			continue
		var pcm_pos := int(parts[0].strip_edges())
		var sec := float(parts[1].strip_edges())
		var kind := parts[2].strip_edges()
		var arg := parts[3].strip_edges()
		if kind == "@":
			lyrics.append({"pcm_pos": pcm_pos, "sec": sec, "text": arg})
		else:
			notes.append({"pcm_pos": pcm_pos, "sec": sec, "keysound": kind, "key": arg, "judged": false})
	return not notes.is_empty()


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
		# Exact FUN_004410e8: gauge is updated BEFORE/AT scoring check in SR.exe:
		# Note: SR.exe updates gauge first (gauge = min(59, gauge + 1)), then checks gauge == 59 for +96 bonus!
		gauge = clampi(gauge + 1, GAUGE_MIN, GAUGE_MAX)
		pts = streak * 20 + (111 if gauge == GAUGE_MAX else 15)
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
