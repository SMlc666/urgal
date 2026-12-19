extends SceneTree

const S = KogadoHyMainPlayer.AppState
const Form := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const WAIT_ATLAS := Color8(64, 77, 88)
const PROGRAM := Color8(200, 100, 60)
const KEYED := Color8(130, 40, 80)
const PROBES := [Vector2i(20, 210), Vector2i(300, 210), Vector2i(620, 210),
	Vector2i(410, 400), Vector2i(10, 10)]
var failures := 0


class FrameProbe extends UrgalFramebuffer:
	var shown := PackedColorArray()
	var published := 0

	func present() -> void:
		if surface != null and surface.is_valid():
			shown = PackedColorArray()
			for pixel: Vector2i in PROBES:
				shown.append(surface.image.get_pixelv(pixel))
			published += 1
		super.present()


class EmptyPackCodec extends RefCounted:
	func hypack_list_tsv(_path: String) -> String:
		return ""


class MixerProbe extends HyAudioManager:
	var starts := 0

	func play_bgm_file(path: String, loop: bool = true, limit: int = -1, vm_owned: bool = false) -> AudioStreamWAV:
		starts += 1
		return super.play_bgm_file(path, loop, limit, vm_owned)


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func key(p: KogadoHyMainPlayer, value: Key) -> void:
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = value
	p._forms.route(e)


func _form() -> Dictionary:
	return {"class":"TMusicUnit", "children":[
		Form._panel("MusicPanel", Vector2i.ZERO, Vector2i(640, 480), ""),
		Form._panel("BGPanel", Vector2i.ZERO, Vector2i(640, 480), "MusicPanel", 1, "BGPanelDraw"),
		Form._panel("Curtain00", Vector2i(0, 35), Vector2i(6, 4), "MusicPanel", 3),
		Form._panel("TitleP", Vector2i(500, 25), Vector2i(7, 5)),
		Form._panel("FrameTop", Vector2i(10, 10), Vector2i(12, 12)),
	]}


func _prepared() -> Dictionary:
	var mc := HyMusicuController.new()
	check(mc.load_chart_bytes("0,0,key1,d\n88200,0,key2,f".to_ascii_buffer()), "load synthetic two-note chart")
	var visual := HyMusicuRenderer.new()
	visual.song_bg_surface = UrgalSurface.new(640, 480, PROGRAM)
	visual.curtain_title = UrgalSurface.new(7, 5, Color8(22, 33, 44))
	var wav := AudioStreamWAV.new()
	wav.mix_rate = 8000
	var samples := PackedByteArray()
	samples.resize(80000)
	wav.data = samples
	return {"chart":mc,"visual":visual,"keys":{},"count":0,"wav":wav}


func _player() -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	p.audio_mgr.free()
	p.audio_mgr = MixerProbe.new()
	p.engine.codec = EmptyPackCodec.new() # Keep the same deferred Free Play launch branch without external input.
	p.engine.profile = SrTitleProfile.new()
	p.engine.musicu = HyMusicuController.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		p.free()
		return null
	p.set_process(false)
	var fb := FrameProbe.new()
	p.add_child(fb)
	p.framebuffer = fb
	var sr := p.surface_renderer
	sr.configure(p.vfs, fb)
	check(p.musicu_renderer.set_musicu_form(_form()), "component-tree Musicu destination")
	var assets := sr._surface_cache
	assets["SR/Wait"] = UrgalSurface.new(240, 352, WAIT_ATLAS)
	var mask := UrgalSurface.new(640, 480, Color.BLACK)
	mask.image.fill_rect(Rect2i(0, 0, 200, 480), Color.WHITE)
	mask.image.fill_rect(Rect2i(200, 0, 221, 480), Color8(121, 120, 119))
	assets["SR/FadeMask07_Swirl"] = mask
	# Keyed FrameTop uses the real custom blitter (its target must be offscreen).
	assets["SR/SongFrameTop"] = UrgalSurface.new(12, 12, KEYED)
	var t := DirAccess.create_temp("freeplay-swirl-test")
	if t == null:
		p.free()
		return null
	p.set_meta("_swirl_fixture", t)
	var dir := t.get_current_dir().path_join("Song/SR01")
	DirAccess.make_dir_recursive_absolute(dir)
	for name in ["song.adp", "Song.pak"]:
		var stub := FileAccess.open(dir.path_join(name), FileAccess.WRITE)
		if stub == null:
			p.free()
			return null
		stub.close()
	p.engine.game_dir = t.get_current_dir()
	p.system_data.unlocked_bgm.append(1)
	p.config_state.timing_mode = 1
	return p


