extends RefCounted

## Exact narrow admission for an already fully rendered manual-wait sprite
## scene. No VM scheduling changes and no claim for V1 tails, effects, masks,
## meshes, stateful targets, feedback, or currently active audio/observation.
const _RenderIR := preload("res://addons/urgal_core/render/urgal_render_ir.gd")
const HARD_DECIDE := 1 # UrgalInputObservationV1
const MESSAGE_KEY := 2 # fully revealed, independently offered manual wait
const MESSAGE_KEY_ACTIVITY := 8
const KEY_WAIT := 9
const AUDIO_OR_QUIT_FLAGS := (1<<2)|(1<<3) # UrgalStepResultV1
const MAX_EXACT_JSON := 9007199254740991
const MAX_SIGNATURE_CHARS := 2*1024*1024
const CLIP_FIELDS := ["left","top","right","bottom"]
const OBS_FIELDS := ["schema","frame","scope","offers","wait_sequence","consumed",
	"consumed_wait_sequence","runtime_activity","proc_generation"]
const PLAN_FIELDS := ["schema_version","logical_size","passes"]
const PASS_FIELDS := ["clear_color","commands","name","render_target"]
const COMMAND_FIELDS := ["blend_state","depth_state","kind","pass_name","render_target",
	"scissor_rect","texture_keys","transform","uniforms"]
const TEXTURE_FIELDS := ["image_hash","image_height","image_width","mask","tex0"]
const TRANSFORM_FIELDS := ["explicit_height","explicit_width","fit","rotate","scale_x",
	"scale_y","size_mode","src_clip","x","y","z"]
