class_name UrgalAffineDrawPlan
extends RefCounted

## Neutral, ordered affine bitmap plan. The native engine supplies the
## recovered blend/geometry; this compiler validates it, never reconstructs
## a scene from strings or assumes unknown selectors are alpha blending.
const _Packet := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const _Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const SCHEMA := "urgal.render.affine.v1"
const BLENDS := ["replace", "source_over", "additive", "subtractive", "constant_interpolation", "legacy_rgb_alpha7", "legacy_rgbx_arithmetic", "legacy_rgbx_copy_interpolation", "legacy_rgbx_fade", "legacy_rgbx_mask_channel", "legacy_rgbx_transition", "legacy_rgbx_masked", "legacy_rgbx_sprite_mask", "legacy_rgbx_binary_argb_gate"]


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _number(value: Variant, minimum := -1.0e8, maximum := 1.0e8) -> bool:
	return (value is float or value is int) and is_finite(float(value)) \
		and float(value) >= minimum and float(value) <= maximum


static func _int(value: Variant, minimum: int, maximum: int) -> bool:
	return _number(value, float(minimum), float(maximum)) and float(value) == floorf(float(value))


static func _vec(value: Variant, count: int, minimum := -1.0e8, maximum := 1.0e8) -> bool:
	if not value is Array or value.size() != count: return false
	for component in value:
		if not _number(component, minimum, maximum): return false
	return true


static func _decimal(value: Variant) -> bool:
	if not value is String or value.is_empty() or value.length() > 20 or value == "0": return false
	for character: String in value:
		if character < "0" or character > "9": return false
	return value[0] != "0"


static func _feedback_epoch(value:Variant)->bool:
	return _decimal(value) and (value.length()<20 or value<="18446744073709551615")


static func _content_key(value: Variant) -> bool:
	if not value is String or value.length() != 20 or not value.begins_with("img_"): return false
	for character: String in value.substr(4):
		if not character in "0123456789abcdef": return false
	return true


## Integer dimensions needed by the shared scene/render-owner handoff.
## JSON's numeric representation is not itself proof of an integer.
static func prepare_handoff(raw: Variant, expected_generation: int) -> Dictionary:
	if not raw is Dictionary or raw.get("schema") != SCHEMA \
			or expected_generation <= 0 or not _int(raw.get("frame_index"), 1, 9007199254740991) \
			or int(raw.frame_index) != expected_generation \
			or not _int(raw.get("logical_width"),1,8192) \
			or not _int(raw.get("logical_height"),1,8192) \
			or not _decimal(raw.get("sequence")) or not _decimal(raw.get("stream")) \
			or not raw.get("commands") is Array or raw.commands.is_empty() \
			or raw.commands.size() > _Batch.MAX_COMMANDS + 1:
		return _fail("Unowned or unsupported affine native frame")
	var width := int(raw.logical_width)
	var height := int(raw.logical_height)
	if width * height * 4 > _Batch.MAX_RETIRED_BYTES:
		return _fail("Affine native logical canvas exceeds target budget")
	return {"ok": true, "size": Vector2i(width,height)}


static func compile(raw: Dictionary, packet: _Packet, generation: int) -> Dictionary:
	var header := prepare_handoff(raw,generation)
	if not header.ok: return header
	if packet == null or packet.native_frame_index() != generation:
		return _fail("Affine plan and native texture packet are not the same frame")
	var size: Vector2i = header.size
	var raw_owners:Variant=raw.get("feedback_owners",[])
	var roster:Dictionary={}
	if not raw_owners is Array or raw_owners.size()>8:
		return _fail("Invalid native feedback ownership roster")
	for entry:Variant in raw_owners:
		if not entry is Dictionary or entry.size()!=2 or not _int(entry.get("owner"),-1862270976,-1862270969) or not _feedback_epoch(entry.get("epoch")):
			return _fail("Invalid native feedback owner/epoch")
		var owner:int=int(entry.owner)
		if roster.has(owner) or entry.epoch in roster.values():return _fail("Duplicate native feedback owner/epoch")
		roster[owner]=entry.epoch
	var retained:Variant=raw.get("retained_scene",false)
	var scene_sequence:Variant=raw.get("scene_sequence",raw.sequence)
	if not retained is bool or not _decimal(scene_sequence) or (retained and (raw.get("forced")!=true or scene_sequence==raw.sequence)) \
			or (not retained and scene_sequence!=raw.sequence):
		return _fail("Unowned native retained scene sequence")
	var feedback_drawn:Dictionary={}
	var clear: Array = []
	var draws: Array[Dictionary] = []
	var index := 0
	for value in raw.commands:
		if not value is Dictionary: return _fail("Malformed affine draw")
		var command: Dictionary = value
		if command.get("op") == "clear":
			if index != 0 or not _vec(command.get("color"),4,0.0,1.0):
				return _fail("Affine plan must start with one real clear")
			clear = command.color
		elif command.get("op") == "native_rgbx_prefix_gradient":
			if index == 0 or command.size()!=4 or command.get("profile")!="bgi16562_rgbx_horizontal" \
					or not _int(command.get("radius"),1,256) or not command.get("clamp_edges") is bool:
				return _fail("Unqualified native main prefix gradient")
			var constants:=PackedInt32Array([size.x,size.y,int(command.radius),1 if command.clamp_edges else 0])
			draws.append({"blend":"native_rgbx_prefix_gradient","constants":constants.to_byte_array()})
		elif command.get("op")=="native_rgbx_prefix_affine":
			if index==0 or command.size()!=6 or command.get("profile")!="bgi16562_rgbx_partition_invariant_fixed16" \
					or command.get("filter") not in ["nearest","bilinear_q4"] \
					or not _fixed16_coordinates_valid(command,size):
				return _fail("Unqualified native main prefix affine")
			var constants:=PackedInt32Array([0,0,size.x,size.y,0,0,0,0,
				256,1,0,2+0x80,int(command.start[0]),int(command.start[1]),1,0,
				int(command.step_x[0]),int(command.step_x[1]),int(command.step_y[0]),int(command.step_y[1]),
				size.x,size.y,int(command.filter=="bilinear_q4"),19])
			draws.append({"blend":"native_rgbx_prefix_affine","constants":constants.to_byte_array(),
				"scissor":Rect2i(Vector2i.ZERO,size)})
		elif command.get("op")=="native_rgbx_prefix_displacement":
			if index==0 or command.size()!=6 or command.get("profile")!="bgi16562_rgbx_displacement" \
					or not _int(command.get("level"),1,256) or not command.get("bilinear") is bool or not command.has("second"):
				return _fail("Unqualified native main prefix displacement")
			var first:Variant=command.get("map")
			var second:Variant=command.get("second")
			if not first is Dictionary or first.size()!=4 or (second!=null and (not second is Dictionary or second.size()!=4 or int(command.level)==256)):
				return _fail("Malformed exact main displacement map")
			var map:=_displacement_map_receipt(first,packet,size,true,"")
			if not map.ok:return map
			var other:=map
			if second!=null:
				other=_displacement_map_receipt(second,packet,size,true,"")
				if not other.ok:return other
				if map.extent!=other.extent:return _fail("Native main dual map extents differ")
			var constants:=PackedInt32Array([0,0,size.x,size.y,0,0,0,0,
				0,1,0,262,int(command.level),int(command.bilinear),int(second!=null),0,
				0,0,0,0,0,0,0,19])
			draws.append({"blend":"native_rgbx_prefix_displacement","constants":constants.to_byte_array(),
				"scissor":Rect2i(Vector2i.ZERO,size),"map_key":map.key,"second_key":other.key})
		elif command.get("op")=="native_rgbx_prefix_ripple":
			if index==0 or command.size()!=7 or command.get("profile")!="bgi16562_rgbx_ripple" \
					or not _int(command.get("wave_count"),1,65536) or not command.get("clip_xy") is bool \
					or command.get("filter") not in ["nearest","bilinear_q4"]:
				return _fail("Unqualified native main prefix ripple")
			var map:Variant=command.get("map")
			var waves:Variant=command.get("waves")
			if not map is Dictionary or map.size()!=3 or not waves is Dictionary or waves.size()!=3:
				return _fail("Malformed current ripple source receipts")
			var receipt:=_vector_input_receipts(map,waves,packet,size,int(command.wave_count),"")
			if not receipt.ok:return receipt
			var constants:=PackedInt32Array([0,0,size.x,size.y,0,0,0,0,0,1,0,130,
				int(command.clip_xy),int(command.wave_count),int(command.filter=="bilinear_q4"),0,
				0,0,size.x,size.y,size.x,size.y,0,20])
			draws.append({"blend":"native_rgbx_prefix_ripple","constants":constants.to_byte_array(),
				"scissor":Rect2i(Vector2i.ZERO,size),"map_key":receipt.map_key,"second_key":receipt.wave_key})
		elif command.get("op")=="native_rgbx_prefix_feedback":
			if index==0 or command.size()!=5 or command.get("profile")!="bgi16562_rgbx_feedback" \
					or not _int(command.get("owner"),-1862270976,-1862270969) or not _feedback_epoch(command.get("epoch")) \
					or not _int(command.get("alpha"),0,256):
				return _fail("Unqualified native main prefix feedback")
			var owner:int=int(command.owner)
			if roster.get(owner)!=command.epoch or feedback_drawn.has(owner):
				return _fail("Native feedback owner/epoch mismatch")
			feedback_drawn[owner]=true
			# Existing source1 Q7 interpolation; the preceding RGBX target is
			# the destination, and its prior private feedback is the source.
			var constants:=PackedInt32Array([0,0,size.x,size.y,0,0,0,0,
				int(command.alpha),1,0,0,0,0,0,0,0,0,0,0,0,0,0,21])
			draws.append({"blend":"native_rgbx_prefix_feedback","constants":constants.to_byte_array(),
				"scissor":Rect2i(Vector2i.ZERO,size),"feedback_owner":owner,"feedback_epoch":command.epoch})
		else:
			if index == 0 or command.get("op") != "texture":
				return _fail("Unrecovered affine draw operation")
			var result := _compile_texture(command,packet,size)
			if not result.ok: return result
			# A real native clip outside the canvas is invisible; no fabricated
			# geometry or resource is accepted to make the frame pass.
			if not result.get("invisible",false): draws.append(result.draw)
		index += 1
	if clear.is_empty() or draws.size() > _Batch.MAX_COMMANDS:
		return _fail("Affine draw list exceeds shared batch budget")
	return {"ok":true,"size":size,"clear":Color(clear[0],clear[1],clear[2],clear[3]),"draws":draws,
		"feedback_owners":roster,"retained_scene":retained,"scene_sequence":scene_sequence,"stream":raw.stream}


