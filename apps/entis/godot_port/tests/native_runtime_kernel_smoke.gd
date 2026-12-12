extends SceneTree

const Kernel = preload("res://scripts/native_runtime_kernel.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")

var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var first := _replay_command_and_sleep()
	var second := _replay_command_and_sleep()
	_expect(first == second, "Separate fresh VM/Host instances must replay to the same semantic trace")
	_expect(first.get("events", []).size() >= 10 and first.get("omitted") == 0, "Replay comparison must cover the complete trace")
	_test_waiting_confirmation_and_handoff()
	_test_timed_modal_command()
	_test_skipped_story_boundary()
	if failures > 0:
		quit(1)
		return
	print("PASS production kernel deterministic replay: authored Window command, input ownership, explicit sleep/clock, confirmation and budget")
	quit(0)


func _test_skipped_story_boundary() -> void:
	for skip: int in [-1, 0]:
		var kernel := Kernel.new()
		var host := Host.new("")
		var vm := VM.new(host)
		var screen := VM.CsxInstance.new("AdvScreen")
		screen.set_field("fSkip", skip)
		vm.image = PackedByteArray([9, 1, 9, 1])
		vm.is_halted = false
		vm.call_stack.append(VM.StackFrame.new("StoryFixture"))
		vm.call_stack.append(VM.StackFrame.new("AdvScreen::hitret", 2, screen))
		var result := kernel.run_slice(vm, host, 1000, 10, true)
		if skip != 0:
			_expect(result.reason == Kernel.Stop.STORY_PAGE and result.steps == 1 and vm.ip == 2 and not vm.is_halted,
				"Fast-forward presents the completed page before executing the next instruction")
			var resumed := kernel.run_slice(vm, host, 2000, 10, true)
			_expect(resumed.reason == Kernel.Stop.HALTED, "Fast-forward page boundary must not block the next frame")
		else:
			_expect(result.reason == Kernel.Stop.HALTED and result.steps == 2, "A normal page return must not add a fast-forward yield")
		vm.shutdown_runtime()
		host.shutdown_runtime()


