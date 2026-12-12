extends SceneTree

const TestSupport = preload("res://tests/test_support.gd")

const STORY_SCENARIO := "00_Z000"
const DEFAULT_SESSION_COUNT := 3
const MAX_SESSION_COUNT := 100


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var session_count := _configured_session_count()
	if session_count < 1 or session_count > MAX_SESSION_COUNT:
		printerr("FAIL Y2K_STORY_LIFECYCLE_SESSIONS must be an integer from 1 to %d" % MAX_SESSION_COUNT)
		quit(2)
		return
	if OS.get_environment("Y2K_STORY_LIFECYCLE_PROFILE") == "1" and OS.get_environment("Y2K_STORY_LIFECYCLE_CONTROL") == "scene-only":
		await _run_scene_only_control(session_count)
		return
	var game_dir := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game_dir.is_empty():
		printerr("FAIL Pass the original game directory after --")
		quit(2)
		return
	var csx_path := game_dir.path_join("system/yosuga.csx")
	var noa_path := game_dir.path_join("data1.noa")
	_profile_snapshot("baseline", 0)
	var original_hashes := [FileAccess.get_sha256(csx_path), FileAccess.get_sha256(noa_path)]
	var metric_samples: Array[Dictionary] = []
	for session_index in range(session_count):
		if not await _run_story_session(game_dir, session_index):
			quit(1)
			return
		var metrics := _performance_snapshot()
		_profile_snapshot("drained", session_index + 1)
		metric_samples.append(metrics)
		print("LIFECYCLE_METRICS session=%d objects=%d resources=%d nodes=%d static_memory_bytes=%d" % [session_index + 1, metrics.objects, metrics.resources, metrics.nodes, metrics.static_memory_bytes])
		print("Completed and drained Story session %d/%d" % [session_index + 1, session_count])
	if [FileAccess.get_sha256(csx_path), FileAccess.get_sha256(noa_path)] != original_hashes:
		printerr("FAIL Original CSX or data1.noa changed during lifecycle smoke")
		quit(1)
		return
	if not metric_samples.is_empty():
		var first: Dictionary = metric_samples[0]
		var last: Dictionary = metric_samples[metric_samples.size() - 1]
		print("LIFECYCLE_METRIC_DRIFT sessions=%d objects=%d resources=%d nodes=%d static_memory_bytes=%d (diagnostic; not a leak verdict)" % [session_count, int(last.objects) - int(first.objects), int(last.resources) - int(first.resources), int(last.nodes) - int(first.nodes), int(last.static_memory_bytes) - int(first.static_memory_bytes)])
	_profile_snapshot("final", session_count)
	print("PASS %d original-CSX Story sessions initialized, waited for input, released host/VM roots, and shut down cleanly; source hashes unchanged" % session_count)
	quit(0)


func _configured_session_count() -> int:
	var raw_count := OS.get_environment("Y2K_STORY_LIFECYCLE_SESSIONS")
	if raw_count.is_empty():
		return DEFAULT_SESSION_COUNT
	if not raw_count.is_valid_int():
		return 0
	return int(raw_count)


func _performance_snapshot() -> Dictionary:
	return {
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"static_memory_bytes": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
	}

func _profile_snapshot(stage: String, session: int) -> void:
	if OS.get_environment("Y2K_STORY_LIFECYCLE_PROFILE") != "1":
		return
	var metrics := _performance_snapshot()
	var static_high_water := int(Performance.get_monitor(Performance.MEMORY_STATIC_MAX))
	print("LIFECYCLE_PROFILE stage=%s session=%d objects=%d resources=%d nodes=%d static_memory_bytes=%d static_memory_hwm_bytes=%d" % [
		stage, session, metrics.objects, metrics.resources, metrics.nodes,
		metrics.static_memory_bytes, static_high_water,
	])



func _run_scene_only_control(session_count: int) -> void:
	# Same production scene and process startup, but never attach it to the
	# SceneTree. No _ready(), script scenario, original assets, or active audio.
	_profile_snapshot("baseline", 0)
	for session in range(1, session_count + 1):
		var scene := load("res://scenes/adv_player.tscn") as PackedScene
		if scene == null:
			printerr("FAIL ADV scene failed to load in the no-runtime control")
			quit(1)
			return
		_profile_snapshot("scene_loaded", session)
		var player := scene.instantiate()
		if player == null:
			printerr("FAIL ADV scene failed to instantiate in the no-runtime control")
			quit(1)
			return
		_profile_snapshot("instantiated", session)
		player.free()
		scene = null
		await process_frame
		await create_timer(0.25).timeout
		_profile_snapshot("drained", session)
	_profile_snapshot("final", session_count)
	print("PASS %d scene-only lifecycle controls" % session_count)
	quit(0)


