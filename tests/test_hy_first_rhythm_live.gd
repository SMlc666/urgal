extends SceneTree
## Opt-in: walk the original script and chart files, without a visible player
## or real-time input. Does not claim the Windows executable was run.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")

var next_scene := ""
var lines := 0

func _initialize() -> void:
	call_deferred("_run")

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)

func _run() -> void:
	var dir := OS.get_environment("URGAL_SR_DIR")
	if dir.is_empty():
		_fail("Set URGAL_SR_DIR for this private route trace")
		return
	var e := UrgalKogadoHyEngine.new()
	var vfs := UrgalVFS.new()
	e.bind_core(vfs, UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	if e.boot(dir) != OK or e.load_scene("a01").is_empty():
		_fail("Could not start the original a01 script")
		return
	var vm := e.vm
	vm.scene_requested.connect(func(target: String) -> void: next_scene = target)
	vm.dialogue_emitted.connect(func(_speaker: String, _line: String) -> void: lines += 1)
	var visited := PackedStringArray([vm.current_scene_alias])
	var advanced_movie := false
	for _i in range(10000):
		if not next_scene.is_empty():
			var target := next_scene
			next_scene = ""
			if e.load_scene(target).is_empty():
				_fail("Could not resolve authored next scene")
				return
			visited.append(vm.current_scene_alias)
		if vm.waiting_media != SR01ScriptVM.Media.NONE:
			if advanced_movie or not Isolation.advance_unhosted_a01_movie(vm):
				_fail("unexpected or repeated opening movie")
				return
			advanced_movie = true
			continue
		if vm.waiting_rhythm:
			if not advanced_movie or visited != PackedStringArray(["a01", "a02"]) or vm.pc != 7314 or lines != 486:
				_fail("First rhythm checkpoint not reached through the authored opening")
				return
			var code := String(e.profile.decode_rhythm_trigger(vm.pending_song_id).get("song_code", ""))
			if code != "SR17" or vm.pending_song_id != 217 or not _check_room(e, dir, code):
				_fail("Could not load the authored Event2 SR17 chart and above-staff background")
				return
			var result := e.musicu.simulate_perfect_autoplay()
			var gauge := int(result.get("gauge", -1))
			if gauge != 59 or int(result.get("score", -1)) != 74661:
				_fail("The SR17 chart result changed")
				return
			var before := vm.stack.duplicate()
			var old_ret := vm.ret_reg
			var old_flags: PackedInt32Array = vm.flags.duplicate()
			vm.submit_rhythm_result(gauge)
			vm.submit_rhythm_result(40)
			before.append(gauge)
			if vm.waiting_rhythm or vm.stack != before or vm.ret_reg != old_ret or vm.flags != old_flags:
				_fail("The measured gauge did not enter the scenario exactly once")
				return
			print("[PASS] a01 → a02 → SR17: 486 dialogue events, autoplay 74,661, gauge 59 returned once")
			quit(0)
			return
		if vm.waiting_choice:
			var accepted := false
			for i in range(vm.active_choices.size()):
				if SR01ScriptVM.choice_enabled(vm.active_choices, i):
					vm.submit_choice(i)
					accepted = true
					break
			if not accepted:
				_fail("Authored pause had no available choice")
				return
		elif vm.waiting_click or vm.revealing_text:
			vm.resume_click()
		elif vm.wait_timer_ms > 0:
			vm.tick_wait(vm.wait_timer_ms)
		elif vm.visibility_yield:
			vm.visibility_yield = false
		elif vm.waiting_map or vm.halted or not vm.step():
			if next_scene.is_empty():
				_fail("Opening halted or changed before the first rhythm fixture")
				return
	_fail("Opening exceeded the bounded trace")

func _check_room(e: UrgalKogadoHyEngine, dir: String, code: String) -> bool:
	var mode := int(e.profile.decode_rhythm_trigger(e.vm.pending_song_id).mode)
	var chosen := e.song_archive_path(code, mode)
	var room_prov := HyPackVFSProvider.new()
	var free_prov := HyPackVFSProvider.new()
	if not e.load_song_archive(chosen) or not room_prov.open(dir.path_join("Song/SR17/Event2.pak"), e.codec) \
			or not free_prov.open(dir.path_join("Song/SR17/Song.pak"), e.codec):
		return false
	var fb := UrgalFramebuffer.new()
	var sr := HySurfaceRenderer.new()
	sr.configure(e.vfs, fb)
	var renderer := HyMusicuRenderer.new()
	renderer.configure(sr)
	var ok := renderer.set_musicu_form(e.get_dfm_form("TMusicUnit")) and renderer.load_song_visuals(chosen, e.codec)
	var room := UrgalSurface.from_bytes(room_prov.read_entry("songbg.jpg"))
	var free := UrgalSurface.from_bytes(free_prov.read_entry("songbg.jpg"))
	var frame := renderer.capture_musicu_frame(e.musicu)
	if ok and frame != null and room != null and free != null:
		var roi := Rect2i(100, 75, 440, 200)
		var expected := room.image.get_region(roi).get_data()
		ok = frame.get_region(roi).get_data() == expected and free.image.get_region(roi).get_data() != expected \
			and free.image.get_pixel(220, 87) == Color.WHITE and room.image.get_pixel(220, 87) != Color.WHITE \
			and room_prov.read_entry("song.txt") == free_prov.read_entry("song.txt")
	else:
		ok = false
	fb.free()
	return ok
