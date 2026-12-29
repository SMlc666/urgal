extends SceneTree
## Opt-in owned Hy title-entry or pointer session, never a stock process.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const TitleDriver := preload("res://tools/runtime_compare/drivers/hy_start_wait.gd")
const CanvasWindow := preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const OwnedPointerSession := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const OwnedWire := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const LocalChoiceSites := preload("res://tools/runtime_compare/drivers/hy_local_choice_sites.gd")
const RhythmWindow := preload("res://tools/runtime_compare/drivers/hy_owned_rhythm_window.gd")
const NaturalWindow := preload("res://tools/runtime_compare/drivers/hy_owned_natural_window.gd")
const PREFIX := "HY_TITLE_CHANNEL_V1 "
const ACTIONS := {"S": "start", "F": "free_play"}
const POINTER_PREFIX := "HY_POINTER_CHANNEL_V1 "
const POINTER_ACTIONS := {"S": "start", "F": "free_play", "B": "back", "N": "next", "E": "exit"}
const ALBUM_CODES := {"G": "album", "1": "album_page_one", "2": "album_page_two", "Q": "album_exit"}
const SYSTEM_CODES := {"C": "config", "L": "load", "U": "bgm_raise", "D": "bgm_lower", "V": "config_exit", "Z": "load_exit"}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if not args.is_empty() else ""
	var dialogue_timing := mode == "--hy-pointer-dialogue-diagnostic-v1"
	var rhythm_window := mode == "--hy-pointer-rhythm-window-diagnostic-v1"
	var natural_window := mode == "--hy-pointer-rhythm-natural-diagnostic-v1"
	var catalog := mode == "--hy-pointer-catalog-diagnostic-v1"
	var rhythm := catalog or rhythm_window or natural_window or mode == "--hy-pointer-rhythm-diagnostic-v1"
	var local_choice := mode == "--hy-pointer-local-choice-diagnostic-v1"
	var album := catalog or mode == "--hy-pointer-album-diagnostic-v1"
	var continuous := mode in ["--hy-pointer-channel-v1", "--hy-pointer-diagnostic-v1"] or dialogue_timing or rhythm or local_choice or album
	var options := args.slice(3)
	var action_events := catalog and options == PackedStringArray(["--owned-action-events"])
	if action_events:
		options.clear()
	var identity_source_sha := ""
	var identity_drag := false
	var audio_starts := false
	var logical_motion := false
	var audio_roles := false
	var audio_bgm_current := false
	if catalog and options.size() in [2, 3, 4, 5, 6, 7] and options[0] == "--owned-control-identities" and _valid_sha256(options[1]):
		var suffix := options.slice(2)
		var canonical := PackedStringArray()
		for flag: String in ["--owned-control-drag", "--owned-audio-starts", "--owned-logical-motion", "--owned-audio-roles", "--owned-audio-bgm-current"]:
			if flag in suffix:
				canonical.append(flag)
		if suffix == canonical:
			identity_source_sha = options[1]
			identity_drag = "--owned-control-drag" in suffix
			audio_starts = "--owned-audio-starts" in suffix
			logical_motion = "--owned-logical-motion" in suffix
			audio_roles = "--owned-audio-roles" in suffix
			audio_bgm_current = "--owned-audio-bgm-current" in suffix
			options.clear()
	var extended := dialogue_timing and options == PackedStringArray([
		OwnedWire.EXTENDED_CONTINUATION_FLAG, OwnedWire.ACCEPTANCE_TIMING_FLAG])
	var timing := continuous and (extended or options == PackedStringArray([OwnedWire.ACCEPTANCE_TIMING_FLAG]))
	if args.size() < 3 or (not options.is_empty() and not timing) \
			or (not continuous and mode != "--hy-title-channel-v1") or (dialogue_timing and not timing) \
			or ((rhythm or local_choice or album) and not options.is_empty()):
		quit(2)
		return
	var diagnostic := {"step": 0, "phase": "port_boot"} if mode == "--hy-pointer-diagnostic-v1" or dialogue_timing or rhythm or local_choice or album else {}
	var result := await serve(self, args[2], args[1], continuous, diagnostic, timing and not dialogue_timing,
		dialogue_timing, OwnedWire.EXTENDED_CONTINUATION_ACTIONS if extended else OwnedWire.CONTINUATION_ACTIONS,
		rhythm, local_choice, rhythm_window, album, natural_window, action_events, identity_source_sha, identity_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current)
	if result.is_empty() and not diagnostic.is_empty() and OwnedWire.is_nonce(args[1]):
		print(POINTER_PREFIX + JSON.stringify({"kind": "refused", "nonce": args[1],
			"step": diagnostic.step, "phase": diagnostic.phase}))
		quit(2)
	elif continuous:
		OwnedWire.finish(self, POINTER_PREFIX, args[1], result.get("step", -1), not result.is_empty())
	else:
		finish(self, args[1], result)


