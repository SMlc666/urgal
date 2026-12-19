class_name UrgalMobileOverlay
extends Control

## Optional engine-owned mobile controls. Applications may reserve safe
## space for an overlay; the engine alone translates its gestures.
signal layout_changed


func adjust_game_bounds(bounds: Rect2) -> Rect2:
	return bounds


func platform_event(_what: int) -> void:
	pass


func retire() -> void:
	pass
