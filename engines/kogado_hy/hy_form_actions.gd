extends RefCounted

## Semantic SR actions and deferred MenuWin policy. No coordinates or device events.
const AppState = KogadoHyMainPlayer.AppState

var player: KogadoHyMainPlayer
var title_exit_sent := false
var _avg_menu_tick_accum := 0.0
var game_exit_sent := false


func _init(host: KogadoHyMainPlayer) -> void:
	player = host


func ui_sound(event: String, control: String = "") -> void:
	var profile := player.engine.profile
	if profile != null:
		player.audio_mgr.play_ui_se(profile.ui_se_path(event, control), player.config_state.se_vol)


func title(hit: String) -> String:
	if title_exit_sent:
		return ""
	if player.title_modal == "":
		return _activate_title_action(hit)
	elif player.title_modal == "side":
		if hit == "dacapo" or hit == "alfine":
			var profile := player.engine.profile
			if profile != null and profile.is_side_unlocked(hit, player.system_data.sys_global_flags):
				ui_sound("title_side_activate", hit)
			if player.submit_title_side(hit):
				return "start_" + hit
			return "locked_" + hit
	elif player.title_modal == "exit":
		if hit == "no":
			ui_sound("title_cancel", "exit")
			player.title_modal = ""
			player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
			return "exit_cancel"
		elif hit == "yes":
			# 4433A4 posts event 10; 41FC88 ends the game loop.
			# The host owns teardown, including return to the launcher.
			title_exit_sent = true
			player.audio_mgr.stop_title_bgm(false) # 41FC8D..41FC91
			player.exit_requested.emit()
			return "exit_confirm"
	return hit


# Match MenuWin's live phase restrictions for all input devices. Recheck
# after its closing animation, not only when the menu first captured input.
func avg_command(action: String) -> bool:
	if player.app_state != AppState.AVG or action not in ["auto", "skip", "backlog"]:
		return false
	var tag := HySystemUiRenderer.MenuWin.ACTIONS.find(action)
	if (_menu_win_runtime_disabled() & (1 << tag)) != 0:
		return false
	match action:
		"backlog":
			player.surface_renderer.cancel_avg_press()
			player.open_backlog()
			return true
		"auto":
			player.avg_auto_mode = not player.avg_auto_mode
		"skip":
			player.avg_skip_mode = not player.avg_skip_mode
	player._render_current_state()
	return true


func avg(hit: Dictionary) -> String:
	match String(hit.get("type", "")):
		"button":
			var bid := String(hit.get("id", ""))
			if bid == "hide":
				if player.request_manual_mes(false):
					return "btn_hide"
				# 4377F8 falls back to ordinary input during reveal; do not
				# bypass protected pacing or submit a choice without a row.
				if player.engine.vm != null and player.engine.vm.revealing_text and not player.engine.vm.waiting_choice:
					player.advance_or_confirm()
					return "advance"
				return ""
			elif bid in ["auto", "skip"]:
				return "btn_" + bid if avg_command(bid) else ""
			player.avg_dirty = true
			player._render_current_state()
			return "btn_" + bid
		"choice":
			var cidx := int(hit.get("index", 0))
			player.avg_selected_choice = cidx
			player.engine.vm.submit_choice(cidx)
			player._step_vm_until_pause(256)
			player._render_current_state()
			return "choice_%d" % cidx
		"advance":
			player.advance_or_confirm()
			return "advance"
	return ""


func _can_target_slot(slot: int) -> bool:
	return player.app_state in [AppState.SAVE_MENU, AppState.LOAD_MENU] \
		and player.system_ui_renderer.save_layout.can_target(player.app_state == AppState.SAVE_MENU,
			player.save_slots_meta, player.save_scroll_top, slot)


func slot_target(hit: Dictionary) -> Dictionary:
	if hit.type == "action":
		if not _can_target_slot(player.save_selected_slot):
			return {}
		# Save and Load share the same rectangle. Never dispatch a pending
		# action on a different slot, VM, or dialog after a state change.
		return {"type": "action", "mode": player.app_state, "origin": player.sys_return_state,
			"fingerprint": player.save_slots_meta[player.save_selected_slot].get("fingerprint", ""),
			"slot": player.save_selected_slot, "vm": player.engine.vm.get_instance_id() if player.engine.vm != null else 0}
	return hit if hit.type in ["close", "scroll_up", "scroll_down"] else {}


