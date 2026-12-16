extends "res://tools/sr_runtime_observer/observe_letter_state.gd"
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
## Optional authored-resource software test. Dummy audio and offscreen
## production frames do not establish the Wine window outcome.
const PREFIX := [134, 174, 210, 230, 272, 302, 322, 342]
const NEXT := [372, 402, 424, 444]
const POST_CLEAR := [484, 504, 536]
const LAST_LETTER := [556, 596, 626, 648, 668, 688, 718]
const LATE_APERTURES := {536:Rect2i(58,120,522,24), 648:Rect2i(58,144,522,24)}
const NOVEL_MARKER := {134: Vector2i(520, 240), 210: Vector2i(420, 48),
	230: Vector2i(520, 72), 272: Vector2i(120, 168), 302: Vector2i(260, 216),
	322: Vector2i(380, 48), 342: Vector2i(560, 72), 372: Vector2i(240, 120),
	402: Vector2i(160, 168), 424: Vector2i(480, 216), 444: Vector2i(300, 240), 484: Vector2i(160, 96),
	504: Vector2i(500, 120), 536: Vector2i(280, 192),
	556: Vector2i(180,48), 596: Vector2i(160,120), 626: Vector2i(520,168),
	648: Vector2i(380,216), 668: Vector2i(440,48), 688: Vector2i(260,72), 718: Vector2i(160,120)}
var received_projection := ""
func _write(value: String) -> void:
	received_projection = value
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

