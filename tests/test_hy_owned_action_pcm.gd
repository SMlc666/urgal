extends SceneTree
## Actual same-scene #51 audio control. Generated stereo RIFF only. No stock
## game input or asset paths are accepted by this script. No PCM leaves memory.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const FIXTURE := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const FORMS := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const ALBUM := preload("res://tests/kogado_hy/fixture_extra_forms.gd")
const RETURN_ART := preload("res://tests/kogado_hy/test_hy_title_return.gd").Art
const TPF := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const SESSION := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const MIXER := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const WIRE := preload("res://tests/generated_explorer_wire.gd")
const PREFIX := "HY_GENERATED_POINTER_AUDIO_V1 "
const ACTIONS := {"F": "free_play", "B": "back", "N": "next", "E": "exit"}
const ACTIVE := 0.08
const QUIET := 0.002
# Different generated peak signatures on UI-left, with an independent
# software-mixed Title loop on BGM-right. None is a native game's sound.
const MENU_CUES := {"hover": 4800.0, "activate": 9500.0, "exit": 14000.0}
const MENU_STAGES := ["hover", "repeat", "press", "activate", "exit_press", "exit", "settled"]
const MENU_SCOPE := "hy_generated_menu_cues"
const BGM_SCOPE := "hy_generated_retained_title_bgm"
const BGM_CASES := ["quiet", "not_started", "stopped", "restarted", "seek", "unavailable"]
var failures := 0


class MusicFault extends HyAudioManager:
	# Mutation only in the generated launcher fixture. The same valid
	# staged title WAV and the ordinary menu callback still lead here.
	var fault := ""
	var injected := false

	func play_title_bgm(path: String) -> void:
		if fault == "not_started":
			injected = not path.is_empty() and FileAccess.file_exists(path)
			return
		if not injected and owns_title_bgm() and get_parent().app_state == KogadoHyMainPlayer.AppState.ALBUM_MENU:
			injected = true
			match fault:
				"stopped": bgm_player.stop()
				"restarted": bgm_player.play()
				"seek": bgm_player.seek(0.02)
			return
		super.play_title_bgm(path)


class ActionSession extends RefCounted:
	var _host: UrgalLauncher
	var _player: KogadoHyMainPlayer
	var _bus: StringName
	var _variant: int
	var _session: SESSION

	func _init(host: UrgalLauncher, player: KogadoHyMainPlayer, bus: StringName, variant: int) -> void:
		_host = host
		_player = player
		_bus = bus
		_variant = variant
		_session = SESSION.new(host)

	func observe() -> Dictionary:
		return _session.observe()

	func _owns() -> bool:
		return is_instance_valid(_player) and _host.active_player == _player and _host.active_engine == _player.engine

	func _retained_bgm() -> AudioStreamPlayback:
		if not _owns() or not _player.audio_mgr.owns_title_bgm():
			return null
		var bgm := _player.audio_mgr.bgm_player
		return bgm.get_stream_playback() if bgm.playing and bgm.bus == _bus and is_zero_approx(bgm.volume_db) else null

	func submit(ticket: RefCounted, selected: String) -> Dictionary:
		# This fixture can qualify only one profile cue. The existing
		# semantic session still discovers the actions and drives the press.
		if not _owns() or selected != "free_play":
			return await _session.submit(ticket, selected)
		var before := _retained_bgm()
		var mix := MIXER.new()
		var attached := _variant != 3 and before != null and mix.attach(_bus, 0.025 if _variant == 2 else 3.0)
		var receipt := {"count": 0, "armed": false}
		var on_release := func(scope: StringName, action: String) -> void:
			receipt.count += 1
			if attached and receipt.count == 1 and scope == &"title" and action == selected \
					and _owns() and not _player.audio_mgr.ui_se_player.playing:
				receipt.armed = mix.mark_receiver()
		var forms := _player._forms
		forms.pointer_release_received.connect(on_release)
		var edge := await _session.submit(ticket, selected)
		forms.pointer_release_received.disconnect(on_release)
		if edge.get("kind") == "action" and edge.get("accepted") == selected:
			edge["pcm_window"] = {"status": "incomplete", "reason": "source_unavailable"}
			if attached and receipt.count == 1 and receipt.armed and _retained_bgm() == before:
				var count := 128 if _variant == 2 else roundi(AudioServer.get_mix_rate() * 0.22)
				var window := await mix.read(_host.get_tree(), count)
				if _retained_bgm() == before:
					edge["pcm_window"] = window
		mix.close()
		return edge


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-hy-owned-audio-v1":
		call_deferred("_run_channel", args.slice(1))
	else:
		call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("owned action PCM: ", message)


