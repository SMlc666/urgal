extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Ledger := preload("res://engines/kogado_hy/hy_authored_read_ledger.gd")
var failures := 0


class Art extends RefCounted:
	const IDLE := Color8(183, 43, 49)
	const FOCUS := Color8(255, 140, 32)
	const LATCHED := Color8(32, 192, 91)

	func has_entry(path: String) -> bool:
		return path == "MesSkip"

	func read_entry(path: String) -> PackedByteArray:
		if not has_entry(path):
			return PackedByteArray()
		var img := Image.create_empty(17, 119, false, Image.FORMAT_RGBA8)
		img.fill(LATCHED)
		img.fill_rect(Rect2i(0, 0, 17, 17), IDLE)
		img.fill_rect(Rect2i(0, 17, 17, 17), FOCUS)
		return img.save_png_to_buffer()


class Scripts extends RefCounted:
	var image := PackedByteArray()

	func has_entry(path: String) -> bool:
		return path == "scr0002"

	func read_entry(path: String) -> PackedByteArray:
		return image if has_entry(path) else PackedByteArray()


class InterferingFile extends "res://engines/kogado_hy/hy_authored_read_ledger.gd":
	var change_before_replace := false
	var checks := 0

	func _snapshot() -> Dictionary:
		if change_before_replace:
			checks += 1
			if checks == 2:
				var file := FileAccess.open(_profile.path_join(FILE), FileAccess.WRITE)
				file.store_buffer(PackedByteArray([9, 8, 7]))
				file.close()
		return super._snapshot()


func _initialize() -> void:
	call_deferred("_run")


