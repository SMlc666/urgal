extends SceneTree

## Asset-free Godot 4.7 end-to-end test for PR #4:
##   1. UrgalCoreHost GDExtension lifecycle, VFS/overlay, step, input, audio, FB, IR, message_box
##   2. UrgalSiglusGodotRenderer 6 SpriteBlend modes, ClipRect, color transforms, Wipe, FrameCapture,
##      3D/E-mote RD pass descriptors, and fail-closed rejection
##   3. UrgalSiglusEngine 4-family detection (siglus/reallive/avg32/uk2) & UrgalVFS patch mounting

var _tmp_root: String = ""
var _passed_sections := 0


func _write_text(path: String, text: String) -> void:
	var parent: String = path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(parent)
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to open file for writing: " + path)
	f.store_string(text)
	f.close()


func _remove_dir_recursive(dir_path: String) -> void:
	var da: DirAccess = DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	while true:
		var name: String = da.get_next()
		if name.is_empty():
			break
		if name == "." or name == "..":
			continue
		var full: String = dir_path.path_join(name)
		if da.current_is_dir():
			_remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(full)
	da.list_dir_end()
	DirAccess.remove_absolute(dir_path)


func _test_urgal_core_host() -> void:
	assert(ClassDB.class_exists("UrgalCoreHost"), "UrgalCoreHost GDExtension class not registered")
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	assert(host != null, "Failed to instantiate UrgalCoreHost")

	var proj_root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	var mock_so: String = proj_root.path_join("native/build/liburgal_mock_core.so")
	assert(FileAccess.file_exists(mock_so), "Missing mock core library: " + mock_so)

	var ok_load: bool = bool(host.call("load_core", mock_so))
	assert(ok_load, "load_core failed: " + String(host.call("get_last_error")))
	assert(String(host.call("get_core_name")) == "urgal_mock_core", "Unexpected core name: " + String(host.call("get_core_name")))
	assert(int(host.call("get_supported_render_modes")) != 0, "Expected non-zero supported_render_modes")
	assert(String(host.call("get_last_error")).is_empty(), "Expected empty last_error after successful load")

	# Prepare synthetic game_dir, overlay_dir, save_dir with game/boot.txt in overlay_dir
	var game_dir: String = _tmp_root.path_join("mock_game")
	var overlay_dir: String = _tmp_root.path_join("mock_overlay")
	var save_dir: String = _tmp_root.path_join("mock_save")
	DirAccess.make_dir_recursive_absolute(game_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)
	_write_text(overlay_dir.path_join("game/boot.txt"), "overlay_boot_marker")
	_write_text(overlay_dir.path_join("slot.txt"), "P")
	_write_text(save_dir.path_join("slot.txt"), "S")

	host.call("set_overlay_dir", overlay_dir)
	var ok_create: bool = bool(host.call("create_instance", game_dir, save_dir, 0, 64, 48))
	assert(ok_create, "create_instance failed: " + String(host.call("get_last_error")))
	assert(bool(host.call("is_instance_active")), "Instance should be active")

	# Push pointer & key events. Reject values outside the narrower C ABI,
	# then verify ordinary inputs still reach the same active instance.
	assert(not bool(host.call("push_input_event", 0, 1, 1e300, 12.0, 0)), "Out-of-range coordinate should be rejected")
	assert(not bool(host.call("push_input_event", 3, 0x100000000, 0.0, 0.0, 1)), "Out-of-range key should be rejected")
	assert(bool(host.call("push_input_event", 0, 1, 24.0, 12.0, 0)), "Pointer move failed")
	assert(bool(host.call("push_input_event", 1, 1, 24.0, 12.0, 1)), "Pointer down failed")
	assert(bool(host.call("push_input_event", 3, 65, 0.0, 0.0, 1)), "Key down failed")

	# Reject invalid millisecond-to-microsecond conversions before stepping
	# the core; both paths leave frame ownership untouched.
	var clock_limit := 0x7FFFFFFFFFFFFFFF
	assert(int(host.call("step", clock_limit, 0)) == -1, "Invalid dt was forwarded to the core")
	assert(int(host.call("step", 16, clock_limit)) == -1, "Invalid time was forwarded to the core")
	assert(int(host.call("get_frame_index")) == 0, "Invalid clock arguments should not step")
	assert(int(host.call("step", 0, 0)) >= 0, "Zero is a valid virtual clock")
	assert(String(host.call("get_last_error")).is_empty(), "Successful step should clear host diagnostic")
	var flags: int = int(host.call("step", 16, 1016))
	assert(flags >= 0, "step failed with status %d" % flags)
	assert((flags & 1) != 0, "Expected URGAL_STEP_FLAG_FRAME_DIRTY bit")

	# Pull stereo float32 PCM audio (256 frames * 2 channels * 4 bytes = 2048 bytes)
	var pcm_bytes: PackedByteArray = host.call("pull_audio_f32_bytes", 256)
	assert(pcm_bytes.size() == 256 * 2 * 4, "Unexpected audio byte count: %d" % pcm_bytes.size())
	var has_nonzero_audio: bool = false
	for bi in range(pcm_bytes.size()):
		if pcm_bytes[bi] != 0:
			has_nonzero_audio = true
			break
	assert(has_nonzero_audio, "Expected non-zero audio PCM bytes from mock core")

	# Acquire RGBA8 framebuffer and verify dimensions & overlay VFS boot marker (alpha == 0xFF)
	var fb: PackedByteArray = host.call("acquire_framebuffer_rgba8")
	assert(int(host.call("get_framebuffer_width")) == 64, "Expected fb width 64")
	assert(int(host.call("get_framebuffer_height")) == 48, "Expected fb height 48")
	assert(fb.size() == 64 * 48 * 4, "Unexpected fb byte size: %d" % fb.size())
	assert(fb[3] == 0xFF, "Expected overlay game/boot.txt to be visible through host VFS (alpha=0xFF)")
	assert(fb[8] == 0xC3, "Expected a scoped save read/write to select the save root, not the patch")
	assert(FileAccess.get_file_as_string(save_dir.path_join("slot.txt")) == "New", "Staged save was not published")
	assert(FileAccess.get_file_as_string(overlay_dir.path_join("slot.txt")) == "P", "Save modified the patch overlay")

	# Render IR JSON & message_box checks (mock core is CPU_FRAMEBUFFER-only)
	var ir_json: String = String(host.call("acquire_render_ir_json"))
	assert(ir_json.is_empty(), "Mock core has no Render IR, expected empty JSON")
	assert(String(host.call("pop_message_box")).is_empty(), "Expected no queued message_box")

	# Destroy instance
	host.call("destroy_instance")
	assert(not bool(host.call("is_instance_active")), "Instance should be inactive after destroy_instance")
	assert(int(host.call("get_frame_index")) == 0, "Destroyed instance should not retain the old clock/frame")
	assert((host.call("acquire_framebuffer_rgba8") as PackedByteArray).is_empty(), "No frame is owned after destroy")
	_passed_sections += 1
	print("[PASS] UrgalCoreHost lifecycle, VFS overlay, step, input, audio, framebuffer, IR, destroy")


