extends SceneTree
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
## Optional authored-resource software test. Dummy audio and offscreen
## production frames do not establish the Wine window outcome.
const TARGET := Vector2i(370, 270)
const PREFIX := [134, 174, 210, 230, 272, 302, 322, 342]
const NEXT := [372, 402, 424, 444]
const NOVEL_MARKER := {134: Vector2i(520, 240), 210: Vector2i(420, 48),
	230: Vector2i(520, 72), 272: Vector2i(120, 168), 302: Vector2i(260, 216),
	322: Vector2i(380, 48), 342: Vector2i(560, 72), 372: Vector2i(240, 120),
	402: Vector2i(160, 168), 424: Vector2i(480, 216), 444: Vector2i(300, 240)}
var p: KogadoHyMainPlayer
func _initialize() -> void:
	call_deferred("_run")
func click(position: Vector2i, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = Vector2(position)
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	root.push_input(e, true)
func _finish(code: int) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
	quit(code)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var extend := args == PackedStringArray(["--extend"])
	if not extend and not args.is_empty():
		quit(2)
		return
	var plan := PREFIX + NEXT if extend else PREFIX
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root,p) or p.boot_game(OS.get_environment("URGAL_SR_DIR")) != OK:
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2.ZERO
	p.framebuffer.size = Vector2(640,480)
	await process_frame
	var start := Vector2i(p.surface_renderer.title_rect("start").get_center())
	click(start, true)
	click(start, false)
	var stable := 0
	var last_click := -1
	var offset := 0
	for tick in range(6000):
		p._process(1.0/60.0)
		var vm := p.engine.vm
		if vm == null or p.app_state != p.AppState.AVG or vm.script_id != 1 \
				or not vm.waiting_click or vm.revealing_text or vm.pause_phase != vm.Pause.NONE \
				or p.avg_visible_chars != vm.message_buffer.length():
			stable = 0
			continue
		if vm.pc == last_click:
			continue
		if vm.pc != plan[offset]:
			break
		var tree := p.surface_renderer._avg_panels().tree
		var advance: Variant = p.surface_renderer.hit_test_avg(TARGET, p.build_avg_render_state()).get("type")
		if advance != "advance":
			break
		if vm.pc == 174:
			if vm.novel_mode or tree.visible("NovelWait") or not tree.visible("MesWin") or not tree.visible("MesWait"):
				break
		elif not vm.novel_mode or not tree.visible("NovelWait") \
				or tree.rect("NovelWait") != Rect2i(NOVEL_MARKER[vm.pc], Vector2i(20, 20)):
			break
		stable += 1
		if stable < 6:
			continue
		last_click = vm.pc
		offset += 1
		if offset == plan.size():
			print("[PASS] Authored A01: ", offset, " stable waits, ", offset-1,
					" delivered clicks; terminal PC", vm.pc, " not clicked")
			await _finish(0)
			return
		stable = 0
		click(TARGET, true)
		for _frame in range(4):
			p._process(1.0 / 60.0)
		click(TARGET, false)
	await _finish(1)
