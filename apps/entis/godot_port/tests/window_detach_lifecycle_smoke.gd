extends SceneTree

const Vm = preload("res://scripts/csx_vm.gd")
const Host = preload("res://scripts/csx_host.gd")
const TEST_FRAME := "SyntheticDialog::run"
const TEST_PAGE := "SYNTHETIC_CLOSING_PAGE"


var _host: Host
var _vm: Vm
var _window: Host.HostWindow


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_host = Host.new("")
	_vm = Vm.new(_host)
	_window = Host.HostWindow.new(_host)
	_vm.data_vars = [{}, {}, {}, {}, {"value": _window}]
	_vm.image = PackedByteArray([2, 0, 4, 42, 0, 0, 0, 9, 0]) # load 42; return
	_vm.functions["Replace"] = 0

	# A separate compatibility policy uses the same mechanics as the original
	# Voice Details page. Only its exact attachment/activation can be retired.
	_reset_entry()
	var outgoing := _page()
	var child := Host.HostSprite.new(0, _host)
	child.is_visible = true
	child.size = Vector2i(8, 8)
	outgoing.add_sprite(0, child)
	var sibling := _page("SIBLING")
	_host.push_command("STALE", "", 0, 0, null, _window, -1, "", child)
	_host.push_command("SAME_WINDOW_SIBLING", "", 0, 0, null, _window, -1, "", sibling)
	var return_value: Variant = _vm._dispatch_window_method(_window, "DetachSprite", [outgoing])
	if return_value != 0 or not _vm.refresh_cooperative_sleep() or not _window.root_sprites.has(outgoing):
		_fail("An opted-in asynchronous detach must yield after acknowledgement, preserving its attached sprite")
		return
	var commands := _host.pending_commands_snapshot()
	if (not outgoing.is_enabled_native() or child.is_effectively_input_enabled() or child.is_hit_at(1, 1)
		or not sibling.is_effectively_input_enabled() or commands.size() != 1
		or commands[0].get("id") != "SAME_WINDOW_SIBLING"):
		_fail("Only the outgoing subtree loses effective input and queued commands, not its script Enable property")
		return
	var unrelated_call := _vm.call_address_sync(0, [], 8)
	if not unrelated_call.get("ok", false) or unrelated_call.get("result") != 42 or not _vm.refresh_cooperative_sleep():
		_fail("Nested synchronous work must not block on or consume the asynchronous detach")
		return
	if not _vm.step() or _vm.ip != 0 or _vm.executed_instructions != 2:
		_fail("The blocked continuation must not consume a bytecode instruction")
		return
	_host.advance_sprite_animations(0.10)
	if not _vm.refresh_cooperative_sleep() or outgoing.transparency <= 0 or outgoing.transparency >= 256:
		_fail("An intermediate fade step must retain the original sprite")
		return
	outgoing.enable(false) # a script/sync edit after deferral belongs to the sprite
	_host.advance_sprite_animations(0.25)
	if (_vm.refresh_cooperative_sleep() or outgoing.root_window != null or outgoing.is_enabled_native()
		or outgoing.is_activating or _host.active_sprites.has(outgoing.get_instance_id())):
		_fail("Complete the original fade, detach exactly once and preserve independent script changes")
		return
	if not _vm.step() or _vm.eval_stack != [42]:
		_fail("Resume the same continuation after completing the detach")
		return

	_reset_entry()
	var remounted := _page()
	_vm._dispatch_window_method(_window, "DetachSprite", [remounted])
	# Same-object, same-window ABA must not look like the old attachment.
	_window.detach_sprite(remounted)
	_window.add_sprite(2, remounted)
	if _vm.refresh_cooperative_sleep() or remounted.root_window != _window or not remounted.is_activating or not remounted.is_effectively_input_enabled():
		_fail("Detach/reattach in the same window must cancel the stale request and preserve the new attachment")
		return

	_reset_entry()
	var reanimated := _page()
	_vm._dispatch_window_method(_window, "DetachSprite", [reanimated])
	reanimated.set_blending_envelope(0)
	reanimated.begin_activation(300)
	if _vm.refresh_cooperative_sleep() or reanimated.root_window != _window or not reanimated.is_activating or not reanimated.is_effectively_input_enabled():
		_fail("A replacement activation must not be flushed by an old window-exit request")
		return

	_reset_entry()
	var entry_replacement := _page()
	_vm._dispatch_window_method(_window, "DetachSprite", [entry_replacement])
	if (_vm.start_entry("Missing") or not _vm.refresh_cooperative_sleep()
		or not _vm.start_entry("Replace") or _vm.refresh_cooperative_sleep() or entry_replacement.root_window != null):
		_fail("Only a successfully replaced VM continuation may clean up its owned transition")
		return

	_reset_entry()
	var stuck := _page()
	_vm._dispatch_window_method(_window, "DetachSprite", [stuck])
	if not _vm.refresh_cooperative_sleep():
		_fail("A pending, clock-owned activation should wait before its watchdog expires")
		return
	_vm._pending_window_detach.deadline_usec = Time.get_ticks_usec() - 1
	if _vm.refresh_cooperative_sleep() or stuck.root_window != null or _host.active_sprites.has(stuck.get_instance_id()):
		_fail("A missing animation tick must not leave an indefinitely blocked VM or retained projection")
		return

	_reset_entry()
	var inactive_registry := _page()
	_vm._dispatch_window_method(_window, "DetachSprite", [inactive_registry])
	_host.active_sprites.erase(inactive_registry.get_instance_id())
	if _vm.refresh_cooperative_sleep() or inactive_registry.root_window != null:
		_fail("Losing the active clock registry entry must let the continuation finish")
		return

	_reset_entry()
	var same_method_wrong_page := _page("NOT_REGISTERED")
	var too_long := _page(TEST_PAGE, 1001)
	var looping := _page(TEST_PAGE, 300, 1)
	for unchanged: Host.HostSprite in [same_method_wrong_page, too_long, looping]:
		_vm.call_stack.back().authored_form_ref = weakref(unchanged) if unchanged != same_method_wrong_page else null
		_vm._dispatch_window_method(_window, "DetachSprite", [unchanged])
		if _vm.refresh_cooperative_sleep() or unchanged.root_window != null:
			_fail("Unknown pages and non-bounded one-shot fades still detach immediately")
			return

	_reset_entry()
	_vm.call_stack.back().name = "UnregisteredDialog::run"
	var unregistered := _page()
	_vm.call_stack.back().authored_form_ref = null
	_vm._dispatch_window_method(_window, "DetachSprite", [unregistered])
	if _vm.refresh_cooperative_sleep() or unregistered.root_window != null:
		_fail("A same-ID form without ownership evidence does not gain an asynchronous detach")
		return

	_reset_entry()
	var synchronous := _page()
	_vm.is_synchronous_call = true
	_vm._dispatch_window_method(_window, "DetachSprite", [synchronous])
	_vm.is_synchronous_call = false
	if _vm.refresh_cooperative_sleep() or synchronous.root_window != null:
		_fail("Synchronous detaches are never silently converted to async waits")
		return

	_reset_entry()
	var shutdown_page := _page()
	_vm._dispatch_window_method(_window, "DetachSprite", [shutdown_page])
	_vm.shutdown_runtime()
	if _vm._pending_window_detach != null or shutdown_page.root_window != null:
		_fail("Shutdown must release the owned detach and its attachment")
		return
	_host.shutdown_runtime()
	print("PASS Deferred window detach matches continuation, attachment and activation; input isolation, sync and watchdog")
	quit(0)


func _reset_entry() -> void:
	_vm.start_entry("Replace")
	_vm.call_stack.append(Vm.StackFrame.new("Entry"))
	_vm.call_stack.append(Vm.StackFrame.new(TEST_FRAME))


func _page(page_id: String = TEST_PAGE, duration: int = 300, action: int = 0) -> Host.HostSprite:
	var sprite := Host.HostSprite.new(0, _host)
	sprite.fields["form_page_id"] = page_id
	sprite.is_visible = true
	sprite.size = Vector2i(20, 20)
	_window.add_sprite(0, sprite)
	if page_id == TEST_PAGE and _vm.call_stack.back().authored_form_ref == null:
		_vm.call_stack.back().authored_form_ref = weakref(sprite)
	sprite.set_blending_envelope(256)
	sprite.begin_activation(duration, action)
	return sprite


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	_vm.shutdown_runtime()
	_host.shutdown_runtime()
	quit(1)
