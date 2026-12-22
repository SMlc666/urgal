extends SceneTree

## Synthetic Cotopha container, not an injected vm.image. Exercise the actual
## launcher, file loader, prologues, main entry, cooperative wait and teardown.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const CSX_VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const CSX_HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const ENTIS_COMPARE := preload("res://tools/runtime_compare/drivers/entis_config.gd")
var failures := 0


class CommandFieldBag extends RefCounted:
	var fields := {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-entis-title-channel-v1":
		call_deferred("_run_discovery_channel", args.slice(1))
	else:
		call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


static func _u32(value: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(4)
	data.encode_u32(0, value)
	return data


static func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


static func _section(key: String, contents: PackedByteArray) -> PackedByteArray:
	var tag := key.to_ascii_buffer()
	tag.resize(8)
	return tag + _u32(contents.size()) + _u32(0) + contents


static func _write_fixture(path: String, finish := false) -> void:
	var enter := PackedByteArray([4]) + _name("main") + _u32(0)
	var push := PackedByteArray([2, 0, 4])
	var sleep := PackedByteArray([8, 5]) + _u32(1) + _name("Sleep")
	var code := enter + push + _u32(73) + push + _u32(60000) + sleep + PackedByteArray([9, 1])
	if finish:
		code = enter + push + _u32(73) + PackedByteArray([9, 1])
	# A two-op prologue must not be counted as entry execution.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(1) + _u32(0) + _name("main")
	code.append_array(push + _u32(7) + PackedByteArray([9, 0]))
	_write_program(path, code, functions)


static func _write_program(path: String, code: PackedByteArray, functions: PackedByteArray) -> void:
	var body := _section("image", code) + _section("function", functions)
	var header := "456e7469731a0000".hex_decode() + _u32(0xffffffff) + _u32(0)
	header.append_array("Cotopha Image file".to_ascii_buffer())
	header.resize(56)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(header + _u32(body.size()) + _u32(0) + body)
	file.close()


# One generated application exposes two projected title controls. The actual
# CSX scheduler consumes GetCommand and constructs the next screen; the test
# does not poll the command itself or set an expected destination in the VM.
static func _csx_enter(name: String) -> PackedByteArray:
	return PackedByteArray([4]) + _name(name) + _u32(0)


static func _csx_data(name: String) -> PackedByteArray:
	return PackedByteArray([2, 4, 6]) + _name(name)


static func _csx_int(value: int) -> PackedByteArray:
	return PackedByteArray([2, 0, 4]) + _u32(value)


static func _csx_call(name: String, argc: int, member := false) -> PackedByteArray:
	return PackedByteArray([8, 2 if member else 5]) + _u32(argc) + _name(name)


static func _csx_poll(output: String, wait_ms := 0) -> PackedByteArray:
	return _csx_data("window") + _csx_data(output) + _csx_int(wait_ms) + _csx_call("GetCommand", 3, true)


static func _csx_create_form(sprite := "form", page := "generated_form") -> PackedByteArray:
	return _csx_data("skin") + _csx_data(sprite) + PackedByteArray([2, 0, 6]) + _name(page) \
		+ _csx_call("CreateFormPage", 3, true) + PackedByteArray([1])


static func _write_discovery_fixture(path: String, keep_title := false, form_owner := "title", catalog_modal := false) -> void:
	var entries := {"main": 0}
	var code := _csx_enter("main") + _csx_call("Title", 0) + PackedByteArray([9, 1])
	entries["Title"] = code.size()
	code += _csx_enter("Title")
	# A CSX object literal invokes the same factory as new WndSpriteCmd.
	code += _csx_data("receipt") + PackedByteArray([2, 0, 0]) + _name("WndSpriteCmd") + PackedByteArray([3, 255, 1])
	if form_owner == "title":
		code += _csx_create_form()
	var poll := code.size()
	code += _csx_call("GetCommand", 0)
	code += PackedByteArray([7, 0]) + _u32((poll - code.size() - 6) & 0xffffffff)
	for choice: String in ["config", "continue"]:
		if keep_title and choice == "config":
			continue
		var id: String = ENTIS_COMPARE.TITLE_DISCOVERY[choice]
		var destination := _csx_data("window") + _csx_call("DetachAllSprite", 1, true) + PackedByteArray([1])
		destination += _csx_data("window") + _csx_int(1) + _csx_data(choice) + _csx_call("AddSprite", 3, true)
		var next := "ConfigWindow::run" if catalog_modal and choice == "config" else choice + "_ready"
		destination += PackedByteArray([1]) + _csx_call(next, 0) + PackedByteArray([9, 1])
		code += _csx_data("receipt") + PackedByteArray([10, 6]) + _name("strID")
		code += PackedByteArray([2, 0, 6]) + _name(id) + PackedByteArray([14, 1, 7, 0]) + _u32(destination.size())
		code += destination
	code += PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)
	entries["GetCommand"] = code.size()
	code += _csx_enter("GetCommand")
	if form_owner == "foreign":
		code += _csx_create_form()
	code += _csx_poll("receipt", 20 if form_owner != "loose" else 0)
	code += _csx_int(5) + _csx_call("Sleep", 1) + PackedByteArray([1, 9, 0])
	for stage: String in ["config", "continue"]:
		if catalog_modal and stage == "config":
			entries["ConfigWindow::run"] = code.size()
			code += _csx_enter("ConfigWindow::run") + _csx_create_form("config", "generated_config")
			# Real nested VM call/return at the profile's known Config boundary.
			var nested_poll := _csx_call("GetCommand", 0)
			var at := 0x37622 - nested_poll.size()
			code += PackedByteArray([6]) + _u32(at - code.size() - 5)
			var padding := PackedByteArray()
			padding.resize(at - code.size())
			padding.fill(1) # The validator decodes skipped bytes too; free is one byte.
			code += padding
			code += nested_poll + PackedByteArray([1])
			code += PackedByteArray([6]) + _u32((at - code.size() - 5) & 0xffffffff)
			continue
		entries[stage + "_ready"] = code.size()
		code += _csx_enter(stage + "_ready")
		var ready_poll := code.size()
		code += _csx_poll("next_command") + PackedByteArray([1])
		code += _csx_int(60000) + _csx_call("Sleep", 1) + PackedByteArray([1])
		code += PackedByteArray([6]) + _u32((ready_poll - code.size() - 5) & 0xffffffff)
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(entries.size())
	for name: String in entries:
		functions += _u32(entries[name]) + _name(name)
	code += _csx_int(7) + PackedByteArray([9, 0])
	_write_program(path, code, functions)


func _discovery_sprite(vm: Variant, position: Vector2i, color: Color, id := "") -> Variant:
	var sprite: Variant = vm.create_object("Sprite")
	sprite.create_sprite(0x04000001, 64, 64)
	sprite.position = position
	sprite.is_visible = true
	sprite.image.fill(color)
	sprite.texture = ImageTexture.create_from_image(sprite.image)
	if not id.is_empty():
		sprite.is_button = true
		sprite.btn_id = id
		sprite.btn_normal_img = sprite.image
		sprite.btn_normal_tex = sprite.texture
	return sprite


# Both the hosted regression and the owned channel use this one real fixture.
func _boot_discovery(launcher: Variant, game: String, include_continue: bool, include_config := true) -> Variant:
	if not launcher.boot_game_dir(game).ok:
		return null
	var p: Variant = launcher.active_player
	var vm: Variant = p.vm
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	vm.data_by_name["window"] = window
	vm.data_by_name["receipt"] = null
	vm.data_by_name["next_command"] = vm.create_object("WndSpriteCmd")
	vm.data_by_name["config"] = _discovery_sprite(vm, Vector2i(16, 16), Color.GOLD)
	vm.data_by_name["continue"] = _discovery_sprite(vm, Vector2i(16, 16), Color.CORNFLOWER_BLUE)
	var skin: Variant = vm.create_object("ResourceManager")
	skin.skin_pages = {"generated_form": {"width": 192, "height": 96}, "generated_config": {"width": 520, "height": 120}}
	vm.data_by_name["skin"] = skin
	var form: Variant = _discovery_sprite(vm, Vector2i.ZERO, Color.TRANSPARENT)
	vm.data_by_name["form"] = form
	window.add_sprite(1, form)
	if include_config:
		form.add_sprite(1, _discovery_sprite(vm, Vector2i(16, 16), Color.GREEN, "ID_CONFIG"))
	if include_continue:
		form.add_sprite(2, _discovery_sprite(vm, Vector2i(96, 16), Color.RED, "ID_CONTINUE"))
	return p


func _wait_discovery_offer(p: Variant) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var offer := ENTIS_COMPARE.observe_title_actions(p)
		if not offer.is_empty():
			return offer
	return {}


# The destination comes from the executing CSX stack and its independently
# ready projection. Do not infer it from the selected control or receipt.
func _settle_discovery(p: Variant, timeout_ms := 2000) -> Dictionary:
	var vm: Variant = p.vm
	var window: Variant = vm.native_ui_host_window()
	var receipt: Variant = vm.data_by_name["receipt"]
	if not receipt is CSX_HOST.HostWndSpriteCmd or receipt.host != p.host:
		return {}
	var accepted_at := -1
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(p) or not p.is_running or p.vm != vm or vm.native_ui_host_window() != window:
			return {}
		if accepted_at < 0 and receipt.fields.has("strID") and p.host.pending_command_count() == 0:
			accepted_at = Time.get_ticks_usec()
		if accepted_at < 0 or vm.call_stack.is_empty() or p._presentation_held:
			continue
		var frame_name: String = vm.call_stack[-1].name
		if frame_name not in ["config_ready", "continue_ready"] or vm.cooperative_sleep_deadline_usec <= 0:
			continue
		var branch := frame_name.trim_suffix("_ready")
		var sprite: Variant = vm.data_by_name[branch]
		var wrapper: Control = p.host_sprite_controls.get(sprite.get_instance_id())
		var roots: Array = window.root_sprites
		if wrapper == null or not wrapper.is_visible_in_tree() or roots.size() != 1 or roots[0] != sprite or sprite.is_button \
				or not p._native_window_ready_for_input(window) \
				or p.host.is_native_command_dispatch_pending(window.get_instance_id()):
			continue
		var image: Image = window.readback_bitmap().image
		var expected := Color.GOLD if branch == "config" else Color.CORNFLOWER_BLUE
		var accepted: Variant = ENTIS_COMPARE.TITLE_DISCOVERY.find_key(receipt.fields.get("strID"))
		if not accepted is String or image == null or not Rect2i(Vector2i.ZERO, image.get_size()).has_point(Vector2i(32, 32)) \
				or image.get_pixel(32, 32).to_rgba32() != expected.to_rgba32():
			return {}
		return {"accepted": accepted, "scene": "config" if branch == "config" else "load",
			"after_us": Time.get_ticks_usec() - accepted_at}
	return {}


# One scoped transaction per isolated generated application. The parent
# closes stdin after one fixed-width request; overlong or missing requests
# do not dispatch. Only typed packets, not credentials or raw media, leave.
const CHANNEL_PREFIX := "ENTIS_TITLE_CHANNEL_V1 "


func _run_discovery_channel(args: PackedStringArray) -> void:
	if args.size() != 2 or args[0].length() != 32 or args[1] not in ["both", "config-only"]:
		quit(2)
		return
	var nonce := args[0]
	for byte: int in nonce.to_utf8_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			quit(2)
			return
	var game := OS.get_cache_dir().path_join("entis-channel-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(2)
		return
	var path := system.path_join("yosuga.csx")
	_write_discovery_fixture(path)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	var p: Variant = _boot_discovery(launcher, game, args[1] == "both")
	var result := {}
	if p != null:
		var offer := await _wait_discovery_offer(p)
		if not offer.is_empty():
			print(CHANNEL_PREFIX + JSON.stringify({"nonce": nonce, "kind": "offer", "enabled": offer.targets.keys()}))
			var op := ENTIS_COMPARE.read_title_request(OS.read_buffer_from_stdin, nonce)
			if op == "X":
				result = {"kind": "closed"}
			elif ENTIS_COMPARE.CHANNEL_CODES.has(op):
				var name: String = ENTIS_COMPARE.CHANNEL_CODES[op]
				if ENTIS_COMPARE.submit_title_action(p, offer, name) == {"name": name}:
					var watch := ENTIS_COMPARE.watch_title_receipt(p, offer, name)
					if not watch.is_empty():
						p.host.native_command_consumed.connect(watch.listener)
						result = await _settle_discovery(p)
						p.host.native_command_consumed.disconnect(watch.listener)
						var sealed := ENTIS_COMPARE.seal_title_action(watch, result.get("scene", ""))
						if not sealed.is_empty() and result.get("accepted") == sealed.accepted:
							result["kind"] = sealed.kind
						else:
							result = {}
	launcher.stop_game()
	launcher.free()
	var clean := DirAccess.remove_absolute(path) == OK and DirAccess.remove_absolute(system) == OK \
		and DirAccess.remove_absolute(game) == OK
	if not result.is_empty() and clean:
		result["nonce"] = nonce
		print(CHANNEL_PREFIX + JSON.stringify(result))
		quit(0)
	else:
		quit(2)


func _exercise_title_discovery(launcher: Variant, game: String, path: String) -> void:
	_write_discovery_fixture(path)
	var retired := {}
	for trial: int in 5:
		var branch := "continue" if trial == 1 else "config"
		var include_continue := trial != 2
		if trial >= 2:
			_write_discovery_fixture(path, trial == 3, "loose" if trial == 2 else "title")
		var p: Variant = _boot_discovery(launcher, game, include_continue)
		if p == null:
			_check(false, "Generated title exploration application boots")
			break
		var offer := await _wait_discovery_offer(p)
		if offer.is_empty():
			_check(false, "Generated title published an authored command poll")
			launcher.stop_game()
			continue
		var receipt: Variant = p.vm.data_by_name["receipt"]
		if not receipt is CSX_HOST.HostWndSpriteCmd or receipt.host != p.host:
			_check(false, "Generated CSX must have constructed its owned native WndSpriteCmd")
			launcher.stop_game()
			continue
		_check(offer.targets.keys() == (["config", "continue"] if include_continue else ["config"]),
			"Live front controls declare both actions, or only Config after Continue is removed")
		var title_frame: Variant = p.vm.call_stack[-2]
		var front: Variant = p.vm.front_native_modal_frame()
		_check((front == null if trial == 2 else front == title_frame),
			"Real generated CreateFormPage belongs to the immediate Title, not to its GetCommand")
		_check(ENTIS_COMPARE._title_action_snapshot(p, p.vm.call_stack[-1].return_ip + 1).get("reason") 			== "port_title_return_unverified", "Same live Title owner does not cover a wrong continuation")
		_check(ENTIS_COMPARE.submit_title_action(p, {"spent": false}, branch).is_empty() \
			and p.host.pending_command_count() == 0, "A malformed discovery offer cannot dispatch an input")
		if not retired.is_empty():
			_check(ENTIS_COMPARE.submit_title_action(p, retired, branch).is_empty() \
				and p.host.pending_command_count() == 0, "An old hosted player offer cannot drive this title")
		if not include_continue:
			_check(ENTIS_COMPARE.submit_title_action(p, offer, "continue").is_empty() \
				and p.host.pending_command_count() == 0, "Missing Continue cannot dispatch an input")
			offer = ENTIS_COMPARE.observe_title_actions(p)
		if trial == 0:
			var blocker := Button.new()
			blocker.position = offer.targets[branch][2] - Vector2(16, 16)
			blocker.size = Vector2(32, 32)
			var blocker_presses: Array[bool] = []
			blocker.button_down.connect(func() -> void: blocker_presses.append(true))
			root.add_child(blocker)
			_check(ENTIS_COMPARE.submit_title_action(p, offer, branch).is_empty() \
				and p.host.pending_command_count() == 0 and blocker_presses.is_empty(), \
				"An overlapping widget refuses dispatch before mouse down")
			blocker.free()
			offer = ENTIS_COMPARE.observe_title_actions(p)
		retired = ENTIS_COMPARE.observe_title_actions(p)
		var queued := ENTIS_COMPARE.submit_title_action(p, offer, branch)
		_check(queued == {"name": branch} and receipt is CSX_HOST.HostWndSpriteCmd \
			and not receipt.fields.has("strID"), "Pointer queues one command; the CSX factory record has not been filled")
		_check(ENTIS_COMPARE.submit_title_action(p, offer, branch).is_empty(), "The same offer is never spent twice")
		var watch := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
		if watch.is_empty():
			_check(false, "The owned viewport queue arms its exact pending command receipt")
			launcher.stop_game()
			continue
		var window: int = offer.owner[2]
		var source: int = offer.targets[branch][1]
		var pending: Dictionary = p.host.peek_command_for_window(window)
		var seq: int = pending.sequence
		if trial == 0 or trial == 4:
			var correct: Variant = p.vm.create_object("WndSpriteCmd")
			correct.fields = {"strID": pending.id, "strFullID": pending.full_id,
				"nNotification": pending.notification, "nParameter": pending.parameter}
			if trial == 0:
				_exercise_title_command_refusals(p, offer, branch, [window, seq, source], correct)
			else:
				p.host.begin_command_scope("retired_title_fixture")
				watch.listener.call(window, seq, source, correct)
				_check(ENTIS_COMPARE._unsettled_title_action(watch, branch).get("reason") == "port_consume_context_unverified"
					and ENTIS_COMPARE.watch_title_receipt(p, offer, branch).is_empty(),
					"Neither an authentic-looking callback nor arming can revive the retired command generation")
				launcher.stop_game()
				continue
		p.host.native_command_consumed.connect(watch.listener)
		var settled := await _settle_discovery(p, 250 if trial == 3 else 2000)
		p.host.native_command_consumed.disconnect(watch.listener)
		_check(ENTIS_COMPARE._matches_title_command_fields(receipt.fields, pending) and p.host.pending_command_count() == 0 \
			and watch.state.seen == 1 and watch.state.name == branch,
			"Only CSX GetCommand consumes the scoped viewport command and fills its factory WndSpriteCmd")
		var sealed := ENTIS_COMPARE.seal_title_action(watch, settled.get("scene", ""))
		if trial == 3:
			_check(settled.is_empty() and sealed.is_empty(),
				"Accepted command without a new destination is not a settled action")
			_check(ENTIS_COMPARE._unsettled_title_action(watch, branch) == {
				"kind": "refused", "reason": "port_ready_unverified"}, "Typed acceptance without a fresh destination is not ready")
		else:
			_check(sealed.get("scene") == ("config" if branch == "config" else "load") \
				and ENTIS_COMPARE.observe_title_actions(p).is_empty(),
				"The independently ready projection shows the branch output and retires both title actions")
		launcher.stop_game()
	await _exercise_title_projection_refusals(launcher, game, path, retired)
	if failures == 0:
		print("PASS generated Entis title discovery: two live offers, viewport queue, CSX acceptance, two independent ready branches; retired and missing offers refuse")


func _exercise_title_command_refusals(p: Variant, offer: Dictionary, branch: String, binding: Array, correct: CSX_HOST.HostWndSpriteCmd) -> void:
	var wrong_notice: Variant = p.vm.create_object("WndSpriteCmd")
	wrong_notice.fields = correct.fields.duplicate()
	wrong_notice.fields.nNotification = false # Numeric equality is not a typed field.
	var incomplete: Variant = p.vm.create_object("WndSpriteCmd")
	incomplete.fields = correct.fields.duplicate()
	incomplete.fields.erase("strFullID")
	var plain: Variant = p.vm.create_object("Window")
	plain.fields = correct.fields.duplicate()
	for index in range(3):
		var shifted := binding.duplicate()
		shifted[index] += 1
		var foreign := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
		foreign.listener.callv(shifted + [correct])
		_check(ENTIS_COMPARE._unsettled_title_action(foreign, branch).get("reason") == "port_consume_command_unverified",
			"Wrong window, sequence or sprite is not the scoped command")
	for output: Object in [wrong_notice, incomplete, plain]:
		var rejected := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
		rejected.listener.callv(binding + [output])
		_check(ENTIS_COMPARE._unsettled_title_action(rejected, branch).get("reason") == "port_consume_output_unverified",
			"Malformed fields and a plain Window cannot attest typed command output")
	var duplicate := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
	_check(ENTIS_COMPARE._unsettled_title_action(duplicate, branch).get("reason") == "port_consume_not_observed",
		"Not observing a typed callback is not evidence that the queue did not advance")
	duplicate.listener.callv(binding + [correct])
	duplicate.listener.callv(binding + [correct])
	_check(ENTIS_COMPARE._unsettled_title_action(duplicate, branch).get("reason") == "port_consume_duplicate",
		"Repeated typed callbacks cannot attest a unique command")


func _exercise_title_projection_refusals(launcher: Variant, game: String, path: String, prior: Dictionary) -> void:
	for form_owner: String in ["foreign", "title"]:
		var reason := "port_title_owner_unverified" if form_owner == "foreign" else "port_title_targets_unavailable"
		_write_discovery_fixture(path, false, form_owner)
		var p: Variant = _boot_discovery(launcher, game, false, form_owner == "foreign")
		if p == null:
			_check(false, "Generated title refusal fixture must boot")
			return
		var deadline := Time.get_ticks_msec() + 1000
		var witnessed := false
		while Time.get_ticks_msec() < deadline:
			await process_frame
			var snapshot := ENTIS_COMPARE._title_action_snapshot(p)
			if snapshot.get("reason", "") != reason:
				continue
			var vm: Variant = p.vm
			var expected_frame: Variant = vm.call_stack[-1] if form_owner == "foreign" else vm.call_stack[-2]
			if vm.front_native_modal_frame() != expected_frame or not expected_frame.has_native_command_poll:
				continue
			witnessed = true
			break
		var stale := prior.duplicate(true)
		_check(witnessed and ENTIS_COMPARE.observe_title_actions(p).is_empty() and stale.get("spent") == false
			and ENTIS_COMPARE.submit_title_action(p, stale, "config").is_empty()
			and stale.get("spent") == true and p.host.pending_command_count() == 0,
			"A different live modal or no supported target refuses even a prior offer without sending input")
		launcher.stop_game()


# A real generated modal reaches the profile's typed Config return site,
# with synthetic controls. Only the existing title operation is ever sent.
func _exercise_modal_catalog(launcher: UrgalLauncher, game: String, path: String, projected: bool) -> void:
	_write_discovery_fixture(path, false, "title", true)
	var p: Variant = _boot_discovery(launcher, game, false)
	if p == null:
		_check(false, "Generated successor catalog fixture must boot")
		return
	var trace := UrgalRuntimeTrace.new()
	var trace_path := game.path_join("catalog-trace.jsonl")
	trace._file = FileAccess.open(trace_path, FileAccess.WRITE)
	p._runtime_trace = trace

	var vm := p.vm as CSX_VM
	var window := vm.native_ui_host_window()
	var config := vm.data_by_name["config"] as CSX_HOST.HostSprite
	var first := _discovery_sprite(vm, Vector2i(64, 0), Color.SEA_GREEN, "GENERATED_COMMAND") as CSX_HOST.HostSprite
	var second := _discovery_sprite(vm, Vector2i(140, 0), Color.ROYAL_BLUE, "GENERATED_COMMAND") as CSX_HOST.HostSprite
	second.full_btn_id = "generated/other"
	var disabled := _discovery_sprite(vm, Vector2i(218, 0), Color.RED, "GENERATED_DISABLED") as CSX_HOST.HostSprite
	disabled.enable(false)
	var hidden := _discovery_sprite(vm, Vector2i(296, 0), Color.RED, "GENERATED_HIDDEN") as CSX_HOST.HostSprite
	hidden.is_visible = false
	var outside := _discovery_sprite(vm, Vector2i(930, 0), Color.RED, "GENERATED_OFFSCREEN") as CSX_HOST.HostSprite
	var anonymous := _discovery_sprite(vm, Vector2i(374, 0), Color.RED, "GENERATED_EMPTY") as CSX_HOST.HostSprite
	anonymous.btn_id = ""
	if not projected:
		first.enable(false)
		second.enable(false)
	for child: CSX_HOST.HostSprite in [first, second, disabled, hidden, outside, anonymous]:
		config.add_sprite(1, child)

	var title := await _wait_discovery_offer(p)
	_check(not title.is_empty() and ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(),
		"Title projection is not a successor catalog checkpoint")
	var result := await ENTIS_COMPARE._authored_title_action(launcher, p, title, "config")
	var expected := "observed" if projected else "unverified"
	_check(result == {"kind": "action", "accepted": "config", "scene": "config", "successor_catalog": expected},
		"The owned action keeps typed Config readiness; its same-frame catalog is only a fixed enum")
	var lease := ENTIS_COMPARE.arm_modal_catalog(p, "config")
	_check(not lease.is_empty() and p.host.pending_command_count() == 0
		and (vm.data_by_name["receipt"] as CSX_HOST.HostWndSpriteCmd).fields.get("strID") == "ID_CONFIG",
		"The actual Config poll is ready without submitting a modal command")
	if not lease.is_empty():
		var catalog := ENTIS_COMPARE.read_modal_catalog(p, lease)
		if projected:
			_check(catalog == {"scene": "config", "commands": [["GENERATED_COMMAND", ""], ["GENERATED_COMMAND", "generated/other"]]},
				"Projected Config provides the two qualified aliases, not disabled, hidden, unbound or offscreen controls")
			_exercise_catalog_refusals(p, vm, window, first, second)
		else:
			_check(catalog.is_empty(), "Ready Config without eligible controls is not an observed catalog")
		_check(ENTIS_COMPARE.read_modal_catalog(p, lease).is_empty(), "The same catalog cannot be read twice")
	trace.finish()
	DirAccess.remove_absolute(trace_path)
	launcher.stop_game()
	if failures == 0:
		print("PASS generated Entis Config catalog: actual published modal, two qualified projected aliases, no modal input"
			if projected else "PASS generated Entis Config catalog: ready modal with unverified successor, no modal input")


func _exercise_catalog_refusals(p: Variant, vm: CSX_VM, window: CSX_HOST.HostWindow,
		first: CSX_HOST.HostSprite, second: CSX_HOST.HostSprite) -> void:
	var read := func() -> Dictionary: return ENTIS_COMPARE.read_modal_catalog(p, ENTIS_COMPARE.arm_modal_catalog(p, "config"))
	var modal := vm.call_stack[-2]
	var poll := vm.call_stack[-1]
	var alive := read.call() as Dictionary
	_check(alive.get("commands", []).size() == 2 and ENTIS_COMPARE.arm_modal_catalog(p, "load").is_empty(),
		"A live Config modal cannot satisfy a Load checkpoint")
	poll.return_ip += 1
	_check(ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(), "A lookalike poll is not the typed continuation")
	poll.return_ip -= 1
	var wrapper := p.host_sprite_controls.get(first.get_instance_id()) as Control
	modal.has_native_command_poll = false
	_check(wrapper != null and wrapper.is_visible_in_tree() and ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(),
		"A rendered form that has not polled cannot declare native actions")
	modal.has_native_command_poll = true

	var other := _discovery_sprite(vm, Vector2i(452, 0), Color.RED, "GENERATED_FOREIGN_ROOT") as CSX_HOST.HostSprite
	window.add_sprite(2, other)
	p._sync_host_window_canvas()
	_check(read.call() == alive, "A foreign projected root is not part of Config's inventory")
	var previous_form := poll.authored_form_ref
	poll.authored_form_ref = weakref(other)
	_check(vm.front_native_modal_frame() == poll and ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(),
		"An active foreign frame defeats even an exact Config poll")
	poll.authored_form_ref = previous_form
	window.detach_sprite(other)
	p._sync_host_window_canvas()

	second.full_btn_id = ""
	_check((read.call() as Dictionary).is_empty(), "One unqualified native alias cannot name two eligible projected controls")
	first.enable(false)
	second.enable(false)
	_check((read.call() as Dictionary).is_empty(), "An empty eligible catalog is unverified, not terminal")
	first.enable(true)
	second.enable(true)
	second.full_btn_id = "generated/other"
	var stale := ENTIS_COMPARE.arm_modal_catalog(p, "config")
	p.host.begin_command_scope("generated-retire-catalog")
	_check(not stale.is_empty() and ENTIS_COMPARE.read_modal_catalog(p, stale).is_empty() and stale.spent \
		and (read.call() as Dictionary).is_empty() and p.host.pending_command_count() == 0 \
		and (vm.data_by_name["receipt"] as CSX_HOST.HostWndSpriteCmd).fields.get("strID") == "ID_CONFIG",
		"Retired scope consumes the catalog lease without submitting any modal command")


# Host-side fixture, not additional CSX bytecode. Use the live player's own
# VM factories, projection and command queue; do not replace its host or VM.
func _exercise_choice(player: Variant, filename: String) -> bool:
	var vm: Variant = player.vm
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	var sprite: Variant = vm.create_object("Sprite")
	sprite.create_sprite(0x04000001, 64, 64)
	sprite.position = Vector2i(16, 16)
	sprite.is_visible = true
	sprite.is_button = true
	sprite.btn_id = "SYNTHETIC_RIGHT"
	sprite.image.fill(Color.CORNFLOWER_BLUE)
	sprite.btn_normal_img = sprite.image
	sprite.btn_normal_tex = ImageTexture.create_from_image(sprite.image)
	sprite.texture = sprite.btn_normal_tex
	window.add_sprite(1, sprite)
	var cmd: Variant = vm.create_object("Command")
	_check(vm._dispatch_window_method(window, "GetCommand", [cmd, 0]) == 0, "New window must have no input")
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper else null
	if button == null or not player.is_ancestor_of(button):
		_check(false, "Player did not own the projected button")
		return false
	var bitmap: Variant = window.readback_bitmap().image
	_check(bitmap != null and bitmap.get_pixel(32, 32).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32() \
		and bitmap.get_pixel(0, 0).a == 0 and button.texture_normal == sprite.texture, "Wrong native window image")
	_check(button.is_visible_in_tree() and not button.disabled, "Projected choice must be interactive")
	var commits: Array[int] = []
	var typed: Variant = vm.create_object("WndSpriteCmd")
	var observed_outputs: Array[Object] = []
	var note := func(_window: int, seq: int, _sprite: int, output: Object) -> void:
		commits.append(seq)
		observed_outputs.append(output)
	player.host.native_command_consumed.connect(note)
	var tap := func() -> void:
		for pressed: bool in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			event.position = button.get_global_rect().get_center()
			root.push_input(event, true)
	tap.call()
	_check(player.host.pending_command_count() == 1, "Click must generate one command")
	_check(vm._dispatch_window_method(window, "GetCommand", [typed, 0, 0]) == 1 \
		and typed.fields.get("strID") == sprite.btn_id \
		and player.host.pending_command_count() == 1 and commits.is_empty(), "Typed peek copies but does not consume")
	window.flush_command_queue()
	_check(player.host.pending_command_count() == 0 and commits.is_empty(), "Flush is not consumption")
	for fallback: Variant in [vm.create_object("Window"), CommandFieldBag.new()]:
		tap.call()
		_check(vm._dispatch_window_method(window, "GetCommand", [fallback, 0]) == 1 \
			and fallback.fields.get("strID") == sprite.btn_id and commits.is_empty(),
			"A plain Window or field bag retains the old copy-back but does not emit a typed receipt")
		vm._dispatch_window_method(window, "GetCommand", [typed, 0])
	tap.call()
	var native_pending: Dictionary = player.host.peek_command_for_window(window.get_instance_id())
	_check(vm._dispatch_window_method(window, "GetCommand", [typed, 0]) == 1 \
		and ENTIS_COMPARE._matches_title_command_fields(typed.fields, native_pending) \
		and player.host.pending_command_count() == 0 and commits == [native_pending.get("sequence")] \
		and observed_outputs == [typed], "Native typed receipt names the exact post-copy-back WndSpriteCmd")
	vm._dispatch_window_method(window, "GetCommand", [typed, 0])
	tap.call()
	var pending: Dictionary = player.host.peek_command_for_window(window.get_instance_id())
	_check(vm._dispatch_window_method(window, "GetCommand", [cmd, 0]) == 1 \
		and cmd.get_field("strID") == sprite.btn_id and player.host.pending_command_count() == 0 \
		and commits == [native_pending.get("sequence"), pending.get("sequence")] \
		and observed_outputs == [typed, cmd], "Previously typed CsxInstance receipts are unchanged")
	player.host.native_command_consumed.disconnect(note)
	return player.host.save_object_file(filename, cmd, {"ok": true, "has_image": false})


# Generated stereo PCM: music occupies the left lane, the separate SE the right.
# No MIO decode, authored game data, or hardware playback is assumed here.
func _test_sound(vm: Variant, name: String, channel: String, left: bool) -> Variant:
	var sound: Variant = vm.create_object("Resource")
	sound.name = name
	sound.audio_channel = channel
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = roundi(AudioServer.get_mix_rate())
	stream.stereo = true
	var pcm := PackedByteArray()
	pcm.resize(4096 * 4)
	for i in 4096:
		pcm.encode_s16(i * 4 + (0 if left else 2), roundi(sin(TAU * i / 64.0) * 9830.0))
	stream.data = pcm
	sound.audio_stream = stream
	return sound


func _gain_curve(from: Vector2, to: Vector2) -> CSX_VM.CsxInstance:
	var curve := CSX_VM.CsxInstance.new("Bezier2D")
	var points: Array = []
	for i in 4:
		var point := CSX_VM.CsxInstance.new("Point")
		var value := from.lerp(to, i / 3.0)
		point.set_field("x", value.x)
		point.set_field("y", value.y)
		points.append(point)
	curve.set_field("parent", points)
	return curve


func _expect_pcm(capture: AudioEffectCapture, expected: Vector2, stage: String) -> void:
	capture.clear_buffer()
	var limit := Time.get_ticks_msec() + 2000
	while not capture.can_get_buffer(8192) and Time.get_ticks_msec() < limit:
		await process_frame
	if not capture.can_get_buffer(8192):
		_check(false, stage + ": mixer did not deliver fresh PCM")
		return
	# Discard the initial buffer so an AudioServer volume ramp cannot masquerade
	# as the settled gain. Normalize RMS back to the sinusoid's peak amplitude.
	var frames := capture.get_buffer(8192)
	var squares := Vector2.ZERO
	for i in range(4096, frames.size()):
		squares += frames[i] * frames[i]
	var observed := Vector2(sqrt(squares.x / 2048.0), sqrt(squares.y / 2048.0))
	var delta := (observed - expected).abs()
	_check(delta.x < 0.007 and delta.y < 0.007,
		"%s: observed mixed PCM %s, expected %s" % [stage, observed, expected])


func _exercise_bgm_rail(player: Variant) -> void:
	var start_failures := failures
	var vm: Variant = player.vm
	var host: Variant = player.host
	var window: Variant = vm.native_ui_host_window()
	if window == null:
		_check(false, "Missing owned window for generated Entis BGM rail")
		return
	var rail: Variant = vm.create_object("Sprite")
	rail.create_sprite(0x04000001, 216, 20)
	rail.position = Vector2i(96, 40)
	rail.is_visible = true
	var track := Image.create(216, 20, false, Image.FORMAT_RGBA8)
	var thumb := Image.create(12, 20, false, Image.FORMAT_RGBA8)
	track.fill(Color.DARK_BLUE)
	thumb.fill(Color.GOLD)
	rail.fields.merge({"control_type": "scroll_bar", "form_item_id": "ID_VOL_BGM",
		"scroll_axis": "horz", "scroll_horz_range": 256, "scroll_horz_pos": 192,
		"scroll_normal_column": ImageTexture.create_from_image(track),
		"scroll_normal_bar": ImageTexture.create_from_image(thumb)}, true)
	window.add_sprite(2, rail)
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls.get(rail.get_instance_id())
	var slider := wrapper.get_node_or_null("NativeScroll") as Slider if wrapper else null
	if slider == null or not slider.is_visible_in_tree() or not slider.editable:
		_check(false, "Generated owned Entis rail was not projected for pointer input")
		return

	# This fixture replaces only the proprietary Config form/handler. The
	# projected pointer, scoped Window.GetCommand and CSX Resource dispatch
	# belong to production. Freeze VM/scene ticks to step just the envelope.
	player.set_process(false)
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 0.5
	var effect := AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0, capture)
	var old: Variant = _test_sound(vm, "BGM_Fixture.mio", "bgm", true)
	var bgm: Variant = _test_sound(vm, old.name, "bgm", true)
	var se: Variant = _test_sound(vm, "SE_Fixture.mio", "se", false)
	_check(vm._dispatch_resource_method(old, "SetTotalVolume", [0, 0.5]) == 0, "Music category gain")
	_check(vm._dispatch_resource_method(se, "SetTotalVolume", [1, 0.75]) == 0, "Sound category gain")
	_check(se.play_from(0, -1, true, -1, 1) == 1 and vm._dispatch_resource_method(old, "Play", [-1, 0]) == 0,
		"Generated BGM and SE started on their own hosted players")
	var fade := _gain_curve(Vector2(0.75, 0.75), Vector2(0.25, 0.25))
	_check(vm._dispatch_resource_method(old, "SetVolumeEnvelope", [fade, 1000]) == 0, "Live BGM envelope armed")
	host.advance_audio_envelopes(0.5)
	await _expect_pcm(capture, Vector2(0.075, 0.225), "Owning BGM envelope is audible")

	_check(vm._dispatch_resource_method(bgm, "SetVolume", [0.75, 0.75]) == 0 \
		and vm._dispatch_resource_method(bgm, "Play", [-1, 0]) == 0, "Same-name replacement takes ownership")
	var playback: AudioStreamPlayback = host.bgm_player.get_stream_playback()
	_check(bgm.is_playback_active() and not old.is_playback_active() and playback != null, "Retired BGM is no longer the owner")
	host.advance_audio_envelopes(0.5)
	await _expect_pcm(capture, Vector2(0.1125, 0.225), "Retired BGM envelope cannot change the replacement")
	_check(vm._dispatch_resource_method(old, "SetVolume", [0.125, 0.125]) == 0 \
		and old.volume_left == 0.125, "Retired BGM still stores its own requested gain")
	await _expect_pcm(capture, Vector2(0.1125, 0.225), "Retired BGM SetVolume cannot change the replacement")

	var half := slider.get_theme_icon("grabber").get_width() / 2.0
	var target := Vector2(half + (slider.size.x - half * 2.0) * 0.25, slider.size.y / 2.0)
	for pressed in [true, false]:
		var edge := InputEventMouseButton.new()
		edge.button_index = MOUSE_BUTTON_LEFT
		edge.pressed = pressed
		edge.position = slider.get_global_transform() * target
		root.push_input(edge, true)
	var command: Variant = vm.create_object("Command")
	var pending: Dictionary = host.peek_last_command_for_window(window.get_instance_id())
	var delivered: int = vm._dispatch_window_method(window, "GetCommand", [command, 0])
	var position := int(command.get_field("nParameter"))
	_check(delivered == 1 and command.get_field("strID") == "ID_VOL_BGM" and command.get_field("nNotification") == 4 \
		and pending.get("source_sprite_id") == rail.get_instance_id() and absi(position - 64) <= 2 \
		and position == int(slider.value) and host.pending_command_count() == 0,
		"Viewport rail click delivered its own native command and projected value")
	# Stand-in for the game's Config handler; it uses the real SetVolume dispatch.
	var gain := position / 256.0
	_check(vm._dispatch_resource_method(bgm, "SetVolume", [gain, gain]) == 0, "Current Sound.SetVolume applied the rail command")
	await _expect_pcm(capture, Vector2(0.15 * gain, 0.225), "Rail changes only the current BGM's mixed samples")

	var split := _gain_curve(Vector2(0.125, 0.875), Vector2(0.625, 0.75))
	_check(vm._dispatch_resource_method(old, "SetVolumeEnvelope", [split, 0]) == 0 \
		and host.bgm_player.get_stream_playback() == playback and not host.bgm_player.get_meta("csx_dual_channel", false),
		"Retired asymmetric envelope cannot split or restart the replacement")
	await _expect_pcm(capture, Vector2(0.15 * gain, 0.225), "Retired asymmetric request leaves both mixed lanes intact")
	AudioServer.remove_bus_effect(0, effect)
	bgm.stop()
	se.stop()
	old.release()
	window.detach_sprite(rail)
	vm._dispatch_window_method(window, "GetCommand", [command, 0])
	player._sync_host_window_canvas()
	player.set_process(true)
	if failures == start_failures:
		print("PASS hosted Entis BGM rail: step %d, five fresh PCM windows and same-name playback ownership" % position)


func _exercise_continue_load_classifier(player: Variant) -> void:
	var title := CSX_VM.StackFrame.new("Title", 0x25196)
	var poll := CSX_VM.StackFrame.new("GetCommand", 0x33cba)
	var operation := CSX_VM.CsxInstance.new("LoadSaveWindow")
	operation.set_field("fLoad", -1)
	var modal := CSX_VM.StackFrame.new("LoadSaveWindow::run", 0x27233, operation)
	_check(player._is_continue_load_poll([title, modal, poll]), "Continue Load poll must qualify")
	operation.set_field("fLoad", 0)
	_check(not player._is_continue_load_poll([title, modal, poll]), "Save mode is not Continue Load")
	operation.set_field("fLoad", -1)
	modal.return_ip = 0x1a0b4
	var story := CSX_VM.StackFrame.new("AdvScreen::callLoadSave", 0x15d00)
	_check(not player._is_continue_load_poll([title, story, modal, poll]),
		"Story Save/Load cannot reuse Title provenance")
	modal.return_ip = 0x27233
	poll.return_ip = 0x37622
	_check(not player._is_continue_load_poll([title, modal, poll]), "A different poll cannot qualify")


func _exercise_new_game_trace(player: Variant, path: String) -> void:
	var vm: Variant = player.vm
	var saved_frames: Array = vm.call_stack.duplicate()
	var saved_trace: Variant = player._runtime_trace
	var saved_title: bool = player._runtime_trace_title
	var saved_story: bool = player._runtime_trace_story
	var trace := UrgalRuntimeTrace.new()
	trace._file = FileAccess.open(path, FileAccess.WRITE)
	_check(trace._file != null, "Could not open synthetic Entis trace")
	player._runtime_trace = trace
	player._runtime_trace_title = false
	player._runtime_trace_story = false
	var fresh := CSX_VM.StackFrame.new("ScenarioLoop", 0x251eb)
	fresh.add_local("func", "00_Z000")
	vm.call_stack.assign([fresh])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "New game before title is not a route")
	player._runtime_trace_title = true
	var continued := CSX_VM.StackFrame.new("ScenarioLoop", 0x2525f)
	continued.add_local("func", "00_Z000")
	vm.call_stack.assign([continued])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "Continue to the exact same scene is not New Game")
	fresh.set_local("func", "00_Z005")
	vm.call_stack.assign([fresh])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "The right call site alone is not the authored first scenario")
	fresh.set_local("func", "00_Z000")
	player._note_runtime_trace_story()
	player._note_runtime_trace_story()
	trace.finish()
	var records := FileAccess.get_file_as_string(path).split("\n", false)
	_check(player._runtime_trace_story and records.size() == 2,
		"Only one committed New Game entry and one terminal record are allowed")
	if records.size() == 2:
		var entry = JSON.parse_string(records[0])
		_check(entry is Dictionary and entry.get("event") == "scene.entered"
			and entry.get("fields") == {"scene": "00_Z000"}, "Wrong New Game entry")
	vm.call_stack.assign(saved_frames)
	player._runtime_trace = saved_trace
	player._runtime_trace_title = saved_title
	player._runtime_trace_story = saved_story
	DirAccess.remove_absolute(path)