## Shared signed Q16 arithmetic contract for ordinary source textures and
## target-prefix affines. Reject wrap in both intermediate and final words.
static func _fixed16_coordinates_valid(axis:Dictionary,extent:Vector2i)->bool:
	for name in ["start","step_x","step_y"]:
		if not _vec(axis.get(name),2,-2147483648,2147483647):return false
		for v:Variant in axis[name]:
			if not _int(v,-2147483648,2147483647):return false
	for c in range(2):
		for dx:int in [0,maxi(extent.x-1,0)]:
			for dy:int in [0,maxi(extent.y-1,0)]:
				var a:int=int(axis.step_x[c])*dx
				var b:int=int(axis.step_y[c])*dy
				var sum:int=int(axis.start[c])+a
				var q:int=sum+b
				for v:int in [a,b,sum,q,q+32768]:
					if v<-2147483648 or v>2147483647:return false
	return true


## Native raw format4 map receipt shared by ordinary BackDST and the
## exact current main-target prefix. Prefix may have a larger map: only
## its actual target-sized top-left domain is read.
static func _displacement_map_receipt(input:Variant,packet:_Packet,extent:Vector2i,larger:bool,excluded:String)->Dictionary:
	if not input is Dictionary or not _content_key(input.get("texture")) or input.texture==excluded \
			or not _int(input.get("texture_id"),1,4294967295) or not _decimal(input.get("revision")) \
			or not _int(input.get("format"),4,4):
		return _fail("Native signed displacement map descriptor malformed")
	var desc:=packet.entry(input.texture)
	if desc.is_empty() or desc.native_key!=input.texture:
		return _fail("Native displacement map descriptor absent")
	var actual:=Vector2i(int(desc.width),int(desc.height))
	if (actual.x<extent.x or actual.y<extent.y) if larger else actual!=extent:
		return _fail("Native displacement map extent differs")
	return {"ok":true,"key":String(input.texture),"extent":actual}


## Packed signed XY/phase map and private wave allocation are independent
## native descriptors, shared by BackRPL, Sprite and current prefix ripple.
static func _vector_input_receipts(map_source:Variant,waves:Variant,packet:_Packet,map_extent:Vector2i,wave_count:int,excluded:String)->Dictionary:
	for input:Variant in [map_source,waves]:
		if not input is Dictionary or not _content_key(input.get("texture")) \
				or not _int(input.get("texture_id"),1,4294967295) or not _decimal(input.get("revision")) \
				or input.texture==excluded:
			return _fail("Invalid native vector input receipt")
	if map_source.texture==waves.texture:return _fail("Native vector and wave owners alias")
	var map_key:=String(map_source.texture);var wave_key:=String(waves.texture)
	var map_desc:=packet.entry(map_key);var wave_desc:=packet.entry(wave_key)
	var map_pixels:=map_extent.x*map_extent.y*2
	var map_width:=mini(map_pixels,8192)
	var map_height:=ceili(float(map_pixels)/map_width)
	var wave_width:=mini(wave_count,256)
	var wave_height:=ceili(float(wave_count)/wave_width)
	if map_desc.is_empty() or wave_desc.is_empty() or map_desc.native_key!=map_key or wave_desc.native_key!=wave_key \
			or Vector2i(int(map_desc.width),int(map_desc.height))!=Vector2i(map_width,map_height) \
			or Vector2i(int(wave_desc.width),int(wave_desc.height))!=Vector2i(wave_width,wave_height):
		return _fail("Native vector or wave allocation extent differs")
	return {"ok":true,"map_key":map_key,"wave_key":wave_key}


static func _compile_texture(command: Dictionary, packet: _Packet, size: Vector2i) -> Dictionary:
	var key: Variant = command.get("texture")
	var mode: Variant = command.get("blend")
	var sampling: Variant = command.get("sampling")
	if not _content_key(key) or not _int(command.get("texture_id"),1,4294967295) \
			or not _decimal(command.get("revision")) or not mode in BLENDS \
			or sampling not in ["nearest","linear"] or not _vec(command.get("rect"),4) \
			or not _vec(command.get("src"),4) or not _number(command.get("opacity"),0.0,1.0) \
			or not _number(command.get("rotation_degrees")) or not command.get("ignore_source_alpha") is bool:
		return _fail("Invalid affine draw semantics")
	var descriptor := packet.entry(key)
	if descriptor.is_empty() or descriptor.native_key != key:
		return _fail("Declared affine texture is absent from exact native packet")
	if mode in ["legacy_rgb_alpha7","legacy_rgbx_arithmetic","legacy_rgbx_copy_interpolation","legacy_rgbx_fade","legacy_rgbx_mask_channel","legacy_rgbx_transition","legacy_rgbx_masked","legacy_rgbx_sprite_mask","legacy_rgbx_binary_argb_gate"]:
		return _compile_legacy_rgb_alpha7(command, descriptor, size, packet)
	if command.get("native_rgbx_raw_profile")!=null or command.get("native_rgbx_fixed16_sample")!=null or command.get("native_rgbx_mask")!=null or command.get("native_rgbx_vector_sample")!=null or command.get("native_rgbx_horizontal_filter")!=null or command.get("native_rgbx_mosaic")!=null or command.get("native_rgbx_displacement")!=null or command.get("native_rgbx_perspective")!=null:
		return _fail("Native nearest axes require the exact legacy RGBX router")
	var quad: Variant = command.get("quad")
	var points: Array[Vector2] = []
	if quad != null:
		if not quad is Array or quad.size() != 4: return _fail("Invalid affine quadrilateral")
		for point in quad:
			if not _vec(point,2): return _fail("Nonfinite affine quadrilateral")
			points.append(Vector2(point[0],point[1]))
	else:
		var rect: Array = command.rect
		var origin := Vector2(rect[0],rect[1])
		var extent := Vector2(rect[2],rect[3])
		var center := origin + extent * 0.5
		var angle := deg_to_rad(float(command.rotation_degrees))
		for point in [origin,origin+Vector2(0,extent.y),origin+extent,origin+Vector2(extent.x,0)]:
			points.append(center + (point-center).rotated(angle))
	var scissor := Rect2i(Vector2i.ZERO,size)
	var clip: Variant = command.get("clip")
	if clip != null:
		if not _vec(clip,4): return _fail("Invalid affine clip")
		# Native clip components and endpoint addition are IEEE single
		# precision. JSON is parsed as f64 here; round both operands and
		# each sum to f32 before floor/ceil so an exact native integer
		# endpoint cannot expand by a whole scissor row or column.
		var clip32 := PackedFloat32Array(clip)
		var endpoints := PackedFloat32Array([clip32[0]+clip32[2],clip32[1]+clip32[3]])
		var left := maxf(0.0,clip32[0])
		var top := maxf(0.0,clip32[1])
		var right := minf(float(size.x),endpoints[0])
		var bottom := minf(float(size.y),endpoints[1])
		if right <= left or bottom <= top:
			return {"ok":true,"invisible":true}
		scissor = Rect2i(floori(left),floori(top),ceili(right)-floori(left),ceili(bottom)-floori(top))
	var src: Array = command.src
	# Match the recovered normalized UV endpoints, not unclamped widths.
	var uv := [clampf(src[0],0.0,1.0),clampf(src[1],0.0,1.0),
		clampf(float(src[0])+float(src[2]),0.0,1.0),clampf(float(src[1])+float(src[3]),0.0,1.0)]
	var opacity := float(command.opacity)
	var shader_opacity := 1.0 if mode == "constant_interpolation" else opacity
	var constants := PackedFloat32Array([
		size.x,size.y,0.0,0.0,
		points[0].x,points[0].y,points[1].x,points[1].y,
		points[2].x,points[2].y,points[3].x,points[3].y,
		uv[0],uv[1],uv[2],uv[3],
		shader_opacity,1.0 if command.ignore_source_alpha else 0.0,0.0,0.0,
	])
	return {"ok":true,"draw":{"key":key,"linear":sampling=="linear","blend":mode,
		"opacity":opacity,"scissor":scissor,"constants":constants.to_byte_array()}}


