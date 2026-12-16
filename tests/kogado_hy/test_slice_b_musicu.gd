extends SceneTree

## Slice B: SR01 gameplay and TMusicUnit bindings (not native pixel equivalence).
## Verifies Title BtnFreePlay -> TSongSelectMenu -> BtnPlay -> SR01 235-note deterministic judgment,
## exact 68,441 score, 0..59 groove gauge & Angel Lights, lyric sync, 640x480 pixel rendering,
## overdue MISS, and 0x7C AVG -> Musicu -> AVG result handback with ZERO fake Godot Control game UI.

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir.is_empty():
		sr_dir = OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty() or not DirAccess.dir_exists_absolute(sr_dir):
		push_error("Live test requires KOGADO_SR_DIR or URGAL_SR_DIR pointing to the game directory")
		quit(1)
		return

	var player := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
		quit(1)
		return
	assert(player.engine.is_booted or player.boot_game(sr_dir) == OK, "Failed to boot Symphonic Rain")
	# The O/I/U/R/W pixel oracle and 235 manual judgments exercise Hard.
	# Normal projects these to L/K/J/F/S (tested via real Window input).
	player.config_state.rank = 2
	player.config_state.auto_free = 0
	player.config_state.auto_adv = 0
	player.config_state.word_mode = 0
	var rhythm := player.musicu_renderer
	assert(rhythm.uses_authored_form, "Boot must bind TMusicUnit, not the fallback or TMusicSelMenu")
	assert(rhythm.tree.order.size() == 57, "All 57 original rhythm panels belong to MusicPanel")
	assert(rhythm.tree.rect("Curtain18").position.y == 288, "Initializer stacks the 19 curtain strips")
	assert(rhythm.tree.rect("SheetP").size == Vector2i(486, 180), "AutoSize follows SongSheet, not the 188px designer height")

	# 0. Verify ZERO self-implemented Godot Control game UI (only Framebuffer, Inspector, AudioMgr)
	assert(player.get_child_count() == 3, "Expected exactly 3 host children")

	# 1. Title BtnFreePlay (80, 198) -> TSongSelectMenu -> BtnPlay (310, 442) -> MUSICU (SR01)
	var click_res := player.handle_logical_click(Vector2i(80, 198), MOUSE_BUTTON_LEFT)
	assert(click_res == "open_song_select" and player.app_state == KogadoHyMainPlayer.AppState.SONG_SELECT, "Expected SONG_SELECT, got: " + click_res)
	var selector_deadline := Time.get_ticks_msec() + 4000
	while player._page_wipe.active() and Time.get_ticks_msec() < selector_deadline:
		await process_frame
	assert(not player._page_wipe.active(), "Wait for Title Windmill before selector input")
	var play_res := player.handle_logical_click(Vector2i(310, 442), MOUSE_BUTTON_LEFT)
	assert(play_res == "ssel_play_SR01" and player.app_state == KogadoHyMainPlayer.AppState.MUSICU, "Expected MUSICU state, got: " + play_res)
	var ready_deadline := Time.get_ticks_msec() + 15000
	while player._performance.pending and Time.get_ticks_msec() < ready_deadline:
		await process_frame
	assert(player._performance.can_judge(), "Free Play must finish real preparation: " + player._performance.error)
	assert(player.engine.musicu.song_title == "空の向こうに", "Unexpected song title: " + player.engine.musicu.song_title)
	assert(player.engine.musicu.notes.size() == 235, "Expected 235 notes in SR01, got: " + str(player.engine.musicu.notes.size()))
	assert(player.engine.musicu.lyrics.size() == 17, "Expected 17 lyrics in SR01, got: " + str(player.engine.musicu.lyrics.size()))
	assert(player.musicu_renderer.song_bg_surface != null and player.musicu_renderer.song_bg_surface.get_width() == 640 and player.musicu_renderer.song_bg_surface.get_height() == 300, "Expected 640x300 songbg")
	assert(player.musicu_keysounds_loaded == 124, "Expected all SR01 samples in the prepared Free Play bank")
	assert(player.engine.musicu.notes[0].key == "o", "Hard retains O")
	assert(player.framebuffer.surface.get_width() == 640 and player.framebuffer.surface.get_height() == 480, "Expected 640x480 framebuffer")
	print("[PASS] Title BtnFreePlay -> SongSelect -> MUSICU SR01 ('%s', 235 notes, 17 lyrics, %d keysounds)" % [player.engine.musicu.song_title, player.musicu_keysounds_loaded])

	if not _check_lights(player, [5, 6, 2, 3, 4], [10, 1, 2, 3, 4, 5, 6, 7, 8, 9]) or not _check_staff(player):
		quit(1)
		return

	# 2. Drive 235 SR01 notes at exact PCM positions via handle_musicu_key + verify lyric at 19.0s
	var lyric_checked := false
	for i in range(player.engine.musicu.notes.size()):
		var n: Dictionary = player.engine.musicu.notes[i]
		var pcm := int(n["pcm_pos"])
		if not lyric_checked and pcm >= 19 * HyMusicuController.AUDIO_UNITS_PER_SEC:
			player.engine.musicu.set_clock_pcm(19 * HyMusicuController.AUDIO_UNITS_PER_SEC + 100)
			assert(player.engine.musicu.active_lyric == "それぞれのかなしみがあって", "Unexpected lyric at 19.0s: " + player.engine.musicu.active_lyric)
			lyric_checked = true
		player.engine.musicu.set_clock_pcm(pcm)
		var res := player.handle_musicu_key(String(n["key"]))
		assert(bool(res.get("matched", false)), "Note %d key '%s' failed to match" % [i, String(n["key"])])
		assert(int(res.get("judgment", -1)) == HyMusicuController.Judgment.GREAT, "Note %d expected GREAT" % i)

		if i == 0 and not _check_lights(player, [5, 6, 2, 3, 4], [10, 11, 2, 3, 4, 5, 6, 7, 8, 9]):
			quit(1)
			return
		if i == 38 or i == 39:
			assert(res.gauge == 59 and res.points == (215 if i == 38 else 311), "SR01 bonus begins after filling gauge")

	assert(lyric_checked, "Never reached 19.0s lyric check")
	var summary := player.engine.musicu.get_summary()
	assert(int(summary["score"]) == 68441, "Expected exact SR01 score 68441, got: " + str(summary["score"]))
	assert(int(summary["gauge"]) == 59, "Expected gauge 59, got: " + str(summary["gauge"]))
	assert(bool(summary["angel_lights"]) == true, "Expected angel_lights true")
	assert(int(summary["max_combo"]) == 235, "Expected max_combo 235, got: " + str(summary["max_combo"]))
	assert(bool(summary["passed"]) == true, "Expected passed true")

	assert(player.musicu_renderer.render_musicu_frame(player.engine.musicu, 12), "Final Musicu frame render failed")
	player.engine.musicu.set_clock_pcm(player.engine.musicu.duration_pcm)
	assert(player.engine.musicu.is_finished, "Expected song is_finished after reaching duration_pcm")
	print("[PASS] Deterministic 235-note SR01 judgments: score=%d, gauge=%d/59, max_combo=%d, lyric='%s'" % [summary["score"], summary["gauge"], summary["max_combo"], "それぞれのかなしみがあって"])

	# 3. Verify overdue MISS detection (> WIN_BAD decreases gauge by 1)
	assert(player.start_musicu_session("SR01", false), "Failed to restart SR01")
	var first_pcm := int(player.engine.musicu.notes[0]["pcm_pos"])
	var missed := player.engine.musicu.set_clock_pcm(first_pcm + HyMusicuController.WIN_BAD + 100)
	assert(missed.size() >= 1, "Expected at least 1 overdue MISS")
	assert(player.engine.musicu.gauge == HyMusicuController.GAUGE_INIT - missed.size(), "Expected gauge drop on MISS")
	print("[PASS] Overdue MISS detection verified (%d miss, gauge=%d)" % [missed.size(), player.engine.musicu.gauge])

	# 4. Verify 0x7C AVG -> Musicu -> AVG handback
	assert(player.start_new_game("scr0001"), "Failed to start AVG scr0001")
	assert(player.app_state == KogadoHyMainPlayer.AppState.AVG, "Expected AVG state")
	var vm := player.engine.vm
	player._process(32.0 / 30.0)
	assert(not vm.waiting_stage and vm.wait_timer_ms == 5000, "finish the opening stage before replacing the script")
	vm.code = PackedByteArray([0x7C, 0, 0x08, 0, 0x2A, 0, 0x02, 0, 0x49, 0])
	vm.reset_execution()
	vm.pc = 0
	vm.stack.assign([1])
	vm.ret_reg = 91
	vm.flags[0] = 17
	assert(vm.step() and vm.waiting_rhythm, "Native opcode enters an actual VM wait")
	assert(player.app_state == KogadoHyMainPlayer.AppState.MUSICU, "Expected 0x7C to enter MUSICU")
	assert(player.musicu_return_to_avg == true, "Expected musicu_return_to_avg=true")
	assert(player.musicu_keysounds_loaded == 124, "Expected all SR01 samples in the story bank")
	for n in player.engine.musicu.notes:
		assert(player.audio_mgr.get_keysound_stream(n.keysound) != null, "Missing story keysound")
	assert(player.engine.musicu.gauge == 20, "Story resets the Free Play gauge")
	for i in range(20):
		var n: Dictionary = player.engine.musicu.notes[i]
		player.engine.musicu.set_clock_pcm(int(n["pcm_pos"]))
		player.handle_musicu_key(String(n["key"]))
		if i == 18:
			var below := player.engine.musicu.get_summary()
			assert(below.gauge == 39 and not below.passed and not below.angel_lights, "19 GREATs are below threshold")
	var hb := player.finish_musicu_session(false)
	assert(hb.gauge == 40 and hb.passed and hb.angel_lights, "20 GREATs pass exactly at threshold")
	assert(vm.flags[0] == 17, "Music result does not write a VM flag")
	assert(vm.ret_reg == int(hb["gauge"]), "SR01 0x2A stores the authored final gauge")
	assert(not player.engine.vm.waiting_rhythm, "Expected waiting_rhythm cleared")
	assert(player.app_state == KogadoHyMainPlayer.AppState.AVG, "Expected return to AVG state")
	print("[PASS] 0x7C AVG -> Musicu -> AVG handback verified (gauge=%d, score=%d)" % [vm.ret_reg, int(hb["score"])])

	print("=== ALL SLICE B MUSICU VERIFICATION TESTS PASSED ===")
	player.free()
	await create_timer(0.6).timeout # Drain queued mixer releases.
	quit(0)


