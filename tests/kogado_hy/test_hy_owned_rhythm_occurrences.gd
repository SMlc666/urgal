extends "res://tests/kogado_hy/test_hy_launcher.gd"

const RuntimeForms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

# Generated-only audit of the existing one-note witness. All ordinary
# gestures come from the current offered path and live chart projection.
const Sequence := preload("res://tools/runtime_compare/drivers/hy_owned_rhythm_occurrences.gd")
const KEY_BUS := &"GeneratedRhythmKeyOnly"
const RETURN_MODES := ["normal", "flat", "silent", "gap", "normal-alt",
	"visual-normal", "visual-clef", "visual-upper", "visual-hidden", "multi", "visual-hidden-partial",
	"visual-hidden-quiet", "series-normal", "series-late", "series-gap", "series-overlap", "series-alt",
	"series-ink-reference", "series-ink-vanish", "series-ink-cover"]
const COVER := Rect2i(48, 42, 78, 111) # Authored test panel, local to the score sheet.
const COVER_MARK := Color8(245, 133, 73)
const SERIES_SCORES := {12: 260, 13: 260, 14: 260, 15: 0, 16: 165, 17: 260, 18: 260, 19: 260}


static func _series(mode: String) -> Array:
	# Generated authored source manifest: PCM, chart key, projected key,
	# keysound. Used to write asset bytes and to qualify the live chart,
	# never as an input script. Normal collapses alternate keyboard rows.
	if mode == "series-alt":
		return [[69300, "v", "f", "key1"], [137480, "e", "d", "key2"], [213444, "u", "j", "key3"]]
	var rows := [[54000, "d", "d", "key1"], [120940, "j", "j", "key2"],
		[187160, "f", "f", "key3"], [253640, "k", "k", "key4"]]
	if mode == "series-overlap":
		rows[3] = [187232, "f", "f", "key4"]
	return rows


class FlatVisualModel extends HyMusicuController:
	var source: HyMusicuController
	var flat_index := 1
	var disappear := false
	func get_visible_notes(ahead: int = 264600, behind: int = 44100) -> Array[Dictionary]:
		var out := source.get_visible_notes(ahead, behind)
		for i in out.size():
			if is_same(out[i], source.notes[flat_index if flat_index >= 0 else source.notes.size() - 1]):
				if disappear:
					if out[i].judged:
						out.remove_at(i)
					break
				out[i] = out[i].duplicate()
				# Drop bounce only from the visual copy; never touch receiver
				# timing, judgment or the actual row and score.
				out[i].hit_visual_tick = -1
		return out


class FlatRenderer extends HyMusicuRenderer:
	var view := FlatVisualModel.new()
	var cover_last := false

	func render_musicu_frame(chart: HyMusicuController, tick: int = 0, publish: bool = true) -> bool:
		if cover_last:
			tree.set_state("FrameRight", {"visible": not chart.notes.is_empty() and chart.notes.back().judged})
		return super.render_musicu_frame(chart, tick, publish)

	func _render_scrolling_notes(chart: HyMusicuController, sheet: Rect2i) -> void:
		if cover_last or chart.notes.size() < 2:
			super._render_scrolling_notes(chart, sheet)
			return
		view.source = chart
		view.current_pcm_pos = chart.current_pcm_pos
		view._visual_tick = chart._visual_tick
		super._render_scrolling_notes(view, sheet)


