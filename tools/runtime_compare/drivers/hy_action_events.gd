extends RefCounted
## One ordinary owned gesture, independently sealed by its receiver + settlement.
## No text, paths, image bytes or samples cross the wire. A CPU digest is not
## a GPU frame, and visible character counts are not proof of drawn glyph ink.
const MAX_ROWS := 96
const MAX_US := 60_000_000
const TRANSITIONS := ["page", "stage", "title_entry", "title_return", "performance_wait"]
var _p: KogadoHyMainPlayer
var _same: Callable
var _fb: UrgalFramebuffer
var _audio: HyAudioManager
var _vm: SR01ScriptVM
var _renderer: HySurfaceRenderer
var _anchor := -1
var _seq := -1
var _rows: Array[Dictionary] = []
var _bad := false
var _audio_unknown := false
var _starts_only := false
var _opened := -1
var _frame := {}
var _frame_at := -1
var _transition := []
var _transition_digests := [[], [], [], [], []]
var _occurrence := 0
var _visible := -1
var _message := ""


func attach(player: KogadoHyMainPlayer, same: Callable, starts_only := false) -> void:
	_p = player
	_same = same
	_fb = player.framebuffer
	_audio = player.audio_mgr
	_vm = player.engine.vm
	_renderer = player.surface_renderer
	_starts_only = starts_only
	_opened = Time.get_ticks_usec()
	if _starts_only:
		_audio.playback_submitted.connect(_started)
		return # The enclosing action still independently seals its real CPU successor.
	_fb.canvas_submitted.connect(_canvas)
	_audio.playback_submitted.connect(_started)
	_vm.dialogue_emitted.connect(_emitted)
	_renderer.avg_cpu_submitted.connect(_projected)
	_bgm_slot("before")


func _append(event: String, fields: Dictionary, stamp: int) -> void:
	if _bad or (_starts_only and _audio_unknown):
		return
	# Pre-consume cues are ordered, but not given fabricated negative times.
	var elapsed := 0 if _anchor < 0 else stamp - _anchor
	if not _same.call() or elapsed < 0 or elapsed > MAX_US or (_starts_only and stamp - _opened > MAX_US):
		_bad = true
		return
	if _rows.size() >= MAX_ROWS - 1:
		if _starts_only:
			_audio_unknown = true
		else:
			_bad = true
		return
	_rows.append({"event": event, "fields": fields, "t_us": elapsed})


func _source(channel: String, path: String) -> String:
	var base := path.get_file().get_basename().to_lower()
	if channel == "ui_se":
		return base if base.begins_with("sysse") and base.is_valid_identifier() and base.length() <= 24 else ""
	if channel != "bgm":
		return ""
	if base.begins_with("track") and base.substr(5).is_valid_int() and base.length() in [7, 8]:
		var id := base.substr(5).to_int()
		if id >= 0 and id <= 255 and _p.engine.profile != null \
				and path == _p.engine.profile.resolve_bgm_file_path(_p.engine.game_dir, id):
			return "track%02d" % id
	if not path.is_empty() and base == "song" and path == _p._performance._path and _p.musicu_song_code.begins_with("SR"):
		var code: String = _p.musicu_song_code
		if code.length() == 4 and code.substr(2).is_valid_int() and int(code.substr(2)) in range(1, 21):
			return "song_" + code.to_lower()
	return ""


func _bgm_slot(phase: String) -> void:
	var slot := _audio.bgm_player
	var identity := "none"
	if slot != null and slot.playing and slot.stream != null:
		identity = _source("bgm", _audio.last_bgm_path)
	elif slot == null or slot.playing or _audio.owns_title_bgm():
		identity = "" # No qualified current slot, not observed silence.
	if identity.is_empty():
		_bad = true
	else:
		_append("hy.audio.bgm_slot", {"phase": phase, "source": identity}, Time.get_ticks_usec())


func _started(channel: String, path: String) -> void:
	var identity := _source(channel, path)
	if identity.is_empty() or (_starts_only and channel == "bgm" and not identity.begins_with("track")):
		if _starts_only and _same.call():
			_audio_unknown = true
		else:
			_bad = true
		return
	_append("hy.audio.started", {"channel": channel, "source": identity,
		"phase": "before" if _anchor < 0 else "after"}, Time.get_ticks_usec())


func accepted() -> void:
	if _anchor >= 0 or not _same.call():
		_bad = true
		return
	_anchor = Time.get_ticks_usec()
	_seq = _fb.perf_submit_sequence
	if _starts_only:
		return
	_transition = _transition_flags()
	if true in _transition:
		_bad = true # A pre-existing transition cannot anchor a fresh episode.