func _replay_command_and_sleep() -> Dictionary:
	var kernel := Kernel.new()
	var host := Host.new("")
	var vm := VM.new(host)
	var game_window := Host.HostWindow.new(host)
	var background_window := Host.HostWindow.new(host)
	var response := VM.CsxInstance.new("Command")
	for unused in range(4):
		vm.data_vars.append({"value": null})
	vm.data_vars.append({"name": "window", "value": game_window})
	vm.data_vars.append({"name": "command", "value": response})
	vm.data_by_name["window"] = game_window
	vm.data_by_name["command"] = response
	var image := PackedByteArray()
	_write_enter(image, "Replay")
	_write_load_integer(image, 4, 4) # DATA[4]: authored HostWindow receiver.
	_write_load_integer(image, 4, 5) # DATA[5]: command output object.
	_write_call(image, 2, 2, "GetCommand")
	image.append(1) # free return value
	_write_load_integer(image, 0, 10)
	_write_call(image, 5, 1, "Sleep")
	image.append(1)
	_write_call(image, 5, 0, "GetCurrentTime")
	image.append_array(PackedByteArray([9, 0]))
	vm.image = image
	vm.functions["Replay"] = 0

	kernel.enable_trace(128)
	_expect(kernel.begin_entry(vm, host, "Replay", [], "replay"), "Start actual synthetic CSX entry through the kernel")
	var scope := host.current_command_scope()
	game_window.get_joy_button_pushed(1, 0, false)
	_expect(host.is_waiting_input, "Empty authored advance query enters an owned wait")
	_expect(kernel.submit_command(host, "BACKGROUND", "", 0, 11, null, background_window, scope, "", null), "Background window can retain its own command")
	var background := kernel.run_slice(vm, host, 1_000, 100, true)
	_expect(background.reason == Kernel.Stop.INPUT and background.steps == 0 and host.pending_command_count() == 1,
		"Background event must not wake or get consumed by the foreground")
	host.command_overflow_reported = true
	_expect(not kernel.submit_command(host, "STALE", "", 0, 0, null, game_window, scope - 1, "", null)
		and host.is_waiting_input, "Stale generation must not wake the foreground wait")
	_expect(kernel.submit_command(host, "ID_REPLAY", "ID_PAGE\\ID_REPLAY", 2, 73, Vector2i(31, 72), game_window, scope, "", null), "Correct window and scope must accept the native command")
	var budget := kernel.run_slice(vm, host, 2_000, 3, true)
	_expect(budget.reason == Kernel.Stop.BUDGET and budget.steps == 3 and response.get_field("strID") == null,
		"Instruction budget must stop before original Window.GetCommand")
	var sleep := kernel.run_slice(vm, host, 4_000, 100, true)
	_expect(sleep.reason == Kernel.Stop.SLEEP and sleep.steps == 4 and vm.cooperative_sleep_deadline_usec == 14_000,
		"The authored wait must use the supplied slice timestamp")
	_expect(response.get_field("strID") == "ID_REPLAY" and response.get_field("strFullID") == "ID_PAGE\\ID_REPLAY"
		and response.get_field("nNotification") == 2 and response.get_field("nParameter") == 73,
		"Original GetCommand must consume the same full payload, not an invented UI event")
	_expect(host.command_cursor_override == Vector2i(31, 72) and host.command_cursor_override_expires_usec == 504_000,
		"Native cursor uses the same clock without touching the physical mouse")
	var early := kernel.run_slice(vm, host, 13_999, 100, true)
	_expect(early.reason == Kernel.Stop.SLEEP and early.steps == 0, "No wall-time invocation may resume a sleeping CSX")
	var finished := kernel.run_slice(vm, host, 14_000, 100, true)
	_expect(finished.reason == Kernel.Stop.HALTED and finished.steps == 3 and vm.last_return_value is int and vm.last_return_value == 14,
		"Sleep completes at its exact supplied deadline and GetCurrentTime shares it")
	_expect(host.has_pending_commands_for_window(background_window.get_instance_id()) and host.pending_command_count() == 1,
		"Other-window ingress order/state is untouched and no advance has been fabricated")
	_expect(host.runtime_slice_now_usec == -1 and host.advance_ticks == 0, "Kernel restores the external clock adapter/latch")
	var trace := kernel.trace_snapshot()
	var events: Array = trace["events"]
	_expect(events[2].get("window") == 1 and events[4].get("window") == 2,
		"Stable local aliases must distinguish windows without exposing Godot instance IDs")
	(events[0] as Dictionary)["scope"] = -100
	_expect(kernel.trace_snapshot()["events"][0].get("scope") == scope, "Trace reads must not mutate recorded state")
	vm.shutdown_runtime()
	host.shutdown_runtime()
	return kernel.trace_snapshot()


