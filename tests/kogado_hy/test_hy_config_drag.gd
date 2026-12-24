extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

# Bindings and ranges are behavior contracts. Geometry comes from the active
# form; the relocated fixture below has an independent geometric oracle.
const SLIDERS := [
	["bgm_vol", "BGMV", 0, 100],
	["voice_vol", "VoiceV", 0, 100],
	["se_vol", "SEV", 0, 100],
	["rear_vol", "RearV", 0, 100],
	["text_speed", "Speed", 0, 100],
	["mes_alpha", "MesBox", 0, 100],
	["auto_delay", "ASkip", 0, 5000],
	["main_vol", "MainV", 0, 100],
	["key_vol", "KeyV", 0, 100],
]

# Independent complete button contract from the old callback/atlas and initializer tables.
const EXPECTED_BUTTONS := [
	["sys_default", "SysBtnNormalSet", Vector2i(245, 45), Vector2i(5, 1), "action", "sys_default"],
	["disp_full", "DispFullBtn", Vector2i(137, 153), Vector2i(0, 0), "disp", 0],
	["disp_window", "DispWindowBtn", Vector2i(210, 153), Vector2i(1, 0), "disp", 1],
	["fps_nosync", "FpsNoSyncBtn", Vector2i(102, 181), Vector2i(2, 0), "fps", 0],
	["fps_normal", "FpsFullBtn", Vector2i(174, 181), Vector2i(0, 0), "fps", 1],
	["fps_30", "Fps30Btn", Vector2i(246, 181), Vector2i(3, 0), "fps", 2],
	["adv_default", "AdvBtnNormalSet", Vector2i(245, 257), Vector2i(5, 1), "action", "adv_default"],
	["fx_normal", "EffectNormal", Vector2i(138, 399), Vector2i(4, 0), "effect", 0],
	["fx_simple", "EffectSimple", Vector2i(210, 399), Vector2i(5, 0), "effect", 1],
	["place_on", "PlaceON", Vector2i(138, 427), Vector2i(6, 0), "place", 1],
	["place_off", "PlaceOFF", Vector2i(210, 427), Vector2i(7, 0), "place", 0],
	["music_default", "MusicBtnNormalSet", Vector2i(565, 45), Vector2i(5, 1), "action", "music_default"],
	["auto_adv_on", "AutoAdvON", Vector2i(458, 134), Vector2i(6, 0), "auto_adv", 1],
	["auto_adv_off", "AutoAdvOFF", Vector2i(530, 134), Vector2i(7, 0), "auto_adv", 0],
	["auto_free_on", "AutoFreeON", Vector2i(458, 162), Vector2i(6, 0), "auto_free", 1],
	["auto_free_off", "AutoFreeOFF", Vector2i(530, 162), Vector2i(7, 0), "auto_free", 0],
	["rank_easy", "RankEasy", Vector2i(422, 220), Vector2i(0, 1), "rank", 0],
	["rank_normal", "RankNormal", Vector2i(494, 220), Vector2i(4, 0), "rank", 1],
	["rank_hard", "RankHard", Vector2i(566, 220), Vector2i(1, 1), "rank", 2],
	["word_normal", "WordNormal", Vector2i(422, 279), Vector2i(4, 0), "word", 0],
	["word_hiqual", "WordHiQuality", Vector2i(494, 279), Vector2i(2, 1), "word", 1],
	["word_off", "WordOFF", Vector2i(566, 279), Vector2i(7, 0), "word", 2],
	["anime_on", "AnimeON", Vector2i(458, 337), Vector2i(6, 0), "anime", 1],
	["anime_off", "AnimeOFF", Vector2i(530, 337), Vector2i(7, 0), "anime", 0],
	["timing_sound", "TimingSound", Vector2i(458, 365), Vector2i(3, 1), "timing", 0],
	["timing_timer", "TimingTimer", Vector2i(530, 365), Vector2i(4, 1), "timing", 1],
	["cfg_exit", "BtnExit", Vector2i(564, 424), Vector2i(6, 1), "action", "exit"],
]


class Parts extends RefCounted:
	func has_entry(path: String) -> bool:
		return path == "CfgParts"

	func read_entry(_path: String) -> PackedByteArray:
		var atlas := UrgalSurface.new(552, 224, Color.TRANSPARENT)
		# CfgParts: vertical blocks for the 11x12 arrow and 9x15 knob.
		atlas.image.fill_rect(Rect2i(500, 112, 11, 12), Color.RED)
		atlas.image.fill_rect(Rect2i(500, 136, 11, 12), Color.YELLOW)
		atlas.image.fill_rect(Rect2i(491, 112, 9, 15), Color.CYAN)
		atlas.image.fill_rect(Rect2i(491, 127, 9, 15), Color.ORANGE)
		atlas.image.fill_rect(Rect2i(414, 140, 69, 28), Color.MAGENTA) # Return hover
		return atlas.image.save_png_to_buffer()


class ReleaseProbePlayer extends KogadoHyMainPlayer:
	var observe: Callable

	func _input(event: InputEvent) -> void:
		if observe.is_valid() and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			observe.call("receipt")
		super._input(event)

	func apply_config() -> void:
		if observe.is_valid():
			observe.call("apply_begin")
		super.apply_config()
		if observe.is_valid():
			observe.call("apply_end")


class ReleaseProbeSave extends UrgalSaveSandbox:
	var observe: Callable

	func write_bytes_atomic(filename: String, _data: PackedByteArray) -> Error:
		observe.call(filename)
		return OK


class ReleaseProbeWipe extends "res://tests/kogado_hy/manual_page_wipe.gd":
	var observe: Callable

	func begin(fb: UrgalFramebuffer, mask: UrgalSurface, draw_offscreen: Callable, publish_terminal := false) -> bool:
		if not observe.is_valid():
			return super.begin(fb, mask, draw_offscreen, publish_terminal)
		var wrapped := func() -> bool:
			observe.call("target_begin")
			var drawn: bool = draw_offscreen.call()
			observe.call("target_end")
			return drawn
		return super.begin(fb, mask, wrapped, publish_terminal)