## The classic RGBX bitmap kernel clips integer, unscaled source pixels before
## grouping a row into pairs. No float UV filtering or generic blend is used.
static func _compile_legacy_rgb_alpha7(command: Dictionary, descriptor: Dictionary, size: Vector2i, packet: _Packet) -> Dictionary:
	var arithmetic: bool = command.blend=="legacy_rgbx_arithmetic"
	var copy_interpolation: bool = command.blend=="legacy_rgbx_copy_interpolation"
	var fade: bool = command.blend=="legacy_rgbx_fade"
	var mask_channel: bool = command.blend=="legacy_rgbx_mask_channel"
	var masked: bool = command.blend=="legacy_rgbx_masked"
	var sprite_mask: Variant=command.get("native_rgbx_mask")
	var sprite_direct: bool=command.blend=="legacy_rgbx_sprite_mask"
	var sprite: bool=sprite_mask is Dictionary and sprite_mask.get("kind")=="sprite"
	var sprite_filters:Variant=sprite_mask.get("color_filters") if sprite else null
	var binary_direct: bool=command.blend=="legacy_rgbx_binary_argb_gate"
	var binary: bool=sprite_mask is Dictionary and sprite_mask.get("kind")=="binary_argb_gate"
	var plain_aux: bool=sprite_mask is Dictionary and sprite_mask.get("kind")=="plain_aux"
	var transition_source: Variant=command.get("native_rgbx_secondary")
	var argb_transition: bool=transition_source is Dictionary and transition_source.get("kind")=="argb_cache"
	var raw_profile: Variant=command.get("native_rgbx_raw_profile")
	var current_raw: bool=raw_profile=="bgi_16562_argb_to_rgbx"
	if raw_profile!=null and not current_raw:return _fail("Unknown native ordinary raw profile")
	var current_axis:Variant=command.get("native_rgbx_fixed16_sample")
	if current_raw and (not _int(command.get("native_bitmap_format"),2,2) or command.sampling!="nearest"
			or (current_axis!=null and (not current_axis is Dictionary or current_axis.get("kind") not in ["affine_fixed16","affine_color_filter_plain"] or current_axis.get("direct_alpha")!=false))
			or (command.get("native_rgbx_vector_sample")!=null and (not command.native_rgbx_vector_sample is Dictionary
				or command.native_rgbx_vector_sample.get("kind")!="vector_q16_q4" or not _int(command.get("native_blend"),1,1)))
			or command.get("native_rgbx_horizontal_filter")!=null
			or command.get("native_rgbx_mosaic")!=null or command.get("native_rgbx_displacement")!=null
			or command.get("native_rgbx_perspective")!=null or (transition_source!=null and not argb_transition)
			or (sprite_mask!=null and not ((binary and not binary_direct) or (sprite and not sprite_direct) or plain_aux))):
		return _fail("Current native ordinary raw profile requires exact independent ARGB source")
	if binary_direct and not binary:return _fail("Direct binary ARGB gate requires exact retained descriptor")
	if sprite_mask!=null and not (sprite or binary or masked or plain_aux):return _fail("Unknown native mask kind")
	if plain_aux and (not current_raw or masked or sprite_direct or binary_direct or command.blend=="legacy_rgbx_transition" or command.get("native_rgbx_secondary")!=null):
		return _fail("Plain auxiliary mask requires the exact current format2 temporary")
	if binary and (masked or sprite_direct or command.blend=="legacy_rgbx_transition" or command.get("native_rgbx_secondary")!=null):
		return _fail("Binary ARGB gate cannot borrow another mask operation")
	var rgb_transition: bool=transition_source is Dictionary and transition_source.get("kind")=="rgb_cache"
	var mode1_filters:Variant=transition_source.get("color_filters") if (rgb_transition or argb_transition) else null
	if (rgb_transition or argb_transition) and (sprite or masked or binary or command.blend in ["legacy_rgbx_transition","legacy_rgbx_sprite_mask"]
			or (command.blend=="legacy_rgb_alpha7" and mode1_filters==null)):
		return _fail("Same-format intermediate requires the actual final bitmap operation")
	if argb_transition and not current_raw:return _fail("ARGB cache requires the exact current raw profile")
	if sprite_direct and not sprite: return _fail("Direct Sprite mask requires exact retained descriptor")
	if sprite_filters!=null and (not current_raw or sprite_direct):return _fail("Native masked color filters require the exact current format2 temporary")
	if sprite and (masked or command.blend=="legacy_rgbx_transition"):
		return _fail("Native Sprite mask cannot borrow another mask operation")
	var allowed: Array = [2,3,4,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27] if arithmetic else ([0x80,0xf0] if copy_interpolation else ([5,0xc0,0xc1] if fade else ([0x40,0x41,0xff] if mask_channel else [0,1,0x20])))
	if not _int(command.get("native_blend"),0,0xff) or int(command.native_blend) not in allowed \
			or not _int(command.get("native_bitmap_format"),1,2) \
			or command.ignore_source_alpha != (int(command.native_bitmap_format)==1) \
			or command.get("rasterized_text") != false or command.get("quad") != null or float(command.rotation_degrees) != 0.0:
		return _fail("Legacy RGBX alpha requires a source-qualified plain native sprite")
	var rect: Array = command.rect
	for v: Variant in rect:
		if not _int(v,-8192,8192): return _fail("Legacy RGBX alpha geometry must be integral")
	var extent := Vector2i(int(rect[2]),int(rect[3]))
	if extent.x <= 0 or extent.y <= 0: return _fail("Legacy RGBX alpha extent is empty")
	var origin := Vector2i(int(rect[0]),int(rect[1]))
	var src: Array = command.src
	var tex_size := Vector2i(int(descriptor.width),int(descriptor.height))
	var source_x := float(src[0])*tex_size.x
	var source_y := float(src[1])*tex_size.y
	var source_width := float(src[2])*tex_size.x
	var source_height := float(src[3])*tex_size.y
	# Rust normalized the original integral bitmap position as f32. Recover
	# exactly that coordinate, rejecting genuinely fractional source geometry.
	for v: float in [source_x,source_y,source_width,source_height]:
		if absf(v-roundf(v)) > 0.002: return _fail("Legacy RGBX alpha source pixels are fractional")
	var source_origin := Vector2i(roundi(source_x),roundi(source_y))
	var source_extent := Vector2i(roundi(source_width),roundi(source_height))
	var project: Variant=command.get("native_rgbx_perspective")
	var perspective: Dictionary={}
	var axis: Variant=command.get("native_rgbx_fixed16_sample")
	if axis!=null:
		if not axis is Dictionary or axis.get("kind") not in ["affine_fixed16","affine_color_filter_plain","background_fixed16","backml_fixed16","backml_direct_fixed16","backml_argb_scaled_fixed16","backml_argb_full_fixed16","backml_bgi16562_fixed16"] or not _vec(axis.get("destination"),4) \
				or not _vec(axis.get("start"),2) or not _vec(axis.get("step_x"),2) or not _vec(axis.get("step_y"),2) \
				or axis.get("filter") not in ["nearest","bilinear_q4"] \
				or not _int(axis.get("source_format"),1,2) or not axis.get("direct_alpha") is bool \
				or bool(axis.direct_alpha)!=(int(axis.source_format)==2 and int(command.native_blend) in [0,1,0x20] and axis.kind!="backml_argb_full_fixed16" and axis.get("color_filters")==null) \
				or command.sampling!="nearest" or int(command.native_bitmap_format)!=(int(axis.source_format) if axis.kind=="backml_bgi16562_fixed16" else (2 if axis.kind in ["affine_fixed16","affine_color_filter_plain","backml_argb_scaled_fixed16","backml_argb_full_fixed16"] else 1)) \
				or not (arithmetic or copy_interpolation or fade or mask_channel or command.blend=="legacy_rgb_alpha7") or masked or sprite or rgb_transition or argb_transition:
			return _fail("Unqualified native fixed16 RGBX source")
		if axis.kind=="background_fixed16" and (not copy_interpolation or int(command.native_blend)!=0x80
				or int(axis.source_format)!=1 or axis.direct_alpha or not command.ignore_source_alpha or float(command.opacity)!=1.0
				or not _int(command.get("native_bitmap_parameter"),0,0) or axis.get("row_deform")!=null or axis.get("source_mix")!=null
				or command.get("native_rgbx_vector_sample")!=null or command.get("native_rgbx_horizontal_filter")!=null
				or command.get("native_rgbx_mosaic")!=null or command.get("native_rgbx_displacement")!=null):
			return _fail("Native direct background affine requires same-format RGBX copy")
		if axis.kind in ["backml_fixed16","backml_direct_fixed16"] and (int(axis.source_format)!=1 or axis.direct_alpha
				or not command.ignore_source_alpha or axis.get("row_deform")!=null or axis.get("source_mix")!=null
				or command.get("native_rgbx_vector_sample")!=null or command.get("native_rgbx_horizontal_filter")!=null
				or command.get("native_rgbx_mosaic")!=null or command.get("native_rgbx_displacement")!=null
				or (int(command.native_blend)!=1 if axis.kind=="backml_direct_fixed16" else
					int(command.native_blend) not in [2,4,5,6,0x21,0x41,0x80,0xc0,0xc1,0xf0])):
			return _fail("Native BackML requires an exact same-format layer selector")
		if axis.kind=="backml_bgi16562_fixed16" and (axis.direct_alpha or not (arithmetic or copy_interpolation or fade or mask_channel)
				or command.ignore_source_alpha!=(int(axis.source_format)==1)
				or axis.get("row_deform")!=null or axis.get("source_mix")!=null
				or command.get("native_rgbx_vector_sample")!=null or command.get("native_rgbx_horizontal_filter")!=null
				or command.get("native_rgbx_mosaic")!=null or command.get("native_rgbx_displacement")!=null):
			return _fail("Native BackML 1.656.2 requires an exact temporary bitmap source")
		if axis.kind in ["backml_argb_scaled_fixed16","backml_argb_full_fixed16"] and (int(axis.source_format)!=2
				or command.ignore_source_alpha or int(command.native_blend)!=1 or command.blend!="legacy_rgb_alpha7"
				or axis.get("row_deform")!=null or axis.get("source_mix")!=null
				or command.get("native_rgbx_vector_sample")!=null or command.get("native_rgbx_horizontal_filter")!=null
				or command.get("native_rgbx_mosaic")!=null or command.get("native_rgbx_displacement")!=null):
			return _fail("Native BackML ARGB requires the qualified direct alpha path")
		if axis.kind=="backml_argb_full_fixed16" and (axis.filter!="nearest" or axis.direct_alpha
				or not _int(axis.step_x[0],65536,65536) or not _int(axis.step_x[1],0,0)
				or not _int(axis.step_y[0],0,0) or not _int(axis.step_y[1],65536,65536)):
			return _fail("Native BackML full ARGB requires identity crop")
		for v: Variant in axis.destination:
			if not _int(v,0,8192): return _fail("Native fixed16 destination outside target bounds")
		for pair: Array in [axis.start,axis.step_x,axis.step_y]:
			for v: Variant in pair:
				if not _int(v,-2147483648,2147483647): return _fail("Native fixed16 coordinate is not a signed integer")
	elif source_extent!=extent and project==null:
		var raw_vector: Variant=command.get("native_rgbx_vector_sample")
		if not raw_vector is Dictionary or raw_vector.get("kind")!="background_vector":
			return _fail("Legacy RGBX alpha source and destination differ")
	if source_extent.x<=0 or source_extent.y<=0 or source_origin.x<0 or source_origin.y<0 or source_origin.x+source_extent.x>tex_size.x or source_origin.y+source_extent.y>tex_size.y:
		return _fail("Legacy RGBX source exceeds exact allocation")

	var dst := Rect2i(origin,extent).intersection(Rect2i(Vector2i.ZERO,size))
	var clip: Variant = command.get("clip")
	if clip != null:
		if not _vec(clip,4): return _fail("Legacy RGBX alpha clip is malformed")
		for v: Variant in clip:
			if not _int(v,-8192,8192): return _fail("Legacy RGBX alpha clip must be integral")
		if clip[2] <= 0 or clip[3] <= 0:
			if not masked: return {"ok":true,"invisible":true}
			dst=Rect2i()
		else:
			dst = dst.intersection(Rect2i(int(clip[0]),int(clip[1]),int(clip[2]),int(clip[3])))
	if axis!=null:
		if axis.kind not in ["affine_fixed16","affine_color_filter_plain"] and (origin!=Vector2i.ZERO or extent!=size or dst.position!=Vector2i.ZERO or dst.size!=size):
			return _fail("Native direct background affine target extent differs")
		if axis.kind=="backml_argb_full_fixed16":
			for k in 2:
				if not _int(axis.start[k],0,2147483647) or (int(axis.start[k])&65535)!=0 or (int(axis.start[k])>>16)+dst.size[k]>source_extent[k]:
					return _fail("Native BackML full ARGB crop escaped source")
		var exact_destination: Array=[dst.position.x,dst.position.y,dst.size.x,dst.size.y] if dst.has_area() else [0,0,0,0]
		for i in range(4):
			# Native JSON integral numbers arrive as float Variants. The
			# strict _int domain above already rejected fractional values.
			if int(axis.destination[i])!=exact_destination[i]: return _fail("Native fixed16 destination differs from owned clipping")
		if axis.kind=="affine_color_filter_plain" and (int(axis.source_format)!=2 or source_extent!=extent or axis.filter!="nearest"
				or axis.direct_alpha or axis.get("row_deform")!=null or axis.get("source_mix")!=null or axis.get("color_filters")==null
				or (not current_raw and (command.blend!="legacy_rgb_alpha7" or int(command.native_blend) not in [0,1,0x20]))
				or int(axis.step_x[0])!=65536 or int(axis.step_x[1])!=0 or int(axis.step_y[0])!=0 or int(axis.step_y[1])!=65536
				or (dst.has_area() and (int(axis.start[0])!=(dst.position.x-origin.x)*65536 or int(axis.start[1])!=(dst.position.y-origin.y)*65536))):
			return _fail("Native plain ARGB filter must preserve exact identity crop")
		if not _fixed16_coordinates_valid(axis,dst.size):return _fail("Native fixed16 signed coordinate overflow")
	if project!=null:
		var crop:=Rect2i(dst.position-origin,dst.size) if dst.has_area() else Rect2i(Vector2i.ZERO,extent)
		var qualified:=_compile_perspective(command,packet,project,extent,source_origin,source_extent,crop)
		if not qualified.ok:return qualified
		perspective=qualified.receipt
		# Null original span allocation: 42BBB4 returns before either
		# direct sampling or temporary filter allocation.
		if int(project.span_rows[1])==0:return {"ok":true,"invisible":true}
	if not masked and (dst.size.x <= 0 or dst.size.y <= 0): return {"ok":true,"invisible":true}
	if masked:
		if int(command.native_blend)!=1 or int(command.native_bitmap_format)!=1 or float(command.opacity)!=1.0 \
				or command.get("native_bitmap_parameter")!=null or command.get("native_rgbx_secondary")!=null:
			return _fail("Masked RGBX requires actual opaque-format primary and no generic alpha parameter")
	elif (command.get("native_rgbx_mask")!=null and not (sprite or binary or plain_aux)) or not _int(command.get("native_bitmap_parameter"),0,256) \
			or float(command.opacity)*256.0!=256.0-float(command.native_bitmap_parameter):
		return _fail("Legacy RGBX alpha requires the authoritative native integer parameter")
	# Arithmetic p is mode-specific intensity, including inverted aliases.
	# Do not treat p=256 or its normalized opacity=0 as alpha disappearance.
	var coverage := 0 if masked else (int(command.native_bitmap_parameter) if binary_direct or sprite_direct or arithmetic or copy_interpolation or fade or mask_channel else (256 if int(command.native_blend)==0 and (axis==null or not axis.direct_alpha) else 256-int(command.native_bitmap_parameter)))
	# A filtered temporary outside the direct-alpha family must own the
	# current raw profile even if its selected final operation is a no-op.
	if axis!=null and axis.get("color_filters")!=null and not current_raw and (command.blend!="legacy_rgb_alpha7" or int(command.native_blend) not in [0,1,0x20]):
		return _fail("Unqualified native fixed16 color filter source")
	var final_format:int=int(project.source_format) if not perspective.is_empty() and not project.direct else int(command.native_bitmap_format)
	var raw_noop:bool=(copy_interpolation and int(command.native_blend)==0xf0 and coverage==256) or (fade and int(command.native_blend)==0xc1 and final_format==2)
	if raw_noop and not binary and not sprite and not plain_aux and not argb_transition and mode1_filters==null:return {"ok":true,"invisible":true}
	if mask_channel and int(command.native_blend)==0xff and final_format==1 and coverage==3:
		return _fail("Native RGBX fourth-channel extraction requires source-byte provenance")
	if not perspective.is_empty() and project.direct:coverage=256-int(command.native_bitmap_parameter)
	if binary_direct and int(command.native_blend)==0: coverage=0
	var alpha_noop:=not masked and not binary_direct and not sprite_direct and not arithmetic and not copy_interpolation and not fade and not mask_channel and coverage==0
	if alpha_noop and mode1_filters==null and not sprite and not argb_transition:return {"ok":true,"invisible":true}
	var clipped_source := Vector2i.ZERO if not perspective.is_empty() else source_origin+dst.position-origin
	var axis_constants:=Vector4i.ZERO
	var axis_steps:=Vector4i.ZERO
	var axis_bounds:=Vector4i.ZERO
	if not perspective.is_empty():
		# 15/16: actual direct source1/source2; 17/18: actual
		# same-format temporary then native bitmap callback.
		axis_bounds.w=(14 if project.direct else 16)+int(project.source_format)
	if axis!=null:
		axis_constants=Vector4i(int(axis.start[0]),int(axis.start[1]),int(axis.source_format),int(axis.direct_alpha))
		axis_steps=Vector4i(int(axis.step_x[0]),int(axis.step_x[1]),int(axis.step_y[0]),int(axis.step_y[1]))
		axis_bounds=Vector4i(source_extent.x,source_extent.y,int(axis.filter=="bilinear_q4"),8 if axis.kind=="backml_direct_fixed16" else (9 if axis.kind=="backml_argb_full_fixed16" else (10 if axis.kind=="backml_bgi16562_fixed16" else 1)))
		clipped_source=source_origin
	var secondary_key: String = command.texture
	var secondary_origin := Vector2i.ZERO
	var mix := 0
	var direct: bool = command.blend == "legacy_rgbx_transition"
	var coefficient_key: String = command.texture
	var row: Variant=axis.get("row_deform") if axis!=null else null
	if row!=null:
		if direct or masked:return _fail("Native row deformation requires bounded virtual source")
		var deform:=_compile_native_row_deform(row,packet,source_extent,[command.texture])
		if not deform.ok:return deform
		coefficient_key=deform.key
		axis_bounds.x=deform.extent.x
		axis_bounds.y=deform.extent.y
		axis_bounds.w=2
		# In virtual-source mode no secondary bitmap is accepted.
		# The same two integer push lanes carry the raw source extent.
		secondary_origin=source_extent
	var vector: Variant=command.get("native_rgbx_vector_sample")
	if vector!=null:
		if axis!=null or sprite or masked or direct or command.get("native_rgbx_secondary")!=null \
				or command.sampling!="nearest" or not vector is Dictionary \
				or vector.get("kind") not in ["vector_q16_q4","background_vector"] \
				or vector.get("color_filters")!=null or not vector.get("clip_xy") is bool or not _int(vector.get("wave_count"),1,65536):
			return _fail("Unqualified native vector sampling")
		var background_vector: bool=vector.kind=="background_vector"
		var map_extent:=source_extent
		if background_vector:
			if command.blend!="legacy_rgbx_copy_interpolation" or int(command.native_blend)!=0x80 \
					or int(command.native_bitmap_format)!=1 or coverage!=0 or origin!=Vector2i.ZERO or extent!=size \
					or not _vec(vector.get("source_translation"),2) or not _vec(vector.get("map_extent"),2) \
					or vector.get("filter") not in ["nearest","bilinear_q4"]:
				return _fail("Unqualified native background vector target")
			for v: Variant in vector.source_translation:
				if not _int(v,-8192,8192):return _fail("Native background vector source translation exceeds bounds")
			for v: Variant in vector.map_extent:
				if not _int(v,1,8192):return _fail("Native background vector map extent exceeds bounds")
			map_extent=Vector2i(int(vector.map_extent[0]),int(vector.map_extent[1]))
			if map_extent.x<size.x or map_extent.y<size.y:return _fail("Native background vector map does not cover target")
		elif command.blend!="legacy_rgb_alpha7" or int(command.native_blend)!=1:
			return _fail("Unqualified native Sprite vector target")
		var inputs:=_vector_input_receipts(vector.get("map"),vector.get("waves"),packet,map_extent,int(vector.wave_count),String(command.texture))
		if not inputs.ok:return inputs
		secondary_key=inputs.map_key
		coefficient_key=inputs.wave_key
		# Native origin is a clipped position within the original source
		# rectangle, not the origin of a cropped or transformed image.
		clipped_source=source_origin
		secondary_origin=dst.position-origin
		axis_constants=Vector4i(int(vector.clip_xy),int(vector.wave_count),0,0)
		axis_bounds=Vector4i(source_extent.x,source_extent.y,0,22 if current_raw else 5)
		if background_vector:
			# Native 409C00 clips a descriptor against a local rect twice;
			# an empty intersection leaves that descriptor unmodified.
			var shifted:=Rect2i(Vector2i(int(vector.source_translation[0]),int(vector.source_translation[1])),source_extent)
			var first:=_vector_descriptor_clip(Rect2i(Vector2i.ZERO,source_extent),shifted)
			var second:=_vector_descriptor_clip(first,dst)
			axis_steps=Vector4i(second.position.x,second.position.y,map_extent.x,map_extent.y)
			axis_constants.z=int(vector.filter=="bilinear_q4")
			axis_bounds.w=7
	var horizontal: Variant=command.get("native_rgbx_horizontal_filter")
	if horizontal!=null:
		if not copy_interpolation or int(command.native_blend)!=0x80 or not command.ignore_source_alpha \
				or int(command.native_bitmap_format)!=1 or coverage!=0 or float(command.opacity)!=1.0 \
				or command.sampling!="nearest" or axis!=null or vector!=null or sprite or masked or direct \
				or command.get("native_rgbx_secondary")!=null or not horizontal is Dictionary \
				or horizontal.get("kind")!="horizontal_q16" or not _int(horizontal.get("level"),1,256) \
				or not horizontal.get("clamp_edges") is bool:
			return _fail("Unqualified native horizontal RGBX filter")
		var radius:=mini(int(horizontal.level),255)
		# Integer period and reciprocal are source-native, not a
		# floating average. Each shader lane is bounded by 511*127.
		@warning_ignore("integer_division")
		var reciprocal:=((131072/(2*radius+1))+2)&65535
		axis_constants=Vector4i(radius,int(horizontal.clamp_edges),reciprocal,0)
	var mosaic: Variant=command.get("native_rgbx_mosaic")
	if mosaic!=null:
		if not copy_interpolation or int(command.native_blend)!=0x80 or not command.ignore_source_alpha \
				or int(command.native_bitmap_format)!=1 or coverage!=0 or float(command.opacity)!=1.0 \
				or command.sampling!="nearest" or axis!=null or vector!=null or horizontal!=null or sprite or masked or direct \
				or command.get("native_rgbx_secondary")!=null or not mosaic is Dictionary \
				or mosaic.get("kind")!="mosaic" or not _int(mosaic.get("level"),0,256) \
				or not _int(mosaic.get("transparency"),0,255) or not mosaic.get("average") is bool:
			return _fail("Unqualified native mosaic RGBX filter")
		# Native mosaic blocks start at the full source descriptor's
		# local origin, not the destination's clipped offset. Level zero
		# calls a separate unbounded copy/Q7 helper: admit it only when
		# the actual destination can contain the full source descriptor.
		if int(mosaic.level)==0 and dst.size!=source_extent:
			return _fail("Unqualified native level-zero mosaic clipped copy")
		clipped_source=source_origin
		axis_constants=Vector4i(int(mosaic.level)+1,int(mosaic.average),int(mosaic.transparency),0)
	var displacement: Variant=command.get("native_rgbx_displacement")
	if displacement!=null:
		if not copy_interpolation or int(command.native_blend)!=0x80 or not command.ignore_source_alpha \
				or int(command.native_bitmap_format)!=1 or coverage!=0 or float(command.opacity)!=1.0 \
				or command.sampling!="nearest" or axis!=null or vector!=null or horizontal!=null or mosaic!=null or sprite or masked or direct \
				or command.get("native_rgbx_secondary")!=null or not displacement is Dictionary \
				or displacement.get("kind")!="displacement" or not _int(displacement.get("level"),1,256) \
				or not displacement.get("bilinear") is bool:
			return _fail("Unqualified native RGBX displacement")
		var second_map:Variant=displacement.get("second")
		if second_map!=null and int(displacement.level)==256:
			return _fail("Native displacement endpoints select one actual map")
		for input:Variant in [displacement.get("map"),second_map] if second_map!=null else [displacement.get("map")]:
			var receipt:=_displacement_map_receipt(input,packet,source_extent,false,String(command.texture))
			if not receipt.ok:return receipt
		secondary_key=displacement.map.texture
		coefficient_key=second_map.texture if second_map!=null else secondary_key
		secondary_origin=dst.position-origin
		axis_constants=Vector4i(int(displacement.level),int(displacement.bilinear),int(second_map!=null),0)
	var mix_reciprocal_key:=String(command.texture)
	var virtual_mix: Variant=axis.get("source_mix") if axis!=null else null
	if virtual_mix!=null:
		if direct or masked:return _fail("Unqualified projected dual source")
		var source_mix:=_compile_native_projected_mix(virtual_mix,packet,int(axis.source_format),source_origin,source_extent,tex_size,
			String(command.texture),[coefficient_key] if row!=null else [])
		if not source_mix.ok:return source_mix
		secondary_key=source_mix.key
		mix=source_mix.mix
		# Exact source cache precedes row deformation and affine:
		# 3/4 are RGB1 Q8; 11/12 are the named native ARGB2 Q7.
		if source_mix.argb:
			mix_reciprocal_key=source_mix.reciprocal
			axis_bounds.w=12 if row!=null else 11
		else:axis_bounds.w=4 if row!=null else 3
	var color_filter_key:=String(command.texture)
	var color_filters:Variant=axis.get("color_filters") if axis!=null else null
	if color_filters!=null:
		if axis.kind not in ["affine_fixed16","affine_color_filter_plain"] or axis.direct_alpha:
			return _fail("Unqualified native fixed16 color filter source")
		var qualified:=_compile_native_color_filters(color_filters,packet,[command.texture,secondary_key,coefficient_key,mix_reciprocal_key],axis.kind=="affine_color_filter_plain")
		if not qualified.ok:return qualified
		color_filter_key=qualified.key
		# Bit0 remains the native nearest/Q4 selector. The bounded
		# number of immutable filter records contributes only above bit7.
		axis_bounds.z|=int(qualified.count)<<8
	if binary:
		if axis!=null or command.get("native_rgbx_secondary")!=null or command.get("native_rgbx_vector_sample")!=null \
				or command.get("native_rgbx_horizontal_filter")!=null or command.get("native_rgbx_mosaic")!=null \
				or command.get("native_rgbx_displacement")!=null or project!=null or command.sampling!="nearest" \
				or not _content_key(sprite_mask.get("texture")) or sprite_mask.texture==command.texture \
				or not _int(sprite_mask.get("texture_id"),1,4294967295) or not _decimal(sprite_mask.get("revision")) \
				or not _int(sprite_mask.get("format"),3,3) or not sprite_mask.get("direct") is bool \
				or sprite_mask.direct!=binary_direct or binary_direct!=(int(command.native_blend) in [0,1,0x20]) \
				or int(command.native_bitmap_format)!=2 or sprite_mask.get("coefficients")!=null \
				or sprite_mask.get("threshold")!=null or sprite_mask.get("shift")!=null \
				or not _vec(sprite_mask.get("src"),4):
			return _fail("Unqualified native binary ARGB gate descriptor")
		secondary_key=sprite_mask.texture
		var mask_desc:=packet.entry(secondary_key)
		if mask_desc.is_empty() or mask_desc.native_key!=secondary_key:
			return _fail("Retained binary mask ownership differs")
		var mask_size:=Vector2i(int(mask_desc.width),int(mask_desc.height))
		var coordinates:Array=[]
		for i in range(4):
			var value:float=float(sprite_mask.src[i])*(mask_size.x if i%2==0 else mask_size.y)
			if absf(value-roundf(value))>0.002:return _fail("Binary mask source pixels are fractional")
			coordinates.append(roundi(value))
		var mask_origin:=Vector2i(int(coordinates[0]),int(coordinates[1]))
		var mask_extent:=Vector2i(int(coordinates[2]),int(coordinates[3]))
		if mask_extent!=extent or mask_origin.x<0 or mask_origin.y<0 or mask_origin.x+extent.x>mask_size.x or mask_origin.y+extent.y>mask_size.y:
			return _fail("Retained binary mask extent differs")
		secondary_origin=mask_origin+dst.position-origin
		if not binary_direct: axis_bounds.w=-3 if current_raw else -2
	if plain_aux:
		if axis!=null or vector!=null or horizontal!=null or mosaic!=null or displacement!=null or project!=null \
				or command.sampling!="nearest" or command.get("clip")!=null or dst.position!=origin or dst.size!=extent \
				or not _content_key(sprite_mask.get("texture")) or sprite_mask.texture==command.texture \
				or not _int(sprite_mask.get("texture_id"),1,4294967295) or not _decimal(sprite_mask.get("revision")) \
				or not _int(sprite_mask.get("source_format"),1,2) or not _int(sprite_mask.get("format"),2,3) \
				or sprite_mask.get("threshold")!=null or sprite_mask.get("shift")!=null or sprite_mask.get("direct")!=null \
				or sprite_mask.get("coefficients")!=null or not _vec(sprite_mask.get("src"),4):
			return _fail("Unqualified current plain auxiliary Sprite source")
		secondary_key=sprite_mask.texture
		var mask_desc:=packet.entry(secondary_key)
		if mask_desc.is_empty() or mask_desc.native_key!=secondary_key:return _fail("Native auxiliary mask owner absent")
		var ms:=Vector2i(int(mask_desc.width),int(mask_desc.height))
		var coords:Array[int]=[]
		for i in range(4):
			var v:float=float(sprite_mask.src[i])*(ms.x if i%2==0 else ms.y)
			if absf(v-roundf(v))>0.002:return _fail("Native auxiliary mask pixels fractional")
			coords.append(roundi(v))
		var mo:=Vector2i(coords[0],coords[1]);var me:=Vector2i(coords[2],coords[3])
		if me.x<=0 or me.y<=0 or me.x>extent.x or me.y>extent.y or mo.x<0 or mo.y<0 or mo.x+me.x>ms.x or mo.y+me.y>ms.y:
			return _fail("Native auxiliary clipped extent invalid")
		secondary_origin=mo;axis_constants=Vector4i(me.x,me.y,int(sprite_mask.source_format),int(sprite_mask.format));axis_bounds.w=-5
		var aux_filters:Variant=sprite_mask.get("color_filters")
		if aux_filters!=null:
			if color_filters!=null:return _fail("Duplicate native auxiliary color filters")
			var qualified:=_compile_native_color_filters(aux_filters,packet,[command.texture,secondary_key],false)
			if not qualified.ok:return qualified
			color_filters=aux_filters;color_filter_key=qualified.key;axis_bounds.z|=int(qualified.count)<<8
	if sprite:
		if axis!=null or command.get("native_rgbx_secondary")!=null or command.sampling!="nearest" \
				or not _content_key(sprite_mask.get("texture")) or sprite_mask.texture==command.texture \
				or not _int(sprite_mask.get("texture_id"),1,4294967295) or not _decimal(sprite_mask.get("revision")) \
				or not _int(sprite_mask.get("format"),3,3) or not _int(sprite_mask.get("source_format"),1,2) \
				or not _int(sprite_mask.get("threshold"),0,255) or not _int(sprite_mask.get("shift"),0,31 if sprite_direct else 6) \
				or not sprite_mask.get("direct") is bool or sprite_mask.direct!=sprite_direct \
				or sprite_direct!=((int(command.native_blend) in [0,1,0x20]) and sprite_filters==null) \
				or int(command.native_bitmap_format)!=(int(sprite_mask.source_format) if sprite_direct else 2) \
				or sprite_mask.get("coefficients")!=null or not _vec(sprite_mask.get("src"),4):
			return _fail("Unqualified native Sprite mask descriptor")
		for i in range(4):
			if not _int(sprite_mask.src[i],0 if i<2 else 1,0 if i<2 else 1):
				return _fail("Sprite mask must use its entire retained descriptor")
		secondary_key=sprite_mask.texture
		var mask_desc:=packet.entry(secondary_key)
		if mask_desc.is_empty() or mask_desc.native_key!=secondary_key or Vector2i(int(mask_desc.width),int(mask_desc.height))!=extent:
			return _fail("Retained Sprite mask extent differs")
		secondary_origin=dst.position-origin
		mix=int(sprite_mask.threshold)
		axis_constants.x=int(sprite_mask.shift)
		axis_constants.z=int(sprite_mask.source_format)
		if not sprite_direct: axis_bounds.w=-4 if current_raw else -1
		if sprite_filters!=null:
			if color_filters!=null:return _fail("Duplicate native Sprite mask color filters")
			var qualified:=_compile_native_color_filters(sprite_filters,packet,[command.texture,secondary_key],false)
			if not qualified.ok:return qualified
			color_filters=sprite_filters;color_filter_key=qualified.key
			axis_bounds.z|=int(qualified.count)<<8
	if direct or masked or rgb_transition or argb_transition:
		# Two exact immutable source allocations and independent integer source
		# rectangles; a cache texture or guessed second source is never accepted.
		var second: Variant = command.get("native_rgbx_mask" if masked else "native_rgbx_secondary")
		if not second is Dictionary or not _content_key(second.get("texture")) \
				or not _int(second.get("texture_id"),1,4294967295) \
				or not _decimal(second.get("revision")) or not _vec(second.get("src"),4):
			return _fail("Exact RGBX second source is malformed")
		if direct and (int(command.native_bitmap_format)!=2 or not _int(second.get("mix"),0,256)
				or second.get("kind","direct_argb")!="direct_argb" or second.get("color_filters")!=null):
			return _fail("Direct RGBX transition requires two native ARGB sources and exact mix")
		if (rgb_transition or argb_transition) and (int(command.native_bitmap_format)!=(2 if argb_transition else 1)
				or not _int(second.get("mix"),0,256) or command.sampling!="nearest" or vector!=null or axis!=null or command.get("native_rgbx_mask")!=null):
			return _fail("Transition requires exact same-format virtual intermediate")
		if argb_transition:
			if second.get("profile")!="argb_q7_bgi16562_amd_q12":return _fail("Unqualified mode1 ARGB cache profile")
			var checked:=_compile_native_reciprocal_profile(second.get("reciprocal"),packet,[command.texture,second.texture])
			if not checked.ok:return checked
			mix_reciprocal_key=checked.key
		elif not masked and (second.has("profile") or second.has("reciprocal")):
			return _fail("Unqualified reciprocal on non-cache transition")
		if masked:
			var coeff: Variant = second.get("coefficients")
			if not _int(second.get("format"),3,3) or not coeff is Dictionary \
					or not _content_key(coeff.get("texture")) or not _int(coeff.get("texture_id"),1,4294967295) \
					or not _decimal(coeff.get("revision")):
				return _fail("Masked RGBX format-3 source or coefficient table is malformed")
			coefficient_key = coeff.texture
			var coeff_desc := packet.entry(coefficient_key)
			if coeff_desc.is_empty() or coeff_desc.native_key!=coefficient_key or int(coeff_desc.width)!=256 or int(coeff_desc.height)!=1:
				return _fail("Masked RGBX coefficient table is absent or has wrong extent")
			# This is 1KiB of typed parameters, not a pixel scan of the scene.
			# Reject out-of-domain coefficients before recording any draw.
			var coefficient_bytes:=packet.copy_rgba8(coefficient_key)
			if coefficient_bytes.size()!=1024: return _fail("Masked RGBX coefficient table has wrong storage")
			for i in range(0,1024,4):
				if coefficient_bytes[i]+256*coefficient_bytes[i+1]>4096 or coefficient_bytes[i+2]!=0 or coefficient_bytes[i+3]!=255:
					return _fail("Masked RGBX coefficient is outside native Q12 range")
		secondary_key = second.texture
		var second_desc := packet.entry(secondary_key)
		if second_desc.is_empty() or second_desc.native_key!=secondary_key:
			return _fail("Direct RGBX transition second source is absent from its native packet")
		var second_size := Vector2i(int(second_desc.width),int(second_desc.height))
		var second_pixels := [float(second.src[0])*second_size.x,float(second.src[1])*second_size.y,
			float(second.src[2])*second_size.x,float(second.src[3])*second_size.y]
		for v: float in second_pixels:
			if absf(v-roundf(v))>0.002: return _fail("Direct RGBX transition second source is fractional")
		var second_pos := Vector2i(roundi(second_pixels[0]),roundi(second_pixels[1]))
		if Vector2i(roundi(second_pixels[2]),roundi(second_pixels[3]))!=extent \
				or second_pos.x<0 or second_pos.y<0 or second_pos.x+extent.x>second_size.x or second_pos.y+extent.y>second_size.y:
			return _fail("Direct RGBX two-source geometry differs")
		secondary_origin = second_pos+dst.position-origin
		mix=0 if masked else int(second.mix)
		if rgb_transition or argb_transition:
			axis_bounds.w=14 if argb_transition else 6
			if mode1_filters!=null:
				if color_filters!=null:return _fail("Duplicate native Mode1 color filters")
				var qualified:=_compile_native_color_filters(mode1_filters,packet,[command.texture,secondary_key,mix_reciprocal_key],false)
				if not qualified.ok:return qualified
				color_filters=mode1_filters;color_filter_key=qualified.key
				axis_bounds.z|=int(qualified.count)<<8
	elif command.get("native_rgbx_secondary")!=null:
		return _fail("Single bitmap draw cannot borrow a second source")
	if masked and (dst.size.x<=0 or dst.size.y<=0): return {"ok":true,"invisible":true}
	if raw_noop or alpha_noop:return {"ok":true,"invisible":true}
	if current_raw and not binary and not sprite and not plain_aux and not argb_transition and vector==null:
		if axis!=null:axis_bounds.z|=2 # typed current raw final on existing fixed16 source
		else:axis_bounds.w=13
	var operation := 262 if displacement!=null else (261 if mosaic!=null else (260 if horizontal!=null else (263 if binary_direct else (259 if sprite_direct else (258 if masked else (2+int(command.native_blend) if arithmetic or copy_interpolation or fade or mask_channel else int(direct)))))))
	var constants := PackedInt32Array([dst.position.x,dst.position.y,dst.size.x,dst.size.y,
		clipped_source.x,clipped_source.y,secondary_origin.x,secondary_origin.y,int(coverage),final_format,mix,operation,
		axis_constants.x,axis_constants.y,axis_constants.z,axis_constants.w,axis_steps.x,axis_steps.y,axis_steps.z,axis_steps.w,axis_bounds.x,axis_bounds.y,axis_bounds.z,axis_bounds.w])
	var draw: Dictionary={"key":command.texture,"secondary":secondary_key,"coefficient":coefficient_key,"linear":false,"blend":command.blend,
		"opacity":command.opacity,"scissor":dst,"constants":constants.to_byte_array()}
	if not perspective.is_empty():draw.perspective=perspective
	if color_filters!=null:draw.filters=color_filter_key
	if mix_reciprocal_key!=String(command.texture):draw.mix_reciprocal=mix_reciprocal_key
	if horizontal!=null:draw.compute_span=64
	if mosaic!=null:
		draw.compute_span=axis_constants.x
		draw.compute_rows=axis_constants.x
	return {"ok":true,"draw":draw}