func _exercise_first_dialogue_trace(player: Variant, path: String) -> void:
	var vm: Variant = player.vm
	var host: Variant = player.host
	var saved_frames: Array = vm.call_stack.duplicate()
	var saved_ip: int = vm.ip
	var saved_sleep: int = vm.cooperative_sleep_deadline_usec
	var saved_yield: bool = vm.cooperative_yield_requested
	var saved_trace: Variant = player._runtime_trace
	var saved_story: bool = player._runtime_trace_story
	var trace := UrgalRuntimeTrace.new()
	trace._file = FileAccess.open(path, FileAccess.WRITE)
	player._runtime_trace = trace
	player._runtime_trace_story = true
	player.set_process(false)

	var scenario := CSX_VM.StackFrame.new("ScenarioLoop", 0x251eb)
	scenario.add_local("func", "00_Z000")
	var script_frame := CSX_VM.StackFrame.new("sc00_Z000", 0x91ff)
	var hit := CSX_VM.StackFrame.new("Hitret", 0xbb55aa)
	var screen := CSX_VM.CsxInstance.new("AdvScreen")
	var message := CSX_VM.CsxInstance.new("MessageFrame")
	var sprite: Variant = vm.create_object("MessageSprite")
	_check(sprite.create_message(120, 28) == 1, "Fixture message sprite must be initialized")
	var saved_vars: Array = vm.data_vars.duplicate()
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	sprite.is_visible = true
	window.add_sprite(1, sprite)
	sprite.output_message("ABC")
	screen.set_field("msgFrame", message)
	message.set_field("msprMess", sprite)
	message.set_field("isShowBlinkHit", 0)
	var advance := CSX_VM.StackFrame.new("AdvScreen::hitret", 0x28345, screen)
	vm.call_stack.assign([scenario, script_frame, hit, advance])
	vm.cooperative_sleep_deadline_usec = 0
	vm.cooperative_yield_requested = false
	host.is_waiting_input = true
	sprite.message_pending = true
	host.active_messages[sprite.get_instance_id()] = weakref(sprite)

	vm.ip = 0x14c54
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "Broad tracing must not opt into the first dialogue profile")
	trace._events = PackedStringArray(["dialogue.ready"])
	vm.ip = 0x14c7f
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "A call to GetCommand is not the parked VM boundary")
	vm.ip = 0x14c54
	hit.return_ip = 0xbb55ab
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "Wrong authored Hitret cannot arm the profile")
	hit.return_ip = 0xbb55aa
	player._note_runtime_trace_dialogue()
	_check(not player._dialogue_owner.is_empty() and not player._runtime_trace_dialogue,
		"Same PC and wait flag while revelation pending must only arm the profile")

	sprite.message_pending = false
	host.active_messages.clear()
	message.set_field("isShowBlinkHit", -1)
	vm._story_idle_poll_frame = weakref(advance)
	vm._story_idle_reveal_revision = host.message_reveal_revision
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "An old prompt without a new completed reveal cannot settle")
	host.message_reveal_revision += 1
	vm._story_idle_reveal_revision = host.message_reveal_revision
	host.advance_requested = true
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_retired and not player._runtime_trace_dialogue,
		"Later input invalidates the passive first-wait witness")

	# A fresh observation profile receives the same genuine two phases.
	player._dialogue_owner.clear()
	player._dialogue_retired = false
	message.set_field("isShowBlinkHit", 0)
	sprite.message_pending = true
	host.advance_requested = false
	host.active_messages[sprite.get_instance_id()] = weakref(sprite)
	player._note_runtime_trace_dialogue()
	sprite.message_pending = false
	host.active_messages.clear()
	host.message_reveal_revision += 1
	vm._story_idle_reveal_revision = host.message_reveal_revision
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "Completed reveal without the authored prompt is not ready")
	message.set_field("isShowBlinkHit", -1)
	vm.cooperative_yield_requested = true
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "A cooperative/time wait is not a parked manual wait")
	vm.cooperative_yield_requested = false
	player._note_runtime_trace_dialogue()
	player._note_runtime_trace_dialogue()
	_check(not player._runtime_trace_dialogue, "Two samples in one frame do not show parked VM")
	await process_frame
	player._note_runtime_trace_dialogue()
	player._note_runtime_trace_dialogue()
	trace.finish()
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	_check(player._runtime_trace_dialogue and lines.size() == 2, "One logical event and one end record required")
	if lines.size() == 2:
		var event = JSON.parse_string(lines[0])
		_check(event is Dictionary and event.get("event") == "dialogue.ready" \
			and event.get("fields") == {"scene": "00_Z000", "wait": "first_user_advance"}, "Wrong receipt")
	_check(ENTIS_COMPARE.first_page_cpu(player) == "ink_present", "Owned body must yield real CPU glyph ink")
	sprite.message_style = {"text": {"transparency": "256"}}
	_check(player._runtime_trace_dialogue and ENTIS_COMPARE.first_page_cpu(player) == "no_ink",
		"Suppressing ink must not erase the independent logical receipt")
	window.detach_sprite(sprite)
	_check(ENTIS_COMPARE.first_page_cpu(player) == "unverified", "Detached glyph receiver is not evidence")
	vm.data_vars.assign(saved_vars)
	vm.call_stack.assign(saved_frames)
	vm.ip = saved_ip
	vm.cooperative_sleep_deadline_usec = saved_sleep
	vm.cooperative_yield_requested = saved_yield
	vm._story_idle_poll_frame = null
	vm._story_idle_reveal_revision = -1
	host.is_waiting_input = false
	host.message_reveal_revision = 0
	player._runtime_trace = saved_trace
	player._runtime_trace_story = saved_story
	player.set_process(true)
	DirAccess.remove_absolute(path)