var _failures := 0
var _wipe := ReleaseProbeWipe.new()


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	_check_word_mode_ini()
	_check_prepared_origin()
	_case("")
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_case(game)
	print("Hy Config drag failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _point(p: KogadoHyMainPlayer, id: String) -> Vector2:
	var rect: Rect2i = p.system_ui_renderer.config_layout.rect(id)
	_expect(rect.has_area() and Rect2i(Vector2i.ZERO, Vector2i(p.framebuffer.size)).encloses(rect),
		"usable Config control: " + id)
	return Vector2(rect.get_center())


func _check_prepared_origin() -> void:
	var fb := UrgalFramebuffer.new()
	fb.configure(1, 1)
	var rule := UrgalSurface.new(1, 1, Color8(232, 232, 232))
	var paint := func() -> bool:
		fb.surface.image.fill(Color.WHITE)
		_wipe.usec += 10000
		return true
	_wipe.usec += 70000 # synchronous setup before begin, then 10ms in paint
	_expect(_wipe.begin(fb, rule, paint), "Start timed software wipe")
	_wipe.usec += 2000
	_wipe.tick(fb, null, 0.105)
	_expect(_wipe._last_step == 0 and fb.surface.image.get_pixel(0, 0).r8 == 0,
		"Setup and offscreen paint must leave the first 2 ms on the source")
	var previous := 2000
	for row in [[29999, 0], [30000, 8], [64999, 8], [65000, 16], [99999, 16],
			[100000, 24], [1064999, 248], [1065000, 255]]:
		_wipe.usec += row[0] - previous
		_wipe.tick(fb, null, (row[0] - previous) / 1000000.0)
		previous = row[0]
		_expect(_wipe._last_step == row[1] and _wipe.active(), "GameTimer boundary %d us" % previous)
		if previous == 65000:
			_expect(fb.surface.image.get_pixel(0, 0).r8 == (255 * 68 >> 7), "Second tick feather")
	_expect(not _wipe.begin(fb, rule, func() -> bool: return false) and not _wipe.active(),
		"Failed offscreen draw discards the old transition and its origin")
	_wipe.usec += 500000
	_expect(_wipe.begin(fb, rule, paint), "A retry can use its own begin timestamp")
	_wipe.tick(fb, null, 0.110)
	_expect(is_zero_approx(_wipe._elapsed), "Failed preparation cannot age a retry")
	_expect(_wipe.begin(fb, rule, paint), "Replace a pending wipe")
	_wipe.usec += 200000
	_wipe.tick(fb, null, 0.007)
	_expect(is_equal_approx(_wipe._elapsed, 0.007), "A long preparation cannot inflate a shorter delta")
	var old_scale := Engine.time_scale
	Engine.time_scale = 1.0
	var cap := float(Engine.max_physics_steps_per_frame) / Engine.physics_ticks_per_second
	var lost_usec := 70000
	for mode in ["foreground", "inactive", "invalidated", "scaled", "oversize"]:
		_expect(_wipe.begin(fb, rule, paint), "Prepare independent stall: " + mode)
		_wipe.usec += 30000
		_wipe.tick(fb, null, 0.030, false, true)
		var gap := roundi(cap * 1000000.0) + (lost_usec if mode != "oversize" else 200000)
		_wipe.usec += gap
		if mode == "invalidated":
			_wipe.invalidate_delivery_clock()
		var recover: bool = mode == "foreground"
		Engine.time_scale = 0.5 if mode == "scaled" else 1.0
		_wipe.tick(fb, null, cap, false, mode != "inactive")
		Engine.time_scale = 1.0
		_expect(is_equal_approx(_wipe._elapsed, 0.030 + (gap / 1000000.0 if recover else cap)),
			"Only a consecutive unscaled foreground cap recovers elapsed time: " + mode)
	Engine.time_scale = old_scale
	_wipe.cancel()
	var ready_now := func() -> bool: return true
	_expect(_wipe.begin(fb, rule, ready_now), "Immediate begin after cancel")
	_wipe.tick(fb, null, 0.100)
	_expect(is_zero_approx(_wipe._elapsed), "A same-instant dispatch gets no pre-action time")
	_wipe.usec += 17000
	_wipe.tick(fb, null, 0.017)
	_expect(is_equal_approx(_wipe._elapsed, 0.017), "A later dispatch advances normally")
	_wipe.usec += 1000
	_wipe.tick(fb, null, 0.130)
	_expect(_wipe._last_step == 0, "A delayed engine delta cannot recharge page preparation")
	_wipe.begin(fb, rule, ready_now)
	_wipe.usec += 1065000
	_wipe.tick(fb, null, 1.065, true)
	_wipe.usec += 34000
	_wipe.tick(fb, null, 0.034, true)
	_expect(_wipe.active(), "30 fps mode does not dispatch again inside the terminal tick")
	_wipe.usec += 1000
	_wipe.tick(fb, null, 0.001, true)
	_expect(not _wipe.active(), "30 fps mode transfers ownership at the next timer update")
	_wipe.cancel()
	fb.free()


func _settle_page(p: KogadoHyMainPlayer) -> void:
	if p._page_wipe.active():
		_wipe.advance(p, 32.0 / 30.0)
		_expect(p._page_wipe.active(), "The terminal composite still owns input")
		_wipe.advance(p, 0.0)
		_expect(not p._page_wipe.active(), "The next dispatch consumes completion")


func _check_catch_up(p: KogadoHyMainPlayer, left: Vector2, option: Vector2) -> void:
	# A long frame may consume several ticks but is still one dispatch.
	p.open_config_menu()
	var volume := p.config_state.bgm_vol
	for opening in [true, false]:
		if not opening:
			p._handle_key(KEY_ESCAPE)
		var target := p._page_wipe._target
		_wipe.advance(p, (31.0 if opening else 30.0) / 30.0)
		_wipe.advance(p, (2.0 if opening else 5.0) / 30.0)
		_expect(not target.is_empty() and p.framebuffer.surface.image.get_data() == target,
			"Catch-up produces the destination in the software framebuffer")
		_expect(p._page_wipe.active(), "Catch-up cannot consume its own terminal draw")
		var point := left if opening else option
		_mouse(p, point, MOUSE_BUTTON_LEFT)
		_expect(p.title_pressed.is_empty() and not p.system_ui_renderer.config_layout.has_capture(),
			"A terminal-frame press must not arm a return gesture")
		_wipe.advance(p, 0.0)
		_expect(not p._page_wipe.active(), "Completion needs another dispatch, not another elapsed tick")
		_mouse(p, point, MOUSE_BUTTON_LEFT, false)
		_expect(p.config_state.bgm_vol == volume and p.app_state == (p.AppState.CONFIG_MENU if opening else p.AppState.TITLE),
			"A held terminal press cannot act on a stale release")


func _check_page_wipe(p: KogadoHyMainPlayer, synthetic: bool) -> void:
	var cache := p.surface_renderer._surface_cache
	var rule := HyOriginalLayout.get_fade_mask_path(11)
	if synthetic:
		cache["SR/TitleBack"] = UrgalSurface.new(640, 480, Color.BLUE)
		var mask := UrgalSurface.new(640, 480, Color.BLACK)
		mask.image.set_pixel(320, 240, Color.WHITE)
		mask.image.set_pixel(100, 100, Color8(167, 167, 167))
		cache[rule] = mask
		p._render_current_state()
	else:
		p.surface_renderer.render_title_screen("config")
	var image := p.framebuffer.surface.image
	var title := image.duplicate() as Image
	var option := p.surface_renderer.title_rect("config").get_center()
	if synthetic:
		p.open_config_menu()
	else:
		_mouse(p, Vector2(option), MOUSE_BUTTON_LEFT)
		_mouse(p, Vector2(option), MOUSE_BUTTON_LEFT, false)
		_expect(p.app_state == p.AppState.CONFIG_MENU, "Real Title Option press and release")
	_expect(image.get_data() == title.get_data(), "Option does not publish its target before the wipe")
	var left := _point(p, "bgm_vol_l")
	var volume := p.config_state.bgm_vol
	_mouse(p, left, MOUSE_BUTTON_LEFT)
	p._handle_key(KEY_ESCAPE)
	_expect(p.app_state == p.AppState.CONFIG_MENU, "Escape is inert during the wipe")
	# The first frame started before the action. Only 10ms happened since it.
	_wipe.advance(p, 0.140, 10000)
	_expect(image.get_data() == title.get_data() and is_equal_approx(_wipe._elapsed, 0.010),
		"Pre-render time cannot expose the destination")
	_wipe.advance(p, 0.140, 0)
	_expect(is_equal_approx(_wipe._elapsed, 0.010), "A duplicate timestamp earns no second delta")
	_wipe.advance(p, 10.0 / 30.0 - 0.010)
	var opening := image.duplicate() as Image
	_wipe.advance(p, 22.0 / 30.0)
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_expect(p.config_state.bgm_vol == volume, "A press during the wipe cannot arm a later release")
	var config := image.duplicate() as Image
	# The final composite does not dispatch the completion event itself.
	_mouse(p, left, MOUSE_BUTTON_LEFT)
	_wipe.advance(p, 1.0 / 30.0)
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_expect(p.config_state.bgm_vol == volume and image.get_data() == config.get_data(),
		"Tick 32 cannot arm a Config action released on the completion tick")
	_expect(opening.get_pixel(320, 240) == config.get_pixel(320, 240)
		and opening.get_pixel(0, 0) == title.get_pixel(0, 0)
		and opening.get_data() != config.get_data(), "Opening reveals the center before the corners")
	if synthetic:
		var mix := opening.get_pixel(100, 100)
		# At tick 10 the 167 rule gives level 7, alpha 119, weight 60/128.
		var dst := config.get_pixel(100, 100)
		_expect(mix.r8 == (dst.r8 * 60 >> 7) and mix.b8 == ((255 * 68 + dst.b8 * 60) >> 7),
			"The middle rule value feathers both pages with native integer rounding")
	else:
		var src := PackedByteArray([0, 100, 255, 255])
		var dst := PackedByteArray([255, 100, 0, 255])
		if p.engine.codec.has_method("rule_blend_rgba"):
			var blend: PackedByteArray = p.engine.codec.call("rule_blend_rgba", src, dst, PackedByteArray([167]), 80)
			_expect(blend == PackedByteArray([119, 100, 135, 255]), "Native rule kernel matches known feather pixel")
			var invalid: PackedByteArray = p.engine.codec.call("rule_blend_rgba", src, dst, PackedByteArray(), 80)
			_expect(invalid.is_empty(), "Native rule kernel rejects mismatched planes")
	p._handle_key(KEY_ESCAPE)
	_expect(p.app_state == p.AppState.TITLE and image.get_data() == config.get_data(), "Closing retains Config")
	_wipe.advance(p, 0.058, 23000)
	_expect(is_equal_approx(_wipe._elapsed, 0.023) and image.get_data() == config.get_data(),
		"Close uses a fresh preparation timestamp, not the previous wipe or frame")
	_wipe.advance(p, 10.0 / 30.0 - 0.023)
	_expect(image.get_pixel(320, 240) == title.get_pixel(320, 240)
		and image.get_pixel(0, 0) == config.get_pixel(0, 0), "Closing reveals Title from the center")
	_wipe.advance(p, 22.0 / 30.0)
	_mouse(p, Vector2(option), MOUSE_BUTTON_LEFT)
	_wipe.advance(p, 1.0 / 30.0)
	_mouse(p, Vector2(option), MOUSE_BUTTON_LEFT, false)
	_expect(p.app_state == p.AppState.TITLE and image.get_data() == title.get_data(),
		"Closing restores the full title and swallows stale input")
	_check_released_option_return(p, synthetic)
	_check_catch_up(p, left, Vector2(option))
	if synthetic:
		p.open_config_menu()
		var surface := p.framebuffer.surface
		var destination := p._page_wipe._target
		p.framebuffer.surface = null
		_wipe.advance(p, 35.0 / 30.0)
		_wipe.advance(p, 0.0)
		_expect(p._page_wipe.active(), "An unavailable framebuffer cannot signal completion")
		p.framebuffer.surface = surface
		_wipe.advance(p, 0.0)
		_expect(p._page_wipe.active() and surface.image.get_data() == destination,
			"Restoring the surface retries the terminal composite before unlocking")
		_wipe.advance(p, 0.0)
		_expect(not p._page_wipe.active(), "The restored terminal composite completes on the next dispatch")
		p._handle_key(KEY_ESCAPE)
		_settle_page(p)
		cache.erase(rule)
		p.open_config_menu()
	else:
		_mouse(p, Vector2(option), MOUSE_BUTTON_LEFT)
		_mouse(p, Vector2(option), MOUSE_BUTTON_LEFT, false)
		_expect(p.app_state == p.AppState.CONFIG_MENU, "A fresh Title press after completion opens Config")
	_settle_page(p)



func _check_released_option_return(p: KogadoHyMainPlayer, synthetic: bool) -> void:
	# Independent hover and down references from ordinary pointer events.
	# The synthetic atlas gives Return distinct focus and down tiles.
	var cache := p.surface_renderer._surface_cache
	if synthetic:
		var atlas := UrgalSurface.new(552, 224, Color.TRANSPARENT)
		atlas.image.fill_rect(Rect2i(414, 140, 69, 28), Color.MAGENTA)
		atlas.image.fill_rect(Rect2i(414, 168, 69, 28), Color.LIME)
		cache["SR/CfgParts"] = atlas
	p.open_config_menu()
	_settle_page(p)
	var bounds := p.system_ui_renderer.config_layout.rect("cfg_exit")
	var pos := Vector2(bounds.get_center())
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	root.push_input(motion, true)
	var surface := p.framebuffer.surface.image
	var hover := surface.duplicate() as Image
	var button := InputEventMouseButton.new()
	button.position = pos
	button.button_index = MOUSE_BUTTON_LEFT
	button.button_mask = MOUSE_BUTTON_MASK_LEFT
	button.pressed = true
	root.push_input(button, true)
	var down := surface.get_data()
	_expect(p.app_state == p.AppState.CONFIG_MENU and down != hover.get_data(),
		"Return press displays a distinct down tile without closing")
	var release := InputEventMouseButton.new()
	release.position = pos
	release.button_index = MOUSE_BUTTON_LEFT
	root.push_input(release, true)
	_expect(p.app_state == p.AppState.TITLE and _wipe.active(),
		"Matching left release starts one return wipe")
	_expect(_wipe._source == hover.get_data() and _wipe._source != down,
		"Return wipe freezes the released hover page, not the down tile")
	_expect(surface.get_data() == hover.get_data(),
		"Released hover is visible before the first wipe step")
	_wipe.advance(p, 0.03)
	_expect(_wipe._last_step == 8 and surface.get_data() != hover.get_data()
		and surface.get_region(bounds).get_data() == hover.get_region(bounds).get_data(),
		"First composite retains the released tile outside the star")
	_settle_page(p)
	if synthetic:
		_check_close_preparation(p as ReleaseProbePlayer)
		cache.erase("SR/CfgParts")


func _check_close_preparation(p: ReleaseProbePlayer) -> void:
	# Three takes on the same input and actual Config render path. Advance
	# only the fixture clock, not the product timer or the host wall clock.
	for costs: Vector2i in [Vector2i.ZERO, Vector2i(40000, 0), Vector2i(0, 22000)]:
		p.open_config_menu()
		_settle_page(p)
		var point := _point(p, "cfg_exit")
		_move(p, point)
		var hover := p.framebuffer.surface.image.get_data()
		var rows: Array = []
		var watch := func(phase: String) -> void:
			rows.append([phase, _wipe.usec])
			if phase == "SR.ini":
				_wipe.usec += costs.x
			elif phase == "target_begin":
				_wipe.usec += costs.y
		var original_store := p.saves
		var store := ReleaseProbeSave.new()
		store.observe = watch
		p.saves = store
		p.observe = watch
		_wipe.observe = watch
		var submit := func(_seq: int, _stamp: int, image: Image) -> void:
			watch.call("released_submit" if image.get_data() == hover else "wipe_submit")
		p.framebuffer.canvas_submitted.connect(submit)
		_mouse(p, point, MOUSE_BUTTON_LEFT, false)
		_expect(rows == [["receipt", _wipe.usec]] and not _wipe.active() and p.app_state == p.AppState.CONFIG_MENU,
			"Unowned release reaches the window but never persists or prepares a wipe")
		_mouse(p, point, MOUSE_BUTTON_LEFT)
		rows.clear()
		var received := _wipe.usec
		var saved := received + costs.x
		var prepared := saved + costs.y
		_mouse(p, point, MOUSE_BUTTON_LEFT, false)
		_expect(rows == [["receipt", received], ["released_submit", received], ["SR.ini", received],
			[HyConfigState.CONFIG_FILENAME, saved], ["apply_begin", saved], ["apply_end", saved],
			["target_begin", saved], ["target_end", prepared]],
			"Only released Config is submitted during persistence, apply and offscreen preparation")
		_expect(_wipe._prepared_usec == prepared and _wipe.active(), "Wipe clock starts after all synchronous preparation")
		rows.clear()
		_wipe.advance(p, 0.180, 29999)
		_expect(rows.is_empty() and _wipe._last_step == 0, "No preparation delay is charged to motion")
		_wipe.advance(p, 0.001, 1)
		_expect(rows == [["wipe_submit", prepared + 30000]] and _wipe._last_step == 8,
			"CPU first changed submission is independently 30 ms after preparation")
		p.framebuffer.canvas_submitted.disconnect(submit)
		p.saves = original_store
		p.observe = Callable()
		_wipe.observe = Callable()
		_settle_page(p)


func _case(game: String) -> void:
	var p: KogadoHyMainPlayer = ReleaseProbePlayer.new() if game.is_empty() else KogadoHyMainPlayer.new()
	p._page_wipe = _wipe
	var old := OS.get_environment("KOGADO_SR_DIR")
	var had_old := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, p)
	if had_old:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		_expect(false, "attach isolated Config player")
		p.free()
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	if not game.is_empty():
		if p.boot_game(game) != OK:
			_expect(false, "boot original game")
			p.free()
			return
		_check_authored_callbacks(p.engine.get_dfm_form("TConfigMenu"))
	_opacity(p, not game.is_empty())
	if p.engine.profile == null:
		p.engine.profile = SrTitleProfile.new()
	p.enter_title()
	_check_page_wipe(p, game.is_empty())
	var cfg := p.config_state
	_expect(p.system_ui_renderer.config_layout.uses_authored_form,
		"boot or an explicit test fixture binds Config; absent form cannot synthesize controls")
	if not game.is_empty():
		_native_geometry(p)
	else:
		_check_all_button_specs(p)
	_check_buttons(p)
	_slider_pixels(p, not game.is_empty())
	if game.is_empty():
		_check_same_value_rail(p as ReleaseProbePlayer)
	_check_percent_arrows(p)
	_check_text_default(p)
	var bgm := _point(p, "bgm_vol")
	var left := _point(p, "bgm_vol_l")
	var leave := _point(p, "cfg_exit")
	var far_right := p.framebuffer.size - Vector2.ONE
	var far_left := Vector2(0, far_right.y)
	for slider in SLIDERS:
		var id := String(slider[0])
		var center := _point(p, id)
		var raw_left := int(slider[3] if id == "text_speed" else slider[2])
		var raw_right := int(slider[2] if id == "text_speed" else slider[3])
		var before := cfg.to_dict()
		_mouse(p, center, MOUSE_BUTTON_LEFT)
		_expect(p._config_slider_capture == id and p.cfg_hovered_id == id, "originating track owns %s" % id)
		# Cross both adjacent rows and the right side on the captured track.
		_move(p, far_right, true)
		_expect(cfg.get_slider_value(id) == raw_right, "original owner reaches right endpoint %s" % id)
		_move(p, Vector2(-1, -1), true)
		_expect(cfg.get_slider_value(id) == raw_right, "outside viewport doesn't jump %s" % id)
		var sibling := _point(p, "key_vol") if id != "key_vol" else bgm
		_mouse(p, sibling, MOUSE_BUTTON_MIDDLE)
		_mouse(p, sibling, MOUSE_BUTTON_LEFT) # duplicate press
		_move(p, far_left, true)
		_expect(cfg.get_slider_value(id) == raw_left and p._config_slider_capture == id,
			"crossing other controls does not retarget %s" % id)
		_mouse(p, leave, MOUSE_BUTTON_LEFT, false)
		var after := cfg.to_dict()
		var key := "auto_delay_ms" if id == "auto_delay" else id
		after.erase(key)
		before.erase(key)
		_expect(p._config_slider_capture.is_empty() and p.app_state == p.AppState.CONFIG_MENU
			and before == after, "release over Exit leaves neighboring settings unchanged for %s" % id)
		_move(p, far_right, true)
		_expect(cfg.get_slider_value(id) == raw_left, "unpaired held movement doesn't arm %s" % id)

	cfg.bgm_vol = 67
	_mouse(p, bgm, MOUSE_BUTTON_MIDDLE)
	_move(p, far_right, true)
	_expect(cfg.bgm_vol == 67 and p._config_slider_capture.is_empty(), "middle mouse never starts slider capture")
	_mouse(p, left, MOUSE_BUTTON_LEFT)
	_expect(p._config_slider_capture.is_empty(), "volume arrow remains a discrete action")
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_mouse(p, bgm, MOUSE_BUTTON_LEFT)
	_mouse(p, leave, MOUSE_BUTTON_LEFT, false, true)
	_expect(p._config_slider_capture.is_empty() and cfg.bgm_vol == 50 and p.app_state == p.AppState.CONFIG_MENU,
		"canceled release neither updates nor closes")
	_mouse(p, bgm, MOUSE_BUTTON_LEFT)
	_move(p, far_right)
	_expect(p._config_slider_capture.is_empty() and cfg.bgm_vol == 50, "lost button mask clears capture")
	_mouse(p, bgm, MOUSE_BUTTON_LEFT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_move(p, far_right, true)
	_mouse(p, leave, MOUSE_BUTTON_LEFT, false)
	_expect(p._config_slider_capture.is_empty() and cfg.bgm_vol == 50 and p.app_state == p.AppState.CONFIG_MENU,
		"focus loss clears capture and stale release cannot dispatch")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_mouse(p, _point(p, "auto_delay"), MOUSE_BUTTON_LEFT)
	_move(p, far_right, true)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	p._input(esc)
	_expect(p._config_slider_capture.is_empty() and p.app_state == p.AppState.TITLE,
		"dialog closure clears capture")
	var restored := HyConfigState.new()
	_expect(restored.load_from_sandbox(p.saves) and restored.auto_delay == 5000,
		"captured AutoSkipWait survives closure in milliseconds")
	if not game.is_empty():
		print("Original TConfigMenu has all nine drag callbacks; exercised with original panel assets")
	else:
		_relocated(p, bgm, left)
	p.free()


func _knob_pixels(p: KogadoHyMainPlayer, track: Rect2i, raw: int, lo: int, hi: int, authored: bool, label: String) -> void:
	var value := hi - raw if label.begins_with("text_speed ") else raw
	var pos := track.position
	pos.x += int(value * (track.size.x - 9) / hi) if authored else roundi(float(value - lo) * (track.size.x - 1) / (hi - lo)) - 4
	var texture := p.surface_renderer.load_surface("SR/CfgParts")
	if texture == null:
		_expect(false, "CfgParts fixture is absent")
		return
	var opaque := 0
	var wrong := 0
	for y in mini(15, track.size.y):
		for x in 9:
			var expected := texture.image.get_pixel(491 + x, 112 + y)
			if expected.a != 1.0:
				continue
			opaque += 1
			if p.framebuffer.surface.image.get_pixelv(pos + Vector2i(x, y)) != expected:
				wrong += 1
	_expect(opaque > 0 and wrong == 0, "%s (%d differing of %d opaque knob pixels)" % [label, wrong, opaque])


func _slider_pixels(p: KogadoHyMainPlayer, original: bool) -> void:
	if not original:
		p.vfs.mount_provider("SR", Parts.new())
	var cfg := p.config_state
	var layout := p.system_ui_renderer.config_layout
	for slider in SLIDERS:
		var id: String = slider[0]
		var lo: int = slider[2]
		var hi: int = slider[3]
		var before := cfg.get_slider_value(id)
		var track := layout.rect(id)
		var center := Vector2(track.get_center())
		var shifted := center + Vector2(16, 0)
		cfg.set_slider_value(id, hi / 2)
		p._render_current_state()
		var neutral := p.framebuffer.surface.image.get_region(track).get_data()
		_knob_pixels(p, track, cfg.get_slider_value(id), lo, hi, true, id + " idle")
		_move(p, center)
		_expect(p.framebuffer.surface.image.get_region(track).get_data() == neutral, id + " idle pointer enter never swaps knob pixels")
		_mouse(p, center, MOUSE_BUTTON_LEFT)
		_knob_pixels(p, track, cfg.get_slider_value(id), lo, hi, true, id + " mouse down")
		var old_value := cfg.get_slider_value(id)
		_move(p, shifted + Vector2(0, 16), true)
		_expect(cfg.get_slider_value(id) < old_value if id == "text_speed" else cfg.get_slider_value(id) > old_value,
			id + " off-track drag continues updating")
		_knob_pixels(p, track, cfg.get_slider_value(id), lo, hi, true, id + " dragged off track")
		_mouse(p, shifted, MOUSE_BUTTON_LEFT, false)
		_move(p, shifted)
		_knob_pixels(p, track, cfg.get_slider_value(id), lo, hi, true, id + " released, still under pointer")
		_move(p, Vector2(-1, -1))
		_knob_pixels(p, track, cfg.get_slider_value(id), lo, hi, true, id + " pointer moved out")
		cfg.set_slider_value(id, before)
	p._render_current_state()


func _check_same_value_rail(p: ReleaseProbePlayer) -> void:
	# Start from real Title Option input, not a direct settings action.
	_mouse(p, _point(p, "cfg_exit"), MOUSE_BUTTON_RIGHT)
	_settle_page(p)
	p.surface_renderer._surface_cache["SR/TitleOption"] = UrgalSurface.new(46, 66, Color.WHITE)
	p.surface_renderer.set_title_form(Forms.title())
	var option := Vector2(p.surface_renderer.title_rect("config").get_center())
	_mouse(p, option, MOUSE_BUTTON_LEFT)
	_mouse(p, option, MOUSE_BUTTON_LEFT, false)
	_settle_page(p)
	_expect(p.app_state == p.AppState.CONFIG_MENU, "Real Title Option loads the Config rail")
	var fb := p.framebuffer
	var cfg := p.config_state
	var old := cfg.bgm_vol
	var track := p.system_ui_renderer.config_layout.rect("bgm_vol")
	var end := Vector2(track.end.x - 1, track.get_center().y)
	var center := Vector2(track.get_center())
	var leave := _point(p, "cfg_exit")
	cfg.set_slider_value("bgm_vol", 100)
	p.apply_config()
	_move(p, end)
	p._render_current_state()
	var neutral := fb.surface.image.get_data()
	var frames: Array[PackedByteArray] = []
	var updates := [0]
	var mixes := [0]
	var submitted := func(_seq: int, _stamp: int, image: Image) -> void: frames.append(image.get_data())
	var tex_changed := func() -> void: updates[0] += 1
	p.observe = func(phase: String) -> void:
		if phase == "apply_begin":
			mixes[0] += 1
	fb.canvas_submitted.connect(submitted)
	fb.texture.changed.connect(tex_changed)
	for i in 10:
		_mouse(p, end, MOUSE_BUTTON_LEFT)
		_expect(p._config_slider_capture == "bgm_vol", "Same-valued rail still acquires capture")
		_move(p, fb.size - Vector2.ONE, true)
		_mouse(p, leave, MOUSE_BUTTON_LEFT, false)
		_mouse(p, leave, MOUSE_BUTTON_LEFT, false)
		_expect(p._config_slider_capture.is_empty() and p.app_state == p.AppState.CONFIG_MENU,
			"Off-rail release clears capture without action or stale completion")
	print("Config same-volume rail: submissions=%d texture_updates=%d mix_calls=%d same_rgba=%s" % [
		frames.size(), updates[0], mixes[0], frames.all(func(data: PackedByteArray) -> bool: return data == neutral)])
	_expect(frames.is_empty() and updates[0] == 0 and mixes[0] == 0 and fb.surface.image.get_data() == neutral,
		"Same-valued rail down, clamped move and outside release do no paint or mix work")

	_move(p, leave)
	_expect(fb.surface.image.get_data() != neutral, "Return hover really changes the source pixels")
	frames.clear()
	updates[0] = 0
	mixes[0] = 0
	_mouse(p, end, MOUSE_BUTTON_LEFT)
	_expect(frames == [neutral] and updates[0] == 1 and mixes[0] == 0,
		"Same-valued press must erase a prior button hover, without touching the mix")
	frames.clear()
	updates[0] = 0
	mixes[0] = 0
	_move(p, center, true)
	_expect(cfg.bgm_vol == 50 and frames.size() == 1 and frames.back() != neutral
		and updates[0] == 1 and mixes[0] == 1,
		"Changed drag submits its own different frame and applies the mix once")
	_mouse(p, leave, MOUSE_BUTTON_LEFT, false)
	_expect(p._config_slider_capture.is_empty() and p.app_state == p.AppState.CONFIG_MENU
		and frames.size() == 1 and updates[0] == 1 and mixes[0] == 1
		and fb.surface.image.get_data() == frames.back(),
		"Release after movement retains the latest value frame and does not activate Return")
	p.observe = Callable()
	fb.canvas_submitted.disconnect(submitted)
	fb.texture.changed.disconnect(tex_changed)
	cfg.set_slider_value("bgm_vol", old)
	p.apply_config()
	p._render_current_state()


func _native_geometry(p: KogadoHyMainPlayer) -> void:
	# Separate layout oracle from SR.exe 446264..4462CC. Do not use the
	# 8x8 designer stubs (or the fallback approximation) for this assertion.
	var layout := p.system_ui_renderer.config_layout
	_expect(layout.rect("bgm_vol_l").position == Vector2i(135, 80)
		and layout.rect("bgm_vol_r").position == Vector2i(265, 80)
		and layout.rect("bgm_vol") == Rect2i(147, 79, 117, 15)
		and layout.tree.rect("BGMVNum").position == Vector2i(278, 81),
		"native initializer places independent arrow, track and counter nodes")
	# 44740C: subtract half the knob, then truncate, never round.
	for sample in [[0, 0], [4, 0], [5, 0], [6, 1], [58, 50], [111, 99], [112, 100], [116, 100]]:
		var point := Vector2(147 + sample[0], 79 + 7)
		_mouse(p, point, MOUSE_BUTTON_LEFT)
		_expect(p._config_slider_capture == "bgm_vol" and p.config_state.bgm_vol == sample[1],
			"original track offset %d gives %d" % sample)
		_mouse(p, point, MOUSE_BUTTON_LEFT, false)


func _relocated(p: KogadoHyMainPlayer, old_track: Vector2, old_left: Vector2) -> void:
	# Deliberately rename both nodes, nest them and use 100px travel instead
	# of SR's 108. Only the callbacks still describe their behavior.
	var form := {"class": "TConfigMenu", "children": [
		{"name": "ConfigPanel", "class": "THyRGBPanel", "props": {"SizeX": 640, "SizeY": 480}},
		{"name": "Rack", "class": "THyRGBPanel", "props": {"Parent": "ConfigPanel",
			"OffsetX": 314, "OffsetY": 181, "SizeX": 200, "SizeY": 80}, "children": [
			{"name": "Trim", "class": "THyRGBBtn", "props": {"SizeX": 11, "SizeY": 12,
				"OffsetX": 3, "OffsetY": 11, "OnClick": "BGMVBtnLClick", "PatSelected": 1, "PatDown": 1}},
			{"name": "Fader", "class": "THyRGBPanel", "props": {"SizeX": 109, "SizeY": 15,
				"OffsetX": 27, "OffsetY": 10, "OnMouseDown": "BGMVSliderMouseDown",
				"OnMouseMove": "BGMVSliderMouseMove"}},
		]},
	]}
	p.vfs.mount_provider("SR", Parts.new())
	var ui := p.system_ui_renderer
	ui.set_config_form(form)
	var layout := ui.config_layout
	var cfg := p.config_state
	cfg.bgm_vol = 67
	p.open_config_menu()
	_settle_page(p)
	var arrow := Rect2i(317, 192, 11, 12)
	var rail := Rect2i(341, 191, 109, 15)
	var left := Vector2(arrow.get_center())
	var center := Vector2(rail.get_center())
	_expect(layout.uses_authored_form and layout.rect("bgm_vol_l") == arrow and layout.rect("bgm_vol") == rail,
		"nested control geometry is explicit, not synthesized from the callback")
	for old in [old_track, old_left]:
		_mouse(p, old, MOUSE_BUTTON_LEFT)
		_mouse(p, old, MOUSE_BUTTON_LEFT, false)
		_expect(cfg.bgm_vol == 67 and p._config_slider_capture.is_empty(), "old fallback point is inert")
	_expect(p.framebuffer.surface.image.get_pixelv(arrow.get_center()) == Color.RED, "arrow uses relocated pixels")
	_mouse(p, left, MOUSE_BUTTON_LEFT)
	_expect(layout.tree.capture == "Trim" and cfg.bgm_vol == 67
		and p.framebuffer.surface.image.get_pixelv(arrow.get_center()) == Color.YELLOW,
		"physical down captures and paints the renamed button")
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.bgm_vol == 66 and layout.tree.capture.is_empty(), "renamed callback acts once on release")
	_mouse(p, center, MOUSE_BUTTON_LEFT)
	_expect(layout.tree.capture == "Fader" and cfg.bgm_vol == 50, "renamed track owns capture")
	var quarter := rail.position + Vector2i(4 + 25, 7)
	_move(p, Vector2(quarter) + Vector2(0, 100), true)
	_expect(cfg.bgm_vol == 25 and p.framebuffer.surface.image.get_pixelv(quarter) == Color.CYAN
		and p.framebuffer.surface.image.get_pixelv(rail.get_center()) != Color.CYAN,
		"off-row drag uses new travel width and moves the painted knob")
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.bgm_vol == 25 and layout.tree.capture.is_empty(), "release over button never retargets")
	for point in [left, center]:
		_mouse(p, point, MOUSE_BUTTON_LEFT)
		var before := cfg.bgm_vol
		ui.set_config_form(form)
		_move(p, Vector2(quarter), true)
		_mouse(p, point, MOUSE_BUTTON_LEFT, false)
		_expect(cfg.bgm_vol == before and p._config_slider_capture.is_empty(),
			"rebuilding the same bindings discards stale physical capture")
	form.children[1].children[1].props.erase("OnMouseMove")
	form.children[1].children[0].props.OnClick = "Unrecognized"
	ui.set_config_form(form)
	cfg.bgm_vol = 67
	for point in [left, center]:
		_mouse(p, point, MOUSE_BUTTON_LEFT)
		_move(p, Vector2(quarter), true)
		_mouse(p, point, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.bgm_vol == 67 and layout.tree.capture.is_empty(), "missing or unrelated bindings stay inert")


