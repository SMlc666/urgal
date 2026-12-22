extends RefCounted
## One owned dialogue input's CPU text-state boundary, not pixels or GPU scanout.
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


func attach(player: KogadoHyMainPlayer, vm: SR01ScriptVM, same: Callable) -> void:
	_player = player
	_vm = vm
	_same = same
	_fb = player.framebuffer
	_renderer = player.surface_renderer
	_fb.canvas_submitted.connect(_canvas)
	_renderer.avg_cpu_submitted.connect(_projected)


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


func snapshot(ready: int) -> Dictionary:
	var duration := ready - _down
	if _down < 0 or _consume < _down or ready < _consume or duration <= 0 or duration > 60000000:
		return {}
	var phases := {"status": "unobserved"}
	if not _gap and _pending.is_empty() and _emit >= _consume and _first >= _emit and ready >= _first:
		phases = {"status": "observed", "consume_us": _consume - _down, "emit_us": _emit - _down,
			"first_text_state_cpu_us": _first - _down}
	return {"acceptance_duration_us": duration, "dialogue_phases": phases}


func detach() -> void:
	if is_instance_valid(_fb) and _fb.canvas_submitted.is_connected(_canvas):
		_fb.canvas_submitted.disconnect(_canvas)
	if _renderer != null and _renderer.avg_cpu_submitted.is_connected(_projected):
		_renderer.avg_cpu_submitted.disconnect(_projected)
	_buffer = ""
	_pending.clear()
