# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Runtime clock and ordinary audio ownership across OS application pause.
## The MEI controller keeps separate ownership of its sample-clocked sink.

var _suspended_at := -1
var _excluded_usec := 0
var _first_frame_after_resume := -1
var _audio_holds: Array[Dictionary] = []


func is_suspended() -> bool:
	return _suspended_at >= 0


func foreground_usec(raw_usec: int) -> int:
	return maxi(0, (_suspended_at if is_suspended() else raw_usec) - _excluded_usec)


func frame_delta(delta: float, raw_usec: int) -> float:
	if _first_frame_after_resume < 0:
		return delta
	# Some backends include inactive time in the first delta. Include only
	# the foreground time since the resume notification, not any sleep debt.
	var elapsed := float(maxi(0, raw_usec - _first_frame_after_resume)) / 1_000_000.0
	_first_frame_after_resume = -1
	return minf(delta, elapsed)


func suspend(raw_usec: int, players: Array[AudioStreamPlayer]) -> bool:
	if is_suspended():
		return false
	_suspended_at = raw_usec
	for player in players:
		if not is_instance_valid(player) or not player.playing or player.stream_paused or not player.has_stream_playback():
			continue
		var playback := player.get_stream_playback()
		_audio_holds.append({"player": weakref(player), "playback": playback.get_instance_id()})
		player.stream_paused = true
	return true


func resume(raw_usec: int) -> bool:
	if not is_suspended():
		return false
	_excluded_usec += maxi(0, raw_usec - _suspended_at)
	_suspended_at = -1
	_first_frame_after_resume = raw_usec
	for entry in _audio_holds:
		var player := (entry["player"] as WeakRef).get_ref() as AudioStreamPlayer
		if player != null and player.has_stream_playback() and player.get_stream_playback().get_instance_id() == entry["playback"]:
			player.stream_paused = false
	discard_audio_holds()
	return true


func discard_audio_holds() -> void:
	# Terminal shutdown stops playback instead of reopening the mixer.
	_audio_holds.clear()
