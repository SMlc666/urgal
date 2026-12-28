extends SceneTree

const CpuText = preload("res://engines/entis_gls/generated/scripts/native_window_text_readback.gd")
const CommandOutput = preload("res://engines/entis_gls/generated/scripts/host_window_command_output.gd")
const CpuBitmap = preload("res://engines/entis_gls/generated/scripts/native_bitmap_compositor.gd")
const CsxVMReader = preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const CsxHostClass = preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
## Drive one authored title action; the hosted player attests the scene boundaries.
const CHOOSER := preload("res://scenes/urgal_main.tscn")
const OwnedWire := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")

func _initialize() -> void:
	call_deferred("_run")

func _finish(host: UrgalLauncher, status: int) -> void:
	host.stop_game()
	quit(status)

static func _find_controls(player: Variant, sprites: Array, id: String, out: Array[TextureButton]) -> void:
	for sprite: Variant in sprites:
		if sprite.is_button and sprite.btn_id == id and player._can_deliver_native_sprite_input(sprite):
			var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control
			var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null
			if button != null and button.is_visible_in_tree() and not button.disabled:
				out.append(button)
		_find_controls(player, sprite.children, id, out)

# Opt-in port exploration only. Keep the ordinary authored driver below.
# A snapshot names only the controls supported by this exact profile.
const TITLE_DISCOVERY := {"config": "ID_CONFIG", "continue": "ID_CONTINUE"}
const CHANNEL_PREFIX := "ENTIS_TITLE_CHANNEL_V1 "
const CHANNEL_CODES := {"C": "config", "L": "continue"}
const TITLE_OBSERVATION_PROGRESS := {
	"port_title_wait_unverified": 0,
	"port_title_poll_unverified": 1,
	"port_title_return_unverified": 2,
	"port_title_owner_unverified": 3,
	"port_title_targets_unavailable": 4,
	"port_title_projection_unverified": 5,
}


static func _title_modal_identity(vm: Variant) -> Variant:
	var modal: Variant = vm.front_native_modal_frame()
	if modal == null:
		return 0
	# A nested Title may own its own attached CreateFormPage. The runtime
	# already restricts those controls to that front frame's live surfaces.
	# Another front frame, even the immediate poll, is not Title's form.
	return modal.get_instance_id() if modal == vm.call_stack[-2] else null


static func _title_controls(story: bool) -> Dictionary:
	return TITLE_DISCOVERY.merged({"new_game": "ID_START"}) if story else TITLE_DISCOVERY


static func observe_title_actions(player: Variant, story := false, admit_disjoint := false) -> Dictionary:
	var snapshot := _title_action_snapshot(player, -1, story, admit_disjoint)
	return {} if snapshot.has("reason") else snapshot


static func _title_button_bounds(button: TextureButton) -> Rect2:
	return button.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, button.size)