class _GeneratedReadProvider extends RefCounted:
	var root: String
	var files: Array[WeakRef] = []
	var host_ref: WeakRef = null
	var reentry_status := 0
	var reentry_ir := "not_called"
	var reentry_observation := "not_called"

	func _init(directory: String) -> void:
		root = directory

	func vfs_stat(path: String) -> Variant:
		match path:
			"game/boot.txt":
				return [1, 4, 1234, 1]
			"during_step":
				var host: Object = host_ref.get_ref() if host_ref != null else null
				assert(host != null)
				reentry_status = int(host.call("step", 0, 0))
				reentry_ir = String(host.call("acquire_render_ir_json"))
				reentry_observation = String(host.call("observe_input_json"))
				return [1, 0, 0, 0]
			"", "game", "empty":
				return [2, 0, 0, 0]
			"blocked":
				return "EACCES"
		return "ENOENT"

	func vfs_read_dir(path: String) -> Variant:
		match path:
			"game":
				return [1, "boot.txt", 1, "譜面 +%.txt"]
			"empty":
				return []
			"game/boot.txt":
				return "ENOTDIR"
			"blocked":
				return "EACCES"
			"broken":
				return [1, "boot.txt", 2] # Invalid typed listing, not an empty directory.
			"oversize":
				return [1, "n".repeat(32769)]
		return "ENOENT"

	func vfs_open(path: String) -> Variant:
		match path:
			"game/boot.txt":
				var f := FileAccess.open(root.path_join(path), FileAccess.READ)
				assert(f != null, "Generated fixture descriptor must exist")
				files.append(weakref(f))
				return f
			"game", "empty":
				return "EISDIR"
			"blocked":
				return "EACCES"
		return "ENOENT"


func _live_descriptors(files: Array[WeakRef]) -> int:
	var live := 0
	for descriptor: WeakRef in files:
		if descriptor.get_ref() != null:
			live += 1
	return live