func _run() -> void:
	var game := OS.get_cache_dir().path_join("entis-frame-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(1)
		return
	var path := system.path_join("yosuga.csx")
	_write_fixture(path)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	await process_frame
	var choose := launcher.get_node_or_null("VBox/ChooseFolder") as Button
	if choose == null or not choose.is_visible_in_tree() or choose.disabled:
		push_error("No interactive launch path without --game-dir")
		quit(1)
		return
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = choose.get_global_rect().get_center()
		root.push_input(click, true)
	var dialog := launcher.get_node_or_null("GameFolder") as FileDialog
	if dialog == null or not dialog.visible or dialog.file_mode != FileDialog.FILE_MODE_OPEN_DIR \
			or dialog.access != FileDialog.ACCESS_FILESYSTEM:
		push_error("Desktop chooser must allow directory selection")
		quit(1)
		return
	dialog.get_cancel_button().pressed.emit()
	await process_frame
	_check(not dialog.visible and launcher.active_engine == null, "Cancel must leave the launcher idle")
	choose.pressed.emit()
	var empty := game.path_join("empty")
	DirAccess.make_dir_absolute(empty)
	dialog.current_dir = empty
	dialog.get_ok_button().pressed.emit()
	_check(not dialog.visible and launcher.active_engine == null and choose.is_visible_in_tree() \
		and launcher.status_label.text.contains("No matching engine"), "Invalid directory must allow retry")
	# A user can select the system directory containing the entry script.
	# Loading main alone is insufficient if sibling assets are then invisible.
	var loose_path := game.path_join("fixture.txt")
	var loose := FileAccess.open(loose_path, FileAccess.WRITE)
	loose.store_string("sibling")
	loose.close()
	choose.pressed.emit()
	dialog.current_dir = system
	dialog.get_ok_button().pressed.emit()
	_check(not dialog.visible and launcher.active_player != null and not choose.is_visible_in_tree(),
		"Selected system folder failed to launch")
	if launcher.active_player != null:
		var selected: Variant = launcher.active_player
		_check(selected.csx_script_path == path and selected.host.find_loose_game_resource("fixture.txt") == loose_path,
			"Hosted CSX lost sibling resources after selecting the system folder")
		_check(launcher.vfs.read_bytes("fixture.txt").get_string_from_utf8() == "sibling" and launcher.vfs.exists("system/yosuga.csx"),
			"Launcher VFS must share the selected game's root")
		launcher.stop_game()
		var expected_install := UrgalSaveSandbox.installation_id("entis_gls", "entis_gls_title", game)
		_check(launcher.save_sandbox.game_id == expected_install
			and UrgalSaveSandbox.installation_id("entis_gls", "entis_gls_title", game.path_join("other")) != expected_install,
			"Selecting system/ must share the real installation, but other roots must not")
	DirAccess.remove_absolute(loose_path)
	var result := launcher.boot_game_dir(game)
	if not result.get("ok", false) or result.get("engine_id") != "entis_gls":
		push_error("Entis launch failed: %s" % result)
		quit(1)
		return
	var engine := launcher.active_engine as UrgalEntisGlsEngine
	var player: Variant = engine.get_player()
	if player == null:
		push_error("Detection is not execution: no hosted player")
		quit(1)
		return
	_check(launcher.active_player == player and player.get_parent() == launcher, "Launcher must host exactly one player")
	_check(engine.attach_player(launcher) == ERR_ALREADY_IN_USE, "Reject a second VM")
	var initial := engine.get_runtime_status()
	_check(player.vm != null and player.vm.executed_instructions == 2, "Expected two real prologue operations")
	if FileAccess.file_exists("res://engines/entis_gls/generated/tools/yzk_codec.gdextension"):
		_check(initial.has_yzk_codec and ClassDB.class_has_method("YzkCodec", "decode_eri"), "Missing real Entis codec")
	_check(initial.player_attached and not initial.running and initial.vm_executed == 0, "Attachment alone cannot count as execution")
	for i in 5:
		await process_frame
		if engine.get_runtime_status().running:
			break
	var status := engine.get_runtime_status()
	_check(status.running and status.vm_executed == 4, "The scheduler must enter main and reach Sleep: %s" % status)
	if player.vm != null:
		_check(player.host == player.vm.host and player.csx_script_path == path, "Wrong VM host or file")
		_check(player.vm.ip == 51 and player.vm.eval_stack == [73, 0] and player.vm.cooperative_yield_requested, "Missing authored wait")
		_check(player.host.save_dir == launcher.save_sandbox.get_game_dir(), "Save directory must be isolated")
		await process_frame
		_check(player.vm.executed_instructions == 6 and player.vm.ip == 51, "Sleeping VM must not advance")
	var filename := game.get_file() + ".json"
	var save_path := ProjectSettings.globalize_path(str(player.host.get_save_path(filename)))
	if FileAccess.file_exists(save_path) or FileAccess.file_exists(save_path + ".bak"):
		push_error("Refusing to overwrite an existing save")
		quit(1)
		return
	_exercise_continue_load_classifier(player)
	_exercise_new_game_trace(player, game.path_join("new_game_trace.jsonl"))
	await _exercise_first_dialogue_trace(player, game.path_join("first_dialogue_trace.jsonl"))
	var saved := _exercise_choice(player, filename)
	await _exercise_bgm_rail(player)
	_check(player.vm.ip == 51 and player.vm.executed_instructions == 6, "Host input must not double-step the VM")
	_check(saved, "Failed to save selected command")
	var bad := FileAccess.open(path, FileAccess.WRITE)
	bad.store_string("not a Cotopha file")
	bad.close()
	var rejected := launcher.boot_game_dir(game)
	_check(not rejected.ok and launcher.active_player == player, "Bad CSX must not replace a running game")
	DirAccess.remove_absolute(path)
	var missing := launcher.boot_game_dir(game)
	_check(not missing.ok and launcher.active_player == player, "Failed replacement must retain the current player")
	launcher.stop_game()
	_check(not engine.is_booted and engine.get_player() == null and player.runtime_shutdown, "Detached VM must terminate")
	if saved:
		_write_fixture(path)
		var next := launcher.boot_game_dir(game)
		_check(next.ok and launcher.active_player != player, "Relaunch requires a fresh session")
		if next.ok:
			var fresh: Variant = launcher.active_player
			_check(fresh.host.pending_command_count() == 0 and fresh.vm.native_ui_host_window() == null,
				"Previous window or input leaked into the new session")
			var loaded: Variant = fresh.vm.create_object("Command")
			_check(fresh.host.load_object_file(filename, loaded, fresh.vm) and loaded.get_field("strID") == "SYNTHETIC_RIGHT",
				"Fresh player failed to restore choice")
			launcher.stop_game()
		_check(DirAccess.remove_absolute(save_path) == OK, "Synthetic save not cleaned up")
		DirAccess.remove_absolute(path)
	# Normal return from main must retire this player, not quit Urgal.
	_write_fixture(path, true)
	var short_game := launcher.boot_game_dir(game)
	_check(short_game.ok, "Short application failed to start")
	var completed := launcher.active_engine
	for i in 8:
		await process_frame
		if launcher.active_engine == null:
			break
	_check(completed != null and not completed.is_booted and launcher.active_player == null \
		and launcher.active_engine == null and launcher.get_node("VBox").visible, "Return from main must restore chooser")
	_write_fixture(path)
	choose.pressed.emit()
	dialog.current_dir = game
	dialog.get_ok_button().pressed.emit()
	_check(launcher.active_player != null, "Could not launch after main returned")
	await process_frame
	await process_frame
	_check(launcher.active_engine != null and launcher.active_engine.get_runtime_status().running, "New session did not run")
	launcher.stop_game()
	await _exercise_title_discovery(launcher, game, path)
	await _exercise_modal_catalog(launcher, game, path, true)
	await _exercise_modal_catalog(launcher, game, path, false)
	DirAccess.remove_absolute(path)
	launcher.free()
	DirAccess.remove_absolute(empty)
	DirAccess.remove_absolute(system)
	DirAccess.remove_absolute(game)
	if failures == 0:
		print("PASS hosted native window: bitmap, viewport click, command object save/relaunch")
		print("PASS entis_hosted_player: main, 4 instructions, PC 51, Sleep and teardown")
	quit(1 if failures else 0)
