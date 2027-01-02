extends SceneTree

## Native authored fixture is produced by test_ethornell_core_bridge. This
## walks ordinary builtin launcher, owner VFS, presentation and input; it
## does not replace the core host, assert a hard-coded game route, or claim
## desktop GPU scanout from a headless CPU submission.

var _failed := false
var _frames: Array[Color] = []
const Retirement := preload("res://tests/fixture_audio_retirement.gd")


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, reason: String) -> void:
	if not condition:
		_failed = true
		printerr("[FAIL] " + reason)


func _key(launcher: UrgalLauncher, code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = down
	launcher._unhandled_input(event)


# Send the generated desktop pointer through the actual Viewport's GUI
# dispatch, not directly through _unhandled_input. This catches an otherwise
# invisible Control mouse_filter swallowing input before the native adapter.
func _pointer(engine: UrgalEthornellEngine, down: bool) -> void:
	var position := engine.framebuffer.get_global_rect().get_center()
	_check(engine.framebuffer.screen_to_logical(position) == Vector2i(400,300), "actual canvas projection")
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	event.position = position
	event.global_position = position
	event.pressed = down
	root.push_input(event, true)


func _on_canvas(_sequence: int, _timestamp: int, image: Image) -> void:
	if image.get_width() != 800 or image.get_height() != 600:
		_failed = true
		printerr("[FAIL] Unexpected actual native canvas")
		return
	_frames.append(image.get_pixel(0, 0))


func _click_at(position: Vector2) -> void:
	# Real Viewport GUI routing, not direct button signal emission.
	var motion := InputEventMouseMotion.new()
	motion.position = position
	motion.global_position = position
	root.push_input(motion,true)
	for down: bool in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.position = position
		event.global_position = position
		event.pressed = down
		root.push_input(event,true)


func _verify_host_message(launcher: UrgalLauncher, engine: UrgalEthornellEngine, mode: String, game: String, retirement: RefCounted) -> void:
	engine.framebuffer.canvas_submitted.connect(_on_canvas)
	var save_file := launcher.save_sandbox.get_game_dir().path_join("BGI.gdb")
	# A real held Enter before the VM opens its native dialog may not
	# activate the default button merely because focus is transferred.
	var held := InputEventKey.new()
	held.keycode=KEY_ENTER
	held.physical_keycode=KEY_ENTER
	held.pressed=true
	Input.parse_input_event(held)
	Input.flush_buffered_events()
	await process_frame
	_check(Input.is_key_pressed(KEY_ENTER),"actual global Enter held before prompt")
	for i in 40:
		launcher._process(0.016)
		if launcher.has_host_interaction(): break
		if launcher.active_engine != engine: break
		await process_frame
	_check(launcher.active_engine == engine and launcher.has_host_interaction(),"actual authored BP78 enters visible ordinary host modal: " + String(launcher.status_label.text) + " flags=" + str(engine.last_step_flags))
	var modal := launcher.get_node_or_null("NativeHostInteraction") as UrgalHostInteractionModal
	if modal == null: return
	await process_frame
	await process_frame
	var first := modal.find_child("Affirmative",true,false) as Button
	var second := modal.find_child("Negative",true,false) as Button
	_check(first != null and second != null and first.is_visible_in_tree() and second.is_visible_in_tree(),"actual visible Yes/No buttons")
	if first == null or second == null: return
	var default_first := mode=="message-first"
	_check(root.gui_get_focus_owner() == (first if default_first else second),"native default button focus preserved")
	_check(modal._ignore_held_enter,"modal ignores the pre-existing held activation key")
	var released := InputEventKey.new()
	released.keycode=KEY_ENTER
	released.physical_keycode=KEY_ENTER
	released.pressed=false
	Input.parse_input_event(released)
	Input.flush_buffered_events()
	await process_frame
	_check(launcher.has_host_interaction() and not modal._ignore_held_enter,"actual held Enter release does not select default")
	_check(first.get_global_rect().size.x >= 80 and second.get_global_rect().size.x >= 80,"visible touch-sized buttons")
	_check(not _frames.is_empty() and _frames[-1].is_equal_approx(Color8(200,0,0)),"pre-response exact native red remains attached")
	var frame := int(engine.core_host.call("get_frame_index"))
	var clock := engine.virtual_clock_ms
	var uploads := _frames.size()
	var dispatched := engine._input.get_dispatched_count()
	var id := modal.request_id
	var generation := modal.generation
	var original_owner: Variant = launcher._session
	var duplicate := launcher.boot_game_dir(game)
	_check(not duplicate.get("ok",false) and launcher.active_engine==engine and
		launcher.get_node_or_null("NativeHostInteraction")==modal,"failed competing writer retains exact modal owner")
	# Ordinary application lifecycle notifications must not dismiss or
	# answer an in-flight native message. These are generated controls,
	# not a claim of Android device lifecycle acceptance.
	launcher.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	launcher.propagate_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	launcher.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	launcher.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)

	# Waiting wall time outside modal and wrong/echo key cannot answer or advance.
	_click_at(Vector2(2,2))
	var echo := InputEventKey.new()
	echo.keycode = KEY_ENTER
	echo.pressed = true
	echo.echo = true
	root.push_input(echo,true)
	_key(launcher,KEY_ESCAPE,true)
	_key(launcher,KEY_ESCAPE,false)
	for i in 6: launcher._process(0.5)
	_check(launcher.has_host_interaction() and launcher.get_node_or_null("NativeHostInteraction")==modal and
		modal.request_id==id and modal.generation==generation and engine.virtual_clock_ms==clock and
		int(engine.core_host.call("get_frame_index"))==frame and _frames.size()==uploads and
		engine._input.get_dispatched_count()==dispatched and not FileAccess.file_exists(save_file),"idle modal no native tick/input/upload/save/implicit answer")
	# Choose the OPPOSITE of the default with an actual visible button.
	var affirmative := not default_first
	var chosen := first if affirmative else second
	_click_at(chosen.get_global_rect().get_center())
	_check(not launcher.has_host_interaction() and launcher.active_engine==engine,"actual visible choice responds once while retaining precise owner")
	var expected := Color8(0,200,0) if affirmative else Color8(0,0,200)
	for i in 40:
		launcher._process(0.016)
		if launcher.active_engine!=engine: break
		await process_frame
	_check(not _frames.is_empty() and _frames[-1].is_equal_approx(expected),"exact authorized native branch color")
	_check(FileAccess.file_exists(save_file)==affirmative,"native script-visible response selects exact save branch")
	_check(launcher.active_engine==null,"ordinary native branch quit retires owner")
	# A fresh actual ordinary owner is independently booted after retirement.
	# A queued callback for the former owner must not respond to its prompt.
	var reopened := launcher.boot_game_dir(game)
	_check(bool(reopened.get("ok",false)),"fresh native owner after modal branch retirement")
	var replacement := launcher.active_engine as UrgalEthornellEngine
	if replacement != null:
		for child: Node in replacement.get_player().get_children():
			if child is AudioStreamPlayer: retirement.watch(child)
		for i in 40:
			launcher._process(0.016)
			if launcher.has_host_interaction(): break
			if launcher.active_engine!=replacement: break
			await process_frame
		var fresh := launcher.get_node_or_null("NativeHostInteraction") as UrgalHostInteractionModal
		_check(fresh!=null and fresh.request_id!=id,"fresh owner has an independent genuine request identity")
		if fresh != null:
			launcher._answer_host_interaction(id,generation,1,original_owner,null)
			_check(launcher.active_engine==replacement and launcher.has_host_interaction() and
				launcher.get_node_or_null("NativeHostInteraction")==fresh,"stale former owner's callback cannot answer new prompt")
		launcher.stop_game()
		_check(launcher.active_engine==null and not launcher.has_host_interaction() and
			FileAccess.file_exists(save_file)==affirmative,"ordinary owner retirement discards unanswered prompt without response")

	if not _failed:
		print("ETHORNELL_NORMAL_HOST_MESSAGE=PASS DEFAULT=%s ANSWER=%s REAL_VIEWPORT PAUSED_EXACT BRANCH_SAVE FOCUS_SUSPEND_OWNER" % ["YES" if default_first else "NO","YES" if affirmative else "NO"])


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 4:
		printerr("usage: -- <generated BGI root> <fresh save root> [disabled|selected|touch] [core search directory]")
		quit(2)
		return
	var launcher := load(ProjectSettings.get_setting("application/run/main_scene")).instantiate() as UrgalLauncher
	root.add_child(launcher)
	# Use the ordinary _process path with an explicit deterministic fixed
	# step so generated native clock assertions are independent of wall time.
	launcher.set_process(false)
	launcher.save_root = args[1]
	var mode := args[2] if args.size() >= 3 else ""
	var pointer_mode := mode == "touch"
	if args.size() == 4:
		var core_dir := args[3]
		launcher.registry.register_engine("ethornell", func() -> UrgalEngine:
			var candidate := UrgalEthornellEngine.new()
			candidate.core_search_dirs = PackedStringArray([core_dir])
			return candidate)
	var patch_options := {"disabled_ids": ["blue_patch"]} if mode == "disabled" else {}
	var result := launcher.boot_game_dir(args[0], "", patch_options)
	_check(int(result.get("patch_count", -1)) == (1 if mode == "selected" else 0), "ordinary resolved patch count")
	_check(bool(result.get("ok", false)), "ordinary boot: " + String(result.get("message", "")))
	if _failed:
		launcher.queue_free()
		await process_frame
		quit(1)
		return
	var engine := launcher.active_engine as UrgalEthornellEngine
	_check(engine != null, "builtin registry selected native Ethornell")
	if engine == null:
		quit(1)
		return
	if mode.begins_with("message-"):
		var modal_retirement := Retirement.new()
		for child: Node in engine.get_player().get_children():
			if child is AudioStreamPlayer: modal_retirement.watch(child)
		await _verify_host_message(launcher,engine,mode,args[0],modal_retirement)
		if launcher.active_engine != null: launcher.stop_game()
		engine = null
		launcher.queue_free()
		_check(await modal_retirement.wait_for_all(self),"every actual modal owner mixer retires")
		await process_frame
		await process_frame
		quit(1 if _failed else 0)
		return
	await process_frame
	var retirement := Retirement.new()
	var watched := 0
	for node in engine.get_player().get_children():
		if node is AudioStreamPlayer and retirement.watch(node):
			watched += 1
	_check(watched == 1, "watch the actual native audio playback lifetime")
	var save_file := launcher.save_sandbox.get_game_dir().path_join("BGI.gdb")
	engine.framebuffer.canvas_submitted.connect(_on_canvas)
	launcher._process(0.016)
	_check(launcher.active_engine == engine, "ordinary original VM remains active")
	var expected := Color8(0, 0, 200) if mode == "selected" else Color8(200, 0, 0)
	_check(_frames.size() == 1 and _frames[0].is_equal_approx(expected), "first actual frame matches selected-or-base variant without blank intermediate frame")
	var status := engine.get_runtime_status()
	_check(int(status.get("software_audio_frames", 0)) > 0 and float(status.get("software_audio_peak", 0.0)) > 0.001,
		"source-authored tone propagated to the ordinary Godot audio generator")
	_check(not FileAccess.file_exists(save_file), "idle VM has not created a save")
	var duplicate := launcher.boot_game_dir(args[0], "", patch_options)
	_check(not duplicate.get("ok", false) and "save root is already in use" in String(duplicate.get("message", "")),
		"same-root competing writer fails before any save restoration or step")
	_check(launcher.active_engine == engine and engine.get_runtime_status().core_active
		and _frames.size() == 1 and not FileAccess.file_exists(save_file),
		"failed same-root candidate leaves the old visible session and save unchanged")
	var negative := KEY_ENTER if pointer_mode else KEY_ESCAPE
	_key(launcher, negative, true)
	launcher._process(0.016)
	_key(launcher, negative, false)
	_check(launcher.active_engine == engine and not FileAccess.file_exists(save_file), "wrong key does not advance actual VM wait")
	if pointer_mode:
		var before := engine._input.get_dispatched_count()
		_pointer(engine, true)
		_check(engine._input.get_dispatched_count() == before + 1, "real viewport pointer reaches native input exactly once")
	else:
		_key(launcher, KEY_ENTER, true)
	launcher._process(0.016)
	_check(launcher.active_engine == engine, "accepted Enter frame retains active owner until native quit")
	_check(not _frames.is_empty() and _frames[-1].is_equal_approx(Color8(0, 200, 0)), "genuine VM key acceptance produces green CPU submission")
	_check(FileAccess.file_exists(save_file) and not FileAccess.file_exists(args[0].path_join("BGI.gdb")), "native save is isolated to the installation profile")
	if pointer_mode:
		var before := engine._input.get_dispatched_count()
		_pointer(engine, false)
		_check(engine._input.get_dispatched_count() == before + 1, "real viewport release reaches native input exactly once")
	else:
		_key(launcher, KEY_ENTER, false)
	launcher._process(0.016)
	_check(launcher.active_engine == null, "native VM quit retires the ordinary hosted session")
	engine = null
	launcher.queue_free()
	# The observer does not detach the player; the product performs actual
	# shutdown. Require the mixer to release it under the existing bound.
	_check(await retirement.wait_for_all(self), "ordinary native mixer retires")
	await process_frame
	await process_frame
	if not _failed:
		var input_proof := "ENTER_NEGATIVE_VIEWPORT_POINTER_GREEN" if pointer_mode else "ESC_NEGATIVE_ENTER_GREEN"
		print("ETHORNELL_NORMAL_LAUNCH=PASS ENGINE=BUILTIN NATIVE_VM=REAL_AUTHORED CPU_SUBMISSIONS=%d AUDIO=NONZERO INPUT=%s SAVE=ISOLATED SAME_ROOT_RETAINED=PASS QUIT=OWNED" % [_frames.size(), input_proof])
	quit(1 if _failed else 0)
