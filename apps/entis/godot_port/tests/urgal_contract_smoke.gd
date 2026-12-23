extends SceneTree

## The registry and shared save sandbox are covered by the root hosted tests.
## Standalone must load from its own resource paths without a copied engine.
const Player := preload("res://scripts/adv_player.gd")
const Decoder := preload("res://scripts/cp932_decoder.gd")
const Scene := preload("res://scenes/adv_player.tscn")
const Host := preload("res://scripts/csx_host.gd")
const TextReadback := preload("res://scripts/native_window_text_readback.gd")
const ARCHIVE_HEADER := "456e7469731a0000"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(condition: bool, message: String) -> void:
	if not condition:
		printerr("FAIL ", message)
		failures += 1


static func _u32(value: int) -> PackedByteArray:
	var bytes := PackedByteArray([0, 0, 0, 0])
	bytes.encode_u32(0, value)
	return bytes


static func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


static func _section(id: String, data: PackedByteArray) -> PackedByteArray:
	var name := id.to_ascii_buffer()
	name.resize(8)
	return name + _u32(data.size()) + _u32(0) + data


static func _write_fixture(game: String) -> bool:
	var sections := _dialogue_program()
	var input := '<filter><key_assign><input device="mouse" key="code:1"/><output device="joystick" key="down"/></key_assign></filter>'
	var csx := ARCHIVE_HEADER.hex_decode() + _u32(0xffffffff) + _u32(0) + "Cotopha Image file".to_ascii_buffer()
	csx.resize(56)
	var noa := ARCHIVE_HEADER.hex_decode() + _u32(0x02000400) + _u32(0) + "ERISA-Archive file".to_ascii_buffer()
	noa.resize(64)
	if DirAccess.make_dir_recursive_absolute(game.path_join("system")) != OK:
		return false
	for item: Array in [["system/yosuga.csx", csx + _u32(sections.size()) + _u32(0) + sections],
		["data1.noa", noa], ["system/frame.noa", noa], ["system/story.xml", input.to_utf8_buffer()]]:
		var f := FileAccess.open(game.path_join(item[0]), FileAccess.WRITE)
		if f == null or not f.store_buffer(item[1]):
			return false
		f.close()
	return true


static func _enter(name: String) -> PackedByteArray:
	return PackedByteArray([4]) + _name(name) + _u32(0)


static func _int(value: int) -> PackedByteArray:
	return PackedByteArray([2, 0, 4]) + _u32(value)


static func _data(name: String) -> PackedByteArray:
	return PackedByteArray([2, 4, 6]) + _name(name)


static func _call(name: String, argc: int, member := false) -> PackedByteArray:
	return PackedByteArray([8, 2 if member else 5]) + _u32(argc) + _name(name)


static func _exec(object: String, method: String, arguments := PackedByteArray(), argc := 0) -> PackedByteArray:
	return _data(object) + arguments + _call(method, argc + 1, true) + PackedByteArray([1])


static func _when(condition: PackedByteArray, body: PackedByteArray) -> PackedByteArray:
	return condition + PackedByteArray([7, 0]) + _u32(body.size()) + body


# A script, not the test driver, owns early Flush vs returning to new text.
static func _dialogue_program() -> PackedByteArray:
	# Window is the native runtime's fifth typed data entry.
	var objects := {"text": "MessageSprite", "filter": "InputFilter", "unusedA": "Sprite", "unusedB": "Sprite", "window": "Window"}
	# Keep the existing independent prologue, stack sentinel and Sleep check
	# before the same file-backed application enters the dialogue fixture.
	var code := _enter("main") + _int(73) + _int(60_000) + _call("Sleep", 1)
	code += _call("ScenarioLoop", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "ScenarioLoop": code.size()}
	code += _enter("ScenarioLoop") + _exec("text", "CreateMessage", _int(320) + _int(100), 2)
	code += _exec("text", "SetVisible", _int(1), 1) + _exec("window", "AddSprite", _int(1) + _data("text"), 2)
	code += _exec("filter", "LoadInputFilter", PackedByteArray([2, 0, 6]) + _name("story.xml"), 1)
	code += _exec("filter", "OpenFilter", _int(0) + _data("window"), 2)
	code += _exec("text", "SetDefaultMsgSpeed", _int(64) + _int(40) + _int(256), 3)
	for line: String in ["A      Z", "Mélodie 文字あ [Y]"]:
		code += _exec("text", "OutputMessage", PackedByteArray([2, 0, 6]) + _name(line), 1)
		code += _call("AdvScreen::hitret", 0) + PackedByteArray([1])
	code += PackedByteArray([9, 1])
	entries["AdvScreen::hitret"] = code.size()
	code += _enter("AdvScreen::hitret")
	var poll := code.size()
	var press := _data("window") + _int(1) + _call("GetJoyButtonPushed", 2, true)
	var pending := _data("text") + _call("IsMessagePending", 1, true)
	var next := _when(pending + _int(0) + PackedByteArray([14, 1]), PackedByteArray([9, 1]))
	code += _when(press, _exec("window", "FlushJoyButtonPushed") + next + _exec("text", "FlushMessage"))
	code += PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)
	# This independent two-op prologue and the game entry are loaded from disk.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(entries.size())
	for name: String in entries:
		functions += _u32(entries[name]) + _name(name)
	var data := _u32(objects.size())
	for name: String in objects:
		data += _name(name) + _u32(0x80000000) + _u32(0) + _name(objects[name])
	return _section("image", code + _int(7) + PackedByteArray([9, 0])) + _section("function", functions) + _section("data", data)