func _test_native_read_provider() -> void:
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	var root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	var mock: String = root.path_join("native/build/liburgal_mock_core.so")
	var ir_mock := _tmp_root.path_join("liburgal_provider_fixture_ir.so")
	assert(DirAccess.copy_absolute(mock, ir_mock) == OK, "Copy generated IR fixture core")
	# The loader caches by path; use the observation-capable IR fixture without
	# changing the previous physical CPU-only fixture in this process.
	var mode_key := "URGAL_MOCK_CORE_MODE"
	var had_mode := OS.has_environment(mode_key)
	var old_mode := OS.get_environment(mode_key)
	OS.set_environment(mode_key, "provider_observer")
	var ir_loaded := bool(host.call("load_core", ir_mock))
	if had_mode:
		OS.set_environment(mode_key, old_mode)
	else:
		OS.unset_environment(mode_key)
	assert(ir_loaded, "Mock IR load failed")
	assert(not bool(host.call("create_instance", "content://generated/test", "", 0, 64, 48)),
		"Physical launcher entry must not accept an unqualified content URI")
	assert(not bool(host.call("create_instance_with_read_provider", RefCounted.new(), "", 0, 64, 48)),
		"Missing provider methods must fail before native create")
	var fixture_path := _tmp_root.path_join("generated_provider")
	var save_dir := fixture_path.path_join("local_save")
	_write_text(fixture_path.path_join("game/boot.txt"), "PACK")
	_write_text(save_dir.path_join("slot.txt"), "S")
	var provider := _GeneratedReadProvider.new(fixture_path)
	provider.host_ref = weakref(host)
	var provider_lifetime: WeakRef = weakref(provider)
	assert(bool(host.call("create_instance_with_read_provider", provider, save_dir, 0, 64, 48)),
		"Native VFS provider create failed: " + String(host.call("get_last_error")))
	assert(not bool(host.call("create_instance_with_read_provider", provider, save_dir, 0, 64, 48)),
		"An active provider session cannot be replaced")
	assert(not String(host.call("acquire_render_ir_json")).is_empty(), "Generated IR payload must be real")
	var ir_key := String(host.call("get_render_ir_texture_key", 0))
	var ir_pixels: PackedByteArray = host.call("get_render_ir_texture_rgba8", 0)
	assert(not ir_key.is_empty() and ir_pixels.size() == 64 * 48 * 4, "Generated IR texture must be real")
	var capture_stream := UrgalRenderTextureCapture.new()
	var first_capture := capture_stream.capture(host, {}, int(host.call("get_frame_index")))
	assert(first_capture.ok and first_capture.uploaded == 1 and first_capture.packet.native_frame_index() == 0
		and first_capture.packet.copy_rgba8(ir_key) == ir_pixels, "Packet must capture the actual native owner texture at frame 0")
	var off_owner := Thread.new()
	assert(off_owner.start(func() -> Dictionary:
		var wrong := UrgalRenderTextureCapture.new()
		return wrong.capture(host, {}, 0)) == OK)
	assert(not off_owner.wait_to_finish().ok,
		"Fresh stream on a foreign thread cannot treat the host's denied neutral frame 0 as an empty native capture")
	assert(int(host.call("step", 16, 16)) >= 0 and provider.reentry_status < 0 and provider.reentry_ir.is_empty(),
		"Provider callback must not recursively enter a live core")
	assert(int(host.call("get_frame_index")) == 1, "Only the owning step may advance")
	var owner_observation: Variant = JSON.parse_string(String(host.call("observe_input_json")))
	assert(owner_observation is Dictionary and int(owner_observation.get("frame", -1)) == 1,
		"The real owner must be able to query this extended core after a step")
	# Step twice: during the second callback the previous nonzero frame
	# still matches the host, so a missing reentry guard would return it.
	provider.reentry_observation = "not_called"
	assert(int(host.call("step", 16, 32)) >= 0, "Generated second step must run")
	owner_observation = JSON.parse_string(String(host.call("observe_input_json")))
	assert(owner_observation is Dictionary and int(owner_observation.get("frame", -1)) == 2,
		"Refused nested observation must leave the owner's next sample readable")
	assert(int(host.call("get_render_ir_texture_count")) == 1 \
		and String(host.call("get_render_ir_texture_key", 0)) == ir_key \
		and host.call("get_render_ir_texture_rgba8", 0) == ir_pixels,
		"Refused provider reentry must not clear the already returned IR texture snapshot")
	# Refused off-owner queries return neutral values without touching
	# shared metadata. Join before reading the owner's snapshot again.
	var other := Thread.new()
	assert(other.start(func() -> Array:
		return [
			bool(host.call("is_instance_active")), int(host.call("get_frame_index")),
			int(host.call("get_framebuffer_width")), int(host.call("get_framebuffer_height")),
			int(host.call("get_supported_render_modes")), String(host.call("get_core_name")),
			int(host.call("get_render_ir_texture_count")), int(host.call("get_render_ir_texture_id", 0)),
			String(host.call("get_render_ir_texture_key", 0)), String(host.call("get_render_ir_texture_hash", 0)),
			int(host.call("get_render_ir_texture_width", 0)), int(host.call("get_render_ir_texture_height", 0)),
			(host.call("get_render_ir_texture_rgba8", 0) as PackedByteArray).size(),
			String(host.call("acquire_render_ir_json")), String(host.call("observe_input_json")),
		]
	) == OK, "Generated foreign thread must start")
	var foreign: Array = other.wait_to_finish()
	assert(foreign == [false, 0, 0, 0, 0, "", 0, 0, "", "", 0, 0, 0, "", ""]
		and provider.reentry_observation.is_empty(),
		"Observation must refuse foreign and provider calls: foreign=%s nested=%s" % [foreign.back(), provider.reentry_observation])
	assert(host.call("get_render_ir_texture_rgba8", 0) == ir_pixels,
		"Refused foreign queries must not alter the owner cache")
	# The mock mutates pixels and physical layout while retaining the texture ID.
	# A fresh successful acquisition must check bytes, not reuse by ID,
	# generation or address. Repeating that acquisition must preserve them.
	var fresh_plan := String(host.call("acquire_render_ir_json"))
	assert((host.call("get_render_ir_texture_descriptor_receipt", int(host.call("get_frame_index"))) as PackedByteArray).is_empty(),
		"Legacy native V1 textures cannot issue an immutable ordered receipt")
	var fresh_key := String(host.call("get_render_ir_texture_key", 0))
	var fresh_pixels: PackedByteArray = host.call("get_render_ir_texture_rgba8", 0)
	var parsed: Variant = JSON.parse_string(fresh_plan)
	assert(parsed is Dictionary and int(host.call("get_render_ir_texture_id", 0)) == 1,
		"Same generated texture ID must remain available")
	var source_hash: String = parsed["passes"][0]["commands"][0]["texture_keys"]["image_hash"]
	assert(fresh_pixels != ir_pixels and fresh_key != ir_key
		and fresh_pixels == host.call("acquire_framebuffer_rgba8")
		and fresh_key == "img_" + source_hash,
		"Reused texture identity must not hide changed bytes or content hash")
	var fresh_capture := capture_stream.capture(host, {}, int(host.call("get_frame_index")))
	assert(fresh_capture.ok and fresh_capture.uploaded == 1 and fresh_capture.packet.native_frame_index() == 2
		and fresh_capture.packet.copy_rgba8(fresh_key) == fresh_pixels
		and first_capture.packet.copy_rgba8(ir_key) == ir_pixels
		and not capture_stream.capture(host, {}, 0).ok,
		"Actual native same texture ID changed bytes in a new packet while the old captured backing stayed owned")
	assert(String(host.call("acquire_render_ir_json")) == fresh_plan
		and String(host.call("get_render_ir_texture_hash", 0)) == source_hash
		and String(host.call("get_render_ir_texture_key", 0)) == fresh_key
		and host.call("get_render_ir_texture_rgba8", 0) == fresh_pixels,
		"Repeated acquisitions preserve exact owned texture metadata and pixels")
	assert(int(host.call("step", 16, 48)) >= 0, "Generated BGRA frame must run")
	var bgra_text := String(host.call("acquire_render_ir_json"))
	var bgra_plan: Variant = JSON.parse_string(bgra_text)
	assert(bgra_plan is Dictionary and int(host.call("get_render_ir_texture_id", 0)) == 1)
	var bgra_hash: String = bgra_plan["passes"][0]["commands"][0]["texture_keys"]["image_hash"]
	var bgra_pixels: PackedByteArray = host.call("get_render_ir_texture_rgba8", 0)
	assert(bgra_hash != source_hash and bgra_pixels == host.call("acquire_framebuffer_rgba8")
		and String(host.call("get_render_ir_texture_key", 0)) == "img_" + bgra_hash,
		"Padded BGRA conversion must produce exact canonical RGBA and content hash")
	assert(String(host.call("acquire_render_ir_json")) == bgra_text
		and host.call("get_render_ir_texture_rgba8", 0) == bgra_pixels,
		"Repeated BGRA acquisitions must preserve canonical bytes")
	assert(int(host.call("step", 16, 64)) >= 0, "Generated tail-pixel mutation must run")
	var tail_plan: Variant = JSON.parse_string(String(host.call("acquire_render_ir_json")))
	assert(tail_plan is Dictionary)
	var tail_hash: String = tail_plan["passes"][0]["commands"][0]["texture_keys"]["image_hash"]
	var tail_pixels: PackedByteArray = host.call("get_render_ir_texture_rgba8", 0)
	assert(tail_pixels.slice(0, tail_pixels.size() - 4) == bgra_pixels.slice(0, bgra_pixels.size() - 4)
		and tail_pixels != bgra_pixels and tail_hash != bgra_hash
		and tail_pixels == host.call("acquire_framebuffer_rgba8")
		and String(host.call("get_render_ir_texture_key", 0)) == "img_" + tail_hash,
		"Matching prefixes and stable texture ID cannot hide a last-pixel mutation")
	# Three descriptors: real full frame and two 8-byte known tiles.
	# Reordering/renaming into duplicate IDs cannot select stale content;
	# equal bytes with a new shape must still produce a distinct key.
	var a := PackedByteArray([1, 2, 3, 255, 10, 20, 30, 64])
	var b := PackedByteArray([4, 3, 2, 128, 11, 20, 30, 64])
	for frame_no in [5, 6, 7, 9]:
		if frame_no == 9:
			assert(int(host.call("step", 16, 128)) >= 0)
			assert(String(host.call("acquire_render_ir_json")).is_empty()
				and int(host.call("get_render_ir_texture_count")) == 0
				and host.call("get_render_ir_texture_rgba8", 0).is_empty()
				and String(host.call("get_render_ir_texture_key", 0)).is_empty(),
				"Failed acquisition must retire the previous successful snapshot")
		assert(int(host.call("step", 16, frame_no * 16)) >= 0)
		assert(not String(host.call("acquire_render_ir_json")).is_empty()
			and int(host.call("get_render_ir_texture_count")) == 3,
			"All descriptors must survive reorder, shape change and recovery")
		var expected: Array = [[21, 2, 1, "8a09fa56f945f83f", a], [22, 2, 1, "16fd56a0f852a054", b]]
		if frame_no == 6:
			expected = [[22, 2, 1, "16fd56a0f852a054", b], [22, 2, 1, "8a09fa56f945f83f", a]]
		elif frame_no >= 7:
			expected[0] = [31, 1, 2, "796f9eb2c8507d6f", a]
		assert(host.call("get_render_ir_texture_rgba8", 0) == host.call("acquire_framebuffer_rgba8"))
		for j in 2:
			var index := j + 1
			assert([int(host.call("get_render_ir_texture_id", index)),
				int(host.call("get_render_ir_texture_width", index)),
				int(host.call("get_render_ir_texture_height", index)),
				String(host.call("get_render_ir_texture_hash", index)),
				host.call("get_render_ir_texture_rgba8", index)] == expected[j]
				and String(host.call("get_render_ir_texture_key", index)) == "img_" + expected[j][3],
				"Texture descriptor %d failed in frame %d" % [index, frame_no])
	# Complete IR lease or no snapshot: invalid rows, count, table and
	# allocation bounds cannot silently hide a descriptor from the renderer.
	# Framebuffer alone retains the legacy zero-stride convention.
	for frame_no in range(10, 22):
		assert(int(host.call("step", 16, frame_no * 16)) >= 0)
		var frame_bytes: PackedByteArray = host.call("acquire_framebuffer_rgba8")
		var raw_json := String(host.call("acquire_render_ir_json"))
		if frame_no in [10, 11, 12, 14, 15, 17, 18, 20]:
			assert(raw_json.is_empty() and int(host.call("get_render_ir_texture_count")) == 0
				and host.call("get_render_ir_texture_rgba8", 0).is_empty(),
				"Invalid IR must expose no partial texture snapshot at frame %d" % frame_no)
			if frame_no <= 11:
				assert(frame_bytes.is_empty(), "Malformed framebuffer rows must be refused")
			else:
				assert(frame_bytes.size() == 64 * 48 * 4, "Valid framebuffer must remain independent")
		elif frame_no == 16:
			var clear_plan: Variant = JSON.parse_string(raw_json)
			assert(clear_plan is Dictionary and clear_plan["passes"][0]["commands"].is_empty()
				and int(host.call("get_render_ir_texture_count")) == 0,
				"A valid clear-only IR plan must not require texture descriptors")
		else:
			assert(not raw_json.is_empty() and not frame_bytes.is_empty()
				and int(host.call("get_render_ir_texture_count")) == 3
				and host.call("get_render_ir_texture_rgba8", 0) == frame_bytes,
				"Valid padded views must recover after invalid descriptors")
		# The mock rejects a subsequent acquire if a successful borrowed view
		# was not released exactly once, including malformed/empty snapshots.
		assert(String(host.call("acquire_render_ir_json")) == raw_json,
			"Repeated acquisition must preserve complete/refused state")
	var descriptors: Array[WeakRef] = provider.files.duplicate()
	assert(descriptors.size() == 4 and _live_descriptors(descriptors) == 1,
		"Only the one lease retained by the core may outlive create")
	assert(FileAccess.get_file_as_string(save_dir.path_join("slot.txt")) == "New",
		"Delegated reads must not swallow the local save namespace")
	provider = null
	assert(provider_lifetime.get_ref() != null, "Instance must retain its provider independently")
	host.call("destroy_instance")
	assert(int(host.call("get_render_ir_texture_count")) == 0,
		"Destroyed instances must retire cached texture contents")
	assert(first_capture.packet.copy_rgba8(ir_key) == ir_pixels
		and fresh_capture.packet.copy_rgba8(fresh_key) == fresh_pixels
		and not capture_stream.capture(host, {}, 0).ok,
		"Detached old/new packets survive native destruction; dead owner cannot create a new packet")
	assert(provider_lifetime.get_ref() == null and _live_descriptors(descriptors) == 0,
		"Owner destroy must close remaining leases then release its provider")

	var failed := _GeneratedReadProvider.new(fixture_path)
	var failed_lifetime: WeakRef = weakref(failed)
	assert(not bool(host.call("create_instance_with_read_provider", failed, "", 0, 37, 48)),
		"Generated native core deliberately rejects after returning a partial instance")
	assert(String(host.call("get_last_error")) == "create_instance: core create failed with status -1: mock_urgal_core: generated create failure",
		"The current native create callback error must survive rollback")
	assert(failed.files.size() == 4 and _live_descriptors(failed.files) == 0,
		"Failed native create must also close outstanding descriptors")
	failed = null
	assert(failed_lifetime.get_ref() == null and not bool(host.call("is_instance_active")),
		"Failed native create must not retain its provider")
	assert(not bool(host.call("create_instance", fixture_path, "", 0, 4097, 48)),
		"Generated mock rejects oversized dimensions without emitting a callback")
	assert(String(host.call("get_last_error")) == "create_instance: core create failed with status -1",
		"An unrelated later failure must not reuse the previous create error")
	assert(bool(host.call("create_instance", fixture_path, "", 0, 64, 48)),
		"Normal physical open still works after provider teardown")
	assert(String(host.call("get_last_error")).is_empty() and String(host.call("pop_message_box")).is_empty(),
		"A successful create has neither stale error nor stale message")
	host.call("destroy_instance")
	_passed_sections += 1
	print("[PASS] Native read-provider errno, descriptor custody, owner thread, failure cleanup, and scoped saves")


