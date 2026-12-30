extends RefCounted

const Session := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const TextureCapture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")

# This adapter uses the existing authored native-lease fixture provider. The
# owner-facing positive generation is the explicit replay clock, not a claim
# about commercial game/source execution. Both real GPU consumers use one
# exact complete texture packet and the verified ordinary plan.
static func _capture(stream: TextureCapture, lease: Object, row: Dictionary, generation: int) -> Dictionary:
	lease.rows = row.textures
	lease.frame_index = generation
	return stream.capture(lease, {}, generation)


static func _wait(tree: SceneTree, session: Session, mode: String, generation := 0) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		var receipt: Dictionary
		match mode:
			"render": receipt = session.poll()
			"capture": receipt = session.take_capture(generation)
			"close": receipt = session.poll_close()
		if not receipt.is_empty(): return receipt
		await tree.process_frame
	return {"ok": false, "error": "Actual resident session receipt timed out: " + mode}


# Actual GPU work and Texture2DRD marker happen first. This test-only
# scene refusal changes no renderer/device result and fabricates no pixels.
class RefusingDisplay extends Framebuffer:
	var refuse_next := false
	var refusals := 0
	func present_resident(resident: Texture2DRD, size: Vector2i) -> bool:
		if refuse_next:
			refuse_next = false
			refusals += 1
			return false
		return super.present_resident(resident,size)


static func _surface(tree: SceneTree, size: Vector2i, allow_scene_refusal := false) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	tree.root.add_child(viewport)
	var display: Framebuffer = RefusingDisplay.new() if allow_scene_refusal else Framebuffer.new()
	viewport.add_child(display)
	display.size = Vector2(size)
	display.configure(size.x, size.y)
	return {"viewport": viewport, "display": display}


# queue_free only schedules deletion. The actual owners used by this GPU
# fixture must be gone before reporting completed teardown or quitting.
static func retire_viewports(tree: SceneTree, viewports: Array, timeout_ms := 8000) -> bool:
	var witnesses: Array[WeakRef] = []
	var ids := {}
	for viewport: Variant in viewports:
		if not is_instance_valid(viewport) or not viewport is SubViewport or ids.has(viewport.get_instance_id()):
			return false
		ids[viewport.get_instance_id()] = true
		witnesses.append(weakref(viewport))
	for viewport: SubViewport in viewports:
		viewport.queue_free()
	var deadline := Time.get_ticks_msec() + timeout_ms
	while true:
		var remaining := false
		for witness: WeakRef in witnesses:
			if witness.get_ref() != null: remaining = true
		if not remaining: return true
		if Time.get_ticks_msec() >= deadline: return false
		await tree.process_frame
	return false


static func _canvas_pixels(tree: SceneTree, viewport: SubViewport) -> PackedByteArray:
	for i in 3: await tree.process_frame
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	return image.get_data() if image != null else PackedByteArray()


static func _canvas_matches(tree: SceneTree, actual: Dictionary, reference: Dictionary,
		size: Vector2i, pixels: PackedByteArray) -> PackedByteArray:
	for item: Dictionary in [actual, reference]:
		item.viewport.size = size
		item.display.size = Vector2(size)
	if not reference.display.present_rgba8(size, pixels): return PackedByteArray()
	for i in 3: await tree.process_frame
	await RenderingServer.frame_post_draw
	var a: Image = actual.viewport.get_texture().get_image()
	var b: Image = reference.viewport.get_texture().get_image()
	if a == null or b == null or a.get_size() != size or b.get_size() != size \
			or a.get_format() != b.get_format() or a.get_data() != b.get_data(): return PackedByteArray()
	return a.get_data()


static func _fail(error: String) -> Dictionary: return {"ok": false, "error": error}


