extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	OS.unset_environment("KOGADO_SR_DIR")
	_case("")
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_case(game)
	print("Hy opening fallback failures=", failures)
	quit(0 if failures == 0 else 1)


func _case(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		_check(false, "isolated player")
		p.free()
		return
	if game.is_empty():
		p.engine.profile = SrTitleProfile.new()
		p.surface_renderer._surface_cache["SR/Cap_Logo"] = UrgalSurface.new(32, 16, Color.WHITE)
		p.surface_renderer._surface_cache["SR/TitleBack"] = UrgalSurface.new(640, 480, Color8(16, 23, 45))
		p.surface_renderer.set_title_form(Forms.title())
		p.enter_title()
	elif p.boot_game(game) != OK:
		_check(false, "original boot")
		p.free()
		return
	var dst := p.framebuffer.surface.image
	var title := dst.get_data()
	var logo := p.surface_renderer.load_surface("SR/Cap_Logo")
	if logo == null or not logo.is_valid():
		_check(false, "missing logo")
		p.free()
		return
	var bounds := Rect2i(Vector2i.ZERO, logo.image.get_size())
	var expected := UrgalSurface.new(640, 480, Color.BLACK)
	var black := expected.image.get_data()
	expected.image.blend_rect(logo.image, bounds, (dst.get_size() - bounds.size) / 2)
	var full := expected.image.get_data()
	_check(full != black, "non-empty logo")
	p.has_opening_mpg = false
	dst.fill(Color.MAGENTA)
	var stale := dst.get_data()
	p.start_opening()
	var first := dst.get_data()
	_check(not p.opening_mpeg_active and p.opening_decoder == null, "forced no movie")
	_check(p.opening_source == p.OpeningSource.ASSET_UNAVAILABLE and p.opening_stop == p.OpeningStop.NONE,
		"fallback has a typed source, no terminal cause on entry")
	_check(first != stale and first != black, "fresh visible logo on entry")
	p._process(p.opening_duration / 8.0)
	var rising := dst.get_data()
	_check(rising != first and rising != black and rising != full, "fade advances without motion")
	p._process(p.opening_duration * 3.0 / 8.0)
	_check(dst.get_data() == full, "exact centered logo at hold")
	p._process(p.opening_duration * 3.0 / 8.0)
	_check(dst.get_data() == rising and rising != stale, "symmetric fade out")
	p._process(p.opening_duration / 8.0)
	_check(p.app_state == p.AppState.TITLE and dst.get_data() == title, "timeout restores title")
	_check(p.opening_stop == p.OpeningStop.LOGO_DEADLINE and not p.opening_dispatch_owner_matched,
		"logo timeout is not a scripted decoder end")
	p.finish_opening(p.OpeningStop.KEY_DISMISS)
	_check(p.opening_stop == p.OpeningStop.LOGO_DEADLINE, "finished receipt is not rewritten")
	p.start_opening()
	p.handle_logical_move(Vector2i(240, 200))
	_check(dst.get_data() == first, "motion cannot blank the restarted logo")
	_check(p.handle_logical_click(Vector2i(320, 240)) == "opening_skip", "click skip")
	_check(p.app_state == p.AppState.TITLE and dst.get_data() == title, "click restores title")
	_check(p.opening_stop == p.OpeningStop.MOUSE_DISMISS and not p.opening_dispatch_owner_matched,
		"mouse dismissal is not natural completion")
	p.start_opening()
	p._handle_key(KEY_ESCAPE)
	_check(p.app_state == p.AppState.TITLE and dst.get_data() == title, "escape restores title")
	_check(p.opening_stop == p.OpeningStop.KEY_DISMISS and not p.opening_dispatch_owner_matched,
		"keyboard dismissal is distinct from mouse and timeout")
	p.free()