## Shared complete RGB1 source pair. The caller supplies its distinct
## live or retained native lifetime, not a CPU mixed cache image.
static func _compile_native_reciprocal_profile(input:Variant,packet:_Packet,forbidden:Array)->Dictionary:
	if not input is Dictionary or not _content_key(input.get("texture")) or input.texture in forbidden \
			 or not _int(input.get("texture_id"),1,4294967295) or not _decimal(input.get("revision")):
		return _fail("Malformed native reciprocal profile descriptor")
	var key:=String(input.texture)
	var profile:=packet.entry(key)
	if profile.is_empty() or profile.native_key!=key or int(profile.width)!=4096 or int(profile.height)!=1:
		return _fail("Native exact reciprocal allocation differs")
	var table:=packet.copy_rgba8(key)
	var hash:=HashingContext.new()
	if table.size()!=16384 or hash.start(HashingContext.HASH_SHA256)!=OK or hash.update(table)!=OK:
		return _fail("Native reciprocal reference storage differs")
	if hash.finish().hex_encode()!="3f6f51774a48dd9912c71d0dbbd1a1d0a231ee873fba8ff036afc712f9d9133c":
		return _fail("Native reciprocal reference profile differs")
	return {"ok":true,"key":key}


static func _compile_native_projected_mix(input:Variant,packet:_Packet,format:int,source_origin:Vector2i,
		source_extent:Vector2i,tex_size:Vector2i,primary_key:String,forbidden:Array,existing_profile:Variant=null)->Dictionary:
	if format not in [1,2] or not input is Dictionary or not _content_key(input.get("texture")) \
			or input.texture in forbidden or not _int(input.get("texture_id"),1,4294967295) \
			or not _decimal(input.get("revision")) or not _int(input.get("mix"),0,256) \
			or source_origin!=Vector2i.ZERO or source_extent!=tex_size:
		return _fail("Unqualified projected dual source")
	var key:=String(input.texture)
	var second_desc:=packet.entry(key)
	if second_desc.is_empty() or second_desc.native_key!=key or Vector2i(int(second_desc.width),int(second_desc.height))!=source_extent:
		return _fail("Retained projected dual source extent differs")
	if format==1:
		if input.has("profile") or input.has("reciprocal"):return _fail("RGB1 dual must not borrow ARGB profile")
		return {"ok":true,"key":key,"mix":int(input.mix),"argb":false}
	if input.get("profile")!="argb_q7_bgi16562_amd_q12":
		return _fail("Unqualified ARGB dual reciprocal profile")
	var reference:Variant=input.get("reciprocal")
	var profile_key:String
	if existing_profile!=null:
		# The projective pass already verified this exact same immutable
		# table; do not accept a different role or forged revision.
		if reference!=existing_profile:return _fail("ARGB dual differs from the projective reciprocal receipt")
		profile_key=String(existing_profile.texture)
	else:
		var checked:=_compile_native_reciprocal_profile(reference,packet,forbidden+[primary_key,key])
		if not checked.ok:return checked
		profile_key=checked.key
	return {"ok":true,"key":key,"mix":int(input.mix),"argb":true,"reciprocal":profile_key}