static func _valid_sha256(value: String) -> bool:
	if value.length() != 64:
		return false
	for byte: int in value.to_utf8_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			return false
	return true


static func serve(tree: SceneTree, game: String, nonce: String, continuous := false, diagnostic := {},
		timing := false, dialogue_timing := false, action_limit := OwnedWire.CONTINUATION_ACTIONS,
		rhythm := false, local_choice := false, rhythm_window := false, album := false,
		natural_window := false, action_events := false, identity_source_sha := "", identity_drag := false, audio_starts := false, logical_motion := false, audio_roles := false, audio_bgm_current := false) -> Dictionary:
	if (identity_drag or audio_starts or logical_motion) and identity_source_sha.is_empty():
		return {}
	if not identity_source_sha.is_empty() and (not _valid_sha256(identity_source_sha) or not album or not rhythm
			or natural_window or rhythm_window or action_events or timing or dialogue_timing or local_choice):
		return {}
	if ((audio_roles or audio_bgm_current) and not audio_starts) or (audio_starts and (identity_source_sha.is_empty() or action_events)):
		return {}
	if action_events and (not album or not rhythm or natural_window or rhythm_window):
		return {}
	if album and (not continuous or diagnostic.is_empty() or timing or dialogue_timing or local_choice \
			or rhythm_window or natural_window or action_limit != OwnedWire.CONTINUATION_ACTIONS):
		return {}
	if ((rhythm_window or natural_window) and (not continuous or not rhythm or diagnostic.is_empty()
			or timing or dialogue_timing or local_choice or action_limit != OwnedWire.CONTINUATION_ACTIONS
			or (rhythm_window and natural_window))):
		return {}
	if local_choice and (not continuous or diagnostic.is_empty() or timing or dialogue_timing or rhythm \
			or action_limit != OwnedWire.CONTINUATION_ACTIONS):
		return {}
	if not game.is_absolute_path() or not DirAccess.dir_exists_absolute(game) or not OwnedWire.is_nonce(nonce):
		return {}
	var temp: DirAccess
	var folder: String
	if continuous:
		# Python created this fresh save root under its private temporary
		# directory. Let it remove the tree only after this process exits.
		folder = OS.get_environment("URGAL_OWNED_EXPLORER_SAVE_DIR")
		var fresh := DirAccess.open(folder) if folder.is_absolute_path() else null
		if fresh == null:
			return {}
		fresh.include_hidden = true
		if not fresh.get_files().is_empty() or not fresh.get_directories().is_empty():
			return {}
	else:
		temp = DirAccess.create_temp("urgal-hy-title-saves")
		if temp == null:
			return {}
		folder = temp.get_current_dir()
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
			OwnedWire.mark_failure(diagnostic, 0, "port_offer")
			var deadline := Time.get_ticks_msec() + 5000
			while Time.get_ticks_msec() < deadline and is_instance_valid(player) and host.active_player == player:
				await tree.process_frame
				if not is_instance_valid(player) or host.active_player != player:
					break
				var offer := TitleDriver.observe_title_actions(host, album)
				if offer.is_empty():
					continue
				if continuous:
					if offer.targets.is_empty():
						continue
					var stage_timing := timing and not diagnostic.is_empty()
					var story := not timing and not diagnostic.is_empty()
					var sites := LocalChoiceSites.new() if local_choice else null
					var choice_scope := sites.project if sites != null else Callable()
					var window: RhythmWindow = RhythmWindow.new() if rhythm_window else null
					var natural: NaturalWindow = NaturalWindow.new(game) if natural_window else null
					var capture_rhythm := window.capture if window != null else (natural.capture if natural != null else Callable())
					var session := OwnedPointerSession.new(host, Callable(), 55000, timing, stage_timing, story,
						dialogue_timing, rhythm, choice_scope, capture_rhythm, album, false, action_events, identity_source_sha, identity_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current)
					var codes := {}
					# Legacy profiles retain their fixed wire; raw identity mode
					# uses only the current independently discovered offer.
					if identity_source_sha.is_empty():
						codes = POINTER_ACTIONS.merged({"A": "advance"}) if story else POINTER_ACTIONS
						if rhythm:
							codes = codes.merged({"P": "play"})
						if album:
							codes = codes.merged(ALBUM_CODES)
						if rhythm and album:
							codes = codes.merged(SYSTEM_CODES)
						if local_choice:
							for slot in OwnedPointerSession.CHOICE_ACTIONS.size():
								codes[str(slot)] = OwnedPointerSession.CHOICE_ACTIONS[slot]
					var state_map := _local_choice_state if local_choice else _pointer_state.bind(rhythm, album, not identity_source_sha.is_empty())
					var step := await OwnedWire.serve(session, nonce, POINTER_PREFIX, codes,
						state_map, Callable(), Callable(), PackedStringArray(), action_limit, diagnostic, timing or dialogue_timing,
						_project_start_timing if stage_timing else (_project_dialogue_timing if dialogue_timing else Callable()),
						_project_rhythm_window if rhythm_window else (_project_natural_window if natural_window else (_project_action_events if action_events else (_project_control_media.bind(identity_drag, audio_starts, logical_motion) if identity_drag or audio_starts or logical_motion else Callable()))),
						false, natural.bind_wire if natural != null else Callable(), not identity_source_sha.is_empty())
					session.detach_story()
					result = {"step": step} if step >= 0 else {}
					break
				print(PREFIX + JSON.stringify({"nonce": nonce, "kind": "offer", "enabled": offer.targets.keys()}))
				# Park at this exact frame. Python owns the child and bounds this
				# blocking read; it submits one code and closes its write pipe.
				var code := OwnedWire.read_single_request(OS.read_buffer_from_stdin, nonce, ACTIONS)
				if code == "X":
					result = {"kind": "closed"}
				elif ACTIONS.has(code):
					result = await _observe_branch(tree, host, player, offer, ACTIONS[code])
				break
	host.stop_game()
	var stopped := host.active_player == null and host.active_engine == null
	if continuous:
		var owned := saves != null and saves.root_dir == folder
		host.free()
		if (rhythm_window or natural_window) and stopped and owned and not result.is_empty():
			# After the normal close request, outside the observation window.
			await tree.create_timer(0.12).timeout # Dummy retires its stopped WAV.
		if not stopped or (not result.is_empty() and not owned):
			OwnedWire.mark_failure(diagnostic, diagnostic.get("step", 0), "port_game_close")
		return result if stopped and owned else {}
	var saved := DirAccess.open(saves.get_game_dir()) if saves != null else null
	var clean := (stopped and saved != null
			and saved.get_files().is_empty() and saved.get_directories().is_empty())
	saved = null
	host.free()
	temp = null
	return result if clean and not DirAccess.dir_exists_absolute(folder) else {}