class _StepCore extends RefCounted:
	var payload := ""
	var flags := UrgalSiglusEngine.IR_DIRTY | UrgalSiglusEngine.FRAME_DIRTY
	var cpu_reads := 0
	var steps := 0
	var stepped_ms := 0

	func is_instance_active() -> bool:
		return true

	func step(delta_ms: int, _now_ms: int) -> int:
		steps += 1
		stepped_ms += delta_ms
		return flags

	func get_frame_index() -> int: return steps

	func acquire_render_ir_json() -> String:
		return payload

	func acquire_framebuffer_rgba8() -> PackedByteArray:
		cpu_reads += 1
		return PackedByteArray([15, 25, 35, 255])

	func get_framebuffer_width() -> int:
		return 1

	func get_framebuffer_height() -> int:
		return 1


# Unit protocol refusal only: no claim of successful GPU work. The real
# ordinary native movie and scene-owner tests execute the actual main graph.
class _RefusingResidentEngine extends UrgalSiglusEngine:
	var received: Array[Dictionary] = []
	func _queue_resident_ir(plan: Dictionary,generation: int,raw: String,wait: Array,prior: Dictionary) -> bool:
		received.append({"plan":plan,"generation":generation,"raw":raw,"wait":wait,"prior":prior})
		_fail_step("Renderer cannot present this command")
		return false


