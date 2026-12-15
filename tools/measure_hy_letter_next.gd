extends SceneTree

## Opt-in original-resource witness for Urgal only. No player code changes.
## Requires the supported A01 image, an isolated user profile, and the default
## text setting. Scripted injection is a negative control, not device evidence.

const MAIN = preload("res://scenes/main.tscn")
const A01_CHECKSUM := 0x306b85e3
const A01_IMAGE := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const TARGET = Vector2i(370,270)
const NEW_GLYPH = Rect2i(60,120,20,24)
const CONTROL = Rect2i(602,265,20,24)
var p: KogadoHyMainPlayer
var voice_calls := 0
var voice_us := -1
var fault_ms := 0
var submissions := 0

func _initialize() -> void:
	call_deferred("_run")

func edge(pos: Vector2i, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = Vector2(pos)
	e.pressed = down
	e.button_index = MOUSE_BUTTON_LEFT
	root.push_input(e, true)

func click(pos: Vector2i) -> void:
	edge(pos,true)
	edge(pos,false)

func wait_pc(id: int, budget_ms: int) -> bool:
	var until := Time.get_ticks_msec() + budget_ms
	while Time.get_ticks_msec() < until:
		await process_frame
		var vm := p.engine.vm
		if vm == null or p.app_state != p.AppState.AVG:
			continue
		if vm.waiting_click and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE:
			return vm.pc == id and vm.script_id == 1 and vm.script_checksum == A01_CHECKSUM \
				and vm.authored_image_sha.hex_encode() == A01_IMAGE \
				and p.avg_visible_chars == vm.message_buffer.length()
	return false

func audio_meter(cmd: String, args: Array) -> void:
	if cmd != "VOICE_PLAY" or args.is_empty() or int(args[0]) != 1004:
		p._on_vm_audio(cmd,args)
		return
	voice_calls += 1
	var start := Time.get_ticks_usec()
	if fault_ms > 0:
		OS.delay_msec(fault_ms)
	p._on_vm_audio(cmd,args)
	voice_us = Time.get_ticks_usec() - start

func finish(code: int) -> void:
	if p != null:
		p.audio_mgr.stop_all()
	quit(code)

func _run() -> void:
	Engine.max_fps = 60
	if change_scene_to_packed(MAIN) != OK:
		finish(2)
		return
	await scene_changed
	p = current_scene as KogadoHyMainPlayer
	if p == null or not p.is_title_boot_ready() or p.framebuffer.logical_size != Vector2i(640,480):
		finish(2)
		return
	var args := OS.get_cmdline_user_args()
	var armed := not args.has("--voice-omitted")
	if not armed and args.has("--injected"):
		finish(2)
		return
	fault_ms = 250 if args.has("--injected") else 0
	click(p.surface_renderer.title_rect("start").get_center())
	for target_pc in [134,174,210,230]:
		if not (await wait_pc(target_pc, 22000 if target_pc == 134 else 6000)):
			print("LETTER_STOP_UNVERIFIED expected=",target_pc," actual=",p.engine.vm.pc,
				  " phase=",p.engine.vm.pause_phase," wait=",p.engine.vm.waiting_click)
			finish(3)
			return
		if p.surface_renderer.hit_test_avg(TARGET,p.build_avg_render_state()).get("type") != "advance":
			print("LETTER_UNSAFE_TARGET ",target_pc)
			finish(4)
			return
		if target_pc != 230:
			click(TARGET)
	var vm := p.engine.vm
	var book := p.surface_renderer._avg_panels().tree.rect("NovelWait")
	if not vm.novel_mode or book.position != Vector2i(520,72) or p.avg_auto_mode or p.avg_skip_mode         or not p.surface_renderer._avg_panels().tree.visible("NovelWait") or vm.text_speed != 60 \
		or p.config_state.text_speed != 100:
		print("LETTER_WAIT_UNVERIFIED book=",book.position," pace=",vm.text_speed," novel=",vm.novel_mode)
		finish(5)
		return
	var fixed := p.framebuffer.surface.image.get_region(CONTROL).get_data()
	var blank := p.framebuffer.surface.image.get_region(NEW_GLYPH).get_data()
	for i in range(6):
		await process_frame
		if blank != p.framebuffer.surface.image.get_region(NEW_GLYPH).get_data()                 or fixed != p.framebuffer.surface.image.get_region(CONTROL).get_data():
			print("LETTER_BASELINE_CHANGED")
			finish(5)
			return
	var old_chars := int(p.avg_visible_chars)
	var old_text := vm.message_buffer
	vm.audio_command.disconnect(p._on_vm_audio)
	vm.audio_command.connect(audio_meter)
	p.framebuffer.texture.changed.connect(func() -> void: submissions += 1)
	var start := Time.get_ticks_usec()
	edge(TARGET, true)
	var down := Time.get_ticks_usec()
	var prefix_chars := int(p.avg_visible_chars)
	if not vm.revealing_text or vm.waiting_click or vm.pc != 250 or not vm.message_buffer.begins_with(old_text)             or vm.message_buffer.length() - prefix_chars != 25 or prefix_chars < old_chars             or voice_calls != 1 or (p.audio_mgr.last_voice_id == 1004) != armed:
		print("LETTER_ADVANCE_UNVERIFIED pc=",vm.pc," voice=",voice_calls," file=",p.audio_mgr.last_voice_id,
			  " delta_chars=",vm.message_buffer.length()-prefix_chars," prefix=",prefix_chars," old=",old_chars)
		finish(6)
		return
	edge(TARGET, false)
	var up := Time.get_ticks_usec()
	if not vm.revealing_text or vm.pc != 250:
		print("LETTER_RELEASE_CONSUMED")
		finish(6)
		return
	var unlock := up + 2_000_000
	var before_ink := up
	while Time.get_ticks_usec() < unlock:
		await process_frame
		var now := Time.get_ticks_usec()
		var text_pixels := p.framebuffer.surface.image.get_region(NEW_GLYPH).get_data()
		if p.framebuffer.surface.image.get_region(CONTROL).get_data() != fixed or vm.pc != 250:
			print("LETTER_CONTROL_CHANGED")
			finish(7)
			return
		if text_pixels == blank:
			before_ink = now
			continue
		var visible := int(p.avg_visible_chars) - prefix_chars
		if visible != 1 or submissions == 0:
			print("LETTER_FIRST_INK_UNVERIFIED visible_delta=",visible," submits=",submissions)
			finish(7)
			return
		print("PORT_LETTER_NEXT down_us=",down-start," voice_us=",voice_us,
			  " first_ink_us=[",before_ink-start,",",now-start,"] post_dispatch_ink_us=[",
			  before_ink-down,",",now-down,"] release_us=",up-down," res=",armed," fault_ms=",fault_ms,
			  " native_device=NOT_RUN")
		finish(0)
		return
	print("LETTER_FIRST_INK_UNOBSERVED")
	finish(8)
