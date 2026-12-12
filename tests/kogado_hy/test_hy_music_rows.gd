extends SceneTree
## Asset-free TMusicSelMenu input test. Coordinates below exercise the existing
## hit boxes; they are not evidence for native list geometry.

class Mixer extends HyAudioManager:
	var starts := []
	func play_bgm_file_async(path: String, _loop: bool = true, _on_ready: Callable = Callable(), _vm_owned: bool = false) -> bool:
		starts.append(path.get_file())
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
	p.free()
	print("Music row failures=", failures)
	quit(1 if failures else 0)
