extends SceneTree

func _initialize() -> void:
	print("=== Urgal Kogado Hy Musicu Rhythm Live Test (17 Songs) ===")
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	assert(sr_dir != "", "Set URGAL_SR_DIR to Symphonic Rain SR directory")

	var eng := UrgalKogadoHyEngine.new()
	assert(eng.boot(sr_dir) == OK, "Engine boot failed")

	# Verify exact judgment tier boundaries (0x6E5 / 0x1B91 / 0x3721)
	assert(HyMusicuController.judge_diff_units(0x6E4) == HyMusicuController.Judgment.GREAT)
	assert(HyMusicuController.judge_diff_units(0x6E5) == HyMusicuController.Judgment.GOOD)
	assert(HyMusicuController.judge_diff_units(0x1B90) == HyMusicuController.Judgment.GOOD)
	assert(HyMusicuController.judge_diff_units(0x1B91) == HyMusicuController.Judgment.BAD)
	assert(HyMusicuController.judge_diff_units(0x3720) == HyMusicuController.Judgment.BAD)
	assert(HyMusicuController.judge_diff_units(0x3721) == HyMusicuController.Judgment.MISS)

	# Scan all 17 songs in Song/
	var song_root := sr_dir.rstrip("/") + "/Song"
	var d := DirAccess.open(song_root)
	assert(d != null, "Cannot open Song directory")
	var dirs: PackedStringArray = PackedStringArray()
	d.list_dir_begin()
	while true:
		var fn := d.get_next()
		if fn == "": break
		if d.current_is_dir() and not fn.begins_with("."):
			dirs.append(fn)
	d.list_dir_end()
	dirs.sort()
	assert(dirs.size() == 17, "Expected 17 songs, got %d" % dirs.size())

	var total_notes := 0
	var total_lyrics := 0
	var sr01_max_score := 0
	for sd in dirs:
		assert(eng.load_song(sd), "Failed to load song " + sd)
		var res := eng.musicu.simulate_perfect_autoplay()
		total_notes += int(res["note_count"])
		total_lyrics += int(res["lyric_count"])
		assert(bool(res["passed"]) and int(res["gauge"]) == 59, "Auto-play did not reach gauge 59 on " + sd)
		# First ten GREATs total 1,250. Twenty-nine more at 215 fill the gauge;
		# only subsequent notes score 311. Independent of the scoring loop.
		var n := int(res["note_count"])
		assert(n >= 39 and int(res["score"]) == 1250 + 29 * 215 + (n - 39) * 311, "Full-gauge boundary on " + sd)
		if sd == "SR01":
			sr01_max_score = int(res["score"])

	assert(total_notes == 4676, "Expected 4676 total notes, got %d" % total_notes)
	assert(total_lyrics == 194, "Expected 194 total lyrics, got %d" % total_lyrics)
	assert(sr01_max_score == 68441, "Expected SR01 theoretical max score 68441, got %d" % sr01_max_score)
	print("[PASS] All 17 songs verified: %d notes, %d lyrics, SR01 perfect score = %d (exact +96 max-gauge formula!)" % [
		total_notes, total_lyrics, sr01_max_score
	])

	# Verify Sreffect shaders compile cleanly
	for spath in [
		"res://engines/kogado_hy/shaders/rain.gdshader",
		"res://engines/kogado_hy/shaders/ripple.gdshader",
		"res://engines/kogado_hy/shaders/halo.gdshader",
	]:
		var sh := load(spath) as Shader
		assert(sh != null and not sh.code.is_empty(), "Failed to load shader: " + spath)
	print("[PASS] Sreffect shaders (rain, ripple, halo) loaded cleanly")

	print("[ALL PASS] Urgal Musicu Rhythm + Sreffect Suite!")
	quit(0)
