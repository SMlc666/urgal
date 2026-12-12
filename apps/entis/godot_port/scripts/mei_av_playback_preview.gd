# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Explicit opt-in A/V preview: real MEI video and the bounded PCM generator
## share one immutable native snapshot. The shipping MovieSprite is untouched.

const Audio = preload("res://scripts/mei_pcm_playback_preview.gd")
enum State { CLOSED, OPENING, PRIMING, PLAYING, SEEKING, ENDED, FAILED }
const VIDEO_DISPLAY_QUEUE_LIMIT := 48 * 1024 * 1024

var state := State.CLOSED
var fault := ""
var displayed := -1
var frames_stored := 0
var frames_declared := 0
var declared_msec := 0
var shared_encoded_bytes := 0
var audio := Audio.new()
var _view: TextureRect
var _speaker: AudioStreamPlayer
var _codec: Object
var _retiring_codec: Object
var _request := 0
var _qualified_initializers := false
var _width := 0
var _height := 0
var _source_opened := false
var _seek_target := -1
var _present_pending: Dictionary = {}
var _video_queue: Array[Dictionary] = []
var _anchor := -1
var _anchor_pixels := PackedByteArray()
var _image: Image
var _texture: ImageTexture
var _suspended := false


func open(media_view: TextureRect, speaker: AudioStreamPlayer, filename: String,
		qualified_audio_initializers := false) -> bool:
	if state != State.CLOSED or _retiring_codec != null or media_view == null or speaker == null:
		return false
	if filename.begins_with("res://"):
		fault = "Project virtual media requires the engine FileAccess/WAV path."
		return false
	var ordinary := ProjectSettings.globalize_path(filename)
	var directory := DirAccess.open(ordinary.get_base_dir()) if ordinary.is_absolute_path() and not ordinary.contains("://") else null
	if directory == null or not directory.file_exists(ordinary.get_file()):
		fault = "Packed or virtual media uses the existing bounded FileAccess/WAV path."
		return false
	if not ClassDB.class_exists("YzkCodec"):
		fault = "Native video decoder missing."
		return false
	_codec = ClassDB.instantiate("YzkCodec")
	if not _codec.has_method("create_prepared_pcm_reader"):
		fault = "The opt-in combined native reader is unavailable."
		_codec = null
		return false
	_request = int(_codec.call("queue_mei_open", ordinary, false))
	if _request <= 0:
		_set_failure("Cannot queue shared video/audio open.")
		return false
	_view = media_view
	_speaker = speaker
	_qualified_initializers = qualified_audio_initializers
	_suspended = false
	audio.autoplay_when_ready = false
	state = State.OPENING
	return true


func _finish_open() -> void:
	var result: Dictionary = _codec.call("poll_mei_open", _request)
	var status := int(result["status"])
	if status == 2:
		return
	_request = 0
	if status != 1:
		_set_failure(str(result.get("error", "Could not prepare MEI source")))
		return
	var decoded: Dictionary = result["decoded"]
	var pcm: PackedByteArray = decoded.get("audio_data", PackedByteArray())
	var source: Dictionary = _codec.call("create_prepared_pcm_reader")
	if not pcm.is_empty() or not source.get("ok", false):
		_set_failure(str(source.get("error", "The combined pipeline retained unexpected full PCM")))
		return
	shared_encoded_bytes = int(source["shared_encoded_bytes"])
	if not audio.open_prepared(_speaker, source, _qualified_initializers):
		_set_failure("Could not open the second decoder on the same snapshot")
		return
	frames_stored = int(decoded["frame_record_count"])
	frames_declared = int(decoded["frame_count"])
	declared_msec = int(decoded["duration_ms"])
	_width = int(decoded["width"])
	_height = int(decoded["height"])
	if mini(frames_stored, mini(frames_declared, declared_msec)) <= 0:
		_set_failure("Invalid video clock metadata")
		return
	_anchor = 0
	_anchor_pixels = decoded["first_frame_reference_rgba"]
	_present_pending = {"index": 0, "rgba": decoded["first_frame_rgba"]}
	_source_opened = true
	state = State.PRIMING


func request_seek(frame: int) -> bool:
	if state not in [State.PLAYING, State.SEEKING, State.ENDED] or frame < 0 or frame >= frames_stored:
		return false
	@warning_ignore("integer_division")
	var ms := frame * declared_msec / frames_declared
	@warning_ignore("integer_division")
	var sample := mini(ms * audio.rate / 1000, audio.frames)
	audio.autoplay_when_ready = false
	if not audio.request_seek(sample):
		return false
	_codec.call("cancel_mei_background")
	_request = 0
	_video_queue.clear()
	_present_pending = {}
	_seek_target = frame
	state = State.SEEKING
	return true