## A structurally valid draw after the complete direct WIPE output, so the
## candidate spare actually changes before its late transform refusal.
static func direct_late_failure(plan: Dictionary) -> Dictionary:
	var bad: Dictionary = plan.duplicate(true)
	var malformed := {}
	for p: Dictionary in bad.passes:
		for cmd: Dictionary in p.commands:
			if cmd.kind == "sprite_2d":
				malformed = cmd.duplicate(true)
				break
		if not malformed.is_empty(): break
	if malformed.is_empty(): return {}
	malformed.transform = {"scale":[1.0]}
	malformed.pass_name = "main"
	malformed.render_target = "swapchain"
	var tail: Dictionary = bad.passes.back()
	if tail.name in ["wipe_composite","page_wipe_300","page_wipe_301"]:
		bad.passes.append({"name":"main","render_target":"swapchain","clear_color":null,"commands":[malformed]})
	else:
		if tail.render_target != "swapchain" or tail.name != "main": return {}
		tail.commands.append(malformed)
	return bad


static func direct_scene_clears(plan: Dictionary) -> int:
	for p: Dictionary in plan.passes:
		for cmd: Dictionary in p.commands:
			if cmd.kind in ["wipe_composite","page_wipe"]: return 3
	return 1


static func _direct_receipt(receipt: Dictionary, direct: bool, plan: Dictionary) -> bool:
	if not direct: return true
	var stats: Dictionary = receipt.get("submission_stats",{})
	return stats.get("direct_image_presentations") == 1 and stats.get("buffer_resolves") == 0 \
		and stats.get("clears",0) >= direct_scene_clears(plan) and stats.get("copies") == stats.get("image_copies") and stats.get("readbacks") == 0 and stats.get("submits") == 0 and stats.get("syncs") == 0