# Compare each actual framebuffer crop against its own private atlas tile.
func _check_lights(player: KogadoHyMainPlayer, large: Array, small: Array) -> bool:
	var renderer := player.musicu_renderer
	if not renderer.render_musicu_frame(player.engine.musicu):
		return false
	for prefix in ["PopBig", "PopSmall"]:
		var atlas := player.surface_renderer.load_surface("SR/SongPopLarge" if prefix == "PopBig" else "SR/SongPopSmall")
		if atlas == null or not atlas.is_valid():
			push_error("Missing " + prefix + " atlas")
			return false
		var frames := large if prefix == "PopBig" else small
		for i in range(frames.size()):
			var id := "%s%02d" % [prefix, i]
			var rect := renderer.tree.rect(id)
			var tile := Rect2i(0, frames[i] * rect.size.y, rect.size.x, rect.size.y)
			if not rect.has_area() or atlas.image.get_size() != rect.size * Vector2i(1, 20) or player.framebuffer.surface.image.get_region(rect).get_data() != atlas.image.get_region(tile).get_data():
				push_error("Unexpected " + id + " tile at gauge " + str(player.engine.musicu.gauge))
				return false
	return true


# Private A03 oracle: fixed SR01 chart slice, not values from the renderer.
# 43E66C key indices; 441681..44178C integer projections and 57DCA4/57DCCC
# column tables. Each record is (sheet x, y, pattern, alphabet index).
func _check_staff(player: KogadoHyMainPlayer) -> bool:
	var renderer := player.musicu_renderer
	var sheet := renderer.tree.rect("SheetP")
	var notes := player.surface_renderer.load_surface("SR/SongNote")
	var letters := player.surface_renderer.load_surface("SR/SongAlphabet")
	if notes == null or letters == null or notes.image.get_size() != Vector2i(135, 132) or letters.image.get_size() != Vector2i(270, 69):
		push_error("Missing or unexpected private SongNote/SongAlphabet atlases")
		return false
	var cells := [
		Vector4i(84, 45, 6, 16), # O
		Vector4i(127, 55, 7, 15), # I
		Vector4i(170, 66, 8, 14), # U
		Vector4i(298, 54, 3, 13), # R
		Vector4i(427, 75, 1, 11), # W
	]
	# This is the SheetP oracle; GClef and HitLamp have separate owners.
	renderer.tree.set_state("GClef", {"visible": false})
	var probe := HyMusicuController.new()
	if not renderer.render_musicu_frame(probe):
		return false
	var blank := player.framebuffer.surface.image.get_region(sheet)
	probe.notes = player.engine.musicu.notes.duplicate(true)
	probe.duration_pcm = player.engine.musicu.duration_pcm
	probe.start_session()
	# Right-clipped W, O's onset, then the native 4416E3 offsets while
	# the same SR01 O continues to scroll left across the staff.
	for sample in [[49, 0], [0, 0], [-1, 16], [-2, 12], [-3, 8], [-4, 4], [-5, 0]]:
		var shift := int(sample[0])
		var hit_dy := int(sample[1])
		probe.set_clock_pcm(869395 - shift * 441)
		if shift == -1:
			var result := probe.handle_key_press("o")
			if not result.get("matched", false) or int(result.get("judgment", -1)) != HyMusicuController.Judgment.GREAT:
				push_error("the loaded SR01 O must be a GREAT in the hit probe")
				return false
			probe.hit_lamp_timer = 0.0 # Keep independent HitLamp out of the SheetP crop.
		elif shift < -1:
			probe.advance_visual(1.0 / 30.0)
		if not renderer.render_musicu_frame(probe):
			return false
		var actual := player.framebuffer.surface.image.get_region(sheet)
		var expected := blank.duplicate() as Image
		for cell: Vector4i in cells:
			var origin := Vector2i(cell.x + shift, cell.y + (hit_dy if cell.w == 16 else 0))
			var stem := Vector2i(27 * (cell.z % 5), 66 if cell.z >= 5 else 0)
			var letter := Vector2i(27 * (cell.w % 10), 23 * int(cell.w / 10))
			var key := letters.image.get_pixelv(letter)
			for y in range(66):
				for x in range(mini(27, expected.get_width() - origin.x)):
					var pixel := notes.image.get_pixelv(stem + Vector2i(x, y))
					var ly := y if cell.z >= 5 else y - 43
					if ly >= 0 and ly < 23:
						var ink := letters.image.get_pixelv(letter + Vector2i(x, ly))
						if ink != key:
							pixel = ink
					if pixel != Color.BLACK:
						expected.set_pixelv(origin + Vector2i(x, y), pixel)
		if actual.get_data() != expected.get_data():
			var different := 0
			for y in range(sheet.size.y):
				for x in range(sheet.size.x):
					if actual.get_pixel(x, y) != expected.get_pixel(x, y):
						different += 1
			push_error("SR01 SheetP shift %d: %d pixels differ" % [shift, different])
			return false
	renderer.tree.set_state("GClef", {"visible": true})
	print("[PASS] SR01 SheetP O/I/U/R/W: 7 x 486x180 pixels, hit O survives five phases, both stem directions and right clip")
	return true