func _begin(p: KogadoHyMainPlayer) -> int:
	check(p.open_song_select(), "isolated SR01 selection opens")
	p.framebuffer.surface.image.fill(Color8(20, 30, 120))
	p.framebuffer.present()
	check(p.start_musicu_session("SR01"), "ordinary Free Play transport accepts PLAY")
	# The independent preparation result is delivered synchronously by this
	# fixture; no filesystem worker, wall-clock sampling or native process.
	p._performance._prepare.cancel()
	return p._performance._request


func _inert(p: KogadoHyMainPlayer, starts: int) -> bool:
	var mixer := p.audio_mgr as MixerProbe
	key(p, KEY_D)
	return p._performance.pending and not p._performance.can_judge() 		and mixer.starts == starts and (mixer.bgm_player == null or not mixer.bgm_player.playing) 		and not p.engine.musicu.is_playing and p.engine.musicu.current_pcm_pos == 0 		and p.engine.musicu.score == 0 and p.engine.musicu.last_judgment == -1


func _visual(p: KogadoHyMainPlayer) -> void:
	var fb := p.framebuffer as FrameProbe
	var request := _begin(p)
	p._process(33.0 / 30.0) # existing Wait 0 fade is over, retained page shown
	var retained := fb.shown.duplicate()
	check(retained[0] == Color.BLACK and retained[3] == WAIT_ATLAS, "retained Wait page before preparation")
	p._performance._prepared(_prepared(), request)
	check(fb.shown == retained, "successful prepare begins with retained Wait snapshot, not a direct curtain cut")
	check(_inert(p, 0), "prepared p0 cannot start audio, clock or input")
	p._process(16.0 / 30.0)
	check(fb.shown[0] == PROGRAM and fb.shown[1] == Color8(106, 53, 31)
		and fb.shown[2] == Color.BLACK and fb.shown[4] == KEYED,
		"p16 submits bright/soft/dark rule zones and captures the keyed overlay offscreen")
	check(p.musicu_renderer.curtain != null and p.musicu_renderer.curtain.steps == 0
		and _inert(p, 0), "interior Swirl neither spends curtain steps nor starts chart input/audio")
	p._process(15.0 / 30.0)
	check(fb.shown[2] == Color8(106, 53, 31) and _inert(p, 0),
		"p31 retains a weighted dark-mask Wait contribution before exact terminal")
	var count := fb.published
	p._process(1.0 / 30.0)
	check(fb.published == count + 1 and fb.shown[0] == PROGRAM and fb.shown[1] == PROGRAM
		and fb.shown[2] == PROGRAM and fb.shown[3] == PROGRAM and fb.shown[4] == KEYED,
		"p32 actually submits the complete staged destination without a Wait remnant")
	check(p.musicu_renderer.curtain != null and p.musicu_renderer.curtain.steps == 0
		and _inert(p, 0), "terminal presentation precedes the untouched curtain/audio clock")
	# Use the existing curtain/count-in and transport. No custom delay or
	# threshold is introduced by the supervisor effect.
	p._process(81.0 / 30.0)
	check(p.musicu_renderer.curtain != null and p.musicu_renderer.curtain.steps == 81
		and _inert(p, 0), "all original port curtain steps still gate playback")
	p._process(1.0 / 30.0)
	check((p.audio_mgr as MixerProbe).starts == 1 and p.engine.musicu.is_playing
		and p.engine.musicu.current_pcm_pos == 0 and p._performance.can_judge(),
		"existing transport starts once only when curtain releases at its previous boundary")
	p.open_song_select()


func _abandoned(p: KogadoHyMainPlayer) -> void:
	var prior := _begin(p)
	p._process(33.0 / 30.0)
	p._performance._prepared(_prepared(), prior)
	p._process(8.0 / 30.0)
	key(p, KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT and not p._performance.pending and p.musicu_renderer.curtain == null,
		"ESC during reveal retires stage and returns to selection")
	var next := _begin(p)
	p._performance._prepared(_prepared(), prior)
	check(next != prior and p.musicu_renderer.curtain == null and _inert(p, 1),
		"stale successful prepare cannot resurrect a retired reveal or audio")
	p._process(33.0 / 30.0)
	p._performance._prepared({"error":"fixture decode failure"}, next)
	p._process(1.1)
	check(not p._performance.error.is_empty() and p.musicu_renderer.curtain == null
		and (p.audio_mgr as MixerProbe).starts == 1, "failed prepare cannot start a transition or playback")


