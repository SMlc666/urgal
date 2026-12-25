extends "res://tests/kogado_hy/test_hy_launcher.gd"
## Actual generated playing session; reuse the existing authored DFM/chart
## fixtures and own only the ordinary free-play and Play pointer offers.
const NaturalWindow := preload("res://tools/runtime_compare/drivers/hy_owned_natural_window.gd")


func _initialize() -> void:
	call_deferred("_run_natural")


func _run_natural() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60 # Existing generated fixture's real mixer/CPU cadence.
	var host := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(host)
	for mode: String in ["live_post_late_miss", "live_natural_neighbor", "live_natural_overlap", "live_unknown_glyph"]:
		var with_glyph := mode != "live_unknown_glyph"
		var overlap := mode == "live_natural_overlap"
		var later_judgment := mode in ["live_natural_neighbor", "live_natural_overlap"]
		var temp := DirAccess.create_temp("urgal-owned-natural-window")
		if temp == null:
			_check(false, "Create generated natural window fixture")
			break
		var game := temp.get_current_dir().path_join("game")
		host.save_root = temp.get_current_dir().path_join("saves")
		_make_title_offer_fixture(game, true, true, 0, false, true, mode)
		var song := game.path_join("Song/SR01")
		var next: int = {"live_post_late_miss": 111132, "live_natural_neighbor": 102753,
			"live_natural_overlap": 95256, "live_unknown_glyph": 352800}[mode]
		var profile := {"tag": "SR01",
			"packed_sha256": FileAccess.get_sha256(song.path_join("Song.pak")),
			"track_sha256": FileAccess.get_sha256(song.path_join("song.adp")),
			"count": 3 if with_glyph else 2, "rows": [
				{"clock": 88200, "lane": 2}, {"clock": next, "lane": 2 if later_judgment else 6}]}
		# Exercise the Python Windows Path spelling against the ordinary engine's
		# canonical root and actual playing stream; Linux fixture data also
		# verifies that a backslash spelling must never be used as a raw path.
		var spelled_game := game if with_glyph else game.replace("/", "\\")
		var witness := NaturalWindow.new(spelled_game, profile)
		_check(witness._fixture_verified and witness._track == UrgalResourcePath.child(game, "Song/SR01/song.adp"),
			"Natural source must use the same checked track identity as the engine")
		if not host.boot_game_dir(game).ok:
			_check(false, "Boot existing generated natural fixture")
			break
		var player := host.active_player
		var calls := [0]
		var capture := func(session: OwnedPointerSession) -> Dictionary:
			calls[0] += 1
			_check(session._busy and session._player == player and host.active_player == player,
				"Same actual player owns no-key window inside Play")
			return await witness.capture(session)
		var session := OwnedPointerSession.new(host, Callable(), 7000, false, false, false, false,
			true, Callable(), capture)
		var offer := {}
		var deadline := Time.get_ticks_msec() + 5000
		while Time.get_ticks_msec() < deadline:
			offer = session.observe()
			if not offer.is_empty():
				break
			await process_frame
		var played := {}
		if not offer.is_empty() and offer.candidates.has("free_play"):
			var selected := await session.submit(offer.ticket, "free_play")
			if selected.get("kind") == "action" and selected.get("state") == {"scene": "song_select", "selection": "SR01"}:
				offer = session.observe()
				if offer.get("candidates", []).has("play"):
					played = await session.submit(offer.ticket, "play")
		_check(played.get("kind") == "action" and played.get("accepted") == "play" and calls[0] == 1
			and played.get("state") == {"scene": "rhythm_ready", "selection": "SR01"}
			and host.active_player == player and witness._keys == 0
			and witness._commits == (2 if later_judgment else 1),
			"Retained no-key Play sees the first actual timeout and any later independent commit: %s" % mode)
		var observed: Dictionary = played.get("rhythm_window", {})
		_check(observed.get("status") == "observed" and observed.get("receipt") == {"trigger": "timeout",
			"tier": 0, "score_before": 0, "score_after": 0, "motion": "unresolved"},
			"Natural score receipt from ordinary generated mixer and CPU source: %s" % observed.get("receipt", observed.get("reason")))
		var trace: Variant = observed.get("trace")
		if with_glyph:
			_check(trace is Dictionary and trace.get("profile") == "hy_generated_natural"
				and NaturalWindow._trace_packet_ok(trace, "hy_generated_natural", 0)
				and NaturalWindow.project_window(observed).is_empty(),
				"Actual generated CPU frame and judgment records, never the original profile")
			if trace is Dictionary:
				var frames := 0
				var visible := 0
				var last_frame := -1
				var last_visible := -1
				var judge := -1
				var ending := -1
				for row: Dictionary in trace.records:
					if row.kind == "frame":
						frames += 1
						last_frame = row.t_us
						if row.has("note_dy"):
							visible += 1
							last_visible = row.t_us
					elif row.kind == "anchor" and row.name == "judgment":
						judge = row.t_us
					elif row.kind == "anchor" and row.name == "window_end":
						ending = row.t_us
				_check(frames > 0 and judge >= 0 and ending == last_frame and last_frame - judge >= 200_000,
					"Own the first target through a real post-judgment canvas submission: %s" % mode)
				var optics: Dictionary = observed.get("optics", {})
				var post: Dictionary = optics.get("post", {})
				_check(not optics.is_empty() and (visible == 0 and post.get("other_row_overlap", 0) > 0 if overlap
					else visible > 0 and last_visible > judge),
					"Never borrow an overlapping same-glyph neighbor; track actual post-MISS samples: %s" % mode)
				print("HY_OWNED_NATURAL_GENERATED_CPU=", JSON.stringify({"mode": mode, "frames": frames,
					"visible": visible, "last_frame_after_us": last_frame - judge,
					"last_identified_after_us": last_visible - judge if visible > 0 else null,
					"judgments": witness._commits, "optics": optics}))
		else:
			_check(trace == null and not observed.has("optics") and NaturalWindow.project_window(observed).is_empty(),
				"Missing atlas leaves optics unobserved, not the independent generated-only score")
		if observed.get("status") == "observed":
			print("HY_OWNED_NATURAL_GENERATED=", mode, " ", JSON.stringify(observed.receipt))
		if mode == "live_post_late_miss":
			_check_real_draw_layout(player)
		host.stop_game()
		await process_frame
		temp = null
	host.free()
	# Existing Dummy retirement margin, outside the actual window.
	await create_timer(0.12).timeout
	quit(0 if failures == 0 else 1)