class SecondVisualFoil extends HyMusicuRenderer:
	var kind := ""
	var _flat_clef := false
	var _hide_clef := false
	var _transparent := UrgalSurface.new(96, 240, Color.TRANSPARENT)

	func render_musicu_frame(chart: HyMusicuController, tick: int = 0, publish: bool = true) -> bool:
		if chart.notes.size() != 2:
			return super.render_musicu_frame(chart, tick, publish)
		var first := int(chart.notes[0].get("hit_visual_tick", -1))
		var second := int(chart.notes[1].get("hit_visual_tick", -1))
		_flat_clef = kind == "clef" and second >= 0
		var between := first >= 0 and chart._visual_tick > first + RhythmWindow.MAX_TICKS \
			and (second < 0 or chart._visual_tick <= second + RhythmWindow.MAX_TICKS)
		_hide_clef = kind == "hidden" and between
		var background := song_bg_surface
		if kind == "upper" and between:
			song_bg_surface = null # Only this paint omits the still loaded authored source.
		var rendered := super.render_musicu_frame(chart, tick, publish)
		song_bg_surface = background
		return rendered

	func _clef_surface(source: UrgalSurface) -> UrgalSurface:
		if _hide_clef:
			return _transparent # Unknown neutral ink, not certified stationary motion.
		if not _flat_clef:
			return super._clef_surface(source)
		var phase := _clef_phase
		_clef_phase = 2
		var neutral := super._clef_surface(source)
		_clef_phase = phase
		return neutral


static func _make_owned_pair(game: String, kind: String, shape: int, returning := false, authored := []) -> void:
	var art := {}
	if kind.begins_with("series-ink-"):
		var sheet := UrgalSurface.new(486, 180, Color8(70, 83, 97))
		for y in range(12, 180, 13):
			sheet.fill_rect(Rect2i(0, y, 486, 1), Color8(102, 114, 126))
		art["SongSheet"] = sheet.image.save_png_to_buffer()
		if kind == "series-ink-cover":
			var cover := sheet.image.get_region(COVER)
			cover.set_pixelv(Vector2i.ZERO, COVER_MARK) # Outside the tested note footprint.
			art["SongFrameRight"] = cover.save_png_to_buffer()
	_make_title_offer_fixture(game, true, not returning, 0, false, not returning,
		"return_pair" if returning else "live", "", -1, art)
	for code in ["SR01", "SR02"]:
		var directory := game.path_join("Song/" + code)
		var chart := "88200,1,key1,d\n208880,2.368,key2,j" if shape == 0 else "107100,1.214,key2,v\n237356,2.691,key1,e"
		if kind == "ambiguous":
			chart += "\n208920,2.369,key2,j\n306000,3.469,key1,v" if shape == 0 else \
				"\n237390,2.692,key1,e\n306000,3.469,key2,d"
		var quiet_second := kind in ["silent", "multi", "hidden-quiet"]
		var bank := {"key1": _cue(440, quiet_second and shape == 1), "key2": _cue(660, quiet_second and shape == 0)}
		if not authored.is_empty():
			chart = ""
			bank.clear()
			for i in authored.size():
				var row: Array = authored[i]
				chart += "%d,%.7f,%s,%s\n" % [row[0], float(row[0]) / HyMusicuController.AUDIO_UNITS_PER_SEC, row[3], row[1]]
				bank[row[3]] = _cue(440 + 110 * i, kind == "series-late" and i + 1 == authored.size())
		_write_pack_entries(directory.path_join("Song.pak"), {
			"songtitle": UrgalSurface.new(100, 25, Color.ORANGE).image.save_png_to_buffer(),
			"song": chart.to_ascii_buffer(),
			"songbg": UrgalSurface.new(640, 300, Color.CHARTREUSE).image.save_png_to_buffer()})
		_write_pack_entries(directory.path_join("Key.pak"), bank)


static func _cue(hz: int, blank: bool) -> PackedByteArray:
	# The detached bank loader accepts ADP1, not WAV. Codec-floor
	# alternation in the negative keeps the bank valid and voice started.
	var adp := _generated_rhythm_adp(3072)
	if not blank:
		var half := int(4000.0 / hz)
		for i in range(16, adp.size()):
			adp[i] = 0x77 if int(i / half) % 2 == 0 else 0xff
	return adp


