class_name UrgalAffineRdRenderer
extends RefCounted

## Actual hardware-raster affine compositor. One ordered draw list writes
## directly into a resident RGBA8 color attachment on the main graph.
## The VM/native packet remains independent of this renderer. No parallel
## software frame, intermediate framebuffer upload or ordinary readback.
const _Plan := preload("res://addons/urgal_core/render/urgal_affine_draw_plan.gd")
const _Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const _Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const _Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const _Targets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")
const _Packet := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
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
var _shader := RID()
var _pipelines: Dictionary = {}
var _bindings := _Bindings.new()
var _cache: _Cache
var _batch: _Batch
var _targets := _Targets.new()


static func _fail(message: String) -> Dictionary:
	return {"ok":false,"error":message}


func _owns() -> bool:
	return _rd != null and RenderingServer.is_on_render_thread() \
		and _rd == RenderingServer.get_rendering_device()


func initialize_resident_on_render_thread() -> Dictionary:
	if _rd != null or not RenderingServer.is_on_render_thread():
		return _fail("Affine renderer requires its main render owner")
	_rd = RenderingServer.get_rendering_device()
	if _rd == null: return _fail("No RenderingDevice main graph")
	_batch = _Batch.new(_rd,true)
	_cache = _Cache.new(_bindings)
	var target_result := _targets.initialize(_rd,false)
	if not target_result.ok or not _cache.initialize(_rd,_batch):
		dispose_rd()
		return _fail("Could not initialize shared affine device resources")
	var source := RDShaderSource.new()
	source.source_vertex = _VERTEX
	source.source_fragment = _FRAGMENT
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv == null or not spirv.compile_error_vertex.is_empty() or not spirv.compile_error_fragment.is_empty():
		var reason := "No SPIR-V" if spirv == null else spirv.compile_error_vertex + spirv.compile_error_fragment
		dispose_rd()
		return _fail("Affine hardware shader rejected: "+reason)
	_shader = _rd.shader_create_from_spirv(spirv)
	if not _shader.is_valid():
		dispose_rd()
		return _fail("Affine hardware shader unavailable")
	return {"ok":true}


func bind_native_texture_stream(source: RefCounted) -> bool:
	return _owns() and _bindings.bind_native_texture_stream(source)


func apply_native_texture_packet(packet: _Packet) -> Dictionary:
	if not _owns(): return _fail("Foreign affine device owner")
	return _bindings.apply_native_texture_packet(packet,_cache.retirement_callback())


func allocate_resident_target(size: Vector2i) -> RID:
	return _targets.allocate(size,true) if _owns() else RID()


func release_resident_target(target: RID) -> bool:
	return _owns() and _targets.release(target)


func capture_resident_async(target: RID,generation: int,callback: Callable) -> bool:
	return _owns() and _targets.capture_async(target,generation,callback)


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


func execute_resident_draw_plan(raw: Dictionary, target: RID, generation: int) -> Dictionary:
	if not _owns(): return _fail("Foreign affine device owner")
	var compiled := _Plan.compile(raw,_bindings.current_packet(),generation)
	if not compiled.ok: return compiled
	var size: Vector2i = compiled.size
	var framebuffer := _targets.framebuffer(target,size,generation)
	if not framebuffer.is_valid(): return _fail("Affine target owner or size mismatch")
	if not _batch.begin(true): return _fail("Affine batch already active")
	var draws: Array[Dictionary] = compiled.draws
	if not _batch.reserve_draw_count(draws.size()):
		_batch.finish()
		return _fail("Affine draw batch exceeds shared command budget")
	var format := _rd.framebuffer_get_format(framebuffer)
	var uniforms: Array[RID] = []
	var by_sample: Dictionary = {}
	# Resolve every real pipeline/source before the target is cleared. A
	# failure cannot publish a partially drawn image as a successful frame.
	for draw: Dictionary in draws:
		var pipeline := _pipeline_for(format,draw.blend)
		var sample_key := String(draw.key)+(":linear" if draw.linear else ":nearest")
		var uniform: RID = by_sample.get(sample_key,RID())
		if not uniform.is_valid():
			var descriptor: RDUniform = _cache.sampled_base_uniform(0,draw.key,_bindings.render_entries(),draw.linear)
			if descriptor != null:
				uniform = _rd.uniform_set_create([descriptor],_shader,0)
				if uniform.is_valid():
					uniforms.append(uniform)
					by_sample[sample_key] = uniform
		if not pipeline.is_valid() or not uniform.is_valid():
			_retire_unused_uniforms(uniforms)
			_batch.finish()
			return _fail("Affine source texture or blend pipeline unavailable")
		draw.pipeline = pipeline
		draw.uniform = uniform
	var clears := PackedColorArray([compiled.clear])
	var list := _rd.draw_list_begin(framebuffer,RenderingDevice.DRAW_CLEAR_COLOR_0,clears)
	if list <= 0:
		_retire_unused_uniforms(uniforms)
		_batch.finish()
		return _fail("Could not start owned affine render list")
	for draw: Dictionary in draws:
		_rd.draw_list_bind_render_pipeline(list,draw.pipeline)
		_rd.draw_list_bind_uniform_set(list,draw.uniform,0)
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
		_batch.finish()
		return _fail("Affine list was not retained by its command owner")
	var marked := _targets.mark_drawn(target,size,generation,_batch)
	_batch.finish()
	if not marked: return _fail("Affine native frame did not acquire a target generation")
	return {"ok":true,"texture_rid":target,"generation":generation,
		"width":size.x,"height":size.y,"batch_stats":_batch.snapshot()}


func dispose_rd() -> void:
	if not _owns(): return
	if _batch != null: _batch.finish()
	if _cache != null:
		_cache.dispose()
		_cache = null
	_bindings.reset_device_bindings()
	for pipeline: RID in _pipelines.values():
		if pipeline.is_valid(): _rd.free_rid(pipeline)
	_pipelines.clear()
	if _shader.is_valid(): _rd.free_rid(_shader)
	_shader = RID()
	_targets.dispose()
	_batch = null
	_rd = null