static func _title_action_snapshot(player: Variant, expected_return := -1, story := false,
		admit_disjoint := false) -> Dictionary:
	if not is_instance_valid(player) or not player.is_running or not player.is_title_mode \
			or player.runtime_shutdown or player._presentation_held or not player.is_visible_in_tree():
		return _title_refusal("port_title_poll_unverified")
	var vm: Variant = player.vm
	if vm == null or vm.is_halted or vm.call_stack.size() < 2 \
			or vm.call_stack[-2].name != "Title" or vm.call_stack[-1].name != "GetCommand":
		return _title_refusal("port_title_poll_unverified")
	var poll: Variant = vm.call_stack[-1]
	if expected_return != -1 and poll.return_ip != expected_return:
		return _title_refusal("port_title_return_unverified")
	var modal: Variant = _title_modal_identity(vm)
	var window: Variant = vm.native_ui_host_window()
	if modal == null or window == null or not player._native_window_ready_for_input(window) \
			or player.host.pending_command_count() != 0 \
			or player.host.is_native_command_dispatch_pending(window.get_instance_id()):
		return _title_refusal("port_title_owner_unverified")
	var targets := {}
	var blocked := {}
	var admitted := _title_controls(story)
	for name: String in admitted:
		var controls: Array[TextureButton] = []
		_find_controls(player, window.root_sprites, admitted[name], controls)
		if controls.size() > 1:
			if not admit_disjoint:
				return _title_refusal("port_title_projection_unverified")
			# Quarantine this alias, not unrelated receivers. Only keep a
			# sibling whose full projected hit bounds are disjoint.
			for button: TextureButton in controls:
				var bounds := _title_button_bounds(button)
				if not bounds.is_finite() or not bounds.has_area():
					return _title_refusal("port_title_projection_unverified")
				blocked[button.get_instance_id()] = bounds
			continue
		if controls.is_empty():
			continue
		var button := controls[0]
		var sprite_ref := button.get("sprite_ref") as WeakRef
		var sprite: Variant = sprite_ref.get_ref() if sprite_ref != null else null
		if sprite == null or sprite.get_root_window() != window:
			return _title_refusal("port_title_projection_unverified")
		var point := button.get_global_rect().get_center()
		if not button.get_global_rect().has_area() or not player.get_viewport().get_visible_rect().has_point(point):
			return _title_refusal("port_title_projection_unverified")
		var local := button.get_global_transform_with_canvas().affine_inverse() * point
		if not button.has_method("_has_point") or not bool(button.call("_has_point", local)):
			return _title_refusal("port_title_projection_unverified")
		targets[name] = [button.get_instance_id(), sprite.get_instance_id(), point]
	if not blocked.is_empty():
		for name: String in targets.keys():
			var button := instance_from_id(targets[name][0]) as TextureButton
			if button == null:
				return _title_refusal("port_title_projection_unverified")
			var bounds := _title_button_bounds(button)
			if not bounds.is_finite() or not bounds.has_area():
				return _title_refusal("port_title_projection_unverified")
			for ambiguous: Rect2 in blocked.values():
				if bounds.intersects(ambiguous, true):
					targets.erase(name)
					break
	if targets.is_empty():
		return _title_refusal("port_title_targets_unavailable" if blocked.is_empty() else "port_title_projection_unverified")
	var snapshot := {
		"owner": [player.get_instance_id(), vm.get_instance_id(), window.get_instance_id(),
			player.host.current_command_scope(), poll.get_instance_id(), vm.ip, window.redraw_revision,
			Engine.get_process_frames(), modal, poll.return_ip],
		"targets": targets, "spent": false,
	}
	if not blocked.is_empty():
		snapshot["blocked"] = blocked
	return snapshot


# This receipt proves queuing, NOT VM consumption. The live typed CSX output
# and a fresh independently ready destination must still be observed.
static func submit_title_action(player: Variant, offer: Dictionary, name: String, story := false,
		admit_disjoint := false) -> Dictionary:
	if offer.get("spent") != false or not offer.get("owner") is Array or not offer.get("targets") is Dictionary:
		return {}
	offer.spent = true
	var live := observe_title_actions(player, story, admit_disjoint)
	if live.is_empty() or live.owner != offer.owner or live.targets != offer.targets \
			or live.get("blocked", {}) != offer.get("blocked", {}) or not live.targets.has(name):
		return {}
	var target: Array = live.targets[name]
	var viewport: Viewport = player.get_viewport()
	var hover := InputEventMouseMotion.new()
	hover.position = target[2]
	viewport.push_input(hover, true)
	var hovered := viewport.gui_get_hovered_control()
	if hovered == null or hovered.get_instance_id() != target[0]:
		return {}
	var after_hover := observe_title_actions(player, story, admit_disjoint)
	if after_hover != live:
		return {}
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = target[2]
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		viewport.push_input(e, true)
	var command: Dictionary = player.host.peek_command_for_window(live.owner[2])
	if player.host.pending_command_count() != 1 or command.get("id") != _title_controls(story).get(name) \
			or command.get("source_sprite_id") != target[1] or command.get("notification") != 0:
		return {}
	return {"name": name}