# The live generated session above checks the natural window. These
# generated charts additionally exercise arbitrary row occurrences,
# actual renderer clipping, and real final-canvas occlusion controls.
func _check_real_draw_layout(player: KogadoHyMainPlayer) -> void:
	var renderer: HyMusicuRenderer = player.musicu_renderer
	var chart := HyMusicuController.new()
	_check(chart.load_chart_bytes("88200,1,key1,d\n132300,1.5,key1,d\n151704,1.72,key1,d".to_ascii_buffer()),
		"Generated note layout chart")
	chart.start_session()
	# Intentionally choose the second, not the profile's first row.
	var target: Dictionary = chart.notes[1]
	var atlas := renderer.surface_renderer.load_surface("SR/SongAlphabet")
	var tile := HyOriginalLayout.get_qwerty_tile(String(target.key))
	var glyph := atlas.image.get_region(Rect2i(tile * NaturalWindow.Trace.R.LETTER_SIZE, NaturalWindow.Trace.R.LETTER_SIZE))
	var points := NaturalWindow.Trace.glyph_points(glyph)
	var outcomes := {}
	var normal_x := renderer.tree.rect("SheetP").position.x + NaturalWindow.Trace.R.NOTE_ORIGIN_X
	var clip_x := renderer.tree.rect("SheetP").position.x + 9
	for sample in [["adjacent", normal_x], ["partial", clip_x - 10], ["outside", clip_x - 28],
			["clef_visible", clip_x + 4], ["clef_hidden", clip_x + 4], ["occluded_unknown", clip_x + 4],
			["outside_unknown", clip_x - 28]]:
		var mode: String = sample[0]
		chart.current_pcm_pos = (int(int(target.pcm_pos) / 441) + normal_x - int(sample[1])) * 441
		renderer.tree.set_state("GClef", {"visible": mode != "clef_hidden"})
		# A copy-equal dictionary is not the live submitted occurrence.
		var observed_target: Dictionary = target.duplicate(true) if mode.ends_with("_unknown") else target
		outcomes[mode] = _read_draw_layout(player, chart, observed_target, glyph, points)
	_check(outcomes.adjacent.get("hits") == [0] and outcomes.adjacent.get("row_count") == 1,
		"Second authored row's real non-overlap final pixels: %s" % outcomes.adjacent)
	_check(outcomes.partial.get("reason") == "partially_clipped" and outcomes.partial.get("row_count") == 1,
		"Partially clipped same actual row stays unknown: %s" % outcomes.partial)
	_check(outcomes.outside.get("reason") == "outside_aperture" and outcomes.outside.get("row_count") == 0,
		"Wholly out-of-view sheet geometry never creates a note sample: %s" % outcomes.outside)
	_check(outcomes.clef_visible.get("clef_overlap") == true and outcomes.clef_visible.get("hits") != [0]
		and outcomes.clef_hidden.get("clef_overlap") == false and outcomes.clef_hidden.get("hits") == [0],
		"Actual later GClef paint occludes the same note, hidden control restores visible ink: %s" % outcomes)
	_check(outcomes.occluded_unknown.get("reason") == "target_unverified"
		and outcomes.outside_unknown.get("reason") == "target_unverified",
		"A copied equal row can't borrow an actual placement or the outside geometry: %s" % outcomes)
	var overlapping := HyMusicuController.new()
	_check(overlapping.load_chart_bytes("88200,1,key1,d\n132300,1.5,key1,d\n132741,1.505,key1,d".to_ascii_buffer()),
		"Generated overlapping chart")
	overlapping.start_session()
	overlapping.current_pcm_pos = int(overlapping.notes[1].pcm_pos)
	outcomes.overlap = _read_draw_layout(player, overlapping, overlapping.notes[1], glyph, points)
	_check(outcomes.overlap.get("reason") == "other_row_overlap" and outcomes.overlap.get("row_count") == 1,
		"Actual neighboring identical glyph cannot supply another row's sample: %s" % outcomes.overlap)
	print("HY_NOTE_LAYOUT_GENERATED=", JSON.stringify(outcomes))


