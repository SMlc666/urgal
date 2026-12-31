extends Control
## Godot Slider supplies input and accessibility, never the original form's art.
## The authored rail is a transparent image and is not a theme fill or progress bar.

const Host = preload("res://scripts/csx_host.gd")
var visual_state := "normal"
var column_texture: Texture2D
var knob_texture: Texture2D
var track_rect := Rect2()
var knob_rect := Rect2()
var vertical := false
var _transparent_grabber: ImageTexture
var _transparent_grabber_size := Vector2i.ZERO
var _input_rail := Rect2()
var _touch_pointer_offset := 0.0


# Keep native Range, keyboard, and drag behavior. Only replace the Godot
# theme's hit rectangle, which does not describe the authored rail and thumb.
class HorizontalInput extends HSlider:
	var pick: Callable

	func _init(pick_point: Callable) -> void:
		pick = pick_point

	func _has_point(point: Vector2) -> bool:
		return pick.is_valid() and bool(pick.call(point + position))


class VerticalInput extends VSlider:
	var pick: Callable

	func _init(pick_point: Callable) -> void:
		pick = pick_point

	func _has_point(point: Vector2) -> bool:
		return pick.is_valid() and bool(pick.call(point + position))


static func form_size(sprite: Host.HostSprite) -> Vector2:
	var is_vertical: bool = sprite.fields.get("scroll_axis", "horz") == "vert"
	var knob := sprite.fields.get("scroll_normal_bar") as Texture2D
	var column := sprite.fields.get("scroll_normal_column") as Texture2D
	var art_size := Vector2.ZERO
	if knob != null: art_size = art_size.max(Vector2(knob.get_size()))
	if column != null: art_size = art_size.max(Vector2(column.get_size()))
	if art_size == Vector2.ZERO: art_size = Vector2(18.0, 18.0)
	var measured := sprite.get_render_size()
	return Vector2(
		measured.x if measured.x > 0 else (maxf(art_size.x, 1.0) if is_vertical else maxf(art_size.x, 160.0)),
		measured.y if measured.y > 0 else (maxf(art_size.y, 160.0) if is_vertical else maxf(art_size.y, 1.0))
	)


func create_input(is_vertical: bool) -> Slider:
	var slider: Slider = VerticalInput.new(_has_authored_point) if is_vertical else HorizontalInput.new(_has_authored_point)
	var empty := StyleBoxEmpty.new()
	for name in ["slider", "grabber_area", "grabber_area_highlight", "grabber_area_disabled"]:
		slider.add_theme_stylebox_override(name, empty)
	return slider


func _has_authored_point(point: Vector2) -> bool:
	return track_rect.has_point(point) or knob_rect.has_point(point)


static func _thumb_center(rail: Rect2, diameter: Vector2i, is_vertical: bool, ratio: float) -> Vector2:
	var center := rail.get_center()
	if is_vertical:
		center.y = rail.position.y + diameter.y * 0.5 + maxf(0.0, rail.size.y - diameter.y) * ratio
	else:
		center.x = rail.position.x + diameter.x * 0.5 + maxf(0.0, rail.size.x - diameter.x) * ratio
	return center


static func _thumb_rect(center: Vector2, dimensions: Vector2) -> Rect2:
	return Rect2((center - dimensions * 0.5).round(), dimensions)


## Entis vertical positions grow down the rail; VSlider values grow up.
## This conversion is its own inverse. Do not change the Host/CSX value.
static func flip_vertical_value(value: int, maximum: int, is_vertical: bool) -> int:
	var bounded := clampi(value, 0, maximum)
	return maximum - bounded if is_vertical else bounded


## The supported Control visibility lifecycle resets Slider's private grab.
## Revoke both native drag and art when pause/modal transfer has no mouse-up.
static func cancel_drag(slider: Slider) -> void:
	if not slider.get_meta("native_drag_active", false):
		return
	slider.set_meta("native_drag_active", false)
	if slider.get_meta("native_touch_drag_active", false):
		slider.set_meta("native_touch_drag_active", false)
		return
	if slider.visible:
		slider.hide()
		slider.show()


## Godot's desktop Slider always recenters its thumb on mouse-down.
## For touch, keep the grabbed point on the authored thumb stable and
## sample the same track travel used for painting. A rail tap deliberately
## jumps to the contact. This uses the engine's one emulated pointer and
## leaves every desktop wheel, mouse, and keyboard path untouched.
func handle_touch_input(event: InputEvent, slider: Slider) -> void:
	if not event is InputEventMouse or event.device != InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		slider.accept_event()
		if not event.is_pressed() or event.is_canceled() or not slider.editable:
			cancel_drag(slider)
			return
		slider.set_meta("native_drag_active", true)
		slider.set_meta("native_touch_drag_active", true)
		# The view may keep its last published bitmap during a cooperative
		# batch. Use the same authored travel but the current Range value.
		var ratio := 1.0 - slider.ratio if vertical else slider.ratio
		var center := _thumb_center(_input_rail, _transparent_grabber_size, vertical, ratio)
		_touch_pointer_offset = 0.0
		var at: Vector2 = event.position + slider.position
		if _thumb_rect(center, knob_rect.size).has_point(at):
			_touch_pointer_offset = at.y - center.y if vertical else at.x - center.x
			return
		_set_touch_position(slider, event.position)
	elif event is InputEventMouseMotion:
		slider.accept_event()
		if slider.editable and slider.get_meta("native_touch_drag_active", false):
			_set_touch_position(slider, event.position)


