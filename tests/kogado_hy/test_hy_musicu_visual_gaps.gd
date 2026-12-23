extends SceneTree
## Runtime-generated archives, actual codec/transport/Window and raster. The
## optional mode enforces currently missing port behavior, not a golden capture.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const SONG := "SR17"
const FREE_BG := Color8(37, 83, 146)
const STORY_BG := Color8(138, 71, 109)
const NOTE_INK := Color8(231, 22, 195)
const CLEF_INK := Color8(226, 110, 32)
# Expected half-open bounds of the generated orange stripe inside GClef.
# This is an independent fixture oracle, not the renderer's current phase.
const CLEF_STRIPE_BOUNDS := [
	Vector4i(36, 82, 51, 138), Vector4i(34, 76, 51, 141), Vector4i(32, 70, 52, 145),
	Vector4i(30, 64, 53, 149), Vector4i(28, 58, 53, 152), Vector4i(26, 52, 54, 155),
	Vector4i(24, 45, 54, 158),
]
const CHART := "0,0,@,L\n0,0,key1,e\n352800,4,key1,s"
const BG_SAMPLE := Vector2i(410, 200)
const MIX_PROBE_FRAMES := 4096
var failures := 0
var _fixtures: DirAccess


func _initialize() -> void:
	call_deferred("_run")