func _test_waiting_confirmation_and_handoff() -> void:
	var kernel := Kernel.new()
	var host := Host.new("")
	var vm := VM.new(host)
	host.confirmation_requested.connect(func(_prompt: String) -> void: pass)
	var image := PackedByteArray()
	_write_enter(image, "ConfirmFixture")
	_write_load_integer(image, 0, 1)
	_write_call(image, 5, 1, "Confirm")
	image.append_array(PackedByteArray([9, 0]))
	vm.functions["ConfirmFixture"] = 0
	vm.image = image
	kernel.enable_trace(3)
	_expect(kernel.begin_entry(vm, host, "ConfirmFixture", [], "confirm"), "Start confirmation fixture")
	var pending := kernel.run_slice(vm, host, 100, 50, false)
	_expect(pending.reason == Kernel.Stop.CONFIRMATION and pending.steps == 3, "Title-like scheduler exposes actual CSX confirmation wait")
	var unchanged := kernel.run_slice(vm, host, 200, 50, false)
	_expect(unchanged.reason == Kernel.Stop.CONFIRMATION and unchanged.steps == 0, "Unanswered confirmation has zero instruction progress")
	_expect(host.resolve_confirmation(-1), "The real Host confirmation channel supplies its answer")
	var handoff := kernel.run_slice(vm, host, 200, 50, false, func() -> bool: return true)
	_expect(handoff.reason == Kernel.Stop.HANDOFF and handoff.steps == 0 and not vm.is_halted,
		"Frontend handoff must stop before executing remaining original instructions")
	var resumed := kernel.run_slice(vm, host, 200, 50, false)
	_expect(resumed.reason == Kernel.Stop.HALTED and resumed.steps == 1 and vm.last_return_value == -1, "VM, not frontend, consumes the confirmation answer")
	var trace := kernel.trace_snapshot()
	_expect(trace["events"].size() == 3 and trace["omitted"] == 3, "Trace retains a bounded, explicitly truncated prefix")
	kernel.enable_trace(0)
	_expect(kernel.trace_snapshot()["events"].is_empty(), "Trace can be disabled and cleared")
	vm.shutdown_runtime()
	host.shutdown_runtime()


func _test_timed_modal_command() -> void:
	var kernel := Kernel.new()
	var host := Host.new("")
	var vm := VM.new(host)
	var active := Host.HostWindow.new(host)
	var other := Host.HostWindow.new(host)
	var response := VM.CsxInstance.new("Command")
	for unused in range(4):
		vm.data_vars.append({"value": null})
	vm.data_vars.append({"name": "window", "value": active})
	vm.data_by_name["window"] = active
	vm.data_by_name["command"] = response
	vm.data_vars.append({"name": "command", "value": response})
	var image := PackedByteArray()
	var modal := "TestTimingScope"
	var form := Host.HostSprite.new(0, host)
	form.fields["form_page_id"] = "TEST_OWNED_FORM"
	form.is_button = true
	active.add_sprite(4, form)
	for consume: int in [-1, 0]:
		var entry := image.size()
		var entry_name := "consume" if consume != 0 else "peek"
		vm.functions[entry_name] = entry
		_write_enter(image, modal)
		_write_load_integer(image, 4, 4)
		_write_load_integer(image, 4, 5)
		_write_load_integer(image, 0, 33)
		_write_load_integer(image, 0, consume)
		_write_call(image, 2, 4, "GetCommand")
		image.append_array(PackedByteArray([9, 0]))
	var sync_address := image.size()
	_write_enter(image, "SyncFixture")
	_write_load_integer(image, 0, 42)
	image.append_array(PackedByteArray([9, 0]))
	vm.image = image

	_expect(kernel.begin_entry(vm, host, "consume", [], "config-command"), "Begin modal with a real timed command opcode")
	_mark_owned_test_form(vm, form)
	var generation := host.current_command_scope()
	var waiting := kernel.run_slice(vm, host, 1000, 30, true)
	_expect(waiting.reason == Kernel.Stop.COOPERATIVE_WAIT and waiting.steps == 5 and vm.eval_stack.is_empty(),
		"Empty modal wait suspends the authored result without pushing an empty value prematurely")
	var evaluated := vm.call_address_sync(sync_address, [], 10)
	_expect(evaluated.get("ok", false) and evaluated.get("result", evaluated.get("value", 0)) == 42,
		"Unrelated synchronous work runs without consuming the pending modal continuation")
	_expect(kernel.submit_command(host, "OTHER", "", 0, 1, null, other, generation, "", null), "Queue a background command")
	var early := kernel.run_slice(vm, host, 2000, 30, true)
	_expect(early.steps == 0 and response.get_field("strID") == null, "A different window cannot wake the modal")
	_expect(kernel.submit_command(host, "RIGHT", "FORM_RIGHT", 2, 71, Vector2i(17, 21), active, generation, "", form), "Queue foreground event")
	var wake := kernel.run_slice(vm, host, 3000, 30, true)
	_expect(wake.reason == Kernel.Stop.HALTED and vm.last_return_value == 1 and wake.steps == 1,
		"Same-window command wakes before timeout and completes exactly one suspended return")
	_expect(response.get_field("strID") == "RIGHT" and response.get_field("nParameter") == 71 and host.command_cursor_override == Vector2i(17, 21),
		"Resumed GetCommand applies the same output payload and cursor semantics")
	_expect(host.has_pending_commands_for_window(other.get_instance_id()) and not host.has_pending_commands_for_window(active.get_instance_id()),
		"Consuming a foreground event does not drain other windows")

	_expect(kernel.begin_entry(vm, host, "consume", [], "timeout"), "Begin independent timeout case")
	_mark_owned_test_form(vm, form)
	kernel.run_slice(vm, host, 10000, 30, true)
	_expect(kernel.run_slice(vm, host, 42999, 30, true).steps == 0, "33 ms wait does not expire early")
	_expect(kernel.run_slice(vm, host, 43000, 30, true).reason == Kernel.Stop.HALTED and vm.last_return_value == 0,
		"Timeout resumes the opcode after the call with one empty result")

	_expect(kernel.begin_entry(vm, host, "peek", [], "peek"), "Begin non-consuming timed poll")
	_mark_owned_test_form(vm, form)
	kernel.run_slice(vm, host, 50000, 30, true)
	generation = host.current_command_scope()
	_expect(kernel.submit_command(host, "PEEK", "", 0, 2, null, active, generation, "", form), "Queue command after peek suspended")
	_expect(kernel.run_slice(vm, host, 51000, 30, true).reason == Kernel.Stop.HALTED and vm.last_return_value == 1
		and host.has_pending_commands_for_window(active.get_instance_id()), "Wait continuation preserves non-consuming peek")

	_expect(kernel.begin_entry(vm, host, "consume", [], "retiring"), "Begin a scope that will retire")
	_mark_owned_test_form(vm, form)
	kernel.run_slice(vm, host, 60000, 30, true)
	generation = host.begin_command_scope("replacement")
	_expect(kernel.submit_command(host, "NEW", "", 0, 3, null, active, generation, "", form), "Queue replacement event in new generation")
	_expect(kernel.run_slice(vm, host, 61000, 30, true).reason == Kernel.Stop.HALTED and vm.last_return_value == 0
		and host.has_pending_commands_for_window(active.get_instance_id()), "Retiring poll must not consume the next generation's input")
	vm.shutdown_runtime()
	host.shutdown_runtime()


