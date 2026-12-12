extends SceneTree

const CsxHostClass = preload("res://scripts/csx_host.gd")
const CsxVMClass = preload("res://scripts/csx_vm.gd")
const TestSupport = preload("res://tests/test_support.gd")

const START_SCENARIO := "00_Z000"
const CONFIG_COMMAND := "ID_CONFIG"
const CONFIG_PAGE := "ID_PAGE_CONFIG"
const NATIVE_CONFIG_RUN := "ConfigWindow::run"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var game_dir := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game_dir.is_empty():
		_fail("Pass the original game directory after --")
		return
	var original_hashes := _hash_original_inputs(game_dir)
	if original_hashes.is_empty():
		_fail("Could not hash the original CSX/NOA inputs")
		return

	var scene = load("res://scenes/adv_player.tscn")
	if scene == null:
		_fail("Could not load AdvPlayer scene")
		return
	var player = scene.instantiate()
	player.game_dir = game_dir
	player.start_in_title = false
	player.start_scenario = START_SCENARIO
	var save_dir: String = TestSupport.configure_player_saves(player, "native_story_config")
	root.add_child(player)
	for frame in range(600):
		if player.is_initialized and player.vm != null and player.host != null:
			break
		await process_frame
	if not player.is_initialized or not TestSupport.uses_isolated_saves(player.host, save_dir):
		await _fail_after_cleanup(player, save_dir, original_hashes, "AdvPlayer did not initialize with isolated saves")
		return

	var story_window: CsxHostClass.HostWindow = null
	var config_sprite: CsxHostClass.HostSprite = null
	for frame in range(900):
		await process_frame
		if player.vm.data_vars.size() > 4:
			var active_window: Variant = player.vm.data_vars[4].get("value", null)
			if active_window is CsxHostClass.HostWindow:
				story_window = active_window
				config_sprite = _find_button(story_window.root_sprites, CONFIG_COMMAND)
		if (
			story_window != null
			and config_sprite != null
			and config_sprite.is_enabled
			and player.host.is_waiting_input
			and _stack_has(player.vm.call_stack, "AdvScreen::hitret")
		):
			break
	if story_window == null or config_sprite == null or not player.host.is_waiting_input or not _stack_has(player.vm.call_stack, "AdvScreen::hitret"):
		var failure_message := "Original Story quick menu did not reach the ID_CONFIG input wait (button=%s waiting=%s stack=%s)" % [str(config_sprite), str(player.host.is_waiting_input), _stack_names(player.vm.call_stack)]
		await _fail_after_cleanup(player, save_dir, original_hashes, failure_message)
		return

	var config_wrapper: Control = player.host_sprite_controls.get(config_sprite.get_instance_id(), null)
	var config_button: TextureButton = config_wrapper.get_node_or_null("NativeButton") as TextureButton if config_wrapper != null else null
	if config_button == null or not config_button.is_visible_in_tree() or config_button.disabled:
		await _fail_after_cleanup(player, save_dir, original_hashes, "Original Story ID_CONFIG is not interactive")
		return
	if player.host.pending_command_count() != 0:
		await _fail_after_cleanup(player, save_dir, original_hashes, "Expected an empty native command queue before clicking ID_CONFIG")
		return

	var story_window_id := story_window.get_instance_id()
	var config_sprite_id := config_sprite.get_instance_id()
	var command_scope: int = player.host.current_command_scope()
	config_button.pressed.emit()
	var queued_event: Dictionary = player.host.peek_command_for_window(story_window_id)
	if (
		queued_event.get("id", "") != CONFIG_COMMAND
		or queued_event.get("full_id", "") != CONFIG_COMMAND
		or int(queued_event.get("window_id", -1)) != story_window_id
		or int(queued_event.get("source_sprite_id", -1)) != config_sprite_id
		or int(queued_event.get("scope_generation", -1)) != command_scope
		or player.host.is_waiting_input
	):
		await _fail_after_cleanup(player, save_dir, original_hashes, "Native ID_CONFIG activation did not enqueue the correctly owned command and wake the Story VM: %s" % str(queued_event))
		return

	var config_page: CsxHostClass.HostSprite = null
	var config_page_wrapper: Control
	var native_config_started := false
	for frame in range(600):
		await process_frame
		native_config_started = _stack_has(player.vm.call_stack, NATIVE_CONFIG_RUN)
		config_page = _find_form_page(story_window.root_sprites, CONFIG_PAGE)
		config_page_wrapper = player.host_sprite_controls.get(config_page.get_instance_id()) if config_page != null else null
		if (
			config_page_wrapper != null and config_page_wrapper.is_visible_in_tree()
			and native_config_started and player._native_window_ready_for_input(story_window)
			and not player.host.is_native_command_dispatch_pending(story_window_id)
		):
			break
	if config_page == null or not native_config_started or player.host.is_native_command_dispatch_pending(story_window_id):
		var active_command: Dictionary = player.host.peek_command_for_window(story_window_id)
		var failure_message := "Original Story ID_CONFIG did not complete dispatch into ConfigWindow::run / ID_PAGE_CONFIG (page=%s stack=%s waiting=%s dispatch_pending=%s queued=%s vm_error='%s' host_error='%s' ip=0x%X)" % [str(config_page), _stack_names(player.vm.call_stack), str(player.host.is_waiting_input), str(player.host.is_native_command_dispatch_pending(story_window_id)), str(active_command), player.vm.last_error, player.host.last_error, player.vm.ip]
		await _fail_after_cleanup(player, save_dir, original_hashes, failure_message)
		return

	if config_page_wrapper == null or not config_page_wrapper.is_visible_in_tree():
		await _fail_after_cleanup(player, save_dir, original_hashes, "Original ID_PAGE_CONFIG did not project as a visible HostWindow page")
		return
	if config_page_wrapper.size != Vector2(532, 552) or config_page_wrapper.position != Vector2(134, 24):
		var failure_message := "Original ConfigWindow page geometry changed: position=%s size=%s" % [str(config_page_wrapper.position), str(config_page_wrapper.size)]
		await _fail_after_cleanup(player, save_dir, original_hashes, failure_message)
		return
	if player.is_title_mode or _has_replacement_settings(player):
		await _fail_after_cleanup(player, save_dir, original_hashes, "Story ID_CONFIG must use the original CSX ConfigWindow, not the title or project-owned fallback state")
		return

	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_C
		key.pressed = pressed
		root.push_input(key)
	if _has_replacement_settings(player):
		await _fail_after_cleanup(player, save_dir, original_hashes, "Project fallback must not open over the active native ConfigWindow")
		return

	var bgm_slider_sprite := _find_form_item(config_page.children, "ID_VOL_BGM")
	var bgm_slider_wrapper: Control = player.host_sprite_controls.get(bgm_slider_sprite.get_instance_id(), null) if bgm_slider_sprite != null else null
	var bgm_slider: Range = bgm_slider_wrapper.get_node_or_null("NativeScroll") as Range if bgm_slider_wrapper != null else null
	if bgm_slider == null or not bgm_slider.editable:
		await _fail_after_cleanup(player, save_dir, original_hashes, "Original Story ConfigWindow must expose an interactive ID_VOL_BGM scroll bar")
		return
	var native_config_state: Variant = player.vm.globals_by_name.get("cnfObj", null)
	if not native_config_state is CsxVMClass.CsxInstance:
		await _fail_after_cleanup(player, save_dir, original_hashes, "The original CSX cnfObj state must be available before adjusting the native slider")
		return
	var native_bgm_before := float(native_config_state.get_field("volBgm"))
	var target_scroll_position := int(bgm_slider.value) + 1
	if target_scroll_position > int(bgm_slider.max_value):
		target_scroll_position = int(bgm_slider.value) - 1
	if target_scroll_position < int(bgm_slider.min_value) or target_scroll_position > int(bgm_slider.max_value):
		await _fail_after_cleanup(player, save_dir, original_hashes, "Original ID_VOL_BGM range must permit a one-step native setting change")
		return
	bgm_slider.value = target_scroll_position
	var expected_native_bgm := float(target_scroll_position) / 256.0
	for frame in range(120):
		await process_frame
		if is_equal_approx(float(native_config_state.get_field("volBgm")), expected_native_bgm):
			break
	var native_bgm_after := float(native_config_state.get_field("volBgm"))
	if not is_equal_approx(native_bgm_after, expected_native_bgm):
		var failure_message := "Original ConfigWindow did not apply native ID_VOL_BGM notification: before=%s expected=%s actual=%s stack=%s vm_error='%s'" % [str(native_bgm_before), str(expected_native_bgm), str(native_bgm_after), _stack_names(player.vm.call_stack), player.vm.last_error]
		await _fail_after_cleanup(player, save_dir, original_hashes, failure_message)
		return
	if player.vm.last_error.contains("File::IsExisting") or player.host.last_error.contains("VFS entry not found: .mio"):
		var failure_message := "The optional empty voice .mio existence probe must not leave an error behind (vm='%s' host='%s')" % [player.vm.last_error, player.host.last_error]
		await _fail_after_cleanup(player, save_dir, original_hashes, failure_message)
		return

	var detail_result := await _exercise_native_voice_details(player, story_window, config_page, bgm_slider, native_config_state)
	if not detail_result.is_empty():
		await _fail_after_cleanup(player, save_dir, original_hashes, detail_result)
		return

	await _cleanup(player, save_dir)
	if not _original_inputs_unchanged(original_hashes):
		_fail("Original CSX or NOA inputs changed during the read-only Story ConfigWindow smoke")
		return
	print("PASS Original Story ID_CONFIG -> AdvScreen::hitret -> ConfigWindow::run -> visible ID_PAGE_CONFIG; event ownership, dispatch wait, optional .mio, nine individually committed choices and top-only Escape verified; original hashes unchanged")
	quit(0)