func _check(value: bool, label: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: ", label)


func _script(tail := 0, guarded := false) -> PackedByteArray:
	# The first explicit click precedes two operands with identical spelling.
	var body := PackedByteArray([0x49, 0, 1, 0, 3, 0, 0, 0, 0x40, 0, 0x49, 0, 0x42, 0,
		1, 0, 4, 0, 0, 0, 0x40, 0, 0x49, 0, 15, 0])
	if guarded:
		# Add 4A before operand 3 and a real two-row 78 before operand 4.
		var with_choice := body.slice(0, 2)
		with_choice.append_array(PackedByteArray([1, 0, 1, 0, 0, 0, 0x4a, 0]))
		with_choice.append_array(body.slice(2, 14))
		for operand in [1, 2, 0, 0]:
			with_choice.append_array(PackedByteArray([1, 0, operand, 0, 0, 0]))
		with_choice.append_array(PackedByteArray([0x78, 0]))
		with_choice.append_array(body.slice(14))
		body = with_choice
	return _script_image(body, ["unused", "also unused", "Identical caption", "Identical caption"], tail)


func _script_image(body: PackedByteArray, words: Array[String], tail := 0) -> PackedByteArray:
	var name := "read".to_ascii_buffer()
	name.append(0)
	var img := PackedByteArray()
	img.resize(64)
	img.encode_u32(0, 0x31305253)
	img.encode_u32(8, 2)
	img.encode_u32(12, 0xf0123402)
	img.encode_u32(28, 52)
	img.encode_u32(32, 12 + name.size() + body.size())
	img.encode_u32(36, 1)
	img.encode_u32(52, 12 + name.size() + body.size())
	img.encode_u16(56, name.size())
	img.encode_u32(60, body.size())
	img.append_array(name)
	img.append_array(body)
	var table := img.size()
	img.encode_u32(40, table)
	for word in words:
		var raw := String(word).to_ascii_buffer()
		raw.append(0)
		var off := img.size()
		img.resize(off + 2)
		img.encode_u16(off, raw.size() + 2)
		img.append_array(raw)
	img.encode_u32(44, img.size() - table)
	img.encode_u32(48, words.size())
	img.append(tail) # Modified text ID namespace despite unchanged native header.
	return img


func _mouse(p: KogadoHyMainPlayer, logical: Vector2, down: bool) -> void:
	var rect := p.framebuffer.get_global_rect()
	var e := InputEventMouseButton.new()
	e.position = rect.position + logical * rect.size / Vector2(640, 480)
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	root.push_input(e, true)


func _click(p: KogadoHyMainPlayer, logical: Vector2) -> void:
	_mouse(p, logical, true)
	_mouse(p, logical, false)


func _ctrl(down: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_CTRL
	e.physical_keycode = KEY_CTRL
	e.location = KEY_LOCATION_LEFT
	e.pressed = down
	root.push_input(e, true)


func _begin(p: KogadoHyMainPlayer, img: PackedByteArray) -> SR01ScriptVM:
	var vm := SR01ScriptVM.new()
	_check(vm.load_script(img), "load synthetic authored script")
	vm.message_visible = true
	p.engine.vm = vm
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	p.avg_skip_mode = false
	p.avg_visible_chars = 0.0
	p._step_vm_until_pause()
	p._render_current_state()
	return vm


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "check-parent-lock":
		_check_parent_lock(args[1])
		quit(1 if failures else 0)
		return
	_gameplay()
	_persistence()
	print("Authored read skip/persistence failures=", failures)
	quit(1 if failures else 0)


func _gameplay() -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		_check(false, "isolated Godot viewport")
		return
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2(17, 21)
	p.framebuffer.size = Vector2(640, 480)
	p.vfs.mount_provider("SR", Art.new())
	p.config_state.text_speed = 100
	var img := _script()
	var sid := 2
	var sha := HySaveFormat.slot_digest(img)
	var key3 := Ledger.key_for(sha, sid, 3)
	var key4 := Ledger.key_for(sha, sid, 4)
	var skip := Vector2(583, 426)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	var legacy := HySaveFormat.build_srsys(p.engine.codec, [7], {0x34: true}, {sid: [[0, 40]]}, [1], {})
	_check(p.saves.write_bytes_atomic("SRSys.sav", legacy) == OK
		and p.system_data.load_from_sandbox(p.engine.codec, p.saves), "read native-shaped legacy fixture")
	var vm := _begin(p, img)
	_click(p, skip)
	_check(p.avg_skip_mode, "actual Skip pointer toggles")
	p._process(0.061)
	_check(vm.revealing_text and not p.avg_skip_mode and not vm.waiting_click,
		"first unread stops button at output despite numeric legacy matches")
	_check(not p.system_data.authored_reads.has_key(key3), "no mark on emit")
	p._process(0.031)
	_check(vm.revealing_text and not p.system_data.authored_reads.has_key(key3), "partial paint is unread")
	p._process(10)
	_check(vm.waiting_click and not vm.authored_text_was_read and p.system_data.authored_reads.has_key(key3),
		"completion marks author ID without relatching current encounter")
	_check(not p.system_data.authored_reads.has_key(key4), "duplicate visible spelling remains unread")

	vm = _begin(p, img)
	_click(p, skip)
	p._process(0.061)
	_check(vm.revealing_text and vm.authored_text_was_read and p.avg_skip_mode,
		"same authored line keeps latch on second visit")
	p._process(0.061)
	p._process(0.061)
	_check(vm.revealing_text and not p.avg_skip_mode and not p.system_data.authored_reads.has_key(key4),
		"read-only latch reaches next raw operand and stops")
	_ctrl(true)
	p._process(0.061)
	_check(vm.waiting_click and p.system_data.authored_reads.has_key(key4) and not p.avg_skip_mode,
		"Ctrl passes unread without selecting button")
	_ctrl(false)
	p._process(1)
	_check(vm.waiting_click and not p._skip_requested(), "Ctrl release stops subsequent wait")

	vm = _begin(p, _script(1))
	_click(p, skip)
	p._process(0.061)
	_check(vm.revealing_text and not p.avg_skip_mode, "changed exact image with same SR header/checksum fails closed")
	vm = _begin(p, _script(2))
	_click(p, skip)
	vm.novel_mode = true
	vm.message_visible = false
	p.advance_or_confirm()
	_check(vm.pending_novel_text != null and not vm.revealing_text, "Novel opens before queued output")
	for i in 9:
		p._process(1.0 / 30.0)
		if vm.revealing_text:
			break
	var deferred := Ledger.key_for(HySaveFormat.slot_digest(_script(2)), sid, 3)
	_check(vm.revealing_text and not p.avg_skip_mode and not p.system_data.authored_reads.has_key(deferred),
		"deferred output preserves raw key and doesn't mark at emission")
	_click(p, Vector2(310, 240))
	_check(vm.waiting_click and p.system_data.authored_reads.has_key(deferred), "actual click finishes deferred reveal then WAIT")

	var src := Scripts.new()
	src.image = _script(3)
	p.vfs.mount_provider("Script", src)
	var partial_key := Ledger.key_for(HySaveFormat.slot_digest(src.image), sid, 3)
	vm = _begin(p, src.image)
	p.advance_or_confirm()
	p._process(0.1)
	var visible := p.avg_visible_chars
	_check(vm.revealing_text and visible > 0.0 and not p.system_data.authored_reads.has_key(partial_key),
		"test setup paints only a prefix")
	_check(p.save_slot(0) == OK, "real portable slot saves the prefix")
	var slot := p.saves.read_bytes("SR00.sav")
	_check(slot.slice(0, 4).get_string_from_ascii() == "URHY" and p.load_slot(0)
		and p.engine.vm.revealing_text and p.avg_visible_chars == visible, "real slot restores the reveal and same prefix")
	p._process(10)
	_check(p.engine.vm.waiting_click and not p.system_data.authored_reads.has_key(partial_key),
		"resumed partial without proven raw operand doesn't guess even at logical completion")
	_check(p.saves.read_bytes("SR00.sav") == slot and p.saves.read_bytes("SRSys.sav") == legacy,
		"exact numbered save and SRSys bytes unchanged by read tracking")

	var instant_img := _script(4)
	var instant_key := Ledger.key_for(HySaveFormat.slot_digest(instant_img), sid, 3)
	p.config_state.text_speed = 0
	vm = _begin(p, instant_img)
	p.advance_or_confirm()
	_check(vm.revealing_text and p.avg_visible_chars == float(vm.message_buffer.length())
		and not p.system_data.authored_reads.has_key(instant_key), "instant output isn't marked at emit")
	p._process(0.001)
	_check(vm.waiting_click and p.system_data.authored_reads.has_key(instant_key)
		and not vm.authored_text_was_read, "instant release commits without relatching")
	var analysis_img := _script(5)
	var analysis := SR01ScriptVM.new()
	analysis.system_data = p.system_data
	_check(analysis.load_script(analysis_img) and analysis.run_steps(30, true) > 0
		and not p.system_data.authored_reads.has_key(Ledger.key_for(HySaveFormat.slot_digest(analysis_img), sid, 3)),
		"standalone offline analysis cannot create authored reads")
	_check(p.flush_authored_reads() == OK and p.saves.read_bytes("SRSys.sav") == legacy, "sidecar flush leaves SRSys byte-exact")
	var loaded := HySystemData.new()
	loaded.load_from_sandbox(null, p.saves)
	_check(loaded.authored_reads.has_key(key3) and loaded.authored_reads.has_key(key4)
		and loaded.authored_reads.has_key(deferred) and loaded.authored_reads.has_key(instant_key),
		"authored sidecar restores independently of a native codec")
	_skip_at_protected_text_and_choice(p)
	p.config_state.text_speed = 0
	var left := _authored_choice_fork(p, 0, 101, "Same choice")
	p.framebuffer.position += Vector2(14, 8)
	var right := _authored_choice_fork(p, 2, 202, "Gleiche Wahl")
	_check(left.slice(0, 3) == right.slice(0, 3) and left[3] != right[3],
		"same authored list structure despite distinct exact script images and translated captions")
	p.free()


func _choice_body() -> PackedByteArray:
	# PRINT operand 3; WAIT; slots 0 and 2 authored with equal captions.
	var body := PackedByteArray([1, 0, 3, 0, 0, 0, 0x40, 0, 0x49, 0])
	for cell in [1, 0, 2, 0]:
		body.append_array(PackedByteArray([1, 0, cell, 0, 0, 0]))
	body.append_array(PackedByteArray([0x78, 0, 8, 0, 0x2a, 0])) # SEL; DUP; SET_RET
	# JZ to the default branch, otherwise write var 1=202 then JMP past it.
	var branch := body.size()
	body.append_array(PackedByteArray([4, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 1, 0, 202, 0, 0, 0, 0x24, 0]))
	var join := body.size()
	body.append_array(PackedByteArray([3, 0, 0, 0, 0, 0]))
	body.encode_s32(branch + 2, body.size() - branch)
	body.append_array(PackedByteArray([1, 0, 1, 0, 0, 0, 1, 0, 101, 0, 0, 0, 0x24, 0]))
	body.encode_s32(join + 2, body.size() - join)
	body.append_array(PackedByteArray([1, 0, 4, 0, 0, 0, 0x40, 0, 0x49, 0, 15, 0])) # Shared visible successor.
	return body


func _authored_choice_fork(p: KogadoHyMainPlayer, slot: int, branch: int, caption: String) -> Array:
	var vm := _begin(p, _script_image(_choice_body(), [caption, caption, "Before choice", "Same visible successor"]))
	var paint: Array = []
	var submitted := func(projection: int, state: Dictionary) -> void:
		paint.assign([projection, state.duplicate(true)])
	var receipts: Array = []
	var committed := func(epoch: int, picked: int) -> void:
		receipts.append([epoch, picked, vm.stack.duplicate(), vm.waiting_choice, vm.ret_reg])
	vm.choice_wait_consumed.connect(committed)
	p.surface_renderer.avg_cpu_submitted.connect(submitted)

	var text_point := Vector2(p.surface_renderer.subwin_rect("MesText").get_center()) + Vector2(0.5, 0.5)
	var rows := p.surface_renderer._avg_panels()
	var choice_point := Vector2(rows._row(slot).get_center()) + Vector2(0.5, 0.5)
	var site := -1
	var operands := PackedInt64Array()
	for epoch in [1, 2]:
		p._process(0.2)
		p._render_current_state()
		_check(vm.waiting_click and vm.authored_choice_wait().is_empty(), "pre-choice WAIT")
		_click(p, text_point)
		var offer := vm.authored_choice_wait()
		site = int(offer.get("site", -1))
		operands = offer.get("operands", PackedInt64Array())
		var projection: int = p.framebuffer.submitted_input_projection
		_check(offer.get("epoch") == epoch and offer.get("script_id") == vm.script_id
			and site == vm.pc - 2 and offer.get("enabled_mask") == 5 and operands == PackedInt64Array([1, 0, 2, 0])
			and paint.size() == 2 and paint[0] == projection and paint[1].choices == vm.active_choices
			and paint[1].choices == PackedStringArray([caption, "", caption, ""]),
			"ordinary advance paints a fresh authored choice with stable numbered slots and a disabled hole")
		_click(p, Vector2(rows._row(1).get_center()) + Vector2(0.5, 0.5))
		_click(p, Vector2(20.5, 50.5))
		_check(receipts.size() == epoch - 1 and vm.authored_choice_wait() == offer and vm.stack.is_empty(),
			"disabled and background input do not commit or change the pending choice")

		_mouse(p, choice_point, true)
		_check(receipts.size() == epoch and receipts.back() == [epoch, slot, [slot], false, 0]
			and vm.authored_choice_wait().is_empty() and vm.ret_reg == slot and vm.vars[1] == branch,
			"ordinary mouse-down commits the exact VM slot once before the script takes its branch")
		var after_down := vm.pc
		_mouse(p, choice_point, false)
		_check(receipts.size() == epoch and vm.pc == after_down, "release does not discharge a second wait")
		p._process(0.2)
		p._render_current_state()
		_check(vm.waiting_click and paint.size() == 2 and paint[0] == p.framebuffer.submitted_input_projection
			and paint[0] > projection and paint[1].choices.is_empty()
			and paint[1].waiting_click and paint[1].message.ends_with("Same visible successor"),
			"fresh settled CPU frame after independently branching despite matching visible successor")
		if epoch == 1:
			vm.reset_execution()
			_check(vm.authored_choice_wait().is_empty(), "reset retires the pending authored occurrence")
			p._step_vm_until_pause() # The same site must obtain a new monotonic per-VM occurrence.
	print("Authored choice rows: slot=", slot, " branch=", vm.vars[1], " receipts=", receipts.size())
	vm.choice_wait_consumed.disconnect(committed)
	p.surface_renderer.avg_cpu_submitted.disconnect(submitted)
	return [vm.script_id, site, operands, vm.authored_image_sha]


func _skip_at_protected_text_and_choice(p: KogadoHyMainPlayer) -> void:
	p.config_state.text_speed = 100
	var img := _script(6, true)
	var sha := HySaveFormat.slot_digest(img)
	var first := Ledger.key_for(sha, 2, 3)
	var second := Ledger.key_for(sha, 2, 4)
	var ledger := p.system_data.authored_reads
	var vm := _begin(p, img)
	var skip := Vector2(p.surface_renderer.subwin_rect("MesSkip").get_center())
	var out := Vector2(310, 240)
	var framebuffer := p.framebuffer.surface.image
	var motion := InputEventMouseMotion.new()
	var viewport := p.framebuffer.get_global_rect()
	motion.position = viewport.position + out * viewport.size / Vector2(640, 480)
	root.push_input(motion, true)
	_click(p, out)
	var pc := vm.pc
	var visible := p.avg_visible_chars
	_check(vm.revealing_text and vm.dispatch_override and not ledger.has_key(first)
		and framebuffer.get_pixelv(Vector2i(skip)) == Art.IDLE, "Protected unread starts with idle Skip art")

	_mouse(p, skip, true)
	_check(p.surface_renderer.avg_has_capture() and not p.avg_skip_mode and vm.pc == pc
		and p.avg_visible_chars == visible and framebuffer.get_pixelv(Vector2i(skip)) == Art.FOCUS,
		"Actual Skip down shows focus but neither toggles nor advances protected text")
	_mouse(p, out, false)
	_check(not p.surface_renderer.avg_has_capture() and not p.avg_skip_mode and vm.pc == pc
		and p.avg_visible_chars == visible and not ledger.has_key(first), "Off-button release cancels without a read or an advance")

	_click(p, skip)
	_check(p.avg_skip_mode and vm.pc == pc and p.avg_visible_chars == visible
		and framebuffer.get_pixelv(Vector2i(skip)) == Art.LATCHED,
		"Same-button release paints the explicit late latch without consuming protected reveal")
	_ctrl(true)
	p._process(0.061)
	_ctrl(false)
	_check(p.avg_skip_mode and not p._skip_unprotected() and vm.revealing_text and vm.pc == pc
		and not ledger.has_key(first), "Held Ctrl and latched Skip cannot finish protected text or manufacture a read")
	p._process(10)
	_check(vm.waiting_click and ledger.has_key(first) and not ledger.has_key(second)
		and not vm.authored_text_was_read, "Only normal reveal completion marks this protected raw operand")
	p._process(0.061)
	pc = vm.pc
	var choices := vm.active_choices.duplicate()
	_check(vm.waiting_choice and p.avg_skip_mode and SR01ScriptVM.choice_enabled(choices, 1),
		"Generated choice really opens under the still-selected late latch")

	_click(p, skip)
	_ctrl(true)
	p._process(0.5)
	_ctrl(false)
	_check(vm.waiting_choice and vm.pc == pc and vm.active_choices == choices and vm.stack.is_empty()
		and p.avg_skip_mode and ledger.has_key(first) and not ledger.has_key(second),
		"Choice owns input; both Skip sources preserve prior read and never mark unseen output")
	var second_row := p.surface_renderer.subwin_rect("SelText").position + Vector2i(5, 28)
	_click(p, Vector2(second_row))
	_check(not vm.waiting_choice and vm.stack == [1] and vm.revealing_text and not p.avg_skip_mode
		and not vm.authored_text_was_read and ledger.has_key(first) and not ledger.has_key(second),
		"Only a real choice click selects row two; its new unread output clears the carried latch")
	# A later explicit re-press is intentionally separate from arriving with
	# Skip already on. The port still finishes this unprotected reveal on update.
	pc = vm.pc
	visible = p.avg_visible_chars
	_click(p, skip)
	_check(p.avg_skip_mode and vm.revealing_text and vm.pc == pc and p.avg_visible_chars == visible
		and not ledger.has_key(second), "Late explicit release requests Skip but does not directly finish unread text")
	p._process(0.061)
	_check(vm.waiting_click and vm.pc > pc and ledger.has_key(second) and not vm.authored_text_was_read,
		"Only the following update completes unprotected text and records the authored read")


func _key(operand: int) -> String:
	return Ledger.key_for(HySaveFormat.slot_digest("owned synthetic ledger fixture".to_ascii_buffer()), 2, operand)


func _sandbox(root_path: String, game := "read-test") -> UrgalSaveSandbox:
	var saves := UrgalSaveSandbox.new()
	saves.configure(game, root_path)
	return saves


func _check_parent_lock(root_path: String) -> void:
	var saves := _sandbox(root_path)
	var child := Ledger.new()
	child.load_from(saves)
	child.mark_key(_key(6))
	var bytes := saves.read_bytes(Ledger.FILE)
	_check(not bytes.is_empty() and child.flush(saves) != OK and child.dirty and saves.read_bytes(Ledger.FILE) == bytes,
		"a separate Godot process cannot publish through an occupied profile lock")
	if failures == 0:
		print("AUTHORED_LOCK_OK")


func _persistence() -> void:
	var dir := DirAccess.create_temp("authored-ledger")
	if dir == null:
		_check(false, "temporary ledger profile")
		return
	var saves := _sandbox(dir.get_current_dir())
	var seed := Ledger.new()
	seed.load_from(saves)
	seed.mark_key(_key(1))
	_check(seed.flush(saves) == OK, "publish valid seed")
	var old_valid := saves.read_bytes(Ledger.FILE)
	var a := Ledger.new()
	var b := Ledger.new()
	a.load_from(saves)
	b.load_from(saves)
	a.mark_key(_key(2))
	b.mark_key(_key(3))
	_check(a.flush(saves) == OK and b.flush(saves) == OK, "two stale same-profile writers can publish monotonically")
	var observed := Ledger.new()
	observed.load_from(saves)
	_check(observed.has_key(_key(1)) and observed.has_key(_key(2)) and observed.has_key(_key(3)) and not b.dirty,
		"second writer retains first writer's accepted keys")

	var valid := saves.read_bytes(Ledger.FILE)
	var foreign := "foreign".to_ascii_buffer()
	_check(saves.write_bytes_atomic(Ledger.FILE, foreign) == OK, "inject unknown data after valid load")
	b.mark_key(_key(4))
	_check(b.flush(saves) != OK and b.dirty and saves.read_bytes(Ledger.FILE) == foreign,
		"unknown replacement stays byte-exact and pending read is retained")
	var unopened_version := Ledger.new()
	unopened_version.load_from(saves)
	unopened_version.mark_key(_key(7))
	_check(unopened_version.flush(saves) != OK and unopened_version.dirty and saves.read_bytes(Ledger.FILE) == foreign,
		"an initially unrecognized format cannot be overwritten")
	_check(saves.write_bytes_atomic(Ledger.FILE, valid) == OK and b.flush(saves) == OK and b.has_key(_key(4)),
		"dirty writer can retry after valid monotonic content is restored")

	var other := _sandbox(dir.get_current_dir(), "other-profile")
	b.mark_key(_key(5))
	_check(b.flush(other) != OK and b.dirty and not other.has_file(Ledger.FILE),
		"dirty ledger may not be flushed into a different profile")
	valid = saves.read_bytes(Ledger.FILE)
	_check(saves.write_bytes_atomic(Ledger.FILE, old_valid) == OK and b.flush(saves) != OK
		and saves.read_bytes(Ledger.FILE) == old_valid and b.dirty, "a valid but non-monotonic external replacement is left alone")
	_check(saves.write_bytes_atomic(Ledger.FILE, valid) == OK, "restore newer fixture after explicit non-monotonic rejection")
	_check(DirAccess.remove_absolute(saves.get_file_path(Ledger.FILE)) == OK and b.flush(saves) != OK
		and not saves.has_file(Ledger.FILE) and b.dirty, "stale writer does not resurrect a removed persistent ledger")
	_check(saves.write_bytes_atomic(Ledger.FILE, valid) == OK and b.flush(saves) == OK, "explicit retry after restore")
	var lock := saves.get_file_path(Ledger.LOCK)
	var owns_lock := DirAccess.make_dir_absolute(lock) == OK
	_check(owns_lock, "parent owns the actual lock directory")
	if owns_lock:
		var capture := []
		var status := OS.execute(OS.get_executable_path(), ["--headless", "--audio-driver", "Dummy",
			"--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://tests/kogado_hy/test_hy_authored_read.gd", "--", "check-parent-lock", dir.get_current_dir()], capture, true)
		_check(status == 0 and "".join(capture).contains("AUTHORED_LOCK_OK") and DirAccess.dir_exists_absolute(lock),
			"subprocess respected the exclusive lock and did not remove it")
		_check(DirAccess.remove_absolute(lock) == OK, "remove only the parent-owned test lock")
	observed.load_from(saves)
	_check(not observed.has_key(_key(6)) and observed.has_key(_key(5)), "contended child did not publish")

	var interference := InterferingFile.new()
	interference.load_from(saves)
	interference.mark_key(_key(8))
	interference.change_before_replace = true
	_check(interference.flush(saves) != OK and interference.dirty and saves.read_bytes(Ledger.FILE) == PackedByteArray([9, 8, 7]),
		"replacement appearing after lock acquisition is noticed at pre-rename check")
