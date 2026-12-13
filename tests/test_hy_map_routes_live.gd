extends SceneTree
## Opt-in, original-resource VM trace. Use the real opening and chart for every
## branch; never inject a PC, result, map mask or flag. This is not a native
## Windows comparison or an interactive performance test.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")

var _next_scene := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var dir := OS.get_environment("URGAL_SR_DIR")
	if dir.is_empty():
		push_error("Set URGAL_SR_DIR for the private map route traces")
		quit(2)
		return
	for tag in [3, 5, 8]:
		var failure := _walk(dir, tag)
		if not failure.is_empty():
			push_error("a04 tag %d: %s" % [tag, failure])
			quit(1)
			return
		print("[PASS] a04 tag %d reached %s" % [tag, "ax01_2" if tag == 5 else "b01 choice after two charts"])
	quit(0)


func _walk(dir: String, tag: int) -> String:
	_next_scene = ""
	var engine := UrgalKogadoHyEngine.new()
	engine.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	if engine.boot(dir) != OK or engine.load_scene("a01").is_empty():
		return "could not boot original opening"
	var vm := engine.vm
	vm.scene_requested.connect(func(target: String) -> void: _next_scene = target)
	# The two longer routes visit the same three pins in different orders.
	var pins := [9, tag]
	var tail := []
	var charts := ["a02"]
	if tag == 3:
		pins.append_array([8, 5])
		tail = ["af01_4", "a06", "ax01_4", "a07", "b01"]
		charts.append("ax01_4")
	elif tag == 8:
		pins.append_array([5, 3])
		tail = ["ax01_3", "a06", "ax02_5", "a07", "b01"]
		charts.append("ax01_3")
	var played := 0
	var maps := 0
	var branch := ""
	var advanced_movie := false
	for _step in range(25000):
		if not _next_scene.is_empty():
			var target := _next_scene
			_next_scene = ""
			if engine.load_scene(target).is_empty():
				return "could not resolve requested scene"
			if maps >= 3:
				if tail.is_empty() or vm.current_scene_alias != tail.pop_front():
					return "unexpected scene after a05"
			if maps == 2 and branch.is_empty():
				branch = vm.current_scene_alias
		if vm.waiting_media != SR01ScriptVM.Media.NONE:
			if advanced_movie or not Isolation.advance_unhosted_a01_movie(vm):
				return "unexpected or repeated opening movie"
			advanced_movie = true
			continue
		if vm.waiting_rhythm:
			if not advanced_movie or played >= charts.size() or vm.current_scene_alias != charts[played]:
				return "unexpected rhythm pause"
			var code := String(engine.profile.decode_rhythm_trigger(vm.pending_song_id).get("song_code", ""))
			if code != "SR17" or not engine.load_song(code):
				return "could not load SR17 chart"
			var result := engine.musicu.simulate_perfect_autoplay()
			var gauge := int(result.get("gauge", -1))
			if gauge != 59 or int(result.get("score", -1)) != 75717:
				return "unexpected chart result"
			vm.submit_rhythm_result(gauge)
			played += 1
		elif vm.waiting_map:
			if maps >= pins.size() or played == 0 or vm.current_scene_alias != ["a03", "a04", "a05", "a06"][maps]:
				return "unexpected map"
			if maps == 1 and vm.effective_map_mask() != ((1 << 3) | (1 << 5) | (1 << 8)):
				return "a04 options changed"
			if maps == 2:
				var failure := _check_pause(vm, branch, tag)
				if not failure.is_empty():
					return failure
			var pin := int(pins[maps])
			if maps == 3 and (vm.pc != 1000 or vm.effective_map_mask() != (1 << pin)):
				return "a06 must offer only the last pin"
			if (vm.effective_map_mask() & (1 << pin)) == 0 or not vm.submit_map_choice(pin):
				return "map refused a visible pin"
			maps += 1
		elif vm.waiting_choice:
			if maps == 2:
				return _check_pause(vm, branch, tag)
			if vm.current_scene_alias == "b01":
				if vm.pc != 3614 or maps != pins.size() or not tail.is_empty() or played != charts.size():
					return "wrong b01 checkpoint or incomplete route"
				return _check_choices(vm)
			for option in range(vm.active_choices.size()):
				if SR01ScriptVM.choice_enabled(vm.active_choices, option):
					vm.submit_choice(option)
					break
			if vm.waiting_choice:
				return "no enabled choice"
		elif vm.waiting_click or vm.revealing_text:
			vm.resume_click()
		elif vm.wait_timer_ms > 0:
			vm.tick_wait(vm.wait_timer_ms)
		elif vm.visibility_yield:
			vm.visibility_yield = false
		elif vm.halted or not vm.step():
			if _next_scene.is_empty():
				return "halted before the next interaction"
	return "bounded trace exhausted"


func _check_pause(vm: SR01ScriptVM, branch: String, tag: int) -> String:
	if tag == 5:
		if branch != "ax01_2" or vm.current_scene_alias != branch or not vm.waiting_choice:
			return "expected the ax01_2 choice"
		return _check_choices(vm)
	else:
		if branch != ("ax02_3" if tag == 3 else "af01_3"):
			return "wrong intermediate scene"
		if vm.current_scene_alias != "a05" or not vm.waiting_map:
			return "expected the a05 map"
		var expected_mask := (1 << 5) | (1 << (8 if tag == 3 else 3))
		if vm.effective_map_mask() != expected_mask:
			return "wrong remaining map pins"
	return ""


func _check_choices(vm: SR01ScriptVM) -> String:
	if vm.active_choices.size() != 4:
		return "expected four authored choice slots"
	for i in range(4):
		if SR01ScriptVM.choice_enabled(vm.active_choices, i) != (i < 2):
			return "choice eligibility changed"
	return ""
