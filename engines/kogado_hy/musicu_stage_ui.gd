class_name HyMusicuStageUI
extends Control

## Playable 7-Lane Falling-Note Rhythm UI for Kogado Musicu (640x480 stage).
## Renders 7 lanes (S/D/F/SPACE/J/K/L), 5 Angel Lights (gauge >= 40),
## Groove Gauge (0..59), score, combo, judgment banner, and synced lyrics.

signal song_finished(summary: Dictionary)

const LANE_KEYS: Array[String] = ["S", "D", "F", "SPACE", "J", "K", "L"]
const LANE_WIDTH := 48.0
const LANE_START_X := 152.0
const HIT_LINE_Y := 390.0
const SCROLL_PX_PER_SEC := 260.0

var musicu: HyMusicuController = null
var clock: UrgalSampleAudioClock = null
var audio_mgr: HyAudioManager = null
var active: bool = false
var _next_note_idx: int = 0
var _last_judgment_text: String = ""
var _current_lyric: String = ""
var _angel_lights: Array[ColorRect] = []
var _gauge_bar: ProgressBar = null
var _score_label: Label = null
var _lyric_label: Label = null


func _ready() -> void:
	custom_minimum_size = Vector2(640, 480)
	_build_hud()


func start_song(p_musicu: HyMusicuController, p_clock: UrgalSampleAudioClock, p_audio: HyAudioManager = null) -> void:
	musicu = p_musicu
	clock = p_clock
	audio_mgr = p_audio
	_next_note_idx = 0
	_last_judgment_text = ""
	_current_lyric = ""
	active = (musicu != null and clock != null)
	if active:
		musicu.reset_play_state()
		clock.start()
	_refresh_hud()
	queue_redraw()


func stop_song() -> void:
	active = false
	if clock != null:
		clock.stop()


func handle_lane_press(lane_idx: int) -> Dictionary:
	if not active or musicu == null or clock == null:
		return {}
	var now_units := clock.get_units()
	var best_idx := -1
	var best_diff := 99999999
	for i in range(_next_note_idx, mini(_next_note_idx + 24, musicu.notes.size())):
		var n: Dictionary = musicu.notes[i]
		if bool(n.get("judged", false)):
			continue
		var diff := absi(int(n["pcm_pos"]) - now_units)
		if diff < best_diff:
			best_diff = diff
			best_idx = i

	if best_idx == -1 or best_diff >= HyMusicuController.WIN_BAD:
		return {}

	var note: Dictionary = musicu.notes[best_idx]
	note["judged"] = true
	if audio_mgr != null:
		audio_mgr.trigger_keysound(String(note.get("keysound", "")))
	var j := HyMusicuController.judge_diff_units(int(note["pcm_pos"]) - now_units)
	var res := musicu.apply_judgment(j)
	_last_judgment_text = ["MISS", "BAD", "GOOD", "GREAT!"][j]
	_advance_cursor()
	_refresh_hud()
	return res


func _process(delta: float) -> void:
	if not active or musicu == null or clock == null:
		return
	clock.advance_manual(delta)
	var now_units := clock.get_units()

	# Auto-miss notes past WIN_BAD
	for i in range(_next_note_idx, musicu.notes.size()):
		var n: Dictionary = musicu.notes[i]
		if bool(n.get("judged", false)):
			continue
		if now_units - int(n["pcm_pos"]) >= HyMusicuController.WIN_BAD:
			n["judged"] = true
			musicu.apply_judgment(HyMusicuController.Judgment.MISS)
			_last_judgment_text = "MISS"
		else:
			break
	_advance_cursor()

	# Update lyric
	for l in musicu.lyrics:
		if int(l["pcm_pos"]) <= now_units:
			_current_lyric = String(l["text"])

	_refresh_hud()
	queue_redraw()

	if _next_note_idx >= musicu.notes.size():
		active = false
		song_finished.emit(musicu.get_summary())


func _advance_cursor() -> void:
	while _next_note_idx < musicu.notes.size() and bool(musicu.notes[_next_note_idx].get("judged", false)):
		_next_note_idx += 1


func _draw() -> void:
	if not active or musicu == null or clock == null:
		return
	# Draw 7 lanes & hit line
	for lane in range(7):
		var x := LANE_START_X + lane * LANE_WIDTH
		draw_rect(Rect2(x, 40, LANE_WIDTH - 2, HIT_LINE_Y - 40), Color(0.08, 0.12, 0.22, 0.72), true)
	draw_line(Vector2(LANE_START_X, HIT_LINE_Y), Vector2(LANE_START_X + 7 * LANE_WIDTH, HIT_LINE_Y), Color(0.4, 0.85, 1.0, 0.95), 3.0)

	var now_sec := clock.get_time_sec()
	for i in range(_next_note_idx, mini(_next_note_idx + 40, musicu.notes.size())):
		var n: Dictionary = musicu.notes[i]
		if bool(n.get("judged", false)):
			continue
		var dt := float(n["sec"]) - now_sec
		var y := HIT_LINE_Y - dt * SCROLL_PX_PER_SEC
		if y < 40.0 or y > HIT_LINE_Y + 30.0:
			continue
		var lane := posmod(String(n["key"]).hash(), 7)
		var x := LANE_START_X + lane * LANE_WIDTH + 3.0
		var col := Color(0.95, 0.85, 0.35) if lane == 3 else Color(0.45, 0.82, 1.0)
		draw_rect(Rect2(x, y - 6.0, LANE_WIDTH - 8.0, 12.0), col, true)


func _refresh_hud() -> void:
	if musicu == null:
		return
	if _gauge_bar != null:
		_gauge_bar.value = musicu.gauge
	var lit := musicu.gauge >= HyMusicuController.GAUGE_ANGEL_THRESH
	for a in _angel_lights:
		a.color = Color(1.0, 0.92, 0.45, 1.0) if lit else Color(0.25, 0.28, 0.35, 0.6)
	if _score_label != null:
		_score_label.text = "%s | Score: %d | Combo: %d | %s" % [musicu.song_title, musicu.score, musicu.combo, _last_judgment_text]
	if _lyric_label != null:
		_lyric_label.text = _current_lyric


func _build_hud() -> void:
	_score_label = Label.new()
	_score_label.position = Vector2(16, 8)
	add_child(_score_label)

	_gauge_bar = ProgressBar.new()
	_gauge_bar.position = Vector2(16, 36)
	_gauge_bar.size = Vector2(120, 18)
	_gauge_bar.max_value = HyMusicuController.GAUGE_MAX
	_gauge_bar.value = HyMusicuController.GAUGE_INIT
	add_child(_gauge_bar)

	for i in range(5):
		var light := ColorRect.new()
		light.position = Vector2(16 + i * 24, 62)
		light.size = Vector2(18, 18)
		light.color = Color(0.25, 0.28, 0.35, 0.6)
		add_child(light)
		_angel_lights.append(light)

	_lyric_label = Label.new()
	_lyric_label.position = Vector2(80, 430)
	_lyric_label.size = Vector2(480, 36)
	_lyric_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_lyric_label)