## Shared native projected virtual row input. Both geometry contracts
## validate the same source-height signed Q16 receipt, never raster pixels.
static func _compile_native_row_deform(row:Variant,packet:_Packet,source_extent:Vector2i,forbidden:Array)->Dictionary:
	if not row is Dictionary or not _content_key(row.get("texture")) or row.texture in forbidden \
			or not _int(row.get("texture_id"),1,4294967295) or not _decimal(row.get("revision")) \
			or not _vec(row.get("virtual_extent"),2) or not _int(row.virtual_extent[0],source_extent.x,8192) \
			or not _int(row.virtual_extent[1],source_extent.y,source_extent.y):
		return _fail("Native row deformation requires bounded virtual source")
	var extent:=Vector2i(int(row.virtual_extent[0]),int(row.virtual_extent[1]))
	if extent.x*extent.y>16*1024*1024:return _fail("Native row deformation requires bounded virtual source")
	var key:=String(row.texture)
	var row_desc:=packet.entry(key)
	if row_desc.is_empty() or row_desc.native_key!=key or int(row_desc.width)!=1 or int(row_desc.height)!=source_extent.y:
		return _fail("Native row coefficients absent or mismatched")
	var row_bytes:=packet.copy_rgba8(key)
	if row_bytes.size()!=source_extent.y*4:return _fail("Native row coefficient storage differs")
	for i in range(0,row_bytes.size(),4):
		var offset:=row_bytes.decode_s32(i)
		if (offset>>16)<-8192 or (offset>>16)>8192:return _fail("Native row coefficient outside signed bounds")
	return {"ok":true,"key":key,"extent":extent}