func _verify_clear(before: Image, aperture := Rect2i(58,172,522,54), expected_pc := 462) -> bool:
	var after := p.framebuffer.surface.image
	var eligible := 0
	var removed := 0
	for y in range(aperture.position.y, aperture.end.y):
		for x in range(aperture.position.x, aperture.end.x):
			var b := before.get_pixel(x, y).get_luminance() * 255
			var a := after.get_pixel(x, y).get_luminance() * 255
			if b >= 220:
				eligible += 1
				if a <= 170 and b-a >= 55:
					removed += 1
	var art_same := true
	for box: Rect2i in [Rect2i(15,60,37,220), Rect2i(590,60,38,220)]:
		if before.get_region(box).get_data() != after.get_region(box).get_data():
			art_same = false
	print("PORT_CLEAR old_ink=", eligible, " removed=", removed, " stable_art=", art_same, " pc=", p.engine.vm.pc)
	return eligible >= 128 and removed == eligible and art_same and p.engine.vm.pc == expected_pc

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var extend := args == PackedStringArray(["--extend"])
	var clear_projection := args == PackedStringArray(["--clear-projection"])
	var env12_no_call := args == PackedStringArray(["--env12-no-call"])
	var env12_check := args == PackedStringArray(["--env12-projection"]) or env12_no_call
	var actor_tail_check := args == PackedStringArray(["--actor-tail-projection"])
	var actor_check := args == PackedStringArray(["--actor-projection"]) or actor_tail_check
	var room_projection_check := args == PackedStringArray(["--room-projection"]) or env12_check or actor_check
	var ordinary := args == PackedStringArray(["--ordinary-to-956"]) or room_projection_check
	var room_handoff := args == PackedStringArray(["--room-handoff"]) or ordinary
	var last_letter := args == PackedStringArray(["--last-letter"]) or room_handoff
	var clear := args == PackedStringArray(["--clear"]) or clear_projection or last_letter
	if not extend and not clear and not args.is_empty():
		quit(2)
		return
	var plan := PREFIX + NEXT + POST_CLEAR + LAST_LETTER if last_letter else PREFIX + NEXT + POST_CLEAR if clear else PREFIX + NEXT if extend else PREFIX
	if room_handoff:
		plan.append(790)
	if ordinary:
		plan.append_array([812,834,856,868,890,912,934,956])
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root,p) or p.boot_game(OS.get_environment("URGAL_SR_DIR")) != OK:
		quit(2)
		return
	p.set_process(false)
	if last_letter and (p.config_state.fps_mode != 0 or p.config_state.text_speed != 100):
		print("AUTHORED_LAST_LETTER_REQUIRES_NOSYNC")
		await _finish(2)
		return
	if clear_projection or room_projection_check:
		room_projection = room_projection_check
		env12_projection = env12_check
		actor_projection = actor_check
		actor_tail_projection = actor_tail_check
		clear_pair_nonce = "0123456789abcdef0123456789abcdef"
		if p.config_state.fps_mode != 0:
			print("AUTHORED_PORT_PROJECTION_REQUIRES_NOSYNC")
			await _finish(2)
			return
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
	var timer_ticks := 0
	var timer_projection_count := 0
	var room_stamps := {}
	var room_projection_count := {}
	var outgoing_body: Image
	var lowest_book := 400
	var lowest_turnover := 10000
	var pinned := false
	for tick in range(12000 if ordinary else 10000 if room_handoff else 9000 if last_letter else 6000):
		p._process(1.0/60.0)
		var vm := p.engine.vm
		if last_letter and not pinned and vm != null and vm.script_id == 1:
			pinned = vm.authored_image_sha.hex_encode() == IMAGE_HASH
			if not pinned:
				break
		if room_handoff and vm != null and vm.pc in [720, 736, 750, 758]:
			if last_click != 718 or vm.waiting_click or (vm.pc != 720 and vm.novel_mode) \
					or (vm.pc in [750,758] and vm.active_bg != 1260):
				break
			if room_projection_check:
				_observe()
				if received_projection == "room %d" % vm.pc:
					room_projection_count[vm.pc] = int(room_projection_count.get(vm.pc,0)) + 1
				elif received_projection != "other" or vm.pc in [720,750] \
						or (vm.pause_phase == vm.Pause.TIMER and vm.wait_timer_ms > 0):
					print("AUTHORED_PORT_ROOM_PHASE_PROJECTION_REFUSED pc=", vm.pc)
					break
			room_stamps[vm.pc] = int(room_stamps.get(vm.pc,0)) + 1
		if last_letter and vm != null and vm.pc == 698:
			if vm.waiting_click or vm.revealing_text or last_click != 688:
				break
			if room_projection_check:
				_observe()
				if received_projection == "timer 698":
					timer_projection_count += 1
				elif received_projection != "other" or (vm.pause_phase == vm.Pause.TIMER and vm.wait_timer_ms > 0):
					print("AUTHORED_PORT_ROOM_TIMER_PROJECTION_REFUSED")
					break
			timer_ticks += 1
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
		if vm.pc == 174 or vm.pc >= 790:
			if vm.novel_mode or tree.visible("NovelWait") or not tree.visible("MesWin") or not tree.visible("MesWait"):
				break
		elif not vm.novel_mode or not tree.visible("NovelWait") \
				or tree.rect("NovelWait") != Rect2i(NOVEL_MARKER[vm.pc], Vector2i(20, 20)):
			break
		stable += 1
		if stable < 6:
			continue
		if ordinary and vm.pc >= 790:
			var marker := Rect2i(612,452,20,20)
			if vm.active_bg != 1260 or vm.text_speed != 200 or not p.surface_renderer._avg_panels().authored \
					or not tree.visible("MesWait") or tree.rect("MesWait") != marker \
					or not _room_optics(p.framebuffer.surface.image):
				print("PORT_ORDINARY_GATE_REFUSED pc=",vm.pc," bg=",vm.active_bg," speed=",vm.text_speed," authored=",p.surface_renderer._avg_panels().authored," marker=",tree.rect("MesWait")," visible=",tree.visible("MesWait")," optics=",_room_optics(p.framebuffer.surface.image))
				break
			var image := p.framebuffer.surface.image
			var book := 0
			for y in range(marker.position.y,marker.end.y):
				for x in range(marker.position.x,marker.end.x):
					book += int(_room_luma(image.get_pixel(x,y)) >= 220)
			if book < 40:
				print("PORT_ORDINARY_MARKER_REFUSED pc=",vm.pc," bright=",book)
				break
			lowest_book = mini(lowest_book,book)
			if outgoing_body != null:
				var delta := _ordinary_turnover(outgoing_body,image)
				if mini(delta.x,delta.y) < 30:
					print("PORT_ORDINARY_TURNOVER_REFUSED pc=",vm.pc," ink=",delta)
					break
				lowest_turnover = mini(lowest_turnover,mini(delta.x,delta.y))
			outgoing_body = image.duplicate()
		if room_projection_check:
			_observe()
			var mark: Vector2i = NOVEL_MARKER.get(vm.pc, Vector2i.ZERO)
			var expect_projection := "ordinary %d" % vm.pc if vm.pc >= 790 else "interlude" if vm.pc == 174 \
					else "wait %d %d %d" % [vm.pc, mark.x, mark.y]
			if vm.pc == 956:
				if env12_check:
					expect_projection = "env12 pre"
				elif actor_check:
					expect_projection = "actor env pre"
			if received_projection != expect_projection:
				print("AUTHORED_PORT_ROOM_WAIT_PROJECTION_REFUSED pc=", vm.pc)
				break
			if vm.pc == 790:
				# Generated negatives; restore before any natural route click.
				var expected_bg := vm.active_bg
				vm.active_bg = -1
				_observe()
				var wrong_bg_refused := received_projection == "other"
				vm.active_bg = expected_bg
				var expected_speed := vm.text_speed
				vm.text_speed = 60
				_observe()
				var wrong_speed_refused := received_projection == "other"
				vm.text_speed = expected_speed
				if not wrong_bg_refused or not wrong_speed_refused:
					print("AUTHORED_PORT_ROOM_OWNERSHIP_NEGATIVE_FAILED")
					break
		if clear_projection and vm.pc <= 444:
			_observe()
			var marker: Vector2i = NOVEL_MARKER.get(vm.pc, Vector2i.ZERO)
			var expected := "interlude" if vm.pc == 174 else "wait %d %d %d" % [vm.pc, marker.x, marker.y]
			if received_projection != expected:
				print("AUTHORED_PORT_PROJECTION_REFUSED pc=", vm.pc)
				break
		last_click = vm.pc
		offset += 1
		if offset == plan.size():
			if room_handoff:
				if not room_stamps.has(720) or not room_stamps.has(750) \
						or int(room_stamps.get(736,0)) < 100 or int(room_stamps.get(758,0)) < 100 \
						or vm.active_bg != 1260 or tree.rect("MesWin") != Rect2i(50,322,545,124) \
						or not _room_optics(p.framebuffer.surface.image):
					break
				print("PORT_ROOM observed=true hide_and_commit=true timers=", [room_stamps[736],room_stamps[758]])
			if ordinary:
				if vm.pc != 956 or vm.code.decode_u16(956) != 0x01 or vm.code.decode_s32(958) != 12 \
						or vm.code.decode_u16(962) != 0x8e or vm.code.decode_u16(964) != 0x01 \
						or vm.code.decode_s32(966) != 2000 or vm.code.decode_u16(970) != 0x48 \
						or vm.code.decode_u16(972) != 0x42 or vm.code.decode_u16(992) != 0x49:
					break
				print("PORT_ORDINARY_PC956 min_book=",lowest_book," min_turnover=",lowest_turnover,
					" ENV12_source_dispatch=962 timer=970 next_wait=994 not_clicked=true")
			if last_letter and timer_ticks < 100:
				break
			if last_letter:
				print("PORT_TIMER_PC698 no_input_ticks=", timer_ticks)
			if room_projection_check:
				if timer_projection_count < 100 or not room_projection_count.has(720) or not room_projection_count.has(750) \
						or int(room_projection_count.get(736,0)) < 100 or int(room_projection_count.get(758,0)) < 100:
					print("AUTHORED_PORT_ROOM_PROJECTION_COHORT_REFUSED")
					break
				print("AUTHORED_PORT_ROOM_PROJECTION=PASS TRANSPORT=NOT_RUN ON_SCREEN=NOT_RUN")
			if actor_check:
				if not _check_actor_projection(vm):
					break
				if actor_tail_check and not _check_actor_tail_projection(vm):
					break
				await _finish(0)
				return
			if env12_check:
				if not await _check_env12(vm, env12_no_call):
					break
				await _finish(0)
				return
			print("[PASS] Authored A01: ", offset, " stable waits, ", offset-1,
					" delivered clicks; terminal PC", vm.pc, " not clicked")
			await _finish(0)
			return
		stable = 0
		if clear and vm.pc == 444:
			var outgoing := p.framebuffer.surface.image.duplicate()
			click(TARGET, true)
			if clear_projection or room_projection_check:
				_observe()
				if received_projection != "clear":
					print("AUTHORED_PORT_CLEAR_PROJECTION_REFUSED")
					click(TARGET, false)
					break
			if not _verify_clear(outgoing):
				click(TARGET, false)
				break
		elif last_letter and LATE_APERTURES.has(vm.pc):
			var outgoing := p.framebuffer.surface.image.duplicate()
			var clear_pc := vm.pc
			click(TARGET, true)
			if room_projection_check:
				_observe()
				if received_projection != "erase %d" % clear_pc:
					print("AUTHORED_PORT_LATE_ERASE_PROJECTION_REFUSED pc=", clear_pc)
					click(TARGET, false)
					break
			if not _verify_clear(outgoing, LATE_APERTURES[clear_pc], clear_pc+18):
				click(TARGET, false)
				break
		else:
			click(TARGET, true)
		for _frame in range(4):
			p._process(1.0 / 60.0)
		click(TARGET, false)
		if clear_projection and last_click == 444:
			_observe()
			if received_projection != "clear":
				print("AUTHORED_PORT_RELEASE_PROJECTION_REFUSED")
				break
			print("[PASS] Authored port projection: 12 normal waits, PC444 held and post-release clear")
			await _finish(0)
			return
	await _finish(1)


