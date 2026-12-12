extends "res://tests/smoke_test_base.gd"

const NoaArchiveReader = preload("res://scripts/noa_archive.gd")
const CsxVMReader = preload("res://scripts/csx_vm.gd")
const CsxHostClass = preload("res://scripts/csx_host.gd")
const TestSupport = preload("res://tests/test_support.gd")
const AdvPlayerScript = preload("res://scripts/adv_player.gd")

func _initialize() -> void:
	call_deferred("_run")


var _player: Node
var _test_save_dir := ""
var _cleanup_started := false

func _run() -> void:
	var game_dir := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game_dir.is_empty():
		printerr("Usage: set YOSUGA_GAME_DIR or pass the game directory after --")
		await _cleanup_and_exit(2)
		return

	var csx_path := game_dir.path_join("system/yosuga.csx")
	var data1_path := game_dir.path_join("data1.noa")
	var voice_path := game_dir.path_join("voice.noa")
	var sound_path := game_dir.path_join("sound.noa")

	var hash_paths := [csx_path, data1_path, voice_path, sound_path]
	for hash_path in hash_paths:
		if not FileAccess.file_exists(hash_path):
			printerr("FAIL Required game resource is missing: %s" % hash_path)
			await _cleanup_and_exit(1)
			return
	var csx_hash_before := FileAccess.get_sha256(csx_path)
	var data1_hash_before := FileAccess.get_sha256(data1_path)
	var voice_hash_before := FileAccess.get_sha256(voice_path)
	var sound_hash_before := FileAccess.get_sha256(sound_path)

	print("[1/5] Instantiating AdvPlayer scene with bustups ...")
	var scene_res: Variant = load("res://scenes/adv_player.tscn")
	if not scene_res is PackedScene:
		printerr("FAIL Could not load adv_player.tscn")
		await _cleanup_and_exit(1)
		return

	_player = scene_res.instantiate()
	if not _player is Node or _player.get_script() != AdvPlayerScript:
		printerr("FAIL Could not instantiate the expected AdvPlayer script")
		await _cleanup_and_exit(1)
		return
	var player: Node = _player
	if not _has_property(player, "is_initialized"):
		printerr("FAIL AdvPlayer is_initialized property is missing")
		await _cleanup_and_exit(1)
		return
	var initialized_value: Variant = player.get("is_initialized")
	if typeof(initialized_value) != TYPE_BOOL:
		printerr("FAIL AdvPlayer is_initialized property must be bool")
		await _cleanup_and_exit(1)
		return
	_test_save_dir = TestSupport.new_save_dir("bustup")
	var absolute_test_save_dir := ProjectSettings.globalize_path(_test_save_dir).simplify_path()
	var absolute_user_data_root := ProjectSettings.globalize_path("user://").simplify_path().trim_suffix("/")
	if not absolute_test_save_dir.begins_with(absolute_user_data_root + "/"):
		printerr("FAIL Refusing Bustup save directory outside isolated user data")
		await _cleanup_and_exit(1)
		return
	var mkdir_error := DirAccess.make_dir_recursive_absolute(absolute_test_save_dir)
	if mkdir_error != OK:
		printerr("FAIL Could not create isolated Bustup save directory: %s (error %d)" % [absolute_test_save_dir, mkdir_error])
		await _cleanup_and_exit(1)
		return
	print("BUSTUP_TEST_SAVE_DIR_READY=%s" % absolute_test_save_dir)
	player.set("game_dir", game_dir)
	player.set("save_dir_override", _test_save_dir)
	root.add_child(player)

	# Process frames until engine starts. Revalidate the property each time
	# before using it so a malformed scene cannot cause an unchecked access.
	var wait_frames := 0
	while not initialized_value and wait_frames < 200:
		await process_frame
		wait_frames += 1
		if not is_instance_valid(player) or not _has_property(player, "is_initialized"):
			printerr("FAIL AdvPlayer is_initialized property became unavailable")
			await _cleanup_and_exit(1)
			return
		initialized_value = player.get("is_initialized")
		if typeof(initialized_value) != TYPE_BOOL:
			printerr("FAIL AdvPlayer is_initialized property must remain bool")
			await _cleanup_and_exit(1)
			return

	if not initialized_value:
		printerr("FAIL AdvPlayer failed to initialize in %d frames" % wait_frames)
		await _cleanup_and_exit(1)
		return
	var vm_value: Variant = player.get("vm")
	if not vm_value is CsxVMReader:
		printerr("FAIL AdvPlayer VM must be a CsxVM")
		await _cleanup_and_exit(1)
		return
	var host_value: Variant = player.get("host")
	if not host_value is CsxHostClass:
		printerr("FAIL AdvPlayer host must be a CsxHost")
		await _cleanup_and_exit(1)
		return
	if not TestSupport.uses_isolated_saves(host_value, _test_save_dir):
		printerr("FAIL AdvPlayer did not use isolated test saves")
		await _cleanup_and_exit(1)
		return
	if player.find_child("BacklogPanel", true, false) != null:
		printerr("FAIL AdvPlayer must not expose a compatibility History UI")
		await _cleanup_and_exit(1)
		return
	print("  AdvPlayer initialized in %d frames" % wait_frames)

	# Advance 5 lines of dialogue
	for _i in range(5):
		player._advance_line()
		await process_frame
		await process_frame

	print("[2/5] Testing Bustup Rendering & Positioning ...")
	# Invoke SetBustup on slot 0 and run AdvScreen::update
	var vm: CsxVMReader = player.vm
	var host: CsxHostClass = player.host
	var adv: Variant = vm.globals_by_name.get("adv", null)
	if not adv is CsxVMReader.CsxInstance:
		printerr("FAIL AdvScreen instance must exist in vm globals")
		await _cleanup_and_exit(1)
		return

	var set_res := vm.call_function_sync("SetBustup", ["CA02_01M", 0, 0], 100_000)
	if not await _require(set_res.get("ok", false), "SetBustup call must succeed"):
		return
	var up_res := vm.call_function_sync("AdvScreen::update", [adv, 0, 0], 100_000)
	if not await _require(up_res.get("ok", false), "AdvScreen::update call must succeed"):
		return

	# Let process update bustup TextureRects
	await process_frame
	await process_frame

	var bustup_manager: Variant = adv.get_field("bustupMan")
	if not bustup_manager is CsxVMReader.CsxInstance:
		printerr("FAIL Bustup manager must be a CSX instance")
		await _cleanup_and_exit(1)
		return
	var bustup_array: Variant = bustup_manager.get_field("spr")
	if not bustup_array is Array or bustup_array.is_empty():
		printerr("FAIL Bustup sprite array must be non-empty")
		await _cleanup_and_exit(1)
		return
	var bustup_sprite: Variant = bustup_array[0]
	if not bustup_sprite is CsxHostClass.HostSprite or bustup_sprite.texture == null or not bustup_sprite.texture is Texture2D:
		printerr("FAIL Bustup sprite and texture must be valid")
		await _cleanup_and_exit(1)
		return
	var bustup_rects: Variant = player.get("bustup_rects")
	if not bustup_rects is Array or bustup_rects.is_empty() or not bustup_rects[0] is TextureRect:
		printerr("FAIL Legacy bustup rect array must contain a TextureRect")
		await _cleanup_and_exit(1)
		return
	var legacy_bustup_rect: TextureRect = bustup_rects[0]
	print("  Bustup 0 HostSprite:")
	if not await _require(bustup_sprite is CsxHostClass.HostSprite, "SetBustup must create the original HostSprite instance"):
		return
	print("    visible: ", bustup_sprite.is_visible)
	print("    position: ", bustup_sprite.position)
	print("    size: ", bustup_sprite.texture.get_size())
	print("    in HostWindow tree: ", player._host_window_contains_sprite(bustup_sprite))
	if not bustup_sprite.is_visible or bustup_sprite.texture == null or not bustup_sprite.texture is Texture2D:
		printerr("FAIL Bustup sprite texture must remain valid before inspection")
		await _cleanup_and_exit(1)
		return
	if not await _require(bustup_sprite.is_visible, "Bustup HostSprite must be visible"):
		return
	if bustup_sprite.texture == null or not bustup_sprite.texture is Texture2D:
		printerr("FAIL Bustup HostSprite texture became invalid before size check")
		await _cleanup_and_exit(1)
		return
	if not await _require(bustup_sprite.texture.get_size() == Vector2(588, 528), "Bustup texture must match CA02_01M (588, 528)"):
		return
	if not await _require(Vector2(bustup_sprite.position.x - bustup_sprite.rev_center.x, bustup_sprite.position.y - bustup_sprite.rev_center.y) == Vector2(106, 122), "Bustup HostSprite must be centered at (106, 122)"):
		return
	if not await _require(player._host_window_contains_sprite(bustup_sprite), "Story compositor must own the bustup HostSprite instead of the legacy layer"):
		return
	if not await _require(not legacy_bustup_rect.visible, "Legacy bustup fallback must stay hidden when the HostWindow compositor owns the sprite"):
		return
	print("  Bustup is retained and displayed by the original HostWindow/HostSprite path.")

	print("[3/5] Verifying no legacy History interface is present ...")
	if not await _require(player.find_child("BacklogPanel", true, false) == null and not player.has_method("_request_native_history"), "Only the authored input filter may open History"):
		return

	print("[4/5] Testing QuickSave, QuickLoad, audio restore and Video Fallback ...")
	# Use a real archive-backed BGM so the CSX Save path records a non-empty
	# playBgm value and the subsequent ScenarioLoop can exercise audio restore.
	var bgm_start: Dictionary = vm.call_function_sync("ScPlayBgm", ["BGM07"], 100_000)
	if not await _require(bgm_start.get("ok", false), "Original ScPlayBgm must start a real BGM before saving"):
		return
	if not await _require(host.current_bgm.to_lower() == "bgm07.mio" and player.bgm_player.playing, "BGM07.mio must be active before the save snapshot"):
		return
	# QuickSave captures the live CSX scenario object through the original script path.
	var sc_obj_before_save: Variant = vm.globals_by_name.get("scObj", null)
	if not sc_obj_before_save is CsxVMReader.CsxInstance:
		printerr("FAIL scObj must be a CSX instance before saving")
		await _cleanup_and_exit(1)
		return
	var saved_scenario_call := str(sc_obj_before_save.get_field("scenarioCall"))
	if not await _require(not saved_scenario_call.is_empty(), "Story scenarioCall must identify the active resume point before saving"):
		return
	if not await _require(player.save_to_slot(0), "QuickSave through AdvPlayer must succeed"):
		return
	if not await _require(str(sc_obj_before_save.get_field("playBgm")).to_lower() == "bgm07", "Original CSX Save must snapshot the active BGM base name"):
		return
	var saved_env_se: Variant = sc_obj_before_save.get_field("playEnvSe")
	if not await _require(saved_env_se is Array and saved_env_se.has("SE270"), "Original CSX GetPlayEnvSeList must save the active environmental sound tag"):
		return
	var qsave_path := host.get_save_path("QSave.dat")
	var qthumb_path := host.get_thumbnail_path("QSave.dat")
	if not await _require(FileAccess.file_exists(qsave_path), "QSave.dat must exist on disk"):
		return
	if not await _require(FileAccess.file_exists(qthumb_path), "QSave.png thumbnail must exist on disk"):
		return
	print("  QuickSave created: ", qsave_path, " and thumbnail: ", qthumb_path)

	# Change only in-memory CSX state after the serialized save; loading must
	# recover the actual saved Story continuation before the next VM frame.
	var mutation_marker := "__A04_TEST_MUTATION__"
	sc_obj_before_save.set_field("scenarioCall", mutation_marker)
	if not await _require(sc_obj_before_save.get_field("scenarioCall") == mutation_marker, "Post-save probe mutation must be applied in memory"):
		return
	if not await _require(player.load_from_slot(0), "QuickLoad through AdvPlayer must succeed"):
		return
	var restored_sc_obj: Variant = vm.globals_by_name.get("scObj", null)
	if not restored_sc_obj is CsxVMReader.CsxInstance:
		printerr("FAIL QuickLoad must restore scObj as a CSX instance")
		await _cleanup_and_exit(1)
		return
	if not await _require(str(restored_sc_obj.get_field("scenarioCall")) == saved_scenario_call, "QuickLoad must restore the saved Story continuation rather than the post-save mutation"):
		return
	# The synchronous CSX load sets isLoad before AdvPlayer re-enters ScenarioLoop.
	if not await _require(restored_sc_obj.get_field("isLoad") == -1, "scObj.isLoad should be -1 immediately after quick load"):
		return
	if not await _require(str(restored_sc_obj.get_field("playBgm")).to_lower() == "bgm07", "QuickLoad must restore the CSX-saved active BGM base name"):
		return
	var restored_env_se: Variant = restored_sc_obj.get_field("playEnvSe")
	if not await _require(restored_env_se is Array and restored_env_se.has("SE270"), "QuickLoad must restore the tagged environmental sound name"):
		return
	if not await _require(vm.functions.has("ScenarioLoop") and vm.ip == int(vm.functions.get("ScenarioLoop", -1)), "AdvPlayer must resume from the original ScenarioLoop after loading"):
		return
	if not await _require(vm.pending_call_args.size() == 1 and str(vm.pending_call_args[0]) == saved_scenario_call, "ScenarioLoop must receive the saved continuation as its argument"):
		return
	if not await _require(vm.call_stack.is_empty() and vm.eval_stack.is_empty(), "ScenarioLoop load restart must clear stale interpreter stacks"):
		return
	print("  QuickLoad restored scObj.scenarioCall='%s', BGM='%s', set isLoad=-1, and re-entered ScenarioLoop" % [saved_scenario_call, str(restored_sc_obj.get_field("playBgm"))])
	await process_frame
	if not await _require(host.current_bgm.to_lower() == "bgm07.mio" and player.bgm_player.playing, "Resumed original ScenarioLoop must restart the saved BGM07.mio"):
		return
	if not await _require(host.current_env_se.to_lower() == "se270.mio" and host.env_se_player.playing, "Resumed original ScenarioLoop must restart the saved SE270.mio environmental sound"):
		return

	# Movie host lifecycle: OpenMovie selects the source; PlayMovie starts it.
	var movie_sprite := CsxHostClass.HostSprite.new(9801, host)
	var movie_requests: Array[String] = []
	var movie_modes: Array[int] = []
	var stop_requests := [0]
	host.movie_requested.connect(func(filename: String, mode: int, _rewind_frame: int, _end_frame: int, _repeat: bool, _sprite_id: int):
		movie_requests.append(filename)
		movie_modes.append(mode)
	)
	host.movie_stop_requested.connect(func(): stop_requests[0] += 1)
	var unopened_movie_sprite := CsxHostClass.HostSprite.new(9800, host)
	unopened_movie_sprite.filename = "opening.mei"
	if not await _require(unopened_movie_sprite.play_movie(0) == 0 and movie_requests.is_empty(), "PlayMovie must fail without a successful OpenMovie even when a filename is set"):
		return
	if not await _require(movie_sprite.open_movie("opening.mei") == 1, "OpenMovie must retain the original MEI path"):
		return
	if not await _require(movie_requests.is_empty(), "OpenMovie must not start playback before PlayMovie"):
		return
	movie_sprite.release()
	if not await _require(host.movie_opened and host.movie_owner_instance_id == movie_sprite.get_instance_id(), "Sprite.Release must not close an explicitly opened MovieSprite resource"):
		return
	if not await _require(movie_sprite.play_movie(0x403) == 1 and movie_requests == ["opening.mei"] and movie_modes == [0x403], "PlayMovie must dispatch the selected original movie and native mode flags to the host"):
		return
	movie_sprite.stop_movie()
	if not await _require(stop_requests[0] == 1 and not host.is_movie_playing, "StopMovie must stop host playback and clear its state"):
		return
	movie_sprite.close_movie()
	if not await _require(movie_sprite.filename.is_empty() and stop_requests[0] == 2, "CloseMovie must stop playback and release the selected path"):
		return
	# The host routes original MEI through the in-process decoder only after the
	# owner successfully opens it, then releases it through MovieSprite methods.
	if not await _require(movie_sprite.open_movie("opening.mei") == 1, "OpenMovie must select the original MEI before native playback"):
		return
	if not await _require(movie_sprite.play_movie(0) == 1 and host.is_movie_playing and player.mei_movie_active, "PlayMovie must start native MEI playback for the opened original movie"):
		return
	movie_sprite.stop_movie()
	if not await _require(not host.is_movie_playing and not player.mei_movie_active, "StopMovie must stop native MEI playback cleanly"):
		return
	movie_sprite.close_movie()
	print("  Native MEI movie lifecycle passed!")

	print("[5/5] Verifying original game files are 100% pristine and unmodified ...")
	var csx_hash_after := FileAccess.get_sha256(csx_path)
	var data1_hash_after := FileAccess.get_sha256(data1_path)
	var voice_hash_after := FileAccess.get_sha256(voice_path)
	var sound_hash_after := FileAccess.get_sha256(sound_path)

	if not await _require(csx_hash_before == csx_hash_after, "CSX file must remain completely unmodified!"):
		return
	if not await _require(data1_hash_before == data1_hash_after, "data1.noa must remain completely unmodified!"):
		return
	if not await _require(voice_hash_before == voice_hash_after, "voice.noa must remain completely unmodified!"):
		return
	if not await _require(sound_hash_before == sound_hash_after, "sound.noa must remain completely unmodified!"):
		return
	print("  Hashes match perfectly: CSX and NOA files are completely untouched.")

	await _cleanup_and_exit(0)


