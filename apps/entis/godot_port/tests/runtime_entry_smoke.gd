extends SceneTree

const Player = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")

class StartupProbe extends Player:
	var startup_attempts := 0

	func _resolve_game_script() -> Dictionary:
		startup_attempts += 1
		return {}


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_scene_transition("Sleep")
	_test_scene_transition("Confirm")
	_test_missing_confirmation_provider()
	_test_top_level_completion()
	await _test_terminal_startup()
	if failures != 0:
		quit(1)
		return
	print("PASS replaced CSX entries discard waits; terminal players neither start nor listen")
	quit(0)


func _test_scene_transition(wait_function: String) -> void:
	var player := Player.new()
	var host := Host.new("")
	var vm := VM.new(host)
	player.host = host
	player.vm = vm
	# An explicit test provider verifies deferred entry cleanup without any
	# project-drawn confirmation or production signal binding.
	var offered: Array[String] = []
	host.confirmation_requested.connect(func(prompt: String) -> void: offered.append(prompt))

	var image := PackedByteArray()
	_append_integer(image, 600_000)
	image.append_array(PackedByteArray([8, 5]))
	_append_s32(image, 1)
	var name_bytes := wait_function.to_utf16_buffer()
	_append_s32(image, name_bytes.size() / 2)
	image.append_array(name_bytes)
	_append_integer(image, 11)
	image.append_array(PackedByteArray([9, 0]))
	var title_address := image.size()
	_append_integer(image, 73)
	image.append_array(PackedByteArray([9, 0]))
	vm.image = image
	vm.functions["Starting"] = title_address
	vm.globals_by_name["session-marker"] = "retained"
	vm.is_halted = false

	var entered_wait := vm.step() and vm.step() and vm.cooperative_yield_requested
	_expect(entered_wait, "%s fixture must suspend old entry" % wait_function)
	if wait_function == "Sleep":
		_expect(vm.cooperative_sleep_deadline_usec > Time.get_ticks_usec(), "Sleep fixture must leave an unexpired deadline")
	else:
		_expect(vm.awaiting_host_confirmation and host.pending_confirmation_active and offered.size() == 1, "An explicit provider must receive an unanswered prompt")

	_expect(player._show_title_screen(), "Player must be able to replace the previous %s suspension with Title" % wait_function)
	_expect(vm.cooperative_sleep_deadline_usec == 0 and not vm.cooperative_yield_requested and not vm.awaiting_host_confirmation, "New title must not inherit %s suspension" % wait_function)
	_expect(not host.pending_confirmation_active and not host.resolve_confirmation(-1), "Abandoned confirmation must not remain answerable")
	_expect(vm.step() and vm.eval_stack == [73] and vm.step() and vm.is_halted and vm.last_return_value == 73, "Title must advance immediately without a stale return value from %s" % wait_function)
	_expect(vm.globals_by_name.get("session-marker") == "retained", "Scene transition must preserve session globals")
	player._shutdown_runtime_session()
	player.free()


func _test_missing_confirmation_provider() -> void:
	var host := Host.new("")
	var vm := VM.new(host)
	var answer := host.call_host_function("Confirm", ["test only"], vm)
	_expect(answer.get("handled", false) and answer.get("result", -1) == 0
		and not answer.get("deferred", false) and not host.pending_confirmation_active
		and not host.last_error.is_empty(),
		"An external Confirm without an explicit provider must reject without deferring")
	vm.shutdown_runtime()
	host.shutdown_runtime()


func _test_top_level_completion() -> void:
	var host := Host.new("")
	var vm := VM.new(host)
	var image := PackedByteArray()
	_append_named_return(image, "ScenarioLoop")
	var sync_address := image.size()
	_append_named_return(image, "TestSynchronousHelper")
	vm.image = image
	vm.functions["ScenarioLoop"] = 0
	vm.functions["TestSynchronousHelper"] = sync_address
	_expect(vm.start_entry("ScenarioLoop") and vm.step() and vm.step(), "Named original Story fixture must return normally")
	_expect(vm.is_halted and vm.completed_entry_name == "ScenarioLoop", "Normal Story entry completion must be distinguishable from an error or external halt")
	_expect(vm.call_function_sync("TestSynchronousHelper", []).get("ok", false) and vm.completed_entry_name == "ScenarioLoop", "A synchronous helper must not change completed Story provenance")
	_expect(vm.start_entry("TestSynchronousHelper") and vm.completed_entry_name.is_empty(), "A new entry must clear the previous Story completion")
	vm.shutdown_runtime()
	host.shutdown_runtime()


func _append_named_return(image: PackedByteArray, name: String) -> void:
	image.append(4)
	var bytes := name.to_utf16_buffer()
	@warning_ignore("integer_division")
	_append_s32(image, bytes.size() / 2)
	image.append_array(bytes)
	_append_s32(image, 0)
	image.append_array(PackedByteArray([9, 1]))


func _test_terminal_startup() -> void:
	var player := StartupProbe.new()
	root.add_child(player)
	root.remove_child(player)
	await process_frame
	_expect(player.runtime_shutdown and player.startup_attempts == 0 and player.host == null and player.vm == null, "Detached terminal player must ignore a queued deferred startup")
	player.free()


func _append_integer(image: PackedByteArray, value: int) -> void:
	image.append_array(PackedByteArray([2, 0, 4]))
	_append_s32(image, value)


func _append_s32(image: PackedByteArray, value: int) -> void:
	var offset := image.size()
	image.resize(offset + 4)
	image.encode_s32(offset, value)


func _expect(condition: bool, diagnostic: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL ", diagnostic)