static func _exercise(tree: SceneTree, session: Session, local: Renderer, stream: TextureCapture,
		lease: Object, frames: Array, actual: Dictionary, reference: Dictionary, size: Vector2i, direct := false) -> Dictionary:
	var a: Dictionary = frames[0]
	var b: Dictionary = {}
	for row: Dictionary in frames:
		if row.expected != a.expected: b = row; break
	if b.is_empty(): return _fail("Resident session needs two independently verified distinct ordinary frames")
	var one := _capture(stream, lease, a, 1)
	if not one.ok: return one
	var plan1: Dictionary = a.plan.duplicate(true)
	if not local.apply_native_texture_packet(one.packet).ok: return _fail("Local packet reference failed")
	var local1 := local.execute_sampled_wipe_validation(plan1) if direct and direct_scene_clears(plan1)==3 else local.execute_draw_plan(plan1)
	if not local1.ok or local1.rgba8 != a.expected: return _fail("Independent local first source frame differs")
	var old_cpu: Texture2D = actual.display.texture
	if not session.submit_owned(plan1, one.packet, 1, true) or not session.is_pending() \
			or not plan1.is_read_only() or not plan1.passes.is_read_only() or actual.display.texture != old_cpu:
		return _fail("Session first frame was not a frozen single-flight scene handoff")
	# The source reader advances independently; this must neither mutate the
	# already handed-off first packet nor permit another in-flight submission.
	var two := _capture(stream, lease, b, 2)
	if not two.ok: return two
	var plan2: Dictionary = b.plan.duplicate(true)
	if session.submit_owned(plan2, two.packet, 2, true) or plan2.is_read_only():
		return _fail("One-flight session admitted or mutated an overlapping submission")
	var first := await _wait(tree, session, "render")
	if not first.ok or not _direct_receipt(first,direct,plan1) or first.generation != 1 or first.capture_status != "pending" or first.size != size:
		return _fail("Actual resident session first render receipt failed: " + str(first))
	# Deliberately retain the single authorized observer until after the next
	# frame is actually displayed. Another requested capture must report busy,
	# not steal the older generation or add an unbounded mailbox payload.
	var first_wrapper: Texture2DRD = actual.display.texture
	var first_canvas := await _canvas_matches(tree, actual, reference, size, a.expected)
	if first_canvas.is_empty() or actual.display.surface != null: return _fail("First scene binding not actually displayed")

	if not local.apply_native_texture_packet(two.packet).ok: return _fail("Local second reference packet failed")
	var local2 := local.execute_sampled_wipe_validation(plan2) if direct and direct_scene_clears(plan2)==3 else local.execute_draw_plan(plan2)
	if not local2.ok or local2.rgba8 != b.expected or not session.submit_owned(plan2, two.packet, 2, true):
		return _fail("Independent local or resident second frame failed")
	# Await actual display frames *without* polling/accepting the new receipt;
	# worker writes only a non-displayed target, so old canvas stays intact.
	var held_canvas := await _canvas_pixels(tree, actual.viewport)
	if held_canvas != first_canvas or actual.display.texture != first_wrapper or session.displayed_rid() != first.rid:
		return _fail("Pending resident frame overwrote the old displayed image")
	var second := await _wait(tree, session, "render")
	if not second.ok or not _direct_receipt(second,direct,plan2) or second.generation != 2 or second.rid == first.rid or second.size != size \
			or second.capture_status != "busy" or session.take_capture(2).ok:
		return _fail("Second accepted session frame lost its independent target or stole a pending observer")
	var captured := await _wait(tree, session, "capture", 1)
	if not captured.ok or captured.generation != 1 or captured.bytes != a.expected:
		return _fail("Older accepted capture changed after another frame was displayed")
	var second_wrapper: Texture2DRD = actual.display.texture
	var second_canvas := await _canvas_matches(tree, actual, reference, size, b.expected)
	if second_canvas.is_empty() or second_canvas == first_canvas: return _fail("Second visible scene differs or never advanced")

	var three := _capture(stream, lease, a, 3)
	if not three.ok or not session.submit_owned(a.plan.duplicate(true), three.packet, 3, true):
		return _fail("Third resident repaint could not enqueue")
	var third := await _wait(tree, session, "render")
	if not third.ok or not _direct_receipt(third,direct,a.plan) or third.generation != 3 or third.rid != first.rid or actual.display.texture != first_wrapper \
			or third.capture_status != "pending":
		return _fail("Resident session did not reuse first target/wrapper or admit a fresh observer after retirement")
	captured = await _wait(tree, session, "capture", 3)
	if not captured.ok or captured.generation != 3 or captured.bytes != a.expected \
			or (await _canvas_matches(tree, actual, reference, size, a.expected)) != first_canvas:
		return _fail("Reused first target did not present/capture the exact next frame")

	var four := _capture(stream, lease, b, 4)
	if not four.ok or not session.submit_owned(b.plan.duplicate(true), four.packet, 4):
		return _fail("Unobserved ordinary frame could not enqueue")
	var fourth := await _wait(tree, session, "render")
	if not fourth.ok or not _direct_receipt(fourth,direct,b.plan) or fourth.generation != 4 or fourth.rid != second.rid or actual.display.texture != second_wrapper \
			or fourth.capture_status != "not_requested" or session.take_capture(4).ok \
			or (await _canvas_matches(tree, actual, reference, size, b.expected)) != second_canvas:
		return _fail("Ordinary unobserved frame failed or performed an unrequested capture")

	var five := _capture(stream, lease, a, 5)
	var bad: Dictionary = direct_late_failure(a.plan) if direct else a.plan.duplicate(true)
	if bad.is_empty(): return _fail("Missing direct late failure control")
	if not direct: bad.schema_version = -1
	if not five.ok or not session.submit_owned(bad, five.packet, 5, true): return _fail("Actual invalid render control not queued")
	var refused := await _wait(tree, session, "render")
	if refused.ok or (direct and "invalid affine transform" not in refused.get("error","")) or refused.get("generation") != 5 or refused.get("packet") != five.packet \
			or not is_same(refused.get("plan"), bad) or session.take_capture(5).ok \
			or actual.display.texture != second_wrapper or session.displayed_rid() != second.rid \
			or (await _canvas_pixels(tree, actual.viewport)) != second_canvas:
		return _fail("Refused actual resident render changed the old display or lost the exact fallback packet")

	# Independently execute the exact resized plan through the qualified local
	# GPU renderer. This is a synthetic resize handoff control, not a claim
	# that the authored VM made an extra commercial resolution transition.
	var six := _capture(stream, lease, a, 6)
	var resized: Dictionary = a.plan.duplicate(true)
	var new_size := size + Vector2i(1, 1)
	resized.logical_size = [new_size.x, new_size.y]
	if not six.ok or not local.apply_native_texture_packet(six.packet).ok:
		return _fail("Resized local reference could not bind owned packet")
	var local6 := local.execute_sampled_wipe_validation(resized) if direct and direct_scene_clears(resized)==3 else local.execute_draw_plan(resized)
	if not local6.ok or not session.submit_owned(resized, six.packet, 6, true): return _fail("Resized actual resident frame not queued")
	if actual.display.texture != second_wrapper or (await _canvas_pixels(tree, actual.viewport)) != second_canvas:
		return _fail("Pending resize replaced the old visible frame")
	var sixth := await _wait(tree, session, "render")
	if not sixth.ok or not _direct_receipt(sixth,direct,resized) or sixth.generation != 6 or sixth.size != new_size or sixth.rid == second.rid \
			or first_wrapper.get_size() != Vector2.ZERO or second_wrapper.get_size() != Vector2.ZERO:
		return _fail("Resize did not bind a new target then detach both old wrappers")
	captured = await _wait(tree, session, "capture", 6)
	if not captured.ok or captured.generation != 6 or captured.bytes != local6.rgba8 \
			or (await _canvas_matches(tree, actual, reference, new_size, local6.rgba8)).is_empty():
		return _fail("Actual resized capture/visible scene differed from independent local renderer")
	var resized_wrapper: Texture2DRD = actual.display.texture

	# The final resize back creates a new wrapper. Begin shutdown while the
	# actual binding marker is still pending; scene must wait it, then detach
	# and retire. No late capture/receipt is admitted as a displayed frame.
	var seven := _capture(stream, lease, b, 7)
	if not seven.ok or not session.submit_owned(b.plan.duplicate(true), seven.packet, 7, true):
		return _fail("Final close-during-binding control not queued")
	var deadline := Time.get_ticks_msec() + 8000
	while session._binding.is_empty() and Time.get_ticks_msec() < deadline:
		if not session.poll().is_empty(): return _fail("Final resize lacked a distinct binding phase")
		if session._binding.is_empty(): await tree.process_frame
	if session._binding.is_empty() or actual.display.texture != resized_wrapper or not session.begin_close():
		return _fail("Could not close during queued actual Texture2DRD binding")
	var closed := await _wait(tree, session, "close")
	if not closed.ok or actual.display.texture != null or resized_wrapper.get_size() != Vector2.ZERO \
			or session.take_capture(7).ok or RenderingServer.get_rendering_device() == null:
		return _fail("Late binding/receipt teardown failed or destroyed the shared device")
	return {"ok": true, "exact_render_receipts": 5, "exact_capture_receipts": 3, "busy_observer_refused": true,
		"same_size_target_and_wrapper_reused": true, "rejected_frame_retained": true,
		"resized_visible_exact": true, "close_during_binding": true, "one_in_flight": true}


