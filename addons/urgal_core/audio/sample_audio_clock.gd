class_name UrgalSampleAudioClock
extends RefCounted

var sample_rate: int = 44100
var units_per_second: int = 88200
var calibration_offset_sec: float = 0.0

var _playing: bool = false
var _paused: bool = false
var _paused_time_sec := 0.0
var _manual_time_sec: float = 0.0
var _use_manual_clock: bool = false
var _player: AudioStreamPlayer = null

func configure(p_sample_rate: int = 44100, p_units_per_sec: int = 88200, p_offset_sec: float = 0.0) -> void:
	sample_rate = maxi(1, p_sample_rate)
	units_per_second = maxi(1, p_units_per_sec)
	calibration_offset_sec = p_offset_sec if is_finite(p_offset_sec) else 0.0

func attach_player(player: AudioStreamPlayer) -> void:
	_player = player
	_use_manual_clock = false

func enable_manual_mode(start_sec: float = 0.0) -> void:
	_use_manual_clock = true
	_manual_time_sec = maxf(start_sec, 0.0) if is_finite(start_sec) else 0.0
	_playing = true
	_paused = false

func start() -> void:
	_playing = true
	_paused = false
	if _use_manual_clock:
		_manual_time_sec = 0.0
	elif is_instance_valid(_player):
		_player.stream_paused = false
		_player.play()

func pause() -> void:
	if not _playing or _paused:
		return
	_paused_time_sec = get_time_sec()
	_paused = true
	if not _use_manual_clock and is_instance_valid(_player):
		_player.stream_paused = true

func resume() -> void:
	_paused = false
	if not _use_manual_clock and is_instance_valid(_player):
		_player.stream_paused = false

func stop() -> void:
	_playing = false
	_paused = false
	_manual_time_sec = 0.0
	if not _use_manual_clock and is_instance_valid(_player):
		_player.stop()
		_player.stream_paused = false

func advance_manual(delta_sec: float) -> void:
	if _use_manual_clock and _playing and not _paused and is_finite(delta_sec):
		_manual_time_sec = maxf(0.0, _manual_time_sec + delta_sec)

func set_manual_time(sec: float) -> void:
	if is_finite(sec):
		_manual_time_sec = maxf(0.0, sec)
		if _use_manual_clock and _paused:
			_paused_time_sec = maxf(0.0, _manual_time_sec + calibration_offset_sec)

func get_time_sec() -> float:
	if not _playing:
		return 0.0
	if _paused:
		return _paused_time_sec
	if _use_manual_clock or not is_instance_valid(_player):
		return maxf(0.0, _manual_time_sec + calibration_offset_sec)
	var raw_pos := _player.get_playback_position()
	if not is_finite(raw_pos):
		return 0.0
	# The global driver may be mixing a different stream. Do not add
	# global mix time to an externally paused player or to its first mix.
	var mix_delta := AudioServer.get_time_since_last_mix() if raw_pos > 0.0 and not _player.stream_paused else 0.0
	var out_latency := AudioServer.get_output_latency()
	return maxf(0.0, raw_pos + (mix_delta if is_finite(mix_delta) else 0.0)
		- (out_latency if is_finite(out_latency) else 0.0) + calibration_offset_sec)

func get_sample_position() -> int:
	return int(round(get_time_sec() * float(sample_rate)))

func get_units() -> int:
	return int(round(get_time_sec() * float(units_per_second)))

func units_to_ms(units: int) -> float:
	return (float(units) / float(units_per_second)) * 1000.0

func ms_to_units(ms: float) -> int:
	return int(round((ms / 1000.0) * float(units_per_second)))