func _mark_owned_test_form(vm: VM, form: Host.HostSprite) -> void:
	# Enter the authored frame, then model the attached form as if built by
	# its CSX CreateFormPage call. The dispatch name is deliberately generic.
	_expect(vm.step() and not vm.call_stack.is_empty(), "Enter one native focus owner")
	var owner := vm.call_stack.back() as VM.StackFrame
	owner.authored_form_ref = weakref(form)
	vm.call_stack.push_front(VM.StackFrame.new("TestOuterApplication"))


func _write_enter(image: PackedByteArray, id: String) -> void:
	image.append(4)
	_write_string(image, id)
	_write_s32(image, 0)


func _write_call(image: PackedByteArray, mode: int, count: int, id: String) -> void:
	image.append_array(PackedByteArray([8, mode]))
	_write_s32(image, count)
	_write_string(image, id)


func _write_load_integer(image: PackedByteArray, mode: int, value: int) -> void:
	image.append_array(PackedByteArray([2, mode, 4]))
	_write_s32(image, value)


func _write_string(image: PackedByteArray, value: String) -> void:
	var bytes := value.to_utf16_buffer()
	_write_s32(image, bytes.size() >> 1)
	image.append_array(bytes)


func _write_s32(image: PackedByteArray, value: int) -> void:
	var start := image.size()
	image.resize(start + 4)
	image.encode_s32(start, value)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL ", message)
