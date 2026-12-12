extends RefCounted
## A view-local index cache, not a second owner of HostSprite objects.
## Save restore and scripting can edit arrays and depths in place. Validate
## actual attachment order and depth, rather than relying on a setter stamp.

const BitmapCompositor = preload("res://scripts/native_bitmap_compositor.gd")

var attachment_ids := PackedInt64Array()
var depths := PackedInt64Array()
var order: Array[int] = []


func indices_for(sprites: Array) -> Array[int]:
	var count := sprites.size()
	if attachment_ids.size() == count:
		var unchanged := true
		for index in count:
			var sprite: Object = sprites[index]
			if attachment_ids[index] != sprite.get_instance_id() or depths[index] != int(sprite.z_order):
				unchanged = false
				break
		if unchanged:
			return order
	attachment_ids.resize(count)
	depths.resize(count)
	for index in count:
		var sprite: Object = sprites[index]
		attachment_ids[index] = sprite.get_instance_id()
		depths[index] = sprite.z_order
	order = BitmapCompositor.paint_indices(sprites)
	return order