func slot_picker(hit: Dictionary, repaint := false) -> String:
	var action := String(hit.get("type", ""))
	match action:
		"slot":
			var slot := int(hit.get("slot", -1))
			# 444578 plays at the raw row down before 4444E0 decides if
			# an empty Load row may select. The disabled Load button is separate.
			if player.app_state in [AppState.SAVE_MENU, AppState.LOAD_MENU] and slot >= player.save_scroll_top \
					and slot < mini(player.save_scroll_top + HyOriginalLayout.SAVE_VISIBLE_ROWS, player.save_slots_meta.size()):
				ui_sound("slot_press")
			if not _can_target_slot(slot):
				return "action_noop"
			# A failed attempt belongs to the prior row selection, not a
			# persistent slot or the next gesture (including reselect).
			var previous := player.save_selected_slot
			if player.app_state == AppState.SAVE_MENU and previous >= 0 and previous < player.save_slots_meta.size():
				player.save_slots_meta[previous].erase("save_error")
			player.save_selected_slot = slot
			player._render_current_state()
			return "select_slot_%d" % player.save_selected_slot
		"scroll_up", "scroll_down":
			var previous := player.save_scroll_top
			if action == "scroll_up":
				player.save_scroll_top = maxi(0, previous - 1)
			else:
				player.save_scroll_top = mini(HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS, previous + 1)
			# A clamped wheel still paints if it canceled a held button.
			if repaint or player.save_scroll_top != previous:
				player._render_current_state()
			return action
		"action":
			var selected := player.save_selected_slot
			if not _can_target_slot(selected):
				return "action_noop"
			ui_sound("slot_activate", "action")
			if player.app_state == AppState.SAVE_MENU:
				var error := player.save_slot(selected)
				if error == OK:
					player.refresh_save_slots_meta()
					if player.sys_return_state == AppState.MAP_SELECT:
						player.close_system_screen()
					else:
						player._render_current_state()
					return "saved_slot_%d" % selected
				# Preserve the real slot metadata and fingerprint. The same
				# authored row already owns finite status text for Load; no
				# separate error widget or path/OS details enter the canvas.
				var reason := "Write failed"
				if error == ERR_UNAVAILABLE:
					reason = "Save blocked"
				elif error == ERR_INVALID_DATA:
					reason = "Invalid state"
				player.save_slots_meta[selected]["save_error"] = reason
				player._render_current_state()
			elif player.load_slot(selected):
				return "loaded_slot_%d" % selected
			return "action_noop"
		"close":
			ui_sound("slot_activate", "close")
			player.close_system_screen()
			return "save_close"
	return ""


func config(hit: Dictionary) -> String:
	match String(hit.get("type", "")):
		"button":
			ui_sound("config_activate", String(hit.get("id", "")))
			var grp := String(hit.get("group", ""))
			if grp == "action":
				var act := String(hit.get("val", ""))
				if act == "sys_default":
					player.config_state.reset_system_defaults()
				elif act == "adv_default":
					player.config_state.reset_adv_defaults()
				elif act == "music_default":
					player.config_state.reset_music_defaults()
				elif act == "exit":
					player.close_system_screen()
					return "cfg_exit"
				player.apply_config()
				player._render_current_state()
				return "cfg_" + act
			else:
				player.config_state.set_group_value(grp, int(hit.get("val", 0)))
				player.apply_config()
				player._render_current_state()
				# Save/load, defaults, and other controls never take the host window.
				# A click still counts when the stored radio was already selected.
				if grp == "disp":
					player.engine.desktop_fullscreen_requested.emit(player.config_state.disp_mode == 0)
				return "cfg_" + String(hit.get("id", ""))
		"slider_step":
			var sid := String(hit.get("id", ""))
			var delta := int(hit.get("delta", 0))
			if sid == "auto_delay":
				player.config_state.step_auto_delay(delta)
			else:
				player.config_state.set_slider_value(sid, player.config_state.get_slider_value(sid) + delta)
			player.apply_config()
			player._render_current_state()
			return "cfg_slider_" + sid
		"slider_set":
			var sid := String(hit.get("id", ""))
			player.config_state.set_slider_value(sid, int(hit.get("value", 0)))
			player.apply_config()
			player._render_current_state()
			return "cfg_slider_" + sid
	return ""


func backlog_jump(line: int) -> String:
	if player.backlog_scroll != line:
		player.backlog_scroll = line
		player._render_current_state()
	return "backlog_bar"


func backlog(hit: String, repaint := false) -> String:
	if hit == "up" or hit == "down":
		var before := player.backlog_scroll
		if hit == "up":
			player.backlog_scroll = maxi(0, before - 1)
		else:
			var max_s := maxi(0, player._backlog_count() - KogadoHyMainPlayer.BACKLOG_ROWS)
			player.backlog_scroll = mini(max_s, before + 1)
		if repaint or player.backlog_scroll != before:
			player._render_current_state()
		return "backlog_" + hit
	elif hit == "close":
		player.close_system_screen()
		return "backlog_close"
	return ""


