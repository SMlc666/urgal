extends RefCounted

## Exact narrow admission for an already fully rendered hard-wait sprite
## scene. No VM scheduling changes and no claim for V1 tails, effects, masks,
## meshes, stateful targets, feedback, or currently active audio/observation.
const _RenderIR := preload("res://addons/urgal_core/render/urgal_render_ir.gd")
const HARD_DECIDE := 1 # UrgalInputObservationV1
const KEY_WAIT := 9
const MAX_EXACT_JSON := 9007199254740991
const OBS_FIELDS := ["schema","frame","scope","offers","wait_sequence","consumed",
	"consumed_wait_sequence","runtime_activity","proc_generation"]
const PLAN_FIELDS := ["schema_version","logical_size","passes"]
const PASS_FIELDS := ["clear_color","commands","name","render_target"]
const COMMAND_FIELDS := ["blend_state","depth_state","kind","pass_name","render_target",
	"scissor_rect","texture_keys","transform","uniforms"]
const TEXTURE_FIELDS := ["image_hash","image_height","image_width","mask","tex0"]
const TRANSFORM_FIELDS := ["explicit_height","explicit_width","fit","rotate","scale_x",
	"scale_y","size_mode","src_clip","x","y","z"]
const BLEND_FIELDS := ["alpha_blend","alpha_test","blend","blend_code","culling"]
const DEPTH_FIELDS := ["depth_test","depth_write"]
const UNIFORM_FIELDS := ["alpha","bright","color_add_b","color_add_g","color_add_r",
	"color_b","color_g","color_r","color_rate","dark","frame_index","mask_center_x",
	"mask_center_y","mask_mode","mask_offset_x","mask_offset_y","mesh_kind","mono",
	"reverse","sorter_layer","sorter_order","tr","wipe_fx_mode"]


static func _exact_fields(value: Variant, fields: Array) -> bool:
	if not value is Dictionary or value.size() != fields.size(): return false
	for key: String in fields:
		if not value.has(key): return false
	return true


# No implicit Variant coercion or approximate float equality. Both values
# come from the same normalized native JSON schema; compare types, complete
# dictionary keys and array order exactly.
static func _same_json(a: Variant, b: Variant, depth := 0) -> bool:
	if depth>64 or typeof(a)!=typeof(b): return false
	if a is Dictionary:
		if a.size()!=b.size(): return false
		for key: Variant in a:
			if not b.has(key) or not _same_json(a[key],b[key],depth+1): return false
		return true
	if a is Array:
		if a.size()!=b.size(): return false
		for i in a.size():
			if not _same_json(a[i],b[i],depth+1): return false
		return true
	return is_same(a,b)


# The native extension explicitly distinguishes the real offered hard wait
# from modal, animation and other activities. proc_generation == 0 is a
# genuine observed value, not missing; old ABI tails are not qualified.
static func wait_identity(raw: String, generation: int) -> Array:
	if raw.is_empty() or raw.length() > 1024: return []
	var value: Variant = _RenderIR._exact_json_numbers(JSON.parse_string(raw))
	if not _exact_fields(value,OBS_FIELDS): return []
	for key: String in OBS_FIELDS:
		if not value[key] is int or value[key] < 0 or value[key] > MAX_EXACT_JSON: return []
	if value.schema != 1 or value.frame != generation or generation <= 0 or value.scope != HARD_DECIDE \
			or value.runtime_activity != KEY_WAIT or value.offers < 1 or value.offers > 3 \
			or value.wait_sequence <= 0 or value.consumed != 0 or value.consumed_wait_sequence != 0:
		return []
	return [value.scope,value.offers,value.wait_sequence,value.runtime_activity,value.proc_generation]


static func _qualify_sprite(command: Variant, generation: int) -> bool:
	if not _exact_fields(command,COMMAND_FIELDS) or command.kind != "sprite_2d" \
			or command.pass_name != "main" or command.render_target != "swapchain": return false
	var t: Variant = command.texture_keys
	var u: Variant = command.uniforms
	var b: Variant = command.blend_state
	var d: Variant = command.depth_state
	if not _exact_fields(t,TEXTURE_FIELDS) or not _exact_fields(u,UNIFORM_FIELDS) \
			or not _exact_fields(b,BLEND_FIELDS) or not _exact_fields(d,DEPTH_FIELDS) \
			or not _exact_fields(command.transform,TRANSFORM_FIELDS) or t.mask != null \
			or not t.image_hash is String or t.image_hash.length()!=16 or t.tex0 != "img_"+t.image_hash \
			or b.blend_code!=0 or b.blend!="Normal" or d.depth_test!=false or d.depth_write!=false \
			or u.mesh_kind!="sprite_quad" or u.wipe_fx_mode!=0 or u.mask_mode!=0 \
			or not u.frame_index is int or u.frame_index!=generation:
		return false
	return true


# Qualify only a known, actually supplied native sprite texture binding.
# The shared packet comparison separately checks every descriptor's exact
# allocation identity (not merely the hash or claimed dimensions).
static func qualifies_plan(plan: Dictionary, generation: int, packet: Object) -> bool:
	if not _exact_fields(plan,PLAN_FIELDS) or plan.schema_version!=1 \
			or not plan.passes is Array or plan.passes.size()!=1 or packet==null:
		return false
	var p: Variant = plan.passes[0]
	if not _exact_fields(p,PASS_FIELDS) or p.name!="main" or p.render_target!="swapchain" \
			or not p.clear_color is Array or p.clear_color.size()!=4 \
			or not p.commands is Array or p.commands.is_empty(): return false
	for cmd: Variant in p.commands:
		if not _qualify_sprite(cmd,generation): return false
		var entry: Dictionary = packet.entry(cmd.texture_keys.tex0)
		if entry.get("native_key")!=cmd.texture_keys.tex0 \
				or entry.get("width")!=cmd.texture_keys.image_width \
				or entry.get("height")!=cmd.texture_keys.image_height: return false
	return true


# Only the native emission frame index (not consumed by the sprite packer or
# shader) may differ. Everything else, including clear, exact command order,
# affine/clip, source descriptors and material uniform values must match.
static func plans_equal(old: Dictionary, old_generation: int, next: Dictionary, generation: int) -> bool:
	if not _exact_fields(old,PLAN_FIELDS) or not _exact_fields(next,PLAN_FIELDS) \
			or generation <= old_generation or old.schema_version!=1 or next.schema_version!=1 \
			or not _same_json(old.logical_size,next.logical_size) or not old.passes is Array or old.passes.size()!=1 \
			or not next.passes is Array or next.passes.size()!=1: return false
	var a: Variant = old.passes[0]
	var b: Variant = next.passes[0]
	if not _exact_fields(a,PASS_FIELDS) or not _exact_fields(b,PASS_FIELDS) \
			or a.name!="main" or b.name!="main" or a.render_target!="swapchain" or b.render_target!="swapchain" \
			or not a.clear_color is Array or a.clear_color.size()!=4 or not _same_json(a.clear_color,b.clear_color) \
			or not a.commands is Array or not b.commands is Array or a.commands.is_empty() \
			or a.commands.size()!=b.commands.size(): return false
	for i in a.commands.size():
		var ac: Variant = a.commands[i]
		var bc: Variant = b.commands[i]
		if not _qualify_sprite(ac,old_generation) or not _qualify_sprite(bc,generation): return false
		for key: String in COMMAND_FIELDS:
			if key!="uniforms" and not _same_json(ac[key],bc[key]): return false
		for key: String in UNIFORM_FIELDS:
			if key!="frame_index" and not _same_json(ac.uniforms[key],bc.uniforms[key]): return false
	return true