class _PendingResident extends UrgalResidentPresentationSession:
	var reply: Dictionary = {}
	func _init() -> void: super(null,Callable(),RefCounted.new())
	func is_pending() -> bool: return true
	func poll() -> Dictionary:
		var result := reply
		reply = {}
		return result


func _test_ir_step_has_no_fallback() -> void:
	var engine := _RefusingResidentEngine.new()
	var mock := _StepCore.new()
	engine.is_booted = true
	engine.core_host = mock
	engine.resolved_render_mode = UrgalSiglusEngine.RENDER_MODE_RENDER_IR
	mock.flags = UrgalSiglusEngine.IR_DIRTY
	for payload: String in ["", "{no}", "{}", JSON.stringify({
		"schema_version": 1, "logical_width": 4, "logical_height": 4, "sprites": [],
	})]:
		mock.payload = payload
		engine.tick(0.016)
		assert(engine.last_step_flags < 0 and not engine.last_error.is_empty() and mock.cpu_reads == 0,
			"Missing, invalid or refused IR must not be reported as a successful CPU fallback")
	assert(engine.received.size()==1 and engine.received[0].plan.logical_size==[4,4] and engine.received[0].generation==4
		and engine.received[0].raw==mock.payload and engine.received[0].wait.is_empty() and engine.received[0].prior.is_empty()
		and engine._reference_renderer==null,"One valid JSON plan reaches only the native resident handoff")
	mock.flags = UrgalSiglusEngine.IR_DIRTY | UrgalSiglusEngine.FRAME_DIRTY
	engine.tick(0.016)
	assert(engine.last_step_flags<0 and mock.cpu_reads==0 and engine.received.size()==1,
		"IR-only selection refuses unexpected native CPU flag before another handoff")
	# A pending render is real clock ownership: no next native step or CPU
	# read before a receipt. A failed receipt is terminal to ordinary host.
	var in_flight := _PendingResident.new()
	engine._resident = in_flight
	engine.last_step_flags = 0
	var prior_steps := mock.steps
	var prior_clock := engine.virtual_clock_ms
	engine.tick(0.016)
	engine.tick(0.017)
	assert(mock.steps == prior_steps and engine.virtual_clock_ms == prior_clock and is_equal_approx(engine._sub_ms,33.0)
		and mock.cpu_reads==0,"Pending native scene retains elapsed time without advancing VM or fallback")
	in_flight.reply = {"ok":false,"error":"Actual resident rejected frame"}
	engine.tick(0.001)
	assert(engine.last_step_flags<0 and engine.last_error=="Actual resident rejected frame"
		and mock.steps==prior_steps and mock.cpu_reads==0,"A refused asynchronous receipt cannot advance native VM or present CPU")
	engine._resident = null
	engine.resolved_render_mode = UrgalSiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER
	mock.flags = UrgalSiglusEngine.FRAME_DIRTY
	engine.tick(0.016)
	assert(engine.last_step_flags == mock.flags and engine.last_error.is_empty() and mock.cpu_reads == 1 and engine._cpu_presented_frames==1,
		"An explicitly selected native CPU frame remains legal")
	assert(not UrgalSiglusGodotRenderer.new().set_backend_mode("software").ok,
		"The production renderer cannot opt into scalar test rendering")
	_passed_sections += 1
	print("[PASS] Siglus IR malformed/unexpected CPU/async refusal stops VM without fallback; existing CPU mode remains explicit")