func _exercise_native_voice_details(
	player: Variant,
	window: CsxHostClass.HostWindow,
	config_page: CsxHostClass.HostSprite,
	bgm_slider: Range,
	config_state: CsxVMClass.CsxInstance
) -> String:
	var launcher := _find_button(config_page.children, "ID_VOICE_DETAILS")
	var launch_control := _projected_button(player, launcher)
	if launch_control == null or launch_control.disabled:
		return "Voice Details must be interactive before opening"
	if not _has_transparent_skin_corner(player, config_page):
		return "The original translucent Config skin must retain its transparent corner"

	_pointer_click(launch_control)
	var modal: CsxHostClass.HostSprite
	# Wait for the script's original input loop after its entry animation and
	# FlushJoyButtonPushed, not merely for the popup to exist in the tree.
	for frame in range(120):
		await create_timer(0.016).timeout
		modal = _find_form_page(window.root_sprites, "ID_PAGE_VOICE_DETAILS")
		if modal != null and _stack_has(player.vm.call_stack, "ConfigWindow::voiceDetails") and player.vm.ip >= 235043 and player.vm.ip <= 235283:
			break
	if modal == null or modal.transparency != 0 or not _stack_has(player.vm.call_stack, "ConfigWindow::voiceDetails"):
		return "A synthetic pointer click must open the original Voice Details page and wait loop"
	if config_page.is_enabled or bgm_slider.editable or not launch_control.disabled or modal.parent_sprite != null or not modal.is_enabled:
		return "Original Voice Details must inhibit its parent buttons/sliders without disabling the independent modal root"
	var bgm_toggle := _find_button(config_page.children, "ID_CHECK_BGM")
	var bgm_view := _projected_button(player, bgm_toggle)
	if bgm_toggle == null or bgm_view == null or not bgm_view.disabled or not bgm_toggle.is_enabled:
		return "Nested Voice Details must gate parent BGM input without changing the BGM switch's local state"
	var live_art := bgm_toggle.btn_pushed_tex if bgm_toggle.is_button_checked() else bgm_toggle.btn_normal_tex
	if live_art == null or bgm_view.texture_disabled != live_art:
		return "The parent BGM waveform/checked art must survive modal input suppression"
	if not _has_transparent_skin_corner(player, modal):
		return "The original translucent Voice Details skin must retain its transparent corners"

	var controls: Array[CsxHostClass.HostSprite] = []
	for item: CsxHostClass.HostSprite in modal.children:
		if item.is_button:
			controls.append(item)
	if controls.size() != 9:
		return "Original Voice Details must expose all nine individually authored switches"
	var original_values: Array[bool] = []
	for item: CsxHostClass.HostSprite in controls:
		original_values.append(item.is_button_checked())
	for index in controls.size():
		var item := controls[index]
		var button := _projected_button(player, item)
		if button == null or button.disabled or not button.is_visible_in_tree():
			return "Voice switch %s is not interactive" % item.btn_id
		_pointer_click(button)
		player._sync_host_window_canvas()
		for verify_index in controls.size():
			var expected: bool = not original_values[verify_index] if verify_index <= index else original_values[verify_index]
			if controls[verify_index].is_button_checked() != expected:
				return "Voice switch %s affected the wrong choice or did not flip" % item.btn_id
		var selected_hover: Texture2D = item.button_extra_textures.get("pushed_focus", item.btn_pushed_tex)
		if item.is_button_checked() and button.texture_hover != selected_hover:
			return "A checked voice switch must use its authored selected-hover art"

	# The original CSX writes cnfObj.voiceDetails only when this modal returns.
	# Use the native Escape mapping, and keep the original parent config open.
	_send_escape_tap()
	for frame in range(120):
		await create_timer(0.016).timeout
		if not _stack_has(player.vm.call_stack, "ConfigWindow::voiceDetails") and config_page.is_enabled and bgm_slider.editable:
			break
	var values: Variant = config_state.get_field("voiceDetails")
	if (_stack_has(player.vm.call_stack, "ConfigWindow::voiceDetails")
		or not _stack_has(player.vm.call_stack, NATIVE_CONFIG_RUN)
		or not config_page.is_enabled or not bgm_slider.editable or _has_replacement_settings(player)):
		return "A quick viewport Esc must close only original Voice Details and thaw its parent (pc=%d wait=%s owner=%d stack=%s)" % [
			player.vm.ip, player.host.is_waiting_input, player.host._native_config_cancel_owner, _stack_names(player.vm.call_stack)
		]
	if not values is Array or values.size() < original_values.size():
		return "The original character settings array must be available after close"
	for index in original_values.size():
		if CsxVMClass.is_truthy(values[index]) == original_values[index]:
			return "Original CSX did not commit voice switch %s after modal dismissal" % controls[index].btn_id
	print("VOICE_DETAILS_MODAL pointer_clicks=9/9 native_commit=9/9 parent_thawed=true transparent_skin=true")
	return ""