func tick(feed_audio: bool = true) -> void:
	if _retiring_codec != null and _retiring_codec.call("mei_background_idle"):
		_retiring_codec = null
	if state in [State.CLOSED, State.FAILED]:
		audio.tick(false)
		return
	if _suspended or state == State.ENDED:
		return
	if state == State.OPENING:
		_finish_open()
		return
	audio.tick(feed_audio)
	if audio.phase == Audio.Phase.FAILED:
		_set_failure(audio.fault)
		return
	_advance_video_queue()
	if state == State.FAILED:
		return
	if state in [State.PRIMING, State.SEEKING]:
		if not _present_pending.is_empty() and (audio.can_commit_prepared() or audio.phase == Audio.Phase.ENDED):
			if audio.phase != Audio.Phase.ENDED and not audio.commit_prepared():
				_set_failure("Could not commit prepared audio after video became ready.")
				return
			_show(_present_pending)
			_present_pending = {}
			_seek_target = -1
			audio.autoplay_when_ready = true
			state = State.PLAYING
		return
	if audio.phase == Audio.Phase.STARVED:
		return # Silence caused by backpressure cannot advance the video clock.
	var target := mini(frames_stored - 1, floori(audio.media_seconds() * 1000.0 * float(frames_declared) / float(declared_msec)))
	var next: Dictionary = {}
	while not _video_queue.is_empty() and int(_video_queue.front()["index"]) <= target:
		next = _video_queue.pop_front()
	if not next.is_empty():
		_show(next)
	if audio.phase == Audio.Phase.ENDED and displayed >= frames_stored - 1:
		state = State.ENDED


func _advance_video_queue() -> void:
	var seeking := state == State.SEEKING and _present_pending.is_empty()
	if not _source_opened or audio.rate <= 0 or (state == State.SEEKING and not seeking):
		return
	if _request == 0:
		if not seeking and (_video_queue.size() > 4 or _anchor >= frames_stored - 1):
			return
		var position := _seek_target if seeking else _anchor
		var audio_extra := maxi(0, audio.decoder_reserved_bytes - shared_encoded_bytes)
		# Charge the audio-exclusive scratch and engine PCM ring, then retained
		# image/texture/queue surfaces. The native source is counted once.
		var retained := audio_extra + audio.sink.accounted_ring_bytes() + _width * _height * 4 * (4 + _video_queue.size())
		_request = int(_codec.call("queue_mei_background", PackedByteArray(), position,
			PackedByteArray() if seeking else _anchor_pixels, 0, seeking, VIDEO_DISPLAY_QUEUE_LIMIT, retained))
		if _request < 0:
			_set_failure("The combined audio/video reservation or seek could not be admitted.")
		return
	if not seeking and not _video_queue.is_empty():
		return # At most one staged native group plus one active Godot group.
	var group: Dictionary = _codec.call("poll_mei_background", _request)
	var status := int(group["status"])
	if status == 2:
		return
	_request = 0
	if status != 1:
		_set_failure(str(group.get("error", "Unexpected EOF before the last stored movie frame")))
		return
	_anchor = int(group["anchor_index"])
	_anchor_pixels = group["anchor_rgba"]
	var available: Array[Dictionary] = group["frames"]
	if seeking:
		if available.is_empty() or int(available.front()["index"]) != _seek_target:
			_set_failure("Asynchronous codec returned a different target than the selected seek.")
			return
		_present_pending = available.pop_front()
	_video_queue = available


func _show(frame: Dictionary) -> void:
	var pixels: PackedByteArray = frame["rgba"]
	if _image == null:
		_image = Image.create_from_data(_width, _height, false, Image.FORMAT_RGBA8, pixels)
		_texture = ImageTexture.create_from_image(_image)
		_view.texture = _texture
	else:
		_image.set_data(_width, _height, false, Image.FORMAT_RGBA8, pixels)
		_texture.update(_image)
	displayed = int(frame["index"])


func pause_application() -> void:
	if not _suspended:
		_suspended = true
		audio.pause_application()


func resume_application() -> void:
	if _suspended:
		_suspended = false
		audio.resume_application()


func close() -> void:
	audio.close()
	if _codec != null:
		_codec.call("cancel_mei_background")
		if not _codec.call("mei_background_idle"):
			_retiring_codec = _codec
	_codec = null
	_request = 0
	_anchor = -1
	_anchor_pixels = PackedByteArray()
	_source_opened = false
	_seek_target = -1
	_video_queue.clear()
	_present_pending = {}
	if _view != null and _view.texture == _texture:
		_view.texture = null
	_view = null
	_speaker = null
	_texture = null
	_image = null
	displayed = -1
	state = State.CLOSED


func _set_failure(reason: String) -> void:
	fault = reason
	close()
	state = State.FAILED