func album_picture(back: bool) -> String:
	var variants := player.extra_ui_renderer.get_album_unlocked_variants(player.album_viewing_cg, player.system_data.unlocked_cgs)
	if not back and player.album_viewing_variant + 1 < variants.size():
		player.album_viewing_variant += 1
		player._render_current_state()
		return "album_variant_%d" % player.album_viewing_variant
	close_album_picture()
	return "album_close_cg"


func album(hit: Dictionary) -> String:
	match String(hit.get("type", "")):
		"page":
			var target := int(hit.get("page", 0))
			if target == player.album_page:
				return "album_page_%d" % target
			player.extra_ui_renderer.album_wave.begin()
			player.album_page = target
			player.album_hovered_slot = -1
			player._render_current_state()
			return "album_page_%d" % player.album_page
		"thumb":
			var slot := int(hit["cg_idx"])
			if player.extra_ui_renderer.get_album_unlocked_variants(slot, player.system_data.unlocked_cgs).is_empty():
				return ""
			player.extra_ui_renderer.clear_album_button_hover()
			player.album_viewing_cg = slot
			player.album_viewing_variant = 0
			player._render_current_state()
			return "album_view_%d" % player.album_viewing_cg
		"exit":
			ui_sound("gallery_activate", "exit")
			player.submit_title_return()
			return "album_exit"
	return ""


func tick_music_clock(delta: float) -> void:
	var before := HyExtraUiRenderer.music_clock_digits(player.music_sel_elapsed)
	player.music_sel_elapsed += delta
	# Only the integer display is painted here; controls and transport
	# still submit immediately at their existing input and EOF boundaries.
	if HyExtraUiRenderer.music_clock_digits(player.music_sel_elapsed) != before:
		player._render_current_state()


func music(hit: Dictionary) -> String:
	match String(hit.get("type", "")):
		"track":
			var tidx := int(hit.get("index", 0))
			_select_music_row(tidx)
			return "music_track_%d" % tidx
		"action":
			var aid := String(hit.get("id", ""))
			match aid:
				"play":
					player.play_music_mode_track(player.music_sel_track)
				"stop":
					player._cancel_music_request()
					player.audio_mgr.stop_bgm()
					player._render_current_state()
				"prev":
					_select_music_row(player.music_sel_track - 1)
				"next":
					_select_music_row(player.music_sel_track + 1)
				"repeat_one":
					player.music_sel_repeat_one = not player.music_sel_repeat_one
					if player.music_sel_repeat_one: player.music_sel_repeat_all = false
					player._render_current_state()
				"repeat_all":
					player.music_sel_repeat_all = not player.music_sel_repeat_all
					if player.music_sel_repeat_all: player.music_sel_repeat_one = false
					player._render_current_state()
				"exit":
					ui_sound("gallery_activate", "exit")
					player.enter_title()
			return "music_" + aid
	return ""


func close_album_picture() -> void:
	# 453530 hides PicturePanel and its thumbnail light together.
	player.album_viewing_cg = -1
	player.album_viewing_variant = 0
	player.album_hovered_slot = -1
	player._render_current_state()


func _select_music_row(track_idx: int) -> void:
	# 451C54 moves the cursor. 451D4C switches only a currently playing,
	# different source; selecting an idle row does not press Play.
	var row := posmod(track_idx, HyOriginalLayout.MSEL_TOTAL_TRACKS)
	if row == player.music_sel_track:
		return
	if player.music_sel_playing:
		player.play_music_mode_track(row)
	else:
		player.music_sel_track = row
		player._render_current_state()


func activate_song_select(action: String) -> String:
	if not player.extra_ui_renderer.song_action_enabled(action):
		return ""
	match action:
		"back", "next":
			# 44910F / 4491BF wrap over the filtered list, even for one entry.
			var count := player.song_sel_codes.size()
			if count == 0:
				return ""
			ui_sound("song_select_activate", action)
			player.song_sel_index = posmod(player.song_sel_index + (-1 if action == "back" else 1), count)
			player._render_current_state()
			return "ssel_" + action
		"play":
			var code := player.selected_song_code()
			# Revalidate the displayed identity, never retarget its numeric position.
			if code.is_empty() or not player.free_play_songs().has(code):
				player.open_song_select()
				return "ssel_play_failed"
			ui_sound("song_select_activate", action)
			if player.start_musicu_session(code, false):
				return "ssel_play_" + code
			return "ssel_play_failed"
		"exit":
			ui_sound("song_select_activate", action)
			player.enter_title()
			return "ssel_exit"
	return ""


