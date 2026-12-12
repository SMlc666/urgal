extends SceneTree
## Opt-in, original-resource VM trace. Use the real opening and chart for every
## branch; never inject a PC, result, map mask or flag. This is not a native
## Windows comparison or an interactive performance test.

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
		print("[PASS] Opening through a04 tag %d reached the expected next interactive pause" % tag)
	quit(0)


func _walk(dir: String, tag: int) -> String:
	_next_scene = ""
	var engine := UrgalKogadoHyEngine.new()
	engine.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	if engine.boot(dir) != OK or engine.load_scene("a01").is_empty():
		return "could not boot original opening"
	var vm := engine.vm
	vm.scene_requested.connect(func(target: String) -> void: _next_scene = target)
	var played := false
	var maps := 0
	var branch := ""
	for _step in range(25000):
		if not _next_scene.is_empty():
			var target := _next_scene
			_next_scene = ""
			if engine.load_scene(target).is_empty():
				return "could not resolve requested scene"
			if maps == 2 and branch.is_empty():
				branch = vm.current_scene_alias
		if vm.waiting_rhythm:
			if played or vm.current_scene_alias != "a02":
				return "unexpected rhythm pause"
			var code := String(engine.profile.decode_rhythm_trigger(vm.pending_song_id).get("song_code", ""))
			if code != "SR17" or not engine.load_song(code):
				return "could not load opening chart"
			var result := engine.musicu.simulate_perfect_autoplay()
			var gauge := int(result.get("gauge", -1))
			if gauge != 59:
				return "unexpected chart result"
			vm.submit_rhythm_result(gauge)
			played = true
		elif vm.waiting_map:
			if maps == 2:
				return _check_pause(vm, branch, tag)
			var expected := "a03" if maps == 0 else "a04"
			if not played or vm.current_scene_alias != expected:
				return "unexpected map before " + expected
			if maps == 1 and vm.effective_map_mask() != ((1 << 3) | (1 << 5) | (1 << 8)):
				return "a04 options changed"
			if not vm.submit_map_choice(9 if maps == 0 else tag):
				return "map refused a visible pin"
			maps += 1
		elif vm.waiting_choice:
			if maps == 2:
				return _check_pause(vm, branch, tag)
			for option in range(vm.active_choices.size()):
				if SR01ScriptVM.choice_enabled(vm.active_choices, option):
					vm.submit_choice(option)
					break
			if vm.waiting_choice:
				return "no enabled choice before a04"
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
		if vm.active_choices.size() != 4:
			return "expected four authored choice slots"
		for i in range(4):
			if SR01ScriptVM.choice_enabled(vm.active_choices, i) != (i < 2):
				return "choice eligibility changed"
	else:
		if branch != ("ax02_3" if tag == 3 else "af01_3"):
			return "wrong intermediate scene"
		if vm.current_scene_alias != "a05" or not vm.waiting_map:
			return "expected the a05 map"
		var expected_mask := (1 << 5) | (1 << (8 if tag == 3 else 3))
		if vm.effective_map_mask() != expected_mask:
			return "wrong remaining map pins"
	return ""