func _set_touch_position(slider: Slider, local: Vector2) -> void:
	var diameter := _transparent_grabber_size.y if vertical else _transparent_grabber_size.x
	var track_length := _input_rail.size.y if vertical else _input_rail.size.x
	var travel := track_length - diameter
	if travel <= 0.0 or not local.is_finite():
		return
	var coordinate := local.y if vertical else local.x
	var ratio := clampf((coordinate - _touch_pointer_offset - float(diameter) * 0.5) / travel, 0.0, 1.0)
	# Direction is expressed in authored rail coordinates; the existing
	# slider-value adapter maps VSlider's inverted value back to the Host.
	slider.value = lerpf(slider.min_value, slider.max_value, 1.0 - ratio if vertical else ratio)


func apply(slider: Slider, sprite: Host.HostSprite, input_allowed: bool, pointer_input: bool, retiring: bool) -> void:
	vertical = sprite.fields.get("scroll_axis", "horz") == "vert"
	var axis := "vert" if vertical else "horz"
	var base_column := sprite.fields.get("scroll_normal_column") as Texture2D
	var base_knob := sprite.fields.get("scroll_normal_bar") as Texture2D
	var axis_max := maxi(0, int(sprite.fields.get("scroll_%s_range" % axis, 256)))
	var axis_pos := clampi(int(sprite.fields.get("scroll_%s_pos" % axis, 0)), 0, axis_max)
	var local_size := form_size(sprite)
	# Texture dimensions describe the painted rail. A fixed source stays
	# at authored size, centered in the viewport-independent form rectangle.
	var column_size := Vector2(base_column.get_size()).min(local_size) if base_column != null else local_size
	_input_rail = Rect2((local_size - column_size) * 0.5, column_size)
	var input_knob_size: Vector2i = base_knob.get_size() if base_knob != null else Vector2i.ONE
	# Only the axis diameter affects travel. A taller/wider thumb must
	# not inflate the native theme's cross-axis minimum and shift input.
	var proxy := input_knob_size
	if vertical:
		proxy.x = mini(proxy.x, maxi(1, floori(column_size.x)))
	else:
		proxy.y = mini(proxy.y, maxi(1, floori(column_size.y)))
	_set_transparent_grabber(slider, proxy)
	slider.position = _input_rail.position
	slider.size = _input_rail.size
	slider.min_value = 0.0
	# Range.max_value otherwise clamps the old view with value_changed,
	# which is reserved for genuine authored tracking input.
	if slider.value > axis_max:
		slider.set_value_no_signal(float(axis_max))
	slider.max_value = float(axis_max)
	slider.set_value_no_signal(float(flip_vertical_value(axis_pos, axis_max, vertical)))
	var eligible := input_allowed and not retiring and sprite.is_enabled and sprite.is_visible and sprite.transparency < 256
	if not eligible:
		cancel_drag(slider)
	slider.editable = eligible
	slider.mouse_filter = Control.MOUSE_FILTER_STOP if eligible else Control.MOUSE_FILTER_IGNORE
	slider.focus_mode = Control.FOCUS_ALL if eligible else Control.FOCUS_NONE
	var ratio := float(axis_pos) / float(axis_max) if axis_max > 0 else 0.0
	var center := _thumb_center(_input_rail, input_knob_size, vertical, ratio)
	var state := "normal"
	if not retiring and not sprite.is_enabled:
		state = "disabled"
	elif eligible:
		if bool(slider.get_meta("native_drag_active", false)):
			state = "tracking"
		elif pointer_input:
			# The normal art defines a stable hover region even if a
			# state-specific texture has a different painted size.
			var point := slider.get_local_mouse_position() + slider.position
			if _input_rail.has_point(point) or (base_knob != null and _thumb_rect(center, Vector2(input_knob_size)).has_point(point)):
				state = "focus"
		elif sprite.has_window_focus:
			state = "focus"
	var next_column := sprite.fields.get("scroll_%s_column" % state) as Texture2D
	var next_knob := sprite.fields.get("scroll_%s_bar" % state) as Texture2D
	if next_column == null: next_column = base_column
	if next_knob == null: next_knob = base_knob
	var painted_column_size := Vector2(next_column.get_size()).min(local_size) if next_column != null else column_size
	var next_track := Rect2((local_size - painted_column_size) * 0.5, painted_column_size)
	var painted_knob_size := Vector2(next_knob.get_size()) if next_knob != null else Vector2.ZERO
	var next_thumb := _thumb_rect(center, painted_knob_size)
	if visual_state != state or column_texture != next_column or knob_texture != next_knob or track_rect != next_track or knob_rect != next_thumb:
		visual_state = state
		column_texture = next_column
		knob_texture = next_knob
		track_rect = next_track
		knob_rect = next_thumb
		queue_redraw()


func _set_transparent_grabber(slider: Slider, dimensions: Vector2i) -> void:
	if _transparent_grabber != null and dimensions == _transparent_grabber_size:
		return
	_transparent_grabber_size = dimensions
	var img := Image.create_empty(dimensions.x, dimensions.y, false, Image.FORMAT_RGBA8)
	_transparent_grabber = ImageTexture.create_from_image(img)
	for name in ["grabber", "grabber_highlight", "grabber_pressed", "grabber_disabled"]:
		slider.add_theme_icon_override(name, _transparent_grabber)


func _draw() -> void:
	if column_texture != null:
		draw_texture_rect(column_texture, track_rect, false)
	if knob_texture != null:
		draw_texture(knob_texture, knob_rect.position)


func release_art() -> void:
	column_texture = null
	knob_texture = null
	knob_rect = Rect2()
	track_rect = Rect2()
	_input_rail = Rect2()
	_transparent_grabber = null
	queue_redraw()