func _room_optics(image: Image) -> bool:
	# Numeric authored software control; no art/pixels are written or exported.
	var boxes := [Rect2i(15,90,92,180),Rect2i(145,115,105,165),Rect2i(418,94,90,137),Rect2i(5,10,615,30),
		Rect2i(62,333,480,58),Rect2i(573,322,27,28),Rect2i(573,397,30,64)]
	var fractions: Array[float] = []
	var means: Array[float] = []
	for i in range(boxes.size()):
		var box: Rect2i = boxes[i]
		var step := 4 if i < 4 else 1
		var bright := 0
		var count := 0
		var total := 0
		var sum := 0
		for y in range(box.position.y,box.end.y,step):
			for x in range(box.position.x,box.end.x,step):
				var color := image.get_pixel(x,y)
				var r := roundi(color.r*255)
				var g := roundi(color.g*255)
				var b := roundi(color.b*255)
				var lum := (77*r+150*g+29*b+128) >> 8
				match i:
					0: count += int(lum >= 125 and maxi(r,maxi(g,b))-mini(r,mini(g,b)) <= 32)
					1: count += int(r >= 100 and r-g >= 15 and g-b >= 10)
					2: count += int(r >= 144 and g >= 122 and g-b >= 30)
					_: count += int(b >= 55 and b-r >= 24)
				bright += int(lum >= 210)
				sum += lum
				total += 1
		if i == 4 and bright < 75 or i == 5 and (bright < 4 or count < 35) \
				or i == 6 and (bright < 6 or count < 85):
			return false
		fractions.append(float(count)*100.0/total)
		means.append(float(sum)/total)
	return fractions[0] >= 45.0 and fractions[1] >= 45.0 and fractions[2] >= 10.0 \
			and fractions[3] >= 45.0 and means[0]-means[1] >= 35.0 and means[0]-means[2] >= 20.0


