extends SceneTree

const ExtraForms := preload("res://tests/kogado_hy/fixture_extra_forms.gd")
## TMusicSelMenu authored geometry, selection and transport checks.

class Mixer extends HyAudioManager:
	var starts := []
	var loops := []
	var hold := false
	var pending := Callable()
	func play_bgm_file_async(path: String, _loop: bool = true, _on_ready: Callable = Callable(), _vm_owned: bool = false) -> bool:
		starts.append(path.get_file())
		loops.append(_loop)
		if hold:
			pending = _on_ready
		else:
			bgm_player.stream = AudioStreamWAV.new()
			if _on_ready.is_valid():
				_on_ready.call(bgm_player.stream)
		return true

class PointerFixture extends KogadoHyMainPlayer:
	func _ready() -> void:
		# Do not auto-boot the private game in the synthetic art test.
		_ensure_initialized()


class Player extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func _dfm_node(name: String, kind: String, rect: Rect2i, parent: String = "MusicSelPanel") -> Dictionary:
	return {"name": name, "class": kind, "props": {"Parent": parent, "Left": 900, "Top": 900,
		"OffsetX": rect.position.x, "OffsetY": rect.position.y, "SizeX": rect.size.x, "SizeY": rect.size.y}}


func _geometry() -> void:
	var r := HyExtraUiRenderer.new()
	var nodes := [_dfm_node("MusicSelPanel", "THyRGBPanel", Rect2i(0, 0, 640, 480), ""),
		_dfm_node("NamesPanel", "THyRGBPanel", Rect2i(7, 25, 200, 300))]
	var actions := ["BtnEnd", "BtnIxBack", "BtnIxPlay", "BtnStop", "BtnIxFwd", "BtnRepeat", "BtnLoop"]
	for i in range(actions.size()):
		var button := _dfm_node(actions[i], "THyRGBBtn", Rect2i(30 + i * 32, 432, 24, 18))
		button.props.OnClick = actions[i] + "Click"
		nodes.append(button)
	for display in ["NumTrack10", "NumTrack1", "NumMin", "NumSec"]:
		nodes.append(_dfm_node(display, "THyRGBNum", Rect2i(50, 390, 16, 14)))
	for i in range(20):
		var row := _dfm_node("BtnSelBgm%d" % i, "THyRGBBtn", Rect2i(8, 10 + i * 18, 90, 12))
		if i == 0:
			row.props.OnClick = "BtnSelBgm0Click"
		nodes.append(row)
	var form := {"class": "TMusicSelMenu", "children": nodes}
	r.set_music_form(form)
	check(r.hit_test_music_sel(Vector2i(52, 448)).get("id") == "exit", "DFM action uses its full runtime bounds")
	check(r.hit_test_music_sel(Vector2i(54, 448)).type == "none", "DFM action right edge is exclusive")
	check(r.hit_test_music_sel(Vector2i(20, 335)).get("index") == 18, "authored row selected at relocated position")
	check(r.hit_test_music_sel(Vector2i(20, 353)).type == "none", "twentieth DFM component stays inert")
	check(r._music_row_rect(18).position == Vector2i(8, 334), "highlight uses same authored row origin as input")
	check(r.component_rect("TMusicSelMenu", "NamesPanel").position == Vector2i(7, 25), "names panel uses runtime offsets")
	nodes[2].props.Parent = "UnexpectedParent"
	r.set_music_form(form)
	check(not r.uses_authored_form("TMusicSelMenu") and r.hit_test_music_sel(Vector2i(553, 424)).type == "none",
		"invalid form does not install substitute transport hit regions")


