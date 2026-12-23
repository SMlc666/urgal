extends SceneTree
## Asset-free, file-backed CSX; button activation goes through Godot GUI
## input, typed command copy-back, script hit test and a painted successor.
const F := preload("res://tests/test_entis_hosted_player.gd")
const W := preload("res://tools/runtime_compare/drivers/entis_choice_ordinal_witness.gd")
const OwnedInput := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const Wire := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const CHANNEL := "ENTIS_GENERATED_CHOICE_V1 "
const CODES := {"A": "choose_0", "B": "choose_1"}
const STORY_CODES := {"N": "new_game", "A": "advance", "0": "select_0", "1": "select_1"}
const STORY_VARIANTS := ["normal", "disabled", "foreign_item", "residue", "wrong_result", "wrong_paint"]
const OUTER := "UnlistedDoor"
const STAIRS := "UnknownStairs"
const ACTIONS := ["choose_0", "choose_1"]
const SITE := "fixture_roundtrip_gate"
const GATE := "RoundTripChoice"
const LEAF := "RoundTripBranch"
const Player := preload("res://engines/entis_gls/generated/hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const PAINT := [0x29bc91, 0x834cda]
const LABELS := ["Again", "R\u00e9essayer"]
const DATA := {"a": "Sprite", "b": "Sprite", "paint": "Sprite", "screen": "AdvScreen",
	"window": "Window", "receipt": "WndSpriteCmd", "skin": "ResourceManager",
	"xy": "Point", "foreign": "AdvScreen", "extra": "Sprite"}
var _failures := 0
var _viewport: SubViewport
var _channel_player: Player
var _channel_witness: W
var _channel_count := 0
var _channel_result := {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-entis-choice-v1":
		call_deferred("_run_channel", args.slice(1))
	elif not args.is_empty() and args[0] == "--stage-entis-local-choices":
		call_deferred("_stage_local", args.slice(1))
	else:
		call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL ", message)


static func _local(name: String) -> PackedByteArray:
	return PackedByteArray([2, 1, 6]) + F._name(name)


static func _member(base: PackedByteArray, name: String) -> PackedByteArray:
	return base + PackedByteArray([10, 6]) + F._name(name)


static func _arg_int(value: int) -> PackedByteArray:
	return F._csx_int(value)


static func _call(owner: PackedByteArray, name: String, args: Array) -> PackedByteArray:
	for a: PackedByteArray in args:
		owner += a
	return owner + F._csx_call(name, args.size() + 1, true)


static func _exec(owner: PackedByteArray, name: String, args: Array) -> PackedByteArray:
	return _call(owner, name, args) + PackedByteArray([1])


static func _enter(name: String, args: Dictionary) -> PackedByteArray:
	var code := PackedByteArray([4]) + F._name(name) + F._u32(args.size())
	for arg: String in args:
		var type: int = args[arg]
		code += PackedByteArray([type])
		if type == 0:
			code += F._name("AdvScreen" if arg == "this" else "Sprite")
		code += F._name(arg)
	return code


static func _when(condition: PackedByteArray, body: PackedByteArray) -> PackedByteArray:
	return condition + PackedByteArray([7, 0]) + F._u32(body.size()) + body


static func _eq(left: PackedByteArray, right: PackedByteArray) -> PackedByteArray:
	return left + right + PackedByteArray([14, 1])


static func _item(owner: String, ordinal: int) -> PackedByteArray:
	return _member(F._csx_data(owner), "selectItem") + PackedByteArray([10, 4]) + F._u32(ordinal)


static func _positions(layout: int) -> Array:
	return [Vector2i(260, 24), Vector2i(21, 110)] if layout == 0 else [Vector2i(14, 150), Vector2i(265, 30)]


static func _intro_dialogue() -> PackedByteArray:
	var sprite := F._csx_data("story_sprite")
	var filter := F._csx_data("story_filter")
	var code := F._csx_clear_roots() + _exec(sprite, "CreateMessage", [_arg_int(320), _arg_int(100)])
	code += _exec(sprite, "SetVisible", [_arg_int(1)])
	code += _exec(sprite, "SetDefaultMsgSpeed", [_arg_int(4), _arg_int(15), _arg_int(256)])
	code += F._story_field("screen", "msgFrame", F._csx_data("story_message"))
	code += F._story_field("story_message", "msprMess", sprite) + F._csx_attach_root("story_sprite")
	code += _exec(filter, "LoadInputFilter", [F._csx_string("story.xml")])
	code += _exec(filter, "OpenFilter", [_arg_int(0), F._csx_data("window")])
	code += _exec(sprite, "OutputMessage", [F._csx_string("Before a choice")])
	return code + F._csx_poll("receipt") + PackedByteArray([1]) + F._csx_call("Hitret", 0) + PackedByteArray([1]) + F._csx_clear_roots()


static func _intro_wait(entries: Dictionary, start: int) -> PackedByteArray:
	entries["Hitret"] = start
	var code := F._csx_enter("Hitret") + _exec(F._csx_data("screen"), "hitret", []) + PackedByteArray([9, 1])
	entries["AdvScreen::hitret"] = start + code.size()
	code += _enter("AdvScreen::hitret", {"this": 0})
	var loop := code.size()
	var window := F._csx_data("window")
	var press := _call(window, "GetJoyButtonPushed", [_arg_int(1)])
	code += _when(press, _exec(window, "FlushJoyButtonPushed", []) + PackedByteArray([9, 1]))
	var pending := _call(F._csx_data("story_sprite"), "IsMessagePending", [])
	code += _when(_eq(pending, _arg_int(0)), F._story_field("story_message", "isShowBlinkHit", _arg_int(-1)))
	return code + PackedByteArray([6]) + F._u32((loop - code.size() - 5) & 0xffffffff)


static func _write_fixture(path: String, layout: int, variant: String, local := false, intro := false) -> void:
	var screen := F._csx_data("screen")
	var foreign := F._csx_data("foreign")
	var array_value := PackedByteArray([2, 0, 2])
	var entries := {"main": 0}
	var gate := OUTER if local else GATE
	var story := local and (variant == "normal" or intro)
	var code := F._csx_enter("main")
	if local:
		code += _exec(F._csx_data("skin"), "LoadResource", [F._csx_string("demo_forms.noa")])
		code += F._csx_call("Title", 0) + PackedByteArray([1])
	code += F._csx_call("ScenarioLoop", 0) + PackedByteArray([9, 1])
	entries["ScenarioLoop"] = code.size()
	code += F._csx_enter("ScenarioLoop") + _exec(F._csx_data("skin"), "LoadResource", [F._csx_string("demo_forms.noa")])
	if story:
		code += _intro_dialogue()
	code += F._story_field("screen", "selectItem", array_value)
	code += F._story_field("screen", "selectResult", _arg_int(0))
	for _ordinal in range(2):
		code += F._csx_string(LABELS[layout]) + F._csx_call("AddSelect", 1) + PackedByteArray([1])
	if variant == "foreign_item":
		code += F._story_field("foreign", "selectItem", array_value)
		for _ordinal in range(2):
			code += _exec(_member(foreign, "selectItem"), "Push", [F._csx_string(LABELS[layout])])
	var first := code.size()
	if local:
		code += F._story_field("screen", "enableSecond", _arg_int(0 if variant == "disabled" else 1))
	code += F._csx_call(gate, 0) + PackedByteArray([1])
	var select_result := _member(screen, "selectResult")
	if local:
		var second := F._story_field("screen", "enableSecond", _arg_int(0))
		second += F._csx_call(STAIRS, 0) + PackedByteArray([1, 6])
		var resume_ip := code.size() + _eq(select_result, _arg_int(22)).size() + 6 + second.size() + 4
		second += F._u32((first - resume_ip) & 0xffffffff)
		code += _when(_eq(select_result, _arg_int(22)), second)
	var paint := F._csx_data("paint")
	code += _exec(paint, "CreateSprite", [_arg_int(0x04000001), _arg_int(56), _arg_int(28)])
	code += _exec(paint, "SetVisible", [_arg_int(1)])
	var nil := PackedByteArray([2, 0, 1])
	var paint_variant := 1 if variant == "wrong_paint" else 0
	code += _exec(paint, "FillRect", [nil, _arg_int(PAINT[paint_variant])])
	code += _when(_eq(select_result, _arg_int(2)), _exec(paint, "FillRect", [nil, _arg_int(PAINT[1 - paint_variant])]))
	code += F._csx_attach_root("paint") + F._csx_redraw_window() + F._csx_call(LEAF, 0) + PackedByteArray([1, 9, 1])
	entries[gate] = code.size()
	code += F._csx_enter(gate) + _exec(screen, "startSelect", []) + PackedByteArray([9, 1])
	if local:
		entries[STAIRS] = code.size()
		code += F._csx_enter(STAIRS) + _exec(screen, "startSelect", []) + PackedByteArray([9, 1])
		entries["Title"] = code.size()
		code += F._csx_enter("Title") + F._csx_attach_root("form") + F._csx_create_form()
		code += _exec(F._csx_data("form"), "SetVisible", [_arg_int(1)]) + F._csx_redraw_window()
		var title_poll := code.size()
		code += F._csx_call("GetCommand", 0)
		code += PackedByteArray([7, 0]) + F._u32((title_poll - code.size() - 6) & 0xffffffff)
		var start := F._csx_clear_roots() + PackedByteArray([9, 1])
		code += _when(_eq(_member(F._csx_data("receipt"), "strID"), F._csx_string("ID_START")), start)
		code += PackedByteArray([6]) + F._u32((title_poll - code.size() - 5) & 0xffffffff)
		entries["GetCommand"] = code.size()
		code += F._csx_enter("GetCommand") + F._csx_poll("receipt", 20)
		code += _arg_int(5) + F._csx_call("Sleep", 1) + PackedByteArray([1, 9, 0])
	entries[LEAF] = code.size()
	code += F._csx_enter(LEAF) + F._csx_poll("receipt") + PackedByteArray([1])
	code += _arg_int(60000) + F._csx_call("Sleep", 1) + PackedByteArray([1, 9, 1])
	entries["AddSelect"] = code.size()
	code += _enter("AddSelect", {"caption": 6}) + _exec(_member(screen, "selectItem"), "Push", [_local("caption")])
	code += PackedByteArray([9, 1])
	entries["AdvScreen::startSelect"] = code.size()
	code += _enter("AdvScreen::startSelect", {"this": 0})
	if variant == "foreign_row":
		code += F._csx_create_form("extra", "option") + _exec(F._csx_data("extra"), "SetVisible", [_arg_int(1)])
		code += _exec(F._csx_data("extra"), "MovePosition", [_arg_int(420), _arg_int(30)]) + F._csx_attach_root("extra")
	var positions := _positions(layout)
	# Reorder setup independently from script result order; the second layout
	# also moves both rows and changes both displayed labels.
	var order := [1, 0] if layout == 0 else [0, 1]
	for ordinal: int in order:
		var row := F._csx_data(["a", "b"][ordinal])
		var pos: Vector2i = positions[ordinal]
		var item_owner := "foreign" if variant == "foreign_item" and ordinal == 1 else "screen"
		var enabled := _member(screen, "enableSecond") if local and ordinal == 1 \
			else _arg_int(0 if variant == "disabled" and ordinal == 1 else 1)
		code += _exec(screen, "setupSelectItem", [_item(item_owner, ordinal), row,
			_arg_int(pos.x), _arg_int(pos.y), enabled])
	code += F._csx_redraw_window()
	var poll := code.size()
	code += F._csx_poll("receipt", 150)
	code += PackedByteArray([7, 0]) + F._u32((poll - code.size() - 6) & 0xffffffff)
	var xy := F._csx_data("xy")
	var get_cursor := _exec(F._csx_data("window"), "GetCursorPos", [xy])
	var body := get_cursor
	for ordinal in range(2):
		var hit := F._csx_data(["a", "b"][ordinal]) + _member(xy, "x") + _member(xy, "y") + F._csx_call("IsHitSprite", 3)
		var value := (ordinal + 1) * 11 + int(variant == "wrong_result" and ordinal == 0) \
			if local else (2 - ordinal if variant == "wrong_result" else ordinal + 1)
		var result := _arg_int(value)
		var receiver := "foreign" if variant == "foreign_write" else "screen"
		var choose := F._story_field(receiver, "selectResult", result) + F._csx_clear_roots() + PackedByteArray([9, 1])
		body += _when(hit, choose)
	code += _when(_eq(_member(F._csx_data("receipt"), "strID"), F._csx_string("ID_SELECT")), body)
	code += PackedByteArray([6]) + F._u32((poll - code.size() - 5) & 0xffffffff)
	entries["AdvScreen::setupSelectItem"] = code.size()
	code += _enter("AdvScreen::setupSelectItem", {"this": 0, "item": 1, "row": 0, "x": 4, "y": 4, "enabled": 4})
	var row_var := _local("row")
	if local and variant != "residue":
		code += _exec(row_var, "DetachAllSprite", [])
	code += _exec(F._csx_data("skin"), "CreateFormPage", [row_var, F._csx_string("option")])
	code += _exec(row_var, "SetVisible", [_arg_int(1)])
	code += _exec(row_var, "MovePosition", [_local("x"), _local("y")])
	code += _exec(row_var, "SetSpriteText", [F._csx_string("caption"), _local("item")])
	code += _exec(row_var, "Enable", [_local("enabled")])
	code += _exec(F._csx_data("window"), "AddSprite", [_arg_int(1), row_var]) + PackedByteArray([9, 1])
	if story:
		code += _intro_wait(entries, code.size())
	var functions := F._u32(1) + F._u32(code.size()) + F._u32(0) + F._u32(entries.size())
	for name: String in entries:
		functions += F._u32(entries[name]) + F._name(name)
	code += _arg_int(1) + PackedByteArray([9, 0])
	var objects := DATA.merged({"form": "Sprite"}) if local else DATA
	if story:
		objects.merge({"story_sprite": "MessageSprite", "story_message": "MessageFrame", "story_filter": "InputFilter"})
	var data := F._u32(objects.size())
	for name: String in objects:
		data += F._name(name) + F._u32(0x80000000) + F._u32(0) + F._name(objects[name])
	F._write_program(path, code, functions, data)


static func _forms(local := false) -> PackedByteArray:
	var xml := '<forms><image id="demo_pixel" src="tile.eri"/><style id="demo">'
	xml += '<normal image="demo_pixel"/></style><page id="option" width="148" height="27">'
	xml += '<button id="ID_SELECT" style="demo" x="3" y="4"/>'
	xml += '<static_text id="caption" style="demo" x="14" y="2" width="120" height="24"/></page>'
	if local:
		xml += '<page id="generated_form" width="192" height="96"><button id="ID_START" style="demo" x="80" y="40"/></page>'
	return F._pack_staged_forms(xml + "</forms>")


func _stage_local(args: PackedStringArray) -> void:
	var folder := DirAccess.open(args[0]) if args.size() == 2 and args[0].is_absolute_path() else null
	if folder == null or not folder.get_files().is_empty() or not folder.get_directories().is_empty() \
			or args[1] not in ["normal", "residue", "foreign_item", "foreign_row"]:
		quit(2)
		return
	if not _write_local_bundle(folder.get_current_dir().path_join("game/system"), 1, args[1]):
		quit(2)
		return
	print("ENTIS_LOCAL_CHOICE_FIXTURE=READY")
	quit(0)


static func _write_local_bundle(system: String, layout: int, variant: String, intro := false) -> bool:
	if DirAccess.make_dir_recursive_absolute(system) != OK \
			or not F._write_fixture_bytes(system.path_join("demo_forms.noa"), _forms(true)):
		return false
	if variant == "normal" or intro:
		var mapping := '<filter><key_assign><input device="keyboard" key="code:0DH"/>'
		mapping += '<output device="joystick" key="down"/></key_assign></filter>'
		if not F._write_fixture_bytes(system.path_join("story.xml"), mapping.to_utf8_buffer()):
			return false
	_write_fixture(system.path_join("yosuga.csx"), layout, variant, true, intro)
	return FileAccess.file_exists(system.path_join("yosuga.csx"))


func _wait_for_poll(p: Player) -> bool:
	var deadline := Time.get_ticks_msec() + 1500
	while p.is_running and Time.get_ticks_msec() < deadline:
		var poll := p.vm._pending_modal_command
		if poll != null and not p._presentation_held and p.story_window_compositor_active:
			return true
		await process_frame
	return false


func _push(point: Vector2, control_id := 0) -> bool:
	var hover := InputEventMouseMotion.new()
	hover.position = point
	_viewport.push_input(hover, true)
	var hovered := _viewport.gui_get_hovered_control()
	if control_id != 0 and (hovered == null or hovered.get_instance_id() != control_id):
		return false
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		_viewport.push_input(e, true)
	return true


func _cpu_color(p: Player) -> int:
	var snap := p.vm.native_ui_host_window().readback_bitmap()
	if snap.status != 0 or snap.omitted_features != 0 or snap.image == null:
		return -1
	return snap.image.get_pixel(20, 12).to_rgba32()


func _case(launcher: UrgalLauncher, folder: String, layout: int, variant: String, ordinal: int) -> void:
	var system := folder.path_join("game/system")
	_check(DirAccess.make_dir_recursive_absolute(system) == OK, "fixture system directory")
	_check(F._write_fixture_bytes(system.path_join("demo_forms.noa"), _forms()), "generated forms")
	var path := system.path_join("yosuga.csx")
	_write_fixture(path, layout, variant)
	var original := FileAccess.get_sha256(path)
	var boot := launcher.boot_game_dir(folder.path_join("game"))
	_check(boot.get("ok") == true, "%s: normal launcher bootstrap: %s" % [variant, str(boot)])
	var p := launcher.active_player as Player
	if p == null:
		return
	var witness := W.new()
	_check(witness.attach(p), variant + ": attach before execution")
	var reached := await _wait_for_poll(p)
	_check(reached, "%s: authored selection poll (error=%s)" % [variant, p.vm.last_error])
	if reached:
		await _exercise(p, witness, layout, variant, ordinal)
	witness.disarm()
	_check(witness.receipt().is_empty(), "disarming never preserves an old receipt")
	_check(original == FileAccess.get_sha256(path), variant + ": script input unchanged")
	witness.detach()
	launcher.stop_game()
	await process_frame
	for file: String in ["demo_forms.noa", "yosuga.csx"]:
		_check(DirAccess.remove_absolute(system.path_join(file)) == OK, "remove generated " + file)
	for dir: String in [system, system.get_base_dir(), folder]:
		_check(DirAccess.remove_absolute(dir) == OK, "remove generated folder")


func _exercise(p: Player, witness: W, layout: int, variant: String, ordinal: int) -> void:
	var catalog := witness.observe()
	if variant in ["foreign_row", "foreign_item"]:
		_check(catalog == {"catalog": "unverified"} and p.host.pending_command_count() == 0,
			variant + ": no synthesized ordinal for an unbound row or equal-valued foreign array")
		return
	var expected := [0] if variant == "disabled" else [0, 1]
	_check(catalog.get("catalog") == "observed" and catalog.get("ordinals") == expected,
		"%s: live ordinal catalog %s" % [variant, str(catalog)])
	if catalog.get("catalog") != "observed":
		return
	for ordinal_name: String in ["a", "b"]:
		var row := p.vm.data_by_name[ordinal_name] as Host.HostSprite
		var caption := row.find_form_item("caption")
		var text_wrapper := p.host_sprite_controls.get(caption.get_instance_id()) as Control if caption != null else null
		var label := text_wrapper.get_node_or_null("NativeText") as RichTextLabel if is_instance_valid(text_wrapper) else null
		_check(caption != null and label != null and label.is_visible_in_tree() and caption.display_text() == LABELS[layout],
			"projected normal form has duplicate localized caption")
	if variant == "stale":
		var expired: RefCounted = catalog.ticket
		var old_poll := p.vm._pending_modal_command
		var deadline := Time.get_ticks_msec() + 400
		while p.vm._pending_modal_command == old_poll and Time.get_ticks_msec() < deadline:
			await process_frame
		_check(p.vm._pending_modal_command != old_poll, "stale: real timed poll retired")
		_check(witness.arm(expired, ordinal).is_empty() and p.host.pending_command_count() == 0, "stale ticket never queues")
		catalog = witness.observe()
	if variant == "disabled":
		_check(witness.arm(catalog.ticket, 1).is_empty(), "disabled ordinal is not offered")
		var row := p.vm.data_by_name["b"] as Host.HostSprite
		var sprite := row.find_form_item("ID_SELECT")
		var wrapper := p.host_sprite_controls.get(sprite.get_instance_id()) as Control
		var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null
		_check(is_instance_valid(button) and button.disabled, "projection carries real disabled state")
		if is_instance_valid(button):
			_push(button.get_global_transform_with_canvas() * (button.size * 0.5))
		_check(p.host.pending_command_count() == 0, "physical pointer on disabled row never queues")
		catalog = witness.observe()
	var before := _cpu_color(p)
	var target := witness.arm(catalog.get("ticket"), ordinal)
	_check(not target.is_empty(), variant + ": arm live ordinal")
	if target.is_empty():
		return
	var clicked := ordinal if variant != "wrong_source" else 1 - ordinal
	var button_target := target
	if variant == "wrong_source":
		var wrong_row := p.vm.data_by_name[["a", "b"][clicked]] as Host.HostSprite
		var wrong_sprite := wrong_row.find_form_item("ID_SELECT")
		var wrong_wrapper := p.host_sprite_controls.get(wrong_sprite.get_instance_id()) as Control
		var wrong_button := wrong_wrapper.get_node("NativeButton") as TextureButton
		button_target = {"control": wrong_button.get_instance_id(),
			"point": wrong_button.get_global_transform_with_canvas() * (wrong_button.size * 0.5)}
	_check(_push(button_target.point, button_target.control), variant + ": real viewport hover/press/release")
	_check(witness.mark_queued() == (variant != "wrong_source"), variant + ": exact source and sequence queued")
	var result := {}
	var deadline := Time.get_ticks_msec() + 1500
	while p.is_running and Time.get_ticks_msec() < deadline:
		await process_frame
		result = witness.receipt()
		if not result.is_empty() or (variant in ["foreign_write", "wrong_source"] and not p._native_stack_contains("AdvScreen::startSelect")):
			break
	if variant == "foreign_write":
		var owner := p.vm.data_by_name["screen"] as VM.CsxInstance
		var other := p.vm.data_by_name["foreign"] as VM.CsxInstance
		_check(owner.get_field("selectResult") == 0 and other.get_field("selectResult") == ordinal + 1,
			"wrong receiver: real write took place only on the other AdvScreen")
		_check(result.is_empty(), "wrong receiver cannot attest a successor")
		return
	var xy := p.vm.data_by_name["xy"] as VM.CsxInstance
	var hit := Vector2i(int(xy.get_field("x")), int(xy.get_field("y")))
	_check(Rect2i(_positions(layout)[clicked], Vector2i(148, 27)).has_point(hit),
		variant + ": production GetCursorPos returned a point in the clicked row")
	if variant == "wrong_source":
		var owner := p.vm.data_by_name["screen"] as VM.CsxInstance
		_check(result.is_empty() and owner.get_field("selectResult") == clicked + 1
			and _cpu_color(p) == (PAINT[clicked] << 8) + 255, "wrong row executed without attesting the armed ordinal")
		return
	var branch := ordinal if variant != "wrong_result" else 1 - ordinal
	_check(result == {"ordinal": ordinal, "result": branch + 1},
		"%s: correlated copy-back and ordinal commit %s (VM error=%s)" % [variant, str(result), p.vm.last_error])
	var painted := _cpu_color(p)
	_check(painted != before and painted == (PAINT[branch] << 8) + 255 and p.host.pending_command_count() == 0,
		variant + ": fresh branch-dependent CPU composite and drained command queue")


func _launcher(folder: String) -> UrgalLauncher:
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	# A headless native Window reads the display server's cursor; injected
	# GUI events do not move it. The owned SubViewport uses ordinary local
	# Godot mouse state, so the production GetCursorPos path sees the gesture.
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(1280, 720)
	root.add_child(_viewport)
	_viewport.add_child(launcher)
	return launcher


func _run() -> void:
	var temp := DirAccess.create_temp("urgal-entis-ordinal")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var launcher := _launcher(folder)
	for item: Array in [[0, "normal", 0], [0, "normal", 1], [1, "normal", 0], [1, "stale", 1],
			[1, "disabled", 0], [0, "foreign_row", 0], [1, "foreign_item", 0], [0, "wrong_result", 0],
			[1, "foreign_write", 1], [0, "wrong_source", 1]]:
		await _case(launcher, folder.path_join("fixture"), item[0], item[1], item[2])
	_viewport.free()
	await process_frame
	temp = null
	_check(not DirAccess.dir_exists_absolute(folder), "remove private generated runtime directory")
	if _failures == 0:
		print("PASS Entis owned choice ordinal: bound authored rows, ordinary viewport input, typed receipt, VM commit, CPU successor, negative controls")
	quit(0 if _failures == 0 else 1)



# Only the generated CSX callers are comparable across sessions. The
# ordinary session still owns its opaque per-occurrence leases and input.
class StoryScope extends RefCounted:
	var _owned: OwnedInput
	var _cpu: Callable

	func _init(owned: OwnedInput, cpu: Callable) -> void:
		_owned = owned
		_cpu = cpu

	func _view(live: Dictionary) -> Dictionary:
		if live.is_empty():
			return {}
		var scene: String = live.state.scene
		var fields := {"scene": scene, "site": "none", "count": 0, "result": 0, "paint": "idle"}
		var vm := _owned._vm
		var stack := vm.call_stack
		if scene in ["choice_menu", "choice_branch"]:
			var screen := vm.data_by_name.get("screen") as VM.CsxInstance
			if screen == null or screen.type_name != "AdvScreen":
				return {}
			var result: Variant = screen.get_field("selectResult")
			if typeof(result) != TYPE_INT or result < 0 or result > 32:
				return {}
			fields.result = result
			if scene == "choice_menu":
				var binding: Dictionary = _owned._offer.choice.binding
				if stack.size() < 3 or stack[-3].name != "ScenarioLoop" or stack[-1].this_obj != screen \
						or stack[-1] != vm.front_native_modal_frame(false) or stack[-1].name != "AdvScreen::startSelect" \
						or stack[-1].get_instance_id() != binding.frame or binding.count != 2:
					return {}
				match stack[-2].name:
					OUTER: fields.site = "outer"
					STAIRS: fields.site = "stairs"
					_: return {}
				fields.count = binding.count
			else:
				if not live.candidates.is_empty() or stack.is_empty() or stack.back().name != LEAF \
						or vm.cooperative_sleep_deadline_usec <= 0 or result <= 0:
					return {}
				var color: int = _cpu.call(_owned._player)
				if color == (PAINT[0] << 8) + 255:
					fields.paint = "teal"
				elif color == (PAINT[1] << 8) + 255:
					fields.paint = "purple"
				else:
					return {}
		elif scene not in ["title", "story_wait"]:
			return {} # Never equate an unbound/duplicate row with a verified site.
		return live.merged({"state": fields}, true)

	func observe() -> Dictionary:
		return _view(_owned.observe())

	func submit(ticket: RefCounted, action: String) -> Dictionary:
		var receipt := await _owned.submit(ticket, action)
		if receipt.get("kind") != "action" or receipt.get("accepted") != action:
			return receipt
		# The real receiver must already have settled. Read the current
		# authored site/result/CPU frame instead of the requested ordinal.
		var fresh := _owned.observe()
		var current := _view(fresh) if fresh.get("state") == receipt.state else {}
		return {"kind": "action", "accepted": action, "state": current.state} if not current.is_empty() \
			else {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}


func _serve_story_channel(launcher: UrgalLauncher, nonce: String) -> int:
	var owned := OwnedInput.new(launcher, false, true, true)
	var session := StoryScope.new(owned, _cpu_color)
	var step := -1
	var deadline := Time.get_ticks_msec() + 4500
	while owned._same_session() and Time.get_ticks_msec() < deadline:
		await process_frame
		var view := session.observe()
		if view.get("state", {}).get("scene") == "title" and view.candidates.has("new_game"):
			step = await Wire.serve(session, nonce, CHANNEL, STORY_CODES,
				func(state: Dictionary) -> Dictionary: return state,
				Callable(), Callable(), PackedStringArray(), Wire.CONTINUATION_ACTIONS)
			break
	owned.detach_story()
	return step


# Separate synthetic channel. No managed stock profile, arbitrary input,
# executable path, or existing Entis/Hy wire registry is changed.
func _run_channel(args: PackedStringArray) -> void:
	if args.size() != 3 or not Wire.is_nonce(args[0]) or args[1] not in ["0", "1"]:
		quit(2)
		return
	var story := args[2].begins_with("story_")
	var variant := args[2].trim_prefix("story_")
	if variant not in (STORY_VARIANTS if story else ["normal", "disabled", "foreign_row", "foreign_item",
			"wrong_result", "wrong_paint", "foreign_write"]):
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-entis-choice-wire")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var system := folder.path_join("game/system")
	var forms := system.path_join("demo_forms.noa")
	var script := system.path_join("yosuga.csx")
	var files := [script, forms]
	if story:
		if not _write_local_bundle(system, int(args[1]), variant, true):
			quit(2)
			return
		files.append(system.path_join("story.xml"))
	else:
		if DirAccess.make_dir_recursive_absolute(system) != OK or not F._write_fixture_bytes(forms, _forms()):
			quit(2)
			return
		_write_fixture(script, int(args[1]), variant)
	var sha := files.map(FileAccess.get_sha256)
	var launcher := _launcher(folder)
	var completed := -1
	if launcher.boot_game_dir(folder.path_join("game")).get("ok") == true and launcher.active_patches.is_empty():
		if story:
			completed = await _serve_story_channel(launcher, args[0])
		else:
			_channel_player = launcher.active_player as Player
			_channel_witness = W.new()
			if _channel_player != null and _channel_witness.attach(_channel_player) and await _wait_for_poll(_channel_player):
				completed = await Wire.serve(self, args[0], CHANNEL, CODES,
					func(state: Dictionary) -> Dictionary: return state, Callable(), Callable(), PackedStringArray(), 1)
			_channel_witness.detach()
	launcher.stop_game()
	var clean := launcher.active_player == null and launcher.active_engine == null and not sha.has("") \
		and sha == files.map(FileAccess.get_sha256)
	_viewport.free()
	await process_frame
	temp = null
	Wire.finish(self, CHANNEL, args[0], completed, clean and not DirAccess.dir_exists_absolute(folder))


func observe() -> Dictionary:
	# This is scoped to the independently authored generated site's named
	# caller and its ordered list, not any original or host window catalog.
	if _channel_player == null or not _channel_player.is_running:
		return {}
	if not _channel_result.is_empty():
		var current := _branch_ready(_channel_witness.receipt())
		if current != _channel_result:
			return {}
		return {"state": current, "candidates": [], "catalog_complete": false, "ticket": RefCounted.new()}
	var vm := _channel_player.vm
	if vm.call_stack.size() < 2 or vm.call_stack[-2].name != GATE:
		return {}
	var frame := vm.front_native_modal_frame(false)
	var owner := frame.this_obj as VM.CsxInstance if frame != null else null
	if owner == null or frame != vm.call_stack.back() or frame.name != "AdvScreen::startSelect" or not frame.has_native_command_poll:
		return {}
	var items: Variant = owner.get_field("selectItem")
	if not items is Array or items.size() != ACTIONS.size():
		return {}
	_channel_count = items.size()
	var offer := _channel_witness.observe()
	var candidates := PackedStringArray()
	for ordinal: int in offer.get("ordinals", []):
		if ordinal < 0 or ordinal >= ACTIONS.size():
			return {}
		candidates.append(ACTIONS[ordinal])
	return {"state": {"scene": "choice", "site": SITE, "count": _channel_count, "result": 0, "paint": "idle"},
		"candidates": candidates, "catalog_complete": false, "ticket": offer.get("ticket")}


func _branch_ready(receipt: Dictionary) -> Dictionary:
	if receipt.is_empty() or _channel_player.vm.call_stack.is_empty() \
			or _channel_player.vm.call_stack.back().name != LEAF or _channel_player.vm.cooperative_sleep_deadline_usec <= 0:
		return {}
	var pixel := _cpu_color(_channel_player)
	var paint := ""
	if pixel == (PAINT[0] << 8) + 255:
		paint = "teal"
	elif pixel == (PAINT[1] << 8) + 255:
		paint = "purple"
	if paint.is_empty() or receipt.result not in [1, 2]:
		return {}
	# Independently project both facts, never guess the destination from the
	# action. The author may write a wrong result or draw different pixels.
	return {"scene": "branch", "site": SITE, "count": _channel_count, "result": receipt.result, "paint": paint}


func submit(ticket: RefCounted, action: String) -> Dictionary:
	var ordinal := ACTIONS.find(action)
	if ordinal < 0 or _channel_witness == null or not _channel_result.is_empty():
		return {}
	var target := _channel_witness.arm(ticket, ordinal)
	if target.is_empty() or not _push(target.point, target.control) or not _channel_witness.mark_queued():
		return {}
	var deadline := Time.get_ticks_msec() + 1600
	while _channel_player.is_running and Time.get_ticks_msec() < deadline:
		await process_frame
		var receipt := _channel_witness.receipt()
		if receipt.is_empty():
			continue
		if receipt.ordinal != ordinal:
			return {}
		_channel_result = _branch_ready(receipt)
		if not _channel_result.is_empty():
			return {"kind": "action", "accepted": action, "state": _channel_result}
	return {"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"} if _channel_witness.consumed() else {}