# Wire projection is closed. No local VM, UI, coordinates or raw media.
static func _project_start_timing(receipt: Dictionary, view: Dictionary) -> Dictionary:
	if (receipt.get("accepted") != "start" or receipt.get("state") != {"scene": "story_wait"}
			or not view.get("candidates", PackedStringArray()).is_empty()):
		return {}
	var phases: Variant = receipt.get("start_phases")
	return {"start_phases": phases if typeof(phases) == TYPE_DICTIONARY else {"status": "unobserved"}}


static func _project_dialogue_timing(receipt: Dictionary, _view: Dictionary) -> Dictionary:
	if receipt.get("accepted") != "advance" or receipt.get("state") != {"scene": "story_wait"}:
		return {}
	var phases: Variant = receipt.get("dialogue_phases")
	return {"dialogue_phases": phases if typeof(phases) == TYPE_DICTIONARY else {"status": "unobserved"}}


static func _project_rhythm_window(receipt: Dictionary, view: Dictionary) -> Variant:
	if receipt.get("accepted") != "play":
		return null if receipt.has("rhythm_window") else {}
	if view.state.get("scene") != "rhythm_ready" or not view.candidates.is_empty():
		return null
	var canonical := RhythmWindow.project_window(receipt.get("rhythm_window"))
	return canonical if not canonical.is_empty() else null


static func _project_natural_window(receipt: Dictionary, view: Dictionary) -> Variant:
	if receipt.get("accepted") != "play":
		return null if receipt.has("rhythm_window") else {}
	if view.state.get("scene") != "rhythm_ready" or not view.candidates.is_empty():
		return null
	var canonical := NaturalWindow.project_window(receipt.get("rhythm_window"))
	return canonical if not canonical.is_empty() else null


static func _project_logical_motion(receipt: Dictionary, _view: Dictionary) -> Dictionary:
	return receipt.get("logical_motion", {"status": "not_applicable"})


static func _project_action_events(receipt: Dictionary, _view: Dictionary) -> Dictionary:
	return receipt.get("action_events", {"status": "incomplete"})


static func _project_control_drag(receipt: Dictionary, _view: Dictionary) -> Variant:
	var gesture := {"kind": "ordinary"}
	if receipt.has("control_value"):
		var value: Variant = receipt.control_value
		if typeof(value) != TYPE_DICTIONARY:
			return null
		gesture = value.merged({"kind": "drag"})
	var packet := {"gesture": gesture}
	for phase: String in ["config_before", "config_after"]:
		if receipt.has(phase):
			packet[phase] = receipt[phase]
	return packet


