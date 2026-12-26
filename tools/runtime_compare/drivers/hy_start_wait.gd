extends SceneTree
## One normal Start, then one optional advance per authenticated wait.
const SCENE := "a01"
const SCRIPT := 1
const CRC := 0x306b85e3
const IMAGE := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VOICED_INK := preload("res://tools/runtime_compare/drivers/hy_voiced_ink.gd")

# The scoped live port offer is independent of any reference's choices.
# Addresses, positions and owner identities never leave the adapter.
static func observe_title_actions(host: UrgalLauncher, album := false, system_menus := false, ranking := false) -> Dictionary:
	var player := host.active_player as KogadoHyMainPlayer
	var owner := _title_owner(host, player)
	if owner.is_empty() or not player.title_pressed.is_empty():
		return {}
	var fb := player.framebuffer
	var box := fb.get_global_rect()
	var size := Vector2(fb.logical_size)
	var scale := minf(box.size.x / size.x, box.size.y / size.y)
	if scale <= 0.0:
		return {}
	var targets := {}
	var names := ["start", "free_play"]
	if album and player.extra_ui_renderer.uses_authored_form("TAlbumMenu"):
		names.append("album")
	if system_menus:
		var ui := player.system_ui_renderer
		if ui.config_layout.uses_authored_form:
			names.append("config")
		if ui.save_layout.uses_authored_form and player.surface_renderer.load_surface("SR/SaveLoadScreen") != null:
			names.append("load")
	if ranking and player.extra_ui_renderer.ranking.authored:
		names.append("ranking")
	for name: String in names:
		if not player.surface_renderer.has_touch_title_action(name, "", true):
			continue
		var logical := player.surface_renderer.title_rect(name).get_center()
		var position := box.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - size * 0.5) * scale
		if not player.get_viewport().get_visible_rect().has_point(position) or fb.screen_to_logical(position) != logical:
			return {}
		targets[name] = [logical, position]
	return {"owner": owner, "targets": targets, "spent": false}


static func _title_owner(host: UrgalLauncher, player: KogadoHyMainPlayer) -> Array:
	if (not is_instance_valid(player) or host.active_player != player or host.active_engine != player.engine
			or not player.is_visible_in_tree() or not player.can_process() or not player._forms._focused
			or player._page_wipe.active() or not player.title_modal.is_empty() or player._actions.title_exit_sent
			or not player.is_title_boot_ready() or not player.surface_renderer.has_authored_title_layer("")):
		return []
	return [player.get_instance_id(), player.engine.vm.get_instance_id(), player.framebuffer.get_instance_id(),
		player.surface_renderer._title_layer("").get_instance_id(), Engine.get_process_frames()]


# One ordinary viewport gesture. The receipt is emitted by HyFormInput after
# its real matched release called HyFormActions, independently of the canvas.
static func submit_title_action(host: UrgalLauncher, offer: Dictionary, name: String, album := false, system_menus := false, identity := "") -> Dictionary:
	if offer.get("spent") != false or not offer.get("owner") is Array or not offer.get("targets") is Dictionary:
		return {}
	offer.spent = true
	var player := host.active_player as KogadoHyMainPlayer
	var live := observe_title_actions(host, album, system_menus, not identity.is_empty())
	if live.is_empty() or live.owner != offer.owner or live.targets != offer.targets or not live.targets.has(name):
		return {}
	var viewport := player.get_viewport()
	var fb := player.framebuffer
	var point: Vector2 = live.targets[name][1]
	var move := InputEventMouseMotion.new()
	move.position = point
	viewport.push_input(move, true)
	var hover_offer := observe_title_actions(host, album, system_menus, not identity.is_empty())
	if hover_offer.is_empty() or hover_offer.owner != live.owner or hover_offer.targets != live.targets \
			or viewport.gui_get_hovered_control() != fb or player.title_hovered != name:
		return {}
	var accepted: Array[Array] = []
	var witness := func(action: String, ok: bool) -> void: accepted.append([action, ok])
	var forms := player._forms
	forms.title_pointer_dispatched.connect(witness)
	_title_button(viewport, point, true)
	var component_tree := player.surface_renderer._title_layer("").tree
	var owned: bool = (_title_owner(host, player) == live.owner and player.title_pressed == name
		and player.surface_renderer.hit_test_title(fb.screen_to_logical(point)) == name and accepted.is_empty()
		and (identity.is_empty() or component_tree.field_identity(component_tree.capture) == identity))
	var canvas := {"scene": -1}
	var submitted := func(_seq: int, _t_us: int, image: Image) -> void:
		if is_instance_valid(player) and image.get_size() == fb.logical_size:
			canvas.scene = player.app_state
	if owned:
		fb.canvas_submitted.connect(submitted)
		_title_button(viewport, point, false)
		fb.canvas_submitted.disconnect(submitted)
	elif _title_owner(host, player) == live.owner:
		_title_button(viewport, point, false, true)
	forms.title_pointer_dispatched.disconnect(witness)
	if not owned or accepted != [[name, true]]:
		return {}
	return {"accepted": name, "scene": _observed_title_branch(host, player, canvas.scene)}