static func _setup_pair_player(p: KogadoHyMainPlayer, kind: String) -> void:
	var foil: HyMusicuRenderer
	if kind in ["flat", "multi", "series-late", "series-ink-vanish", "series-ink-cover"]:
		var flat := FlatRenderer.new()
		flat.view.flat_index = -1 if kind.begins_with("series-") else (0 if kind == "multi" else 1)
		flat.view.disappear = kind == "series-ink-vanish"
		flat.cover_last = kind == "series-ink-cover"
		foil = flat
	elif kind in ["clef", "upper", "hidden", "hidden-partial", "hidden-quiet"]:
		foil = SecondVisualFoil.new()
		foil.kind = "hidden" if kind.begins_with("hidden") else kind
	if foil != null:
		foil.configure(p.surface_renderer)
		var form := p.engine.get_dfm_form("TMusicUnit")
		if kind == "series-ink-cover":
			form = form.duplicate(true)
			var position := RuntimeForms.MUSIC_SHEET_POS + COVER.position
			for node: Dictionary in form.children:
				if node.name == "FrameRight":
					node.props.merge({"OffsetX": position.x, "OffsetY": position.y,
						"SizeX": COVER.size.x, "SizeY": COVER.size.y, "Visible": false}, true)
		foil.set_musicu_form(form)
		p.musicu_renderer = foil
	AudioServer.add_bus()
	AudioServer.set_bus_name(AudioServer.bus_count - 1, KEY_BUS)
	for node: AudioStreamPlayer in p.audio_mgr.keysound_pool:
		node.bus = KEY_BUS
	p.system_data.unlocked_bgm.assign([1, 2])


func _sample_pair(session: OwnedPointerSession, kind: String, bound: Dictionary, sealed: Dictionary,
		visual := false, partial_visual := false, authored := []) -> Dictionary:
	var p := session._player
	var owner := session._rhythm_owner()
	var chart := p.engine.musicu
	bound.chart = chart
	var key := func(_symbol: String, _stamp: int) -> void: bound.keys += 1
	var commit := func(pcm: int, _key: String, tier: int, delta: int, _stamp: int) -> void:
		if tier in [HyMusicuController.Judgment.GREAT, HyMusicuController.Judgment.GOOD] and delta > 0:
			bound.commits.append([pcm, tier, delta])
			if (kind == "gap" and bound.commits.size() == 2) \
					or (kind == "series-gap" and bound.commits.size() == authored.size()):
				_drop_note_frame.call_deferred()
	chart.note_committed.connect(commit)
	chart.key_received.connect(key)
	var cover := {"ages": 0}
	var submitted := _verify_cover.bind(p, chart, cover)
	if kind == "series-ink-cover":
		p.framebuffer.canvas_submitted.connect(submitted)
	var window := Sequence.new()
	sealed.episode = await window.capture(session, KEY_BUS, visual, partial_visual, authored, kind.begins_with("series-ink-"))
	if kind == "series-ink-cover":
		p.framebuffer.canvas_submitted.disconnect(submitted)
	sealed.old_first = window.first_window
	chart.note_committed.disconnect(commit)
	chart.key_received.disconnect(key)
	sealed.owner = not owner.is_empty() and owner == session._rhythm_owner()
	if not authored.is_empty():
		var attributable: bool = true
		if kind == "series-overlap":
			attributable = bound.keys == 0 and bound.commits.is_empty()
		elif sealed.episode.get("status") == "observed" or kind == "series-ink-cover":
			attributable = bound.keys == authored.size() and bound.commits.size() == authored.size()
			for i in bound.commits.size():
				attributable = attributable and i < authored.size() and bound.commits[i][0] == authored[i][0]
		if not attributable or (kind == "series-ink-cover" and cover.ages != 5):
			sealed.episode = {"status": "not_run", "reason": "unverified_scope", "end": true}
	return sealed.episode


# Confirm actual cover pixels and exact background-like footprint in the
# control. A logical visibility flag alone cannot validate the foil.
static func _verify_cover(_seq: int, _stamp: int, image: Image, p: KogadoHyMainPlayer,
		chart: HyMusicuController, seen: Dictionary) -> void:
	var row: Dictionary = chart.notes.back()
	var onset: int = row.get("hit_visual_tick", -1)
	if onset < 0 or seen.ages >= 5 or chart._visual_tick - onset != seen.ages:
		return
	var sheet := p.musicu_renderer.tree.rect("SheetP")
	var lane := HyOriginalLayout.get_qwerty_tile(row.key).x
	var x := RhythmWindow.Trace.glyph_pos(sheet.position, lane, row.pcm_pos, chart.current_pcm_pos).x
	var region := Rect2i(Vector2i(x, sheet.position.y + HyOriginalLayout.MUSIC_NOTE_Y[lane]),
		HyMusicuRenderer.NOTE_SIZE + Vector2i(0, 16))
	var backing := p.surface_renderer.load_surface("SR/SongSheet")
	if backing != null and sheet.encloses(region) and image.get_pixelv(sheet.position + COVER.position) == COVER_MARK \
			and image.get_region(region).get_data() == backing.image.get_region(
				Rect2i(region.position - sheet.position, region.size)).get_data():
		seen.ages += 1


