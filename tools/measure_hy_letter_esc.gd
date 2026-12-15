extends SceneTree

## Private port-only probe. Run with URGAL_SR_DIR set and KOGADO_SR_DIR unset:
## godot --headless --audio-driver Dummy --path . --script tools/measure_hy_letter_esc.gd
## The first menu in a fresh process and its first reopen are separate samples.
## Times measure synchronous dispatch/CPU work, NOT display latency. The clock
## is stepped explicitly, excluding the cost of inspecting the resulting image.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var writes := 0
var failed := false


func _initialize() -> void:
	call_deferred("_run")


func _require(ok: bool, what: String) -> bool:
	if not ok:
		failed = true
		push_error(what)
	return ok


func _escape(down: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = down
	root.push_input(key, true)


func _sample(p: KogadoHyMainPlayer, mode: String) -> void:
	var menu := p.system_ui_renderer.menu_win
	var vm := p.engine.vm
	var image := p.framebuffer.surface.image
	var edge := Rect2i(570, 80, 60, 310)
	var original := image.get_region(edge).get_data()
	writes = 0
	var start := Time.get_ticks_usec()
	_escape(true)
	var dispatch := Time.get_ticks_usec() - start
	var initial := writes
	_escape(false)
	var paused := image.get_region(edge).get_data()
	if not _require(p.avg_menu_open and menu.uses_authored_form and menu.slide_tick == 0, "missing initial menu state"):
		return
	if not _require(paused == original and image.get_pixel(600, 120).r > 0.0, "Esc altered the original letter backdrop"):
		return
	var rows := menu.get_paint_rows()
	if not _require(rows.size() == 9 and rows[0].rect.end.x <= 0, "expected offscreen menu at tick 0"):
		return
	var band := Rect2i(0, rows[0].rect.position.y, image.get_width(), rows[0].rect.size.y)
	var empty := image.get_region(band).get_data()
	var first := 0
	var first_work := 0
	var slide := 0
	var counts := []
	var steps := []
	for tick in range(1, 14):
		var previous := writes
		start = Time.get_ticks_usec()
		p._process(1.0 / 30.0)
		var elapsed := Time.get_ticks_usec() - start
		slide += elapsed
		steps.append(elapsed)
		counts.append(writes - previous)
		if first == 0 and image.get_region(band).get_data() != empty:
			first = tick
			first_work = dispatch + slide
		_require(image.get_region(edge).get_data() == paused, "backdrop changed while paused")
		_require(menu.is_ready() == (tick == 13) and vm.pc == 134 and vm.waiting_click, "unexpected menu or VM progression")
	print("LETTER_ESC ", JSON.stringify({"sample": mode, "pc": vm.pc, "dispatch_us": dispatch,
		"dispatch_writes": initial, "first_row_tick": first, "work_to_first_row_us": first_work,
		"slide_us": slide, "slide_writes": writes - initial, "step_writes": counts, "step_us": steps}))
	_require(first == 1, "missing first visible row after one 30 Hz tick")
	_require(initial == 1 and counts.count(1) == 13, "expected one texture submission per composed frame")
	_escape(true)
	_escape(false)
	p._process(0.5)
	_require(not p.avg_menu_open and image.get_region(edge).get_data() == original, "letter did not return on close")


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if not _require(not game.is_empty() and OS.get_environment("KOGADO_SR_DIR").is_empty(), "set URGAL_SR_DIR only"):
		quit(1)
		return
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not _require(Isolation.attach(root, p) and p.boot_game(game) == OK, "isolated boot"):
		p.free()
		quit(1)
		return
	p.set_process(false)
	await process_frame
	var bounds := p.framebuffer.get_global_rect()
	var ratio := minf(bounds.size.x / 640.0, bounds.size.y / 480.0)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = bounds.get_center() + (Vector2(p.surface_renderer.title_rect("start").get_center()) - Vector2(320, 240)) * ratio
		root.push_input(event, true)
	var vm := p.engine.vm
	if _require(p.app_state == p.AppState.AVG and Isolation.advance_a01_intro(p), "Start did not reach the authored intro"):
		for i in range(60):
			if vm.waiting_click and not vm.revealing_text:
				break
			p._process(0.25)
		if _require(vm.current_scene_alias == "a01" and vm.pc == 134 and vm.waiting_click and not vm.revealing_text \
				and vm.novel_mode and vm.active_bg == 1585 and p.framebuffer.surface.image.get_pixel(321, 96).r > 0.0,
				"missing real letter wait"):
			p.framebuffer.texture.changed.connect(func(): writes += 1)
			_sample(p, "first")
			if not p.avg_menu_open:
				_sample(p, "reopen")
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
	quit(1 if failed else 0)