func _run() -> void:
	var temp := DirAccess.create_temp("entis-standalone-contract")
	var game := temp.get_current_dir().path_join("game") if temp != null else ""
	if game.is_empty() or not _write_fixture(game):
		_expect(false, "could not create independent standalone fixture")
		quit(1)
		return
	_expect(ClassDB.class_has_method(&"YzkCodec", &"decode_eri"), "real native codec not registered")
	var profile := temp.get_current_dir().path_join("profile")
	var player := Scene.instantiate() as Player
	player.game_dir = game.path_join("system")
	player.save_dir_override = profile
	player.start_in_title = true
	root.add_child(player)
	for _frame in range(8):
		await process_frame
		if player.vm != null and player.vm.cooperative_yield_requested:
			break
	_expect(player.is_initialized and player.is_running and player.runtime_error.is_empty()
		and player.csx_script_path == game.path_join("system/yosuga.csx"), "standalone scene did not open real selected CSX")
	if player.host != null and player.vm != null:
		_expect(player.host == player.vm.host and player.vm.executed_instructions == 6
			and player.vm.eval_stack == [73, 0] and player.vm.cooperative_yield_requested,
			"native file prologue and main did not execute and sleep")
		_expect(player.host.archives.has(game.path_join("data1.noa"))
			and player.host.archives.has(game.path_join("system/frame.noa")), "real VFS did not mount root and system archives")
		var command: Variant = player.vm.create_object("Command")
		command.set_field("strID", "STANDALONE_SAVE")
		var restored: Variant = player.vm.create_object("Command")
		var slot := "fixture.json"
		_expect(player.host.save_dir == profile and player.host.save_object_file(slot, command, {"ok": true, "has_image": false})
			and FileAccess.file_exists(profile.path_join(slot)) and not FileAccess.file_exists(game.path_join(slot))
			and player.host.load_object_file(slot, restored, player.vm) and restored.get_field("strID") == "STANDALONE_SAVE",
			"real standalone save/restore escaped the test profile or lost a CSX field")
	else:
		_expect(false, "standalone scene did not create a host and VM")
	var name := Decoder.decode_to_utf8(PackedByteArray([0x83, 0x88, 0x83, 0x58, 0x83, 0x4b]))
	_expect(name.get("ok", false) and name.get("text", "") == "ヨスガ"
		and not Decoder.decode_to_utf8(PackedByteArray([0x81])).get("ok", true), "canonical CP932 table or error handling missing")
	if failures == 0:
		player.set_process(false)
		await _check_dialogue(player)
	player.free()
	if failures == 0:
		print("PASS urgal_contract: standalone CSX boot, root/system NOA mounts, CP932, profile save and authored dialogue ink")
	quit(1 if failures else 0)


