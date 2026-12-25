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
		host.stop_game()
		await process_frame
		temp = null
	host.free()
	# Existing Dummy retirement margin, outside the actual window.
	await create_timer(0.12).timeout
	quit(0 if failures == 0 else 1)
