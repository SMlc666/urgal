extends SceneTree
## Actual same-scene #51 audio control. Generated stereo RIFF only. No stock
## game input or asset paths are accepted by this script. No PCM leaves memory.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const FIXTURE := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const SESSION := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const MIXER := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const WIRE := preload("res://tests/generated_explorer_wire.gd")
const PREFIX := "HY_GENERATED_POINTER_AUDIO_V1 "
const ACTIONS := {"F": "free_play", "B": "back", "N": "next", "E": "exit"}
const ACTIVE := 0.08
const QUIET := 0.002
var failures := 0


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


static func _tone(left: bool, frames: int) -> PackedByteArray:
	var rate := roundi(AudioServer.get_mix_rate())
	var pcm := PackedByteArray()
	pcm.resize(frames * 4)
	for i in range(frames):
		pcm.encode_s16(i * 4 + (0 if left else 2), roundi(9500.0 * sin(TAU * i / (32.0 if left else 64.0))))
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
	if receipt.get("accepted") != "free_play" or window.get("boundary") != MIXER.BOUNDARY \
			or window.get("frames") != roundi(AudioServer.get_mix_rate() * 0.22) \
			or window.get("sample_rate") != roundi(AudioServer.get_mix_rate()) \
			or not peak is Vector2 or not peak.is_finite() or absf(peak.y - 9500.0 / 32768.0) >= 0.02 \
			or peak.x < 0.0 or (peak.x > QUIET and peak.x <= ACTIVE):
		return {"status": "incomplete", "reason": "unverified"}
	return {"status": "observed", "cue": peak.x > ACTIVE}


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
	var initial_gain_ready := p.config_state.bgm_vol == 100 and p.config_state.se_vol == 100 \
		and p.audio_mgr.owns_title_bgm() and bgm.playing and is_zero_approx(bgm.volume_db)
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


func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty() or not _generated_software_only():
		quit(2)
		return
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
	var absent := MIXER.new()
	var unavailable := await absent.read(self, 128)
	_check(unavailable == {"status": "incomplete", "boundary": MIXER.BOUNDARY, "reason": "source_unavailable"},
		"unavailable mixer is not silent either")
	await create_timer(0.12).timeout # Let Dummy retire stopped generated players.
	if failures == 0:
		print("HY_OWNED_ACTION_PCM=PASS present=1 omitted=1 discarded=1 unavailable=1")
	quit(0 if failures == 0 else 1)