static func _stage_return_pair(game: String, mode: String) -> void:
	var authored := _series(mode) if mode.begins_with("series-") else []
	_make_owned_pair(game, mode if not authored.is_empty() else mode.trim_prefix("visual-").trim_suffix("-alt"),
		int(mode.ends_with("-alt")), true, authored)


func _prepare_return_pair(p: KogadoHyMainPlayer, mode: String) -> Callable:
	var authored := _series(mode) if mode.begins_with("series-") else []
	var kind := mode if not authored.is_empty() else mode.trim_prefix("visual-").trim_suffix("-alt")
	_setup_pair_player(p, kind)
	var visual := mode.begins_with("visual-") or not authored.is_empty()
	var partial_visual := kind in ["hidden-partial", "hidden-quiet"]
	return func(session: OwnedPointerSession) -> Dictionary:
		# Each ordinary Play obtains its own bounded same-transport episode.
		return await _sample_pair(session, kind, {"chart": null, "commits": [], "keys": 0}, {}, visual, partial_visual, authored)


func _audit_case(kind: String, shape: int) -> Dictionary:
	var temp := DirAccess.create_temp("urgal-owned-note-audit")
	if temp == null:
		return {}
	var game := temp.get_current_dir().path_join("game")
	_make_owned_pair(game, kind, shape)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = temp.get_current_dir().path_join("saves")
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		host.free()
		return {}
	var p := host.active_player as KogadoHyMainPlayer
	_setup_pair_player(p, kind)
	var transport := p._performance
	var sealed := {"episode": {}, "old_first": {}, "owner": false, "final": -1, "result": false}
	var bound := {"chart": null, "commits": [], "keys": 0}
	var finish := func(_request: int, source: HyMusicuController, summary: Dictionary) -> void:
		if source == bound.chart and summary.get("aborted") == false \
				and summary.get("note_count") == (4 if kind == "ambiguous" else 2):
			sealed.final = summary.score
			sealed.result = true
	transport.result_delivered.connect(finish)
	var play_media := _sample_pair.bind(kind, bound, sealed)
	var session := OwnedPointerSession.new(host, Callable(), 5000, false, false, false, false,
		true, Callable(), play_media)
	var first := {}
	var deadline_title := Time.get_ticks_msec() + 5000
	while first.is_empty() and Time.get_ticks_msec() < deadline_title:
		await process_frame
		first = session.observe()
	var route := {}
	var visits := {}
	for _step in 8:
		var offer := session.observe()
		if offer.is_empty() or offer.candidates.is_empty():
			printerr("audit no fresh offer: ", p.app_state, " ", p._performance.error)
			break
		var action: String = offer.candidates[0]
		for candidate: String in offer.candidates:
			if candidate == "play" or action != "play" and int(visits.get(candidate, 0)) < int(visits.get(action, 0)):
				action = candidate
		var receipt := await session.submit(offer.ticket, action)
		if action == "play":
			route = receipt
			break
		if receipt.get("kind") != "action":
			printerr("audit control refused: ", action, " ", receipt, " ", p._performance.error)
			break
		visits[action] = int(visits.get(action, 0)) + 1
	var deadline := Time.get_ticks_msec() + (6500 if kind == "ambiguous" else 4500)
	while not sealed.result and Time.get_ticks_msec() < deadline and host.active_player == p:
		await process_frame
	sealed.owner = sealed.owner and route.get("kind") == "action" and route.get("accepted") == "play"
	var returned := session.observe()
	sealed.result = sealed.result and returned.get("state", {}).get("scene") == "song_select" \
		and not returned.get("candidates", PackedStringArray()).is_empty()
	if not sealed.owner:
		printerr("audit Play state ", route.get("kind"), " ", route.get("reason"), " ", p._performance.error)
	transport.result_delivered.disconnect(finish)
	host.stop_game()
	AudioServer.remove_bus(AudioServer.get_bus_index(KEY_BUS))
	host.free()
	await create_timer(0.12).timeout
	if kind == "ambiguous":
		_check(bound.keys == 1 and bound.commits.size() == 1 and sealed.result and sealed.final == 35,
			"ambiguous second row cannot redirect ordinary input to an unrelated later playable row")
	else:
		_check(bound.keys == 2 and bound.commits.size() == 2 and bound.commits[0][0] < bound.commits[1][0]
			and bound.commits[0].slice(1) == [HyMusicuController.Judgment.GREAT, 35]
			and bound.commits[1].slice(1) == [HyMusicuController.Judgment.GREAT, 55],
			"two distinct ordinary receiver commits, not a natural MISS or endpoint inference")
	print("HY_OWNED_NOTE_EPISODE ", JSON.stringify({"case": kind, "shape": shape, "proof": sealed}))
	return sealed


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-hy-owned-rhythm-return-v1":
		var index := int(args[2]) if args.size() == 3 else -1 # The existing runner validates this variant.
		var score: int = SERIES_SCORES.get(index, 90)
		call_deferred("_run_owned_rhythm_return", args.slice(1), RETURN_MODES, _stage_return_pair,
			_prepare_return_pair, score)
	else:
		call_deferred("_audit")