# The queue sequence makes a copied WndSpriteCmd attributable to this one
# viewport gesture, not another identical ID or a later command generation.
static func watch_title_receipt(player: Variant, offer: Dictionary, selected: String, story := false) -> Dictionary:
	if offer.get("spent") != true or not offer.get("targets") is Dictionary or not offer.targets.has(selected) \
			or not offer.get("owner") is Array or offer.owner.size() != 10 or not is_instance_valid(player):
		return {}
	var vm: Variant = player.vm
	var command_host: Variant = player.host
	if vm == null or command_host == null or vm.call_stack.size() < 2 \
			or player.get_instance_id() != offer.owner[0] or vm.get_instance_id() != offer.owner[1] \
			or command_host.current_command_scope() != offer.owner[3] \
			or vm.call_stack[-1].get_instance_id() != offer.owner[4] or vm.call_stack[-1].return_ip != offer.owner[9] \
			or _title_modal_identity(vm) != offer.owner[8]:
		return {}
	var window_id: int = offer.owner[2]
	var window: Variant = vm.native_ui_host_window()
	if window == null or window.get_instance_id() != window_id:
		return {}
	var scope: int = offer.owner[3]
	var source: int = offer.targets[selected][1]
	var queued: Dictionary = command_host.peek_command_for_window(window_id)
	if command_host.pending_command_count() != 1 or queued.get("window_id") != window_id \
			or queued.get("scope_generation") != scope or queued.get("source_sprite_id") != source \
			or queued.get("id") != _title_controls(story).get(selected) or queued.get("notification") != 0 \
			or not queued.get("full_id") is String or not queued.get("parameter") is int \
			or not queued.get("sequence") is int or queued.sequence <= 0:
		return {}
	var sequence: int = queued.sequence
	var title: int = vm.call_stack[-2].get_instance_id()
	var continuation: int = offer.owner[9]
	var modal: int = offer.owner[8]
	var state := {"seen": 0, "name": "", "reason": "port_consume_not_observed"}
	var listener := func(owner: int, seq: int, sprite: int, output: Object) -> void:
		state.seen += 1
		state.name = ""
		if state.seen != 1:
			state.reason = "port_consume_duplicate"
			return
		if owner != window_id or seq != sequence or sprite != source:
			state.reason = "port_consume_command_unverified"
			return
		if not is_instance_valid(player) or not player.is_running or player.vm != vm \
				or player.host != command_host or command_host.current_command_scope() != scope \
				or vm.native_ui_host_window() != window \
				or vm.call_stack.size() < 2 or vm.call_stack[-2].get_instance_id() != title \
				or vm.call_stack[-1].name != "GetCommand" or vm.call_stack[-1].return_ip != continuation \
				or _title_modal_identity(vm) != modal:
			state.reason = "port_consume_context_unverified"
			return
		var record := output as CsxHostClass.HostWndSpriteCmd
		if record == null or record.host != command_host or not _matches_title_command_fields(record.fields, queued):
			state.reason = "port_consume_output_unverified"
			return
		state.name = selected
		state.reason = ""
	return {"listener": listener, "state": state}


static func _matches_title_command_fields(fields: Dictionary, queued: Dictionary) -> bool:
	return fields.get("strID") is String and fields.strID == queued.id \
		and fields.get("strFullID") is String and fields.strFullID == queued.full_id \
		and fields.get("nNotification") is int and fields.nNotification == queued.notification \
		and fields.get("nParameter") is int and fields.nParameter == queued.parameter


static func seal_title_action(tracked: Dictionary, scene: String) -> Dictionary:
	if scene not in ["config", "load"] or tracked.state.seen != 1 or not TITLE_DISCOVERY.has(tracked.state.name):
		return {}
	return {"kind": "action", "accepted": tracked.state.name, "scene": scene}


static func _title_refusal(reason: String) -> Dictionary:
	return {"kind": "refused", "reason": reason}


static func _unsettled_title_action(tracked: Dictionary, selected: String) -> Dictionary:
	if tracked.state.seen != 1 or tracked.state.name != selected:
		return _title_refusal(tracked.state.reason)
	return _title_refusal("port_ready_unverified")


# Internal, one-frame successor catalog. This is not a transport action list:
# the alias is a local WndSpriteCmd key, not a cross-engine semantic name.
const MODAL_CATALOG_SPRITE_LIMIT := 2048
const MODAL_CATALOG_ALIAS_LIMIT := 128


static func _is_config_poll(player: Variant, vm: CsxVMReader) -> bool:
	return vm.call_stack.size() >= 2 and vm.call_stack[-2].name == "ConfigWindow::run" \
		and vm.call_stack[-1].name == "GetCommand" and vm.call_stack[-1].return_ip == player.YOSUGA_CONFIG_POLL_RETURN


static func _title_successor_scene(player: Variant, vm: CsxVMReader) -> String:
	if player._runtime_trace_config and _is_config_poll(player, vm):
		return "config"
	if player._runtime_trace_continue_load and player._is_continue_load_poll(vm.call_stack):
		return "load"
	return ""