func _has_property(object: Object, property_name: String) -> bool:
	if not is_instance_valid(object):
		return false
	for property_info in object.get_property_list():
		if str(property_info.get("name", "")) == property_name:
			return true
	return false


func _require(condition: bool, message: String) -> bool:
	if condition:
		return true
	printerr("FAIL " + message)
	await _cleanup_and_exit(1)
	return false


func _cleanup_and_exit(exit_code: int) -> void:
	if _cleanup_started:
		return
	_cleanup_started = true
	var final_status := exit_code
	if is_instance_valid(_player):
		if not _player.has_method("_shutdown_runtime_session"):
			printerr("FAIL AdvPlayer is missing _shutdown_runtime_session")
			final_status = 1
		else:
			_player.call("_shutdown_runtime_session")
			if not _has_property(_player, "runtime_shutdown"):
				printerr("FAIL AdvPlayer runtime_shutdown property is missing after shutdown")
				final_status = 1
			else:
				var shutdown_value: Variant = _player.get("runtime_shutdown")
				if typeof(shutdown_value) != TYPE_BOOL or not shutdown_value:
					printerr("FAIL AdvPlayer runtime must shut down before test teardown")
					final_status = 1
	if is_instance_valid(_player):
		_player.free()
		_player = null
	await process_frame
	await create_timer(0.25).timeout
	if not _test_save_dir.is_empty():
		TestSupport.remove_test_saves(_test_save_dir)
		var save_path := ProjectSettings.globalize_path(_test_save_dir)
		if DirAccess.dir_exists_absolute(save_path):
			printerr("FAIL Could not remove isolated Bustup save directory")
			final_status = 1
	if final_status == 0 and not _expectation_failed:
		finish_success("PASS All Bustup, Save/Load and Video Integration Smoke Tests!")
	else:
		quit(final_status if final_status != 0 else 1)