func _transition_flags() -> Array:
	return [_p._page_wipe.active(), _renderer.is_transition_active(),
		_p.app_state == _p.AppState.TITLE_ENTRY, _p.app_state == _p.AppState.TITLE_RETURN,
		_p.app_state == _p.AppState.MUSICU and _p._performance.pending]


func _emitted(_speaker: String, text: String) -> void:
	if _anchor < 0 or not _same.call() or text.is_empty() or not _vm.message_buffer.ends_with(text):
		_bad = true
		return
	if _occurrence > 0 and _visible != _message.length():
		_bad = true
	_occurrence += 1
	_message = _vm.message_buffer
	_visible = -1


func _canvas(seq: int, stamp: int, image: Image) -> void:
	if _anchor < 0 or _bad:
		return
	if not _same.call() or seq != _seq + 1 or seq != _fb.perf_submit_sequence or stamp < _anchor \
			or stamp - _anchor > MAX_US or image == null or image.get_size() != _fb.logical_size \
			or image.get_format() != Image.FORMAT_RGBA8:
		_bad = true
		return
	_seq = seq
	var current := _transition_flags()
	for i in TRANSITIONS.size():
		if current[i] != _transition[i]:
			_append("hy.transition.cpu", {"kind": TRANSITIONS[i], "active": current[i]}, stamp)
			_transition_digests[i].clear()
	_transition = current
	# Compute inside the real borrowed-image callback, never from a later redraw.
	var digest := HashingContext.new()
	if digest.start(HashingContext.HASH_SHA256) != OK or digest.update(image.get_data()) != OK:
		_bad = true
		return
	var identity := digest.finish().hex_encode()
	for i in TRANSITIONS.size():
		var seen: Array = _transition_digests[i]
		if current[i] and seen.size() < 3 and identity not in seen:
			seen.append(identity)
			if seen.size() == 3:
				# Actual different submitted pixels while this supervisor owns
				# the frame. Not proof of its specific operator or completion.
				_append("hy.transition.motion", {"kind": TRANSITIONS[i]}, stamp)
	_frame = {"event": "hy.frame.cpu", "t_us": stamp - _anchor,
		"fields": {"width": image.get_width(), "height": image.get_height(), "sha256": identity}}
	_frame_at = _rows.size()


func _projected(projection: int, state: Dictionary) -> void:
	if _anchor < 0 or _occurrence == 0 or _bad:
		return
	if not _same.call() or _seq != _fb.perf_submit_sequence or _frame.is_empty() \
			or projection != _fb.submitted_input_projection or state.get("message") != _message \
			or state.get("mes_visible") != true or state.get("manual_mes_cut") != -1:
		_bad = true
		return
	var count: int = state.get("visible_chars", -1)
	if count < 0 or count > _message.length() or count < _visible:
		_bad = true
	elif count != _visible:
		_visible = count
		_append("hy.text.projected", {"occurrence": _occurrence, "visible": count,
			"total": _message.length()}, _anchor + int(_frame.t_us))


func finish(sequence: int) -> Dictionary:
	if _starts_only:
		if _bad or _anchor < 0 or not _same.call() or Time.get_ticks_usec() - _opened > MAX_US \
				or sequence <= _seq or sequence != _fb.perf_submit_sequence:
			return {"status": "incomplete"}
		# This same-session receiver and new exact CPU submission close the
		# semantic gesture independently. A failed symbolic audio projection
		# is not observed silence and cannot supply partial START rows.
		if _audio_unknown:
			return {"status": "unverified"}
		return {"status": "observed", "starts": _rows.map(func(row: Dictionary): return row.fields)}
	_bgm_slot("after")
	var elapsed := Time.get_ticks_usec() - _anchor
	if _bad or _anchor < 0 or elapsed < 0 or elapsed > MAX_US or sequence != _seq \
			or _frame.is_empty() or _seq != _fb.perf_submit_sequence \
			or (_occurrence > 0 and _visible != _message.length()):
		return {"status": "incomplete"}
	_rows.insert(_frame_at, _frame)
	return {"status": "observed", "events": _rows, "settled_us": elapsed}


func detach() -> void:
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(_canvas):
		_fb.canvas_submitted.disconnect(_canvas)
	if is_instance_valid(_audio) and _audio.playback_submitted.is_connected(_started):
		_audio.playback_submitted.disconnect(_started)
	if _vm != null and _vm.dialogue_emitted.is_connected(_emitted):
		_vm.dialogue_emitted.disconnect(_emitted)
	if _renderer != null and _renderer.avg_cpu_submitted.is_connected(_projected):
		_renderer.avg_cpu_submitted.disconnect(_projected)
	_same = Callable()
	_message = ""
