extends SceneTree

const CsxHostClass = preload("res://scripts/csx_host.gd")
const CsxVMReader = preload("res://scripts/csx_vm.gd")


func _initialize() -> void:
	var host = CsxHostClass.new()
	var vm = CsxVMReader.new(host)
	var window = CsxHostClass.HostWindow.new(host)
	var other_window = CsxHostClass.HostWindow.new(host)
	var scope: int = host.begin_command_scope("flush-integration-smoke")
	if host.push_command("INVALID_SCOPE_SENTINEL", "", 0, 0, null, window, -2) or host.pending_command_count() != 0:
		_fail(host, vm, "Only the documented -1 scope sentinel is implicitly current")
		return
	# Reproduce a native empty advance poll, not a manually toggled flag.
	if window.get_joy_button_pushed(1, 0) != 0 or not host.is_waiting_input:
		_fail(host, vm, "The active window's empty poll should wait")
		return
	if not host.push_command("ID_BACKGROUND", "", 0, 0, null, other_window, scope):
		_fail(host, vm, "The other live window's command should still be queued")
		return
	if not host.is_waiting_input or host.has_pending_commands_for_window(window.get_instance_id()):
		_fail(host, vm, "A background window command must not wake the window waiting on input")
		return
	if not host.has_pending_commands_for_window(other_window.get_instance_id()):
		_fail(host, vm, "The background command should remain visible to its own window")
		return
	host.flush_window_commands(other_window.get_instance_id())
	if not host.push_command("ID_TEST", "ID_TEST_FULL", 4, 9, Vector2i(17, 23), window, scope):
		_fail(host, vm, "Host rejected command before FlushCommandQueue")
		return
	if host.is_waiting_input or host.pending_command_count() != 1:
		_fail(host, vm, "Accepted Host command must wake the project scheduler and remain queued")
		return

	var flush_result: Variant = vm._dispatch_window_method(window, "FlushCommandQueue", [0])
	if flush_result != 0 or host.pending_command_count() != 0:
		_fail(host, vm, "Disabled FlushCommandQueue should clear the target window")
		return
	if host.push_command("BLOCKED", "", 0, 0, null, window, scope):
		_fail(host, vm, "A post-flush callback must not enqueue while the target is disabled")
		return
	if not host.push_command("OTHER", "", 0, 0, null, other_window, scope):
		_fail(host, vm, "An unrelated window must remain enabled")
		return
	vm._dispatch_window_method(window, "FlushCommandQueue", [-1])
	if host.pending_command_count() != 1 or not host.has_pending_commands_for_window(other_window.get_instance_id()):
		_fail(host, vm, "Re-enabling target must preserve other-window events")
		return
	host.flush_window_commands(other_window.get_instance_id())
	window.suspend_command_ingress_until_poll()
	vm._dispatch_window_method(window, "FlushCommandQueue", [-1])
	if window.accepts_command_ingress() or not other_window.accepts_command_ingress():
		_fail(host, vm, "Intermediate flush must not unlock a returning UI or block other windows")
		return
	if vm._dispatch_window_method(window, "GetCommand", [null, 0, -1]) != 0 or not window.accepts_command_ingress():
		_fail(host, vm, "The next authored poll must unlock that window even without an event")
		return
	if not host.push_command("ID_TEST", "ID_TEST_FULL", 4, 9, Vector2i(17, 23), window, scope):
		_fail(host, vm, "An enabled window must accept a new command")
		return
	var command = CsxVMReader.CsxInstance.new("Command")
	if vm._dispatch_window_method(window, "GetCommand", [command, 0, 0]) != 1 or host.pending_command_count() != 1 or command.get_field("strID") != "ID_TEST":
		_fail(host, vm, "A zero final argument peeks without dequeueing")
		return
	var get_result: Variant = vm._dispatch_window_method(window, "GetCommand", [command, 0, -1])
	if get_result != 1 or host.pending_command_count() != 0:
		_fail(host, vm, "HostWindow GetCommand should consume the queued event exactly once")
		return
	if command.get_field("strID") != "ID_TEST" or command.get_field("strFullID") != "ID_TEST_FULL":
		_fail(host, vm, "HostWindow GetCommand should transfer command identifiers through the VM dispatcher")
		return
	if command.get_field("nNotification") != 4 or command.get_field("nParameter") != 9:
		_fail(host, vm, "HostWindow GetCommand should transfer notification and parameter through the VM dispatcher")
		return
	var window_id: int = window.get_instance_id()
	if not host.is_native_command_dispatch_pending(window_id):
		_fail(host, vm, "Consuming a HostWindow command must keep its script dispatch runnable until the next empty poll")
		return
	if vm._dispatch_window_method(other_window, "GetCommand", [command]) != 0 or not host.is_native_command_dispatch_pending(window_id):
		_fail(host, vm, "An unrelated window's empty GetCommand poll must not clear another window's dispatch state")
		return
	var other_window_id: int = other_window.get_instance_id()
	if host.is_native_command_dispatch_pending(other_window_id):
		_fail(host, vm, "Per-window dispatch lookup must not treat another live window's pending dispatch as local")
		return
	var negative_probe_id := -2
	while negative_probe_id == window_id or negative_probe_id == other_window_id:
		negative_probe_id -= 1
	if host.is_native_command_dispatch_pending(negative_probe_id):
		_fail(host, vm, "Only -1 may select the global dispatch query; another negative ID must be checked exactly")
		return
	host.is_waiting_input = false
	if other_window.get_joy_button_pushed(1, 0) != 0 or not host.is_waiting_input or not host.is_native_command_dispatch_pending(window_id):
		_fail(host, vm, "A different window's advance-button poll must not be suppressed by another window's pending dispatch")
		return
	host.is_waiting_input = false
	if window.get_joy_button_pushed(1, 0) != 0 or host.is_waiting_input:
		_fail(host, vm, "An advance-button poll must not re-arm the scheduler wait while the same window's command dispatch is pending")
		return
	var input_filter: CsxHostClass.HostInputFilter = CsxHostClass.HostInputFilter.new(host)
	input_filter.open_filter(0, window)
	host.is_waiting_input = false
	if window.get_joy_button_pushed(1, 0) != 0 or host.is_waiting_input:
		_fail(host, vm, "An active input filter must preserve the same window's pending command dispatch")
		return
	host.yield_for_sprite_activation = false
	if window.get_joy_button_pushed(1, 0, true) != 0 or host.is_waiting_input or not host.yield_for_sprite_activation:
		_fail(host, vm, "A filtered activation poll must keep dispatch runnable while preserving cooperative sprite yield")
		return
	host.is_waiting_input = false
	var direct_same_window_poll: Variant = vm._dispatch_input_filter_method(input_filter, "GetJoyButtonPushed", [1, 0])
	if direct_same_window_poll != 0 or host.is_waiting_input:
		_fail(host, vm, "Direct CSX HostInputFilter polling must use its owning window's pending dispatch")
		return
	input_filter.close_filter()
	input_filter.open_filter(0, other_window)
	host.is_waiting_input = false
	var direct_other_window_poll: Variant = vm._dispatch_input_filter_method(input_filter, "GetJoyButtonPushed", [1, 0])
	if direct_other_window_poll != 0 or host.is_waiting_input or not host.is_native_command_dispatch_pending(window_id):
		_fail(host, vm, "A non-Story direction poll must not park the scheduler or touch another window's pending dispatch")
		return
	vm.call_stack.append(CsxVMReader.StackFrame.new("AdvScreen::hitret"))
	var authored_story_poll: Variant = vm._dispatch_input_filter_method(input_filter, "GetJoyButtonPushed", [1, 0])
	if authored_story_poll != 0 or host.is_waiting_input:
		_fail(host, vm, "An empty authored Story poll waits at the loop boundary, not before shortcut checks")
		return
	vm._commit_idle_input_boundary()
	vm.call_stack.clear()
	if not host.is_waiting_input or not host.is_native_command_dispatch_pending(window_id):
		_fail(host, vm, "Story may park at its boundary without consuming a different window's dispatch")
		return
	input_filter.close_filter()
	host.is_waiting_input = false
	if vm._dispatch_window_method(window, "GetCommand", [command]) != 0:
		_fail(host, vm, "HostWindow GetCommand should return empty after consuming the sole event")
		return
	if host.is_native_command_dispatch_pending(window_id):
		_fail(host, vm, "An empty GetCommand poll must clear that window's dispatch state")
		return
	var abandoned_window: CsxHostClass.HostWindow = CsxHostClass.HostWindow.new(host)
	var abandoned_window_id: int = abandoned_window.get_instance_id()
	host.mark_native_command_dispatch(abandoned_window_id)
	if not host.is_native_command_dispatch_pending(abandoned_window_id):
		_fail(host, vm, "A live window's command dispatch state must be tracked")
		return
	abandoned_window = null
	if host.is_native_command_dispatch_pending(abandoned_window_id):
		_fail(host, vm, "A destroyed window must not leave stale command dispatch state")
		return
	host.mark_native_command_dispatch(window_id)
	host.begin_command_scope("dispatch-reset")
	if host.is_native_command_dispatch_pending():
		_fail(host, vm, "Starting a fresh command scope must clear abandoned dispatch state")
		return

	vm.shutdown_runtime()
	host.shutdown_runtime()
	print("PASS VM HostWindow dispatch push -> FlushCommandQueue -> GetCommand integration (scoped flush/enable and peek/pop)")
	quit(0)


func _fail(host: Variant, vm: Variant, message: String) -> void:
	if vm != null:
		vm.shutdown_runtime()
	if host != null:
		host.shutdown_runtime()
	printerr("FAIL ", message)
	quit(1)