func _room_luma(color: Color) -> int:
	return (77*roundi(color.r*255)+150*roundi(color.g*255)+29*roundi(color.b*255)+128) >> 8


func _ordinary_turnover(before: Image, after: Image) -> Vector2i:
	var changed := Vector2i.ZERO
	for y in range(333,391):
		for x in range(62,542):
			var a := _room_luma(before.get_pixel(x,y))
			var b := _room_luma(after.get_pixel(x,y))
			changed.x += int(a >= 210 and b <= 165)
			changed.y += int(b >= 210 and a <= 165)
	return changed

func _check_env12(vm: SR01ScriptVM, no_call: bool) -> bool:
	if vm.pc != 956 or received_projection != "env12 pre" or not _env12_state(vm, false):
		return false
	if no_call:
		vm.audio_command.disconnect(p._on_vm_audio)
	click(TARGET, true)
	click(TARGET, false)
	var timer_hits := 0
	for i in range(450):
		p._process(1.0/60.0)
		_observe()
		if vm.pc == 972 and vm.pause_phase == vm.Pause.TIMER and vm.wait_timer_ms > 0:
			if received_projection != ("other" if no_call else "env12 timer"):
				return false
			timer_hits += 1
		if vm.pc == 994 and vm.waiting_click and not vm.revealing_text \
				and p.avg_visible_chars == vm.message_buffer.length():
			if timer_hits < 90 or vm.active_env_id != 12 or vm.active_env_pair != Vector2i.ZERO \
					or received_projection != ("other" if no_call else "env12 final"):
				return false
			if not no_call and not _room_optics(p.framebuffer.surface.image):
				return false
			print("PORT_ENV12_PROJECTION=", "NO_CALL_REFUSED" if no_call else "SELECTED",
					" stop=994 terminal_clicks=0 transport=NOT_RUN clock=UNMAPPED")
			return true
	return false