static func _drop_note_frame() -> void:
	OS.delay_msec(int(RhythmWindow.MAX_GAP_US / 1000) + 50)


func _audit() -> void:
	if AudioServer.get_driver_name() != "Dummy" or DisplayServer.get_name() != "headless" \
			or not OS.get_environment("URGAL_SR_DIR").is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty():
		quit(2)
		return
	Engine.max_fps = 60
	root.size = Vector2i(640, 480)
	var args := OS.get_cmdline_user_args()
	if args.size() > 1 or (args.size() == 1 and args[0] != "--alternate"):
		quit(2)
		return
	var shape := int(not args.is_empty())
	var normal := await _audit_case("normal", shape)
	var flat := await _audit_case("flat", shape)
	var quiet := await _audit_case("silent", shape)
	var gap := await _audit_case("gap", shape)
	var ambiguous := await _audit_case("ambiguous", shape)
	for candidate in [normal, flat, quiet, gap]:
		_check(candidate.get("owner") == true and candidate.get("result") == true
			and candidate.get("old_first", {}).get("status") == "observed"
			and candidate.old_first == normal.old_first and candidate.get("final") == 90,
			"Verified ordinary Play, same old first note and same real natural result")
	for candidate in [normal, flat, quiet]:
		var episode: Dictionary = candidate.get("episode", {})
		var rows: Array = episode.get("rows", [])
		_check(episode.get("status") == "observed" and rows.size() == 2 and episode.get("end") == true,
			"Exactly two complete observed note rows")
		if rows.size() == 2:
			var expected_first := {"ordinal": 1, "judge": "great", "points": 35, "motion": "bounced", "key_mix": "present"}
			var expected_second := {"ordinal": 2, "judge": "great", "points": 55,
				"motion": "stationary" if is_same(candidate, flat) else "bounced",
				"key_mix": "quiet" if is_same(candidate, quiet) else "present"}
			_check(rows[0].fields == expected_first and rows[1].fields == expected_second,
				"Later CPU motion and isolated PCM are checked separately from score")
	_check(gap.get("episode") == {"status": "not_run", "reason": "post_hit_paint_gap", "end": true},
		"No partial prefix or silent result after losing actual later frames")
	_check(ambiguous.get("owner") == true and ambiguous.get("episode", {}).get("status") == "not_run"
		and not ambiguous.episode.has("rows"), "An unbound second note is unknown, not an omitted event")
	quit(int(failures != 0))