const PIVOT_TRANSFORM_FIELDS := ["explicit_height","explicit_width","fit","pivot","rotate","scale_x",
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


# The native extension distinguishes the real offered manual hard and
# fully revealed message-key waits from auto, reveal, modal and other
# activities. A message-key offer is Enter only (never a guessed pointer). proc_generation == 0 is a
# genuine observed value, not missing; old ABI tails are not qualified.
static func wait_identity(raw: String, generation: int) -> Array:
	if not _compact(raw) or raw.length() > 1024 or raw.count('":')!=OBS_FIELDS.size(): return []
	var value: Variant = _RenderIR._exact_json_numbers(JSON.parse_string(raw))
	if not _exact_fields(value,OBS_FIELDS): return []
	for key: String in OBS_FIELDS:
		if not value[key] is int or value[key] < 0 or value[key] > MAX_EXACT_JSON: return []
	if value.schema != 1 or value.frame != generation or generation <= 0 \
			or value.wait_sequence <= 0 or value.consumed != 0 or value.consumed_wait_sequence != 0:
		return []
	var hard: bool = value.scope == HARD_DECIDE and value.runtime_activity == KEY_WAIT and value.offers in [1,2,3]
	var message: bool = value.scope == MESSAGE_KEY and value.runtime_activity == MESSAGE_KEY_ACTIVITY and value.offers == 1
	if not hard and not message: return []
	return [value.scope,value.offers,value.wait_sequence,value.runtime_activity,value.proc_generation]


# The ABI step reports real mixer work. A valid visual offer alone is
# insufficient: never reuse a frame while active audio/quit is reported.
static func frame_wait_identity(raw: String, generation: int, step_flags: int) -> Array:
	if step_flags<0 or (step_flags&AUDIO_OR_QUIT_FLAGS)!=0: return []
	return wait_identity(raw,generation)


# Compact native source has only known ASCII strings, finite scalar
# values and fixed keys; no escaped key/value or whitespace is admitted.
# Combined with the complete decoded shape and total raw object-key count,
# this refuses duplicate/escaped/unrecognized keys even if JSON.parse would
# coalesce them. Never apply token normalization to arbitrary JSON text.
static func _compact(raw: String) -> bool:
	return not raw.is_empty() and raw.length()<=MAX_SIGNATURE_CHARS \
		and not raw.contains("\\") and not raw.contains(" ") and not raw.contains("\t") \
		and not raw.contains("\r") and not raw.contains("\n")


static func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _clip(value: Variant) -> bool:
	if value==null: return true
	if not _exact_fields(value,CLIP_FIELDS): return false
	for key: String in CLIP_FIELDS:
		if not value[key] is int: return false
	return true


# The native MWND glyph source uses a known explicit existing 2D pivot.
static func _qualify_transform(t: Variant) -> bool:
	if not _exact_fields(t,TRANSFORM_FIELDS) and not _exact_fields(t,PIVOT_TRANSFORM_FIELDS): return false
	if t.fit not in ["PixelRect","FullScreen"] or t.size_mode not in ["Explicit","Intrinsic"] or not _clip(t.src_clip): return false
	for field in ["explicit_height","explicit_width","rotate","scale_x","scale_y","x","y","z"]:
		if not _number(t[field]): return false
	if t.has("pivot"):
		if not t.pivot is Array or t.pivot.size()!=3 or t.pivot[2]!=0:return false
		for v: Variant in t.pivot:
			if not _number(v): return false
	return true


static func _qualify_sprite(command: Variant, generation: int) -> bool:
	if not _exact_fields(command,COMMAND_FIELDS) or command.kind != "sprite_2d" \
			or command.pass_name != "main" or command.render_target != "swapchain" \
			or not _clip(command.scissor_rect): return false
	var t: Variant = command.texture_keys
	var u: Variant = command.uniforms
	var b: Variant = command.blend_state
	var d: Variant = command.depth_state
	if not _exact_fields(t,TEXTURE_FIELDS) or not _exact_fields(u,UNIFORM_FIELDS) \
			or not _exact_fields(b,BLEND_FIELDS) or not _exact_fields(d,DEPTH_FIELDS) \
			or not _qualify_transform(command.transform) or t.mask != null \
			or not t.image_hash is String or t.image_hash.length()!=16 or t.tex0 != "img_"+t.image_hash \
			or not t.image_width is int or not t.image_height is int or t.image_width<=0 or t.image_height<=0 \
			or not b.blend_code is int or b.blend_code!=0 or b.blend!="Normal" \
			or not d.depth_test is bool or not d.depth_write is bool or d.depth_test or d.depth_write \
			or u.mesh_kind!="sprite_quad" or u.wipe_fx_mode!=0 or u.mask_mode!=0 \
			or not u.frame_index is int or u.frame_index!=generation:
		return false
	for ch: String in t.image_hash:
		if ch not in "0123456789abcdef": return false
	for field in ["alpha_blend","alpha_test","culling"]:
		if not b[field] is bool: return false
	for field: String in UNIFORM_FIELDS:
		if field!="mesh_kind" and not _number(u[field]): return false
	return true


# Return the complete known compact schema's object-key count, including
# every command and optional nested clip/pivot shape. All strings above
# have bounded known literals/hex, every other leaf is numeric/bool/null.
static func _qualified_keys(plan: Dictionary, generation: int, packet: Object) -> int:
	if not _exact_fields(plan,PLAN_FIELDS) or not plan.schema_version is int or plan.schema_version!=1 \
			or not plan.logical_size is Array or plan.logical_size.size()!=2 \
			or not plan.logical_size[0] is int or not plan.logical_size[1] is int \
			or not plan.passes is Array or plan.passes.size()!=1 or packet==null: return 0
	var p: Variant = plan.passes[0]
	if not _exact_fields(p,PASS_FIELDS) or p.name!="main" or p.render_target!="swapchain" \
			or not p.clear_color is Array or p.clear_color.size()!=4 \
			or not p.commands is Array or p.commands.is_empty(): return 0
	for v: Variant in p.clear_color:
		if not _number(v): return 0
	var keys: int=plan.size()+p.size()
	for cmd: Variant in p.commands:
		if not _qualify_sprite(cmd,generation): return 0
		var entry: Dictionary = packet.entry(cmd.texture_keys.tex0)
		if entry.get("native_key")!=cmd.texture_keys.tex0 \
				or entry.get("width")!=cmd.texture_keys.image_width \
				or entry.get("height")!=cmd.texture_keys.image_height: return 0
		keys+=cmd.size()+cmd.texture_keys.size()+cmd.uniforms.size()+cmd.transform.size()+cmd.blend_state.size()+cmd.depth_state.size()
		if cmd.scissor_rect is Dictionary: keys+=cmd.scissor_rect.size()
		if cmd.transform.src_clip is Dictionary: keys+=cmd.transform.src_clip.size()
	return keys


# Exact literal field/key/value/comma boundary from the actual native
# compact source. The accepted signature has been fully validated below;
# every other source byte must stay the same, including key order, types,
# float lexical representation and all nested fields. No hash/approximation.
static func candidate_signature(raw: String, generation: int, command_count: int) -> String:
	# Fast candidate needs only bounded exact token counts. A valid accepted
	# signature was compact-qualified below. This replacement cannot remove
	# any whitespace, escape, additional key or other malformed bytes, so
	# even a noncompact candidate cannot equal that accepted signature.
	if raw.is_empty() or raw.length()>MAX_SIGNATURE_CHARS or generation<=0 or generation>MAX_EXACT_JSON or command_count<=0:return ""
	var token := '"frame_index":%d,' % generation
	if raw.count('"frame_index":')!=command_count or raw.count(token)!=command_count: return ""
	return raw.replace(token,'"frame_index":0,')


# Slow qualification is paid only at a real physical candidate, NOT every
# retained frame. The compact strings/complete known decoded schema prove
# exactly one literal frame_index token per command's known uniforms field.
static func qualified_signature(raw: String, plan: Dictionary, generation: int, packet: Object) -> String:
	if not _compact(raw): return ""
	var keys := _qualified_keys(plan,generation,packet)
	if keys<=0 or raw.count('":')!=keys: return ""
	return candidate_signature(raw,generation,plan.passes[0].commands.size())