func _test_sprite_dispatch_windows() -> void:
	var backend:=preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")
	var p:=PackedFloat32Array()
	p.resize(52)
	p[0]=64.0;p[1]=48.0;p[6]=64.0;p[7]=48.0
	p[8]=8.25;p[9]=9.75;p[10]=4.5;p[11]=6.25
	var full:=Rect2i(0,0,64,48)
	assert(backend._sprite_dispatch_window(64,48,p)==Rect2i(7,8,7,9),
		"Fractional f32 rectangle must keep every original pixel-centre candidate")
	p[4]=9.0;p[5]=10.0;p[6]=12.0;p[7]=15.0
	assert(backend._sprite_dispatch_window(64,48,p)==Rect2i(9,10,3,5),"Exact native scissor limits rectangle dispatch")
	p[4]=0.0;p[5]=0.0;p[6]=64.0;p[7]=48.0;p[43]=1.0
	var reflected:=PackedFloat32Array([20.25,12.125,10.25,12.125,10.25,18.625,20.25,18.625])
	for i in 8:p[44+i]=reflected[i]
	assert(backend._sprite_dispatch_window(64,48,p)==Rect2i(9,11,13,9),
		"Reflected Q8 axis-aligned quad preserves bounded sides")
	var rotated:=PackedFloat32Array([8.125,8.375,18.25,11.125,15.5,21.25,5.375,18.5])
	for i in 8:p[44+i]=rotated[i]
	var region:=backend._sprite_dispatch_window(64,48,p)
	assert(region.has_area() and full.encloses(region) and region.size.x<64 and region.size.y<48
		and region.encloses(Rect2i(5,8,14,14)),"Nondegenerate exact general affine bounds keep full guarded geometry")
	p[44]=8.001953125 # Q8 half tie: GLSL round direction not guaranteed
	assert(backend._sprite_dispatch_window(64,48,p)==full,"Ambiguous Q8 half tie retains full exact GPU coverage")
	for i in 8:p[44+i]=float(i)
	assert(backend._sprite_dispatch_window(64,48,p)==full,"Numerically degenerate non-axis triangle retains full exact GPU coverage")
	for i in 8:p[44+i]=rotated[i]
	p[44]=40000.0
	assert(backend._sprite_dispatch_window(64,48,p)==full,"General geometry outside exact f32 proof domain retains full GPU coverage")
	p[4]=0.25
	assert(backend._sprite_dispatch_window(64,48,p)==full,"Unknown scissor representation cannot narrow dispatch")