func _mouse(p: KogadoHyMainPlayer, pos: Vector2i, down: bool, canceled: bool = false, button: int = MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = pos
	event.pressed = down
	event.canceled = canceled
	p._input(event)


func _pointer(p: KogadoHyMainPlayer, live: bool) -> void:
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	var r := p.extra_ui_renderer
	var next := r._music_action_rect("next").get_center()
	var prev := r._music_action_rect("prev").get_center()
	var exit := r._music_action_rect("exit").get_center()
	var one := r._music_action_rect("repeat_one").get_center()
	var row := r._music_row_rect(4).get_center()
	var sibling := r._music_row_rect(5).get_center()
	var blank := Vector2i(8, 8)
	if not live:
		for pair in [["MusicBtnNext", "next", 5], ["MusicBtnExit", "exit", 4], ["MusicBtnOneRep", "repeat_one", 5]]:
			var size := r._music_action_rect(pair[1]).size
			var atlas := UrgalSurface.new(size.x, size.y * pair[2], Color.BLACK)
			for i in range(pair[2]):
				atlas.image.fill_rect(Rect2i(0, i * size.y, size.x, size.y), [Color.RED, Color.GREEN, Color.BLUE, Color.MAGENTA, Color.YELLOW][i])
			p.surface_renderer._surface_cache["SR/" + pair[0]] = atlas
	p.open_music_mode()
	var image := p.framebuffer.surface.image
	var rect := r._music_action_rect("next")
	var normal := image.get_region(rect).get_data()
	p.handle_logical_move(next)
	var hover := image.get_region(rect).get_data()
	_mouse(p, next, true)
	var pressed := image.get_region(rect).get_data()
	check(p.music_sel_track == 0 and pressed != normal and pressed != hover, "Next down is visual only")
	if not live:
		check(image.get_pixelv(next) == Color.MAGENTA, "transport down uses block three")
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = prev
	p._input(motion)
	_mouse(p, prev, false)
	check(p.music_sel_track == 0, "release on sibling transport cancels")
	_mouse(p, blank, true)
	_mouse(p, row, false)
	check(p.music_sel_track == 0, "press on blank cannot acquire a row on release")
	_mouse(p, row, true)
	check(p.music_sel_track == 0, "row waits for release")
	_mouse(p, sibling, false)
	check(p.music_sel_track == 0, "sibling rows cannot retarget")
	for outside in [blank, Vector2i(-1, -1)]:
		_mouse(p, row, true)
		_mouse(p, outside, false)
		check(p.music_sel_track == 0, "blank or outside release cannot commit")
	_mouse(p, next, true)
	_mouse(p, next, false, true)
	check(p.music_sel_track == 0, "canceled release cannot commit")
	_mouse(p, next, true)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_mouse(p, next, false)
	check(p.music_sel_track == 0, "focus loss clears captured action")
	_mouse(p, next, true)
	p.notification(Node.NOTIFICATION_WM_MOUSE_EXIT)
	_mouse(p, next, false)
	check(p.music_sel_track == 0, "window exit cancels capture")
	_mouse(p, next, true)
	motion.button_mask = 0
	p._input(motion)
	_mouse(p, next, false)
	check(p.music_sel_track == 0, "lost button mask cancels capture")
	_mouse(p, row, true)
	_mouse(p, row + Vector2i(1, 0), false)
	check(p.music_sel_track == 4 and not p.music_sel_playing, "same row release selects silently")
	_mouse(p, next, true)
	_mouse(p, next, false)
	_mouse(p, next, false)
	check(p.music_sel_track == 5, "matching transport release fires once")
	_mouse(p, one, true)
	check(not p.music_sel_repeat_one, "repeat remains off until release")
	_mouse(p, one, false)
	check(p.music_sel_repeat_one, "repeat release toggles")
	var selected := image.get_region(r._music_action_rect("repeat_one")).get_data()
	_mouse(p, one, true)
	check(image.get_region(r._music_action_rect("repeat_one")).get_data() == selected, "selected overrides Down")
	_mouse(p, one, false)
	_mouse(p, exit, true)
	check(p.app_state == p.AppState.MUSIC_MODE, "Exit waits for release")
	if not live:
		check(image.get_pixelv(exit) == Color.BLUE, "Exit down uses block two")
	_mouse(p, exit, false)
	check(p.app_state == p.AppState.TITLE, "Exit commits on matching release")
	p.open_music_mode()
	_mouse(p, next, true)
	_mouse(p, blank, true, false, MOUSE_BUTTON_RIGHT)
	check(p.app_state == p.AppState.TITLE, "right click still goes back")
	p.open_music_mode()
	_mouse(p, next, false)
	check(p.music_sel_track == 0, "stale release after reopening is inert")


func _run() -> void:
	_geometry()
	var pointer_player := PointerFixture.new()
	pointer_player.engine.profile = SrTitleProfile.new()
	var attached := preload("res://tests/kogado_hy/isolated_player.gd").attach(root, pointer_player)
	check(attached, "isolated pointer test")
	if attached:
		_pointer(pointer_player, false)
	pointer_player.free()
	var p := Player.new()
	# A mocked mixer does not need media bytes, but the real resolver still
	# requires a configured game root and an existing BGM directory.
	var game_root := OS.get_cache_dir().path_join("urgal-music-rows-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var bgm_dir := game_root.path_join("BGM")
	if DirAccess.make_dir_recursive_absolute(bgm_dir) != OK:
		p.free()
		check(false, "could not prepare the isolated music game root")
		quit(1)
		return
	p.engine.game_dir = game_root
	p.audio_mgr.free()
	var mixer := Mixer.new()
	p.audio_mgr = mixer
	p._ensure_initialized()
	p.extra_ui_renderer.bind_forms(preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form)
	p.open_music_mode()
	var play := ExtraForms.MSEL_BTN_PLAY_RECT.get_center()
	var stop := ExtraForms.MSEL_BTN_STOP_RECT.get_center()
	var prev := ExtraForms.MSEL_BTN_BACK_RECT.get_center()
	var next := ExtraForms.MSEL_BTN_NEXT_RECT.get_center()
	p.handle_logical_click(prev)
	check(p.music_sel_track == 18 and not p.music_sel_playing and mixer.starts.is_empty(), "previous wraps silently")
	p.handle_logical_click(next)
	p.handle_logical_click(p.extra_ui_renderer._music_row_rect(4).get_center())
	check(p.music_sel_track == 4 and mixer.starts.is_empty(), "row picks without starting")
	p.handle_logical_click(play)
	p.music_sel_elapsed = 7.0
	p.handle_logical_click(p.extra_ui_renderer._music_row_rect(4).get_center())
	check(mixer.starts == ["Track04.bgm"] and p.music_sel_elapsed == 7.0, "active row does not restart")
	p.handle_logical_click(next)
	check(mixer.starts == ["Track04.bgm", "Track05.bgm"] and p.music_sel_elapsed == 0.0, "active selection switches track")
	p.handle_logical_click(stop)
	mixer.starts.clear()
	p.open_music_mode()
	check(p.music_sel_track == 0 and not p.music_sel_playing, "reopen stopped on first row")
	p.handle_logical_click(play)
	for i in range(19):
		p.handle_logical_click(next)
	var expected := ["Track29.bgm"]
	for id in range(1, 18):
		expected.append("Track%02d.bgm" % id)
	expected.append_array(["Track30.bgm", "Track29.bgm"])
	check(mixer.starts == expected and p.music_sel_track == 0, "nineteen-row native track order with wrap")
	mixer.bgm_player.finished.emit()
	p.handle_logical_click(next)
	check(not p.music_sel_playing and mixer.starts == expected, "normal completion leaves subsequent selection silent")
	check(p.handle_logical_click(Vector2i(350, 283)).is_empty(), "no twentieth row")
	var one := ExtraForms.MSEL_BTN_ONEREP_RECT.get_center()
	var all_rows := ExtraForms.MSEL_BTN_ALLREP_RECT.get_center()
	p.handle_logical_click(prev)
	p.handle_logical_click(prev)
	mixer.starts.clear()
	p.handle_logical_click(play)
	p.handle_logical_click(all_rows)
	mixer.bgm_player.finished.emit()
	check(mixer.starts == ["Track30.bgm", "Track29.bgm"] and p.music_sel_track == 0, "mid-track Repeat All wraps at EOF")
	p.handle_logical_click(one)
	mixer.bgm_player.finished.emit()
	check(mixer.starts == ["Track30.bgm", "Track29.bgm", "Track29.bgm"] and not mixer.loops.has(true), "Repeat One restarts via non-looping source")
	p.handle_logical_click(one)
	mixer.bgm_player.finished.emit()
	check(not p.music_sel_playing and mixer.starts.size() == 3, "disable repeat before EOF")
	p.handle_logical_click(one)
	p.handle_logical_click(play)
	var old_connections := mixer.bgm_player.finished.get_connections()
	p.handle_logical_click(stop)
	mixer.bgm_player.finished.emit()
	check(not p.music_sel_playing and mixer.starts.size() == 4, "stop cannot rearm playback")
	mixer.hold = true
	p.handle_logical_click(play)
	var stale := mixer.pending
	mixer.hold = false
	p.handle_logical_click(next)
	if stale.is_valid():
		stale.call(null)
	for connection in old_connections:
		connection.callable.call()
	check(mixer.starts.size() == 6 and p.music_sel_playing and p.music_sel_track == 1, "stale completion must not replace or stop a newer request")
	mixer.bgm_player.finished.emit()
	check(mixer.starts.size() == 7 and mixer.starts.back() == "Track01.bgm", "one live EOF callback")
	mixer.hold = true
	p.handle_logical_click(next)
	if mixer.pending.is_valid():
		mixer.pending.call(null)
	check(not p.music_sel_playing, "failed deferred decode leaves transport stopped")
	p.handle_logical_click(play)
	var delayed := mixer.pending
	p.handle_logical_click(stop)
	if delayed.is_valid():
		delayed.call(mixer.bgm_player.stream)
	check(not p.music_sel_playing and mixer.bgm_player.finished.get_connections().is_empty(), "cancelled decode cannot arm EOF")
	mixer.hold = false
	p.handle_logical_click(play)
	var count := mixer.starts.size()
	mixer.stop_bgm()
	mixer.bgm_player.finished.emit()
	check(mixer.starts.size() == count and not p.music_sel_playing, "new mixer generation rejects retired completion")
	p.free()
	DirAccess.remove_absolute(bgm_dir)
	DirAccess.remove_absolute(game_root)
	failures += await preload("res://tests/kogado_hy/hy_music_clock_witness.gd").new().run(self)
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("Music row failures=", failures)
	quit(1 if failures else 0)


func _real_repeat_pixels(p: KogadoHyMainPlayer) -> void:
	var r := p.extra_ui_renderer
	for id in ["repeat_one", "repeat_all"]:
		var rect := r._music_action_rect(id)
		r.render_music_sel(0, false, false, false)
		var normal := r.surface_renderer.framebuffer.surface.image.get_region(rect).get_data()
		r.render_music_sel(0, false, false, false, 0.0, id)
		var hover := r.surface_renderer.framebuffer.surface.image.get_region(rect).get_data()
		r.render_music_sel(0, false, id == "repeat_one", id == "repeat_all")
		var selected := r.surface_renderer.framebuffer.surface.image.get_region(rect).get_data()
		r.render_music_sel(0, false, id == "repeat_one", id == "repeat_all", 0.0, id)
		var selected_hover := r.surface_renderer.framebuffer.surface.image.get_region(rect).get_data()
		check(normal != hover, "original repeat atlas visibly changes on hover: " + id)
		check(hover != selected and selected == selected_hover, "selected atlas takes priority: " + id)


func _real(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "isolated test profile")
		p.free()
		return
	p.set_process(false)
	if not p.engine.is_booted and p.boot_game(dir) != OK:
		check(false, "boot original")
		p.free()
		return
	check(p.extra_ui_renderer.uses_authored_form("TMusicSelMenu"), "music uses original DFM")
	p.system_data.set_global_flag(0x3C, true)
	p.enter_title()
	check(p.handle_logical_click(p.surface_renderer.title_rect("music").get_center()) == "open_music", "title opens Music")
	_pointer(p, true)
	p.handle_logical_click(p.extra_ui_renderer._music_action_rect("prev").get_center())
	var play := p.extra_ui_renderer._music_action_rect("play").get_center()
	var request := p._music_request
	_mouse(p, play, true)
	check(p._music_request == request and not p.music_sel_playing, "Play down must not request audio")
	_mouse(p, play, false)
	_mouse(p, play, false)
	check(p._music_request == request + 1, "Play release requests one source")
	var a := p.audio_mgr
	check(a.last_bgm_path.get_file() == "Track30.bgm" and a.bgm_player.playing, "start last row")
	for mode in ["all", "one", "off"]:
		var button := p.extra_ui_renderer._music_action_rect("repeat_all") if mode == "all" else p.extra_ui_renderer._music_action_rect("repeat_one")
		p.handle_logical_click(button.get_center())
		var before := p._music_request
		check(a.bgm_player.stream is AudioStreamWAV and a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED, "one-shot source in " + mode)
		# Seek only to shorten this private test. Actual mixer EOF, not a timer,
		# drives the transition. The timeout bounds a broken test runner.
		a.bgm_player.seek(a.get_bgm_duration_sec() - 0.15)
		var deadline := Time.get_ticks_msec() + 3000
		while before == p._music_request and Time.get_ticks_msec() < deadline:
			await process_frame
		check(before + 1 == p._music_request, "single EOF transition in " + mode)
		check(a.last_bgm_path.get_file() == "Track29.bgm" and p.music_sel_track == 0, "wrapped row retained in " + mode)
		check(a.bgm_player.playing == (mode != "off") and p.music_sel_playing == (mode != "off"), "actual playback state " + mode)
		print("Music EOF ", mode, ": ", a.last_bgm_path.get_file(), " playing=", a.bgm_player.playing)
	_real_repeat_pixels(p)
	var r := p.extra_ui_renderer
	check(r.uses_authored_form("TMusicSelMenu") and r.component_rect("TMusicSelMenu", "MusicSelPanel").has_area(),
		"original embedded form is bound during game boot")
	check(r._music_action_rect("exit") == Rect2i(494, 411, 60, 14), "original 60x14 autosized return control")
	check(r.hit_test_music_sel(Vector2i(554, 424)).type == "none", "outside original return control")
	check(r.hit_test_music_sel(Vector2i(589, 438)).type == "none", "design-only extents are inert")
	check(p.handle_logical_click(Vector2i(553, 424)) == "music_exit", "return works at original lower-right inside edge")
	p.free()
	await create_timer(0.15).timeout
