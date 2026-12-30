extends RefCounted

const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const Images := preload("res://addons/urgal_core/render/urgal_rd_transient_image_targets.gd")
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const IR := preload("res://addons/urgal_core/render/urgal_render_ir.gd")


static func _sample_plan() -> Dictionary:
	var normalized := IR.normalize_draw_plan({
		"schema_version": 1, "logical_width": 5, "logical_height": 3,
		"wipe": {"wipe_type": 200, "option": [0,1,1], "progress": 0.0,
			"current": [{"visible": true, "image_key": "curr", "fit": "FullScreen"}],
			"next": [{"visible": true, "image_key": "next", "fit": "FullScreen"}]}})
	return normalized.plan if normalized.ok else {}


static func _admitted(r: Renderer, plan: Dictionary) -> bool:
	var prepared := r.build_rd_pass_descriptors(plan)
	return prepared.ok and r._sampled_wipe_scope(plan, prepared).ok


static func _fill(pixel: PackedByteArray) -> PackedByteArray:
	var all := PackedByteArray()
	for i in 15: all.append_array(pixel)
	return all


static func run(check: Callable, vulkan: bool) -> void:
	var r := Renderer.new()
	var plan := _sample_plan()
	check.call(not plan.is_empty() and _admitted(r, plan), "Sampled WIPE admits explicit independent ordinary scenes")
	if plan.is_empty(): return
	# Names are actual binding values, never fixed to a particular title's
	# current and next RT, and no missing scene is synthesized.
	var renamed := plan.duplicate(true)
	renamed.passes[1].render_target = "new-current"
	for cmd: Dictionary in renamed.passes[1].commands: cmd.render_target = "new-current"
	renamed.passes[3].commands[0].texture_keys.current = "new-current"
	check.call(_admitted(r, renamed), "Sampled target proof follows the explicit renamed binding")
	var invalid := plan.duplicate(true)
	invalid.passes[3].commands[0].texture_keys.current = "unproduced"
	check.call(not _admitted(r, invalid), "Missing typed scene is not synthesized")
	invalid = plan.duplicate(true)
	invalid.passes[3].commands[0].texture_keys.current = "rt_next"
	check.call(not _admitted(r, invalid), "Aliased typed scene pair is refused")
	invalid = plan.duplicate(true)
	invalid.passes[1].clear_color = null
	check.call(not _admitted(r, invalid), "Implicit or historic scene clear is refused")
	invalid = plan.duplicate(true)
	invalid.passes[1].commands[0].blend_state = {"blend": "Overlay"}
	check.call(_admitted(r, invalid) and r._sampled_wipe_scope(invalid,r.build_rd_pass_descriptors(invalid)).targets.rt_current,
		"Typed Overlay requires its real same-format snapshot capability")
	invalid = plan.duplicate(true)
	invalid.passes[1].commands[0].texture_keys.tex0 = "rt_next"
	check.call(not _admitted(r, invalid), "Cross-target/history draw not admitted")
	invalid = plan.duplicate(true)
	invalid.passes[3].commands[0].uniforms.wipe_type = 230
	check.call(not _admitted(r, invalid), "Native mosaic without its actual effect constants is refused")
	invalid = plan.duplicate(true)
	invalid.passes[3].commands[0].uniforms.wipe_type = 777
	check.call(not _admitted(r, invalid), "Unknown transition selector is never qualified")
	invalid = plan.duplicate(true)
	invalid.passes[3].commands[0].uniforms.wipe_type = 900
	invalid.passes[3].commands[0].uniforms.option = [1]
	invalid.passes[3].commands[0].texture_keys.mask = "native-mask"
	check.call(_admitted(r, invalid) and not r._sampled_wipe_scope(invalid,r.build_rd_pass_descriptors(invalid)).upstream_reference_fallback,
		"Actual immutable external mask binding is admitted without reference fallback")
	invalid.passes[3].commands[0].texture_keys.mask = null
	check.call(_admitted(r, invalid) and r._sampled_wipe_scope(invalid,r.build_rd_pass_descriptors(invalid)).upstream_reference_fallback,
		"Absent authored mask explicitly carries upstream-reference fallback instead of claiming original effect")
	invalid.passes[3].commands[0].texture_keys.mask = "rt_current"
	check.call(not _admitted(r, invalid), "Mutable target cannot masquerade as immutable wipe mask")
	invalid = plan.duplicate(true)
	invalid.passes[3].commands[0].kind = "page_wipe"
	invalid.passes[3].commands[0].uniforms.wipe_type = 300
	check.call(not _admitted(r, invalid), "Approximate page without native projected geometry is refused")
	var cold := Images.new(null, null, null)
	check.call(not cold.supported() and not cold.create_cleared(Vector2i(1,1), Color.RED).is_valid()
		and not cold.retire(RID()), "No device or owner cannot fabricate typed image")
	if not vulkan:
		check.call(not r.execute_sampled_wipe_validation(plan).ok and r.get_last_execution_backend().is_empty(),
			"Required sampled WIPE cannot silently use software on headless")
		r.dispose_rd()
		print("SAMPLED_WIPE_GPU=NOT_RUN")
		return

	var ready := r.set_backend_mode("rd_vulkan")
	check.call(ready.ok, "Sampled WIPE opens actual local device")
	if not ready.ok: return
	var backend: UrgalSiglusRdGpuBackend = r._rd_backend
	var enabled := backend.enable_sampled_wipe_targets()
	check.call(enabled.ok, "Actual storage/sampling/transfer RGBA8 capability and both shader variants required")
	if not enabled.ok: r.dispose_rd(); return
	var owner: Images = backend._image_targets
	var unrelated := Images.new(backend._rd, Batch.new(backend._rd), backend._texture_cache)
	var other := Images.new(backend._rd, backend._batch, backend._texture_cache)
	check.call(not unrelated.supported() and not owner.create_cleared(Vector2i(2,1), Color.RED).is_valid(),
		"Foreign batch or inactive frame cannot allocate typed attachments")
	check.call(backend.begin_frame_batch(true), "Typed ownership negative control owns one frame")
	var target := owner.create_cleared(Vector2i(2,1), Color.RED)
	check.call(target.is_valid() and owner.storage_uniform(0,target,Vector2i(2,1)) != null
		and owner.sampled_uniform(2,target,Vector2i(2,1),true) != null
		and owner.storage_uniform(0,target,Vector2i(1,1)) == null
		and other.sampled_uniform(2,target,Vector2i(2,1),true) == null
		and backend.readback_rt_buffer(target).is_empty(),
		"Only the exact target owner, size and typed binding may borrow the attachment")
	check.call(owner.retire(target) and not owner.retire(target)
		and owner.sampled_uniform(2,target,Vector2i(2,1),true) == null,
		"Retired attachment is refused immediately; physical retirement stays in batch")
	backend.finish_frame_batch()
	var retired_stats: Dictionary = backend.get_batch_stats()
	check.call(retired_stats.clears == 1 and retired_stats.copies == 0 and retired_stats.readbacks == 0
		and retired_stats.submits == 1 and retired_stats.syncs == 1 and retired_stats.deferred == 0,
		"Typed clear and delayed free use the existing real batch lifetime")
	# Close before retiring to reproduce an exceptional held old target.
	# It may still be cleaned up, but reopening cannot lend it to a new plan.
	check.call(backend.begin_frame_batch(true), "Start target epoch for stale-borrow test")
	var stale := owner.create_cleared(Vector2i(1,1), Color.RED)
	backend.finish_frame_batch()
	check.call(backend.begin_frame_batch(true) and owner.storage_uniform(0,stale,Vector2i(1,1)) == null
		and owner.sampled_uniform(2,stale,Vector2i(1,1),true) == null
		and not owner.create_cleared(Vector2i(1,1),Color.BLUE).is_valid(),
		"Unretired prior-frame attachment cannot cross epoch or admit new allocation")
	check.call(owner.retire(stale), "Stale attachment remains explicitly cleanable")
	var fresh := owner.create_cleared(Vector2i(1,1),Color.BLUE)
	check.call(fresh.is_valid() and owner.storage_uniform(0,fresh,Vector2i(1,1)) != null
		and owner.sampled_uniform(2,stale,Vector2i(1,1),true) == null,
		"Fresh image remains usable after exact prior-frame retirement")
	owner.retire(fresh)
	backend.finish_frame_batch()
	check.call(backend.begin_frame_batch(true), "Begin sealed source-version owner control")
	var producer := owner.create_cleared(Vector2i(1,1),Color.RED)
	var lease := owner.seal(producer)
	check.call(lease != null and owner.storage_uniform(0,producer,Vector2i(1,1)) == null
		and owner.version_uniform(1,lease,Vector2i(1,1)) != null
		and other.version_uniform(1,lease,Vector2i(1,1)) == null
		and not owner.can_publish(lease),
		"Sealed produced image immutable, exact own source lease and active-before-fence publication refusal")
	backend.finish_frame_batch()
	check.call(owner.can_publish(lease) and owner.publish(lease) and not owner.publish(lease)
		and owner.version_count() == 1, "Only completed source image can publish exactly once")
	check.call(backend.begin_frame_batch(true) and owner.version_uniform(1,lease,Vector2i(1,1)) != null
		and owner.storage_uniform(0,producer,Vector2i(1,1)) == null,
		"Retained previous version still read-only on exact same owner across frames")
	var replacement := owner.create_cleared(Vector2i(1,1),Color.BLUE)
	var staged := owner.seal(replacement)
	check.call(staged != null and owner.version_uniform(1,staged,Vector2i(1,1)) != null
		and owner.version_uniform(1,lease,Vector2i(1,1)) != null,
		"Staged replacement and immutable old content have independent exact image identities")
	backend.finish_frame_batch()
	check.call(owner.retire_version(staged) and owner.version_count() == 1,
		"Failed-frame staged image retirement preserves old committed version")
	check.call(backend.begin_frame_batch(true) and owner.version_uniform(1,staged,Vector2i(1,1)) == null
		and owner.version_uniform(1,lease,Vector2i(1,1)) != null
		and owner.retire_version(lease), "Retired provisional lease cannot return; accepted old token can cleanly retire")
	backend.finish_frame_batch()
	check.call(owner.version_count() == 0 and owner.transient_count() == 0,
		"All sealed and transient image allocations released")
	var current := PackedByteArray([17, 131, 251, 255])
	var next := PackedByteArray([199, 23, 47, 255])
	check.call(r.register_texture("curr", 1, 1, current).ok and r.register_texture("next", 1, 1, next).ok,
		"Actual immutable sprite sources registered")
	for p in [0.0, 1.0]:
		plan.passes[3].commands[0].uniforms.progress = p
		var baseline := r.execute_draw_plan(plan)
		var result := r.execute_sampled_wipe_validation(plan)
		var expected := _fill(next if p == 0.0 else current)
		check.call(baseline.ok and result.ok and baseline.rgba8 == expected and result.rgba8 == expected,
			"Image sprite writes and exact WIPE endpoint preserve independent known pixels")
		if result.ok:
			var stats: Dictionary = result.batch_stats
			check.call(result.sampled_wipe_targets == 2 and stats.clears == 2 and stats.copies == 0
				and stats.readbacks == 1 and stats.dispatches == 3 and stats.submits == 1 and stats.syncs == 1
				and stats.pending == 0 and stats.deferred == 0 and not stats.active
				and r._rd_backend._image_targets._targets.is_empty(),
				"Two direct image attachments, no scene copies, one aggregate readback boundary, all retired")
	# No sprite draw at all: known transparent and opaque clears must survive
	# actual texel fetch, including JSON-double byte rounding before Color.
	var clear_plan := plan.duplicate(true)
	clear_plan.passes[0].clear_color = [13.0/255, 149.0/255, 177.0/255, 1]
	clear_plan.passes[1].commands.clear()
	clear_plan.passes[1].clear_color = [0.91, 0.31, 0.73, 0.0]
	clear_plan.passes[2].commands.clear()
	clear_plan.passes[2].clear_color = [16.5/255, 128.49/255, 250.5/255, 1]
	for p in [0.0,1.0]:
		clear_plan.passes[3].commands[0].uniforms.progress = p
		var result := r.execute_sampled_wipe_validation(clear_plan)
		var expected := _fill(PackedByteArray([17,128,251,255] if p == 0.0 else [13,149,177,255]))
		check.call(result.ok and result.rgba8 == expected and result.batch_stats.clears == 2
			and result.batch_stats.copies == 0 and result.batch_stats.dispatches == 1,
			"Typed clear-only scenes retain exact RGBA and transparent-under semantics")
	r.dispose_rd()