static func verify(tree: SceneTree, frames: Array, lease: Object, size: Vector2i, direct := false) -> Dictionary:
	var actual := _surface(tree, size)
	var reference := _surface(tree, size)
	var submissions := [0]
	actual.display.canvas_submitted.connect(func(_s: int, _t: int, _img: Image): submissions[0] += 1)
	var stream := TextureCapture.new()
	var session := Session.new(actual.display, func() -> Object: return Renderer.new(direct), stream.source())
	var local := Renderer.new()
	var ready := local.set_backend_mode("rd_vulkan")
	var result := ready
	if ready.ok:
		if local.bind_native_texture_stream(stream.source()):
			result = await _exercise(tree, session, local, stream, lease, frames, actual, reference, size,direct)
		else: result = _fail("Session independent local renderer could not bind source")
	if not session._closed:
		if not session._closing: session.begin_close()
		var disposed := await _wait(tree, session, "close")
		if result.ok and not disposed.ok: result = disposed
	local.dispose_rd()
	var retired := await retire_viewports(tree, [actual.viewport, reference.viewport])
	if result.ok and not retired: result = _fail("Resident session viewports did not retire")
	if result.ok and submissions[0] != 0: result = _fail("Resident session emitted unowned CPU presentation")
	if result.ok:
		result["cpu_submissions"] = 0
		if direct: result["direct_write_receipts"] = 5
		result["retired_viewports"] = 2
	return result


