extends SceneTree

const MC := preload("res://engines/kogado_hy/musicu_controller.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func chart(positions: Array) -> HyMusicuController:
	var mc := MC.new()
	for pos in positions:
		mc.notes.append({"pcm_pos": pos, "key": "d", "keysound": str(pos)})
	mc.duration_pcm = 200000
	mc.start_session()
	return mc


func _initialize() -> void:
	var mc := chart([10000])
	mc.set_clock_pcm(9000)
	mc.advance_clock(16000.0 / MC.AUDIO_UNITS_PER_SEC)
	check(mc.handle_key_press("d").get("points") == 35, "crossed note survives long frame")
	mc = chart([10000, 11000])
	mc.set_clock_pcm(11500)
	check(mc.handle_key_press("d").keysound == "10000", "same tier keeps first")
	mc = chart([8000, 11000])
	mc.set_clock_pcm(11500)
	check(mc.handle_key_press("d").keysound == "11000", "higher tier wins")
	for limit in [MC.WIN_GREAT, MC.WIN_GOOD, MC.WIN_BAD]:
		for offset in [limit - 1, limit]:
			mc = chart([30000])
			mc.set_clock_pcm(30000 + offset - 1)
			mc.advance_clock(0.01)
			var hit := mc.handle_key_press("d")
			check(hit.get("judgment", MC.Judgment.MISS) == MC.judge_diff_units(offset),
				"exclusive previous boundary %d" % offset)
			check(mc.notes[0].judged, "expired note resolved")
			mc = chart([30000])
			mc.set_clock_pcm(30000 - offset - 882)
			mc.advance_clock(0.01)
			hit = mc.handle_key_press("d")
			check(hit.get("judgment", MC.Judgment.MISS) == MC.judge_diff_units(offset),
				"inclusive current boundary %d" % offset)
			check(mc.notes[0].judged == (offset < MC.WIN_BAD), "early miss leaves note playable")
	mc = chart([10000])
	mc.advance_clock(0.3)
	mc.advance_clock(0.01)
	check(mc.counts[MC.Judgment.MISS] == 1, "expired interval is discarded")
	mc.start_session()
	mc.set_clock_pcm(30000)
	check(mc.counts[MC.Judgment.MISS] == 1, "seek does not sweep skipped notes")
	# Absolute seek and fresh owner must not inherit elapsed Timer residue.
	mc = chart([100000])
	var half_unit := 0.5 / MC.AUDIO_UNITS_PER_SEC
	mc.advance_clock(half_unit)
	mc.set_clock_pcm(123)
	mc.advance_clock(half_unit)
	check(mc.current_pcm_pos == 124, "absolute sample reset discards earlier Timer fraction")
	mc.start_session()
	mc.advance_clock(half_unit)
	mc.advance_clock(half_unit)
	check(mc.current_pcm_pos == 1 and is_zero_approx(mc._timer_unit_fraction), "reset owner accumulates unbiased integer units")
	print("Judgment interval failures=", failures)
	quit(int(failures > 0))
