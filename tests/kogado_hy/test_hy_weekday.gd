extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(condition: bool, label: String) -> void:
	if not condition:
		_failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	var vm := SR01ScriptVM.new()
	# Exercise the real opcode, not a separate reimplementation of the sum.
	vm.code = PackedByteArray([0x71, 0])
	for row in [
		[1, 1, 0], [2, 1, 3], [3, 1, 6], [4, 1, 2], [5, 1, 4], [6, 1, 0],
		[7, 1, 2], [8, 1, 5], [9, 1, 1], [10, 1, 0], [11, 1, 2], [12, 1, 4],
		[9, 24, 3], [10, 31, 2], [11, 27, 0], [11, 28, 1], [11, 29, 2],
		[11, 30, 3], [12, 2, 5], [12, 31, 6], [0, 28, 0], [13, 2, 0],
		[11, 0, 0], [11, 32, 0],
	]:
		vm.pc = 0
		vm.stack.clear()
		vm.date_month = row[0]
		vm.date_day = row[1]
		_expect(vm.step() and vm.stack == [row[2]], "native weekday %02d/%02d" % [row[0], row[1]])
	var game_dir := OS.get_environment("KOGADO_SR_DIR")
	if not game_dir.is_empty():
		_verify_original(game_dir)
	print("Hy authored weekdays: failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _verify_original(game_dir: String) -> void:
	var e := UrgalKogadoHyEngine.new()
	e.vfs = UrgalVFS.new()
	if e.boot(game_dir) != OK:
		_expect(false, "boot authorized original resources")
		return
	var entry := e.load_scene("at01_1")
	_expect(int(entry.get("script_id", 0)) == 3 and e.vm.pc == 22
		and e.vm.date_month == 11 and e.vm.date_day == 28, "Use the original at01_1 scene entry")
	var targets := PackedStringArray()
	var halts := PackedStringArray()
	e.vm.scene_requested.connect(func(target: String) -> void: targets.append(target))
	e.vm.vm_halted.connect(func(reason: String) -> void: halts.append(reason))
	e.vm.pc = 10532 # original terminal 0x71 before its weekday route ladder
	e.vm.run_steps(60, false, false)
	_expect(targets == PackedStringArray(["a03"]), "Monday selects authored a03 GOTO")
	# Negative control: the real weekend branch intentionally ends at root RET.
	e.load_scene("at01_1")
	e.vm.date_day = 27
	e.vm.pc = 10532
	targets.clear()
	halts.clear()
	e.vm.run_steps(60, false, false)
	_expect(targets.is_empty() and e.vm.halted and e.vm.pc == 10698
		and halts == PackedStringArray(["RET"]), "Sunday still reaches authored empty-caller RET")
	print("Verified original at01_1 weekday dispatch and its weekend RET")
	_verify_route(e)


func _verify_route(e: UrgalKogadoHyEngine) -> void:
	if e.load_scene("a01").is_empty():
		_expect(false, "load opening route")
		return
	var vm := e.vm
	var next_scene: Array[String] = []
	var visits: Array[String] = ["a01"]
	var supplied_rhythm := false
	var chose_first_map := false
	vm.scene_requested.connect(func(target: String) -> void: next_scene.append(target))
	var advanced_movie := false
	for _i in range(15000):
		if not next_scene.is_empty():
			var target: String = next_scene.pop_front()
			if e.load_scene(target).is_empty():
				_expect(false, "load authored successor %s" % target)
				return
			visits.append(vm.current_scene_alias)
		if vm.waiting_media != SR01ScriptVM.Media.NONE:
			if advanced_movie or not Isolation.advance_unhosted_a01_movie(vm):
				_expect(false, "unexpected or repeated opening movie")
				return
			advanced_movie = true
			continue
		if vm.waiting_map:
			if chose_first_map:
				_expect(visits == ["a01", "a02", "at01_1", "a03", "al01_2", "a04"]
					and vm.script_id == 9 and vm.pc == 530 and vm.effective_map_mask() == 296,
					"authored tag 9 route reaches the next a04 map without replay")
				print("Opening route through SR17, authored a03 tag 9, and the next a04 map")
				return
			_expect(supplied_rhythm and visits == ["a01", "a02", "at01_1", "a03"]
				and vm.script_id == 8 and vm.pc == 1534 and vm.effective_map_mask() == 808,
				"first-choice route reaches the authored a03 map")
			_expect(vm.submit_map_choice(9), "authored tag 9 accepts the player's answer")
			chose_first_map = true
			continue
		if vm.waiting_rhythm:
			var code := String(e.profile.decode_rhythm_trigger(vm.pending_song_id).get("song_code", ""))
			if not advanced_movie or supplied_rhythm or code != "SR17" or not e.load_song(code):
				_expect(false, "first measured chart is SR17")
				return
			var summary := e.musicu.simulate_perfect_autoplay()
			var gauge := int(summary.get("gauge", -1))
			_expect(gauge == 59, "actual SR17 chart yields gauge 59 for ideal play")
			vm.submit_rhythm_result(gauge)
			supplied_rhythm = true
		if vm.waiting_choice:
			for option in range(vm.active_choices.size()):
				if SR01ScriptVM.choice_enabled(vm.active_choices, option):
					vm.submit_choice(option)
					break
		elif vm.waiting_click or vm.revealing_text:
			vm.resume_click()
		elif vm.wait_timer_ms > 0:
			vm.tick_wait(vm.wait_timer_ms)
		elif vm.visibility_yield:
			vm.visibility_yield = false
		elif not vm.step() and next_scene.is_empty():
			_expect(false, "unexpected route stop at %s:%d" % [vm.current_scene_alias, vm.pc])
			return
	_expect(false, "route exceeded deterministic instruction budget")