static func _history_versions(plan: Dictionary) -> Dictionary:
	var versions := {}
	for p: Dictionary in plan.passes:
		if p.has("target_version"):
			versions[p.render_target] = {"version":p.target_version,"size":p.target_size}
	return versions


static func _history_feedback(plan: Dictionary) -> bool:
	for p: Dictionary in plan.passes:
		for cmd: Dictionary in p.commands:
			if cmd.kind != "emote_sprite": continue
			if bool(cmd.uniforms.get("is_feedback",false)): return true
			for group: Dictionary in cmd.uniforms.get("stencil_groups",[]):
				for source: Dictionary in group.get("sources",[]):
					if bool(source.get("is_feedback",false)): return true
	return false


static func _history_change(prior: Dictionary, next: Dictionary) -> Dictionary:
	var produced := 0
	var reused := 0
	var retiring := 0
	for name: String in next:
		if prior.get(name,{}) == next[name]: reused += 1
		else: produced += 1
	for name: String in prior:
		if prior[name] != next.get(name,{}): retiring += 1
	return {"produced":produced,"reused":reused,"retiring":retiring,"prior":prior.size(),"next":next.size()}


static func _history_receipt_matches(receipt: Dictionary, expected: Dictionary, plan: Dictionary) -> bool:
	if not receipt.ok or not _direct_receipt(receipt,true,plan): return false
	var stats: Dictionary = receipt.get("submission_stats",{})
	if stats.get("clears") != direct_scene_clears(plan) + expected.produced or stats.get("history_candidate_versions") != expected.produced or stats.get("history_reused_versions") != expected.reused 			or stats.get("history_retiring_versions") != expected.retiring or stats.get("history_prior_versions") != expected.prior:
		return false
	if expected.produced + expected.retiring == 0:
		return not receipt.has("scene_commit_stats") # exact reuse has no extra stateful round trip
	var commit: Dictionary = receipt.get("scene_commit_stats",{})
	return commit == {"published_versions":expected.produced,"discarded_versions":0,"reused_versions":expected.reused,
		"retired_versions":expected.retiring,"retained_versions":expected.next}


static func _history_render(tree: SceneTree, session: Session, stream: TextureCapture, lease: Object,
		row: Dictionary, generation: int, plan: Dictionary, expected: Dictionary,
		actual: Dictionary, reference: Dictionary, size: Vector2i) -> Dictionary:
	var packet := _capture(stream,lease,row,generation)
	if not packet.ok: return packet
	var previous_rid := session.displayed_rid()
	if not session.submit_owned(plan,packet.packet,generation,true): return _fail("Chronological history frame not queued")
	if expected.produced + expected.retiring > 0:
		# A real rendered frame and accepted wrapper are not yet a completed
		# history receipt. Observe the exact asynchronous CPU commit phase,
		# which may never publish a capture or advance the scene owner early.
		var deadline := Time.get_ticks_msec()+8000
		while session._scene_commit.is_empty() and Time.get_ticks_msec()<deadline:
			if not session.poll().is_empty(): return _fail("History frame completed before exact scene commit")
			if session._scene_commit.is_empty(): await tree.process_frame
		if session._scene_commit.is_empty() or not session.is_pending() 				or session.displayed_rid() != previous_rid or session.take_capture(generation).ok:
			return _fail("The pending stateful scene advanced or admitted observation before commit")
	var receipt := await _wait(tree,session,"render")
	if not _history_receipt_matches(receipt,expected,plan) or receipt.generation != generation 			or receipt.capture_status != "pending": return _fail("Actual scene history commit receipt differs: "+str(receipt))
	var observed := await _wait(tree,session,"capture",generation)
	if not observed.ok or observed.bytes != row.expected: return _fail("Actual history resident capture differs from independently verified local output")
	var canvas := await _canvas_matches(tree,actual,reference,size,row.expected)
	if canvas.is_empty(): return _fail("Actual acknowledged version or ordinary successor canvas differs")
	return {"ok":true,"canvas":canvas,"receipt":receipt}