# Same closed raw receipt, with orthogonal Config and audio observations.
static func _project_control_media(receipt: Dictionary, view: Dictionary, drag: bool, starts: bool, motion: bool) -> Variant:
	var packet := {}
	if drag:
		var values: Variant = _project_control_drag(receipt, view)
		if not values is Dictionary or values.is_empty():
			return null
		packet.merge(values)
	if starts:
		var audio: Variant = _project_action_events(receipt, view)
		if not audio is Dictionary or audio.is_empty():
			return null
		packet["audio"] = audio
	if motion:
		var samples: Variant = _project_logical_motion(receipt, view)
		if not samples is Dictionary or samples.is_empty():
			return null
		packet["motion"] = samples
	return packet


static func _pointer_state(state: Dictionary, rhythm := false, album := false, identities := false) -> Dictionary:
	if identities and state.get("scene") == "ranking" and state.size() == 2:
		var selection: String = state.get("selection", "")
		var parts := selection.split("_")
		if parts.size() == 6:
			var rank := parts[1].to_int()
			var page := parts[3].to_int()
			var count := parts[5].to_int()
			if rank >= 0 and rank <= 2 and count >= 0 and count <= 26 and page >= 0 \
					and (page == 0 if count == 0 else page < count) \
					and selection == "rank_%d_page_%d_of_%d" % [rank, page, count]:
				return {"scene": "ranking", "selection": selection}
		return {}
	if rhythm and album and state.get("scene") in ["config", "load"] and state.size() == 1:
		return {"scene": state.scene}
	if album and state.get("scene") == "album" and state.get("selection") in ["page_1", "page_2"]:
		return {"scene": "album", "selection": state.selection}
	if state.get("scene") in ["title", "story_wait"]:
		return {"scene": state.scene}
	if state.get("scene") == "song_select" or (rhythm and state.get("scene") == "rhythm_ready"):
		var code: String = state.selection
		var track := code.substr(2).to_int()
		if track >= 1 and track <= 20 and code == "SR%02d" % track:
			return {"scene": state.scene, "selection": code}
	return {}


# No raw VM identity reaches the wire. Even the opaque labels are local to
# this owned child and cannot serve as names on an independent reference.
static func _local_choice_state(state: Dictionary) -> Dictionary:
	var scene: String = state.get("scene", "")
	var site: String = state.get("site", "")
	if scene == "choice_wait":
		return {"scene": scene, "site": site} if LocalChoiceSites.valid_site(site) else {}
	if scene == "story_wait" and site != "none":
		return {}
	var plain := _pointer_state(state)
	return plain.merged({"site": "none"}) if not plain.is_empty() else {}


# An optional in-process CPU witness. The child wire never enables this.
static func _observe_branch(tree: SceneTree, host: UrgalLauncher, player: KogadoHyMainPlayer,
		offer: Dictionary, action: String, identify_canvas: Callable = Callable(),
		canvas_gap_us := CanvasWindow.DEFAULT_SAMPLE_GAP_US) -> Dictionary:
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
	var forms := player._forms
	var window: CanvasWindow = CanvasWindow.new() if identify_canvas.is_valid() else null
	var watching := window != null and window.attach(fb, identify_canvas, CanvasWindow.MAX_FRAMES, canvas_gap_us)
	var release := {"count": 0, "matched": false}
	var on_release := func(scope: StringName, received: String) -> void:
		release.count += 1
		if release.count == 1 and scope == &"title" and received == action and same.call() and player._forms == forms:
			release.matched = true
			# Provisional receiver anchor. Never send or report input from it.
			window.mark_accepted()
	if watching:
		forms.pointer_release_received.connect(on_release)
	var receipt := TitleDriver.submit_title_action(host, offer, action)
	if watching:
		forms.pointer_release_received.disconnect(on_release)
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
	if settled.is_empty():
		if window != null:
			window.cancel()
		return {} # No accepted post-receipt or stable presentation; do not expose the window.
	var result := {"kind": "action", "accepted": action, "scene": settled}
	if window != null:
		if watching and release.count == 1 and release.matched:
			result["canvas_window"] = window.finish_settled(cpu.seq)
		else:
			window.cancel()
			result["canvas_window"] = {"status": "incomplete", "boundary": "cpu_canvas_submit",
				"reason": "release_unverified" if watching else "source_unavailable"}
	return result


static func finish(tree: SceneTree, nonce: String, result: Dictionary) -> void:
	if result.is_empty():
		tree.quit(2)
	else:
		result["nonce"] = nonce
		print(PREFIX + JSON.stringify(result))
		tree.quit(0)