static func _tone(left: bool, frames: int, amplitude := 9500.0) -> PackedByteArray:
	var rate := roundi(AudioServer.get_mix_rate())
	var pcm := PackedByteArray()
	pcm.resize(frames * 4)
	for i in range(frames):
		pcm.encode_s16(i * 4 + (0 if left else 2), roundi(amplitude * sin(TAU * i / (32.0 if left else 64.0))))
	var wav := "524946460000000057415645666d742010000000010002000000000000000000040010006461746100000000".hex_decode()
	wav.encode_u32(4, pcm.size() + 36)
	wav.encode_u32(24, rate)
	wav.encode_u32(28, rate * 4)
	wav.encode_u32(40, pcm.size())
	return wav + pcm


static func _write(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	return true


# The fixture shape is the same in the standalone proof and closed pipe.
static func _audio_projection(receipt: Dictionary) -> Dictionary:
	var window: Dictionary = receipt.get("pcm_window", {})
	if window.get("status") != "observed":
		var reason: String = window.get("reason", "unverified")
		return {"status": "incomplete", "reason": reason if reason in ["capture_gap", "source_unavailable"] else "unverified"}
	var peak: Variant = window.get("peak")
	# Separate generated source peaks, not a nonquiet overall bus. The
	# actual release window must identify the authored brief cue or quiet.
	var expected_peak := 9500.0 / 32768.0
	if receipt.get("accepted") != "free_play" or window.get("boundary") != MIXER.BOUNDARY \
			or window.get("frames") != roundi(AudioServer.get_mix_rate() * 0.22) \
			or window.get("sample_rate") != roundi(AudioServer.get_mix_rate()) \
			or not peak is Vector2 or not peak.is_finite() or absf(peak.y - expected_peak) >= 0.02 \
			or peak.x < 0.0 or (peak.x > QUIET and absf(peak.x - expected_peak) >= 0.02):
		return {"status": "incomplete", "reason": "unverified"}
	return {"status": "observed", "cue": peak.x > QUIET}


static func _state(state: Dictionary) -> Dictionary:
	if state.get("scene") == "title":
		return {"scene": "title"}
	if state.get("scene") == "song_select" and state.get("selection") in ["SR01", "SR02"]:
		return {"scene": "song_select", "selection": state.selection}
	return {}


func _case(base: String, number: int, nonce := "") -> Dictionary:
	var path := base.path_join("game-%d" % number)
	FIXTURE._make_title_offer_fixture(path, true, true, 0) # actual generated forms + native Windmill
	var music := path.path_join("BGM")
	var cues := path.path_join("generated-cues")
	if DirAccess.make_dir_recursive_absolute(music) != OK or DirAccess.make_dir_recursive_absolute(cues) != OK \
			or not _write(music.path_join("Track14.bgm"), _tone(false, 4096)) \
			or not _write(path.path_join("SR.ini"), "[SR]\nVolumeBGM=100\nVolumeSE=100\n".to_ascii_buffer()):
		_check(false, "create generated retained BGM with authored initial gain")
		return {}
	if number != 1 and not _write(cues.path_join("SysSERain03.adp"), _tone(true, 4096)):
		_check(false, "create generated brief activation cue")
		return {}

	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = base.path_join("saves-%d" % number)
	root.add_child(host)
	if not host.boot_game_dir(path).ok:
		_check(false, "boot generated live owned Hy")
		host.free()
		return {}
	var p := host.active_player as KogadoHyMainPlayer
	p.system_data.unlocked_bgm.assign([1, 2])
	p.vfs.mount_directory("SR", cues, 900)
	AudioServer.add_bus()
	var bus := StringName("HyOwnedActionPCM%d" % number)
	AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
	for transport: AudioStreamPlayer in [p.audio_mgr.bgm_player, p.audio_mgr._fading_bgm, p.audio_mgr.ui_se_player]:
		transport.bus = bus
	await process_frame
	# Boot applies SR.ini before the actual track starts; do not catch a
	# different part of an asynchronous native gain ramp on each branch.
	var bgm := p.audio_mgr.bgm_player
	var loop := bgm.stream as AudioStreamWAV
	var initial_gain_ready := p.config_state.bgm_vol == 100 and p.config_state.se_vol == 100 \
		and p.audio_mgr.owns_title_bgm() and bgm.playing and is_zero_approx(bgm.volume_db) \
		and loop != null and loop.loop_mode == AudioStreamWAV.LOOP_FORWARD \
		and loop.get_length() < 0.22 # A same-playback 0.22s receipt outlives this loop's duration.
	var session := ActionSession.new(host, p, bus, number)
	var result := {}
	var saves := p.saves
	if not initial_gain_ready:
		_check(false, "the generated title must begin at the same full software source gain")
	elif not nonce.is_empty():
		result["step"] = await WIRE.serve(session, nonce, PREFIX, ACTIONS, _state, Callable(), _audio_projection,
			PackedStringArray(["free_play"]))
	else:
		var offer := session.observe()
		_check(not offer.is_empty() and not offer.candidates.is_empty(), "fresh scoped generated offer")
		if not offer.is_empty() and not offer.candidates.is_empty():
			var selected: String = offer.candidates[0]
			var edge := await session.submit(offer.ticket, selected)
			var accepted: bool = (edge.get("kind") == "action" and edge.get("accepted") == selected \
				and session._owns() and p.app_state == p.AppState.SONG_SELECT and edge.has("pcm_window"))
			_check(accepted, "require independently accepted ordinary release and settled selector")
			if accepted:
				result = {"audio": edge.pcm_window, "state": edge.state, "pixels": p.framebuffer.surface.image.get_data()}
	host.stop_game()
	if not nonce.is_empty():
		var saved := DirAccess.open(saves.get_game_dir())
		result["clean"] = host.active_player == null and host.active_engine == null and saved != null \
			and saved.get_files().is_empty() and saved.get_directories().is_empty()
	host.free()
	var index := AudioServer.get_bus_index(bus)
	if index > 0:
		AudioServer.remove_bus(index)
	return result


static func _make_menu_pcm_fixture(game: String, variant: int, music_fault: String) -> bool:
	FIXTURE._make_fixture(game, false, true)
	var form := FORMS.title()
	var forms := TPF.serialize(form) + TPF.serialize(ALBUM.get_form("TAlbumMenu"))
	var music := game.path_join("BGM")
	if DirAccess.make_dir_recursive_absolute(music) != OK \
			or not _write(game.path_join("FixtureRuntime.exe"), forms) \
			or (music_fault != "unavailable" and not _write(music.path_join("Track14.bgm"),
				_tone(false, 2 * roundi(AudioServer.get_mix_rate()), 0.0 if music_fault == "quiet" else 9500.0))) \
			or not _write(game.path_join("SR.ini"), "[SR]\nVolumeBGM=100\nVolumeSE=100\n".to_ascii_buffer()):
		return false
	var art := RETURN_ART.new()
	var button := UrgalSurface.new(46, 66, Color.MEDIUM_PURPLE)
	button.fill_rect(Rect2i(0, 22, 46, 22), Color.ORANGE)
	FIXTURE._write_pack_entries(game.path_join("SR.pak"), {
		"TitleBack": art.read_entry("TitleBack"), "AlbumBG1": art.read_entry("AlbumBG1"),
		"TitleAlbum": button.image.save_png_to_buffer(), "AlbumBtnExit": art.read_entry("AlbumBtnExit"),
		"Wait": art.read_entry("Wait"), "FadeMask16_Noise.bmp": art.read_entry("FadeMask16_Noise.bmp"),
		# Only the generated audio bytes differ; keep resources decodable
		# and the OnMouseEnter/OnClick handlers and target rasters intact.
		"SysSERain02.adp": _tone(true, 3072, 0.0 if variant == 1 else MENU_CUES.hover),
		"SysSERain03.adp": _tone(true, 3072, 0.0 if variant == 3 else MENU_CUES.activate),
		"SysSERain04.adp": _tone(true, 3072, MENU_CUES.activate if variant == 2 else MENU_CUES.exit),
	})
	return true


static func _menu_pointer(p: KogadoHyMainPlayer, point: Vector2i, press := -1) -> bool:
	var event: InputEventMouse = InputEventMouseMotion.new() if press < 0 else InputEventMouseButton.new()
	if event is InputEventMouseButton:
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = press == 1
	var bounds := p.framebuffer.get_global_rect()
	var scale := minf(bounds.size.x / 640.0, bounds.size.y / 480.0)
	event.position = bounds.get_center() + (Vector2(point) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale
	if scale <= 0.0 or p.framebuffer.screen_to_logical(event.position) != point:
		return false
	p.get_viewport().push_input(event, true)
	return true


func _menu_measure(p: KogadoHyMainPlayer, bus: StringName, dispatch := Callable(),
		scope: StringName = &"", action := "", lose := false) -> Dictionary:
	var mix := MIXER.new()
	var result := {"status": "incomplete", "reason": "receiver_unverified"}
	var seen := {"count": 0, "marked": false}
	var ready := mix.attach(bus, 0.025 if lose else 3.0) and not p.audio_mgr.ui_se_player.playing
	var before := func(role: StringName, event: String) -> void:
		seen.count += 1
		if ready and seen.count == 1 and role == scope and event == action:
			seen.marked = mix.mark_receiver()
	if not scope.is_empty():
		p._forms.pointer_release_received.connect(before)
	elif ready:
		# Hover testing separately verifies the freshly delivered logical hit;
		# passive/press baselines do not invent an accepted click.
		seen.marked = mix.mark_receiver()
	var dispatched: bool = not dispatch.is_valid() or dispatch.call()
	if not scope.is_empty():
		p._forms.pointer_release_received.disconnect(before)
	var early := _menu_transport(p, bus)
	if dispatched and seen.marked and (scope.is_empty() or seen.count == 1):
		if lose:
			await create_timer(0.15).timeout # Actual discarded software mixer frames.
		result = await mix.read(self, 128 if lose else roundi(AudioServer.get_mix_rate() * 0.14))
	mix.close()
	result["early"] = early
	result["late"] = _menu_transport(p, bus)
	return result


static func _menu_transport(p: KogadoHyMainPlayer, bus: StringName) -> Dictionary:
	var audio := p.audio_mgr
	var player := audio.bgm_player
	var wav := player.stream as AudioStreamWAV
	var expected := p.engine.profile.title_bgm_path(p.engine.game_dir)
	return {"wired": player.bus == bus and audio.ui_se_player.bus == bus,
		"owned": audio.owns_title_bgm() and audio.last_bgm_path == expected,
		"playing": player.playing, "tail": audio._fading_bgm.playing,
		"loop": wav != null and wav.loop_mode == AudioStreamWAV.LOOP_FORWARD,
		"playback": player.get_stream_playback() if player.playing else null}


func _menu_cue_ended(player: AudioStreamPlayer) -> bool:
	var deadline := Time.get_ticks_msec() + 1000
	while player.playing and Time.get_ticks_msec() < deadline:
		await process_frame
	return not player.playing


func _observe_menu(host: UrgalLauncher, p: KogadoHyMainPlayer, bus: StringName, lose: bool,
		measure_bgm: bool) -> Dictionary:
	var a := p.audio_mgr
	var music := _menu_transport(p, bus)
	var same_owner := func() -> bool:
		return host.active_player == p and host.active_engine == p.engine \
			and a.bgm_player.bus == bus and a.ui_se_player.bus == bus
	var album := p.surface_renderer.title_rect("album")
	if not same_owner.call() or not p.is_title_boot_ready() or not album.has_area() \
			or p.surface_renderer.title_mouse_enter_event("album", "") != "BtnMouseEnter":
		return {}
	var point := album.get_center()
	var hover := _menu_pointer.bind(p, point)
	if not _menu_pointer(p, Vector2i(620, 20)) or not p.title_hovered.is_empty():
		return {}
	var windows := {"hover": await _menu_measure(p, bus, hover, &"", "", lose)}
	if p.app_state != p.AppState.TITLE or p.title_hovered != "album" or not await _menu_cue_ended(a.ui_se_player):
		return {}
	var hover_pixels := p.framebuffer.surface.image.get_data()
	windows["repeat"] = await _menu_measure(p, bus, hover)
	windows["press"] = await _menu_measure(p, bus, _menu_pointer.bind(p, point, 1))
	if p.title_pressed != "album" or p.app_state != p.AppState.TITLE:
		return {}
	windows["activate"] = await _menu_measure(p, bus, _menu_pointer.bind(p, point, 0), &"title", "album")
	if p.app_state != p.AppState.ALBUM_MENU or not same_owner.call() or not await _menu_cue_ended(a.ui_se_player):
		return {}
	# The release-aligned cue capture contains pre-dispatch mixer residue
	# and a possible transport handoff. Independently close a stable BGM
	# span after the same accepted callback, without clicking again.
	var album_bgm := await _menu_measure(p, bus) if measure_bgm and windows.activate.get("status") == "observed" else {}
	if p.app_state != p.AppState.ALBUM_MENU or not same_owner.call():
		return {}
	var exit_rect := p.extra_ui_renderer.component_rect("TAlbumMenu", "ExitBtn")
	if not exit_rect.has_area():
		return {}
	windows["exit_press"] = await _menu_measure(p, bus, _menu_pointer.bind(p, exit_rect.get_center(), 1))
	if not p.extra_ui_renderer.album_has_capture() or p.app_state != p.AppState.ALBUM_MENU:
		return {}
	windows["exit"] = await _menu_measure(p, bus, _menu_pointer.bind(p, exit_rect.get_center(), 0), &"album", "album_exit")
	if p.app_state != p.AppState.TITLE_RETURN or not same_owner.call() or not await _menu_cue_ended(a.ui_se_player):
		return {}
	# Consume ordinary Return supervisor deliveries. Do not call enter_title
	# or install a new playback to make the settled title look correct.
	p._process(32.0 / 30.0)
	p._process(0.0)
	p._process(32.0 / 30.0)
	windows["settled"] = await _menu_measure(p, bus)
	if p.app_state != p.AppState.TITLE or not p.is_title_boot_ready() or not same_owner.call():
		return {}
	var has_source := FileAccess.file_exists(p.engine.profile.title_bgm_path(p.engine.game_dir))
	var music_windows := windows.duplicate()
	music_windows["activate"] = album_bgm
	return {"windows": windows, "hover": hover_pixels, "end": p.framebuffer.surface.image.get_data(),
		"bgm": _project_menu_bgm(music_windows, music, has_source), "initial_playback": music.playback}


static func _project_menu_cues(windows: Dictionary, initial: AudioStreamPlayback) -> Dictionary:
	var out := {"scope": MENU_SCOPE, "boundary": MIXER.BOUNDARY, "end": true}
	var rows := []
	for name: String in MENU_STAGES:
		var window: Dictionary = windows.get(name, {})
		var peak: Variant = window.get("peak")
		if window.get("status") != "observed" or window.get("boundary") != MIXER.BOUNDARY \
				or window.get("frames") != roundi(AudioServer.get_mix_rate() * 0.14) \
				or window.get("sample_rate") != roundi(AudioServer.get_mix_rate()) \
				or not peak is Vector2 or not peak.is_finite() or peak.x < 0.0 \
				or absf(peak.y - 9500.0 / 32768.0) >= 0.012 \
				or not window.early.owned or not window.late.owned or not window.late.playing \
				or initial == null or window.early.playback != initial or window.late.playback != initial:
			var reason: String = window.get("reason", "unverified")
			out.merge({"status": "incomplete", "reason": reason if reason in [
				"capture_gap", "receiver_unverified", "source_unavailable"] else "unverified"})
			return out
		var cue: Variant = null
		if peak.x >= QUIET:
			for label: String in MENU_CUES:
				if absf(peak.x - float(MENU_CUES[label]) / 32768.0) < 0.012:
					cue = label
			if cue == null:
				out.merge({"status": "incomplete", "reason": "unverified"})
				return out
		rows.append([name, cue])
	out.merge({"status": "observed", "windows": rows})
	return out


static func _bgm_incomplete(reason: String) -> Dictionary:
	return {"scope": BGM_SCOPE, "boundary": MIXER.BOUNDARY, "end": true,
		"status": "incomplete", "reason": reason}


static func _project_menu_bgm(windows: Dictionary, music: Dictionary, has_source: bool) -> Dictionary:
	if not has_source:
		return _bgm_incomplete("source_unavailable")
	var retained: AudioStreamPlayback = music.playback
	var rows := []
	for phase: String in ["hover", "activate", "exit", "settled"]:
		var window: Dictionary = windows.get(phase, {})
		var peak: Variant = window.get("peak")
		if window.get("status") != "observed" or window.get("boundary") != MIXER.BOUNDARY \
				or window.get("frames") != roundi(AudioServer.get_mix_rate() * 0.14) \
				or window.get("sample_rate") != roundi(AudioServer.get_mix_rate()) \
				or not peak is Vector2 or not peak.is_finite() or peak.x < 0.0008:
			var reason: String = window.get("reason", "unverified")
			return _bgm_incomplete(reason if reason in ["capture_gap", "receiver_unverified", "source_unavailable"] else "unverified")
		var early: Dictionary = window.early
		var late: Dictionary = window.late
		if not early.wired or not late.wired or early.tail or late.tail or early.playing != late.playing \
				or early.playback != late.playback:
			return _bgm_incomplete("unverified")
		var state := ""
		if not late.playing and peak.y <= QUIET:
			state = "stopped" if retained != null else "not_started"
		elif late.playing and early.owned and late.owned and late.loop and late.playback != null:
			if retained == null:
				retained = late.playback # A delayed first start isn't a restart.
			if peak.y <= QUIET:
				state = "quiet"
			elif absf(peak.y - 9500.0 / 32768.0) < 0.012:
				# Ordinary loop wrap preserves playback. This describes an
				# observed replacement of that object, not its playhead.
				state = "playing" if late.playback == retained else "restarted"
		if state.is_empty():
			return _bgm_incomplete("unverified")
		rows.append([phase, state])
	return {"scope": BGM_SCOPE, "boundary": MIXER.BOUNDARY, "end": true,
		"status": "observed", "windows": rows}


func _check_menu_audio(base: String, project_episode := false) -> Dictionary:
	var baseline := {}
	var reports := {}
	var bgm_reports := {}
	for variant in range(6 + BGM_CASES.size() if project_episode else 3):
		var game := base.path_join("menu-pcm-%d" % variant)
		var music_fault: String = BGM_CASES[variant - 6] if variant >= 6 else ""
		var fixture := _make_menu_pcm_fixture(game, variant, music_fault)
		_check(fixture, "create bound Title/Album generated files")
		if not fixture:
			continue
		var host := LAUNCHER.instantiate() as UrgalLauncher
		host.save_root = base.path_join("menu-saves-%d" % variant)
		root.add_child(host)
		var install_fault := func(child: Node) -> void:
			if child is KogadoHyMainPlayer and music_fault in ["not_started", "stopped", "restarted", "seek"]:
				var injected := MusicFault.new()
				injected.fault = music_fault
				child.audio_mgr.free()
				child.audio_mgr = injected
		host.child_entered_tree.connect(install_fault)
		var result := {}
		var boot := host.boot_game_dir(game)
		host.child_entered_tree.disconnect(install_fault)
		if boot.ok:
			var p := host.active_player as KogadoHyMainPlayer
			p.set_process(false)
			var bus := StringName("HyOwnedMenuAudio%d" % variant)
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
			p.audio_mgr.bgm_player.bus = bus
			p.audio_mgr.ui_se_player.bus = bus
			# Generated left-only pilot below cue threshold. It keeps the
			# owned capture bus alive if the actual BGM is absent and no
			# cue is playing. It contributes nothing to the music channel.
			var pilot := AudioStreamPlayer.new()
			pilot.stream = p.audio_mgr.decode_audio_bytes(_tone(true, 1024, 48.0), true)
			pilot.bus = bus
			p.add_child(pilot)
			pilot.play()
			await process_frame
			result = await _observe_menu(host, p, bus, variant == 4, project_episode)
			if music_fault in ["not_started", "stopped", "restarted", "seek"]:
				_check(p.audio_mgr is MusicFault and p.audio_mgr.injected, "controlled fault applied by the real title command")
			pilot.stop()
			host.stop_game()
			AudioServer.remove_bus(AudioServer.get_bus_index(bus))
		host.free()
		_check(not result.is_empty(), "owned Title -> Album -> Loading -> Title irrespective of measured music")
		if result.is_empty():
			continue
		for key: String in MENU_STAGES:
			var window: Dictionary = result.windows[key]
			if variant == 4 and key == "hover":
				_check(window.get("reason") == "capture_gap" and not window.has("peak"),
					"real lost PCM at hover cannot mean an omitted cue")
				continue
			var amplitude: float = MENU_CUES.get(key, 0.0)
			if (variant == 1 and key == "hover") or (variant == 3 and key == "activate"):
				amplitude = 0.0
			if variant == 2 and key == "exit":
				amplitude = MENU_CUES.activate
			var peak: Vector2 = window.get("peak", Vector2(-1.0, -1.0))
			var tolerance := QUIET if amplitude == 0.0 else 0.012
			_check(peak.x >= 0.0 and absf(peak.x - amplitude / 32768.0) < tolerance
				and (variant >= 6 or absf(peak.y - 9500.0 / 32768.0) < 0.012),
				"menu software cue signature: case=%d edge=%s mixed=%s" % [variant, key, peak])
		if variant == 0:
			baseline = result
		else:
			_check(not baseline.is_empty() and baseline.hover == result.hover and baseline.end == result.end,
				"same whole composed endpoints for every owned menu control")
		if project_episode and variant < 6:
			reports[["reference", "no_hover", "wrong_exit", "no_click", "gap", "normal"][variant]] = \
				_project_menu_cues(result.windows, result.initial_playback)
		if project_episode and (variant in [0, 4, 5] or variant >= 6):
			var name: String = music_fault if variant >= 6 else ("reference" if variant == 0 else ("gap" if variant == 4 else "normal"))
			bgm_reports[name] = result.bgm
	return {"cues": reports, "transport": bgm_reports}


func _run_channel(args: PackedStringArray) -> void:
	var variant := WIRE.layout(args, ["0", "1", "2", "3"])
	if variant < 0 or not _generated_software_only():
		quit(2)
		return
	var work := DirAccess.create_temp("urgal-hy-generated-audio")
	if work == null:
		quit(2)
		return
	root.size = Vector2i(640, 480)
	var base := work.get_current_dir()
	var result := await _case(base, variant, args[0])
	work = null
	WIRE.finish(self, PREFIX, args[0], result.get("step", -1),
		result.get("clean", false) and not DirAccess.dir_exists_absolute(base))


static func _generated_software_only() -> bool:
	return OS.get_environment("URGAL_SR_DIR").is_empty() and OS.get_environment("KOGADO_SR_DIR").is_empty() \
		and AudioServer.get_driver_name() == "Dummy" and DisplayServer.get_name() == "headless"


static func _submission_wave(active: bool, loop: bool) -> AudioStreamWAV:
	# Arbitrary generated alternating test signal, no game media.
	var wav := AudioStreamWAV.new()
	var rate := roundi(AudioServer.get_mix_rate())
	var frames := rate >> 1
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	for i in frames:
		pcm.encode_s16(i * 2, (11000 if (i >> 3) % 2 == 0 else -11000) if active else 0)
	wav.data = pcm
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD if loop else AudioStreamWAV.LOOP_DISABLED
	wav.loop_begin = 0
	wav.loop_end = frames
	return wav


func _check_submission_spans() -> void:
	const FRAMES := 3072 # The actual adjacent-note key-only scope.
	var bus := &"GeneratedDelayedSubmission"
	AudioServer.add_bus()
	AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
	var silent := AudioStreamPlayer.new()
	var tone := AudioStreamPlayer.new()
	root.add_child(silent)
	root.add_child(tone)
	silent.bus = bus
	tone.bus = bus
	silent.stream = _submission_wave(false, true)
	# Keep the isolated test bus mixing silence while the accepted receiver
	# has not yet submitted the cue. This deterministically creates the
	# previously ambiguous prefix, not an elapsed-time threshold.
	silent.play()
	# Run true quiet before the nonzero cue, so a prior nonzero
	# playback's software tail cannot contaminate the quiet control.
	for active in [false, true]:
		var prior := MIXER.new()
		var anchored := MIXER.new()
		var ready := prior.attach(bus, 0.25) and anchored.attach(bus, 0.25) \
			and prior.mark_receiver() and anchored.mark_receiver()
		_check(ready, "fresh mixer capture for both delayed-submission controls")
		if ready:
			var deadline := Time.get_ticks_msec() + 600
			while Time.get_ticks_msec() < deadline and (prior._capture.get_frames_available() < FRAMES \
					or anchored._capture.get_frames_available() < FRAMES):
				await process_frame
			var prefix := mini(prior._capture.get_frames_available(), anchored._capture.get_frames_available())
			_check(prefix >= FRAMES and prior._capture.get_discarded_frames() == prior._discarded \
				and anchored._capture.get_discarded_frames() == anchored._discarded, "loss-free pre-submission quiet prefix")
			if prefix >= FRAMES:
				var stream := _submission_wave(active, false)
				tone.stream = stream
				tone.play()
				var started := tone.playing and tone.stream == stream
				var marked := started and anchored.mark_playback_submission()
				_check(marked and not anchored.mark_playback_submission(), "actual new playback, unique submission receipt")
				if marked:
					var fixed_prefix := await prior.read(self, FRAMES)
					var joined := await anchored.read_after_submission(self, FRAMES)
					var early: Vector2 = fixed_prefix.get("peak", Vector2(-1, -1))
					var complete: Vector2 = joined.get("peak", Vector2(-1, -1))
					_check(fixed_prefix.get("status") == "observed" and maxf(early.x, early.y) <= QUIET,
						"old fixed receiver prefix must be quiet: active=%s status=%s peak=%s" % [active, fixed_prefix.get("status"), early])
					_check(joined.get("status") == "observed" and joined.get("post_submission_frames") == FRAMES \
						and joined.get("frames", 0) > FRAMES and (maxf(complete.x, complete.y) > ACTIVE if active \
						else maxf(complete.x, complete.y) <= QUIET),
						"joined delayed cue/quiet mismatch: active=%s status=%s peak=%s frames=%s" % [
							active, joined.get("status"), complete, joined.get("frames")])
		prior.close()
		anchored.close()
		tone.stop()
		tone.stream = null
		# The same test bus must be quiet again before the next receiver.
		await create_timer(0.05).timeout
	var missing := MIXER.new()
	_check(missing.attach(bus, 0.25) and missing.mark_receiver(), "missing submission control receiver")
	var unknown := await missing.read_after_submission(self, FRAMES)
	_check(unknown.get("status") == "incomplete" and unknown.get("reason") == "submission_unverified" \
		and not unknown.has("peak"), "no submission receipt must not assert quiet")
	missing.close()
	var gap := MIXER.new()
	var gap_ready := gap.attach(bus, 0.025) and gap.mark_receiver()
	_check(gap_ready, "discarded submission control receiver")
	if gap_ready:
		var deadline := Time.get_ticks_msec() + 600
		while gap._capture.get_discarded_frames() == gap._discarded and Time.get_ticks_msec() < deadline:
			await process_frame
		_check(gap._capture.get_discarded_frames() > gap._discarded and not gap.mark_playback_submission(),
			"discarded receiver frames cannot authorize later playback")
		var loss := await gap.read_after_submission(self, 128)
		_check(loss.get("status") == "incomplete" and not loss.has("peak"), "unqualified delayed span is unknown")
	gap.close()
	silent.stop()
	tone.stop()
	silent.stream = null
	tone.stream = null
	silent.queue_free()
	tone.queue_free()
	await create_timer(0.12).timeout
	AudioServer.remove_bus(AudioServer.get_bus_index(bus))
	if failures == 0:
		print("HY_OWNED_SUBMISSION_PCM=PASS delayed_present=1 quiet=1 missing=1 discarded=1")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var project_episode := args.size() == 2 and args[0] == "--generated-menu-cue-report"
	if (not args.is_empty() and not project_episode) or not _generated_software_only():
		quit(2)
		return
	if not project_episode:
		await _check_submission_spans()
	var work := DirAccess.create_temp("urgal-owned-action-pcm")
	if work == null:
		quit(2)
		return
	var with_cue := await _case(work.get_current_dir(), 0)
	var omitted := await _case(work.get_current_dir(), 1)
	var overflow := await _case(work.get_current_dir(), 2)
	if not with_cue.is_empty() and not omitted.is_empty() and not overflow.is_empty():
		_check(with_cue.state == omitted.state and with_cue.state == overflow.state \
			and with_cue.pixels == omitted.pixels and with_cue.pixels == overflow.pixels,
			"quiet/unknown controls must still reach identical final pixels and semantic state")
		var normal: Dictionary = with_cue.audio
		var quiet: Dictionary = omitted.audio
		var gap: Dictionary = overflow.audio
		_check(normal.get("status") == "observed" and quiet.get("status") == "observed" \
			and normal.get("frames", 0) > 0 and normal.get("frames") == quiet.get("frames"), "require equal fresh covered PCM spans")
		var heard: Vector2 = normal.get("peak", Vector2.ZERO)
		var missing: Vector2 = quiet.get("peak", Vector2.ZERO)
		_check(heard.x > ACTIVE and heard.y > ACTIVE and missing.x <= QUIET and missing.y > ACTIVE \
			and absf(heard.y - missing.y) < 0.02, "detect only the omitted short cue while retained BGM keeps mixing")
		_check(gap.get("status") == "incomplete" and gap.get("reason") == "capture_gap" and not gap.has("peak"),
			"actual discarded mixer blocks are unknown, never silent")
	else:
		_check(false, "all three owned action measurements are required")
	var reports := await _check_menu_audio(work.get_current_dir(), project_episode)
	if failures == 0:
		print("HY_OWNED_MENU_PCM=PASS hover=1 held_silent=1 album_click=1 album_return=1 same_playback=1")
	var absent := MIXER.new()
	var unavailable := await absent.read(self, 128)
	_check(unavailable == {"status": "incomplete", "boundary": MIXER.BOUNDARY, "reason": "source_unavailable"},
		"unavailable mixer is not silent either")
	await create_timer(0.12).timeout # Let Dummy retire stopped generated players.
	if project_episode and failures == 0:
		var scope := work.get_current_dir()
		work = null
		_check(not DirAccess.dir_exists_absolute(scope), "clean generated menu cue source")
		if failures == 0:
			_check(_write(args[1], JSON.stringify(reports).to_ascii_buffer()), "write closed generated cue report")
	if failures == 0:
		print("HY_OWNED_ACTION_PCM=PASS present=1 omitted=1 discarded=1 unavailable=1")
	quit(0 if failures == 0 else 1)
