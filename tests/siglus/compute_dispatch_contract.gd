extends RefCounted

const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")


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
	real_backend.free_rt_buffer(target)
