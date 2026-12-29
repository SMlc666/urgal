extends RefCounted
## A projected button's input eligibility and its authored frame are independent.
## Godot's disabled flag is only a delivery gate; select its art explicitly.

const Host = preload("res://scripts/csx_host.gd")


# Participate in GUI picking, not just the pressed handler, so a miss on
# a transparent pixel allows an underlying control to receive the pointer.
class ProjectedInput extends TextureButton:
	var sprite_ref: WeakRef
	var _waiting_physical_release := false
	var _physical_touch_index := -1
	var _physical_accept_sources: Array[InputEvent] = []
	var _ordinary_release_finishing := false

	func _init() -> void:
		button_up.connect(_finish_ordinary_release)

	func _finish_ordinary_release() -> void:
		if _ordinary_release_finishing:
			# BaseButton has completed its real release and emitted its own
			# button_up. Retire every component of the finished gesture,
			# including a raw touch left behind by an emulated release.
			cancel_pending_press()

	func _matching_accept_source(event: InputEvent) -> int:
		for i in range(_physical_accept_sources.size()):
			var source := _physical_accept_sources[i]
			if source.device != event.device:
				continue
			if source is InputEventKey and event is InputEventKey and source.physical_keycode != 0 and event.physical_keycode != 0:
				if source.physical_keycode == event.physical_keycode and source.location == event.location:
					return i
			elif source.is_match(event, false):
				return i
		return -1

	# Godot calls this virtual for ordinary GUI input, but deliberately
	# skips it for Viewport's DEVICE_ID_INTERNAL synthetic release.
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			if event.button_index != MOUSE_BUTTON_LEFT:
				return
		elif event is InputEventScreenTouch:
			if event.device == InputEvent.DEVICE_ID_EMULATION:
				return
			if event.pressed:
				if _physical_touch_index >= 0:
					return
				_physical_touch_index = event.index
			elif _physical_touch_index != event.index:
				return
			else:
				_physical_touch_index = -1
		elif not event.is_action("ui_accept", true) or event.is_echo():
			return
		if not event is InputEventScreenTouch:
			var match_index := _matching_accept_source(event)
			if event.is_pressed():
				if match_index < 0:
					_physical_accept_sources.append(event.duplicate())
			elif match_index < 0:
				# A retired mouse or keyboard release must not consume a
				# new contact's native press attempt. Genuine mixed input
				# still owns both of its current physical source edges.
				if is_pressed():
					accept_event()
				return
			else:
				_physical_accept_sources.remove_at(match_index)
		_waiting_physical_release = event.is_pressed()
		_ordinary_release_finishing = not event.is_pressed()

	func _notification(what: int) -> void:
		# Native BaseButton's hide/exit lifecycle always retires its raw
		# contact. Keep the physical-release gate on the same lifetime.
		if what == NOTIFICATION_EXIT_TREE or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()):
			_waiting_physical_release = false
			_physical_touch_index = -1
			_physical_accept_sources.clear()
			_ordinary_release_finishing = false
		elif what == NOTIFICATION_FOCUS_EXIT:
			# A real authored/keyboard focus transfer ends the existing
			# press too, even if the same visible button is focused again.
			# Do not restore focus to the button that just lost it.
			cancel_pending_press(false)

	func admits_activation() -> bool:
		# Native BaseButton emits pressed before clearing its press
		# attempt. An ordinary release clears our gate first. Independent
		# accessibility/programmatic activations do not need a GUI press.
		var admitted := action_mode == BaseButton.ACTION_MODE_BUTTON_PRESS or not is_pressed() or not _waiting_physical_release
		_waiting_physical_release = false
		return admitted

	func _has_point(point: Vector2) -> bool:
		var sprite := sprite_ref.get_ref() as Host.HostSprite if sprite_ref != null else null
		return sprite != null and sprite.accepts_projected_button_pointer(point, size)

	# Godot BaseButton's focus-exit lifecycle retires press_attempt and
	# touch_index, without releasing the actual Window focus owner. The
	# engine's application-level focus loss need not emit that lifecycle.
	func cancel_pending_press(preserve_focus := true) -> void:
		var retired_touch := _physical_touch_index >= 0
		_waiting_physical_release = false
		_physical_touch_index = -1
		_physical_accept_sources.clear()
		_ordinary_release_finishing = false
		var held := not disabled and is_pressed()
		if not is_inside_tree() or (not held and not retired_touch):
			return
		var was_blocking := is_blocking_signals()
		set_block_signals(true)
		if held:
			notification(NOTIFICATION_FOCUS_EXIT)
		elif retired_touch and is_visible_in_tree():
			# A synthetic mouse release may already have cleared the
			# native press attempt but left its raw touch index. Focus
			# exit clears that index only when a press is still active;
			# the supported visibility lifecycle always retires it.
			var focused := has_focus()
			hide()
			show()
			if preserve_focus and focused and not disabled and focus_mode != Control.FOCUS_NONE:
				grab_focus()
		set_block_signals(was_blocking)


static func _fallback(preferred: Texture2D, fallback: Texture2D) -> Texture2D:
	return preferred if preferred != null else fallback


static func apply(view: TextureButton, sprite: Host.HostSprite, input_allowed: bool, pointer_input: bool) -> void:
	var checked := sprite.is_button_checked()
	var normal := _fallback(sprite.btn_normal_tex, sprite.texture)
	var focus := _fallback(sprite.btn_focus_tex, normal)
	var pushed := _fallback(sprite.btn_pushed_tex, focus)
	var pushed_focus := _fallback(sprite.button_extra_textures.get("pushed_focus"), pushed)
	var active := _fallback(sprite.button_extra_textures.get("active_pushed"), pushed_focus)
	var authored_disabled := not sprite.is_enabled or sprite.btn_state == "disabled"
	var disabled_art := _fallback(sprite.button_extra_textures.get("push_disabled"), pushed) if checked else _fallback(sprite.btn_disabled_tex, normal)
	var base := pushed if checked else normal
	var hover := pushed_focus if checked else focus
	var eligible := input_allowed and not authored_disabled and sprite.transparency < 256
	var has_focus := (sprite.has_window_focus and not pointer_input) or sprite.btn_state == "focus"
	view.texture_normal = hover if eligible and has_focus else base
	view.texture_hover = hover
	view.texture_pressed = active
	view.texture_disabled = disabled_art if authored_disabled else base
	if not eligible and not view.disabled and view is ProjectedInput:
		# set_disabled drops press_attempt but not the native touch index.
		# Retire the physical lifetime before it drops that ownership.
		(view as ProjectedInput).cancel_pending_press()
	view.disabled = not eligible
	view.mouse_filter = Control.MOUSE_FILTER_STOP if eligible else Control.MOUSE_FILTER_IGNORE
	view.focus_mode = Control.FOCUS_ALL if eligible else Control.FOCUS_NONE