func _check_all_button_specs(p: KogadoHyMainPlayer) -> void:
	var layout := p.system_ui_renderer.config_layout
	for row in EXPECTED_BUTTONS:
		var id: String = row[0]
		var bounds := Rect2i(row[2], Vector2i(69, 28))
		var tile := Rect2i(Vector2i(row[3]) * Vector2i(69, 112), bounds.size)
		var point := bounds.get_center()
		var node := layout.tree.hit_test(point)
		var expected := {"type": "button", "id": id, "group": row[4], "val": row[5]}
		_expect(layout.rect(id) == bounds and layout.tree.event_name(node, "OnClick") == row[1] + "Click",
			"Config physical component and authored callback: " + id)
		_expect(layout.tree.node(node).get("state", {}).get("tile") == tile
			and layout.hit_test(point) == expected, "Config atlas and action: " + id)
		_expect(layout.press(point) == expected and layout.tree.capture == node
			and layout.release(point) == expected and layout.tree.capture.is_empty(),
			"Config real matched component release: " + id)


func _check_buttons(p: KogadoHyMainPlayer) -> void:
	var cfg := p.config_state
	var bgm := _point(p, "bgm_vol")
	var leave := _point(p, "cfg_exit")
	var left := _point(p, "bgm_vol_l")
	var right := _point(p, "bgm_vol_r")
	var reset := _point(p, "sys_default")
	var hard := _point(p, "rank_hard")
	for mode in ["sibling", "outside", "cancel", "blur", "mask", "hide", "reopen"]:
		cfg.bgm_vol = 67
		_mouse(p, left, MOUSE_BUTTON_LEFT)
		_mouse(p, bgm, MOUSE_BUTTON_LEFT) # duplicate down cannot steal capture
		_expect(cfg.bgm_vol == 67 and p._config_slider_capture.is_empty(), "Arrow waits for release")
		var dest := left
		match mode:
			"sibling": dest = right # same setting, distinct arrows
			"outside": dest = Vector2(-1, -1)
			"blur":
				p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
				p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			"mask": _move(p, left)
			"hide":
				p.hide()
				p.show()
			"reopen":
				p.close_system_screen()
				p.open_config_menu()
				_settle_page(p)
		_mouse(p, dest, MOUSE_BUTTON_LEFT, false, mode == "cancel")
		_mouse(p, left, MOUSE_BUTTON_LEFT, false)
		_expect(cfg.bgm_vol == 67, "No arrow action after " + mode)
	cfg.bgm_vol = 67
	cfg.rank = 0
	for button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_MIDDLE]:
		for pos in [left, hard, reset, leave]:
			_mouse(p, pos, button)
			_mouse(p, pos, button, false)
		_expect(cfg.bgm_vol == 67 and cfg.rank == 0 and p.app_state == p.AppState.CONFIG_MENU, "Non-left buttons are inert")
		p.open_config_menu()
		_settle_page(p)
	cfg.bgm_vol = 67
	cfg.rank = 0
	_move(p, reset)
	_mouse(p, reset, MOUSE_BUTTON_LEFT)
	_move(p, hard, true)
	_expect(cfg.bgm_vol == 67 and p.cfg_hovered_id == "sys_default", "Reset waits for release")
	_mouse(p, hard, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.bgm_vol == 67 and cfg.rank == 0 and p.cfg_hovered_id == "rank_hard", "Reset release restores hover without acting on the pill")
	_mouse(p, reset, MOUSE_BUTTON_LEFT)
	_mouse(p, reset, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.bgm_vol == 70, "System reset commits on release")
	_mouse(p, hard, MOUSE_BUTTON_LEFT)
	_expect(cfg.rank == 0, "Pill waits for release")
	_mouse(p, hard, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.rank == 2, "Pill commits on release")
	_mouse(p, leave, MOUSE_BUTTON_LEFT)
	_expect(p.app_state == p.AppState.CONFIG_MENU, "Exit waits for release")
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_expect(p.app_state == p.AppState.CONFIG_MENU and cfg.bgm_vol == 70, "Exit drag-out does not retarget")
	_mouse(p, leave, MOUSE_BUTTON_LEFT)
	_mouse(p, leave, MOUSE_BUTTON_LEFT, false)
	var saved := HyConfigState.new()
	_expect(p.app_state == p.AppState.TITLE and saved.load_from_sandbox(p.saves) and saved.rank == 2, "Exit commits and persists")
	p.open_config_menu()
	_settle_page(p)
	_mouse(p, left, MOUSE_BUTTON_LEFT)
	_mouse(p, leave, MOUSE_BUTTON_RIGHT)
	_expect(p.app_state == p.AppState.TITLE and cfg.bgm_vol == 70, "Right-back discards pending left click")
	p.open_config_menu()
	_settle_page(p)
	_mouse(p, left, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.bgm_vol == 70, "Stale release after right-back is inert")


