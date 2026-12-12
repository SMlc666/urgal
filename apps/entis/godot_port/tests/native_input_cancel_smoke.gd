extends "res://tests/smoke_test_base.gd"

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Host.new()
	var foreground := Host.HostWindow.new(host)
	var background := Host.HostWindow.new(host)
	var filter := Host.HostInputFilter.new(host)
	filter.input_assignments = {
		"button:41": [{"device": "keyboard", "key": KEY_ESCAPE}],
		"button:5": [{"device": "keyboard", "key": KEY_Q}],
	}
	filter.open_filter(0, foreground)
	_send_key(KEY_Q, true)
	expect(filter.is_joy_button_pushing(5) != 0, "InputFilter 5 must sample the original XML button:5")
	expect(filter.get_joy_button_pushed(5) == 1, "The original Q shortcut must continue to work")
	expect(filter.get_joy_button_pushed(5) == 0, "Holding Q must not repeat")
	_send_key(KEY_Q, false)
	expect(filter.get_joy_button_pushed(5) == 0, "Releasing Q is not another press")
	var vm := VM.new(host)
	vm.data_vars = [{}, {}, {}, {}, {"value": foreground}]
	var root_frame := VM.StackFrame.new("Root")
	var config := VM.StackFrame.new("AnArbitraryFormMethod")
	var config_page := Host.HostSprite.new(3, host)
	config_page.fields["form_page_id"] = "ARBITRARY_AUTHORED_PAGE"
	foreground.add_sprite(2, config_page)
	config.authored_form_ref = weakref(config_page)
	var impostor := VM.StackFrame.new("ConfigWindow::run")
	vm.call_stack = [root_frame, impostor]
	expect(vm.front_native_modal_frame() == null, "A familiar function name without a form cannot claim input")
	vm.call_stack = [root_frame, config]
	expect(vm.front_native_modal_frame() == config, "An attached authored form is owned without a game-specific name")
	# Modal Down uses the same index as the Story scheduler's legacy
	# synthetic advance query, but must never park or consume that tick.
	host.advance_ticks = 1
	host.is_waiting_input = false
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [1]) == 0 and host.advance_ticks == 1 and not host.is_waiting_input, "Modal Down must not consume a Story tick or park the scheduler")
	host.advance_ticks = 0
	var owner := foreground.get_instance_id()
	var tap := InputEventKey.new()
	tap.pressed = true
	tap.keycode = KEY_ESCAPE
	var cancel := filter.authored_button_index_for_press(tap)
	expect(cancel == 41, "Esc must use the actual authored index, not a canned value")
	filter.input_assignments["button:23"] = [{"device": "keyboard", "key": KEY_ESCAPE}]
	expect(filter.authored_button_index_for_press(tap) == -1, "An ambiguous physical edge must not guess a modal binding")
	filter.input_assignments.erase("button:23")
	host.queue_scoped_input_press(owner, config, cancel, filter)
	var unrelated_filter := Host.HostInputFilter.new(host)
	expect(vm._dispatch_input_filter_method(unrelated_filter, "GetJoyButtonPushed", [cancel]) == 0, "A different filter on the owner frame cannot drain the press")
	expect(vm._dispatch_window_method(background, "GetJoyButtonPushed", [2]) == 0, "A background window must not take the modal cancel")
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [5]) == 0, "Wrong original filter index cannot drain cancel")
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [cancel]) == 1, "A quick Esc tap must reach the owning original filter")
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [cancel]) == 0, "Captured cancel must be consumed once")
	host.queue_scoped_input_press(owner, config, cancel)
	host.begin_command_scope("new-scene")
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [cancel]) == 0, "Cancel must not cross a command scope")

	var popup := VM.StackFrame.new("AnotherArbitraryFormMethod")
	var popup_page := Host.HostSprite.new(5, host)
	# Equal names are not equal surfaces.
	popup_page.fields["form_page_id"] = config_page.fields["form_page_id"]
	foreground.add_sprite(3, popup_page)
	popup.authored_form_ref = weakref(popup_page)
	vm.call_stack = [root_frame, config, popup]
	expect(vm.native_modal_frames() == [config, popup], "Exact surfaces are stacked independently")
	host.queue_scoped_input_press(owner, popup, cancel)
	expect(vm._dispatch_window_method(foreground, "GetJoyButtonPushed", [2]) == 0, "The parent's cancel poll must not consume the popup press")
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [cancel]) == 1, "The owning popup frame receives its press")
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [cancel]) == 0, "A consumed popup press must not repeat")
	host.queue_scoped_input_press(owner, popup, cancel)
	vm.call_stack.pop_back()
	popup = null
	expect(vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [cancel]) == 0, "The returned popup cannot cancel its parent")

	vm.call_stack = [root_frame, config]

	var story_button := Host.HostSprite.new(1, host)
	var config_button := Host.HostSprite.new(2, host)
	foreground.add_sprite(1, story_button)
	config_page.add_sprite(3, config_button)
	expect(host.push_command("STALE_STORY", "", 0, 0, null, foreground, host.current_command_scope(), "", story_button), "Fixture must enqueue a stale background event")
	expect(host.push_command("FRONT_CONFIG", "", 0, 0, null, foreground, host.current_command_scope(), "", config_button), "Fixture must enqueue the foreground event")
	var receiver := VM.CsxInstance.new("WndSpriteCmd")
	expect(vm._dispatch_window_method(foreground, "GetCommand", [receiver]) == 1, "The foreground command must still be delivered")
	expect(receiver.get_field("strID") == "FRONT_CONFIG" and host.pending_command_count() == 0, "A background command accepted before modal entry must be discarded, not replayed")
	foreground.detach_all_sprites()
	vm.shutdown_runtime()
	host.shutdown_runtime()

	filter.close_filter()
	finish_success("PASS original InputFilter index and scoped native cancel short tap")

func _send_key(key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()