func _test_renderer_2d_blends_clip_wipe_and_fail_closed() -> void:
	_test_sprite_dispatch_windows()
	var r := preload("res://tests/siglus/siglus_reference_renderer.gd").new()
	r.register_solid_texture("bg_gray", 8, 8, Color(0.5, 0.5, 0.5, 1.0))
	r.register_solid_texture("fg_half", 4, 4, Color(0.4, 0.2, 0.8, 1.0))
	r.register_solid_texture("wipe_a", 8, 8, Color(1.0, 0.0, 0.0, 1.0))
	r.register_solid_texture("wipe_b", 8, 8, Color(0.0, 0.0, 1.0, 1.0))

	# 1. All 6 SpriteBlend modes + ClipRect
	var blend_names: Array[String] = ["Normal", "Add", "Sub", "Mul", "Screen", "Overlay"]
	for bn: String in blend_names:
		var frame: Dictionary = {
			"schema_version": 1,
			"logical_width": 8,
			"logical_height": 8,
			"clear_color": [0.0, 0.0, 0.0, 1.0],
			"sprites": [
				{
					"sorter_order": 0,
					"visible": true,
					"image_key": "bg_gray",
					"fit": "FullScreen",
					"blend": "Normal",
					"alpha": 255,
					"tr": 255,
				},
				{
					"sorter_order": 1,
					"visible": true,
					"image_key": "fg_half",
					"fit": "PixelRect",
					"size_mode": "Intrinsic",
					"blend": bn,
					"x": 2,
					"y": 2,
					"alpha": 255,
					"tr": 255,
					"dst_clip": {"left": 2, "top": 2, "right": 4, "bottom": 4},
				},
			],
		}
		var norm: Dictionary = UrgalRenderIR.normalize_draw_plan(frame)
		assert(bool(norm.get("ok", false)), "normalize_draw_plan failed for blend " + bn)
		var res: Dictionary = r.execute_draw_plan(norm["plan"])
		assert(bool(res.get("ok", false)), "execute_draw_plan failed for blend %s: %s" % [bn, String(res.get("error", ""))])
		var rgba: PackedByteArray = res["rgba8"]
		assert(rgba.size() == 8 * 8 * 4, "Unexpected output RGBA8 size")

		# Pixel (0, 0) outside clip rect must remain bg_gray (~128)
		assert(abs(int(rgba[0]) - 128) <= 1, "ClipRect violated at (0,0) for blend " + bn)
		# Pixel (2, 2) inside clip rect
		var idx: int = (2 * 8 + 2) * 4
		var pr: int = int(rgba[idx])
		if bn == "Add":
			assert(pr > 200, "Add blend expected brighter R, got %d" % pr)
		elif bn == "Sub":
			assert(pr < 40, "Sub blend expected darker R, got %d" % pr)
		elif bn == "Mul":
			assert(abs(pr - 51) <= 2, "Mul blend expected ~51 R, got %d" % pr)
		elif bn == "Screen":
			assert(abs(pr - 179) <= 2, "Screen blend expected ~179 R, got %d" % pr)
		elif bn == "Overlay":
			assert(abs(pr - 102) <= 2, "Overlay blend expected ~102 R, got %d" % pr)

		# Verify FrameCapture readback
		var cap: Dictionary = r.get_last_frame_capture()
		assert(int(cap["width"]) == 8 and int(cap["height"]) == 8, "FrameCapture dimensions mismatch")
		assert(String(cap["sha256"]).length() == 64, "FrameCapture sha256 missing")

	# 2. Dual-source Wipe composite (wipe_type = 0 crossfade, progress = 0.5 -> purple (128, 0, 128))
	var wipe_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 8,
		"logical_height": 8,
		"wipe": {
			"wipe_type": 0,
			"progress": 0.5,
			"current": [{"visible": true, "image_key": "wipe_a", "fit": "FullScreen"}],
			"next": [{"visible": true, "image_key": "wipe_b", "fit": "FullScreen"}],
		},
	}
	var wipe_norm: Dictionary = UrgalRenderIR.normalize_draw_plan(wipe_frame)
	assert(bool(wipe_norm.get("ok", false)), "Wipe normalize failed")
	var wipe_res: Dictionary = r.execute_draw_plan(wipe_norm["plan"])
	assert(bool(wipe_res.get("ok", false)), "Wipe execute failed: " + String(wipe_res.get("error", "")))
	var w_rgba: PackedByteArray = wipe_res["rgba8"]
	assert(abs(int(w_rgba[0]) - 128) <= 2 and int(w_rgba[1]) == 0 and abs(int(w_rgba[2]) - 128) <= 2, "Wipe 0.5 blend mismatch")

	# 3. Page wipe 300 & 301 + 3D/E-mote RD pass descriptors
	var pw300_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 8,
		"logical_height": 8,
		"wipe": {
			"wipe_type": 300,
			"progress": 0.5,
			"current": [{"visible": true, "image_key": "wipe_a", "fit": "FullScreen"}],
			"next": [{"visible": true, "image_key": "wipe_b", "fit": "FullScreen"}],
		},
	}
	var pw300_res: Dictionary = r.execute_draw_plan(UrgalRenderIR.normalize_draw_plan(pw300_frame)["plan"])
	assert(bool(pw300_res.get("ok", false)), "page_wipe_300 failed")
	assert(bool(pw300_res.get("page_geometry_approximate", false)), "legacy page without shared geometry must not qualify as native rendering")
	var pw_rgba: PackedByteArray = pw300_res["rgba8"]
	assert(int(pw_rgba[2]) == 255 and int(pw_rgba[(0 * 8 + 7) * 4]) == 255, "page_wipe_300 horizontal split mismatch")

	var rd_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 16,
		"logical_height": 16,
		"sprites": [
			{
				"visible": true,
				"mesh_kind": "skinned_mesh",
				"image_key": "char_tex0",
				"normal_image_key": "char_nrm_tex5",
				"toon_lut_image_key": "char_lut_tex6",
				"shadow_cast": true,
				"shadow_receive": true,
				"camera_enabled": true,
				"light_enabled": true,
				"lighting_type": "Toon",
				"emote_render": {
					"render_id": 7,
					"version": 1,
					"width": 16,
					"height": 16,
					"draws": [
						{
							"texture": "em_tex",
							"blend_mode": "Normal",
							"stencil_phases": [1],
							"stencil_sources": ["em_mask"],
						},
					],
				},
			},
		],
	}
	var rd_norm: Dictionary = UrgalRenderIR.normalize_draw_plan(rd_frame)
	assert(bool(rd_norm.get("ok", false)), "3D/E-mote normalize failed")
	var rd_desc: Dictionary = r.build_rd_pass_descriptors(rd_norm["plan"])
	assert(bool(rd_desc.get("ok", false)), "build_rd_pass_descriptors failed: " + String(rd_desc.get("error", "")))
	var rd_passes: Array = rd_desc["rd_passes"]
	assert(rd_passes.size() == 3, "Expected shadow_map + emote_compose + main_scene RD passes")

	# 4. Fail-closed rejection of unknown pass kind and unknown command kind
	var bad_pass_plan: Dictionary = {
		"schema_version": 1,
		"logical_size": [8, 8],
		"passes": [{"name": "unknown_magic_pass", "render_target": "swapchain", "commands": []}],
	}
	assert(not bool(r.execute_draw_plan(bad_pass_plan).get("ok", false)), "Must reject unknown pass kind")

	var bad_cmd_plan: Dictionary = {
		"schema_version": 1,
		"logical_size": [8, 8],
		"passes": [
			{
				"name": "main",
				"render_target": "swapchain",
				"commands": [
					{
						"kind": "bogus_cmd",
						"pass_name": "main",
						"render_target": "swapchain",
						"blend_state": {"blend": "Normal", "blend_code": 0},
						"depth_state": {},
						"uniforms": {},
						"texture_keys": {},
					},
				],
			},
		],
	}
	assert(not bool(r.execute_draw_plan(bad_cmd_plan).get("ok", false)), "Must reject unknown command kind")
	_passed_sections += 1
	print("[PASS] UrgalSiglusGodotRenderer 6 blends, ClipRect, Wipe, PageWipe, FrameCapture, RD descriptors, fail-closed")