func _check_text_default(p: KogadoHyMainPlayer) -> void:
	var cfg := p.config_state
	var reset := _point(p, "adv_default")
	cfg.set_slider_value("text_speed", 37)
	_mouse(p, reset, MOUSE_BUTTON_LEFT)
	_expect(cfg.text_speed == 37, "Adventure standard button waits for release")
	_mouse(p, reset, MOUSE_BUTTON_LEFT, false)
	_expect(cfg.text_speed == 100, "Adventure standard button restores the native authored delay")


func _check_percent_arrows(p: KogadoHyMainPlayer) -> void:
	for slider in SLIDERS:
		var id := String(slider[0])
		if id == "auto_delay":
			continue
		var original := p.config_state.get_slider_value(id)
		for direction in [-1, 1]:
			var arrow := _point(p, id + ("_l" if direction < 0 else "_r"))
			for start in [0, 50, 100]:
				p.config_state.set_slider_value(id, start)
				_mouse(p, arrow, MOUSE_BUTTON_LEFT)
				_expect(p.config_state.get_slider_value(id) == start, "%s waits for arrow release" % id)
				_mouse(p, arrow, MOUSE_BUTTON_LEFT, false)
				_mouse(p, arrow, MOUSE_BUTTON_LEFT, false)
				_expect(p.config_state.get_slider_value(id) == clampi(start + (-direction if id == "text_speed" else direction), 0, 100)
					and p._config_slider_capture.is_empty(), "%s arrow %d at %d is one bounded step" % [id, direction, start])
		p.config_state.set_slider_value(id, original)


