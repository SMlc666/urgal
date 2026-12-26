extends RefCounted

const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")

class UnavailableEffectBackend extends Backend:
	func _ensure_effect_pipeline(_width: int, _height: int) -> Dictionary:
		return {"ok": false, "error": "test: attachment-less fragment pipeline unsupported"}


static func run(check: Callable, real_backend: Variant) -> void:
	var cold := Backend.new()
	var empty_params := PackedFloat32Array()
	check.call(not cold.dispatch_sprite_2d(RID(), 1, 1, "", "", {}, empty_params).ok,
		"Uninitialized compute does not synthesize dispatch success")
	if real_backend == null:
		return
	var initial := PackedByteArray([12, 34, 56, 255])
	var target: RID = real_backend.create_rt_buffer(initial)
	check.call(target.is_valid(), "Compute dispatch contract acquired a real storage buffer")
	if not target.is_valid(): return
	# Full 1x1 scissor and rect, no texture/mask, solid green, replace blend.
	var params := PackedFloat32Array([
		1, 1, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1,
		1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 1, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0,
	])
	params.resize(64) # No per-sprite effect.
	check.call(not real_backend.dispatch_sprite_2d(RID(), 1, 1, "", "", {}, params).ok,
		"Missing borrowed compute storage refuses before recording")
	check.call(not real_backend.dispatch_sprite_2d(target, 0, 1, "", "", {}, params).ok,
		"Zero-width compute grid refuses before recording")
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, empty_params).ok,
		"Empty compute parameters refuse before recording")
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, params.slice(0, 44)).ok,
		"Short nonempty sprite parameter buffer refuses before recording")
	var overlay_params := params.duplicate()
	overlay_params[32] = 5.0
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, overlay_params).ok
		and not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, overlay_params, target).ok,
		"Overlay refuses absent or aliased live-target backdrop")
	check.call(not real_backend.snapshot_overlay_backdrop(target, 1, 1, target).ok
		and not real_backend.snapshot_overlay_backdrop(target, 0, 1).ok,
		"GPU copy refuses aliased and invalid-size input")
	var copied: Dictionary = real_backend.snapshot_overlay_backdrop(target, 1, 1)
	check.call(copied.ok and copied.rid != target and real_backend.readback_rt_buffer(copied.rid) == initial,
		"GPU-only snapshot independently contains the exact original pixel")
	check.call(real_backend.readback_rt_buffer(target) == initial,
		"Refused compute commands do not mutate the borrowed buffer")
	check.call(real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, params).ok
		and real_backend.readback_rt_buffer(target) == PackedByteArray([0, 255, 0, 255]),
		"A valid compute dispatch writes an exact green pixel to the same borrowed buffer after refusals")
	if copied.ok:
		check.call(real_backend.readback_rt_buffer(copied.rid) == initial,
			"Writing the source target does not mutate an earlier GPU snapshot")
		var reused: Dictionary = real_backend.snapshot_overlay_backdrop(target, 1, 1, copied.rid)
		check.call(reused.ok and reused.rid == copied.rid and real_backend.readback_rt_buffer(copied.rid) == PackedByteArray([0,255,0,255]),
			"Refreshing the next group copies new pixels into the same owned allocation")
		real_backend.free_rt_buffer(copied.rid)
	# A dual-source effect using one immutable entry for both roles creates
	# one optional sampled image, not a copy or an ordinary storage upload.
	var t_id := 1000001
	var t_data := PackedByteArray([17, 29, 43, 255, 17, 29, 43, 255, 17, 29, 43, 255, 17, 29, 43, 255])
	var textures := {"wipe": {"id": t_id, "width": 2, "height": 2, "rgba8": t_data}}
	var eff := params.duplicate()
	eff[2] = 2.0; eff[3] = 2.0; eff[35] = 1.0
	eff[52] = 10.0; eff[53] = 2.0; eff[54] = 2.0
	eff[56] = 1.0; eff[57] = 1.0; eff[61] = 1.0; eff[62] = 1.0
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "wipe", "", textures, eff).ok,
		"Active dual-source wipe refuses a missing secondary texture")
	check.call(real_backend.dispatch_sprite_2d(target, 1, 1, "wipe", "", textures, eff, RID(), "wipe").ok
		and real_backend.readback_rt_buffer(target) == PackedByteArray([17, 29, 43, 255]),
		"Sampled mip texture dispatch renders the exact shared-source color")
	var mip_rid: RID = real_backend._effect_tex_rids.get(t_id, RID())
	check.call(mip_rid.is_valid() and not real_backend._tex_rids.has(t_id)
		and real_backend.dispatch_sprite_2d(target, 1, 1, "wipe", "", textures, eff, RID(), "wipe").ok
		and real_backend._effect_tex_rids.get(t_id, RID()) == mip_rid,
		"Dual-source mip binding shares one cached sampled RID with no storage duplicate")
	var old_framebuffer: RID = real_backend._effect_framebuffer
	var pipeline: RID = real_backend._effect_pipeline
	var resized_target: RID = real_backend.create_rt_buffer(PackedByteArray([0,0,0,255,0,0,0,255]))
	var resized := eff.duplicate()
	resized[0] = 2.0; resized[6] = 2.0; resized[10] = 2.0
	check.call(real_backend.dispatch_sprite_2d(resized_target, 2, 1, "wipe", "", textures, resized, RID(), "wipe").ok
		and real_backend.readback_rt_buffer(resized_target) == t_data.slice(0, 8)
		and real_backend._effect_pipeline == pipeline and real_backend._effect_tex_rids.get(t_id, RID()) == mip_rid
		and real_backend._effect_framebuffer != old_framebuffer and not real_backend._rd.framebuffer_is_valid(old_framebuffer),
		"Resizing the attachment-less effect framebuffer reuses the pipeline and sampled image and frees the old framebuffer")
	real_backend.free_rt_buffer(resized_target)
	real_backend.invalidate_texture(t_id)
	check.call(not real_backend._effect_tex_rids.has(t_id) and not real_backend._rd.texture_is_valid(mip_rid),
		"Retiring the last backing entry frees its optional sampled image")
	real_backend.free_rt_buffer(target)
	# A device incapable of the fragment path must refuse, never silently
	# run an ordinary sprite or emit a successful visual receipt.
	var unavailable := UnavailableEffectBackend.new()
	var ready := unavailable.initialize()
	check.call(ready.ok, "Unsupported-effect test initialized ordinary Vulkan")
	if ready.ok:
		var fallback_target := unavailable.create_rt_buffer(initial)
		var refused := unavailable.dispatch_sprite_2d(fallback_target, 1, 1, "wipe", "", textures, eff, RID(), "wipe")
		check.call(not refused.ok and unavailable.readback_rt_buffer(fallback_target) == initial
			and unavailable._effect_tex_rids.is_empty(), "Unavailable fragment effect fails without changing the target or falling back")
		unavailable.free_rt_buffer(fallback_target)
	unavailable.dispose()
