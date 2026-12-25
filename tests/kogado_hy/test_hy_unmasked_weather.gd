extends SceneTree
## Native Type5 no-cover gate through decoded public synthetic art + real VM opcodes.
const RAW_DRY := 260
const RAW_WET := 1260
const BG := Color8(219, 45, 70)
const CHECK_BG := Vector2i(61, 250)
const TOP_BLACK := Color8(15, 40, 89)
var failures := 0

class Source extends RefCounted:
	var entries := {}
	func has_entry(path: String) -> bool:
		return entries.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return entries.get(path, PackedByteArray())


class ProbePlayer extends KogadoHyMainPlayer:
	var renders := 0
	func _render_current_state() -> void:
		super._render_current_state()
		renders += 1


func need(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _bmp(rgb: Color, width := 640, height := 480) -> PackedByteArray:
	var raw := PackedByteArray()
	raw.resize(54)
	raw[0] = 0x42
	raw[1] = 0x4d
	var stride := ((width * 3 + 3) / 4) * 4
	raw.encode_u32(2, 54 + stride * height)
	raw.encode_u32(10, 54)
	raw.encode_u32(14, 40)
	raw.encode_u32(18, width)
	raw.encode_u32(22, height)
	raw.encode_u16(26, 1)
	raw.encode_u16(28, 24)
	raw.encode_u32(34, stride * height)
	var row := PackedByteArray()
	row.resize(stride)
	for x in width:
		row[x * 3] = rgb.b8
		row[x * 3 + 1] = rgb.g8
		row[x * 3 + 2] = rgb.r8
	for y in height:
		raw.append_array(row)
	return raw


func _push(code: PackedByteArray, op: int, value: int) -> PackedByteArray:
	var row := PackedByteArray([1, 0, 0, 0, 0, 0, op, 0])
	row.encode_s32(2, value)
	code.append_array(row if op != 0 else row.slice(0, 6))
	return code


func _stage(p: ProbePlayer, bg: int, place: int, selector := 0) -> void:
	var vm := p.engine.vm
	vm.waiting_click = false
	vm.waiting_stage = false
	vm.rain_active = false
	vm.pc = 0
	vm.code = _push(PackedByteArray(), 0x76, place)
	vm.code = _push(vm.code, 0, bg)
	vm.code = _push(vm.code, 0x62, selector)
	vm.code.append_array(PackedByteArray([0x49, 0]))
	p._step_vm_until_pause()
	p._render_current_state()
	need(vm.active_bg == bg and vm.place_id == place and (vm.waiting_click if selector == 0 else vm.waiting_stage),
		"authored place and full-stage/bg dialect")


func _player(entries: Dictionary) -> ProbePlayer:
	var p := ProbePlayer.new()
	p._ensure_initialized()
	p.app_state = p.AppState.AVG
	p.avg_mes_visible = false
	p.engine.vm = SR01ScriptVM.new()
	p.engine.profile = SrTitleProfile.new()
	p.engine.vm.time_hour = 12
	p._connect_vm_signals()
	var provider := Source.new()
	provider.entries = entries
	p.vfs.mount_provider("EvBG", provider)
	p.surface_renderer._surface_cache["SR/StageMaskT"] = UrgalSurface.new(640, 15, TOP_BLACK)
	p.surface_renderer._surface_cache["EvCG/srchr101"] = UrgalSurface.new(2, 2, Color.GREEN)
	p.engine.vm.pending_chars.assign([-1, 101, -1])
	return p


func _pixel(p: ProbePlayer, v: Vector2i) -> Color:
	return p.framebuffer.surface.image.get_pixelv(v)


func _pure() -> void:
	var wx := HyRainEffect.new(0, true)
	wx.x.fill(-1)
	wx.y.fill(0)
	wx.x[0] = 1
	wx.y[0] = -2
	wx.x[25] = 1
	wx.y[25] = 3
	var under := Color8(180, 244, 25, 117)
	var one := Color8(212, 255, 57, 117)
	var both := Color8(244, 255, 89, 117)
	var s := UrgalSurface.new(3, 245, under)
	wx.render_unmasked_window(s, 0)
	need(s.image.get_pixel(1, 0) == one and s.image.get_pixel(1, 238) == one
		and s.image.get_pixel(1, 239) == under and s.image.get_pixel(2, 50) == under,
		"lowest tier spends exactly first 25 slots, with inclusive and top-clipped endpoints")
	s = UrgalSurface.new(3, 245, under)
	wx.render_unmasked_window(s, 4)
	need(s.image.get_pixel(1, 2) == one and s.image.get_pixel(1, 3) == both
		and s.image.get_pixel(1, 238) == both and s.image.get_pixel(1, 239) == one
		and s.image.get_pixel(1, 243) == one and s.image.get_pixel(1, 244) == under,
		"high tier overlap saturates byte RGB and never changes canvas alpha")

	var foreign := UrgalSurface.new()
	foreign.image = Image.create(3, 5, false, Image.FORMAT_RGB8)
	foreign.image.fill(under)
	var rgb := foreign.image.get_data()
	wx.render_unmasked_window(foreign, 4)
	need(foreign.image.get_format() == Image.FORMAT_RGB8 and foreign.image.get_data() == rgb,
		"packed actor-independent painter refuses a non-RGBA8 surface unchanged")
	foreign.image = Image.create(4, 4, true, Image.FORMAT_RGBA8)
	foreign.image.fill(under)
	var mips := foreign.image.get_data()
	wx.render_unmasked_window(foreign, 4)
	need(foreign.image.has_mipmaps() and foreign.image.get_data() == mips,
		"base-level painter refuses to overwrite mip storage")



# The formerly standalone stage/asset probes must pass through the actual
# framebuffer, authored component trees and native selector path instead.
func _renderer_smoke() -> void:
	var p := _player({"srbg010": _bmp(BG)})
	var sr := p.surface_renderer
	if ClassDB.class_exists("UrgalHyCodec"):
		sr.blend_codec = ClassDB.instantiate("UrgalHyCodec")
	var art := Source.new()
	var title := Color8(24, 43, 74)
	var music := Color8(77, 109, 140)
	var button := UrgalSurface.new(46, 66, Color.RED)
	button.image.fill_rect(Rect2i(0, 22, 46, 22), Color.GREEN)
	var frame := UrgalSurface.new(545, 120, Color.TRANSPARENT)
	frame.image.fill_rect(Rect2i(0, 0, 545, 2), Color.YELLOW)
	var mask := UrgalSurface.new(640, 480, Color.BLACK)
	mask.image.fill_rect(Rect2i(320, 0, 320, 480), Color.WHITE)
	art.entries = {"TitleBack": UrgalSurface.new(640, 480, title).image.save_png_to_buffer(),
		"TitleStart": button.image.save_png_to_buffer(),
		"MesBack": UrgalSurface.new(540, 120, Color.BLUE).image.save_png_to_buffer(),
		"MesFrame": frame.image.save_png_to_buffer(),
		"MusicScreen": UrgalSurface.new(640, 480, music).image.save_png_to_buffer(),
		"FadeMask14_Windmill": mask.image.save_png_to_buffer()}
	p.vfs.mount_provider("SR", art)
	sr.set_title_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title())
	p.extra_ui_renderer.bind_forms(preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form)
	var samples := []
	var digests := PackedStringArray()
	var points := [Vector2i(10, 10), Vector2i(31, 37), Vector2i(51, 322),
		Vector2i(100, 100), Vector2i(500, 100), Vector2i(100, 20), Vector2i(101, 20),
		Vector2i(200, 20), Vector2i(201, 20)]
	p.framebuffer.canvas_submitted.connect(func(_seq: int, _us: int, image: Image):
		var row := []
		for point in points:
			row.append(image.get_pixelv(point))
		samples.append(row)
		digests.append(HySaveFormat.slot_digest(image.get_data()).hex_encode()))
	var smoke := preload("res://tests/kogado_hy/isolated_player.gd")
	need(smoke.smoke_authored_render(sr, p.extra_ui_renderer, p.engine.profile)
		and samples.size() == 6, "real authored Title, AVG, MusicSel and Windmill submit six frames")
	if samples.size() == 6:
		need(samples[0][0] == title and samples[0][1] == Color.GREEN
			and samples[1][0] == BG and samples[1][2] == Color.YELLOW and samples[2][0] == music,
			"actual authored title focus, AVG frame and MusicSel background")
		need(samples[3][3] == Color.BLACK and samples[3][4] == Color.BLACK
			and samples[4][3] == Color.BLACK and samples[4][4] == BG
			and samples[5][3] == BG and samples[5][4] == BG, "native rule source/half-mask/destination frames")
	sr.rain_effect.x.fill(-1)
	sr.rain_effect.y.fill(0)
	for pair in [[37, 100], [38, 101], [101, 200], [102, 201]]:
		sr.rain_effect.x[pair[0]] = pair[1]
	need(smoke.smoke_stage_rain(sr, "srbg010") and samples.size() == 8,
		"decoded generated BMP and generated intensity/RainOn submit two real stage frames")
	if samples.size() == 8:
		var lifted := Color8(251, 77, 102)
		need(digests[6] == digests[5] and digests[7] != digests[6]
			and samples[7][5] == lifted and samples[7][6] == BG
			and samples[7][7] == lifted and samples[7][8] == BG, "rain intensity 100 includes 37 but excludes 38 in each layer")
		print("HY_STAGE_SMOKE_FRAMES ", ",".join(digests))
	art.entries.erase("FadeMask14_Windmill")
	sr._surface_cache.erase("SR/FadeMask14_Windmill")
	need(not smoke.smoke_authored_render(sr, p.extra_ui_renderer, p.engine.profile)
		and samples.size() == 8, "missing native rule mask refuses, never claims fallback success")
	need(not smoke.smoke_stage_rain(sr, "absent") and samples.size() == 8,
		"absent background refuses instead of accepting a black dummy frame")
	p.free()