## Local Ranking is an ordinary title route. Internet Ranking remains
## deliberately unimplemented; it must not borrow the local cue or action.
func _activate_title_action(action: String) -> String:
	ui_sound("title_activate", action)
	match action:
		"start":
			if not player.title_opens_selector():
				return "start_dacapo" if player.submit_title_side("dacapo") else "start_failed"
			if not player.surface_renderer.has_authored_title_layer("side"):
				player.missing_ui("TTitleMenu/SideWin")
				return "side_unavailable"
			player.title_modal = "side"
			player.title_hovered = "dacapo"
			player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
			return "open_side"
		"load":
			player.open_load_menu(AppState.TITLE)
			return "open_load" if player.app_state == AppState.LOAD_MENU else "load_unavailable"
		"album":
			player.open_album_menu()
			return "open_album" if player.app_state == AppState.ALBUM_MENU else "album_unavailable"
		"ranking":
			return "open_ranking" if player.open_ranking_menu() else "ranking_unavailable"
		"music":
			player.open_music_mode()
			return "open_music" if player.app_state == AppState.MUSIC_MODE else "music_unavailable"
		"free_play":
			return "open_song_select" if player.submit_free_play() else "ssel_unavailable"
		"config":
			player.open_config_menu(AppState.TITLE)
			return "open_config" if player.app_state == AppState.CONFIG_MENU else "config_unavailable"
		"exit":
			if not player.surface_renderer.has_authored_title_layer("exit"):
				player.missing_ui("TTitleMenu/ExitWin")
				return "exit_unavailable"
			player.title_modal = "exit"
			player.title_hovered = "no"
			player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
			return "open_exit"
	return action


func activate_ranking(action: String) -> String:
	if player.app_state != AppState.RANKING_MENU or not player.extra_ui_renderer.ranking.activate(action):
		return ""
	ui_sound("ranking_activate", action)
	if action == "exit":
		player.submit_title_return()
	else:
		player._render_current_state()
	return "ranking_" + action


func _menu_win_runtime_disabled() -> int:
	var disabled := HySystemUiRenderer.MenuWin.NO_RUNTIME_RESTRICTIONS
	var vm := player.engine.vm
	# SR.exe 004352D4 / 004371A0. Only map states that the port can identify
	# directly: timer (2), stage fade (4), reveal/visibility yield (5), and ready choice (8).
	# In particular, a generic renderer transition is not a native phase ID.
	if vm != null and not vm.waiting_map:
		if vm.waiting_stage:
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_DURING_SCRIPT_PAUSE | HySystemUiRenderer.MenuWin.BLOCK_SKIP_AUTO
		elif vm.pause_phase != SR01ScriptVM.Pause.NONE or vm.wait_timer_ms > 0 or vm.revealing_text or vm.visibility_yield:
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_DURING_SCRIPT_PAUSE
		elif vm.waiting_choice and not vm.active_choices.is_empty():
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_SKIP_AUTO
	if player.app_state == AppState.AVG and vm != null and vm.pause_phase == SR01ScriptVM.Pause.MODE_SWITCH_RELEASED:
		# 4371D2 / 4371FB: the released native state 1 keeps Title/Exit,
		# not Auto/Skip. Keep one live mask for both MenuWin and the
		# port's ordinary command shortcuts; no latent Auto on handoff.
		disabled |= HySystemUiRenderer.MenuWin.BLOCK_SKIP_AUTO
	# Native overlay bit 0 (00435360). This is the user-facing message hide,
	# not a script update to vm.message_visible.
	if not player.avg_mes_visible:
		disabled |= HySystemUiRenderer.MenuWin.BLOCK_MESSAGE_ACTIONS
	return disabled


func try_open_map_menu() -> bool:
	if player.app_state != AppState.MAP_SELECT or player.avg_menu_open or not player._owns_map_menu_wait(player.engine.vm):
		return false
	# Drop pointer ownership before the modal takes capture. The player's
	# pending VM and saved map identity are independent of this gesture.
	player.extra_ui_renderer.cancel_map_press()
	player.map_hovered_place = -1
	player._map_preview = HyExtraUiRenderer.MapPreview.new()
	player._map_tick_accum = 0.0
	open_menu_win()
	return true