func _run_story_session(game_dir: String, session_index: int) -> bool:
	var scene := load("res://scenes/adv_player.tscn") as PackedScene
	if scene == null:
		printerr("FAIL ADV scene failed to load")
		return false
	_profile_snapshot("scene_loaded", session_index + 1)
	var player: Variant = scene.instantiate()
	_profile_snapshot("instantiated", session_index + 1)
	var save_dir: String = TestSupport.configure_player_saves(player, "story_lifecycle_%d" % session_index)
	player.set("game_dir", game_dir)
	player.set("start_in_title", false)
	player.set("start_scenario", STORY_SCENARIO)
	root.add_child(player)
	for _frame in range(600):
		if player.get("is_initialized") and player.get("host") != null and player.get("vm") != null:
			break
		await process_frame
	if not player.get("is_initialized") or not TestSupport.uses_isolated_saves(player.get("host"), save_dir):
		printerr("FAIL Story session %d did not initialize with isolated saves" % session_index)
		await _dispose_player(player, save_dir)
		return false
	var reached_input_wait := false
	var host: Variant = null
	for _frame in range(600):
		await process_frame
		host = player.get("host")
		if host != null and host.is_waiting_input:
			reached_input_wait = true
			break
	if not reached_input_wait:
		printerr("FAIL Original ScenarioLoop did not reach its first input wait in session %d" % session_index)
		await _dispose_player(player, save_dir)
		return false
	var vm: Variant = player.get("vm")
	if host == null or vm == null:
		printerr("FAIL Story session %d reached input wait without a Host/VM owner" % session_index)
		await _dispose_player(player, save_dir)
		return false
	_profile_snapshot("active", session_index + 1)
	var host_ref: WeakRef = weakref(host)
	var vm_ref: WeakRef = weakref(vm)
	await _dispose_player(player, save_dir)
	if not _host_shutdown_maps_are_empty(host):
		printerr("FAIL Story session %d retained host registries, caches, players, or events after shutdown" % session_index)
		return false
	host = null
	vm = null
	await process_frame
	if host_ref.get_ref() != null or vm_ref.get_ref() != null:
		printerr("FAIL Story session %d retained its Host/VM after player teardown" % session_index)
		return false
	return true


func _host_shutdown_maps_are_empty(host: Variant) -> bool:
	for field_name in [
		"runtime_sprites", "runtime_resources", "runtime_windows", "runtime_services",
		"active_volume_envelopes", "audio_players", "audio_right_players", "image_cache", "sound_cache",
		"image_cache_lru", "sound_cache_lru",
		"active_sprites", "active_messages", "active_effect_sprites", "active_animated_sprites",
		"archives", "vfs_index", "vfs_conflicts", "vfs_warned_conflicts",
	]:
		var collection: Variant = host.get(field_name)
		if collection is Dictionary and not collection.is_empty():
			printerr("FAIL Host.%s still has %d entries after shutdown" % [field_name, collection.size()])
			return false
		if collection is Array and not collection.is_empty():
			printerr("FAIL Host.%s still has %d entries after shutdown" % [field_name, collection.size()])
			return false
	if int(host.get("image_cache_bytes")) != 0 or int(host.get("sound_cache_bytes")) != 0:
		printerr("FAIL Host cache-byte accounting was not reset after shutdown")
		return false
	var command_events: Variant = host.get("_command_events")
	if command_events == null or not bool(command_events.get("closed")) or int(command_events.get("pending_count")) != 0:
		printerr("FAIL Host command queue remained open or retained pending events after shutdown")
		return false
	return bool(host.get("runtime_shutdown"))


func _dispose_player(player: Variant, save_dir: String) -> void:
	if is_instance_valid(player):
		if player.has_method("_shutdown_runtime_session"):
			player.call("_shutdown_runtime_session")
		if not bool(player.get("runtime_shutdown")):
			printerr("FAIL AdvPlayer runtime shutdown hook did not complete")
		player.free()
		await process_frame
		# WAV playbacks are released asynchronously by AudioServer; drain before process-exit leak checks.
		await create_timer(0.25).timeout
	TestSupport.remove_test_saves(save_dir)