static func _exercise_history(tree: SceneTree, session: Session, stream: TextureCapture, lease: Object,
		frames: Array, actual: Dictionary, reference: Dictionary, size: Vector2i) -> Dictionary:
	var generation := 0
	var prior := {}
	var canvas := PackedByteArray()
	var accepted := 0
	var new_version_frames := 0
	var reuse_frames := 0
	var commits := 0
	var failed_feedback := 0
	var scene_refusals := 0
	var close_row := {}
	var display: RefusingDisplay = actual.display
	for row: Dictionary in frames:
		var versions := _history_versions(row.plan)
		var change := _history_change(prior,versions)
		if _history_feedback(row.plan) and change.produced > 0:
			if prior.is_empty() or canvas.is_empty() or failed_feedback != 0:
				return _fail("Expected one real previous-version feedback replacement")
			var old_rid := session.displayed_rid()
			var old_texture := display.texture
			# The malformed final producer follows the actual freshly staged
			# feedback image and actual WIPE; the old prior must survive.
			generation += 1
			var first := _capture(stream,lease,row,generation)
			var bad := direct_late_failure(row.plan)
			if not first.ok or bad.is_empty() or not session.submit_owned(bad,first.packet,generation,true):
				return _fail("Actual late feedback failure control not queued")
			var refused := await _wait(tree,session,"render")
			if refused.ok or "invalid affine transform" not in refused.get("error","") or refused.get("generation") != generation 					or session.take_capture(generation).ok or session.displayed_rid() != old_rid or display.texture != old_texture 					or (await _canvas_pixels(tree,actual.viewport)) != canvas:
				return _fail("Late feedback failure replaced accepted scene or admitted stale capture")
			failed_feedback += 1
			# The next candidate really finishes rendering with the same old
			# prior, then the scene refuses the valid new attachment. This
			# proves a completed GPU frame is not a history commit.
			generation += 1
			var second := _capture(stream,lease,row,generation)
			display.refuse_next = true
			if not second.ok or not session.submit_owned(row.plan.duplicate(true),second.packet,generation,true):
				return _fail("Actual scene refusal control not queued")
			refused = await _wait(tree,session,"render")
			var work: Dictionary = refused.get("submission_stats",{})
			if refused.ok or "binding could not be accepted" not in refused.get("error","") 					or not _direct_receipt(refused,true,row.plan) or work.get("history_candidate_versions") != change.produced 					or work.get("history_prior_versions") != change.prior or refused.has("scene_commit_stats") 					or display.refusals != 1 or session.take_capture(generation).ok 					or session.displayed_rid() != old_rid or display.texture != old_texture 					or (await _canvas_pixels(tree,actual.viewport)) != canvas:
				return _fail("Completed rejected scene committed feedback or changed the old display")
			scene_refusals += 1
		generation += 1
		var rendered := await _history_render(tree,session,stream,lease,row,generation,row.plan.duplicate(true),change,actual,reference,size)
		if not rendered.ok: return rendered
		canvas = rendered.canvas
		accepted += 1
		commits += int(change.produced + change.retiring > 0)
		prior = versions
		if change.produced > 0:
			if close_row.is_empty(): close_row = row
			new_version_frames += 1
			# Identical source version reuses its accepted image, no additional
			# stateful round trip, and independently matches actual canvas.
			generation += 1
			var same := _history_change(prior,versions)
			var again := await _history_render(tree,session,stream,lease,row,generation,row.plan.duplicate(true),same,actual,reference,size)
			if not again.ok or again.canvas != canvas or same.produced != 0 or same.reused != versions.size():
				return _fail("Same-version accepted resident image rerendered or changed pixels")
			canvas = again.canvas
			reuse_frames += 1
	if accepted != frames.size() or new_version_frames != 4 or reuse_frames != 4 or commits != 5 or failed_feedback != 1 or scene_refusals != 1 			or not prior.is_empty() or close_row.is_empty():
		return _fail("Incomplete actual chronological E-mote version/control coverage")
	# A distinct resized output produces a fresh version but remains in the
	# real queued Texture2DRD setter/barrier phase. Close must discard it.
	generation += 1
	var close_packet := _capture(stream,lease,close_row,generation)
	var close_plan: Dictionary = close_row.plan.duplicate(true)
	close_plan.logical_size = [size.x+1,size.y+1]
	var visible := display.texture
	if not close_packet.ok or not session.submit_owned(close_plan,close_packet.packet,generation,true):
		return _fail("Versioned close control could not enqueue")
	var deadline := Time.get_ticks_msec()+8000
	while session._binding.is_empty() and Time.get_ticks_msec()<deadline:
		if not session.poll().is_empty(): return _fail("Versioned close lacked separate actual binding barrier")
		if session._binding.is_empty(): await tree.process_frame
	if session._binding.is_empty() or display.texture != visible or session._scene_commit.size() != 0 or not session.begin_close():
		return _fail("Versioned scene advanced before close of pending binding")
	var closed := await _wait(tree,session,"close")
	if not closed.ok or closed.get("discarded_versions") != 1 or display.texture != null or session.take_capture(generation).ok:
		return _fail("Closing an unaccepted actual version did not discard its candidate")
	return {"ok":true,"exact_chronological_frames":accepted,"fresh_version_frames":new_version_frames,
		"same_version_exact_repeats":reuse_frames,"stateful_commits":commits,
		"late_feedback_rollback":failed_feedback,"complete_scene_refusal_rollback":scene_refusals,
		"close_discarded_versions":closed.discarded_versions}