func _projected_button(player: Variant, sprite: CsxHostClass.HostSprite) -> TextureButton:
	if sprite == null:
		return null
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id(), null)
	return wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null


func _pointer_click(button: Control) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = button.get_global_rect().get_center()
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)


func _has_transparent_skin_corner(player: Variant, sprite: CsxHostClass.HostSprite) -> bool:
	if sprite.image == null or sprite.image.get_pixel(0, 0).a > 0.001:
		return false
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id(), null)
	var back: ColorRect = wrapper.get_node_or_null("NativeBackColor") as ColorRect if wrapper != null else null
	return back != null and not back.visible


func _send_escape_tap() -> void:
	var press := InputEventKey.new()
	press.keycode = KEY_ESCAPE
	press.pressed = true
	root.push_input(press)
	var release := press.duplicate() as InputEventKey
	release.pressed = false
	root.push_input(release)


func _find_button(sprites: Array, button_id: String) -> CsxHostClass.HostSprite:
	for sprite: Variant in sprites:
		if sprite is CsxHostClass.HostSprite:
			if sprite.is_button and sprite.btn_id == button_id:
				return sprite
			var nested := _find_button(sprite.children, button_id)
			if nested != null:
				return nested
	return null

func _find_form_page(sprites: Array, page_id: String) -> CsxHostClass.HostSprite:
	for sprite: Variant in sprites:
		if sprite is CsxHostClass.HostSprite:
			if str(sprite.fields.get("form_page_id", "")) == page_id:
				return sprite
			var nested := _find_form_page(sprite.children, page_id)
			if nested != null:
				return nested
	return null

