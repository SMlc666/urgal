class_name UrgalRdAffineExecutor
extends RefCounted

## Executes an already validated engine-neutral quad list in the caller's
## active main-device batch. Owns only its shader and pipeline cache, never
## the device, texture bindings, resident target, or submission boundary.
const _Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const _Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")

const _PARAMS := """
layout(push_constant, std430) uniform DrawParams {
	vec4 canvas;
	vec4 p01;
	vec4 p23;
	vec4 uv;
	vec4 flags;
} draw_params;
"""
const _VERTEX := """#version 450
""" + _PARAMS + """
layout(location=0) out vec2 texcoord;
layout(location=1) out float opacity;
layout(location=2) out float ignore_source_alpha;
void main() {
	// Native TL, BL, BR, TR and the same two triangles as the independent
	// standalone WGPU renderer. RD's Vulkan viewport has positive height;
	// its top is clip y=-1, not OpenGL's top.
	const int vertices[6] = int[6](0,1,2,0,2,3);
	int index = vertices[gl_VertexIndex];
	vec2 points[4] = vec2[4](draw_params.p01.xy,draw_params.p01.zw,
		draw_params.p23.xy,draw_params.p23.zw);
	vec2 corners[4] = vec2[4](draw_params.uv.xy,draw_params.uv.xw,
		draw_params.uv.zw,draw_params.uv.zy);
	gl_Position = vec4(points[index]/draw_params.canvas.xy*2.0-1.0,0.0,1.0);
	texcoord = corners[index];
	opacity = draw_params.flags.x;
	ignore_source_alpha = draw_params.flags.y;
}
"""
const _FRAGMENT := """#version 450
layout(set=0,binding=0) uniform sampler2D native_texture;
layout(location=0) in vec2 texcoord;
layout(location=1) in float opacity;
layout(location=2) in float ignore_source_alpha;
layout(location=0) out vec4 color;
void main() {
	vec4 sampled = texture(native_texture,texcoord);
	float coverage = ignore_source_alpha > 0.5 ? 1.0 : sampled.a;
	color = vec4(sampled.rgb,coverage*opacity);
}
"""

var _rd: RenderingDevice
var _cache: _Cache
var _batch: _Batch
var _cache_epoch: RefCounted
var _shader := RID()
var _pipelines: Dictionary = {}


static func _fail(message: String) -> Dictionary:
	return {"ok":false,"error":message}


func _owns_context() -> bool:
	return is_instance_valid(_rd) and RenderingServer.is_on_render_thread() \
		and _rd == RenderingServer.get_rendering_device() and _cache != null \
		and _cache_epoch != null and _cache_epoch == _cache.borrow_context(_rd,_batch)


func initialize(device: RenderingDevice, cache: _Cache, batch: _Batch) -> Dictionary:
	if _rd != null or not is_instance_valid(device) or not RenderingServer.is_on_render_thread() \
			or device != RenderingServer.get_rendering_device() or batch == null \
			or not batch.is_main_graph() or cache == null:
		return _fail("Affine executor requires the caller's exact main render owner")
	_cache_epoch = cache.borrow_context(device,batch)
	if _cache_epoch == null: return _fail("Affine executor refused a foreign texture cache")
	_rd = device
	_cache = cache
	_batch = batch
	var source := RDShaderSource.new()
	source.source_vertex = _VERTEX
	source.source_fragment = _FRAGMENT
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv == null or not spirv.compile_error_vertex.is_empty() or not spirv.compile_error_fragment.is_empty():
		var reason := "No SPIR-V" if spirv == null else spirv.compile_error_vertex + spirv.compile_error_fragment
		dispose()
		return _fail("Affine hardware shader rejected: "+reason)
	_shader = _rd.shader_create_from_spirv(spirv)
	if not _shader.is_valid():
		dispose()
		return _fail("Affine hardware shader unavailable")
	return {"ok":true}


