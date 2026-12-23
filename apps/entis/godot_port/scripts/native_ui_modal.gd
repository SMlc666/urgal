extends RefCounted
## Input scope follows live original sprite instances, never page names.

const CsxHostClass = preload("res://scripts/csx_host.gd")

# Compare the original sprite instance, not matching page names or geometry.
static func accepts_input(surface: Variant, sprite: Variant) -> bool:
	if surface == null:
		return false
	while sprite != null:
		if not sprite.is_locally_input_enabled():
			return false
		if sprite == surface:
			var ancestor = sprite.parent_sprite
			while ancestor != null:
				if ancestor.has_window_exit_input_guard():
					return false
				ancestor = ancestor.parent_sprite
			return true
		sprite = sprite.parent_sprite
	return false


static func group_accepts_input(surfaces: Array, sprite: Variant) -> bool:
	for surface in surfaces:
		if accepts_input(surface, sprite):
			return true
	return false


static func subtree_has_surface(surface: Variant, sprite: Variant) -> bool:
	if surface == null:
		return false
	while surface != null:
		if surface == sprite:
			return true
		surface = surface.parent_sprite
	return false


# The authored selection command loop also handles the Story quick menu.
# Keep the loop's timed command wait while allowing its window's roots.
# A read-only observer may inspect live roots but neither retire nor pin them.
static func selection_surfaces(window: CsxHostClass.HostWindow, saved_roots: Array[WeakRef],
		receiver_forms: Array[WeakRef], remember: bool, polled: bool) -> Array[CsxHostClass.HostSprite]:
	var surfaces: Array[CsxHostClass.HostSprite] = []
	if saved_roots.is_empty():
		var roots := window.root_sprites if remember else window.peek_root_sprites()
		for root: CsxHostClass.HostSprite in roots:
			surfaces.append(root)
			if remember and polled:
				saved_roots.append(weakref(root))
	else:
		for root_ref: WeakRef in saved_roots:
			var root := root_ref.get_ref() as CsxHostClass.HostSprite
			if root != null and root.get_root_window() == window:
				surfaces.append(root)
	for form_ref: WeakRef in receiver_forms:
		var form := form_ref.get_ref() as CsxHostClass.HostSprite
		if form != null and form.get_root_window() == window and not surfaces.has(form):
			surfaces.append(form)
	return surfaces


## Record only explicit receiver ownership, not a global form or a layout guess.
static func remember_receiver_form(forms: Array[WeakRef], fields: Dictionary, sprite: CsxHostClass.HostSprite) -> void:
	for value: Variant in fields.values():
		# Original form fields can be scalar sprites or ordered arrays of panes.
		if not ((value is CsxHostClass.HostSprite and value == sprite) or (value is Array and value.has(sprite))):
			continue
		for index in range(forms.size() - 1, -1, -1):
			var form: Variant = forms[index].get_ref()
			if form == sprite:
				return
			if form == null:
				forms.remove_at(index)
		if forms.size() < 256:
			forms.append(weakref(sprite))
		return


## A method can inherit several authored sibling panels from one receiver.
## An independently created form local to a nested continuation owns only
## itself, even when that continuation shares the parent's receiver.
static func continuation_surfaces(window: CsxHostClass.HostWindow, local_ref: WeakRef,
		receiver_forms: Array[WeakRef]) -> Array[CsxHostClass.HostSprite]:
	var surfaces: Array[CsxHostClass.HostSprite] = []
	var local := local_ref.get_ref() as CsxHostClass.HostSprite if local_ref != null else null
	var local_belongs_to_receiver := local == null
	for reference in receiver_forms:
		var form := reference.get_ref() as CsxHostClass.HostSprite
		if form == null:
			continue
		local_belongs_to_receiver = local_belongs_to_receiver or form == local
		if form.get_root_window() == window:
			surfaces.append(form)
	if local_belongs_to_receiver:
		return surfaces
	surfaces.clear()
	if local != null and local.get_root_window() == window:
		surfaces.append(local)
	return surfaces


# Include the actual ordered, currently projected owner roots. A new
# popup or recycled frame/view cannot borrow the old request witness.
static func projected_root_witness(window: CsxHostClass.HostWindow, surfaces: Array[CsxHostClass.HostSprite],
		wrappers: Dictionary, canvas_owner: Node) -> PackedInt64Array:
	var bound := PackedInt64Array()
	var visible_owner := false
	for sprite in surfaces:
		if sprite.get_root_window() != window:
			return PackedInt64Array()
		var id := sprite.get_instance_id()
		var wrapper := wrappers.get(id) as Control
		if not is_instance_valid(wrapper) or not canvas_owner.is_ancestor_of(wrapper):
			return PackedInt64Array()
		var eligible := sprite.is_visible and sprite.transparency < 256 and sprite.is_effectively_input_enabled() and wrapper.is_visible_in_tree()
		visible_owner = visible_owner or eligible
		bound.append(id)
		bound.append(int(eligible))
	return bound if visible_owner else PackedInt64Array()