static func _modal_catalog_owner(player: Variant, scene: String) -> Array:
	if not is_instance_valid(player) or not player.is_running or not player.is_title_mode \
			or not player._runtime_trace_title or player.runtime_shutdown or player._presentation_held \
			or player._native_input_suspended or player._native_pointer_commit_canceled or not player.is_visible_in_tree() \
			or player._font_settings_screen != null or player._android_import_screen != null:
		return []
	var vm := player.vm as CsxVMReader
	var host := player.host as CsxHostClass
	if vm == null or host == null or vm.host != host or vm.is_halted or vm.is_synchronous_call \
			or vm.call_stack.size() < 3 or scene.is_empty() or _title_successor_scene(player, vm) != scene \
			or host.runtime_shutdown or host.pending_command_count() != 0 or host.has_pending_platform_input() \
			or host.has_pending_scoped_input_press() or host.is_native_command_dispatch_pending() \
			or player._pending_scroll_projection() != null or player.get_viewport().gui_is_dragging():
		return []
	var modal := vm.call_stack[-2]
	var window := vm.native_ui_host_window()
	if window == null or window.host != host or vm.front_native_modal_frame() != modal \
			or not player._native_window_ready_for_input(window) \
			or player._projected_redraw_window_id != window.get_instance_id() \
			or player._projected_redraw_window_revision != window.redraw_revision \
			or player._projected_redraw_host_revision != host.runtime_redraw_revision:
		return []
	return [scene, player.get_instance_id(), vm.get_instance_id(), host.get_instance_id(), window.get_instance_id(),
		modal.get_instance_id(), vm.call_stack[-1].get_instance_id(), host.current_command_scope(), vm.ip,
		window.redraw_revision, host.runtime_redraw_revision, Engine.get_process_frames()]


static func arm_modal_catalog(player: Variant, scene: String) -> Dictionary:
	var owner := _modal_catalog_owner(player, scene)
	return {} if owner.is_empty() else {"scene": scene, "owner": owner, "spent": false}


static func read_modal_catalog(player: Variant, lease: Dictionary) -> Dictionary:
	if lease.get("spent") != false:
		return {}
	lease.spent = true # Never reuse a stale or ambiguous snapshot.
	if not lease.get("scene") is String or not lease.get("owner") is Array:
		return {}
	var scene: String = lease.scene
	var owner := _modal_catalog_owner(player, scene)
	if owner.is_empty() or owner != lease.owner:
		return {}
	var vm := player.vm as CsxVMReader
	var window := vm.native_ui_host_window()
	var catalog := modal_control_targets(player, window, vm.native_modal_surfaces(vm.call_stack[-2]))
	if catalog.is_empty():
		return {}
	var aliases: Array[Array] = []
	for row: Dictionary in catalog.rows:
		if row.target.is_empty():
			continue
		if row.leaf.length() > 96 or row.full.length() > 96:
			return {}
		var alias := [row.leaf, row.full]
		if aliases.has(alias) or aliases.size() >= MODAL_CATALOG_ALIAS_LIMIT:
			return {}
		aliases.append(alias)
	if aliases.is_empty() or _modal_catalog_owner(player, scene) != owner:
		return {}
	aliases.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1] if a[0] == b[0] else a[0] < b[0])
	return {"scene": scene, "commands": aliases}