func _pipeline_for(format: int, blend: String) -> RID:
	var key := str(format)+":"+blend
	if _pipelines.has(key): return _pipelines[key]
	var attachment := RDPipelineColorBlendStateAttachment.new()
	attachment.enable_blend = blend != "replace"
	attachment.write_r = true
	attachment.write_g = true
	attachment.write_b = true
	attachment.write_a = true
	attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
	attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.color_blend_op = RenderingDevice.BLEND_OP_ADD
	attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
	attachment.alpha_blend_op = RenderingDevice.BLEND_OP_ADD
	if blend == "additive" or blend == "subtractive":
		attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
		if blend == "subtractive": attachment.color_blend_op = RenderingDevice.BLEND_OP_REVERSE_SUBTRACT
	elif blend == "constant_interpolation":
		attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_CONSTANT_COLOR
		attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR
		attachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_CONSTANT_ALPHA
		attachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA
	var color := RDPipelineColorBlendState.new()
	color.attachments = [attachment]
	var dynamic := RenderingDevice.DYNAMIC_STATE_BLEND_CONSTANTS if blend == "constant_interpolation" else 0
	var pipeline := _rd.render_pipeline_create(_shader,format,-1,RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		RDPipelineRasterizationState.new(),RDPipelineMultisampleState.new(),
		RDPipelineDepthStencilState.new(),color,dynamic)
	if pipeline.is_valid(): _pipelines[key] = pipeline
	return pipeline


func _retire_unused_uniforms(uniforms: Array[RID]) -> void:
	# No draw list used these resources yet.
	for uniform: RID in uniforms:
		if uniform.is_valid(): _rd.free_rid(uniform)


## Caller supplies its own checked attachment and closes the batch. No
## attachment generation advances until the owner marks a recorded list.
func record(framebuffer: RID, clear: Color, draws: Array[Dictionary], textures: Dictionary) -> Dictionary:
	if not _owns_context() or not framebuffer.is_valid() or not _shader.is_valid() \
			or not _batch.owns_global_graph(_rd) or not _batch.reserve_draw_count(draws.size()):
		return _fail("Invalid affine attachment, batch owner or command budget")
	var format := _rd.framebuffer_get_format(framebuffer)
	var uniforms: Array[RID] = []
	var by_sample: Dictionary = {}
	var draw_pipelines: Array[RID] = []
	var draw_uniforms: Array[RID] = []
	# Resolve every real pipeline/source before the target is cleared. A
	# failure cannot publish a partially drawn image as a successful frame.
	for draw: Dictionary in draws:
		var pipeline := _pipeline_for(format,draw.blend)
		var sample_key := String(draw.key)+(":linear" if draw.linear else ":nearest")
		var uniform: RID = by_sample.get(sample_key,RID())
		if not uniform.is_valid():
			var descriptor: RDUniform = _cache.sampled_base_uniform(0,draw.key,textures,draw.linear)
			if descriptor != null:
				uniform = _rd.uniform_set_create([descriptor],_shader,0)
				if uniform.is_valid():
					uniforms.append(uniform)
					by_sample[sample_key] = uniform
		if not pipeline.is_valid() or not uniform.is_valid():
			_retire_unused_uniforms(uniforms)
			return _fail("Affine source texture or blend pipeline unavailable")
		draw_pipelines.append(pipeline)
		draw_uniforms.append(uniform)
	var clears := PackedColorArray([clear])
	var list := _rd.draw_list_begin(framebuffer,RenderingDevice.DRAW_CLEAR_COLOR_0,clears)
	if list <= 0:
		_retire_unused_uniforms(uniforms)
		return _fail("Could not start owned affine render list")
	for i in draws.size():
		var draw: Dictionary = draws[i]
		_rd.draw_list_bind_render_pipeline(list,draw_pipelines[i])
		_rd.draw_list_bind_uniform_set(list,draw_uniforms[i],0)
		_rd.draw_list_enable_scissor(list,Rect2(draw.scissor))
		_rd.draw_list_set_push_constant(list,draw.constants,draw.constants.size())
		if draw.blend == "constant_interpolation":
			var opacity: float = draw.opacity
			_rd.draw_list_set_blend_constants(list,Color(opacity,opacity,opacity,opacity))
		_rd.draw_list_draw(list,false,1,6)
	_rd.draw_list_end()
	if not _batch.recorded_draw_list(framebuffer,uniforms,draws.size()):
		# Main graph owns deferred deletion even after this list closed.
		_retire_unused_uniforms(uniforms)
		return _fail("Affine list was not retained by its command owner")
	return {"ok":true}


func dispose() -> void:
	if not is_instance_valid(_rd) or not RenderingServer.is_on_render_thread() \
			or _rd != RenderingServer.get_rendering_device():
		return
	for pipeline: RID in _pipelines.values():
		if pipeline.is_valid(): _rd.free_rid(pipeline)
	_pipelines.clear()
	if _shader.is_valid(): _rd.free_rid(_shader)
	_shader = RID()
	_batch = null
	_cache = null
	_cache_epoch = null
	_rd = null
