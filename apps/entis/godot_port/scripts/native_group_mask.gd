extends RefCounted
## Native alpha-image scope applies to the composited sprite group, not each
## leaf separately. Group the existing CanvasItem RID without changing UI
## topology, renderer ownership, hit testing or sprite transforms.
const MATERIAL_KEY := &"entis_group_mask_material"
const SHADER: Shader = preload("res://shaders/native_group_mask.gdshader")


static func apply(node: CanvasItem, mask: Texture2D, extent: Vector2, mask_range: int, blend: int) -> void:
	var current := node.get_meta(MATERIAL_KEY, null) as ShaderMaterial if node.has_meta(MATERIAL_KEY) else null
	if mask == null or mask_range <= 0 or mask_range >= 256 or extent.x <= 0.0 or extent.y <= 0.0:
		if current != null:
			RenderingServer.canvas_item_set_canvas_group_mode(node.get_canvas_item(), RenderingServer.CANVAS_GROUP_MODE_DISABLED)
			node.material = null
			current.set_shader_parameter("alpha_image", null)
			node.remove_meta(MATERIAL_KEY)
		return
	if current == null:
		current = ShaderMaterial.new()
		current.shader = SHADER
		node.material = current
		node.set_meta(MATERIAL_KEY, current)
		RenderingServer.canvas_item_set_canvas_group_mode(node.get_canvas_item(),
			RenderingServer.CANVAS_GROUP_MODE_TRANSPARENT, 1.0, true, 0.0, false)
	current.set_shader_parameter("alpha_image", mask)
	current.set_shader_parameter("extent", extent)
	current.set_shader_parameter("mask_range", float(mask_range))
	current.set_shader_parameter("mask_blend", float(blend))