func _test_siglus_engine_and_patch_vfs() -> void:
	var reg: UrgalEngineRegistry = UrgalEngineRegistry.new()
	reg.register_engine("siglus", func() -> UrgalEngine: return UrgalSiglusEngine.new())

	# 1. Siglus detection + patch mounting
	var sig_dir: String = _tmp_root.path_join("fam_siglus")
	_write_text(sig_dir.path_join("Scene.pck"), "PCK")
	_write_text(sig_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(sig_dir.path_join("script/hello.txt"), "original_text")
	_write_text(sig_dir.path_join("patches/cn_patch/overlay/script/hello.txt"), "patched_text")
	_write_text(sig_dir.path_join("patches/cn_patch/urgal_patch.toml"),
		"schema_version = 1\nid = \"cn_patch\"\nengine = \"siglus\"\npriority = 200\n\n[[file_overlays]]\nmount_point = \"\"\npath = \"overlay\"\npriority = 200\n"
	)

	var det_sig: Dictionary = reg.detect_game(sig_dir)
	assert(bool(det_sig["matched"]) and String(det_sig["engine_id"]) == "siglus", "Failed to detect siglus")
	var det_sig_details: Dictionary = det_sig["details"]
	assert(String(det_sig_details["family"]) == "siglus", "Expected family=siglus")

	var eng: UrgalSiglusEngine = UrgalSiglusEngine.new()
	var vfs: UrgalVFS = UrgalVFS.new()
	eng.bind_core(vfs, UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	var proj_root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	eng.core_library_override = proj_root.path_join("native/build/liburgal_mock_core.so")
	assert(eng.boot(sig_dir) == OK, "SiglusEngine boot failed")
	var read_text: String = vfs.read_bytes("script/hello.txt").get_string_from_utf8()
	assert(read_text == "patched_text", "Expected patch overlay to override script/hello.txt, got: " + read_text)
	var st: Dictionary = eng.get_runtime_status()
	assert(int(st["patch_count"]) == 1 and bool(st["core_active"]), "Expected 1 active patch and active core")
	eng.shutdown()

	# 2. RealLive detection
	var rl_dir: String = _tmp_root.path_join("fam_reallive")
	_write_text(rl_dir.path_join("SEEN.TXT"), "")
	_write_text(rl_dir.path_join("Gameexe.ini"), "INI")
	var seen := FileAccess.open(rl_dir.path_join("SEEN0000.TXT"), FileAccess.WRITE)
	seen.store_32(0x1d0)
	seen.close()
	var det_rl: Dictionary = eng.probe_game_dir(rl_dir)
	var rl_details: Dictionary = det_rl["details"]
	assert(bool(det_rl["matched"]) and String(rl_details["family"]) == "reallive", "Failed to detect reallive")

	# 3. AVG32 detection
	var avg_dir: String = _tmp_root.path_join("fam_avg32")
	_write_text(avg_dir.path_join("DAT/SEEN001.TXT"), "TPC32")
	_write_text(avg_dir.path_join("Gameexe.ini"), "INI")
	var det_avg: Dictionary = eng.probe_game_dir(avg_dir)
	var avg_details: Dictionary = det_avg["details"]
	assert(bool(det_avg["matched"]) and String(avg_details["family"]) == "avg32", "Failed to detect avg32")

	# 4. UK2 detection
	var uk2_dir: String = _tmp_root.path_join("fam_uk2")
	_write_text(uk2_dir.path_join("UK2.CFG"), "START=start.mes1")
	var det_uk2: Dictionary = eng.probe_game_dir(uk2_dir)
	var uk2_details: Dictionary = det_uk2["details"]
	assert(bool(det_uk2["matched"]) and String(uk2_details["family"]) == "uk2", "Failed to detect uk2")

	_passed_sections += 1
	print("[PASS] UrgalSiglusEngine 4-family detection & UrgalVFS patch mount")


class LegacySearchHost extends RefCounted:
	var csv := ""
	func load_core_from_dirs(_base_name: String, paths: String) -> bool:
		csv = paths
		return true
	func get_last_error() -> String:
		return "test refusal"


class TypedRefusingSearchHost extends LegacySearchHost:
	var seen := PackedStringArray()
	func load_core_from_paths(_base_name: String, paths: PackedStringArray) -> bool:
		seen = paths
		return false


func _test_native_search_paths() -> void:
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	assert(host != null and host.has_method("load_core_from_paths"), "Missing typed native core search")
	var source := ProjectSettings.globalize_path("res://native/build/liburgal_mock_core.so")
	var exact := _tmp_root.path_join("core,引擎")
	var bad := _tmp_root.path_join("first_invalid_library")
	var plain := _tmp_root.path_join("plain")
	assert(DirAccess.make_dir_recursive_absolute(exact) == OK)
	assert(DirAccess.copy_absolute(source, exact.path_join(source.get_file())) == OK)
	_write_text(bad.path_join(source.get_file()), "not a native library")
	assert(not bool(host.call("load_core_from_paths", "urgal_mock_core", PackedStringArray([bad, exact]))),
		"Must not skip an invalid first existing library")
	assert(String(host.call("get_last_error")).contains(bad), "Diagnostic identifies the first selected directory")
	assert(bool(host.call("load_core_from_paths", "urgal_mock_core", PackedStringArray([plain, exact]))),
		"Typed search preserves the full comma/Unicode directory after a missing entry")
	assert(String(host.call("get_core_name")) == "urgal_mock_core")
	var overflow := PackedStringArray()
	for _index in range(65):
		overflow.append(exact)
	for invalid in [PackedStringArray([exact, ""]), overflow]:
		assert(not bool(host.call("load_core_from_paths", "urgal_mock_core", invalid)),
			"The whole list must be validated before any candidate is accepted")
		assert(String(host.call("get_last_error")).contains("invalid search directory list"))
		assert(String(host.call("get_core_name")) == "urgal_mock_core", "Bad input must preserve the loaded module")

	var legacy := LegacySearchHost.new()
	var safe := UrgalNativeCoreSupport.load_core(legacy, "urgal_mock_core", "", PackedStringArray([plain]))
	assert(bool(safe.ok) and legacy.csv.begins_with(plain + ","), "Lossless old-bridge lookup still works")
	var saved_csv := legacy.csv
	for path in [exact, plain + " "]:
		var refused := UrgalNativeCoreSupport.load_core(legacy, "urgal_mock_core", "", PackedStringArray([path]))
		assert(not bool(refused.ok) and legacy.csv == saved_csv, "Never reinterpret a path on an older bridge")
	var typed := TypedRefusingSearchHost.new()
	var rejected := UrgalNativeCoreSupport.load_core(typed, "urgal_mock_core", "", PackedStringArray([plain, exact]))
	assert(not bool(rejected.ok) and rejected.error == "test refusal" and typed.csv.is_empty()
		and typed.seen[0] == plain and typed.seen[1] == exact, "A typed refusal must not call CSV or change order")
	_passed_sections += 1
	print("[PASS] Native ordered core search preserves comma/Unicode and rejects lossy legacy fallback")


func _initialize() -> void:
	print("=== Urgal Core Host & Siglus Renderer E2E Test ===")
	_tmp_root = OS.get_cache_dir().path_join("urgal_core_host_e2e_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_tmp_root)

	_test_urgal_core_host()
	_test_native_read_provider()
	_test_native_search_paths()
	_test_ir_step_has_no_fallback()
	_test_renderer_2d_blends_clip_wipe_and_fail_closed()
	_test_siglus_engine_and_patch_vfs()

	_remove_dir_recursive(_tmp_root)
	if _passed_sections != 6:
		printerr("Core host regression stopped before all assertions completed")
		quit(1)
		return
	print("PASS urgal_core_host: all checks passed")
	quit(0)