func _check_authored_callbacks(form: Dictionary) -> void:
	var props := {}
	var buttons := 0
	for child in form.get("children", []):
		props[child.name] = child.props
		if child.get("class") == "THyRGBBtn":
			buttons += 1
			_expect(child.props.get("OnClick") == child.name + "Click", "authored click: " + child.name)
	_expect(buttons == 45, "18 arrows and 27 pills/actions")
	for slider in SLIDERS:
		var name := String(slider[1]) + "Slider"
		var node: Dictionary = props.get(name, {})
		_expect(node.get("Parent") == "ConfigPanel" and node.get("OnMouseDown") == name + "MouseDown"
			and node.get("OnMouseMove") == name + "MouseMove", "authored %s mouse bindings" % name)


func _mouse(_p: KogadoHyMainPlayer, pos: Vector2, button: int, down: bool = true, canceled: bool = false) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.button_index = button
	e.pressed = down
	e.canceled = canceled
	root.push_input(e, true)


func _move(_p: KogadoHyMainPlayer, pos: Vector2, held: bool = false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(e, true)


func _check_word_mode_ini() -> void:
	var canonical := ["Normal", "HighQuality", "Nothing"]
	var inputs := {"Normal": 0, "HighQuality": 1, "Nothing": 2, "hIgHqUaLiTy": 1,
		"NOTHING": 2, "High": 1, "OFF": 2, "HighQualityExtra": 0}
	for token: String in inputs:
		var cfg := HyConfigState.new()
		var mode: int = inputs[token]
		cfg.word_mode = (mode + 1) % 3
		cfg.from_sr_ini("[SR]\r\nMusicWordMode=%s\r\n" % token)
		_expect(cfg.word_mode == mode, "MusicWordMode import: " + token)
		var exported := cfg.to_sr_ini()
		_expect(exported.contains("\r\nMusicWordMode=%s\r\n" % canonical[mode]),
			"canonical MusicWordMode export: " + token)
		var restored := HyConfigState.new()
		restored.from_sr_ini(exported)
		_expect(restored.word_mode == mode and restored.to_dict()["word_mode"] == mode,
			"MusicWordMode round trip and numeric JSON mode: " + token)


func _opacity(p: KogadoHyMainPlayer, original: bool) -> void:
	var cfg := p.config_state
	var before := cfg.to_dict()
	cfg.reset_adv_defaults()
	_expect(cfg.mes_alpha == 25, "native default transparency")
	for value in ["-1", "101", "invalid", "0", "33", "100"]:
		cfg.from_sr_ini("[SR]\nMesBoxTrans=" + value)
		_expect(cfg.mes_alpha == (25 if value in ["-1", "101", "invalid"] else int(value)),
			"native transparency import: " + value)
	var vm := p.engine.vm
	p.engine.vm = SR01ScriptVM.new()
	p.engine.vm.message_visible = true
	p.app_state = p.AppState.AVG
	var layout := p.system_ui_renderer.config_layout
	var preview: Array[Color] = []
	var message: Array[Color] = []
	# Native MesBoxTrans is transparency. SR.exe 447B25 / 431105 both
	# truncate to 128ths before mapping to the framebuffer's 8-bit alpha.
	for sample in [[0, 255], [25, 191], [100, 0], [33, 169]]:
		var value := int(sample[0])
		p.open_config_menu(p.AppState.AVG)
		var track := layout.rect("mes_alpha")
		var x := track.position.x
		while x < track.end.x and layout.value_at("mes_alpha", x) != value:
			x += 1
		_expect(x < track.end.x, "slider can represent %d" % value)
		for down in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = Vector2(x, track.get_center().y)
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = down
			root.push_input(event, true)
		_expect(cfg.mes_alpha == value and cfg.to_sr_ini().contains("MesBoxTrans=%d\r" % value),
			"Window slider and INI agree at %d" % value)
		_expect(layout.tree.node("MesBoxSample").state.alpha == sample[1], "preview alpha %d" % value)
		preview.append(p.framebuffer.surface.image.get_pixelv(layout.tree.rect("MesBoxSample").get_center()))
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		root.push_input(esc, true)
		_expect(p.app_state == p.AppState.AVG and p.build_avg_render_state().mes_alpha == sample[1],
			"normal dialogue alpha %d" % value)
		message.append(p.framebuffer.surface.image.get_pixelv(p.surface_renderer.subwin_rect("MesBack").get_center()))
	if original:
		for pixels in [preview, message]:
			_expect(pixels[0] != pixels[2], "opaque and transparent produce distinct pixels: %s" % [pixels])
			var expected: Color = pixels[2].lerp(pixels[0], 0.75)
			_expect(Vector3(expected.r, expected.g, expected.b).distance_to(Vector3(pixels[1].r, pixels[1].g, pixels[1].b)) < 0.015,
				"25 percent transparency in rendered frame: %s" % [pixels])
	p.engine.vm = vm
	cfg.from_dict(before)