# Read the actual owned modal's visible enabled authored controls. Retain
# eligible-but-unprojectable rows so a duplicate technical leaf cannot be
# turned into an arbitrary gesture. The existing legacy catalog projects
# only qualified targets; the independent named explorer uses the same read.
static func modal_control_targets(player: Variant, window: CsxHostClass.HostWindow, surfaces: Array, path_identity := false) -> Dictionary:
	var pending := surfaces.duplicate()
	var seen := {}
	var rows: Array[Dictionary] = []
	while not pending.is_empty():
		var sprite := pending.pop_back() as CsxHostClass.HostSprite
		if sprite == null or sprite.get_root_window() != window or seen.size() >= MODAL_CATALOG_SPRITE_LIMIT:
			return {}
		var id := sprite.get_instance_id()
		if seen.has(id):
			continue
		seen[id] = true
		if pending.size() + sprite.children.size() > MODAL_CATALOG_SPRITE_LIMIT:
			return {}
		pending.append_array(sprite.children)
		if not sprite.is_button or sprite.btn_id.is_empty() or not sprite.is_effectively_input_enabled():
			continue
		var deliverable: bool = sprite._allows_sprite_hit() and player._can_deliver_native_sprite_input(sprite)
		if not path_identity and not deliverable:
			continue
		var row := {"leaf": sprite.btn_id, "full": sprite.full_btn_id, "target": []}
		if path_identity:
			# This read is independent of legacy command metadata. Unknown
			# or duplicated attached paths cannot become pointer offers.
			row.path = CommandOutput.sprite_command_ids(sprite).get("full_id", "")
		rows.append(row)
		# The path-aware catalog retains an eligible duplicate even when
		# only the sibling has a projectable ordinary pointer location.
		if not deliverable:
			continue
		var wrapper: Variant = player.host_sprite_controls.get(id)
		if not is_instance_valid(wrapper) or not wrapper is Control or not player.is_ancestor_of(wrapper):
			continue
		var button := wrapper.get_node_or_null("NativeButton") as TextureButton
		if button == null or not button.is_visible_in_tree() or button.disabled \
				or button.mouse_filter == Control.MOUSE_FILTER_IGNORE or not _modal_button_has_sample(button):
			continue
		var sprite_ref := button.get("sprite_ref") as WeakRef
		if sprite_ref == null or sprite_ref.get_ref() != sprite:
			return {}
		var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
		row.target = [button.get_instance_id(), id, point]
	return {"rows": rows}


# Conservative on-screen interior sample, not proof of actual GUI picking.
# Consult the projection's own shape and every clipped ancestor; send no hover.
static func _modal_button_has_sample(button: TextureButton) -> bool:
	var center := button.size * 0.5
	return button.has_method("_has_point") and bool(button.call("_has_point", center)) and _projected_sample(button, center)


static func _projected_sample(control: Control, local: Vector2) -> bool:
	var transform := control.get_global_transform_with_canvas()
	if not control.size.is_finite() or not Rect2(Vector2.ZERO, control.size).has_point(local) \
			or not transform.is_finite() or is_zero_approx(transform.determinant()):
		return false
	var point := transform * local
	var viewport := control.get_viewport()
	if not point.is_finite() or not viewport.get_visible_rect().has_point(point):
		return false
	var parent := control.get_parent()
	while parent != null and parent != viewport:
		var clipper := parent as Control
		if clipper != null and clipper.clip_contents:
			var clip := clipper.get_global_transform_with_canvas()
			if not clip.is_finite() or is_zero_approx(clip.determinant()) \
					or not Rect2(Vector2.ZERO, clipper.size).has_point(clip.affine_inverse() * point):
				return false
		parent = parent.get_parent()
	return parent == viewport


func _authored_title_channel(args: PackedStringArray) -> void:
	if args.size() != 2 or args[0].length() != 32 or not args[1].is_absolute_path():
		quit(2)
		return
	var nonce := args[0]
	for byte: int in nonce.to_ascii_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			quit(2)
			return
	# A standalone DLL smoke and editor import are not proof that this
	# particular hosted Godot child loaded the staged extension.
	if not ClassDB.class_exists("YzkCodec"):
		_flush_title_result(nonce, _title_refusal("port_codec_not_loaded"))
		return
	root.size = Vector2i(1280, 800)
	var host := CHOOSER.instantiate() as UrgalLauncher
	root.add_child(host)
	var result := {}
	var refusal := "port_game_boot_unverified"
	if host.boot_game_dir(args[1]).ok and host.active_patches.is_empty():
		refusal = "port_title_wait_unverified"
		var player: Variant = host.active_player
		var deadline := Time.get_ticks_msec() + 45_000
		while Time.get_ticks_msec() < deadline:
			await process_frame
			if not is_instance_valid(player) or host.active_player != player or not player.is_running:
				break
			if not player._runtime_trace_title or player._runtime_trace_config or player._runtime_trace_continue_load:
				continue
			var offer := _title_action_snapshot(player, player.YOSUGA_TITLE_POLL_RETURN)
			if offer.has("reason"):
				# Keep the deepest qualified refusal; never reuse an offer
				# or override this evidence with a later transient frame.
				if TITLE_OBSERVATION_PROGRESS[offer.reason] > TITLE_OBSERVATION_PROGRESS[refusal]:
					refusal = offer.reason
				continue
			print(CHANNEL_PREFIX + JSON.stringify({"kind": "offer", "nonce": nonce, "enabled": offer.targets.keys()}))
			# Park the exact projection until the owned parent chooses an offered action.
			var code := OwnedWire.read_single_request(OS.read_buffer_from_stdin, nonce, CHANNEL_CODES)
			if code == "X":
				result = {"kind": "closed"}
			elif CHANNEL_CODES.has(code):
				result = await _authored_title_action(host, player, offer, CHANNEL_CODES[code])
			else:
				refusal = "port_request_unverified"
			break
	host.stop_game()
	if host.active_engine != null or host.active_player != null:
		result = _title_refusal("port_game_close_unverified")
	_flush_title_result(nonce, _title_refusal(refusal) if result.is_empty() else result)


