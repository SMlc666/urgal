extends RefCounted
## Give Control's layout, drawing and viewport GUI picking the same inherited
## nonorthogonal matrix. The identity inner Control keeps the surface/input
## children and their local coordinates stable; orthogonal sprites need no bridge.

const Geometry = preload("res://scripts/native_render_geometry.gd")
const CARRIER := &"native_affine_carrier"


static func carrier(view: Control) -> CanvasItem:
	var parent := view.get_parent()
	return parent as Node2D if parent is Node2D and parent.has_meta(CARRIER) else view


static func apply(view: Control, placement: Transform2D, rotation: float, scale: Vector2, pivot: Vector2,
		crossing: float, canvas_offset: Vector2 = Vector2.ZERO) -> bool:
	if not Geometry.is_invertible(placement) or not (placement.origin + canvas_offset).is_finite():
		return false
	var outer := carrier(view)
	var orthogonal := Geometry.normalized_crossing(crossing) == 90.0
	if orthogonal:
		if outer != view:
			var parent := outer.get_parent()
			var index := outer.get_index()
			view.reparent(parent, false)
			parent.remove_child(outer)
			outer.queue_free()
			parent.move_child(view, index)
		view.pivot_offset = pivot
		view.scale = scale
		view.rotation_degrees = fmod(rotation, 360.0)
		# Control's matrix adds pivot - basis*pivot to its layout position.
		view.position = placement.origin + placement.basis_xform(pivot) - pivot + canvas_offset
	else:
		var affine := outer as Node2D
		if outer == view:
			var parent := view.get_parent()
			var index := view.get_index()
			affine = Node2D.new()
			affine.name = "%sAffine" % view.name
			affine.set_meta(CARRIER, true)
			if view.has_meta("native_sprite_id"):
				affine.set_meta("native_sprite_id", view.get_meta("native_sprite_id"))
			parent.add_child(affine)
			view.reparent(affine, false)
			parent.move_child(affine, index)
			view.pivot_offset = Vector2.ZERO
			view.scale = Vector2.ONE
			view.rotation_degrees = 0.0
			view.position = Vector2.ZERO
		placement.origin += canvas_offset
		affine.transform = placement
	return true
