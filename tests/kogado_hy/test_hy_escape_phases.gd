extends SceneTree
## #53 A15 source-only trace: exact Window callback and witnessed CPU pixels
## at the real framebuffer submission. Logical catch-up is not screen drops.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Menu := preload("res://engines/kogado_hy/hy_menu_win.gd")
const LeftInk := Color8(255, 0, 255)
const RightInk := Color8(239, 223, 41)
const ViewSize := Vector2i(640, 480)
const StallMs := 150
const Step := 1.0 / 30.0
var failures := 0
var mode := ""


class Player extends KogadoHyMainPlayer:
	var keys: Array[Dictionary] = []
	var submissions: Array[Dictionary] = []
	var dispatch := "initialize"

	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.keycode == KEY_ESCAPE:
			keys.append({"us": Time.get_ticks_usec(), "pressed": event.pressed,
				"echo": event.echo, "menu_open_before": avg_menu_open})
		super._input(event)


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", detail)


func _stage(source: String, mounts: UrgalVFS) -> bool:
	var bg := source.path_join("bg")
	var menu := source.path_join("menu")
	if DirAccess.make_dir_recursive_absolute(bg) != OK or DirAccess.make_dir_recursive_absolute(menu) != OK:
		return false
	for i in range(2):
		var pixels := Image.create(ViewSize.x, ViewSize.y, false, Image.FORMAT_RGBA8)
		pixels.fill(Color8(112, 112, 112))
		# Motion overlaps the legacy first-row difference zone, without
		# changing its far-right background luminance control.
		pixels.fill_rect(Rect2i(0, 100, 370, 30), Color8(195, 195, 195) if i else Color8(76, 76, 76))
		if pixels.save_png(bg.path_join("srbg%03d" % (i + 1))) != OK:
			return false
	# The generated strip fits the actual MenuWin button descriptor.
	# An ordered pair of opaque colors is independent of the underlying AVG.
	var tile := Image.create(180, 120, false, Image.FORMAT_RGBA8)
	tile.fill(LeftInk)
	tile.fill_rect(Rect2i(172, 0, 8, 120), RightInk)
	for i in range(1, 10):
		if mode == "missing-first-row" and i == 1:
			continue
		if tile.save_png(menu.path_join("Menu%02d" % i)) != OK:
			return false
	mounts.mount_directory("EvBG", bg)
	mounts.mount_directory("SR", menu)
	return true


func _pixel_rows(image: Image) -> Array[int]:
	var rows: Array[int] = []
	for row in range(9):
		var y := 112 + 32 * row
		var right := -1
		for x in range(8, 640):
			if image.get_pixel(x, y).is_equal_approx(RightInk) and image.get_pixel(x - 8, y).is_equal_approx(LeftInk):
				right = x
				break
		rows.append(right)
	return rows


func _submit(p: Player) -> void:
	# Timestamp the actual ImageTexture.changed callback, before inspecting
	# bytes. The sampled bytes are CPU surface pixels, not screen readback.
	var at := Time.get_ticks_usec()
	var image := p.framebuffer.surface.image
	p.submissions.append({"us": at, "dispatch": p.dispatch,
		"logical_tick": p.system_ui_renderer.menu_win.slide_tick,
		"input_ready": p.system_ui_renderer.menu_win.is_ready(), "rows": _pixel_rows(image), "animated_backdrop": image.get_pixel(360, 127).r})