func _check_actor_projection(vm: SR01ScriptVM) -> bool:
	var waits := [956, 994, 1016, 1028, 1040, 1052, 1064, 1112, 1162]
	var timer_hits := {972:0, 1072:0}
	if vm.time_minute != 5:
		return false
	for i in range(waits.size() - 1):
		if vm.pc != int(waits[i]) or not vm.waiting_click or vm.revealing_text:
			return false
		click(TARGET, true)
		click(TARGET, false)
		var settled := false
		for _step in range(480):
			p._process(1.0 / 60.0)
			_observe()
			if timer_hits.has(vm.pc) and vm.pause_phase == vm.Pause.TIMER:
				var token := "actor env timer" if vm.pc == 972 else "actor timer %d" % vm.pause_ticks
				if received_projection != token:
					return false
				timer_hits[vm.pc] += 1
			if vm.pc == int(waits[i+1]) and vm.waiting_click and not vm.revealing_text \
					and p.avg_visible_chars == vm.message_buffer.length():
				var token := "actor env final" if vm.pc == 994 else "actor wait %d" % vm.pc
				if received_projection != token or not _room_optics(p.framebuffer.surface.image):
					return false
				# Only these two adjacent authored waits straddle the minute.
				if vm.pc in [1028, 1040]:
					var expected_minute := 5 if vm.pc == 1028 else 6
					if vm.time_minute != expected_minute:
						return false
					vm.time_minute = 6 if vm.pc == 1028 else 5
					_observe()
					var wrong_early_minute_rejected := received_projection == "other"
					vm.time_minute = expected_minute
					_observe()
					if not wrong_early_minute_rejected or received_projection != token:
						return false
				settled = true
				break
		if not settled:
			return false
	if int(timer_hits[972]) < 60 or int(timer_hits[1072]) < 45:
		return false
	# Endpoint state/geometry guards do not fabricate an effect and never
	# approve another gesture. The old 18:00 behavior must be rejected.
	vm.time_minute = 0
	_observe()
	var minute_rejected := received_projection == "other"
	vm.time_minute = 6
	vm.active_chars[1] = -1
	_observe()
	var actor_rejected := received_projection == "other"
	vm.active_chars[1] = 90
	p.config_state.effect_mode = 1
	_observe()
	var simple_rejected := received_projection == "other"
	p.config_state.effect_mode = 0
	_observe()
	if not minute_rejected or not actor_rejected or not simple_rejected or received_projection != "actor wait 1162":
		return false
	print("PORT_FIRST_ACTOR_PROJECTION=PASS terminal_input=false source=authored_software optical_host=NOT_RUN")
	return true