func _run() -> void:
	_renderer_smoke()
	_pure()
	var bmp := _bmp(BG)
	var pane := UrgalSurface.new(640, 480, Color8(33, 71, 85, 0))
	pane.image.fill_rect(Rect2i(100, 50, 100, 240), Color8(33, 71, 85, 128))
	var p := _player({"srbg264": bmp, "srbg274": _bmp(Color.WHITE),
		"srbg284": UrgalSurface.new(640, 480, Color8(44, 99, 140, 0)).image.save_png_to_buffer(),
		"srbg294": UrgalSurface.new(640, 480, Color8(44, 99, 140)).image.save_png_to_buffer(),
		"srbg304": PackedByteArray([0x01, 0x33, 0x99, 0xff]),
		"srbg314": _bmp(BG, 2, 2),
		"srbg324": UrgalSurface.new(640, 480, BG).image.save_jpg_to_buffer(),
		"srbg344": pane.image.save_png_to_buffer()})
	var sr := p.surface_renderer
	_stage(p, RAW_WET, 2)
	var stamps := p.renders
	p._process(1.0)
	need(not sr._window_weather_unmasked and sr._window_weather_mask == null
		and sr._window_weather == null and p.renders == stamps and _pixel(p, CHECK_BG) == BG,
		"fresh quotient 1 no-cover Type5 is suppressed without redraws")

	_stage(p, RAW_DRY, 2)
	var wx := sr._window_weather
	need(sr._window_weather_unmasked and sr._window_weather_unmasked_ink and wx != null
		and sr._window_weather_mask == null and not p.engine.vm.rain_active,
		"ordinary BMP bytes under extensionless resolved key initialize bank0 only")
	if wx == null:
		p.free()
		quit(1)
		return
	wx.x.fill(-1)
	wx.y.fill(0)
	wx.x[0] = 61
	wx.y[0] = 10
	wx.x[1] = 319
	wx.y[1] = 10
	p._render_current_state()
	need(_pixel(p, Vector2i(61, 249)) == Color8(251, 77, 102)
		and _pixel(p, CHECK_BG) == Color8(251, 77, 102)
		and _pixel(p, CHECK_BG + Vector2i.DOWN) == BG,
		"full Stage paints uncloaked WeatherBack through exact final line")
	need(_pixel(p, Vector2i(61, 10)) == TOP_BLACK
		and _pixel(p, Vector2i(319, 239)) == Color.GREEN and _pixel(p, Vector2i(10, 475)) == BG,
		"stage mask, actor front, and unrelated pixels remain untouched by WeatherBack")

	var before := wx.x.duplicate()
	_stage(p, RAW_WET, 2)
	need(wx.x == before and sr._window_weather_unmasked and _pixel(p, CHECK_BG) == Color8(251, 77, 102),
		"same-art q0→q1 uses the existing actual Type5 selection before cover check")
	p.config_state.effect_mode = 1
	stamps = p.renders
	p._process(2.0)
	need(wx.x == before and p.renders == stamps, "Simple holds the existing unmasked phase without new submissions")
	p.config_state.effect_mode = 0
	var unrelated := sr.rain_effect.x.duplicate()
	p._process(1.0 / 30.0)
	need(wx.x == before and p.renders == stamps, "one stage tick does not redraw")
	p._process(1.0 / 30.0)
	need(wx.x != before and p.renders == stamps + 1 and sr.rain_effect.x == unrelated,
		"second stage tick redraws Bank0 once without stepping script Fore/Back particles")

	_stage(p, 260, 0)
	need(not sr._window_weather_unmasked and sr._window_weather_mask == null,
		"same background outside authored Place2 does not opt into unmasked weather")
	_stage(p, 270, 2)
	stamps = p.renders
	p._process(1.0)
	need(sr._window_weather_unmasked and not sr._window_weather_unmasked_ink and p.renders == stamps,
		"authored but saturated white background has no weather-only submissions")

	for unsupported in [280, 290, 300, 310, 330]:
		_stage(p, unsupported, 2)
		stamps = p.renders
		p._process(1.0)
		need(not sr._window_weather_unmasked and p.renders == stamps,
			"zero PNG, opaque PNG, corrupt, undersize, or missing never becomes unmasked: %d" % unsupported)
	_stage(p, 320, 2)
	need(sr._window_weather_unmasked and sr._window_weather_unmasked_ink,
		"verified decoded JPEG is also no-cover")
	sr._surface_cache["SR/FadeMask02_LucasR"] = UrgalSurface.new(640, 480, Color.BLACK)
	_stage(p, 1340, 2, 4)
	var snapshot := sr._prev_stage_surface.image.get_data()
	p._process(2.0 / 30.0)
	need(sr._retained_weather != null and sr._retained_weather._mask == null
		and sr._prev_stage_surface.image.get_data() != snapshot
		and sr._window_weather_mask != null and not sr._window_weather_unmasked,
		"authorized no-cover old frame advances independently of the new typed PNG mask")
	p.free()
	print("AVG Type5 unmasked bank0: failures=%d" % failures)
	quit(1 if failures else 0)


func _initialize() -> void:
	call_deferred("_run")