func _key(down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.pressed = down
	root.push_input(ev, true)


func _post_observed(p: Player, post_draw: Array[Dictionary]) -> void:
	# Never emit a substitute/dummy signal. A callback alone is not a screen
	# witness either; independently read the actual viewport color pattern.
	if DisplayServer.get_name() == "headless" or p.submissions.is_empty():
		return
	var pixels := root.get_texture().get_image()
	if pixels == null or pixels.is_empty() or pixels.get_size() != ViewSize:
		return
	post_draw.append({"us": Time.get_ticks_usec(), "rows": _pixel_rows(pixels),
		"submission_count": p.submissions.size()})


func _test(label: String) -> void:
	var stall := label == "during-slide-150ms"
	var late_delivery := label == "before-delivery-150ms"
	var p := Player.new()
	var source := DirAccess.create_temp("hy-escape-pixels")
	if source == null or not Isolation.attach(root, p) or not _stage(source.get_current_dir(), p.vfs):
		check(false, label + " synthetic scene fixture mount")
		p.free()
		return
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.set_process(false)
	p.engine.vm = SR01ScriptVM.new()
	p.engine.vm.waiting_click = true
	p.engine.vm.message_visible = false
	p.app_state = p.AppState.AVG
	p.engine.vm.active_bg = 1
	p._render_current_state()
	await process_frame
	var callback := _submit.bind(p)
	p.framebuffer.texture.changed.connect(callback)
	var post_draw: Array[Dictionary] = []
	var draw_cb := _post_observed.bind(p, post_draw)
	RenderingServer.frame_post_draw.connect(draw_cb)
	p.dispatch = "reference"
	p._render_current_state()
	var request := Time.get_ticks_usec()
	p.dispatch = "animated-before-delivery"
	p.engine.vm.active_bg = 2
	p._render_current_state()
	await process_frame
	if late_delivery:
		# Time spent before the injected event reaches Window._input must
		# never be counted as the menu renderer's work.
		OS.delay_msec(StallMs)
	p.dispatch = "escape-down"
	if mode != "drop-input":
		_key(true)
	p.dispatch = "escape-up"
	_key(false)
	var pin := -1.0
	var pinned_tick := -1
	var stalled_us := 0
	for i in range(13):
		p.dispatch = "advance"
		if stall and i == 3:
			var start := Time.get_ticks_usec()
			OS.delay_msec(StallMs) # Asset-free positive stall control, not product logic.
			stalled_us = Time.get_ticks_usec() - start
			p.dispatch = "advance-after-stall"
		if i == 0 and not p.submissions.is_empty():
			pin = p.submissions.back().animated_backdrop
		p._process(float(StallMs) / 1000.0 if stall and i == 3 else Step)
		if p.dispatch == "advance-after-stall":
			pinned_tick = p.system_ui_renderer.menu_win.slide_tick
		await process_frame
	RenderingServer.frame_post_draw.disconnect(draw_cb)
	p.framebuffer.texture.changed.disconnect(callback)
	var first: Dictionary = {}
	var settled: Dictionary = {}
	var previous: Dictionary = {}
	var row_changes := 0
	var longest_gap_us := 0
	var skipped_paint_ticks := 0
	for record in p.submissions:
		var row: int = record.rows[0]
		if row >= 0 and first.is_empty():
			first = record
		if first.is_empty():
			continue
		if not previous.is_empty() and record.rows != previous.rows:
			longest_gap_us = maxi(longest_gap_us, record.us - previous.us)
			skipped_paint_ticks += maxi(0, record.logical_tick - previous.logical_tick - 1)
			row_changes += 1
		previous = record
		if record.rows == [362, 372, 382, 392, 402, 412, 422, 432, 442] and settled.is_empty():
			settled = record
	var ordered: bool = p.keys.size() == 2 and p.keys[0].pressed and not p.keys[0].echo 			and not p.keys[0].menu_open_before and not p.keys[1].pressed and not p.keys[1].echo 			and p.keys[1].menu_open_before and request <= p.keys[0].us and p.keys[0].us <= p.keys[1].us
	check(ordered, label + " actual Escape down reaches _input and opens menu before key release")
	var delivery_us := int(p.keys[0].us) - request if ordered else -1
	if late_delivery:
		check(delivery_us >= StallMs * 1000, label + " controlled gap is localized before actual input")
	check(p.submissions.size() >= 3 and p.submissions[0].rows[0] < 0 and p.submissions[1].rows[0] < 0
			and not is_equal_approx(p.submissions[0].animated_backdrop, p.submissions[1].animated_backdrop),
		label + " overlapping animated reference witnessed without a false menu row")
	check(not first.is_empty() and not settled.is_empty() and not settled.get("input_ready", true)
			and p.system_ui_renderer.menu_win.is_ready(),
		label + " first and all settled painted rows are separate from input-ready state")
	if ordered and not first.is_empty():
		check(p.keys[0].us <= first.us and first.logical_tick == 1 and first.rows[0] == 62,
			label + " first visible crop is composed after actual receipt, not at input or backdrop motion")
		check(is_equal_approx(first.animated_backdrop, pin) and is_equal_approx(settled.get("animated_backdrop", -1), pin),
			label + " actual MenuWin freezes the unaffected backdrop subregion")
	if stall:
		check(stalled_us >= StallMs * 1000 and pinned_tick == 4 and skipped_paint_ticks == 0
			and row_changes == 11 and longest_gap_us >= StallMs * 1000,
			label + " real gap does not consume multiple authored menu phases")
	else:
		check(skipped_paint_ticks == 0 and row_changes == 11,
			label + " each of the visible logical slide changes gets witnessed on the software surface")
	var observable: Variant = null
	var drawn_before: Dictionary = {}
	var viewport_change_gap_us := -1
	for obs in post_draw:
		if obs.rows[0] < 0:
			continue
		if observable == null:
			observable = obs
		if not drawn_before.is_empty() and obs.rows != drawn_before.rows:
			viewport_change_gap_us = maxi(viewport_change_gap_us, obs.us - drawn_before.us)
		drawn_before = obs
	if OS.get_environment("URGAL_A15_REQUIRE_VIEWPORT") == "1":
		check(observable != null and drawn_before.get("rows", []) == [362, 372, 382, 392, 402, 412, 422, 432, 442],
			label + " optional real viewport witness must show first and fully settled rows")
	if observable != null:
		check(not first.is_empty() and observable.us >= first.us,
			label + " actual viewport pixels were sampled after their software submission")
	print("A15_ESC ", JSON.stringify({
		"scenario": label, "request_us": request, "request_to_receipt_us": delivery_us, "keys": p.keys,
		"receipt_to_first_row_cpu_us": int(first.us) - int(p.keys[0].us) if ordered and not first.is_empty() else null,
		"first_row_cpu": first, "settled_rows_cpu": settled, "submissions": p.submissions,
		"distinct_row_changes_after_first": row_changes, "longest_cpu_change_gap_us": longest_gap_us,
		"skipped_logical_paint_ticks": skipped_paint_ticks, "intentional_stall_us": stalled_us,
		"observation": "viewport_readback" if observable != null else "NOT_RUN",
		"first_viewport_row": observable,
		"viewport_samples": post_draw.size(), "viewport_change_gap_us": viewport_change_gap_us,
		"physical_scanout": "NOT_RUN", "native_pair": "NOT_RUN",
	}))
	p.free()


func _test_novel_backdrop() -> void:
	var p := Player.new()
	var dir := DirAccess.create_temp("hy-escape-wait")
	if dir == null or not Isolation.attach(root, p) or not _stage(dir.get_current_dir(), p.vfs):
		check(false, "NovelWait backdrop fixture mount")
		p.free()
		return
	var tile := Image.create(20, 140, false, Image.FORMAT_RGBA8)
	for i in range(7):
		tile.fill_rect(Rect2i(0, i * 20, 20, 20), Color8(154, 99 + i * 15, 40))
	if tile.save_png(dir.get_current_dir().path_join("menu/MesWait")) != OK:
		check(false, "NovelWait distinct atlas")
		p.free()
		return
	p.set_process(false)
	p.engine.vm = SR01ScriptVM.new()
	p.engine.vm.waiting_click = true
	p.engine.vm.novel_mode = true
	p.engine.vm.message_visible = true
	p.engine.vm.message_buffer = "　雨"
	p.avg_visible_chars = 2.0
	p.engine.vm.active_bg = 1
	p.app_state = p.AppState.AVG
	p._render_current_state()
	var before: Dictionary = p.build_avg_render_state()
	var original: PackedByteArray = p.framebuffer.surface.image.get_data()
	var first_wait_tick: int = p.surface_renderer.wait_tick(true)
	check(not p.surface_renderer.advance_wait(true, 1.0 / 30.0), "wait stays within its tile")
	var same: Dictionary = p.build_avg_render_state()
	check(int(same.wait_tick) == first_wait_tick + 1 and before != same
		and p.surface_renderer.menu_backdrop_matches(before, same), "same visible Novel tile reuses snapshot")
	var changed := same.duplicate()
	changed.message = "別の文章"
	check(not p.surface_renderer.menu_backdrop_matches(before, changed), "changed dialogue cannot reuse")
	changed = same.duplicate()
	changed["manual_mes_cut"] = 0
	check(not p.surface_renderer.menu_backdrop_matches(before, changed), "manual message owner cannot reuse")
	var ordinary_before := before.duplicate()
	var ordinary_after := same.duplicate()
	ordinary_before.novel_mode = false
	ordinary_after.novel_mode = false
	check(not p.surface_renderer.menu_backdrop_matches(ordinary_before, ordinary_after), "different MesWait owner stays exact")
	p.surface_renderer.render_avg_frame(same, false)
	check(p.framebuffer.surface.image.get_data() == original, "same-tile redraw is byte-exact")
	_key(true)
	_key(false)
	check(p.avg_menu_open and p.framebuffer.surface.image.get_data() == original, "actual Escape keeps identical immediate backdrop")
	# Close through both timing boundaries before preparing the differing-tile control.
	for _i in range(13):
		p._process(Step)
	_key(true)
	_key(false)
	for _i in range(13):
		p._process(Step)
	p._render_current_state()
	before = p.build_avg_render_state()
	original = p.framebuffer.surface.image.get_data()
	check(p.surface_renderer.advance_wait(true, 2.0 / 30.0), "wait crosses its tile boundary")
	var next: Dictionary = p.build_avg_render_state()
	check(not p.surface_renderer.menu_backdrop_matches(before, next), "differing wait tile cannot reuse")
	# Suppress presentation, not the changed tile: the independent draw
	# derives the expected image, then restores an actually stale snapshot.
	p.surface_renderer.render_avg_frame(next, false)
	var expected: PackedByteArray = p.framebuffer.surface.image.get_data()
	p.framebuffer.surface.image.set_data(ViewSize.x, ViewSize.y, false, Image.FORMAT_RGBA8, original)
	check(expected != original and not p.avg_dirty, "stale differing tile is visibly distinguishable")
	_key(true)
	_key(false)
	check(p.avg_menu_open and p.framebuffer.surface.image.get_data() == expected, "actual Escape redraws the changed tile")
	p.free()


func _test_terminal_batch() -> void:
	var p := Player.new()
	var dir := DirAccess.create_temp("hy-escape-terminal-batch")
	if dir == null or not Isolation.attach(root, p) or not _stage(dir.get_current_dir(), p.vfs):
		check(false, "terminal-batch fixture mount")
		p.free()
		return
	p.set_process(false)
	var vm := SR01ScriptVM.new()
	vm.pc = 73
	vm.waiting_click = true
	vm.message_visible = false
	vm.active_bg = 1
	p.engine.vm = vm
	p.app_state = p.AppState.AVG
	p._render_current_state()
	var menu := p.system_ui_renderer.menu_win
	var callback := _submit.bind(p)
	p.framebuffer.texture.changed.connect(callback)
	p.dispatch = "terminal-batch"
	for phase in [Menu.Phase.OPENING, Menu.Phase.CLOSING]:
		_key(true)
		_key(false)
		for _i in range(11):
			p._process(Step)
		var count := p.submissions.size()
		p._process(5.0 * Step)
		var rows: Array[int] = _pixel_rows(p.framebuffer.surface.image)
		var expected := [362, 372, 382, 392, 402, 412, 422, 432, 442] if phase == Menu.Phase.OPENING \
			else [-1, -1, -1, -1, -1, -1, -1, -1, -1]
		check(p.submissions.size() == count + 1 and menu.slide_tick == 12 and menu.phase == phase
			and rows == expected and p.avg_menu_open and not menu.is_ready(),
			"batch paints p12 but cannot consume the separate menu ownership handoff")
		_key(true)
		_key(false)
		p._process(0.0)
		p._process(0.25 * Step)
		check(menu.phase == phase and p.avg_menu_open and p.submissions.size() == count + 1,
			"Esc and zero or insufficient elapsed time cannot spend a queued batch remainder")
		p._process(0.75 * Step)
		var opened: bool = phase == Menu.Phase.OPENING
		check(p.submissions.size() == count + 2 and menu.is_ready() == opened
			and menu.phase == (Menu.Phase.READY if opened else Menu.Phase.CLOSED)
			and p.avg_menu_open == opened and p.engine.vm == vm and vm.pc == 73 and vm.waiting_click,
			"exact next delivery transfers menu ownership without advancing the waiting VM")
	p.framebuffer.texture.changed.disconnect(callback)
	p.free()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else ""
	if mode not in ["", "drop-input", "missing-first-row"]:
		quit(1)
		return
	root.content_scale_size = ViewSize
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = ViewSize
	for label in ["regular", "before-delivery-150ms", "during-slide-150ms"]:
		await _test(label)
	if mode.is_empty():
		_test_novel_backdrop()
		_test_terminal_batch()
	print("A15 Escape phases: trials=3 failures=", failures)
	quit(int(failures > 0))
