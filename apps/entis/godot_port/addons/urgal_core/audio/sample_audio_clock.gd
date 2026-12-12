class_name UrgalSampleAudioClock
extends RefCounted

var sample_rate: int = 44100
var units_per_second: int = 88200
var calibration_offset_sec: float = 0.0

var _playing: bool = false
var _paused: bool = false
var _manual_time_sec: float = 0.0
var _use_manual_clock: bool = false
var _player: AudioStreamPlayer = null

func configure(p_sample_rate: int = 44100, p_units_per_sec: int = 88200, p_offset_sec: float = 0.0) -> void:
	sample_rate = maxi(1, p_sample_rate)
	units_per_second = maxi(1, p_units_per_sec)
	calibration_offset_sec = p_offset_sec

func attach_player(player: AudioStreamPlayer) -> void:
	_player = player
	_use_manual_clock = false

func enable_manual_mode(start_sec: float = 0.0) -> void:
	_use_manual_clock = true
	_manual_time_sec = start_sec
	_playing = true
	_paused = false

func start() -> void:
	_playing = true
	_paused = false
	if _use_manual_clock:
		_manual_time_sec = 0.0
	elif _player != null:
		_player.play()

func pause() -> void:
	_paused = true
	if not _use_manual_clock and _player != null:
		_player.stream_paused = true

func resume() -> void:
	_paused = false
	if not _use_manual_clock and _player != null:
		_player.stream_paused = false

func stop() -> void:
	_playing = false
	_paused = false
	_manual_time_sec = 0.0
	if not _use_manual_clock and _player != null:
		_player.stop()

func advance_manual(delta_sec: float) -> void:
	if _use_manual_clock and _playing and not _paused:
		_manual_time_sec += delta_sec

func set_manual_time(sec: float) -> void:
	_manual_time_sec = maxf(0.0, sec)

func get_time_sec() -> float:
	if not _playing:
		return 0.0
	if _use_manual_clock or _player == null:
		return maxf(0.0, _manual_time_sec + calibration_offset_sec)
	var raw_pos := _player.get_playback_position()
	var mix_delta := AudioServer.get_time_since_last_mix()
	var out_latency := AudioServer.get_output_latency()
	return maxf(0.0, raw_pos + mix_delta - out_latency + calibration_offset_sec)

func get_sample_position() -> int:
	return int(round(get_time_sec() * float(sample_rate)))

func get_units() -> int:
	return int(round(get_time_sec() * float(units_per_second)))

func units_to_ms(units: int) -> float:
	return (float(units) / float(units_per_second)) * 1000.0

func ms_to_units(ms: float) -> int:
	return int(round((ms / 1000.0) * float(units_per_second)))