func _find_form_item(sprites: Array, item_id: String) -> CsxHostClass.HostSprite:
	for sprite: Variant in sprites:
		if sprite is CsxHostClass.HostSprite:
			if str(sprite.fields.get("form_item_id", "")) == item_id:
				return sprite
			var nested := _find_form_item(sprite.children, item_id)
			if nested != null:
				return nested
	return null

func _stack_has(stack: Array, function_name: String) -> bool:
	for frame: Variant in stack:
		if frame.name == function_name:
			return true
	return false

func _stack_names(stack: Array) -> String:
	var names: PackedStringArray = []
	for frame: Variant in stack:
		names.append(str(frame.name))
	return " > ".join(names)

func _hash_original_inputs(game_dir: String) -> Dictionary:
	var paths := [
		game_dir.path_join("system/yosuga.csx"),
		game_dir.path_join("data1.noa"),
		game_dir.path_join("sound.noa"),
		game_dir.path_join("system/title.noa"),
		game_dir.path_join("system/frame.noa"),
		game_dir.path_join("system/option.noa"),
	]
	var hashes: Dictionary = {}
	for path: String in paths:
		if not FileAccess.file_exists(path):
			return {}
		hashes[path] = FileAccess.get_sha256(path)
	return hashes

func _original_inputs_unchanged(hashes: Dictionary) -> bool:
	for path: String in hashes.keys():
		if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != hashes[path]:
			return false
	return true

func _fail_after_cleanup(player: Node, save_dir: String, hashes: Dictionary, message: String) -> void:
	await _cleanup(player, save_dir)
	if not hashes.is_empty() and not _original_inputs_unchanged(hashes):
		message += " (original input hash mismatch after cleanup)"
	_fail(message)

func _cleanup(player: Node, save_dir: String) -> void:
	if is_instance_valid(player):
		if player.has_method("_shutdown_runtime_session"):
			player.call("_shutdown_runtime_session")
		player.free()
		await process_frame
		await create_timer(0.25).timeout
	TestSupport.remove_test_saves(save_dir)

func _fail(message: String) -> void:
	printerr("FAIL ", message)
	quit(1)

func _has_replacement_settings(player: Node) -> bool:
	return player.find_child("ConfigModal", true, false) != null or player.find_child("VoiceDetailsPanel", true, false) != null