## One strict immutable ordered filter plane for every qualified
## transformed Sprite sampler. Never infer ownership from a color value.
static func _compile_native_color_filters(filters:Variant,packet:_Packet,forbidden:Array,plain_initializer:bool=false)->Dictionary:
	if not filters is Dictionary or not _content_key(filters.get("texture")) or filters.texture in forbidden \
			or not _int(filters.get("texture_id"),1,4294967295) or not _decimal(filters.get("revision")) \
			or not _int(filters.get("count"),1,16):
		return _fail("Malformed native transformed color filter")
	var count:=int(filters.count)
	var key:=String(filters.texture)
	var plane:=packet.entry(key)
	if plane.is_empty() or plane.native_key!=key or int(plane.width)!=2 or int(plane.height)!=count:
		return _fail("Native color filter allocation differs")
	var records:=packet.copy_rgba8(key)
	if records.size()!=count*8:return _fail("Native color filter record storage differs")
	var prior_slot:=-1
	for i in count:
		var packed:=records.decode_u32(i*8)
		var slot:=packed&255
		var kind:=(packed>>8)&255
		if slot<=prior_slot or slot>=16 or kind<1 or kind>5:return _fail("Native color filter slot order or kind differs")
		if i==0 and plain_initializer and kind==3 and (packed>>16)!=0 and records.decode_u32(4)==0:
			return _fail("Native plain first black filter requires a defined destination")
		prior_slot=slot
	return {"ok":true,"key":key,"count":count}


