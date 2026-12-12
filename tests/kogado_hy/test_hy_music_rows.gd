extends SceneTree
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
		nodes.append(_dfm_node(actions[i], "THyRGBBtn", Rect2i(30 + i * 32, 432, 24, 18)))
	for display in ["NumTrack10", "NumTrack1", "NumMin", "NumSec"]:
		nodes.append(_dfm_node(display, "THyRGBNum", Rect2i(50, 390, 16, 14)))
	for i in range(20):
		nodes.append(_dfm_node("BtnSelBgm%d" % i, "THyRGBBtn", Rect2i(8, 10 + i * 18, 90, 12)))
	var form := {"class": "TMusicSelMenu", "children": nodes}
	r.set_music_form(form)
	check(r.hit_test_music_sel(Vector2i(52, 448)).get("id") == "exit", "DFM action uses its full runtime bounds")
	check(r.hit_test_music_sel(Vector2i(54, 448)).type == "none", "DFM action right edge is exclusive")
	check(r.hit_test_music_sel(Vector2i(20, 335)).get("index") == 18, "authored row selected at relocated position")
	check(r.hit_test_music_sel(Vector2i(20, 353)).type == "none", "twentieth DFM component stays inert")
	check(r._music_row_rect(18).position == Vector2i(8, 334), "highlight uses same authored row origin as input")
	check(r._music_display_pos("names", Vector2i.ZERO) == Vector2i(7, 25), "names panel uses runtime offsets")
	nodes[2].props.Parent = "UnexpectedParent"
	r.set_music_form(form)
	check(r.hit_test_music_sel(Vector2i(553, 424)).get("id") == "exit", "invalid form uses coherent native fallback")


func _run() -> void:
	_geometry()
	var p := Player.new()
	p.audio_mgr.free()
	var mixer := Mixer.new()
	p.audio_mgr = mixer
	p._ensure_initialized()
	p.open_music_mode()
	var play := HyOriginalLayout.MSEL_BTN_PLAY_RECT.get_center()
	var stop := HyOriginalLayout.MSEL_BTN_STOP_RECT.get_center()
	var prev := HyOriginalLayout.MSEL_BTN_BACK_RECT.get_center()
	var next := HyOriginalLayout.MSEL_BTN_NEXT_RECT.get_center()
	p.handle_logical_click(prev)
	check(p.music_sel_track == 18 and not p.music_sel_playing and mixer.starts.is_empty(), "previous wraps silently")
	p.handle_logical_click(next)
	p.handle_logical_click(Vector2i(100, 199))
	check(p.music_sel_track == 4 and mixer.starts.is_empty(), "row picks without starting")
	p.handle_logical_click(play)
	p.music_sel_elapsed = 7.0
	p.handle_logical_click(Vector2i(100, 199))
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
	var one := HyOriginalLayout.MSEL_BTN_ONEREP_RECT.get_center()
	var all_rows := HyOriginalLayout.MSEL_BTN_ALLREP_RECT.get_center()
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
	p.system_data.set_global_flag(0x3C, true)
	p.enter_title()
	check(p.handle_logical_click(Vector2i(80, 147)) == "open_music", "title opens Music")
	p.handle_logical_click(HyOriginalLayout.MSEL_BTN_BACK_RECT.get_center())
	p.handle_logical_click(HyOriginalLayout.MSEL_BTN_PLAY_RECT.get_center())
	var a := p.audio_mgr
	check(a.last_bgm_path.get_file() == "Track30.bgm" and a.bgm_player.playing, "start last row")
	for mode in ["all", "one", "off"]:
		var button := HyOriginalLayout.MSEL_BTN_ALLREP_RECT if mode == "all" else HyOriginalLayout.MSEL_BTN_ONEREP_RECT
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
	check(not r._music_rects.is_empty(), "original embedded form is bound during game boot")
	check(r._music_action_rect("exit") == Rect2i(494, 411, 60, 14), "original 60x14 autosized return control")
	check(r.hit_test_music_sel(Vector2i(554, 424)).type == "none", "outside original return control")
	check(r.hit_test_music_sel(Vector2i(589, 438)).type == "none", "design-only extents are inert")
	check(p.handle_logical_click(Vector2i(553, 424)) == "music_exit", "return works at original lower-right inside edge")
	p.free()
	await create_timer(0.15).timeout