static func _title_button(viewport: Viewport, position: Vector2, pressed: bool, canceled := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = position
	event.pressed = pressed
	event.canceled = canceled
	viewport.push_input(event, true)


# Scope deliberately ends at a fresh, independently observed ready branch.
# A dispatch with an ongoing transition has no settled observation yet.
static func _observed_title_branch(host: UrgalLauncher, player: KogadoHyMainPlayer, submitted_scene: int) -> String:
	if not is_instance_valid(player) or host.active_player != player or host.active_engine != player.engine \
			or submitted_scene != player.app_state or player._page_wipe.active() or not player.title_pressed.is_empty():
		return ""
	var vm := player.engine.vm
	if (player.app_state == player.AppState.AVG and vm != null and vm.waiting_click
			and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE and not player._presented_avg.is_empty()
			and not player.surface_renderer.is_transition_active()):
		return "story_wait"
	if player.app_state == player.AppState.SONG_SELECT and not player.selected_song_code().is_empty():
		var ui := player.extra_ui_renderer
		var play := ui.component_rect("TSongSelectMenu", "BtnPlay")
		if ui.uses_authored_form("TSongSelectMenu") and ui.song_action_enabled("play") \
				and play.has_area() and ui.hit_test_song_select(play.get_center()) == "play":
			return "song_select"
	return ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var game := OS.get_environment("URGAL_PRIVATE_HY_GAME")
	var output := OS.get_environment(UrgalRuntimeTrace.DIRECTORY_ENV)
	var saves := OS.get_environment("URGAL_PRIVATE_HY_SAVES")
	var plan := _wait_plan()
	if game.is_empty() or output.is_empty() or saves.is_empty() or plan.is_empty():
		print("HY_PORT_WAIT=NOT_RUN stage=configuration")
		quit(2)
		return
	root.size = Vector2i(640, 480)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = saves
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		print("HY_PORT_WAIT=NOT_RUN stage=boot")
		quit(2)
		return
	var player := host.active_player as KogadoHyMainPlayer
	await process_frame
	await process_frame
	var start := player.surface_renderer.title_rect("start")
	if (not player.is_title_boot_ready() or not start.has_area()
			or player.surface_renderer.hit_test_title(start.get_center()) != "start"):
		print("HY_PORT_WAIT=NOT_RUN stage=title_start")
		host.stop_game()
		quit(2)
		return
	var box := player.framebuffer.get_global_rect()
	var scale := minf(box.size.x / 640.0, box.size.y / 480.0)
	if scale <= 0:
		print("HY_PORT_WAIT=NOT_RUN stage=viewport")
		host.stop_game()
		quit(2)
		return
	var pos := box.get_center() + (Vector2(start.get_center()) - Vector2(320, 240)) * scale
	_tap(pos)
	if player.app_state == player.AppState.TITLE:
		print("HY_PORT_WAIT=NOT_RUN stage=start_dispatch")
		host.stop_game()
		quit(2)
		return
	var trace := output.path_join(UrgalRuntimeTrace.BASENAME)
	var measure_voiced := plan.size() == 5 and OS.get_environment("URGAL_HY_MEASURE_VOICED_INK") == "1"
	var ink_receipt := {}
	var next := 0
	var deadline := Time.get_ticks_msec() + 55000
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		var ready := _wait_prefix(trace, plan)
		if ready < 0 or ready > next + 1:
			break
		if ready <= next:
			continue
		var vm := player.engine.vm
		var pc := int(plan[next][0])
		var style: String = plan[next][1]
		if (vm == null or vm.current_scene_alias != SCENE or vm.script_id != SCRIPT
				or vm.script_checksum != CRC or vm.authored_image_sha.hex_encode() != IMAGE
				or vm.pc != pc or vm.novel_mode != (style == "novel")
				or not vm.waiting_click or vm.revealing_text or vm.pause_phase != vm.Pause.NONE
				or player.avg_auto_mode or player.avg_skip_mode
				or player.surface_renderer.is_transition_active()):
			break
		if style == "message":
			print("HY_PORT_PACING cell_delay_units=%d user_delay_percent=%d total_chars=%d skip_at_wait=%d" % [
				player._typewriter_interval(), player.config_state.text_speed,
				vm.message_buffer.length(), int(player.avg_skip_mode),
			])
		next += 1
		if next == plan.size():
			if not ink_receipt.is_empty():
				print("HY_PORT_VOICED_CPU_INK lower_us=%d upper_us=%d" % [ink_receipt.lower_us, ink_receipt.upper_us])
			host.stop_game()
			print("HY_PORT_WAIT=OBSERVED start_pairs=1 advance_pairs=%d" % (next - 1))
			quit(0)
			return
		# The longer letter path uses the same background point as the port-only
		# witness. Check actual hit ownership, not merely a screen rectangle.
		var logical := Vector2i(370, 270) if plan.size() == 5 else Vector2i(320, 240)
		if player.surface_renderer.hit_test_avg(logical, player.build_avg_render_state()).get("type") != "advance":
			break
		var cursor := player.framebuffer.get_global_rect().get_center() + (Vector2(logical) - Vector2(320, 240)) * scale
		if measure_voiced and pc == 230:
			var witness := await VOICED_INK.observe(self, player, func(mark: Callable) -> void: _tap(cursor, mark))
			if not witness.clicked:
				break
			if witness.has("lower_us"):
				ink_receipt = witness
		else:
			_tap(cursor)
		deadline = Time.get_ticks_msec() + 22000
	host.stop_game()
	print("HY_PORT_WAIT=NOT_RUN stage=settled_wait")
	quit(2)


func _wait_plan() -> Array:
	var encoded := OS.get_environment("URGAL_HY_WAIT_ROUTE")
	if encoded.is_empty():
		# Retain the original standalone driver entry, not used by the paired run.
		return [[134, "novel"], [174, "message"]] if OS.get_environment("URGAL_HY_ADVANCE_ONCE") == "1" else [[134, "novel"]]
	var plan: Variant = JSON.parse_string(encoded)
	if not plan is Array or plan.size() not in [1, 2, 5]:
		return []
	var last := -1
	for stop: Variant in plan:
		if (not stop is Array or stop.size() != 2 or typeof(stop[0]) != TYPE_FLOAT
				or stop[0] != floorf(stop[0]) or stop[0] <= last or stop[0] > 65535
				or stop[1] not in ["novel", "message"]):
			return []
		last = int(stop[0])
	return plan


func _wait_prefix(path: String, plan: Array) -> int:
	if not FileAccess.file_exists(path):
		return 0
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 65536:
		return -1
	var observed := 0
	for line in file.get_as_text().split("\n", false):
		var row: Variant = JSON.parse_string(line)
		if not row is Dictionary:
			return -1
		if row.get("event") != "hy.wait.presented":
			continue
		var fields: Variant = row.get("fields")
		if (observed == plan.size() or not fields is Dictionary
				or fields.get("alias") != SCENE or fields.get("script") != SCRIPT
				or fields.get("image") != IMAGE or fields.get("crc") != CRC
				or fields.get("pc") != plan[observed][0] or fields.get("presentation") != plan[observed][1]):
			return -1
		observed += 1
	return observed


func _tap(pos: Vector2, mark: Callable = Callable()) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pos
	root.push_input(move, true)
	var down := InputEventMouseButton.new()
	down.position = pos
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	if mark.is_valid():
		mark.call()
	root.push_input(down, true)
	var up := InputEventMouseButton.new()
	up.position = pos
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	root.push_input(up, true)
