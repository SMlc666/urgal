extends "res://tests/smoke_test_base.gd"

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const Modal = preload("res://scripts/native_ui_modal.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Host.new()
	var window := Host.HostWindow.new(host)
	var vm := VM.new(host)
	vm.data_vars = [{}, {}, {}, {}, {"value": window}]
	var entry := VM.StackFrame.new("Entry")
	var receiver := VM.CsxInstance.new("Composite")
	var construction := VM.StackFrame.new("Build", -1, receiver)
	var first := Host.HostSprite.new(1, host)
	var second := Host.HostSprite.new(2, host)
	receiver.set_field("primary", first)
	receiver.set_field("auxiliaries", [second])
	vm.call_stack = [entry, construction]
	vm._record_authored_frame_form(first)
	vm._record_authored_frame_form(second)
	window.add_sprite(0, first)
	window.add_sprite(1, second)
	var command_loop := VM.StackFrame.new("Poll", -1, receiver)
	vm.call_stack = [entry, command_loop]
	expect(vm.front_native_modal_frame() == command_loop, "One receiver owns the compound live scope")
	expect(vm.native_modal_surfaces(command_loop) == [first, second], "Both scalar and array field panels in the original receiver are retained")
	var outer_button := Host.HostSprite.new(3, host)
	second.add_sprite(0, outer_button)
	expect(Modal.group_accepts_input(vm.native_modal_surfaces(command_loop), outer_button), "The sibling pane accepts input, not just the first pane")

	var popup_frame := VM.StackFrame.new("Popup", -1, receiver)
	var popup := Host.HostSprite.new(4, host)
	vm.call_stack.append(popup_frame)
	vm._record_authored_frame_form(popup)
	window.add_sprite(3, popup)
	expect(vm.front_native_modal_frame() == popup_frame and vm.native_modal_surfaces(popup_frame) == [popup], "A frame-local popup over the same receiver must still isolate background input")
	expect(not Modal.group_accepts_input(vm.native_modal_surfaces(popup_frame), outer_button), "A popup cannot admit a lower sibling")
	window.detach_sprite(popup)
	expect(vm.front_native_modal_frame() == command_loop, "Detached popup cannot own the replacement surface")
	vm.shutdown_runtime()
	host.shutdown_runtime()
	finish_success("PASS authored composite form scope and independently owned nested popup")