func _cached_and_interrupted(p: KogadoHyMainPlayer) -> void:
	var request := _begin(p)
	p._process(8.0 / 30.0)
	p._performance._prepared(_prepared(), request)
	check(p.musicu_renderer.curtain == null and _inert(p, 1),
		"fast prepare cannot cut the Wait 0 fade or start the chart")
	p._process(24.0 / 30.0)
	var retained := (p.framebuffer as FrameProbe).shown.duplicate()
	check(p.musicu_renderer.curtain == null and retained[3] == WAIT_ATLAS,
		"Wait fade publishes its own terminal before the cached Swirl route")
	p._process(0.0)
	check(p.musicu_renderer.curtain != null and p.musicu_renderer.curtain.steps == 0
		and (p.framebuffer as FrameProbe).shown == retained and _inert(p, 1),
		"cached result captures the most recently retained Wait frame")
	p._process(12.0 / 30.0)
	p.audio_mgr.stop_bgm()
	p._process(24.0 / 30.0)
	check(p._performance.error == "Audio request interrupted" and p.musicu_renderer.curtain == null
		and (p.audio_mgr as MixerProbe).starts == 1 and not p.engine.musicu.is_playing,
		"lost audio generation cannot spend terminal or curtain time or start playback")
	p._performance.recover(false)

	request = _begin(p)
	p._process(33.0 / 30.0)
	p.surface_renderer._surface_cache["SR/FadeMask07_Swirl"] = UrgalSurface.new(639, 480, Color.WHITE)
	p._performance._prepared(_prepared(), request)
	check(p.musicu_renderer.curtain != null and p.musicu_renderer.curtain.steps == 0
		and (p.framebuffer as FrameProbe).shown[2] == PROGRAM and _inert(p, 1),
		"malformed Swirl art falls back to a plain curtain without stale frames or audio")
	key(p, KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT and not p._performance.pending,
		"bad mask fallback preserves the existing abort route")


func _authored_rule(source: String) -> void:
	var p := _player()
	if p == null:
		check(false, "authored mask fixture creation")
		return
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	var bank := HyPackVFSProvider.new()
	if codec == null or not bank.open(source.path_join("SR.pak"), codec):
		check(false, "open original SR.pak read-only")
		p.free()
		return
	p.vfs.mount_provider("SR", bank)
	p.surface_renderer._surface_cache.erase("SR/FadeMask07_Swirl")
	var swirl := p.surface_renderer.load_surface("SR/FadeMask07_Swirl")
	var crystal := p.surface_renderer.load_surface("SR/FadeMask08_Crystal")
	if swirl == null or crystal == null or swirl.image.get_size() != Vector2i(640, 480) 			or crystal.image.get_size() != Vector2i(640, 480):
		check(false, "both authored masks decode at exact program size")
		p.free()
		return
	check(swirl.image.get_data() != crystal.image.get_data(), "original effect 20 Swirl is distinct from effect 21 Crystal")
	var request := _begin(p)
	p.engine.codec = codec # Execute the already-built native Q7 blend, not the synthetic pack codec.
	p._process(33.0 / 30.0)
	var retained: Image = p.framebuffer.surface.image.duplicate()
	p._performance._prepared(_prepared(), request)
	var examined := 0
	var unchanged := 0
	var mixed := 0
	var revealed := 0
	var prior := 0
	for phase: int in [5, 11, 16, 23, 31]:
		p._process(float(phase - prior) / 30.0)
		prior = phase
		for y in range(151, 361, 13):
			for x in range(23, 619, 23):
				var ink := swirl.image.get_pixel(x, y)
				var mean := floori(float(ink.r8 + ink.g8 + ink.b8) / 3.0)
				var nibble := clampi(mean - 240 + phase * 8, 0, 15)
				var ratio := ceilf(17.0 * float(nibble) / 2.0) / 128.0
				var before: Color = retained.get_pixel(x, y)
				var expected := Color8(before.r8 + floori((PROGRAM.r8 - before.r8) * ratio),
					before.g8 + floori((PROGRAM.g8 - before.g8) * ratio),
					before.b8 + floori((PROGRAM.b8 - before.b8) * ratio))
				var seen := p.framebuffer.surface.image.get_pixel(x, y)
				examined += 1
				mixed += int(seen != before and seen != PROGRAM)
				unchanged += int(seen == before)
				revealed += int(seen == PROGRAM)
				check(seen == expected, "authored Swirl sensor p%d (%d,%d)" % [phase, x, y])
	check(mixed > 0 and unchanged > 0 and revealed > 0, "real Swirl mask exhibits all three feature classes")
	p._process(1.0 / 30.0)
	check((p.framebuffer as FrameProbe).shown[2] == PROGRAM and _inert(p, 0),
		"real Swirl reaches clean authored-mask terminal before audio")
	print("Authored Swirl mask samples=", examined, " retained=", unchanged, " mixed=", mixed, " revealed=", revealed)
	p.free()


func _run() -> void:
	var p := _player()
	if p == null:
		quit(2)
		return
	_visual(p)
	_abandoned(p)
	_cached_and_interrupted(p)
	p.free()
	var path := OS.get_environment("URGAL_SR_DIR")
	if not path.is_empty():
		_authored_rule(path)
	print("Free Play Swirl failures=", failures)
	quit(0 if failures == 0 else 1)