func _flush_title_result(nonce: String, result: Dictionary) -> void:
	result["nonce"] = nonce
	print(CHANNEL_PREFIX + JSON.stringify(result))
	quit(2 if result.kind == "refused" else 0)


static func _authored_title_action(host: UrgalLauncher, player: Variant, offer: Dictionary, selected: String) -> Dictionary:
	if submit_title_action(player, offer, selected).get("name") != selected:
		return _title_refusal("port_action_unverified")
	var tracked := watch_title_receipt(player, offer, selected)
	if tracked.is_empty():
		return _title_refusal("port_consume_arm_unverified")
	var signal_: Signal = player.host.native_command_consumed
	if signal_.connect(tracked.listener) != OK:
		return _title_refusal("port_consume_arm_unverified")
	var frame_tick := host.get_tree().process_frame
	var deadline := Time.get_ticks_msec() + 20_000
	var result := {}
	while Time.get_ticks_msec() < deadline:
		await frame_tick
		if not is_instance_valid(player) or host.active_player != player or not player.is_running \
				or tracked.state.seen > 1 or (tracked.state.seen == 1 and tracked.state.name.is_empty()):
			break
		if tracked.state.seen != 1 or player._presentation_held \
				or player._runtime_trace_config == player._runtime_trace_continue_load:
			continue
		# Completion is a previously unobserved, published VM checkpoint and
		# that same live modal. It is not inferred from the accepted ID.
		var vm: Variant = player.vm
		var window: Variant = vm.native_ui_host_window()
		if window == null or not player._native_window_ready_for_input(window) or vm.call_stack.size() < 3 \
				or vm.front_native_modal_frame() != vm.call_stack[-2] \
				or player.host.pending_command_count() != 0 or player.host.is_native_command_dispatch_pending():
			continue
		var scene := _title_successor_scene(player, vm)
		if not scene.is_empty():
			result = seal_title_action(tracked, scene)
			if not result.is_empty():
				# Same published ready tick; local aliases never leave this child.
				var catalog := read_modal_catalog(player, arm_modal_catalog(player, scene))
				result["successor_catalog"] = "unverified" if catalog.is_empty() else "observed"
			break
	if not signal_.is_null() and signal_.is_connected(tracked.listener):
		signal_.disconnect(tracked.listener)
	return _unsettled_title_action(tracked, selected) if result.is_empty() else result


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--entis-authored-title-channel-v1":
		await _authored_title_channel(args.slice(1))
		return
	if args.is_empty() or args.size() > 2 or args[0].is_empty() \
			or (args.size() == 2 and args[1] not in ["--return", "--new-game", "--first-dialogue", "--continue"]):
		quit(2)
		return
	root.size = Vector2i(1280, 800)
	var host := CHOOSER.instantiate() as UrgalLauncher
	root.add_child(host)
	if not host.boot_game_dir(args[0]).ok:
		_finish(host, 2)
		return
	var player: Variant = host.active_player
	var return_to_title := args.size() == 2 and args[1] == "--return"
	var first_dialogue := args.size() == 2 and args[1] == "--first-dialogue"
	var new_game := first_dialogue or (args.size() == 2 and args[1] == "--new-game")
	var continue_load := args.size() == 2 and args[1] == "--continue"
	var control_id := "ID_START" if new_game else ("ID_CONTINUE" if continue_load else "ID_CONFIG")
	var deadline := Time.get_ticks_msec() + 45_000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(player) or host.active_player != player or not player.is_running:
			break
		if not player._runtime_trace_title:
			continue
		# No skip, repeat, direct command injection, or previously queued action.
		var window: Variant = player.vm.native_ui_host_window()
		if window == null or not player._native_window_ready_for_input(window) or player.host.pending_command_count() != 0:
			break
		var buttons: Array[TextureButton] = []
		_find_controls(player, window.root_sprites, control_id, buttons)
		if buttons.size() > 1:
			break
		if buttons.is_empty():
			continue
		var position := buttons[0].get_global_rect().get_center()
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = position
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			root.push_input(event, true)
		if player.host.pending_command_count() != 1:
			break
		var finish_before := Time.get_ticks_msec() + 20_000
		while Time.get_ticks_msec() < finish_before:
			await process_frame
			if not is_instance_valid(player) or host.active_player != player or not player.is_running:
				break
			if new_game:
				if player._runtime_trace_story and (not first_dialogue or player._runtime_trace_dialogue):
					if first_dialogue:
						print("ENTIS_PORT_FIRST_PAGE_CPU=", first_page_cpu(player))
					_finish(host, 0)
					return
				continue
			if continue_load:
				if player._runtime_trace_continue_load:
					_finish(host, 0)
					return
				continue
			if player._runtime_trace_config:
				if return_to_title:
					await _return_title(host, player)
				else:
					_finish(host, 0)
				return
		break
	_finish(host, 2)


