extends RefCounted

## Owned Song menu viewport, authored form, real mixer and generated art.
## Compare both the CPU paint and the texture update, never display scanout.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const Extra := preload("res://tests/kogado_hy/fixture_extra_forms.gd")

class MusicPainter extends HyExtraUiRenderer:
	var paints := 0

	func render_music_sel(track: int, playing: bool, one: bool, all: bool,
			elapsed: float = 0.0, hover := "", pressed := "") -> bool:
		paints += 1
		return super.render_music_sel(track, playing, one, all, elapsed, hover, pressed)

class OwnedPlayer extends KogadoHyMainPlayer:
	func _ready() -> void:
		_ensure_initialized() # Explicit synthetic boot below; never use ambient game directories.


var _tree: SceneTree
var _player: OwnedPlayer
var _painter := MusicPainter.new()
var _texture_updates := 0
var _compose_counts := Vector3i.ZERO
var _count_mismatches := 0
var _frames := HashingContext.new()
var _failures := 0


func _check(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		printerr("Music clock: ", label)


static func _write(path: String, data: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(data)
	return file.get_error() == OK


static func _wav(value: int) -> PackedByteArray:
	# Thirty seconds of real mono PCM in a compact RIFF fixture. Seeking
	# later shortens the EOF test, not its mixer/finished signal path.
	var pcm := PackedByteArray()
	pcm.resize(8000 * 30 * 2)
	for i in 8000 * 30:
		pcm.encode_s16(i * 2, value if i % 16 < 8 else -value)
	var header := "524946460000000057415645666d74201000000001000100401f0000803e0000020010006461746100000000".hex_decode()
	header.encode_u32(4, pcm.size() + 36)
	header.encode_u32(40, pcm.size())
	return header + pcm


static func _digit(digit: int) -> Color:
	return Color8(22 + 21 * digit, 181 - 11 * digit, 66 + 6 * digit)


static func _make_game(path: String) -> bool:
	Fixture._make_fixture(path, false)
	var forms := TitleFixture.serialize(Forms.title())
	forms.append_array(TitleFixture.serialize(Extra.get_form("TMusicSelMenu")))
	var numbers := UrgalSurface.new(8, 140)
	for i in 10:
		numbers.fill_rect(Rect2i(0, i * 14, 8, 14), _digit(i))
	var art := {
		"TitleBack": UrgalSurface.new(640, 480, Color.DARK_BLUE).image.save_png_to_buffer(),
		"TitleMusic": UrgalSurface.new(46, 66, Color.WHITE).image.save_png_to_buffer(),
		"MusicScreen": UrgalSurface.new(640, 480, Color.DARK_SLATE_GRAY).image.save_png_to_buffer(),
		"MusicSelect": UrgalSurface.new(280, 21, Color8(129, 22, 71, 100)).image.save_png_to_buffer(),
		"MusicTimeNum": numbers.image.save_png_to_buffer(),
	}
	for spec: Array in Extra.MUSIC.values():
		var size: Vector2i = spec[1].size
		var frames := 4 if spec[0] == "exit" else 5
		var atlas := UrgalSurface.new(size.x, size.y * frames)
		for i in frames:
			atlas.fill_rect(Rect2i(0, i * size.y, size.x, size.y), _digit(i))
		art[spec[2]] = atlas.image.save_png_to_buffer()
	Fixture._write_pack_entries(path.path_join("SR.pak"), art)
	return DirAccess.make_dir_absolute(path.path_join("BGM")) == OK 		and _write(path.path_join("FixtureLayout.exe"), forms) 		and _write(path.path_join("BGM/Track29.bgm"), _wav(2300)) 		and _write(path.path_join("BGM/Track01.bgm"), _wav(4100))


func _send(event: InputEventMouse, rect: Rect2i) -> void:
	var area := _player.framebuffer.get_global_rect()
	var factor := minf(area.size.x / 640.0, area.size.y / 480.0)
	event.position = area.get_center() + (Vector2(rect.get_center()) + Vector2(0.5, 0.5) - Vector2(320, 240)) * factor
	_player.get_viewport().push_input(event, true)


func _click(rect: Rect2i) -> void:
	_check(rect.has_area(), "ordinary input needs a live DFM rectangle")
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		_send(event, rect)


func _action(id: String) -> Rect2i:
	return _painter._music_action_rect(id)


func _audio_owner() -> AudioStreamPlayback:
	var bgm := _player.audio_mgr.bgm_player
	if _player._music_source != bgm or not bgm.playing or not bgm.stream is AudioStreamWAV 			or bgm.stream.loop_mode != AudioStreamWAV.LOOP_DISABLED:
		return null
	return bgm.get_stream_playback()


func _read_number(id: String) -> int:
	var rect := _painter.component_rect("TMusicSelMenu", id)
	var img := _player.framebuffer.surface.image
	var shown := 0
	for col in 2:
		var color := img.get_pixelv(rect.position + Vector2i(2 + col * 8, 3)).to_rgba32()
		var digit := -1
		for k in 10:
			if color == _digit(k).to_rgba32():
				digit = k
				break
		if digit < 0:
			return -1
		shown = shown * 10 + digit
	return shown


func _observe(label: String, minutes: int, seconds: int) -> void:
	var minute := _read_number("NumMin")
	var second := _read_number("NumSec")
	_check(minute == minutes and second == seconds, "%s real pixels wanted %02d:%02d got %02d:%02d" %
		[label, minutes, seconds, minute, second])
	var p := _player
	_frames.update(JSON.stringify([label, p.music_sel_elapsed, minute, second, p.music_sel_track,
		p.music_sel_playing, p.music_sel_repeat_one, p.music_sel_repeat_all, p._music_request,
		p.audio_mgr._async_generation, p.audio_mgr.last_bgm_path.get_file(), _audio_owner() != null]).to_ascii_buffer())
	_frames.update(p.framebuffer.surface.image.get_data())


func _step(delta: float, minutes: int, seconds: int, paints: int) -> void:
	var old := Vector3i(_painter.paints, _player.framebuffer.perf_submit_sequence, _texture_updates)
	var elapsed := _player.music_sel_elapsed
	var owner := _audio_owner()
	var generation := _player.audio_mgr._async_generation
	_player._process(delta)
	var actual := Vector3i(_painter.paints, _player.framebuffer.perf_submit_sequence, _texture_updates) - old
	_compose_counts += actual
	_count_mismatches += int(actual != Vector3i(paints, paints, paints))
	_check(_player.music_sel_elapsed == elapsed + delta and owner != null and _audio_owner() == owner 		and _player.audio_mgr._async_generation == generation, "visual delivery preserves elapsed and the same playing mixer owner")
	_observe("clock", minutes, seconds)


func _await_finished() -> void:
	var p := _player
	var request := p._music_request
	var submitted := _texture_updates
	# This is a real mixer completion, not a synthetic signal or held timer.
	p.audio_mgr.bgm_player.seek(p.audio_mgr.get_bgm_duration_sec() - 0.07)
	var deadline := Time.get_ticks_msec() + 3000
	while request == p._music_request and Time.get_ticks_msec() < deadline:
		await _tree.process_frame
	_check(p._music_request == request + 1 and _texture_updates > submitted,
		"exactly one real EOF was consumed and submitted immediately")


func run(tree: SceneTree) -> int:
	var path := DirAccess.create_temp("urgal-music-clock")
	if path == null or not _make_game(path.get_current_dir()):
		_check(false, "could not stage runtime-generated Hy archives and WAV files")
		return _failures
	_tree = tree
	var p := OwnedPlayer.new()
	_player = p
	p.extra_ui_renderer = _painter
	p.saves.configure("symphonic_rain", path.get_current_dir().path_join("saves"))
	p.hosted_by_launcher = true
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	tree.root.add_child(p)
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.set_process(false)
	if p.boot_game(path.get_current_dir()) != OK or not p.is_title_boot_ready():
		_check(false, "owned fixture must boot with the native Hy codec and authored forms")
		p.free()
		return _failures
	p.system_data.set_global_flag(0x3C, true)
	p.enter_title()
	await tree.process_frame
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_click(p.surface_renderer.title_rect("music"))
	if p.app_state != p.AppState.MUSIC_MODE:
		_check(false, "actual Title Music input enters the authored menu (view %s, title hit %s)" %
			[p.framebuffer.get_global_rect(), p.surface_renderer.hit_test_title(p.surface_renderer.title_rect("music").get_center())])
		p.free()
		return _failures
	p.framebuffer.perf_sample = true
	p.framebuffer.texture.changed.connect(func(): _texture_updates += 1)
	_frames.start(HashingContext.HASH_SHA256)
	_click(_action("play"))
	var first := _audio_owner()
	if first == null or _texture_updates == 0:
		_check(false, "Play starts the generated Track29 via the ordinary mixer and submits")
		p.free()
		return _failures
	_observe("play", 0, 0)

	for i in 64:
		_step(1.0 / 64.0, 0, int(i == 63), int(i == 63))
	_step(0.0, 0, 1, 0)
	_step(58.75, 0, 59, 1)
	_step(0.25, 1, 0, 1)
	_step(0.125, 1, 0, 0)
	_step(5939.625, 99, 59, 1)
	_step(0.25, 99, 0, 1)
	_step(60.0, 99, 0, 0)
	_step(0.75, 99, 0, 0)
	_step(0.25, 99, 1, 1)

	var repeat := _action("repeat_one")
	var original_repeat := p.framebuffer.surface.image.get_region(repeat).get_data()
	var updates := _texture_updates
	_send(InputEventMouseMotion.new(), repeat)
	var hover := p.framebuffer.surface.image.get_region(repeat).get_data()
	_check(hover != original_repeat and _texture_updates == updates + 1, "hover submits immediately without a clock pulse")
	_observe("hover", 99, 1)
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = true
	_send(button, repeat)
	_check(not p.music_sel_repeat_one and _texture_updates == updates + 2
		and p.framebuffer.surface.image.get_region(repeat).get_data() != hover, "repeat press submits but does not commit")
	_observe("press", 99, 1)
	button = button.duplicate() as InputEventMouseButton
	button.pressed = false
	_send(button, repeat)
	_check(p.music_sel_repeat_one and _audio_owner() == first and _texture_updates == updates + 3,
		"repeat release submits without restarting audio")
	_observe("repeat", 99, 1)
	updates = _texture_updates
	_click(_action("next"))
	var second := _audio_owner()
	_check(p.music_sel_track == 1 and p.music_sel_elapsed == 0.0 and second != null and second != first
		and _texture_updates > updates, "Next immediately resets display and replaces the actual mixer playback")
	_observe("next", 0, 0)
	await _await_finished()
	_check(p.music_sel_elapsed == 0.0 and p.music_sel_track == 1 and _audio_owner() != null and _audio_owner() != second,
		"repeat EOF restarts the same track and submits 00:00")
	_observe("repeat_eof", 0, 0)
	_click(repeat)
	_step(1.125, 0, 1, 1)
	await _await_finished()
	_check(not p.music_sel_playing and p.music_sel_elapsed == 0.0 and _audio_owner() == null,
		"ordinary EOF clears the presentation without another tick")
	_observe("eof", 0, 0)
	updates = _texture_updates
	_click(_action("play"))
	var restarted := _audio_owner()
	_check(restarted != null and p.music_sel_elapsed == 0.0 and _texture_updates > updates, "Play after EOF starts at 00:00")
	_observe("restart", 0, 0)
	_step(0.125, 0, 0, 0)
	updates = _texture_updates
	_click(_action("stop"))
	_check(not p.music_sel_playing and p.music_sel_elapsed == 0.0 and _audio_owner() == null
		and _texture_updates > updates, "Stop immediately publishes stopped state and zeros")
	_observe("stop", 0, 0)

	print("Music clock owned trace=", _frames.finish().hex_encode(), " counts(cpu,submit,texture)=", _compose_counts)
	_check(_count_mismatches == 0 and _compose_counts == Vector3i(7, 7, 7),
		"only shown digits may charge a timer redraw; mismatches=%d" % _count_mismatches)
	p.audio_mgr.stop_all()
	p.free()
	await tree.create_timer(0.12).timeout
	return _failures
