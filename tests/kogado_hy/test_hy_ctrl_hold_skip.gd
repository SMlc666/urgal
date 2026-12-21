extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(value: bool, label: String) -> void:
	if not value:
		failures += 1
		printerr("[FAIL] ", label)


func _ctrl(down: bool, side := KEY_LOCATION_LEFT, repeat := false) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_CTRL
	key.physical_keycode = KEY_CTRL
	key.location = side
	key.pressed = down
	key.echo = repeat
	root.push_input(key, true)


func _pause_resume(player: KogadoHyMainPlayer, vm: SR01ScriptVM) -> void:
	player.avg_auto_mode = false
	player.engine._hosted_player = player
	var overlay := player.engine.create_mobile_overlay(player)
	root.add_child(overlay)

	# Exercise the production overlay's tree pause. The key can go up while
	# the player cannot receive viewport input, without a focus-out first.
	var pc := vm.pc
	_ctrl(true)
	player._process(0.04)
	_expect(player._forms.ctrl_skip_held() and vm.pc == pc
		and is_equal_approx(player.avg_skip_accum, 0.04), "Ctrl has charged part of the wait before suspend")
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
	_expect(paused and not player.can_process(), "Mobile overlay pauses the actual player")
	_ctrl(false)
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
	_expect(not paused and player.can_process(), "Mobile overlay restores the actual player")
	player._process(0.5)
	_expect(vm.waiting_click and vm.pc == pc and not player._skip_unprotected()
		and is_zero_approx(player.avg_skip_accum), "A keyup lost during suspend cannot skip another wait after resume")

	# A fresh physical hold works again without a synthetic focus-in.
	_ctrl(false)
	pc = vm.pc
	_ctrl(true)
	player._process(0.061)
	_expect(vm.pc == pc + 2 and player._forms.ctrl_skip_held(), "A fresh post-resume Ctrl press still advances")
	_ctrl(false)

	player._actions.avg_command("skip")
	_ctrl(true)
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
	_expect(player.avg_skip_mode and not player._forms.ctrl_skip_held(),
		"Suspend cancels only the momentary hold, preserving the Skip button")
	pc = vm.pc
	player._process(0.061)
	_expect(vm.waiting_click and vm.pc == pc + 2, "Latched Skip still advances after resume")
	player._actions.avg_command("skip")

	overlay.retire()
	overlay.free()
	player.engine._hosted_player = null

	# A standalone application can receive the suspend notification even
	# without an overlay changing SceneTree.paused.
	pc = vm.pc
	_ctrl(true)
	player.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	player.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	player._process(0.5)
	_expect(vm.waiting_click and vm.pc == pc and not player._skip_unprotected(),
		"Standalone suspend also retires a Ctrl hold without a focus-out")


func _run() -> void:
	var player := KogadoHyMainPlayer.new()
	var env := OS.get_environment("KOGADO_SR_DIR")
	var had_env := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, player)
	if had_env:
		OS.set_environment("KOGADO_SR_DIR", env)
	if not attached:
		player.free()
		quit(1)
		return
	player.set_process(false)
	player.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	var vm := SR01ScriptVM.new()
	vm.code = PackedByteArray([0x49, 0, 0x49, 0, 0x49, 0, 0x49, 0, 0x49, 0, 0x49, 0])
	vm.waiting_click = true
	player.engine.vm = vm
	player.app_state = player.AppState.AVG

	_ctrl(true)
	_expect(player._skip_unprotected() and not player.avg_skip_mode,
		"Ctrl press is effective without selecting the Skip button")
	player._process(0.04)
	_ctrl(false)
	player._process(0.5)
	_expect(vm.pc == 0 and not player._skip_unprotected() and is_zero_approx(player.avg_skip_accum),
		"keyup cancels skip and a partially charged timer")
	_ctrl(true, KEY_LOCATION_LEFT, true)
	_expect(not player._skip_unprotected(), "an orphan echo cannot re-arm skip")
	_ctrl(true)
	_ctrl(true, KEY_LOCATION_RIGHT)
	_ctrl(false)
	player._process(0.061)
	_expect(vm.pc == 2 and player._skip_unprotected(), "the other physical Ctrl still advances one wait")
	_ctrl(false, KEY_LOCATION_RIGHT)
	player._process(0.5)
	_expect(vm.pc == 2 and not player._skip_unprotected(), "last release stops subsequent waits")

	player._actions.avg_command("skip")
	_ctrl(true)
	_ctrl(false)
	_expect(player.avg_skip_mode and player._skip_unprotected(), "Ctrl release preserves independent button latch")
	player._process(0.061)
	_expect(vm.pc == 4, "latched button still advances")
	player._actions.avg_command("skip")
	_expect(not player.avg_skip_mode, "button itself unlatches normally")

	_ctrl(true)
	player.avg_menu_open = true
	_ctrl(false)
	player.avg_menu_open = false
	player._process(0.5)
	_expect(vm.pc == 4 and not player._skip_unprotected(), "modal open and hidden release cannot leave Ctrl stuck")
	_ctrl(true)
	player.avg_menu_open = true
	player.avg_menu_open = false
	_expect(not player._skip_unprotected(), "opening a modal cancels stale held input even if keyup is missed")

	_ctrl(true)
	player.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_ctrl(true)
	player.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_ctrl(true, KEY_LOCATION_LEFT, true)
	_expect(not player._skip_unprotected(), "missed focus-out release needs a fresh focused non-echo down")
	_ctrl(true)
	player.app_state = player.AppState.TITLE
	player.app_state = player.AppState.AVG
	_expect(not player._skip_unprotected(), "screen lifecycle cannot inherit Ctrl")

	_ctrl(true)
	vm.waiting_choice = true
	player._process(0.5)
	_expect(not player._skip_unprotected() and vm.waiting_choice and vm.pc == 4, "Ctrl never confirms a choice")
	vm.waiting_choice = false
	vm.dispatch_override = true
	player._process(0.5)
	_expect(not player._skip_unprotected() and vm.waiting_click and vm.pc == 4, "Ctrl does not advance a protected wait")
	_ctrl(false)
	player._actions.avg_command("skip")
	player._process(0.5)
	_expect(not player._skip_unprotected() and vm.waiting_click and vm.pc == 4, "button skip also respects a protected wait")
	player._actions.avg_command("skip")
	vm.dispatch_override = false
	player._process(0.5)
	_expect(vm.pc == 4, "protected wait cannot leave a latent timed advance after both requests end")

	player.avg_auto_mode = true
	_ctrl(true)
	_ctrl(false)
	_expect(player.avg_auto_mode and not player.avg_skip_mode, "Ctrl never toggles the independent Auto button")
	_pause_resume(player, vm)
	player.free()
	print("Hy Ctrl hold failures=", failures)
	quit(0 if failures == 0 else 1)