func _read_draw_layout(player: KogadoHyMainPlayer, chart: HyMusicuController, target: Dictionary,
		glyph: Image, points: Array[Vector2i]) -> Dictionary:
	var renderer: HyMusicuRenderer = player.musicu_renderer
	var fb: UrgalFramebuffer = player.framebuffer
	var submitted := []
	var layouts := []
	var on_canvas := func(seq: int, stamp: int, image: Image) -> void:
		submitted.append([seq, stamp, image])
	var on_layout := func(bound_fb: UrgalFramebuffer, bound_chart: HyMusicuController, seq: int, layout: Dictionary) -> void:
		_check(bound_fb == fb and bound_chart == chart and layout.get("source_chart") == chart and submitted.size() == 1
			and submitted[0][0] == seq and is_same(submitted[0][2], fb.surface.image),
			"Draw layout is attached to that exact actual CPU submission")
		layouts.append(layout)
	fb.canvas_submitted.connect(on_canvas)
	renderer.musicu_note_layout_submitted.connect(on_layout)
	var before := fb.perf_submit_sequence
	var offscreen := renderer.capture_musicu_frame(chart)
	_check(offscreen != null and submitted.is_empty() and layouts.is_empty()
		and fb.perf_submit_sequence == before, "Offscreen generated frame provides no submit receipt")
	_check(renderer.render_musicu_frame(chart) and submitted.size() == 1 and layouts.size() == 1
		and fb.perf_submit_sequence == before + 1, "Exactly one actual generated CPU submit and layout")
	_check(offscreen != null and offscreen.get_data() == fb.surface.image.get_data(),
		"The observation-only row receipt leaves every generated CPU pixel unchanged")
	fb.canvas_submitted.disconnect(on_canvas)
	renderer.musicu_note_layout_submitted.disconnect(on_layout)
	if layouts.size() != 1:
		return {}
	var layout: Dictionary = layouts[0]
	var scope := NaturalWindow.Trace.note_crop_scope(layout, target, fb.surface.image.get_size())
	var row_count := 0
	for row: Dictionary in layout.rows:
		row_count += int(is_same(row.row, target))
	if scope.has("bounds"):
		var crop := fb.surface.image.get_region(scope.bounds)
		var hits := NaturalWindow.Trace.displacements(crop, glyph, points,
			Vector2i(0, -NaturalWindow.Trace.MIN_CAPTURE_DY), Rect2i(Vector2i.ZERO, crop.get_size()),
			NaturalWindow.Trace.MIN_CAPTURE_DY, NaturalWindow.Trace.MAX_CAPTURE_DY)
		return {"hits": hits, "row_count": row_count, "clef_overlap": scope.clef_overlap}
	return {"reason": scope.reason, "row_count": row_count}
