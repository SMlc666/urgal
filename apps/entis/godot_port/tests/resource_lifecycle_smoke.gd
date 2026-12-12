extends SceneTree

const CsxHostClass = preload("res://scripts/csx_host.gd")


class CachedAnimationHost extends CsxHostClass:
	var cached_sequence: Array[int] = [0, 1, 0]
	var cached_frames: Array[Image] = [
		Image.create(2, 2, false, Image.FORMAT_RGBA8),
		Image.create(2, 2, false, Image.FORMAT_RGBA8),
	]

	func load_image(_filename: String, _archive_hint: String = "") -> Dictionary:
		# Like a cache hit in CsxHost: a new dictionary with shared values.
		return {
			"ok": true,
			"image": cached_frames[0],
			"frames": cached_frames,
			"frame_sequence": cached_sequence,
			"total_time_ms": 120,
		}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var resource := CsxHostClass.HostResource.new()
	var base_image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	var frame_image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	var frame_ref: WeakRef = weakref(frame_image)
	resource.image = base_image
	resource.texture = ImageTexture.new()
	resource.image_frames.append(frame_image)
	resource.image_frame_sequence.append(0)
	resource.image_total_time_ms = 120
	base_image = null
	frame_image = null

	if resource.release() != 0:
		_fail("HostResource.Release changed its status code")
		return
	if resource.image != null or resource.texture != null or resource.audio_stream != null:
		_fail("HostResource.Release retained a primary image, texture, or audio reference")
		return
	if not resource.image_frames.is_empty() or not resource.image_frame_sequence.is_empty():
		_fail("HostResource.Release retained decoded frame or animation-sequence references")
		return
	if resource.image_total_time_ms != 0:
		_fail("HostResource.Release retained image animation timing")
		return
	if frame_ref.get_ref() != null:
		_fail("A decoded frame remained strongly referenced after HostResource.Release")
		return
	if resource.release() != 0 or not resource.image_frames.is_empty():
		_fail("HostResource.Release is not idempotent")
		return

	if not _check_frame_array_ownership() or not _check_weak_registry_churn():
		return
	print("PASS HostResource.Release clears owned frame arrays without corrupting peers or cached sequences")
	quit(0)


func _check_frame_array_ownership() -> bool:
	var host := CachedAnimationHost.new()
	var first := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
	var second := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
	var third := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
	var expected: Array[int] = [0, 1, 0]
	if first.load_image("animation.eri") != 1 or second.load_image("animation.eri") != 1:
		_fail("Animated resource fixture should load through HostResource")
		return false
	first.release()
	var cache_isolated := (
		host.cached_sequence == expected and second.image_frame_sequence == expected
		and third.load_image("animation.eri") == 1 and third.image_frame_sequence == expected
	)
	if not cache_isolated:
		printerr("FAIL Releasing one resource changed a cached or peer frame sequence")

	var source := CsxHostClass.HostResource.new()
	source.texture = ImageTexture.new()
	source.image_frames.append(host.cached_frames[0])
	source.image_frame_sequence.assign(expected)
	var destination := CsxHostClass.HostResource.new()
	var staged_refs_shared := (
		host._commit_staged_root(destination, source)
		and destination.image_frames.size() == 1
		and destination.image_frames[0] == source.image_frames[0]
		and destination.texture == source.texture
	)
	destination.release()
	var staged_isolated := staged_refs_shared and source.image_frames.size() == 1 and source.image_frame_sequence == expected
	if not staged_isolated:
		printerr("FAIL Releasing the staged destination changed the source arrays or copied its textures")
	host.shutdown_runtime()
	if not cache_isolated or not staged_isolated:
		quit(1)
		return false
	return true


func _check_weak_registry_churn() -> bool:
	var host := CsxHostClass.new()
	var live: Array[RefCounted] = [
		CsxHostClass.HostResource.new("", "", -1, 0, 0, host),
		CsxHostClass.HostSprite.new(7, host),
		CsxHostClass.HostWindow.new(host),
		CsxHostClass.HostInputFilter.new(host),
	]
	for index in 420:
		_create_ephemeral_host_objects(host, index)
	var registries := [host.runtime_resources, host.runtime_sprites, host.runtime_windows, host.runtime_services]
	for index in live.size():
		var entries: Dictionary = registries[index]
		var live_key := live[index].get_instance_id()
		if entries.size() >= 100 or not entries.has(live_key) or entries[live_key].get_ref() != live[index]:
			host.shutdown_runtime()
			_fail("Weak runtime registries must evict dead entries while retaining live participants")
			return false
	host.shutdown_runtime()
	for object in live:
		if object.get("host") != null:
			_fail("Live registry participants must still detach from the host on shutdown")
			return false
	return true


func _create_ephemeral_host_objects(host: CsxHostClass, id: int) -> void:
	var ephemeral: Array[RefCounted] = [
		CsxHostClass.HostResource.new("", "", -1, 0, 0, host),
		CsxHostClass.HostSprite.new(id, host),
		CsxHostClass.HostWindow.new(host),
		CsxHostClass.HostInputFilter.new(host),
	]
	ephemeral.clear()


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	quit(1)
