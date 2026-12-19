extends "res://tests/kogado_hy/test_hy_audio_mixer.gd"

const AudioRetirement := preload("res://tests/fixture_audio_retirement.gd")
var _audio_retirement := AudioRetirement.new()

class FixtureProfile extends SrTitleProfile:
	var expected: PackedByteArray

	func cold_wait_entry_source(alias: String, pc: int, id: int, digest: PackedByteArray) -> bool:
		return alias == "a01" and pc == 22 and id == 1 and digest == expected


class PairArt extends RefCounted:
	var missing := false

	func has_entry(id: String) -> bool:
		return id == "rain03L" or (id == "rain03R" and not missing)

	func read_entry(id: String) -> PackedByteArray:
		var data := "414450310000000044ac000001000000".hex_decode()
		data.resize(16 + 22050)
		data.encode_u32(4, 44100)
		for i in range(16, data.size()):
			data[i] = 0x12 if id == "rain03L" else 0x9a
		return data


func _rain_fixture() -> PackedByteArray:
	# Generated prefix; neither the original SR01 nor an original sound sample.
	var ops := "0100000000002a00010002000000760074002a0001003809000001000300000062004900".hex_decode()
	var data := PackedByteArray()
	data.resize(52 + 22)
	data.encode_u32(0, 0x31305253)
	data.encode_u32(8, 1)
	data.encode_u32(12, 0x12345678)
	data.encode_u32(28, 52)
	data.encode_u32(32, 22 + ops.size())
	data.encode_u32(36, 1)
	data.encode_u32(52, 22 + ops.size())
	data.encode_u16(56, 10)
	data.encode_u32(60, ops.size())
	data[64] = 65
	data.append_array(ops)
	return data


func _route(p: KogadoHyMainPlayer, hz: int, prepared: bool, missing: bool, cancel: int) -> void:
	await process_frame
	var dt := 1.0 / float(hz)
	var calls := []
	p.engine.vm.audio_command.connect(func(cmd: String, args: Array):
		if cmd == "RAIN_PAIR":
			calls.append(args[0]))
	_click(p, _title_control(p, "start"))
	var mix := p.audio_mgr
	_check(p.app_state == p.AppState.TITLE_ENTRY, "Title Start binds the Wait presentation")
	if p.app_state != p.AppState.TITLE_ENTRY:
		return
	var page = p._entry._page
	for i in range(260):
		if p._entry._phase != p._entry.Phase.ARRIVING:
			break
		p._process(dt)
	_check(p._entry._phase == p._entry.Phase.PREPARING and calls.is_empty()
		and not mix.rain_player.playing, "nothing starts before Wait has arrived")
	p._process(dt)
	var vm := p.engine.vm
	var playing := prepared and not missing
	_check(p._entry._phase == p._entry.Phase.DEPARTING and vm.pc == (56 if prepared else 22)
		and vm.waiting_stage == prepared and calls == ([2] if prepared else [])
		and mix.rain_player.playing == playing and mix.rain_id == (2 if playing else -1),
		"Wait departure has exactly one early request only for the approved prefix")
	if playing:
		_check(is_equal_approx(mix.rain_player.volume_db, -8.0), "configured Rear 80 gain applies early")
	var playback := mix.rain_player.get_stream_playback() if mix.rain_player.playing else null
	if playing:
		_check(_audio_retirement.watch(mix.rain_player), "the started rain has a real mixer transport")
	if cancel != 0:
		if cancel == 1:
			p.enter_title()
			_check(p.app_state == p.AppState.TITLE, "normal cancellation returns to title")
		else:
			# Exercise the owner setter without enter_title's separate stop_all.
			p.app_state = p.AppState.CONFIG_MENU
		_check(not mix.rain_player.playing and mix.rain_id == -1, "any lost Wait owner stops its rain")
		p._process(3.0)
		_check(calls == [2] and not mix.rain_player.playing, "canceled owner cannot launch again")
		return
	for i in range(260):
		if page._step() >= 31:
			break
		p._process(dt)
	_check(p.app_state == p.AppState.TITLE_ENTRY and vm.pc == (56 if prepared else 22)
		and (not prepared or p.avg_transition_elapsed == 0.0), "Wait never ticks a prepared Stage")
	var at := Vector2(p.surface_renderer.title_rect("start").get_center())
	_mouse(p, at, true)
	for i in range(12):
		if p.app_state != p.AppState.TITLE_ENTRY:
			break
		p._process(dt)
	_mouse(p, at, false)
	_check(p.app_state == p.AppState.AVG and p.engine.vm == vm and vm.pc == 56 and vm.waiting_stage
		and p.avg_transition_elapsed == 0.0 and calls == [2], "handoff does not replay the prefix or transfer a held press")
	if playing:
		_check(mix.rain_player.playing and mix.rain_player.get_stream_playback() == playback,
			"handoff retains the exact mixer playback instance")


func _run() -> void:
	var fixture := DirAccess.create_temp("urgal-cold-wait-rain")
	if fixture == null or fixture.make_dir("Script") != OK:
		quit(2)
		return
	var base := fixture.get_current_dir()
	var image := _rain_fixture()
	_write(base.path_join("Script/a01"), image)
	for row in [[30, true, false, 0], [60, true, false, 0], [120, true, false, 0],
			[30, true, false, 1], [30, true, false, 2], [30, true, true, 0], [30, false, false, 0]]:
		var p := _player(base)
		if p == null:
			quit(2)
			return
		var art := PairArt.new()
		art.missing = row[2]
		p.vfs.mount_provider("SR", art, 20)
		if row[1]:
			var profile := FixtureProfile.new()
			profile.expected = HySaveFormat.slot_digest(image)
			p.engine.profile = profile
			p.audio_mgr.configure(p.engine.codec, p.vfs, profile)
		p.config_state.rear_vol = 80
		p.apply_config()
		p._cold_title_entry = true
		p.enter_title()
		await _route(p, row[0], row[1], row[2], row[3])
		_audio_retirement.detach_streams(p.audio_mgr)
		p.free()
	_check(await _audio_retirement.wait_for_all(self), "fixture rain and title transports retired")
	print("Cold Wait rain failures=", _failures)
	quit(1 if _failures else 0)