static func verify_history_series(tree: SceneTree, frames: Array, lease: Object, size: Vector2i) -> Dictionary:
	var actual := _surface(tree,size,true)
	var reference := _surface(tree,size)
	var submissions := [0]
	actual.display.canvas_submitted.connect(func(_s: int,_t: int,_image: Image): submissions[0] += 1)
	var stream := TextureCapture.new()
	var session := Session.new(actual.display,func() -> Object: return Renderer.new(true),stream.source())
	var result := await _exercise_history(tree,session,stream,lease,frames,actual,reference,size)
	if not session._closed:
		if not session._closing: session.begin_close()
		var disposed := await _wait(tree,session,"close")
		if result.ok and not disposed.ok: result = disposed
	var retired := await retire_viewports(tree,[actual.viewport,reference.viewport])
	if result.ok and (not retired or submissions[0] != 0): result = _fail("History scene emitted CPU output or failed actual retirement")
	if result.ok:
		result["cpu_submissions"] = 0
		result["retired_viewports"] = 2
	return result


# Real headless device absence: verify the ordinary existing CPU image stays
# bound after an actual refusal. This is not a simulated GPU success.
class GeneratedSource:
	extends RefCounted
	func get_frame_index() -> int: return 1
	func is_instance_active() -> bool: return true
	func get_render_ir_texture_count() -> int: return 0
	func get_render_ir_texture_key(_i: int) -> String: return ""
	func get_render_ir_texture_width(_i: int) -> int: return 0
	func get_render_ir_texture_height(_i: int) -> int: return 0
	func get_render_ir_texture_rgba8(_i: int) -> PackedByteArray: return PackedByteArray()


