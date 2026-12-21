extends Control
## Separate touch strip below the untouched game framebuffer. Deliver only
## touch-down (not emulated mouse clicks); each finger has its own event.
signal key_pressed(glyph: String)
const ROWS := ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"]
var _held := {}


func _ready() -> void:
	# The overlay stays active to handle resume, but its touch strip must not.
	process_mode = PROCESS_MODE_PAUSABLE
	visibility_changed.connect(_clear)


func _clear() -> void:
	_held.clear()
	queue_redraw()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_PAUSED,
			NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		_clear()


func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventScreenTouch:
		return
	var touch := event as InputEventScreenTouch
	if not touch.pressed or touch.canceled:
		if _held.erase(touch.index):
			queue_redraw()
		return
	if not get_global_rect().has_point(touch.position) or _held.has(touch.index):
		return
	var cell := Vector2i((touch.position - global_position) / size * Vector2(10, 3))
	var glyph: String = ROWS[clampi(cell.y, 0, 2)][clampi(cell.x, 0, 9)]
	_held[touch.index] = glyph
	get_viewport().set_input_as_handled()
	key_pressed.emit(glyph)
	queue_redraw()


func _draw() -> void:
	var step := size / Vector2(10, 3)
	var font := get_theme_default_font()
	var pixels := clampi(int(step.y * 0.46), 16, 38)
	for row in 3:
		for col in 10:
			var glyph: String = ROWS[row][col]
			var pos := Vector2(col, row) * step
			draw_rect(Rect2(pos, step).grow(-2), Color("#478274") if glyph in _held.values() else Color("#173c37"))
			var baseline := (step.y + font.get_ascent(pixels) - font.get_descent(pixels)) * 0.5
			draw_string(font, pos + Vector2(0, baseline), glyph.to_upper(), HORIZONTAL_ALIGNMENT_CENTER, step.x, pixels, Color("#f7f5ed"))