# At the existing logical wait, inspect just the same body's CPU text layer.
# Do not alter the logical trace or sample a later page if the owner changed.
static func first_page_cpu(player: Variant) -> String:
	if not player._runtime_trace_dialogue:
		return "unverified"
	var owner: Array = player._first_dialogue_owner()
	if owner.size() != 7 or player._dialogue_owner.size() != owner.size():
		return "unverified"
	for index in owner.size():
		if player._dialogue_owner[index].get_ref() != owner[index]:
			return "unverified"
	var sprite: Variant = owner[6]
	var window: Variant = player.vm.native_ui_host_window()
	if window == null or sprite.get_root_window() != window or sprite.message_pending \
			or sprite.message_paint_revision != player._dialogue_paint or not sprite.message_retained_runs.is_empty():
		return "unverified"
	var parent: Variant = sprite.parent_sprite if sprite.parent_sprite != null else window
	var layer: CpuBitmap.Layer = window._describe_window_readback_layer(sprite, parent, CpuText.Budget.new())
	if layer == null or not layer.visible or layer.transparency >= 256 \
			or (layer.omitted_features & CpuBitmap.Omission.TEXT) != 0:
		return "unverified"
	var bitmap := layer.text_bitmap
	if bitmap == null:
		return "unverified"
	return "ink_present" if bitmap.get_used_rect().has_area() else "no_ink"


func _return_title(host: UrgalLauncher, player: Variant) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.physical_keycode = KEY_ESCAPE
	key.pressed = true
	var modal: Variant
	var ready := false
	var ready_deadline := Time.get_ticks_msec() + 12_000
	while Time.get_ticks_msec() < ready_deadline:
		if not is_instance_valid(player) or host.active_player != player or not player.is_running \
				or player._runtime_trace_title_return:
			break
		var window: Variant = player.vm.native_ui_host_window()
		modal = player.vm.front_native_modal_frame()
		if window != null and player._native_window_ready_for_input(window) and modal != null \
				and modal.name == "ConfigWindow::run" and modal.authored_input_filter_ref != null \
				and player.host.pending_command_count() == 0:
			var filter = modal.authored_input_filter_ref.get_ref()
			if filter != null and filter.authored_button_index_for_press(key) >= 0:
				ready = true
				break
		await process_frame
	if not ready:
		_finish(host, 2)
		return
	root.push_input(key, true)
	var up := key.duplicate() as InputEventKey
	up.pressed = false
	root.push_input(up, true)
	# The actual input path must submit cancellation for this modal, not
	# merely discover that some other code closed the page.
	if player._native_cancel_visual_frame == null or player._native_cancel_visual_frame.get_ref() != modal:
		_finish(host, 2)
		return
	var deadline := Time.get_ticks_msec() + 20_000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(player) or host.active_player != player or not player.is_running:
			break
		if player._runtime_trace_title_return:
			_finish(host, 0)
			return
	_finish(host, 2)