func open_menu_win() -> void:
	if not player.system_ui_renderer.menu_win.uses_authored_form:
		player.missing_ui("TSubWinUnit/MenuWin")
		return
	player.surface_renderer.cancel_avg_press()
	var disabled := _menu_win_runtime_disabled()
	if player.app_state == AppState.MAP_SELECT:
		# Phase 11: Save/Load/Config/Title/Exit. Preserve the map owner.
		disabled = HySystemUiRenderer.MenuWin.BLOCK_MESSAGE_ACTIONS
		if not player._owns_stable_map_wait(player.engine.vm) or not player.surface_renderer.prepare_map_exit(player.engine.get_dfm_form("TExitUnit")):
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_EXIT
		if not player._can_checkpoint_map(player.engine.vm):
			disabled |= HySystemUiRenderer.MenuWin.BLOCK_SAVE
	player.avg_menu_open = true
	_avg_menu_tick_accum = 0.0
	player.system_ui_renderer.menu_win.open(false, disabled)
	player._render_current_state()


func tick_menu_win(delta: float) -> void:
	var menu := player.system_ui_renderer.menu_win
	var frame_seconds := HySystemUiRenderer.MenuWin.FRAME_SECONDS
	_avg_menu_tick_accum += delta
	var redraw := false
	# Native AVG calls 433CD8 once per nonzero update (435AAA).
	# Opening/closing spend one slide phase, not the delivered tick count.
	# Drop coalesced whole steps, retain only the sub-tick remainder. The
	# separate READY hover clock and the map overlay retain their own policy.
	var one_slide_delivery: bool = player.app_state == player.AppState.AVG and menu.phase in [
		HySystemUiRenderer.MenuWin.Phase.OPENING, HySystemUiRenderer.MenuWin.Phase.CLOSING]
	while _avg_menu_tick_accum + 0.000001 >= frame_seconds:
		if one_slide_delivery:
			var steps := floori((_avg_menu_tick_accum + 0.000001) / frame_seconds)
			_avg_menu_tick_accum = maxf(0.0, _avg_menu_tick_accum - steps * frame_seconds)
		else:
			_avg_menu_tick_accum -= frame_seconds
		redraw = menu.advance_tick() or redraw
		if menu.phase == HySystemUiRenderer.MenuWin.Phase.CLOSED:
			player.avg_menu_open = false
			var action := menu.take_completed_action()
			if action.is_empty():
				player._render_current_state()
			else:
				_execute_menu_win_action(action)
			return
		if one_slide_delivery:
			break
	if redraw:
		player._render_current_state()


func _execute_menu_win_action(action_id: String) -> String:
	player.avg_menu_open = false
	match action_id:
		"hide":
			if not player.request_manual_mes(false):
				# Existing non-MesWin toggle remains separate from the new
				# pause owner, e.g. script NovelWin on the MenuWin shortcut.
				player.avg_mes_visible = false
				player._render_current_state()
		"auto", "skip", "backlog":
			if not avg_command(action_id):
				player._render_current_state()
				return ""
		"save":
			player.open_save_menu(player.app_state)
		"load":
			player.open_load_menu(player.app_state)
		"config":
			player.open_config_menu(player.app_state)
		"title":
			if player.app_state == AppState.AVG:
				player.submit_title_return()
			else:
				player.enter_title()
		"exit":
			# Do not switch to Title or stop playback before confirmation.
			# If the confirmation art is unavailable, keep the current scene.
			var on_map := player.app_state == AppState.MAP_SELECT
			if (player.app_state == AppState.AVG or (on_map and player._owns_stable_map_wait(player.engine.vm))) \
					and player.surface_renderer.prepare_map_exit(player.engine.get_dfm_form("TExitUnit")):
				game_exit_sent = false
				player.app_state = AppState.MAP_EXIT if on_map else AppState.AVG_EXIT
			player._render_current_state()
	return "menu_" + action_id


func choose_map(tag: int) -> bool:
	if player.engine.vm == null or not player.engine.vm.submit_map_choice(tag):
		return false
	player._map_menu_owner_id = 0
	player._map_owner_id = 0
	player.map_selected_place = tag
	player.app_state = AppState.AVG
	player._step_vm_until_pause(256)
	player._render_current_state()
	return true


func game_exit(hit: String) -> String:
	if game_exit_sent or player.app_state not in [AppState.AVG_EXIT, AppState.MAP_EXIT] or hit not in ["yes", "no"]:
		return ""
	if hit == "yes":
		game_exit_sent = true
		player._render_current_state()
		player.exit_requested.emit()
		return "exit_confirm"
	player.app_state = AppState.AVG if player.app_state == AppState.AVG_EXIT else AppState.MAP_SELECT
	player._render_current_state()
	return "exit_cancel"
