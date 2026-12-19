extends "res://engines/entis_gls/generated/hosted_player.gd"

## Opt-in observation of title-specific CSX continuations. The hosted player
## contract, input routing and actual rendering do not depend on these PCs.
var _runtime_trace: UrgalRuntimeTrace
var _runtime_trace_title := false
var _runtime_trace_config := false
var _runtime_trace_title_return := false
var _runtime_trace_story := false
var _runtime_trace_dialogue := false
var _dialogue_owner: Array[WeakRef] = []
var _dialogue_paint := -1
var _dialogue_reveal := -1
var _dialogue_steps := -1
var _dialogue_settled_at := -1
var _dialogue_retired := false
var _runtime_trace_continue_load := false
const YOSUGA_TITLE_POLL_RETURN := 0x2702f
const YOSUGA_CONFIG_POLL_RETURN := 0x37622
const YOSUGA_NEW_GAME_RETURN := 0x251eb
const YOSUGA_TITLE_LOAD_RETURN := 0x27233
const YOSUGA_LOAD_POLL_RETURN := 0x33cba


func initialize_hosted() -> bool:
	_runtime_trace = UrgalRuntimeTrace.begin("entis_port_v1")
	if _runtime_trace != null:
		tree_exiting.connect(_runtime_trace.finish, CONNECT_ONE_SHOT)
	return super.initialize_hosted()


func _publish_runtime_canvas() -> void:
	super._publish_runtime_canvas()
	if _runtime_trace == null or _presentation_held:
		return
	if not is_title_mode:
		_note_runtime_trace_story()
		_note_runtime_trace_dialogue()
		return
	if _runtime_trace_title:
		_note_runtime_trace_continue_load()
		if _runtime_trace_config:
			_note_runtime_trace_title_return()
		else:
			_note_runtime_trace_config()
		return
	# Startup logos and top-level main also use title mode. The authored
	# Title/GetCommand continuation must own an input-ready host window.
	if not _native_stack_contains("Title") or not _native_stack_contains("GetCommand"):
		return
	var window := vm.native_ui_host_window()
	if window == null or not _native_window_ready_for_input(window):
		return
	_runtime_trace_title = true
	_runtime_trace.record("scene.ready", {"scene": "title"})


func _note_runtime_trace_story() -> void:
	if not _runtime_trace.accepts("scene.entered") or not _runtime_trace_title or _runtime_trace_story \
			or not is_running or vm == null or vm.is_halted:
		return
	for frame: Variant in vm.call_stack:
		if frame.name == "ScenarioLoop" and frame.return_ip == YOSUGA_NEW_GAME_RETURN \
				and frame.get_local("func") == "00_Z000":
			_runtime_trace_story = true
			_runtime_trace.record("scene.entered", {"scene": "00_Z000"})
			return


# Optional receipt for the first normal manual-advance wait. Keep it distinct
# from scene entry and the same CSX poll reached while the reveal is pending.
func _first_dialogue_owner() -> Array:
	if vm.ip != 0x14c54 or vm.call_stack.size() < 4:
		return []
	var scenario: Variant = vm.call_stack[-4]
	var script_frame: Variant = vm.call_stack[-3]
	var hit: Variant = vm.call_stack[-2]
	var advance: Variant = vm.call_stack[-1]
	if scenario.name != "ScenarioLoop" or scenario.return_ip != YOSUGA_NEW_GAME_RETURN \
			or scenario.get_local("func") != "00_Z000" \
			or script_frame.name != "sc00_Z000" or script_frame.return_ip != 0x91ff \
			or hit.name != "Hitret" or hit.return_ip != 0xbb55aa \
			or advance.name != "AdvScreen::hitret" or advance.return_ip != 0x28345:
		return []
	var screen: Variant = advance.this_obj
	if not screen is CsxVMReader.CsxInstance or screen.type_name != "AdvScreen":
		return []
	var message: Variant = screen.get_field("msgFrame")
	if not message is CsxVMReader.CsxInstance or message.type_name != "MessageFrame":
		return []
	var sprite := message.get_field("msprMess") as CsxHostClass.HostSprite
	if sprite == null or sprite.host != host or not sprite.is_message_sprite:
		return []
	return [scenario, script_frame, hit, advance, screen, message, sprite]


