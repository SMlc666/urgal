extends RefCounted
## One owned dialogue input's CPU text-state boundary, not pixels or GPU scanout.
const StartPhase := preload("res://tools/runtime_compare/drivers/hy_start_phase_witness.gd")
const PRE_TEXT_PHASES := ["panel_transition", "script_timer", "stage_transition"]
var _pre_text_pairs := StartPhase.PhasePairs.new()
var _player: KogadoHyMainPlayer
var _vm: SR01ScriptVM
var _fb: UrgalFramebuffer
var _renderer: HySurfaceRenderer
var _same: Callable
var _down := -1
var _consume := -1
var _emit := -1
var _first := -1
var _emit_seq := -1
var _prefix := -1
var _buffer := ""
var _pending: Array = []
var _gap := false
var _detail_attached := false
var _previous_perf_sample := false
var _detail_gap := false
var _route_open := false
var _route_return := -1
var _authored := -1
var _detail_prefix := -1
var _logical := -1
var _interval := -1
var _voice_calls := 0
var _voice_streams := 0
var _voice_us := 0
var _voice_start := -1
var _compose := -1
var _update := -1


func attach(player: KogadoHyMainPlayer, vm: SR01ScriptVM, same: Callable) -> void:
	_player = player
	_vm = vm
	_same = same
	_fb = player.framebuffer
	_renderer = player.surface_renderer
	_fb.canvas_submitted.connect(_canvas)
	_renderer.avg_cpu_submitted.connect(_projected)
	# Existing optional owned-runtime performance callbacks. Never replace
	# a user's active probe and never change the actual script/reveal policy.
	if player.perf_probe == null:
		_detail_attached = true
		_previous_perf_sample = _fb.perf_sample
		_fb.perf_sample = true
		player.perf_probe = self


func pressed() -> void:
	_down = Time.get_ticks_usec()


func consumed() -> void:
	if _down >= 0 and _consume < 0 and _same.call():
		_consume = Time.get_ticks_usec()


func emitted(text: String) -> void:
	if _consume < 0 or _first >= 0 or text.is_empty() or not _same.call():
		return
	if _emit >= 0 or not _vm.message_buffer.ends_with(text):
		_gap = true # Do not retarget the first emission to a later one.
		return
	_emit = Time.get_ticks_usec()
	_emit_seq = _fb.perf_submit_sequence
	_buffer = _vm.message_buffer
	_prefix = _buffer.length() - text.length()
	if _detail_attached:
		_interval = _player._typewriter_interval()
		if _detail_prefix != _prefix or _authored < _consume or _authored > _emit or _voice_start >= 0:
			_detail_gap = true


func _canvas(seq: int, stamp: int, image: Image) -> void:
	if _emit < 0 or _first >= 0 or _gap:
		return
	if not _same.call() or not _pending.is_empty():
		_gap = true # A projected frame without its matching callback was lost.
		return
	if _fb.submitted_input_projection > 0:
		if image.get_size() != _fb.logical_size or seq <= _emit_seq or stamp < _emit:
			_gap = true
			return
		_pending = [seq, _fb.submitted_input_projection, stamp]


func _projected(projection: int, state: Dictionary) -> void:
	if _emit < 0 or _first >= 0 or _gap:
		return
	if not _same.call() or _pending.size() != 3 or _pending[0] != _fb.perf_submit_sequence \
			or _pending[1] != projection or projection != _fb.submitted_input_projection:
		_gap = true
		return
	var stamp: int = _pending[2]
	_pending.clear()
	if state.get("message") != _buffer or _vm.message_buffer != _buffer:
		_gap = true
		return
	# This attests the first submitted state containing a newly revealed
	# character of the emitted text. Fonts/clipping may yield no drawn ink.
	if _player.app_state == _player.AppState.AVG and not _player._menu_owns_input() \
			and not _player._page_wipe.active() and not _renderer.avg_has_capture() \
			and state.get("mes_visible") == true and state.get("manual_mes_cut") == -1 \
			and state.get("mode_switch_input") == false and state.get("novel_panel_busy") == false \
			and state.get("visible_chars") == int(_player.avg_visible_chars) \
			and int(state.get("visible_chars", -1)) > _prefix:
		_first = stamp


# These callbacks already exist in the native owned player. The independent
# consume, emission and projected-frame receipts above still prove the action.
func route_in(p: KogadoHyMainPlayer, event: InputEvent) -> void:
	if _down < 0 or _route_return >= 0:
		return
	if p == _player and _same.call() and event is InputEventMouseButton \
			and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not event.canceled:
		_route_open = true


func route_out() -> void:
	if _route_open:
		_route_return = Time.get_ticks_usec()
		_route_open = false


func accepted() -> void:
	pass # The actual wait-consumed signal, not this pre-dispatch call, is proof.


func delivery(p: KogadoHyMainPlayer) -> void:
	if p != _player or _consume < 0 or _authored >= 0 or not _same.call():
		return
	var phase := StartPhase._phase(_player, _vm)
	_pre_text_pairs.sample(Engine.get_process_frames(), Time.get_ticks_usec(),
		phase if phase in PRE_TEXT_PHASES else "unknown")


