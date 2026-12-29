extends SceneTree
## File-backed authored InputFilter owner/reload lifetimes. The script, not
## the test driver, changes filters and performs ordinary Story waits.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


static func _string(value: String) -> PackedByteArray:
	return PackedByteArray([2, 0, 6]) + D._name(value)


static func _open_filter(object: String) -> PackedByteArray:
	return D._exec(object, "OpenFilter", D._int(0) + D._data("window"), 2)


static func _sleep() -> PackedByteArray:
	return D._int(60_000) + D._call("Sleep", 1) + PackedByteArray([1])


static func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(bytes)
	f.close()
	return ok


static func _write_filter_lifecycle(game: String, mode: String) -> bool:
	if not D.write(game):
		return false
	for pair: Array in [["first.xml", "81"], ["second.xml", "87"], ["replacement.xml", "88"]]:
		var xml := '<filter><key_assign><input device="keyboard" key="code:%s"/><output device="joystick" key="down"/></key_assign></filter>' % pair[1]
		if not _write_bytes(game.path_join("system/" + pair[0]), xml.to_utf8_buffer()):
			return false
	var objects := {"text": "MessageSprite", "filter": "InputFilter", "second": "InputFilter", "unused": "Sprite", "window": "Window"}
	var code := D._enter("main") + D._int(73) + D._int(60_000) + D._call("Sleep", 1)
	code += D._call("ScenarioLoop", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "ScenarioLoop": code.size()}
	code += D._enter("ScenarioLoop") + D._exec("text", "CreateMessage", D._int(320) + D._int(100), 2)
	code += D._exec("text", "SetVisible", D._int(1), 1) + D._exec("window", "AddSprite", D._int(1) + D._data("text"), 2)
	code += D._exec("filter", "LoadInputFilter", _string("first.xml"), 1)
	code += D._exec("second", "LoadInputFilter", _string("second.xml"), 1)
	if mode == "switch-direct":
		# Actual direct polled receiver, without OpenFilter.
		code += D._exec("filter", "GetJoyButtonPushed", D._int(1), 1)
	else:
		code += _open_filter("filter")
		if mode.begins_with("open-direct"):
			# Make A both the explicitly opened and last observed direct filter.
			code += D._exec("filter", "GetJoyButtonPushed", D._int(1), 1)
	code += D._exec("text", "SetDefaultMsgSpeed", D._int(64) + D._int(40) + D._int(256), 3)
	code += D._exec("text", "OutputMessage", _string("A      Z"), 1) + _sleep()
	if mode in ["switch-sampled", "reload", "delete", "open-direct-sampled"]:
		# Consume into the authored sample without Flush; ownership change
		# must retire both pending and already sampled edges.
		code += D._exec("filter", "GetJoyButtonPushed", D._int(1), 1)
	if mode.begins_with("switch"):
		code += _open_filter("second") + _sleep()
		if mode == "switch-direct":
			code += D._exec("second", "CloseFilter")
		else:
			code += _open_filter("filter")
	elif mode == "reload":
		code += D._exec("filter", "LoadInputFilter", _string("replacement.xml"), 1)
	elif mode == "delete":
		code += D._exec("filter", "DeleteInputFilter") + D._exec("filter", "LoadInputFilter", _string("replacement.xml"), 1)
	elif mode.begins_with("open-direct"):
		# B is merely queried. A remains the explicitly opened effective owner.
		code += D._exec("second", "GetJoyButtonPushed", D._int(1), 1)
	else:
		code += _open_filter("filter") # same effective owner: positive control
	code += D._call("AdvScreen::hitret", 0) + PackedByteArray([1])
	code += D._exec("text", "OutputMessage", _string("Fresh authored wait"), 1)
	code += D._call("AdvScreen::hitret", 0) + PackedByteArray([1, 9, 1])
	entries["AdvScreen::hitret"] = code.size()
	code += D._enter("AdvScreen::hitret")
	var poll := code.size()
	var receiver := "filter" if mode == "switch-direct" else "window"
	var press := D._data(receiver) + D._int(1) + D._call("GetJoyButtonPushed", 2, true)
	var pending := D._data("text") + D._call("IsMessagePending", 1, true)
	var next := D._when(pending + D._int(0) + PackedByteArray([14, 1]), PackedByteArray([9, 1]))
	code += D._when(press, D._exec(receiver, "FlushJoyButtonPushed") + next + D._exec("text", "FlushMessage"))
	code += PackedByteArray([6]) + D._u32((poll - code.size() - 5) & 0xffffffff)
	var functions := D._u32(1) + D._u32(code.size()) + D._u32(0) + D._u32(entries.size())
	for name: String in entries:
		functions += D._u32(entries[name]) + D._name(name)
	var data := D._u32(objects.size())
	for name: String in objects:
		data += D._name(name) + D._u32(0x80000000) + D._u32(0) + D._name(objects[name])
	var sections := D._section("image", code + D._int(7) + PackedByteArray([9, 0])) + D._section("function", functions) + D._section("data", data)
	var header := D.ARCHIVE_HEADER.hex_decode() + D._u32(0xffffffff) + D._u32(0) + "Cotopha Image file".to_ascii_buffer()
	header.resize(56)
	return _write_bytes(game.path_join("system/yosuga.csx"), header + D._u32(sections.size()) + D._u32(0) + sections)