func _note_runtime_trace_dialogue() -> void:
	if not _runtime_trace.accepts_explicit("dialogue.ready") or not _runtime_trace_story \
			or _runtime_trace_dialogue or _dialogue_retired or not is_running \
			or vm == null or vm.is_halted or host == null or _presentation_held:
		return
	var owner := _first_dialogue_owner()
	var no_input := not host.has_pending_platform_input() and host.pending_command_count() == 0 \
		and not host.advance_requested and not host.skip_input_pending
	if owner.is_empty() or not no_input:
		_dialogue_retired = not _dialogue_owner.is_empty()
		return
	var message: Variant = owner[5]
	var sprite: CsxHostClass.HostSprite = owner[6]
	var shown: Variant = message.get_field("isShowBlinkHit")
	var pending: bool = sprite.message_pending
	var reveal_revision := host.message_reveal_revision
	if _dialogue_owner.is_empty():
		if shown == -1:
			_dialogue_retired = true # Do not arm on a preexisting prompt.
		elif shown == 0 and pending and host.active_messages.has(sprite.get_instance_id()):
			for value: Variant in owner:
				_dialogue_owner.append(weakref(value))
			_dialogue_paint = sprite.message_paint_revision
			_dialogue_reveal = reveal_revision
		return
	for index in owner.size():
		if _dialogue_owner[index].get_ref() != owner[index]:
			_dialogue_retired = true
			return
	if sprite.message_paint_revision != _dialogue_paint or reveal_revision < _dialogue_reveal \
			or reveal_revision > _dialogue_reveal + 1 or (shown == -1 and pending):
		_dialogue_retired = true
		return
	if shown != -1 or pending or reveal_revision != _dialogue_reveal + 1 \
			or host.active_messages.has(sprite.get_instance_id()) or not host.is_waiting_input \
			or vm.story_input_poll_needs_settle() or vm.cooperative_yield_requested \
			or vm.cooperative_sleep_deadline_usec != 0:
		_dialogue_settled_at = -1
		return
	# Wait through another ordinary frame at the same committed input wait.
	# Neither a single draw nor a timer can establish a parked VM.
	var frame := Engine.get_process_frames()
	if _dialogue_settled_at < 0 or _dialogue_steps != vm.executed_instructions:
		_dialogue_settled_at = frame
		_dialogue_steps = vm.executed_instructions
	elif frame > _dialogue_settled_at:
		_runtime_trace_dialogue = true
		_runtime_trace.record("dialogue.ready", {"scene": "00_Z000", "wait": "first_user_advance"})


func _is_continue_load_poll(stack: Array) -> bool:
	if stack.size() < 3:
		return false
	var poll: Variant = stack[-1]
	var modal: Variant = stack[-2]
	var caller: Variant = stack[-3]
	return poll.name == "GetCommand" and poll.return_ip == YOSUGA_LOAD_POLL_RETURN \
		and modal.name == "LoadSaveWindow::run" and modal.return_ip == YOSUGA_TITLE_LOAD_RETURN \
		and caller.name == "Title" and modal.this_obj is CsxVMReader.CsxInstance \
		and modal.this_obj.type_name == "LoadSaveWindow" and modal.this_obj.get_field("fLoad") == -1


func _note_runtime_trace_continue_load() -> void:
	if _runtime_trace_continue_load or not _is_continue_load_poll(vm.call_stack):
		return
	var window := vm.native_ui_host_window()
	if window == null or not _native_window_ready_for_input(window) \
			or vm.front_native_modal_frame() != vm.call_stack[-2]:
		return
	_runtime_trace_continue_load = true
	_runtime_trace.record("scene.ready", {"scene": "load"})


func _note_runtime_trace_config() -> void:
	if _runtime_trace_config or vm.call_stack.size() < 2:
		return
	var poll = vm.call_stack.back()
	var caller = vm.call_stack[-2]
	if poll.name != "GetCommand" or poll.return_ip != YOSUGA_CONFIG_POLL_RETURN \
			or caller.name != "ConfigWindow::run":
		return
	var window := vm.native_ui_host_window()
	if window == null or not _native_window_ready_for_input(window):
		return
	_runtime_trace_config = true
	_runtime_trace.record("scene.ready", {"scene": "config"})


func _note_runtime_trace_title_return() -> void:
	if _runtime_trace_title_return or vm.call_stack.size() < 2:
		return
	var poll = vm.call_stack.back()
	var caller = vm.call_stack[-2]
	if poll.name != "GetCommand" or poll.return_ip != YOSUGA_TITLE_POLL_RETURN \
			or caller.name != "Title" or _native_stack_contains("ConfigWindow::run"):
		return
	var window := vm.native_ui_host_window()
	if window == null or not _native_window_ready_for_input(window):
		return
	_runtime_trace_title_return = true
	_runtime_trace.record("scene.reentered", {"scene": "title"})