func _tail_guard_pixels(before: Image, after: Image) -> bool:
	# Same disjoint fixed guards as the controller; do not require static eyes,
	# feathers, clock colon or window rain during the text transition.
	for box: Rect2i in [Rect2i(559,0,22,26),Rect2i(618,0,22,26),
			Rect2i(460,150,40,45),Rect2i(300,259,14,12)]:
		var changed := 0
		for y in range(box.position.y,box.end.y):
			for x in range(box.position.x,box.end.x):
				var a := before.get_pixel(x,y)
				var b := after.get_pixel(x,y)
				if maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b))) >= 32.0/255.0:
					changed += 1
		if 20*changed > box.get_area():
			return false
	return true


func _check_actor_tail_projection(vm: SR01ScriptVM) -> bool:
	_observe()
	if not actor_tail_projection or not actor_projection or vm.pc != 1162 \
			or received_projection != "actor wait 1162" or vm.code.decode_u16(1162) != 0x42 \
			or vm.code.decode_u16(1170) != 0x40 or vm.code.decode_u16(1172) != 0x41 \
			or vm.code.decode_u16(1180) != 0x40 or vm.code.decode_u16(1182) != 0x49:
		return false
	var outgoing := p.framebuffer.surface.image.duplicate()
	if not _room_optics(outgoing):
		return false
	# Exactly one additional modeled ordinary event pair. Never use XTest,
	# global skip, manual PC movement, force-reveal or another input.
	click(TARGET,true)
	for _hold in range(4):
		p._process(1.0/60.0)
	click(TARGET,false)
	var stable := 0
	for _step in range(600):
		p._process(1.0/60.0)
		_observe()
		if p.engine.vm != vm or vm.pc > 1184 or vm.pc < 1162 or p.app_state != p.AppState.AVG:
			return false
		if received_projection != "actor tail wait 1184":
			stable = 0
			continue
		var image := p.framebuffer.surface.image
		var turnover := _ordinary_turnover(outgoing,image)
		var book := 0
		for y in range(452,472):
			for x in range(612,632):
				book += int(_room_luma(image.get_pixel(x,y)) >= 220)
		if mini(turnover.x,turnover.y) < 30 or book < 40 or not _room_optics(image) \
				or not _tail_guard_pixels(outgoing,image):
			stable = 0
			continue
		stable += 1
		if stable < 6:
			continue
		# Producer negatives after the only click. Restore state without
		# processing a frame or delivering another event.
		actor_tail_projection = false
		_observe()
		var opt_in_required := received_projection == "other"
		actor_tail_projection = true
		vm.time_minute = 7
		_observe()
		var adjacent_minute_refused := received_projection == "other"
		vm.time_minute = 6
		vm.active_chars[1] = -1
		_observe()
		var missing_actor_refused := received_projection == "other"
		vm.active_chars[1] = 90
		_observe()
		if not opt_in_required or not adjacent_minute_refused or not missing_actor_refused \
				or received_projection != "actor tail wait 1184" or vm.pc != 1184:
			return false
		print("PORT_ACTOR_TAIL_PROJECTION=PASS 1162_to_1184 extra_pairs=1 terminal_input=false source=authored_software optical_host=NOT_RUN")
		return true
	return false
