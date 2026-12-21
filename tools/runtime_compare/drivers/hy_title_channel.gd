extends SceneTree
## Opt-in owned Hy title-entry window; no stock process, bridge or save slot.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const TitleDriver := preload("res://tools/runtime_compare/drivers/hy_start_wait.gd")
const PREFIX := "HY_TITLE_CHANNEL_V1 "
const ACTIONS := {"S": "start", "F": "free_play"}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or args[0] != "--hy-title-channel-v1":
		quit(2)
		return
	var result := await serve(self, args[2], args[1])
	finish(self, args[1], result)


# Godot 4.7 on Windows returns the allocated buffer, not ReadFile's
# actual byte count. Single-byte reads avoid a padded length or a
# fabricated opcode from an unread final byte, on either OS.
static func _read_request(reader: Callable, nonce: String) -> String:
	for expected: int in (nonce + ":").to_ascii_buffer():
		var byte: PackedByteArray = reader.call(1)
		if byte.size() != 1 or byte[0] != expected:
			return ""
	var opcode: PackedByteArray = reader.call(1)
	if opcode.size() != 1:
		return ""
	var extra: PackedByteArray = reader.call(1)
	if not extra.is_empty():
		return ""
	var code := opcode.get_string_from_ascii()
	return code if code == "X" or ACTIONS.has(code) else ""


static func serve(tree: SceneTree, game: String, nonce: String) -> Dictionary:
	if not game.is_absolute_path() or not DirAccess.dir_exists_absolute(game) or nonce.length() != 32:
		return {}
	for byte: int in nonce.to_utf8_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			return {}
	var temp := DirAccess.create_temp("urgal-hy-title-saves")
	if temp == null:
		return {}
	var folder := temp.get_current_dir()
	tree.root.size = Vector2i(640, 480)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder
	tree.root.add_child(host)
	var result := {}
	var saves: UrgalSaveSandbox
	if host.boot_game_dir(game).ok and host.active_patches.is_empty():
		var player := host.active_player as KogadoHyMainPlayer
		if player != null:
			saves = player.saves
			var deadline := Time.get_ticks_msec() + 5000
			while Time.get_ticks_msec() < deadline and is_instance_valid(player) and host.active_player == player:
				await tree.process_frame
				if not is_instance_valid(player) or host.active_player != player:
					break
				var offer := TitleDriver.observe_title_actions(host)
				if offer.is_empty():
					continue
				print(PREFIX + JSON.stringify({"nonce": nonce, "kind": "offer", "enabled": offer.targets.keys()}))
				# Park at this exact frame. Python owns the child and bounds this
				# blocking read; it submits one code and closes its write pipe.
				var code := _read_request(OS.read_buffer_from_stdin, nonce)
				if code == "X":
					result = {"kind": "closed"}
				elif ACTIONS.has(code):
					result = await _observe_branch(tree, host, player, offer, ACTIONS[code])
				break
	host.stop_game()
	var saved := DirAccess.open(saves.get_game_dir()) if saves != null else null
	var clean := (host.active_player == null and host.active_engine == null and saved != null
			and saved.get_files().is_empty() and saved.get_directories().is_empty())
	saved = null
	host.free()
	temp = null
	return result if clean and not DirAccess.dir_exists_absolute(folder) else {}


static func _observe_branch(tree: SceneTree, host: UrgalLauncher, player: KogadoHyMainPlayer,
		offer: Dictionary, action: String) -> Dictionary:
	var fb := player.framebuffer
	var engine := player.engine
	var same := func() -> bool:
		return (is_instance_valid(player) and is_instance_valid(fb) and host.active_player == player
				and host.active_engine == engine and player.framebuffer == fb)
	var cpu := {"seq": -1, "scene": -1, "wipe": false, "vm": 0, "pc": -1}
	var submitted := func(seq: int, _t_us: int, image: Image) -> void:
		if same.call() and image.get_size() == fb.logical_size:
			cpu.seq = seq
			cpu.scene = player.app_state
			cpu.wipe = player._page_wipe.active()
			var vm := engine.vm
			cpu.vm = vm.get_instance_id() if vm != null else 0
			cpu.pc = vm.pc if vm != null else -1
	var last := fb.perf_submit_sequence
	fb.canvas_submitted.connect(submitted)
	var receipt := TitleDriver.submit_title_action(host, offer, action)
	var settled := ""
	var wipe_tail := -1
	var saw_wipe := false
	var deadline := Time.get_ticks_msec() + 55000
	while receipt.get("accepted") == action and same.call() and player.app_state != player.AppState.TITLE \
			and Time.get_ticks_msec() < deadline:
		var vm := engine.vm
		var wipe_active := player._page_wipe.active()
		saw_wipe = saw_wipe or wipe_active or bool(cpu.wipe)
		var current: bool = (cpu.scene == player.app_state and cpu.seq == fb.perf_submit_sequence
				and cpu.vm == (vm.get_instance_id() if vm != null else 0) and cpu.pc == (vm.pc if vm != null else -1))
		# The final wipe canvas is delivered while its input gate is still
		# active. Observe that same delivery before accepting the later unlock.
		if current and cpu.seq > last and cpu.wipe and wipe_active and player._page_wipe._terminal_tick >= 0:
			wipe_tail = cpu.seq
		# A later ordinary redraw cannot substitute for a missing wipe tail.
		var delivered: bool = not saw_wipe or (wipe_tail >= 0 and (not cpu.wipe or cpu.seq == wipe_tail))
		if current and delivered:
			settled = TitleDriver._observed_title_branch(host, player, cpu.scene)
			if not settled.is_empty():
				break
		last = maxi(last, cpu.seq)
		await tree.process_frame
	if is_instance_valid(fb) and fb.canvas_submitted.is_connected(submitted):
		fb.canvas_submitted.disconnect(submitted)
	return {} if settled.is_empty() else {"kind": "action", "accepted": action, "scene": settled}


static func finish(tree: SceneTree, nonce: String, result: Dictionary) -> void:
	if result.is_empty():
		tree.quit(2)
	else:
		result["nonce"] = nonce
		print(PREFIX + JSON.stringify(result))
		tree.quit(0)