func break_capture() -> void:
	_detail_gap = true


func begin_voice(p: KogadoHyMainPlayer, _id: int) -> int:
	if p != _player or _consume < 0 or _authored >= 0 or not _same.call():
		return -1
	if _voice_calls >= 32 or _voice_start >= 0:
		_detail_gap = true
		return -1
	_voice_start = Time.get_ticks_usec()
	return _voice_start


func end_voice(start: int, returned_stream: bool) -> void:
	if start != _voice_start or start < _consume:
		_detail_gap = true
		return
	_voice_us += Time.get_ticks_usec() - start
	_voice_calls += 1
	_voice_streams += int(returned_stream)
	_voice_start = -1


func authored_text(p: KogadoHyMainPlayer, prefix: int) -> void:
	if p != _player or _consume < 0 or _first >= 0 or not _same.call():
		return
	if _authored >= 0:
		_detail_gap = true
		return
	_authored = Time.get_ticks_usec()
	_detail_prefix = prefix


func reveal(p: KogadoHyMainPlayer) -> void:
	if p == _player and _authored >= 0 and _logical < 0 and _same.call() \
			and int(p.avg_visible_chars) > _detail_prefix:
		_logical = Time.get_ticks_usec()


func submitted(p: KogadoHyMainPlayer, begin: int, before: int) -> void:
	if p != _player or _first < 0 or _compose >= 0 or not _same.call():
		return
	if _fb.perf_submit_end != _first:
		return
	if _fb.perf_submit_sequence != before + 1 or _logical < _authored \
			or begin < _logical or _fb.perf_submit_begin < begin or _first < _fb.perf_submit_begin:
		_detail_gap = true
		return
	_compose = _fb.perf_submit_begin - begin
	_update = _first - _fb.perf_submit_begin


# Only consecutive callbacks with the same known authored wait phase
# contribute; boundaries, synchronous dispatch/voice and missed samples
# remain unattributed. These are wall intervals, not CPU cost.
func _pre_text_wait() -> Dictionary:
	var span := _authored - _consume
	var pairs := _pre_text_pairs
	if span < 0 or not pairs.valid or pairs.stamp > _authored or pairs.largest_gap_us > span or pairs.skipped_pairs > 1000000:
		return {"status": "unobserved"}
	var totals := {"status": "observed", "max_callback_gap_us": pairs.largest_gap_us,
		"skipped_pairs": pairs.skipped_pairs}
	var known := 0
	for phase: String in PRE_TEXT_PHASES:
		var wall := int(pairs.wall_us.get(phase, 0))
		known += wall
		totals[phase + "_us"] = wall
	if known > span:
		return {"status": "unobserved"}
	totals["unattributed_us"] = span - known
	return totals


func _detail(ready: int) -> Dictionary:
	if not _detail_attached or _detail_gap or _route_open or not _same.call() or _player.perf_probe != self \
			or not (_consume <= _route_return and _route_return <= ready) \
			or not (_consume <= _authored and _authored <= _emit and _authored <= _logical and _logical <= _first) \
			or _interval < 0 or _interval > 30000 or _voice_start >= 0 or _voice_us > _authored - _consume \
			or _compose < 0 or _update < 0 or _compose + _update > _first - _logical:
		return {"status": "unobserved"}
	return {"status": "observed", "authored_text_us": _authored - _down,
		"dispatch_return_us": _route_return - _down, "logical_first_us": _logical - _down,
		"reveal_delay_units": _interval, "compose_us": _compose, "texture_update_call_us": _update,
		"pre_text_wait": _pre_text_wait(),
		"voice_calls": _voice_calls, "voice_streams": _voice_streams, "voice_us": _voice_us}


func snapshot(ready: int) -> Dictionary:
	var duration := ready - _down
	if _down < 0 or _consume < _down or ready < _consume or duration <= 0 or duration > 60000000:
		return {}
	var phases := {"status": "unobserved"}
	if not _gap and _pending.is_empty() and _emit >= _consume and _first >= _emit and ready >= _first:
		phases = {"status": "observed", "consume_us": _consume - _down, "emit_us": _emit - _down,
			"first_text_state_cpu_us": _first - _down, "detail": _detail(ready)}
	return {"acceptance_duration_us": duration, "dialogue_phases": phases}


func detach() -> void:
	if _detail_attached and is_instance_valid(_player) and _player.perf_probe == self:
		_player.perf_probe = null
		if is_instance_valid(_fb):
			_fb.perf_sample = _previous_perf_sample
	_detail_attached = false
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(_canvas):
		_fb.canvas_submitted.disconnect(_canvas)
	if _renderer != null and _renderer.avg_cpu_submitted.is_connected(_projected):
		_renderer.avg_cpu_submitted.disconnect(_projected)
	_buffer = ""
	_pending.clear()
