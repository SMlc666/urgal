extends SceneTree
## Normal Title -> Story -> Config, real scoped Escape input and actual
## authored reload/close continuation before the next filter query.
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const OWNED := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const ENTIS_COMPARE := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


static func _write_replacements(system: String) -> bool:
	for mode: String in ["config", "continue"]:
		var xml := '<filter><key_assign><input device="keyboard" key="code:1BH"/><output device="joystick" key="button:%d"/></key_assign></filter>' % (PROGRAM.STAGED_CANCEL_INDEX[mode] - 4)
		if not PROGRAM._write_fixture_bytes(system.path_join(mode + "_replacement.xml"), xml.to_utf8_buffer()):
			return false
	return true


func _wait_title(player: Variant) -> bool:
	var deadline := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not ENTIS_COMPARE.observe_title_actions(player).is_empty():
			return true
	return false


static func _escape(view: Viewport) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = pressed
		view.push_input(event, true)


func _advance(player: Variant, vm: VM) -> void:
	var now := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1
	for i in range(4):
		player.run_runtime_frame(0.0, now + i * 16667)
	await process_frame


func _exercise(mode: String, pending: bool) -> void:
	var label := "%s/%s" % [mode, "pending" if pending else "none"]
	var temp := DirAccess.create_temp("urgal-entis-scoped-filter")
	var variant := "story-config-filter-reload-" + mode
	if temp == null or not PROGRAM._write_staged_input_bundle(temp.get_current_dir(), variant, false, true) or not _write_replacements(temp.get_current_dir().path_join("game/system")):
		_check(false, "Scoped modal lifetime requires generated durable files: " + label)
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	root.size = Vector2i(1280, 800)
	root.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Normal generated Title must launch: " + label)
		launcher.free()
		return
	var player: Variant = launcher.active_player
	var session := OWNED.new(launcher, false, true, false, true)
	var entered := await _wait_title(player)
	if entered:
		for action: String in ["new_game", "story_config"]:
			var offer := session.observe()
			if not offer.get("candidates", PackedStringArray()).has(action):
				entered = false
				break
			var receipt := await session.submit(offer.ticket, action)
			if receipt.get("kind") != "action" or receipt.get("accepted") != action:
				entered = false
				break
	_check(entered, "Ordinary generated Title and Story Config must accept actual actions: " + label)
	if entered:
		player.set_process(false)
		var vm := player.vm as VM
		var host := player.host as HOST
		var modal := vm.front_native_modal_frame(false)
		var filter := vm.data_by_name.get("config_filter") as HOST.HostInputFilter
		var other := vm.data_by_name.get("continue_filter") as HOST.HostInputFilter
		var current: bool = (modal != null and filter != null and modal.authored_input_filter_ref != null and modal.authored_input_filter_ref.get_ref() == filter and modal.authored_input_filter_query == PROGRAM.STAGED_CANCEL_INDEX["config"] and vm.cooperative_sleep_deadline_usec > 0)
		_check(current, "Generated current Config must have exact authored filter poll and sleep: " + label)
		if current:
			if pending:
				_escape(player.get_viewport())
			_check(host.has_pending_scoped_input_press() == pending, "Real Escape arm belongs to the current exact filter: " + label)
			await _advance(player, vm)
			var still_modal := vm.front_native_modal_frame(false) == modal
			print("Generated scoped filter %s: same_modal=%s pending=%s" % [label, still_modal, host.has_pending_scoped_input_press()])
			if mode == "other" and pending:
				_check(not still_modal and not host.has_pending_scoped_input_press() and other.filter_file == "continue_replacement.xml", "Unrelated filter mutation must keep and consume current modal's valid Escape: " + label)
			else:
				_check(still_modal and not host.has_pending_scoped_input_press(), "Retired mapping request cannot close the current modal: " + label)
				if still_modal:
					_escape(player.get_viewport())
					_check(host.has_pending_scoped_input_press(), "Fresh ordinary Escape must arm the current mapping: " + label)
					await _advance(player, vm)
					_check(vm.front_native_modal_frame(false) != modal and not host.has_pending_scoped_input_press() and player._native_stack_contains("ScenarioLoop"), "Fresh current-mapping Escape must return to actual Story: " + label)
	session.detach_story()
	launcher.stop_game()
	launcher.free()


func _run() -> void:
	for mode: String in ["replace", "delete", "close", "other"]:
		await _exercise(mode, true)
	await _exercise("replace", false)
	if failures == 0:
		print("PASS entis_scoped_filter_lifecycle: actual Story Config, old mapping retirement, unrelated lease and fresh cancel")
	quit(1 if failures else 0)
