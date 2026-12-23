extends RefCounted

## One native desktop window's temporary presentation, owned by the
## application host, not an embedded engine or a saved game setting.
var _window: Window
var _restore_mode := Window.MODE_WINDOWED
var _windowed_mode := Window.MODE_WINDOWED


static func x11_root(owner: Control) -> Window:
	# Only support the native X11 root here. Editor embedding and compositors
	# with other mode/restore semantics must not be forced through this path.
	if DisplayServer.get_name() != "X11" or Engine.is_embedded_in_editor() or not owner.is_inside_tree():
		return null
	var window := owner.get_tree().root
	return window if owner.get_viewport() == window and not window.is_embedded() else null


func select(window: Window, fullscreen: bool) -> void:
	if window == null or (_window != null and _window != window):
		return
	var current := window.mode
	if current == Window.MODE_MINIMIZED:
		return
	var is_full := current in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]
	if is_full == fullscreen:
		return # Maximized is already Window; exclusive is already Full.
	if _window == null:
		_window = window
		_restore_mode = current
	if not is_full:
		_windowed_mode = current
	# EWMH owns the normal window geometry. Never resize or reposition from
	# a fullscreen/maximized rectangle while the WM is changing state.
	window.mode = Window.MODE_FULLSCREEN if fullscreen else _windowed_mode


func restore() -> void:
	var window := _window
	var prior := _restore_mode
	_window = null
	_restore_mode = Window.MODE_WINDOWED
	_windowed_mode = Window.MODE_WINDOWED
	if is_instance_valid(window) and window.mode != prior:
		window.mode = prior
