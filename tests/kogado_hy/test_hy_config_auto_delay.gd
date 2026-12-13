extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	var cfg := HyConfigState.new()
	_expect(cfg.auto_delay == 2000 and is_equal_approx(cfg.get_auto_advance_delay(), 2.0),
		"native ADV default is two seconds")
	for ms in [0, 37, 100, 1234, 2000, 4999, 5000]:
		cfg.from_sr_ini("[SR]\r\nAutoSkipWait=%d\r\n" % ms)
		_expect(cfg.auto_delay == ms and cfg.to_sr_ini().contains("AutoSkipWait=%d\r\n" % ms),
			"native INI millisecond round trip %d" % ms)
		var roundtrip := HyConfigState.new()
		var json: Dictionary = JSON.parse_string(JSON.stringify(cfg.to_dict()))
		roundtrip.from_dict(json)
		_expect(roundtrip.auto_delay == ms, "new JSON preserves ms including 0..100")
	cfg.from_sr_ini("AutoSkipWait=9000")
	_expect(cfg.auto_delay == 5000, "clamp above native track max")
	cfg.from_sr_ini("AutoSkipWait=-1")
	_expect(cfg.auto_delay == 0, "clamp below native track min")
	cfg.from_sr_ini("AutoSkipWait=invalid")
	_expect(cfg.auto_delay == 0, "leave existing value on malformed input")
	for ms in [0, 25, 100, 2000, 5000]:
		cfg.from_dict({"auto_delay": ms})
		_expect(cfg.auto_delay == ms, "untagged JSON preserves literal %d ms" % ms)
	cfg.from_dict({"auto_delay": 99, "auto_delay_ms": 37})
	_expect(cfg.auto_delay == 37, "explicit new ms key takes precedence")
	cfg.set_slider_value("auto_delay", 1234)
	_expect(is_equal_approx(cfg.get_auto_advance_delay(), 37.0 / 30.0), "native AUTO tick truncation")
	_panel()
	print("Hy AutoSkipWait failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _panel() -> void:
	var player := KogadoHyMainPlayer.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	var had_old := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, player)
	if had_old:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		_expect(false, "attach isolated player")
		player.free()
		return
	var resources := OS.get_environment("URGAL_SR_DIR")
	if not resources.is_empty():
		_expect(player.boot_game(resources) == OK, "boot mounted original assets")
		# Private copies may ship a user-edited INI; the default is tested
		# separately. Compare against the original file's literal ms value.
		var ini_path := resources.path_join("SR.ini")
		var expected_ms := 2000
		if FileAccess.file_exists(ini_path):
			var ini := FileAccess.get_file_as_string(ini_path)
			var pattern := RegEx.create_from_string("(?m)^[ \t]*AutoSkipWait[ \t]*=[ \t]*([+-]?[0-9]+)[ \t]*\r?$")
			for found in pattern.search_all(ini):
				expected_ms = clampi(found.get_string(1).to_int(), 0, 5000)
		_expect(player.config_state.auto_delay == expected_ms, "private SR.ini opens at its literal native wait")
	var wipe := preload("res://tests/kogado_hy/manual_page_wipe.gd").new()
	player._page_wipe = wipe
	player.open_config_menu()
	if player._page_wipe.active():
		wipe.advance(player, 32.0 / 30.0) # terminal composite
		wipe.advance(player, 0.0) # separate completion dispatch
	var cfg := player.config_state
	var layout := player.system_ui_renderer.config_layout
	var left := layout.rect("auto_delay_l").get_center()
	var right := layout.rect("auto_delay_r").get_center()
	cfg.set_slider_value("auto_delay", 1730)
	player.handle_logical_click(left)
	_expect(cfg.auto_delay == 1700, "native left snaps to previous 100ms")
	player.handle_logical_click(left)
	_expect(cfg.auto_delay == 1600, "native left boundary moves one full step")
	cfg.set_slider_value("auto_delay", 1730)
	player.handle_logical_click(right)
	_expect(cfg.auto_delay == 1800, "native right snaps to next 100ms")
	cfg.set_slider_value("auto_delay", 0)
	player.handle_logical_click(left)
	_expect(cfg.auto_delay == 0, "native arrow lower bound")
	cfg.set_slider_value("auto_delay", 5000)
	player.handle_logical_click(right)
	_expect(cfg.auto_delay == 5000, "native arrow upper bound")
	player.handle_logical_click(layout.rect("auto_delay").get_center())
	_expect(cfg.auto_delay == 2500, "Config midpoint uses 0..5000 ms scale")
	player.close_system_screen()
	var fresh := HyConfigState.new()
	_expect(fresh.load_from_sandbox(player.saves) and fresh.auto_delay == 2500
		and player.saves.read_bytes("SR.ini").get_string_from_ascii().contains("AutoSkipWait=2500\r\n"),
		"real Config close persists matching JSON and native INI")
	player.config_state = fresh
	var vm := SR01ScriptVM.new()
	vm.code = PackedByteArray([0x49, 0])
	vm.waiting_click = true
	player.engine.vm = vm
	player.app_state = player.AppState.AVG
	player.avg_auto_mode = true
	player._process(2.499)
	_expect(vm.pc == 0 and vm.waiting_click, "AUTO waits for configured 2.5 seconds")
	player._process(0.002)
	_expect(vm.pc == 2 and vm.waiting_click, "AUTO advances to the next authored wait once")
	vm.pc = 0
	player.config_state.set_slider_value("auto_delay", 1234)
	player._process(36.0 / 30.0)
	_expect(vm.pc == 0, "nonmultiple delay cannot advance on tick 36")
	player._process(1.0 / 30.0 + 0.000001)
	_expect(vm.pc == 2, "1234ms advances on native truncated tick 37")
	vm.pc = 0
	player.config_state.set_slider_value("auto_delay", 0)
	player._process(0.0)
	_expect(vm.pc == 0, "literal zero still waits a native tick")
	player._process(1.0 / 30.0)
	_expect(vm.pc == 2, "literal zero uses one tick, not the old 540ms floor")
	vm.code = PackedByteArray([0x49, 0, 0x49, 0])
	vm.pc = 0
	player.config_state.set_slider_value("auto_delay", 1000)
	player._process(0.75)
	player.advance_or_confirm()
	_expect(vm.pc == 2 and is_zero_approx(player.avg_auto_accum), "manual advance resets elapsed AUTO time at next wait")
	player._process(0.3)
	_expect(vm.pc == 2, "new wait does not inherit 750ms from prior line")
	player._process(0.701)
	_expect(vm.pc == 4, "new wait advances after its own full second")
	player.free()