## Source-qualified 1.656.2 projective intermediate. The packet carries
## raw source pixels, a bounded 8-word row descriptor per raster row,
## and an immutable measured reciprocal table. Validate before recording.
static func _compile_perspective(command:Dictionary,packet:_Packet,project:Variant,
		extent:Vector2i,source_origin:Vector2i,source_extent:Vector2i,crop:Rect2i)->Dictionary:
	if not project is Dictionary or project.get("kind")!="perspective_bgi16562_amd_q12" \
			or command.blend not in ["legacy_rgb_alpha7","legacy_rgbx_arithmetic","legacy_rgbx_copy_interpolation","legacy_rgbx_fade","legacy_rgbx_mask_channel"] \
			or command.ignore_source_alpha or int(command.native_bitmap_format)!=2 or command.sampling!="nearest" \
			or extent.y>8191 or extent.x*extent.y>16*1024*1024 \
			or not _vec(project.get("extent"),2) or not _int(project.extent[0],extent.x,extent.x) \
			or not _int(project.extent[1],extent.y,extent.y) or not _int(project.get("source_format"),1,2) \
			or not project.get("direct") is bool or bool(project.direct)!=(project.get("color_filters")==null and int(command.native_blend) in [0,1,0x20]) \
			or (int(project.source_format)==1 and int(command.native_blend)==0xff and int(command.native_bitmap_parameter)==3) \
			or not _vec(project.get("span_rows"),2) or not _int(project.span_rows[0],0,extent.y) \
			or not _int(project.span_rows[1],0,extent.y-int(project.span_rows[0])) \
			or not Rect2i(Vector2i.ZERO,extent).encloses(crop) or not crop.has_area() \
			or source_extent.x<1 or source_extent.y<1 or source_extent.x>8192 or source_extent.y>8192:
		return _fail("Unqualified native perspective source or reference")
	for field:String in ["native_rgbx_fixed16_sample","native_rgbx_vector_sample","native_rgbx_horizontal_filter",
			"native_rgbx_mosaic","native_rgbx_displacement","native_rgbx_secondary","native_rgbx_mask"]:
		if command.get(field)!=null:return _fail("Native perspective cannot borrow another raster operation")
	var row_desc:Variant=project.get("rows")
	var reciprocal_desc:Variant=project.get("reciprocal")
	for input:Variant in [row_desc,reciprocal_desc]:
		if not input is Dictionary or not _content_key(input.get("texture")) or input.texture==command.texture \
				or not _int(input.get("texture_id"),1,4294967295) or not _decimal(input.get("revision")):
			return _fail("Malformed native perspective coefficient descriptor")
	if row_desc.texture==reciprocal_desc.texture:return _fail("Aliased native perspective coefficients")
	var rows:=packet.entry(row_desc.texture)
	if rows.is_empty() or rows.native_key!=row_desc.texture or int(rows.width)!=8 or int(rows.height)!=extent.y+1:
		return _fail("Native perspective exact row allocation differs")
	var verified_profile:=_compile_native_reciprocal_profile(reciprocal_desc,packet,[command.texture,row_desc.texture])
	if not verified_profile.ok:return verified_profile
	var bytes:=packet.copy_rgba8(row_desc.texture)
	if bytes.size()!=32*(extent.y+1):return _fail("Native perspective row table storage differs")
	var first_raw:=int(project.span_rows[0])
	var end_raw:=first_raw+int(project.span_rows[1])
	if first_raw==end_raw and first_raw!=0:return _fail("Malformed empty native perspective span range")
	for i in range(3,8):
		if bytes.decode_u32(i*4)!=0:return _fail("Native perspective row header reserved fields differ")
	for i in 3:
		var first_word:=bytes.decode_u32((first_raw+1)*32+20+i*4) if first_raw<end_raw else 0
		if bytes.decode_u32(i*4)!=first_word:return _fail("Native perspective first raw row receipt differs")
	var first_visible:=maxi(first_raw,crop.position.y)
	var increments:Array[float]=[]
	for i in 3:
		var step:=bytes.decode_float((first_visible+1)*32+20+i*4) if first_visible<end_raw else 0.0
		if not is_finite(step):return _fail("Native perspective clipped first step is not finite")
		increments.append(step)
	for y in extent.y:
		var at:=(y+1)*32
		var left:=bytes.decode_s32(at)
		var right:=bytes.decode_s32(at+4)
		var in_raw:=y>=first_raw and y<end_raw
		if left==2147483647 and right==-2147483648:
			for i in range(2,8):
				if (not in_raw or i<5) and bytes.decode_u32(at+i*4)!=0:return _fail("Malformed native empty perspective row")
				if in_raw and i>=5 and not is_finite(bytes.decode_float(at+i*4)):return _fail("Nonfinite empty native perspective row step")
			continue
		if not in_raw or left>right or left< -8192 or right>16384 or left>=extent.x or right<0:
			return _fail("Native perspective span lies outside bounds")
		for lane in range(2,8):
			if not is_finite(bytes.decode_float(at+lane*4)):return _fail("Nonfinite native perspective row")
		if y<crop.position.y or y>=crop.end.y or right<crop.position.x or left>=crop.end.x:continue
		left-=crop.position.x;right-=crop.position.x
		var count:=float(mini(right,crop.size.x-1)-maxi(left,0)+1)
		var minimum_w:=0.0
		for lane in 3:
			var value:=bytes.decode_float(at+8+lane*4)
			var step:=bytes.decode_float(at+20+lane*4)
			if not is_finite(value) or not is_finite(step):return _fail("Nonfinite native perspective row")
			if left<1:
				var product:=PackedFloat32Array([step*float(left)])[0]
				value=PackedFloat32Array([value-product])[0]
			var delta:=step if project.direct else increments[lane]
			var end:=value+count*delta
			var error:=(absf(value)+count*absf(delta)+1.0)*(count+1.0)*0.00000011920928955078125
			var lo:=minf(value,end)-error
			var hi:=maxf(value,end)+error
			if lane==0:
				minimum_w=lo
				if not is_finite(lo) or lo<pow(2.0,-24.0) or hi>pow(2.0,24.0):return _fail("Native perspective reciprocal domain exceeds qualification")
			elif not is_finite(lo) or not is_finite(hi) or maxf(absf(lo),absf(hi))/minimum_w>32000.0:
				return _fail("Native perspective fixed coordinate exceeds qualification")
	var deform_key:=String(command.texture)
	var virtual_width:=0
	if project.get("row_deform")!=null:
		var deform:=_compile_native_row_deform(project.row_deform,packet,source_extent,[command.texture,row_desc.texture,reciprocal_desc.texture])
		if not deform.ok:return deform
		deform_key=deform.key
		virtual_width=deform.extent.x
	var secondary_key:=String(command.texture)
	var mix:=0
	var mix_kind:=0
	if project.get("source_mix")!=null:
		var primary:=packet.entry(command.texture)
		var full_size:=Vector2i(int(primary.width),int(primary.height))
		var forbidden:Array=[row_desc.texture,reciprocal_desc.texture]
		if virtual_width>0:forbidden.append(deform_key)
		var source_mix:=_compile_native_projected_mix(project.source_mix,packet,int(project.source_format),source_origin,source_extent,full_size,String(command.texture),forbidden,reciprocal_desc)
		if not source_mix.ok:return source_mix
		secondary_key=source_mix.key
		mix=source_mix.mix
		mix_kind=2 if source_mix.argb else 1
	var filter_key:=String(command.texture)
	var filter_count:=0
	if project.get("color_filters")!=null:
		var filters:=_compile_native_color_filters(project.color_filters,packet,
			[command.texture,row_desc.texture,reciprocal_desc.texture,deform_key,secondary_key])
		if not filters.ok:return filters
		filter_key=filters.key
		filter_count=filters.count
	return {"ok":true,"receipt":{"rows":String(row_desc.texture),"reciprocal":String(reciprocal_desc.texture),
		"deform":deform_key,"secondary":secondary_key,"filters":filter_key,"extent":crop.size,
		"constants":PackedInt32Array([source_origin.x,source_origin.y,source_extent.x,source_extent.y,
			crop.size.x,crop.size.y,int(project.source_format),virtual_width,mix_kind,mix,filter_count,int(project.direct),
			crop.position.x,crop.position.y,first_raw,end_raw]).to_byte_array()}}


## Original descriptor-local inclusive clip converted to half-open geometry.
static func _vector_descriptor_clip(original: Rect2i, clip: Rect2i) -> Rect2i:
	var local:=Rect2i(Vector2i.ZERO,original.size).intersection(clip)
	if not local.has_area():return original
	return Rect2i(original.position+local.position,local.size)