func _check_dialogue(player: Player) -> void:
	var now := player.vm.cooperative_sleep_deadline_usec + 1
	# Advance the same production frame entry beyond the authored boot Sleep.
	player.run_runtime_frame(0.0, now)
	player.run_runtime_frame(0.0, now)
	var vm := player.vm
	if vm == null or not player.is_running or not vm.last_error.is_empty():
		_expect(false, "the generated application did not start")
		return
	var window := vm.native_ui_host_window()
	var sprite := vm.data_by_name.get("text") as Host.HostSprite
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id()) if sprite != null else null
	var glyph: Control = wrapper.get_node_or_null("NativeText/AuthoredGlyphs") if wrapper != null else null
	_expect(window != null and glyph != null and player.host.is_waiting_input and player.story_window_compositor_active,
		"ordinary file-backed CSX must reach its visible authored input poll")
	if window == null or glyph == null or not player.host.is_waiting_input:
		return
	var events := {"draws": 0, "polls": 0, "commits": 0, "ink": null, "next_layout": {}}
	glyph.draw.connect(func() -> void:
		var actual := Image.create(int(glyph.size.x), int(glyph.size.y), false, Image.FORMAT_RGBA8)
		_expect(TextReadback._paint_layout(actual, glyph.get("_layout"), Vector2i.ZERO, glyph.get("_key")[1],
			glyph.get("_border"), glyph.get("_count"), glyph.get("_reveal"), TextReadback.Budget.new()), "draw layout must be readable")
		events.ink = actual
		events.draws += 1)
	vm.owned_story_input_sample.connect(func(phase: StringName, receiver: RefCounted, key: int, dev: int, value: int) -> void:
		if phase == &"returned" and receiver == window and key == 1 and dev == 0 and value > 0:
			events.polls += 1)
	player.native_window_projection_committed.connect(func() -> void: events.commits += 1)
	var wait: RefCounted = vm._story_idle_poll_frame.get_ref()
	var paint := sprite.message_paint_revision
	player.host.message_output.connect(func(output: Host.HostSprite) -> void:
		if output == sprite and output.message_paint_revision == paint + 1 and not output._message_run._prepared.is_empty():
			events.next_layout = output._message_run._prepared.back())
	await _dialogue_frame(player, now + 20_000, .020)
	var prefix := _dialogue_ink(window, sprite, events.ink)
	var typed := prefix.get_used_rect() if prefix != null else Rect2i()
	_expect(sprite.message_pending and sprite.message_elapsed_ms == 20.0 and sprite.message_visible_count == 1
		and events.polls == 0 and typed.has_area() and events.draws == 1 and events.commits == 1,
		"authored rate/fade must publish a fractional first glyph before input")
	if not typed.has_area():
		return
	var point := wrapper.get_global_transform_with_canvas() * (wrapper.size * 0.5)
	_story_pointer(point, true)
	await _dialogue_frame(player, now + 20_000)
	var complete := _dialogue_ink(window, sprite, events.ink)
	var full := complete.get_used_rect() if complete != null else Rect2i()
	_expect(not sprite.message_pending and sprite.message_elapsed_ms == 20.0 and vm._story_idle_poll_frame.get_ref() == wait
		and sprite.message_paint_revision == paint and events.polls == 1 and events.draws == 2 and events.commits == 2
		and full.end.x > typed.end.x + 20 and _half_alpha(prefix, complete),
		"first physical press must commit the old line's true tail without opening the next wait")
	_story_pointer(point, false)
	await _dialogue_frame(player, now + 20_000)
	_expect(events.polls == 1 and events.draws == 2 and vm._story_idle_poll_frame.get_ref() == wait
		and sprite.message_paint_revision == paint, "release must not duplicate the press or cross the authored wait")
	_story_touch(point, true)
	player.run_runtime_frame(0.0, now + 20_000)
	_expect(events.polls == 1 and sprite.message_paint_revision == paint, "held touch must not deliver an early Story press")
	_story_touch(point, false)
	player.run_runtime_frame(0.0, now + 20_000)
	await _dialogue_frame(player, now + 40_000, .020)
	var next := _dialogue_ink(window, sprite, events.ink)
	_expect(vm._story_idle_poll_frame.get_ref() != wait and player.host.is_waiting_input and sprite.message_paint_revision == paint + 1
		and events.polls == 2 and events.draws == 3 and events.commits > 2 and next != null
		and next.get_used_rect().has_area() and next.get_data() != prefix.get_data(),
		"second independent touch release must reach one new authored wait and actually draw its first ink")
	_expect(not events.next_layout.is_empty() and is_same(glyph.get("_layout"), events.next_layout)
		and sprite._message_run._prepared.is_empty() and sprite.get_message_cursor_pos() == events.next_layout.caret,
		"actual next Story ink and caret must share one fresh authored layout, then release the handoff")


func _dialogue_frame(player: Player, now: int, delta := 0.0) -> void:
	player.run_runtime_frame(delta, now)
	await process_frame
	await process_frame # Flush the deferred CanvasItem.draw, not just the VM projection.


func _story_pointer(position: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = position
	event.global_position = position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	root.push_input(event, true)


func _story_touch(position: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.position = root.get_final_transform() * position
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


# Match the scheduled glyph CanvasItem and a separate native Window text
# layer. Neither this CPU check nor headless draws attest GPU scanout.
func _dialogue_ink(window: Host.HostWindow, sprite: Host.HostSprite, drawn: Image) -> Image:
	var layer := window._describe_window_readback_layer(sprite, window, TextReadback.Budget.new())
	if layer == null or not layer.visible or layer.omitted_features != 0 or layer.text_bitmap == null or drawn == null:
		return null
	return layer.text_bitmap if layer.text_bitmap.get_data() == drawn.get_data() else null


func _half_alpha(prefix: Image, complete: Image) -> bool:
	var bounds := prefix.get_used_rect()
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			var opaque := complete.get_pixel(x, y).a
			if opaque > .95:
				return absf(opaque * .5 - prefix.get_pixel(x, y).a) <= 1.0 / 255.0
	return false