static func verify_headless_refusal(tree: SceneTree, check: Callable) -> void:
	var display := Framebuffer.new()
	var pixels := PackedByteArray([20, 50, 70, 255])
	display.present_rgba8(Vector2i(1,1), pixels)
	var previous := display.texture
	var stream := TextureCapture.new()
	var source := GeneratedSource.new()
	var captured := stream.capture(source, {}, 1)
	var session := Session.new(display, func() -> Object: return Renderer.new(), stream.source())
	var plan := {"schema_version":1,"logical_size":[1,1],"passes":[{"name":"main","render_target":"swapchain","commands":[]}]}
	var foreign_stream := TextureCapture.new()
	var foreign := foreign_stream.capture(source, {}, 1)
	var invalid := plan.duplicate(true)
	invalid.bad = RefCounted.new()
	var thread := Thread.new()
	var thread_started := thread.start(func() -> bool: return session.submit_owned(plan, captured.packet, 1))
	var foreign_thread_accepted: bool = thread.wait_to_finish() if thread_started == OK else true
	check.call(not foreign_thread_accepted and not session.submit_owned(plan, foreign.packet, 1)
		and not session.submit_owned(plan, captured.packet, 2) and not session.submit_owned(invalid, captured.packet, 1)
		and not plan.is_read_only() and not session.is_pending(),
		"Foreign thread/owner, mismatched generation and non-JSON plan all fail without freezing or enqueueing")
	var queued: bool = captured.ok and session.submit_owned(plan, captured.packet, 1, true)
	check.call(queued and not session.submit_owned(plan, captured.packet, 1), "Resident session refuses overlapping headless attempt")
	if queued:
		var result := await _wait(tree, session, "render")
		check.call(not result.ok and result.get("generation") == 1 and result.get("packet") == captured.packet
			and is_same(result.get("plan"), plan) and plan.is_read_only() and not session.take_capture(1).ok
			and not session.submit_owned(plan, captured.packet, 1) and display.texture == previous
			and display.surface.image.get_data() == pixels,
			"Actual unavailable main device leaves complete old CPU image and exact fallback frame")
	session.begin_close()
	var disposed := await _wait(tree, session, "close")
	check.call(disposed.ok and display.texture == previous, "Unavailable resident session tears down without clearing independent CPU display")
	# Fault-inject only mailbox/control state on a genuinely unavailable
	# device, never a GPU target or rendered success. Fatal state must be
	# terminal for normal submissions/poll, yet the scene can close it.
	var broken := Session.new(display, func() -> Object: return Renderer.new(), stream.source())
	broken._worker._send("control_error", {"ok": false, "error": "generated control fault"})
	var fatal := broken.poll()
	check.call(not fatal.ok and fatal.fatal and broken.poll().fatal
		and not broken.submit_owned(plan, captured.packet, 1) and broken.begin_close()
		and (await _wait(tree, broken, "close")).ok,
		"Fatal control receipt is terminal for normal presentation but explicitly permits teardown")
	# A queued binding close uses a fresh actual FIFO marker. Corrupt its
	# receipt once in this no-target fixture, not an actual renderer result;
	# recovery must requeue exactly once and dispose the empty owner safely.
	var recovery := Session.new(display, func() -> Object: return Renderer.new(), stream.source())
	recovery._pending = {"generation": 1}
	recovery._binding = {"rid": RID()}
	recovery.begin_close()
	var marker: Dictionary = {}
	var deadline := Time.get_ticks_msec() + 8000
	while marker.is_empty() and Time.get_ticks_msec() < deadline:
		marker = recovery._worker.take("close_binding")
		if marker.is_empty(): await tree.process_frame
	recovery._worker._send("close_binding", {"ok": true, "generation": 99, "rid": RID(), "attempt": 1})
	var retry := recovery.poll_close()
	check.call(not marker.is_empty() and retry.is_empty() and recovery._close_barrier_attempt == 2
		and (await _wait(tree, recovery, "close")).ok and display.texture == previous,
		"One lost close marker requeues a real exact FIFO termination barrier before teardown")
	display.free()
	# Real headless Node lifecycle, including a zero-time pending deletion
	# refusal. It cannot claim GPU graph retirement without the main device.
	var retiring := SubViewport.new()
	var other := SubViewport.new()
	tree.root.add_child(retiring)
	tree.root.add_child(other)
	var retiring_ref: WeakRef = weakref(retiring)
	var other_ref: WeakRef = weakref(other)
	check.call(not (await retire_viewports(tree, [retiring], 0)) and retiring_ref.get_ref() != null,
		"Pending viewport deletion cannot complete the retirement contract")
	check.call((await retire_viewports(tree, [retiring, other])) and retiring_ref.get_ref() == null
		and other_ref.get_ref() == null, "Both actual viewports are destroyed before accepting retirement")