func _need(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _file(path: String, bytes: PackedByteArray) -> bool:
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		return false
	out.store_buffer(bytes)
	return out.get_error() == OK


func _pack(path: String, entries: Dictionary) -> bool:
	# Minimal raw-entry HyPack 0x0300, exactly the 16-byte header and
	# 48-byte manifest rows covered by the native codec tests.
	var header := PackedByteArray()
	header.resize(16)
	header.fill(0)
	for i in 6:
		header[i] = "HyPack".to_ascii_buffer()[i]
	header.encode_u16(6, 0x0300)
	header.encode_u32(12, entries.size())
	var payload := PackedByteArray()
	var table := PackedByteArray()
	table.resize(entries.size() * 48 + 2)
	table.fill(0)
	var row := 0
	for path_name: String in entries:
		var entry: PackedByteArray = entries[path_name]
		var name := path_name.get_basename().to_ascii_buffer()
		var ext := path_name.get_extension().to_ascii_buffer()
		for i in name.size():
			table[row + i] = name[i]
		for i in ext.size():
			table[row + 21 + i] = ext[i]
		table.encode_u32(row + 24, payload.size())
		table.encode_u32(row + 28, entry.size())
		table.encode_u32(row + 32, entry.size())
		payload.append_array(entry)
		row += 48
	header.encode_u32(8, payload.size())
	header.append_array(payload)
	header.append_array(table)
	return _file(path, header)


func _adp(samples: int) -> PackedByteArray:
	var data := "ADP1".to_ascii_buffer()
	data.resize(16 + int(samples / 2))
	for i in range(16, data.size()):
		# Fixed-step ADP ramp and back down, yielding audible, bounded generated PCM.
		data[i] = 0x33 if (i - 16) % 128 < 64 else 0xbb
	data.encode_u32(4, samples)
	data.encode_u32(8, 8000)
	data.encode_u32(12, 1)
	return data


func _make_suite() -> bool:
	_fixtures = DirAccess.create_temp("urgal-musicu-visual-fixture")
	if _fixtures == null:
		return false
	var song_dir := _fixtures.get_current_dir().path_join("Song").path_join(SONG)
	if DirAccess.make_dir_recursive_absolute(song_dir) != OK:
		return false
	for path in ["Song.pak", "Event2.pak"]:
		var img := UrgalSurface.new(640, 300, FREE_BG if path == "Song.pak" else STORY_BG)
		if not _pack(song_dir.path_join(path), {"Song.txt":"Synthetic\nTitle\nOwned".to_ascii_buffer(),
				"song.csv":CHART.to_ascii_buffer(), "songbg.png":img.image.save_png_to_buffer()}):
			return false
	return _pack(song_dir.path_join("Key.pak"), {"key1.adp":_adp(6400)}) \
		and _file(song_dir.path_join("song.adp"), _adp(48000))


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	root.push_input(event, true)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	root.push_input(release, true)


func _click_config(p: KogadoHyMainPlayer, id: String, slider := -1) -> void:
	var target: Rect2i = p.system_ui_renderer.config_layout.rect(id)
	_need(target.has_area(), "Config has active Musicu control: " + id)
	var point := target.get_center()
	if slider >= 0:
		point.x = target.position.x + 4 if slider == 0 else target.end.x - 4
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = Vector2(point) + Vector2(0.5, 0.5)
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _new_player() -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		return null
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.engine.profile = SrTitleProfile.new()
	p.engine.musicu = HyMusicuController.new()
	p.engine.vm = SR01ScriptVM.new()
	p.engine.game_dir = _fixtures.get_current_dir()
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.audio_mgr.configure(p.engine.codec, p.vfs, p.engine.profile)
	p._connect_vm_signals()
	p.system_data.unlocked_bgm.append(17)
	# Deterministic logical timer, not an audio-device or sound-clock test.
	var ink := Image.create_empty(4, 5, false, Image.FORMAT_RGBA8)
	ink.fill(Color.WHITE)
	p.surface_renderer.font._glyph_cache[76] = {"img": ink, "off": Vector2i(1, -4), "adv": 8}

	var sr := p.surface_renderer
	var notes := UrgalSurface.new(135, 132, Color.GREEN)
	for ty in 2:
		for tx in 5:
			notes.fill_rect(Rect2i(tx * 27 + 4, ty * 66 + 3, 3, 4), NOTE_INK)
	var clef := UrgalSurface.new(64, 160, Color.GREEN)
	clef.fill_rect(Rect2i(16, 30, 20, 75), CLEF_INK)
	sr._surface_cache["SR/SongNote"] = notes
	sr._surface_cache["SR/SongGclef"] = clef
	return p


func _wait_track(p: KogadoHyMainPlayer) -> bool:
	# Only a readiness deadline for the actual async loader. No timing/quality
	# claim depends on worker speed; phase measurements begin after start.
	var deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < deadline and p._performance.pending:
		await process_frame
	return p.app_state == p.AppState.MUSICU and p._performance.error.is_empty() and p.engine.musicu.is_playing



func _launch_fixture_role(p: KogadoHyMainPlayer, story: bool) -> bool:
	if story:
		p.app_state = p.AppState.AVG
		p.engine.vm.code = PackedByteArray([0x7c, 0])
		p.engine.vm.stack.assign([217]) # authored SR17 mode 2 / Event2
		_need(p.engine.vm.step() and p.engine.vm.waiting_rhythm and p.musicu_return_to_avg,
			"real 0x7c enters story rhythm and retains its VM wait")
	else:
		_need(p.open_song_select() and p.selected_song_code() == SONG, "isolated actual Free Play selection")
		_key(KEY_ENTER)
		_need(p.app_state == p.AppState.MUSICU and not p.musicu_return_to_avg, "real Window input begins Free Play")
		p._process(33.0 / 30.0) # finish existing Wait fade, not as a judgment delta
	var ready := await _wait_track(p)
	_need(ready, "sound transport starts the actual prepared chart (story=%s): %s" % [story, p._performance.error])
	return ready


func _option_capture(bus_name: StringName) -> AudioEffectCapture:
	var bus := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(bus, bus_name)
	var capture := AudioEffectCapture.new()
	AudioServer.add_bus_effect(bus, capture)
	return capture


func _option_mixed_peaks(main: AudioEffectCapture, key: AudioEffectCapture) -> Vector2:
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline and (not main.can_get_buffer(MIX_PROBE_FRAMES) or not key.can_get_buffer(MIX_PROBE_FRAMES)):
		await create_timer(0.008).timeout
	if not main.can_get_buffer(MIX_PROBE_FRAMES) or not key.can_get_buffer(MIX_PROBE_FRAMES):
		return Vector2(-1.0, -1.0)
	var peaks := Vector2.ZERO
	for frame in main.get_buffer(MIX_PROBE_FRAMES):
		peaks.x = maxf(peaks.x, maxf(absf(frame.x), absf(frame.y)))
	for frame in key.get_buffer(MIX_PROBE_FRAMES):
		peaks.y = maxf(peaks.y, maxf(absf(frame.x), absf(frame.y)))
	return peaks


func _check_music_option_routes() -> void:
	# Choose opposing switches and change them on each side. A fixture that
	# selects both ON could pass even if the entry lanes read the same field.
	for profile in [[true, true], [true, false], [false, true], [false, false]]:
		var story: bool = profile[0]
		var auto_adv: bool = profile[1]
		var automatic := story == auto_adv
		var label := "story=%s adventure_auto=%s" % [story, auto_adv]
		var p := _new_player()
		if p == null:
			_need(false, "asset-free option host")
			continue
		# A previous stage's mixer retirement (not its scene tree teardown)
		# can still emit a short ramp. Never attribute that to this option.
		var main_name := StringName("OptionBacking_%s_%s" % [story, auto_adv])
		var key_name := StringName("OptionKeyboard_%s_%s" % [story, auto_adv])
		var main := _option_capture(main_name)
		var key := _option_capture(key_name)
		p.audio_mgr.bgm_player.bus = main_name
		for voice in p.audio_mgr.keysound_pool:
			voice.bus = key_name
		p.open_config_menu(p.AppState.TITLE)
		_click_config(p, "timing_timer")
		_click_config(p, "auto_adv_on" if auto_adv else "auto_adv_off")
		_click_config(p, "auto_free_off" if auto_adv else "auto_free_on")
		_click_config(p, "rank_hard")
		if not auto_adv:
			_click_config(p, "rank_normal")
		_click_config(p, "main_vol", 0 if auto_adv else 100)
		_click_config(p, "key_vol", 100 if auto_adv else 0)
		_click_config(p, "cfg_exit")
		var saved := HyConfigState.new()
		_need(saved.load_from_sandbox(p.saves) and saved.auto_adv == int(auto_adv)
			and saved.auto_free == int(not auto_adv) and saved.rank == (2 if auto_adv else 1)
			and saved.main_vol == (0 if auto_adv else 100) and saved.key_vol == (100 if auto_adv else 0),
			"real Config controls persist opposing roles, rank and gains: " + label)
		if await _launch_fixture_role(p, story):
			var mc := p.engine.musicu
			var expected_key := "e" if auto_adv else "d"
			if not automatic:
				_key(KEY_D if expected_key == "e" else KEY_E)
				_need(not mc.notes[0].judged and mc.score == 0, "unprojected key must not score: " + label)
			main.clear_buffer()
			key.clear_buffer()
			if automatic:
				p._process(0.0) # Audio transport owns clock; no key gesture.
			else:
				_key(KEY_E if expected_key == "e" else KEY_D)
			var note := mc.notes[0]
			var slot := p.audio_mgr._keysound_ids.find("key1")
			_need(note.chart_key == "e" and note.key == expected_key and note.automatic == automatic
				and note.judged and note.judgment == mc.Judgment.GREAT and mc.score == (0 if automatic else 35)
				and mc.gauge == 21 and mc.counts[mc.Judgment.GREAT] == (0 if automatic else 1)
				and p.audio_mgr._pool_cursor == 1 and slot >= 0
				and p.audio_mgr.keysound_pool[slot].stream == p.audio_mgr.get_keysound_stream("key1"),
				"the actual chart judges once with that entry's autoplay and the selected rank: " + label)
			var mix := await _option_mixed_peaks(main, key)
			var loud := mix.y if auto_adv else mix.x
			var quiet := mix.x if auto_adv else mix.y
			_need(loud >= 0.015 and quiet >= 0.0 and quiet < 0.001,
				"actual software mix isolates MainSound and Keyboard: %s peaks=%s" % [label, mix])
			print("Musicu Option stage: %s key=%s score=%d Main/Key=%s" % [label, note.key, mc.score, mix])
		p._performance.retire()
		p.audio_mgr.stop_all()
		p.free()
		AudioServer.remove_bus(AudioServer.get_bus_index(key_name))
		AudioServer.remove_bus(AudioServer.get_bus_index(main_name))


func _motion(p: KogadoHyMainPlayer, early := true, exact_ticks := false) -> Dictionary:
	var mc := p.engine.musicu
	var image := p.framebuffer.surface.image
	# 'd' is the first authored key. Its stem marker starts at sheet start
	# + (84+4, 65+3). With PCM zero no horizontal motion can explain a
	# change at this exact key event.
	if not early:
		p._process(0.11)
		p._process(0.01)
	var x := 154 + 84 + 4 - int(mc.current_pcm_pos / 441)
	var y := 300 + 65 + 3
	var clef := Rect2i(132, 240, 86, 220)
	var before_clef := image.get_region(clef).get_data()
	var clean_clef := _count_color(image, clef, CLEF_INK)
	var clef_bounds := p.musicu_renderer.tree.rect("GClef")
	var neutral_clef := _clef_pose(image, clef_bounds) if exact_ticks else -1
	var note_was_visible := image.get_pixel(x, y) == NOTE_INK
	var cursor := mc.current_pcm_pos
	var key_voice_before := p.audio_mgr._pool_cursor
	var staff_before := image.get_region(Rect2i(0, 300, 640, 180)).get_data()
	_need(mc.score == 0 and not mc.notes[0].judged and "key1" not in p.audio_mgr._keysound_ids,
		"pre-key negative control: no award or queued key sound")
	var before_key_submit := p.framebuffer.perf_submit_sequence
	_key(KEY_D)
	var staff_at_hit := image.get_region(Rect2i(0, 300, 640, 180)).get_data()
	var key1 := p.audio_mgr.get_keysound_stream("key1")
	var slot := p.audio_mgr._keysound_ids.find("key1")
	var one_key_voice := p.audio_mgr._pool_cursor == key_voice_before + 1 and key1 != null \
		and slot >= 0 and p.audio_mgr.keysound_pool[slot].stream == key1
	_need(one_key_voice, "one actual Window D dispatch assigns the decoded key1 voice")
	var clef_bytes := image.get_region(clef).get_data()
	var hit_clef := _count_color(image, clef, CLEF_INK)
	var moved := image.get_pixel(x, y - 16) == NOTE_INK or image.get_pixel(x, y + 16) == NOTE_INK
	var frames := [moved]
	var initial_level := -99
	var at_origin := image.get_pixel(x, y) == NOTE_INK
	var at_displacement := image.get_pixel(x, y + 16) == NOTE_INK
	if p.framebuffer.perf_submit_sequence == before_key_submit + 1 and at_origin != at_displacement:
		initial_level = 16 if at_displacement else 0
	var submitted_levels: Array[int] = [initial_level]
	var clef_poses: Array[int] = []
	var hit_tick := mc._visual_tick
	var submit := p.framebuffer.perf_submit_sequence
	if exact_ticks:
		clef_poses.append(_clef_pose(image, clef_bounds) if submit == before_key_submit + 1 else -1)
	# GREAT needs sixteen ticks to return to center; take one more to prove it stays there.
	for i in (17 if exact_ticks else 8):
		p._process(1.0 / 30.0 if exact_ticks else 0.05)
		x = 154 + 84 + 4 - int(mc.current_pcm_pos / 441)
		var painted_levels: Array[int] = []
		for dy in range(-18, 19):
			if image.get_pixel(x, y + dy) == NOTE_INK:
				painted_levels.append(dy)
		frames.append(painted_levels)
		if exact_ticks:
			var qualified := (mc._visual_tick - hit_tick == i + 1
				and p.framebuffer.perf_submit_sequence == submit + i + 1)
			clef_poses.append(_clef_pose(image, clef_bounds) if qualified else -1)
			if i < 4:
				submitted_levels.append(painted_levels.front() if qualified and not painted_levels.is_empty() else -99)
	return {"visibility":note_was_visible, "judged":mc.notes[0].judged,
		"score":mc.score, "hit":mc.notes[0].judgment, "moved16": moved, "samples":frames,
		"clef_changed":clef_bytes != before_clef, "clef_grew":hit_clef > clean_clef,
		"clef_shrank":hit_clef < clean_clef, "key1_voice":one_key_voice,
		"cursor_at_key":cursor, "submitted_levels":submitted_levels, "gauge":mc.gauge, "streak":mc.streak, "counts":mc.counts.duplicate(),
		"staff_before":staff_before, "staff_at_hit":staff_at_hit,
		"neutral_clef": neutral_clef, "clef_poses": clef_poses}


func _clef_pose(img: Image, bounds: Rect2i) -> int:
	# Two cross-sections of the fixture's stripe, inside every expected pose.
	# Neither the scrolled note nor the gauge supplies a clef-color sample.
	var roi := bounds.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if bounds.size != Vector2i(96, 240) or roi.position != bounds.position or roi.size.x != 96 or roi.size.y < 159:
		return -1
	var cols := PackedInt32Array()
	var rows := PackedInt32Array()
	for x in roi.size.x:
		if img.get_pixel(bounds.position.x + x, bounds.position.y + 86) == CLEF_INK:
			cols.append(x)
	for y in roi.size.y:
		if img.get_pixel(bounds.position.x + 42, bounds.position.y + y) == CLEF_INK:
			rows.append(y)
	if cols.is_empty() or rows.is_empty():
		return -1
	var signature := Vector4i(cols[0], rows[0], cols[-1] + 1, rows[-1] + 1)
	if cols.size() != signature.z - signature.x or rows.size() != signature.w - signature.y:
		return -1
	return CLEF_STRIPE_BOUNDS.find(signature)


func _check_anime_option(p: KogadoHyMainPlayer, enabled: bool) -> void:
	# A default-ON fixture alone cannot detect the ON callback being lost.
	_click_config(p, "anime_off")
	_need(p.config_state.anime_on == 0, "actual Music Anime OFF click selects OFF")
	if enabled:
		_click_config(p, "anime_on")
		_need(p.config_state.anime_on == 1, "actual Music Anime ON click restores ON from OFF")
	_click_config(p, "cfg_exit")
	var json := HyConfigState.new()
	var ini := HyConfigState.new()
	var ini_text := p.saves.read_bytes("SR.ini").get_string_from_ascii()
	ini.from_sr_ini(ini_text)
	var expected := int(enabled)
	_need(json.load_from_sandbox(p.saves) and json.anime_on == expected
		and ("MusicAnime=ON" if enabled else "MusicAnime=OFF") in ini_text.replace("\r", "").split("\n")
		and ini.anime_on == expected and p.config_state.anime_on == expected,
		"actual Config Exit persists selected MusicAnime in both JSON and SR.ini: " + str(enabled))


func _count_color(img: Image, rect: Rect2i, color: Color) -> int:
	var count := 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var pixel := img.get_pixel(x, y)
			if pixel.r8 >= color.r8 - 12 and absi(pixel.g8 - color.g8) <= 12 and absi(pixel.b8 - color.b8) <= 12:
				count += 1
	return count


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var strict := "--require-native-visuals" in args
	var exact_ticks := "--require-note-trajectory" in args
	if not ClassDB.class_exists("UrgalHyCodec") or not _make_suite():
		_need(false, "asset-free Musicu needs the built official native codec and the fixture directory")
		quit(1)
		return
	var observed := {}
	for mode in [[true, true], [true, false], [false, true], [false, false]]:
		var story: bool = mode[0]
		var anime: bool = mode[1]
		var p := _new_player()
		if p == null:
			_need(false, "isolated Musicu player")
			continue
		p.open_config_menu(p.AppState.TITLE)
		_click_config(p, "timing_timer")
		_click_config(p, "word_normal" if story else "word_off")
		_check_anime_option(p, anime)
		_need(p.app_state == p.AppState.TITLE and p.config_state.timing_mode == 1
			and p.config_state.word_mode == (0 if story else 2), "actual Config applies timer and role-specific lyric controls")
		if not await _launch_fixture_role(p, story):
			p.free()
			continue
		p._process(0.0)
		var image := p.framebuffer.surface.image
		var bg := image.get_pixelv(BG_SAMPLE)
		var word_rect := p.musicu_renderer.tree.rect("WordP")
		var glyphs := _count_color(image, word_rect, Color.WHITE)
		_need(p.engine.musicu.current_pcm_pos == 0 and p.engine.musicu.lyrics.size() == 1
			and p.engine.musicu.active_lyric == ("L" if story else "")
			and (glyphs > 0 if story else glyphs == 0),
			"actual Config lyrics propagate to timed state and real program raster (story=%s, pixels=%d)" % [story, glyphs])
		var chart: Array = p.engine.musicu.notes.duplicate(true)
		p.framebuffer.perf_sample = exact_ticks
		var role := _motion(p, story, exact_ticks)
		role.bg = bg
		_need(image.get_pixelv(BG_SAMPLE) == bg, "generated static above-staff art remains unchanged at hit and playback")
		role.chart = chart
		# Generated static SongBG has no choreography. In either setting,
		# the note must still react and the actual chart/audio roles match.
		_need(chart.size() == 2 and chart[0].key == "d" and chart[0].pcm_pos == 0
			and chart[0].keysound == "key1" and role.visibility and role.judged
			and role.hit == (HyMusicuController.Judgment.GREAT if story else HyMusicuController.Judgment.BAD)
			and role.score == (35 if story else 0),
			"actual Window key judges the same chart and note (story=%s, anime=%s)" % [story, anime])
		if anime:
			observed[story] = role
		else:
			_need(observed.has(story) and observed[story] == role,
				"MusicAnime OFF preserves static art, staff raster, bounce, clef, score and key voice for identical role: " + str(story))
		p._performance.retire()
		p.audio_mgr.stop_all()
		p.free()
	if observed.size() == 2:
		var story: Dictionary = observed[true]
		var free: Dictionary = observed[false]
		_need(free.bg == FREE_BG, "Free Play renders Song.pak synthetic pixels")
		_contract("story Event2 background distinct from same chart Free Play", story.bg == STORY_BG, strict or "--require-story-bg" in args)
		_contract("judged hit note remains visible at ±16 px and visits at least one other nonzero local offset",
			story.moved16 and _has_other_nonzero(story.samples), strict or "--require-note-bounce" in args)
		if exact_ticks:
			_contract("fresh submitted note pixels are 16,12,8,4,0",
				story.submitted_levels == [16, 12, 8, 4, 0], true)
			_need(story.neutral_clef == 2 and free.neutral_clef == 2, "GClef starts at the visible neutral pose")
			_need(story.clef_poses == [6, 6, 6, 6, 5, 5, 5, 5, 4, 4, 4, 4, 3, 3, 3, 3, 2, 2],
				"GREAT freshly submits visible GClef 6→5→4→3→2, then holds neutral")
			_need(free.clef_poses == [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2],
				"BAD freshly submits visible GClef 0→1→2, then holds neutral")
		_contract("GClef GREAT expands and BAD shrinks on actual key route",
			story.clef_changed and story.clef_grew and free.clef_changed and free.clef_shrank,
			strict or "--require-clef-motion" in args)
	_need(observed.size() == 2, "both independent MusicAnime ON/OFF stage pairs must complete")
	print("MusicAnime Config persistence and static Musicu invariants: ", "PASS" if failures == 0 else "FAIL")
	await _check_music_option_routes()
	# Let the Dummy mixer retire its stopped WAV playbacks; this is
	# teardown only, not a timing assertion or sample in the oracle.
	await create_timer(0.15).timeout
	print("Hy Musicu visual probes: failure count=", failures)
	quit(int(failures > 0))


func _has_other_nonzero(samples: Array) -> bool:
	for levels in samples.slice(1):
		if not levels.is_empty() and absi(levels.front()) in [4, 8, 12]:
			return true
	return false


func _contract(title: String, ok: bool, strict: bool) -> void:
	print("Musicu measured ", "PASS" if ok else "OPEN ", ": ", title)
	if strict:
		_need(ok, title)
