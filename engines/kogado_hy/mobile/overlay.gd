extends UrgalMobileOverlay

const Keys := preload("res://engines/kogado_hy/mobile/rhythm_keys.gd")
const Recovery := preload("res://engines/kogado_hy/mobile/rhythm_recovery.gd")
const State := KogadoHyMainPlayer.AppState

var keys := Keys.new()
var recovery := Recovery.new()
var _player: KogadoHyMainPlayer
var _engine: UrgalEngine
var _perf: Variant
var _paused_here := false
var _was_rhythm := false


func bind_player(player: KogadoHyMainPlayer, engine: UrgalEngine, perf: Variant) -> void:
	_player = player
	_engine = engine
	_perf = perf
	if _perf != null:
		_perf.bind_player(player)


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	process_mode = PROCESS_MODE_ALWAYS
	keys.hide()
	keys.key_pressed.connect(_send_key)
	add_child(keys)
	add_child(recovery)
	recovery.chosen.connect(_recover)


func _process(_delta: float) -> void:
	var player := _active_player()
	var rhythm := player != null and player.app_state == State.MUSICU
	recovery.sync(player if rhythm else null)
	keys.visible = rhythm and not recovery.visible and not player._performance.pending
	if rhythm != _was_rhythm:
		_was_rhythm = rhythm
		layout_changed.emit()


func adjust_game_bounds(bounds: Rect2) -> Rect2:
	if not _was_rhythm:
		return bounds
	var height := minf(252, bounds.size.y * 0.37)
	bounds.size.y -= height
	keys.position = Vector2(bounds.position.x, bounds.end.y)
	keys.size = Vector2(bounds.size.x, height)
	recovery.position = keys.position
	recovery.size = keys.size
	return bounds


func _active_player() -> KogadoHyMainPlayer:
	return _player if is_instance_valid(_player) and _engine.get_player() == _player else null


func _recover(retry: bool, owner: int, request: int) -> void:
	var player := _active_player()
	if player == null or _paused_here or player.get_instance_id() != owner or player.app_state != State.MUSICU:
		return
	if player._performance._request != request or player._performance.pending or player._performance.error.is_empty():
		return
	player._performance.recover(retry)


func _send_key(glyph: String) -> void:
	var player := _active_player()
	if player == null or _paused_here or player.app_state != State.MUSICU:
		return
	var event := InputEventKey.new()
	event.pressed = true
	event.unicode = glyph.unicode_at(0)
	player._input(event)


func platform_event(what: int) -> void:
	var player := _active_player()
	if player == null:
		return
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if player.app_state == State.TITLE and player.title_modal.is_empty():
			_engine.request_close()
		else:
			var back := InputEventKey.new()
			back.keycode = KEY_ESCAPE
			back.pressed = true
			player._input(back)
	elif what == NOTIFICATION_APPLICATION_PAUSED and not get_tree().paused:
		_paused_here = true
		get_tree().paused = true
	elif what == NOTIFICATION_APPLICATION_RESUMED and _paused_here:
		_paused_here = false
		get_tree().paused = false


func retire() -> void:
	if _perf != null:
		_perf.returned()
	if _paused_here:
		get_tree().paused = false
		_paused_here = false
	keys.hide()
	recovery.hide()
	_player = null
	_engine = null
