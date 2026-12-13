extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const FIXED_SCORE := 123456
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(condition: bool, label: String) -> void:
	if not condition:
		_failures += 1
		printerr("[FAIL] ", label)


func _great_bonus_boundary() -> void:
	var mc := HyMusicuController.new()
	var chart := ""
	for index in range(1, 31):
		chart += "%d,%d,key1,d\n" % [index * 88200, index]
	if not mc.load_chart_bytes(chart.to_ascii_buffer()):
		_expect(false, "parse synthetic score chart")
		return
	mc.start_session()
	for i in range(30):
		mc.set_clock_pcm(mc.notes[i].pcm_pos)
		if i == 28:
			_expect(mc.gauge == 58 and mc.score == 5120, "28 GREATs reach the last non-full gauge")
		var hit := mc.handle_key_press("d")
		_expect(hit.matched and hit.judgment == mc.Judgment.GREAT, "matched note %d" % (i + 1))
		if i == 28:
			_expect(hit.points == 215 and hit.gauge == 59 and hit.score == 5335, "58 to 59 has no full-gauge bonus")
		elif i == 29:
			_expect(hit.points == 311 and hit.gauge == 59 and hit.score == 5646, "next GREAT starts full and earns 96 extra")
	_expect(mc.apply_judgment(mc.Judgment.GOOD).points == 8 and mc.gauge == 59 and mc.streak == 0, "GOOD resets streak")
	_expect(mc.apply_judgment(mc.Judgment.BAD).points == 0 and mc.gauge == 58 and mc.combo == 0, "BAD drops below full")
	_expect(mc.apply_judgment(mc.Judgment.GREAT).points == 35 and mc.gauge == 59, "refilling also scores without bonus")
	_expect(mc.apply_judgment(mc.Judgment.GREAT).points == 151 and mc.gauge == 59, "full gauge bonus after refill")
	mc.score = mc.SCORE_CAP - 1
	_expect(mc.apply_judgment(mc.Judgment.GREAT).score == mc.SCORE_CAP and mc.gauge == 59, "score and gauge saturate")
	mc.start_session()
	_expect(mc.score == 0 and mc.gauge == 30 and mc.max_gauge == 30 and mc.combo == 0 and mc.streak == 0
		and not mc.notes[28].judged, "restart clears full-gauge state")
	mc.set_clock_pcm(mc.notes[0].pcm_pos)
	_expect(not mc.handle_key_press("k").matched and not mc.notes[0].judged and mc.score == 0,
		"a wrong key does not consume the chart note or earn points")