static func _physical(view: Viewport, key: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = pressed
	view.push_input(event, true)


func _advance(player: Variant, vm: VM, finish_sleep: bool) -> void:
	var now := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec if finish_sleep else 0) + 1
	for i in range(2):
		player.run_runtime_frame(0.0, now)
	await process_frame


func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-filter-lifetime")
	if temp == null or not _write_filter_lifecycle(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Filter lifetime requires generated files: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated filter lifetime must start: " + mode)
		view.free()
		return
	var player: Variant = launcher.active_player
	for i in range(12):
		await process_frame
		if player.vm != null and player.vm.cooperative_yield_requested:
			break
	var vm := player.vm as VM
	player.set_process(false)
	await _advance(player, vm, true)
	var first := vm.data_by_name.get("filter") as HOST.HostInputFilter
	var second := vm.data_by_name.get("second") as HOST.HostInputFilter
	var sprite := vm.data_by_name.get("text") as HOST.HostSprite
	var host := player.host as HOST
	if first == null or second == null or sprite == null or not sprite.message_pending or host.platform_input_filter() != first:
		_check(false, "First authored line and its actual filter must be ready: " + mode)
		launcher.stop_game()
		view.free()
		return
	var revision := sprite.message_paint_revision
	if mode.begins_with("open-direct"):
		_physical(view, KEY_W, true)
		_physical(view, KEY_W, false)
		_check(not second.has_buffered_platform_input(), "Inactive direct probe does not own actual physical W: " + mode)
	_physical(view, KEY_Q, true)
	_check(first.has_pending_platform_edges() and first._is_button_pressed(1), "Actual held Q creates old owner edge: " + mode)
	await _advance(player, vm, true)
	if mode.begins_with("switch"):
		_check(host.platform_input_filter() == second and sprite.message_pending and not first.has_buffered_platform_input(), "Opening actual second filter must retire old held and sampled sources: " + mode)
		_physical(view, KEY_W, true)
		_check(second.has_pending_platform_edges(), "Second actual owner can independently accept input: " + mode)
		await _advance(player, vm, true)
		_check(host.platform_input_filter() == first and not second.has_buffered_platform_input(), "Returning to first must not retain second's input: " + mode)
	if mode == "same-open" or mode.begins_with("open-direct"):
		print("Generated retained owner %s: pending_line=%s effective_A=%s inactive_B=%s" % [
			mode, sprite.message_pending, host.platform_input_filter() == first, second.has_buffered_platform_input()])
		_check(host.platform_input_filter() == first and not sprite.message_pending and sprite.message_paint_revision == revision
			and (not mode.begins_with("open-direct") or not second.has_buffered_platform_input()),
			"Unchanged effective owner must keep and consume its real queued/sample press: " + mode)
		_physical(view, KEY_Q, false)
		_physical(view, KEY_Q, true)
		_physical(view, KEY_Q, false)
		await _advance(player, vm, false)
		_check(sprite.message_paint_revision == revision + 1, "Fresh same-owner press must reach second actual authored wait: " + mode)
	else:
		var stale := first.has_buffered_platform_input()
		print("Generated filter lifecycle %s: pending_line=%s stale=%s" % [mode, sprite.message_pending, stale])
		_check(host.platform_input_filter() == first and sprite.message_pending and sprite.message_paint_revision == revision and not stale,
			"Retired physical/sample input must not fill the new authored wait: " + mode)
		_physical(view, KEY_Q, false)
		_physical(view, KEY_W, false)
		var key := KEY_X if mode in ["reload", "delete"] else KEY_Q
		_physical(view, key, true)
		_physical(view, key, false)
		await _advance(player, vm, false)
		_check(not sprite.message_pending and sprite.message_paint_revision == revision, "Fresh mapped key must fill the actual first line: " + mode)
		_physical(view, key, true)
		_physical(view, key, false)
		await _advance(player, vm, false)
		_check(sprite.message_paint_revision == revision + 1 and host.is_waiting_input, "Fresh second mapped key must reach the actual next wait: " + mode)
	launcher.stop_game()
	view.free()


func _run() -> void:
	for mode: String in ["switch", "switch-sampled", "switch-direct", "reload", "delete", "same-open",
		"open-direct-queued", "open-direct-sampled"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_input_filter_lifecycle: authored owner and mapping changes with real Story waits")
	quit(1 if failures else 0)
