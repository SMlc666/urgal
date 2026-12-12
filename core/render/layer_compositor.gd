class_name UrgalLayerCompositor
extends Node2D

var logical_size: Vector2i = Vector2i(640, 480)
var _layers: Dictionary = {}
var _fx_overlay: ColorRect = null
var _active_shader: ShaderMaterial = null
var _fade_overlay: ColorRect = null

func configure_resolution(width: int, height: int) -> void:
	logical_size = Vector2i(maxi(1, width), maxi(1, height))
	if _fx_overlay != null:
		_fx_overlay.size = Vector2(logical_size)
	if _fade_overlay != null:
		_fade_overlay.size = Vector2(logical_size)

func ensure_layer(layer_id: String, z_index_val: int = 0) -> Sprite2D:
	if _layers.has(layer_id):
		var existing: Sprite2D = _layers[layer_id]
		existing.z_index = z_index_val
		return existing
	var sp := Sprite2D.new()
	sp.name = "Layer_" + layer_id
	sp.centered = false
	sp.z_index = z_index_val
	add_child(sp)
	_layers[layer_id] = sp
	return sp

func set_layer_image(layer_id: String, img: Image, z_index_val: int = 0, pos: Vector2 = Vector2.ZERO, alpha: float = 1.0) -> void:
	var sp := ensure_layer(layer_id, z_index_val)
	if img != null and not img.is_empty():
		sp.texture = ImageTexture.create_from_image(img)
	sp.position = pos
	sp.modulate = Color(1.0, 1.0, 1.0, clampf(alpha, 0.0, 1.0))
	sp.visible = true

func clear_layer(layer_id: String) -> void:
	if _layers.has(layer_id):
		var sp: Sprite2D = _layers[layer_id]
		sp.texture = null
		sp.visible = false

func set_layer_alpha(layer_id: String, alpha: float) -> void:
	if _layers.has(layer_id):
		var sp: Sprite2D = _layers[layer_id]
		sp.modulate.a = clampf(alpha, 0.0, 1.0)

func set_post_fx_shader(shader: Shader, params: Dictionary = {}) -> void:
	if _fx_overlay == null:
		_fx_overlay = ColorRect.new()
		_fx_overlay.name = "PostFxOverlay"
		_fx_overlay.size = Vector2(logical_size)
		_fx_overlay.color = Color(0, 0, 0, 0)
		_fx_overlay.z_index = 900
		_fx_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_fx_overlay)
	if shader == null:
		_fx_overlay.material = null
		_fx_overlay.visible = false
		_active_shader = null
		return
	var mat := ShaderMaterial.new()
	mat.shader = shader
	for k in params.keys():
		mat.set_shader_parameter(str(k), params[k])
	_fx_overlay.material = mat
	_fx_overlay.visible = true
	_active_shader = mat

func set_fade(color: Color, alpha: float) -> void:
	if _fade_overlay == null:
		_fade_overlay = ColorRect.new()
		_fade_overlay.name = "FadeOverlay"
		_fade_overlay.size = Vector2(logical_size)
		_fade_overlay.z_index = 1000
		_fade_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_fade_overlay)
	_fade_overlay.color = Color(color.r, color.g, color.b, clampf(alpha, 0.0, 1.0))
	_fade_overlay.visible = alpha > 0.001

func get_layer_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for k in _layers.keys():
		out.append(str(k))
	return out