func _run() -> void:
	_great_bonus_boundary()
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		quit(1)
		return
	var vm := SR01ScriptVM.new()
	# 0x7C, DUP, store ret_reg, POP, then stop. Match the real SR01 post-call prefix.
	vm.code = PackedByteArray([0x7C, 0, 0x08, 0, 0x2A, 0, 0x02, 0, 0x49, 0])
	vm.stack.assign([71, 105])
	vm.ret_reg = 99
	vm.flags[0] = 112
	_expect(vm.step() and vm.pc == 2 and vm.waiting_rhythm, "0x7C pops selector and pauses")
	_expect(not vm.step() and vm.pc == 2, "direct step cannot bypass pending rhythm")
	vm.submit_rhythm_result(49)
	vm.submit_rhythm_result(58)
	_expect(vm.stack == [71, 49] and vm.ret_reg == 99 and vm.flags[0] == 112
		and vm.pending_song_id == -1 and not vm.waiting_rhythm, "one native result push, no flag or register writes")
	_expect(vm.run_steps(10, false, false) > 0 and vm.ret_reg == 49
		and vm.stack == [71] and vm.flags[0] == 112, "authored bytecode owns ret_reg")

	# Complete actual player sessions at both authored thresholds. Keep the
	# displayed score and peak gauge the same so neither can satisfy the test.
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	for gauge in [39, 40, 49, 50, 59]:
		_complete(p, gauge, false)
	_complete(p, 50, true)
	var persisted := HySystemData.new()
	_expect(persisted.load_from_sandbox(p.engine.codec, p.saves)
		and persisted.get_song_high_score("SR01", p.config_state.rank) == FIXED_SCORE
		and persisted.get_song_high_score("SR02", p.config_state.rank) == 0,
		"persist completed score and no aborted score, independently from gauge")
	var path := OS.get_environment("KOGADO_SR_DIR")
	if not path.is_empty():
		_check_original(p, path)
	p.free()
	print("Hy rhythm result failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _complete(p: KogadoHyMainPlayer, gauge: int, aborted: bool) -> void:
	var vm := SR01ScriptVM.new()
	vm.code = PackedByteArray([0x7C, 0, 0x08, 0, 0x2A, 0, 0x02, 0, 0x49, 0])
	vm.stack.assign([105])
	vm.flags[0] = 112
	_expect(vm.step(), "prepare AVG performance")
	p.engine.vm = vm
	p.engine.musicu = HyMusicuController.new()
	p.engine.musicu.gauge = gauge
	p.engine.musicu.max_gauge = 59
	p.engine.musicu.score = FIXED_SCORE
	p.musicu_song_code = "SR02" if aborted else "SR01"
	p.musicu_return_to_avg = true
	p.app_state = KogadoHyMainPlayer.AppState.MUSICU
	var summary := p.finish_musicu_session(aborted)
	_expect(int(summary.get("score", -1)) == FIXED_SCORE and int(summary.get("gauge", -1)) == gauge,
		"summary retains separate score and gauge")
	_expect(vm.ret_reg == (0 if aborted else gauge) and vm.flags[0] == 112 and vm.waiting_click,
		"real player handoff passes gauge %d (aborted=%s)" % [gauge, aborted])


func _check_original(p: KogadoHyMainPlayer, path: String) -> void:
	if p.boot_game(path) != OK:
		_expect(false, "boot original game fixture")
		return
	print("Checking original scr0030 thresholds at 39/40/49/50")
	var raw := p.engine.vfs.read_bytes("Script/scr0030")
	for gauge in [39, 40, 49, 50]:
		var vm := SR01ScriptVM.new()
		if not vm.load_script(raw):
			_expect(false, "parse original scr0030")
			return
		vm.pc = 1186
		vm.stack.assign([105])
		_expect(vm.step() and vm.waiting_rhythm, "real 0x7C at scr0030 PC 1186")
		_reject_snapshot(p, vm, gauge, true)
		vm.submit_rhythm_result(gauge)
		_reject_snapshot(p, vm, gauge, false)
		for _i in range(7):
			vm.step()
		_expect(vm.ret_reg == gauge and vm.pc == (3808 if gauge < 40 else 1210),
			"original ≥40 branch at gauge %d, PC=%d" % [gauge, vm.pc])
		if gauge >= 40:
			for _i in range(3):
				vm.step()
			_expect(vm.pc == 1220 and vm.stack.back() == int(gauge >= 50),
				"original ≥50 comparison at gauge %d" % gauge)


func _reject_snapshot(p: KogadoHyMainPlayer, vm: SR01ScriptVM, gauge: int, pending: bool) -> void:
	# Real post-7C PC and checksum, synthetic snapshot. Not an observed native save.
	var codec := p.engine.codec
	var slot := HySaveFormat.build_slot(codec, 11, 28, 10, 5, 0, vm.script_id, vm.pc, {},
		{"script_checksum": vm.script_checksum, "stack": vm.stack})
	var raw: PackedByteArray = codec.call("range_decode", slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	raw[0] = 4
	raw[0xDB1] = int(pending)
	raw.encode_s32(0xE880, 105)
	raw.encode_s32(0xE884, gauge)
	var blob := "SR10".to_ascii_buffer()
	blob.append_array(codec.call("range_encode", raw))
	var parsed := HySaveFormat.parse_slot(codec, blob, true)
	var label := "scr0030 kind 4 pending=%s gauge=%d" % [pending, gauge]
	_expect(parsed.get("resume_kind") == 4 and parsed.pending_result == pending and parsed.pc == 1188
		and parsed.script_checksum == vm.script_checksum and parsed.script_id == 30
		and parsed.stack == ([] if pending else [gauge]), "parse " + label)
	var current := p.engine.vm
	var stack := current.stack.duplicate()
	var pc := current.pc
	_expect(p.saves.write_bytes_atomic("SR00.sav", blob) == OK and not p.load_slot(0)
		and p.engine.vm == current and current.pc == pc and current.stack == stack
		and p.saves.read_bytes("SR00.sav") == blob, "reject without replay: " + label)
