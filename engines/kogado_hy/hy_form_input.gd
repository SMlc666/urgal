extends RefCounted

## Route gestures and focus lifetime before dispatching semantic actions.
## Owned receiver accepted the captured pointer release before rendering or
## dispatch. Command success still needs its separately observed post receipt.
signal pointer_release_received(scope: StringName, action: String)
## Opt-in receipt of a matched title release, not a destination readiness signal.
signal title_pointer_dispatched(action: String, accepted: bool)
## Ordinary Song Select release dispatch, separate from both hit and paint.
signal song_pointer_dispatched(action: String, result: String)
signal album_pointer_dispatched(action: String, result: String)
signal system_pointer_dispatched(scope: StringName, action: String, result: String)
signal system_field_release_received(scope: StringName, identity: String)
signal system_field_dispatched(scope: StringName, identity: String, result: String)
signal system_field_drag_received(scope: StringName, identity: String)
signal system_field_drag_dispatched(scope: StringName, identity: String, result: String)

const AppState = KogadoHyMainPlayer.AppState
const OpeningStop = KogadoHyMainPlayer.OpeningStop

const FormActions = preload("res://engines/kogado_hy/hy_form_actions.gd")

var player: KogadoHyMainPlayer
var commands: FormActions
var _focused := true
var _ctrl_skip_keys: Dictionary = {}
var _title_pointer_cue_key := ""
var _owns_title_mouse_mode := false
var _slot_guard: Dictionary = {}
var _game_exit_hover := ""
var _song_select_ticks := 0
var _song_select_tick_fraction := 0.0
# One form-owned recovery view per ordinary player. Mobile mounts the
# same view into its controls; desktop creates it only on actual failure.
var _rhythm_recovery_view: Control


func _init(host: KogadoHyMainPlayer, actions: FormActions) -> void:
	player = host
	commands = actions


func _make_rhythm_recovery_view() -> Control:
	if not is_instance_valid(_rhythm_recovery_view):
		var script := load("res://engines/kogado_hy/mobile/rhythm_recovery.gd") as Script
		_rhythm_recovery_view = script.new()
	return _rhythm_recovery_view


func claim_mobile_rhythm_recovery(container: Control) -> Control:
	var view := _make_rhythm_recovery_view()
	if view.get_parent() != null and view.get_parent() != player and view.get_parent() != container:
		return null # A second mobile owner cannot steal the active view.
	if view.is_connected("chosen", _recover_desktop_rhythm):
		view.disconnect("chosen", _recover_desktop_rhythm)
	if view.get_parent() == null:
		container.add_child(view)
	elif view.get_parent() != container:
		view.call("sync", null)
		view.reparent(container, false)
	return view


func release_mobile_rhythm_recovery(container: Control) -> void:
	if not is_instance_valid(_rhythm_recovery_view) or _rhythm_recovery_view.get_parent() != container:
		return
	_rhythm_recovery_view.call("sync", null)
	_rhythm_recovery_view.reparent(player, false)
	_rhythm_recovery_view.connect("chosen", _recover_desktop_rhythm)


func _recover_desktop_rhythm(retry: bool, owner: int, request: int) -> void:
	if not is_instance_valid(_rhythm_recovery_view) or _rhythm_recovery_view.get_parent() != player \
			or not player.is_inside_tree() or player.get_tree().paused or not player.is_visible_in_tree() \
			or owner != player.get_instance_id() or request != player._performance._request \
			or player.app_state != AppState.MUSICU or player._performance.pending or player._performance.error.is_empty():
		return
	player._performance.recover(retry)


func sync_desktop_rhythm_recovery() -> void:
	if not player.is_inside_tree():
		return
	var failed := player.app_state == AppState.MUSICU and not player._performance.pending and not player._performance.error.is_empty()
	if not is_instance_valid(_rhythm_recovery_view):
		if not failed:
			return
		var view := _make_rhythm_recovery_view()
		player.add_child(view)
		view.connect("chosen", _recover_desktop_rhythm)
	# The mobile host owns layout and input while the very same view is
	# mounted there. A normal desktop frame never creates a second one.
	if _rhythm_recovery_view.get_parent() != player:
		return
	if not failed:
		_rhythm_recovery_view.call("sync", null)
		return
	_rhythm_recovery_view.call("sync", player)
	var area := Vector2(minf(640, maxf(0, player.size.x - 16)), minf(184, maxf(112, player.size.y * 0.4)))
	_rhythm_recovery_view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_rhythm_recovery_view.size = area
	_rhythm_recovery_view.position = Vector2(maxf(0, (player.size.x - _rhythm_recovery_view.size.x) * 0.5),
		maxf(0, player.size.y - _rhythm_recovery_view.size.y - 8))


## The active modal wins even when the underlying screen remains mounted.
## Focus loss, lost masks, canceled events and screen changes all disarm the
## same owner. A cancellation never emulates a synthetic release at (-1,-1).
func _cancel_owner(clear_hover: bool = false) -> bool:
	if player._menu_owns_input():
		player.system_ui_renderer.menu_win.cancel_press()
		return false
	match player.app_state:
		AppState.AVG:
			if player.surface_renderer.avg_has_capture():
				player.surface_renderer.cancel_avg_press()
				player.avg_hovered_btn = ""
				return true
		AppState.TITLE:
			if clear_hover:
				_title_pointer_cue_key = ""
			if not player.title_pressed.is_empty():
				player.surface_renderer.cancel_title_press()
				player.title_hovered = ""
				return true
		AppState.SAVE_MENU, AppState.LOAD_MENU:
			return cancel_save_pointer()
		AppState.CONFIG_MENU:
			return cancel_config_pointer()
		AppState.BACKLOG:
			var backlog := player.system_ui_renderer.backlog
			if backlog.has_capture():
				backlog.cancel_press()
				return true
		AppState.SONG_SELECT:
			if clear_hover or not player.extra_ui_renderer.captured_song_select().is_empty():
				return clear_song_select_pointer()
		AppState.MUSIC_MODE:
			if clear_hover or not player.extra_ui_renderer.captured_music_sel().is_empty():
				return clear_music_pointer()
		AppState.RANKING_MENU:
			return player.extra_ui_renderer.ranking.cancel_pointer(clear_hover)
		AppState.ALBUM_MENU:
			var renderer := player.extra_ui_renderer
			var dirty := renderer.album_has_capture()
			if dirty or clear_hover:
				renderer.cancel_extra_presses()
				dirty = renderer.clear_album_button_hover() or dirty
			if clear_hover and player.album_hovered_slot >= 0:
				player.album_hovered_slot = -1
				dirty = true
			return dirty
		AppState.MAP_SELECT:
			if player._map_pressed >= 0:
				player.extra_ui_renderer.cancel_map_press()
				player.map_hovered_place = -1
				return true
		AppState.MAP_EXIT, AppState.AVG_EXIT:
			if not clear_hover and player.surface_renderer.captured_map_exit().is_empty():
				return false
			var dirty := not player.surface_renderer.captured_map_exit().is_empty() or not _game_exit_hover.is_empty()
			reset_game_exit()
			return dirty
	return false


func leave_screen(present_cursor_restore: bool = true) -> void:
	if is_instance_valid(player.framebuffer):
		player.framebuffer.submitted_input_projection = 0
	clear_ctrl_skip()
	_cancel_owner(true)
	if player.app_state == AppState.TITLE:
		_hide_title_cursor(present_cursor_restore)


func reset_game_exit() -> void:
	_game_exit_hover = ""
	player.surface_renderer.cancel_map_exit_press()


# 4D8408/4D82E4/4D8800: only an opaque left press arms a result.
# While held, motion belongs to this button, even outside its rectangle.
func _map_button(pos: Vector2i, pressed: bool) -> String:
	if player.app_state != AppState.MAP_SELECT or player.avg_menu_open:
		return "map_none"
	var renderer := player.extra_ui_renderer
	var mask := player._map_mask()
	if pressed:
		if renderer.press_map(pos, mask, player.map_hovered_place) >= 0:
			player._render_current_state()
		return "map_none"
	if renderer.captured_map() < 0:
		return "map_none"
	var tag := renderer.release_map(pos, mask, player.map_hovered_place)
	if tag >= 0 and commands.choose_map(tag):
		return "map_place_%d" % tag
	player.map_hovered_place = player.extra_ui_renderer.hit_test_map(pos, player._map_mask(), player.map_hovered_place)
	player._render_current_state()
	return "map_none"


func _album_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	var renderer := player.extra_ui_renderer
	if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
		if not renderer.album_has_capture():
			return
		var action := renderer.release_album(pos, player.album_page)
		var changed := renderer.set_album_button_hover(pos) or bool(action.get("tile_changed", false))
		var semantic := renderer.album_release_action(action, player.album_page)
		if not semantic.is_empty():
			var selected_noop: bool = action.type == "page" and action.page == player.album_page
			if pointer_release_received.has_connections():
				pointer_release_received.emit(&"album", semantic)
			var result := commands.album(action) # Action owns presentation.
			# Same-page native PageBtn callbacks return without a page
			# command. Keep the old tile/hover repaint rule, not a dummy
			# full render just to acknowledge this ordinary release.
			if selected_noop and changed:
				player._render_current_state()
			if album_pointer_dispatched.has_connections():
				album_pointer_dispatched.emit(semantic, result)
		elif changed:
			player._render_current_state()
		return
	if not mb.pressed or renderer.album_has_capture():
		return
	if player.album_viewing_cg < 0 and mb.button_index == MOUSE_BUTTON_LEFT:
		var hover_changed := renderer.set_album_button_hover(pos)
		var hit := renderer.press_album(pos, player.album_page)
		if hit.type == "thumb" and not commands.album(hit).is_empty():
			return # OnMouseDown, unlike Page/Exit.
		if hover_changed or hit.get("tile_changed", false):
			player._render_current_state()
		return
	handle_logical_click(pos, mb.button_index)


func _ranking_button(pos: Vector2i, pressed: bool) -> String:
	var ranking := player.extra_ui_renderer.ranking
	if pressed:
		if ranking.press(pos):
			player._render_current_state()
		return ""
	if ranking.tree.capture.is_empty():
		return ""
	var field := ""
	if owns_system_pointer(&"ranking") and (system_field_release_received.has_connections() \
			or system_field_dispatched.has_connections()) and ranking.tree.capture == ranking.tree.hit_test(pos):
		field = ranking.tree.field_identity(ranking.tree.capture)
	var action := ranking.release(pos)
	var received := not field.is_empty() and ranking.can_activate(action)
	if received:
		system_field_release_received.emit(&"ranking", field)
	var result := commands.activate_ranking(action)
	if received:
		system_field_dispatched.emit(&"ranking", field, result)
	if result.is_empty():
		player._render_current_state() # Disarm even a no-op selected tab.
	return result


func ctrl_skip_held() -> bool:
	return not _ctrl_skip_keys.is_empty()


func clear_ctrl_skip() -> void:
	if ctrl_skip_held():
		_ctrl_skip_keys.clear()
		player.avg_skip_accum = 0.0


func _route_ctrl_skip(event: InputEventKey) -> bool:
	if event.keycode != KEY_CTRL and event.physical_keycode != KEY_CTRL:
		return false
	var was_held := ctrl_skip_held()
	var side := event.location
	if not event.pressed:
		# A release is never owned by the modal/scene currently on top.
		if side == KEY_LOCATION_UNSPECIFIED:
			_ctrl_skip_keys.clear() # Unidentified release: safest to stop.
		else:
			_ctrl_skip_keys.erase(side)
			_ctrl_skip_keys.erase(KEY_LOCATION_UNSPECIFIED)
	elif not event.echo and _focused and player.app_state == AppState.AVG \
			and player.engine.vm != null and not player._menu_owns_input() \
			and not player.manual_mes_owns_input() \
			and (not player.is_inside_tree() or player.is_visible_in_tree()):
		_ctrl_skip_keys[side] = true
	if was_held != ctrl_skip_held() and not player.avg_skip_mode:
		player.avg_skip_accum = 0.0
	return true


func route(event: InputEvent) -> void:
	if event is InputEventKey and _route_ctrl_skip(event as InputEventKey):
		return
	if player.app_state == AppState.TITLE_RETURN:
		return # A transition cannot transfer an early press to Title.
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode == KEY_F12:
			player.inspector.visible = not player.inspector.visible
			return
		if player.app_state == AppState.MUSICU:
			if not player._performance.error.is_empty():
				if ke.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]:
					player._performance.recover(ke.keycode != KEY_ESCAPE)
				return
			if ke.keycode == KEY_ESCAPE:
				player._performance.request_finish(true)
				return
			var ch := _keycode_to_musicu_char(ke)
			# Sample the current track at key dispatch, not the last paint.
			if not ch.is_empty() and player._performance.tick(0.0):
				player.handle_musicu_key(ch)
			return
		_handle_key(ke.keycode)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var menu_had_capture := player._menu_owns_input() and not player.system_ui_renderer.menu_win.tree.capture.is_empty()
		var canceled_capture := false
		if not (mm.button_mask & MOUSE_BUTTON_MASK_LEFT):
			canceled_capture = _cancel_owner() or menu_had_capture
			if canceled_capture and not menu_had_capture:
				player._render_current_state()
		handle_logical_move(player.framebuffer.screen_to_logical(mm.position), not canceled_capture)
	elif event is InputEventMouseButton:
		_route_button(event)


func _pointer_allowed() -> bool:
	return not player.is_inside_tree() or (_focused and player.is_visible_in_tree())


func _owns_extra_pointer() -> bool:
	# Match the player wipe gate and the same effective owner as pointer routing.
	return player.is_inside_tree() and player.can_process() and player.is_processing_input() and _pointer_allowed() \
		and not player._page_wipe.active() and not player._menu_owns_input()


func owns_song_pointer() -> bool:
	return player.app_state == AppState.SONG_SELECT and _owns_extra_pointer()


func owns_album_pointer() -> bool:
	return player.app_state == AppState.ALBUM_MENU and player.album_viewing_cg < 0 and _owns_extra_pointer()


func owns_system_pointer(scope: StringName) -> bool:
	if scope == &"ranking":
		return player.app_state == AppState.RANKING_MENU and _owns_extra_pointer()
	return player.sys_return_state == AppState.TITLE and _owns_extra_pointer() and (
		(scope == &"config" and player.app_state == AppState.CONFIG_MENU)
		or (scope == &"load" and player.app_state == AppState.LOAD_MENU))


static func system_release_action(scope: StringName, hit: Dictionary) -> String:
	if scope == &"load" and hit.get("type") == "close":
		return "load_exit"
	if scope == &"config":
		if hit.get("type") == "button" and hit.get("id") == "cfg_exit" \
				and hit.get("group") == "action" and hit.get("val") == "exit":
			return "config_exit"
		if hit.get("type") == "slider_step" and hit.get("id") == "bgm_vol":
			if hit.get("delta") == -1:
				return "bgm_lower"
			if hit.get("delta") == 1:
				return "bgm_raise"
	return ""


func observe_pointer_actions() -> Dictionary:
	# An unsupported owner is not an empty catalog.
	return player.extra_ui_renderer.observe_song_release_candidates(player.framebuffer, player.selected_song_code()) \
		if owns_song_pointer() else {}


func _route_button(mb: InputEventMouseButton) -> void:
	if mb.canceled or not _pointer_allowed():
		if _cancel_owner(true) and player.is_visible_in_tree():
			player._render_current_state()
		return
	var pos := player.framebuffer.screen_to_logical(mb.position)
	if player._menu_owns_input():
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if player.system_ui_renderer.menu_win.left_button(pos, mb.pressed):
				commands.ui_sound("menu_activate")
				player._render_current_state()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			handle_logical_click(pos, mb.button_index)
		return
	match player.app_state:
		AppState.AVG:
			_avg_button(pos, mb)
		AppState.SAVE_MENU, AppState.LOAD_MENU:
			_save_pointer_button(pos, mb)
		AppState.CONFIG_MENU:
			_config_button(pos, mb)
		AppState.BACKLOG:
			_backlog_button(pos, mb)
		AppState.ALBUM_MENU:
			_album_button(pos, mb)
		AppState.RANKING_MENU:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_ranking_button(pos, mb.pressed)
		AppState.TITLE, AppState.SONG_SELECT, AppState.MUSIC_MODE, AppState.MAP_EXIT, AppState.AVG_EXIT, AppState.MAP_SELECT:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				match player.app_state:
					AppState.TITLE: _title_button(pos, mb.pressed)
					AppState.SONG_SELECT: _song_select_button(pos, mb.pressed)
					AppState.MUSIC_MODE: _music_button(pos, mb.pressed)
					AppState.MAP_EXIT, AppState.AVG_EXIT: _game_exit_button(pos, mb.pressed)
					AppState.MAP_SELECT: _map_button(pos, mb.pressed)
			elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				handle_logical_click(pos, mb.button_index)
		_:
			if mb.pressed:
				handle_logical_click(pos, mb.button_index)


func _avg_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	if player.manual_mes_owns_input():
		if mb.pressed:
			handle_logical_click(pos, mb.button_index)
		return
	if mb.button_index == MOUSE_BUTTON_LEFT and player.avg_mes_visible and player.mode_switch_owns_input():
		if mb.pressed:
			handle_logical_click(pos, mb.button_index)
		return
	var renderer := player.surface_renderer
	if mb.button_index != MOUSE_BUTTON_LEFT or not player.avg_mes_visible:
		if mb.pressed and mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP]:
			handle_logical_click(pos, mb.button_index)
		return
	if mb.pressed:
		if renderer.avg_has_capture():
			return
		var hit := renderer.hit_test_avg(pos, player.build_avg_render_state(), true)
		if hit.type == "button":
			player.avg_hovered_btn = hit.id
			player._render_current_state()
		else:
			commands.avg(hit)
	elif renderer.avg_has_capture():
		var panels := renderer._avg_panels()
		var vm := player.engine.vm
		var action := renderer.release_avg(pos, player.build_avg_render_state())
		player.avg_hovered_btn = action
		if action.is_empty():
			player._render_current_state()
		else:
			commands.avg({"type": "button", "id": action})
			# A matching MouseUp can retire capture without a command paint
			# (e.g. Skip/Auto refused while Stage owns dispatch).
			if player.app_state == AppState.AVG and not player._menu_owns_input() \
					and player.surface_renderer == renderer and player.engine.vm == vm \
					and renderer._subwin == panels and renderer.avg_button_release_changes(action, player.avg_anim_tick):
				player._render_current_state()


func clear_music_pointer() -> bool:
	var dirty := not player.extra_ui_renderer.captured_music_sel().is_empty() or not player.music_sel_hovered.is_empty()
	player.extra_ui_renderer.cancel_extra_presses()
	player.music_sel_hovered = ""
	return dirty


func _music_button(pos: Vector2i, down: bool) -> void:
	var renderer := player.extra_ui_renderer
	if down != renderer.captured_music_sel().is_empty():
		return
	var hit := renderer.press_music_sel(pos) if down else renderer.hit_test_music_sel(pos)
	player.music_sel_hovered = String(hit.get("id", ""))
	if not down:
		var action := renderer.release_music_sel(pos)
		if action.type != "none":
			commands.music(action)
			return
	player._render_current_state()


func clear_song_select_pointer() -> bool:
	var dirty := not player.song_sel_hovered.is_empty() or not player.extra_ui_renderer.captured_song_select().is_empty()
	player.song_sel_hovered = ""
	player.extra_ui_renderer.cancel_extra_presses()
	_song_select_ticks = 0
	_song_select_tick_fraction = 0.0
	return dirty


func _set_song_select_hover(hit: String) -> bool:
	if hit == player.song_sel_hovered:
		return false
	player.song_sel_hovered = hit
	_song_select_ticks = 0
	_song_select_tick_fraction = 0.0
	return true


func tick_song_select_hover(delta: float) -> void:
	var period := player.extra_ui_renderer.song_select_focus_period(player.song_sel_hovered)
	if not player.extra_ui_renderer.captured_song_select().is_empty() or period <= HyExtraUiRenderer.SONG_FOCUS_FRAME_TICKS:
		return
	# Keep this presentation clock separate from paused AVG. One authored
	# animation count is one tick of the port's 30 Hz panel timebase.
	_song_select_tick_fraction += delta * 30.0
	var ticks := floori(_song_select_tick_fraction + 0.000001)
	if ticks <= 0:
		return
	_song_select_tick_fraction -= ticks
	var previous := player.extra_ui_renderer.song_select_focus_frame(player.song_sel_hovered, _song_select_ticks)
	_song_select_ticks = posmod(_song_select_ticks + ticks, period)
	if player.extra_ui_renderer.song_select_focus_frame(player.song_sel_hovered, _song_select_ticks) != previous:
		player._render_current_state()


func _song_select_button(pos: Vector2i, down: bool) -> void:
	var renderer := player.extra_ui_renderer
	if down != renderer.captured_song_select().is_empty():
		return
	var action := ""
	if down:
		_set_song_select_hover(renderer.press_song_select(pos))
	else:
		action = renderer.release_song_select(pos)
		if not action.is_empty() and pointer_release_received.has_connections():
			pointer_release_received.emit(&"song_select", action)
		_set_song_select_hover(renderer.hit_test_song_select(pos))
	_song_select_ticks = 0
	_song_select_tick_fraction = 0.0
	player._render_current_state()
	if not action.is_empty():
		var result := commands.activate_song_select(action)
		if song_pointer_dispatched.has_connections():
			song_pointer_dispatched.emit(action, result)


func _cancel_title_press() -> void:
	if player.title_pressed.is_empty():
		return
	player.surface_renderer.cancel_title_press()
	player.title_hovered = ""
	player.surface_renderer.render_title_screen("", "", player.title_modal)


func _title_button(pos: Vector2i, down: bool) -> void:
	if down != player.title_pressed.is_empty():
		return # Duplicate press or unpaired release.
	var renderer := player.surface_renderer
	var modal := player.title_modal
	var action := ""
	if down:
		player.title_hovered = renderer.press_title(pos, modal)
	else:
		action = renderer.release_title(pos, modal)
		if modal.is_empty() and not action.is_empty() and pointer_release_received.has_connections():
			pointer_release_received.emit(&"title", action)
		player.title_hovered = renderer.hit_test_title(pos, modal)
	# The transition or modal owns the release frame and cursor handoff.
	if action in ["load", "config", "free_play"]:
		_dispatch_title_pointer(action)
		return
	renderer.render_title_screen(player.title_hovered, player.title_pressed, modal)
	_move_title_cursor(pos)
	if not action.is_empty():
		_dispatch_title_pointer(action)


func _dispatch_title_pointer(action: String) -> void:
	var result := commands.title(action)
	if not title_pointer_dispatched.has_connections():
		return
	match action:
		"start":
			title_pointer_dispatched.emit(action, result in ["start_dacapo", "open_side"])
		"free_play":
			title_pointer_dispatched.emit(action, result == "open_song_select")
		"album":
			title_pointer_dispatched.emit(action, result == "open_album")
		"config":
			title_pointer_dispatched.emit(action, result == "open_config")
		"load":
			title_pointer_dispatched.emit(action, result == "open_load")
		"ranking":
			title_pointer_dispatched.emit(action, result == "open_ranking")


func _keycode_to_musicu_char(ke: InputEventKey) -> String:
	if ke.unicode >= 32 and ke.unicode < 127:
		return char(ke.unicode).to_lower()
	match ke.keycode:
		KEY_SEMICOLON: return ";"
		KEY_COMMA: return ","
		KEY_PERIOD: return "."
		KEY_SLASH: return "/"
		_:
			if ke.keycode >= KEY_A and ke.keycode <= KEY_Z:
				return char(ke.keycode - KEY_A + 97)
	return ""


func framebuffer_resized() -> void:
	# A stationary pointer may now map to another logical pixel. Drop its
	# transient Album button focus, not a real press's release ownership.
	if player.app_state == AppState.ALBUM_MENU and player.album_viewing_cg < 0 \
			and player.extra_ui_renderer.clear_album_button_hover():
		player._render_current_state()


func window_event(what: int) -> void:
	match what:
		Node.NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_focused = true
			return
		Node.NOTIFICATION_APPLICATION_FOCUS_IN:
			_focused = true
			return
		Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT, Node.NOTIFICATION_APPLICATION_FOCUS_OUT:
			_focused = false
			clear_ctrl_skip()
		Node.NOTIFICATION_PAUSED, Node.NOTIFICATION_APPLICATION_PAUSED:
			# Suspension can lose either key-up or pointer-up even when focus
			# is unchanged. Retire the same captured owner as focus loss; a
			# post-resume release or drag is not a fresh press.
			clear_ctrl_skip()
		Node.NOTIFICATION_WM_MOUSE_EXIT:
			pass
		Node.NOTIFICATION_EXIT_TREE:
			clear_ctrl_skip()
		CanvasItem.NOTIFICATION_VISIBILITY_CHANGED:
			if player.is_visible_in_tree():
				return
			clear_ctrl_skip()
		_:
			return
	if _cancel_owner(true) and what != Node.NOTIFICATION_EXIT_TREE:
		player._render_current_state()
	_hide_title_cursor()


func _hide_title_cursor(present: bool = true) -> void:
	if _owns_title_mouse_mode:
		if Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_owns_title_mouse_mode = false
	if player.surface_renderer != null:
		player.surface_renderer.move_title_cursor(Vector2i(-1, -1), present)


func _move_title_cursor(pos: Vector2i) -> void:
	if not _focused or not player.is_visible_in_tree() or not Rect2i(0, 0, 640, 480).has_point(pos):
		_hide_title_cursor()
		return
	var headless := DisplayServer.get_name() == "headless"
	if not headless and not player.get_window().has_focus():
		_hide_title_cursor()
		return
	if not headless and not _owns_title_mouse_mode and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		return # Another owner controls a captured, confined or hidden pointer.
	if not player.surface_renderer.move_title_cursor(pos):
		_hide_title_cursor()
		return
	if not headless and not _owns_title_mouse_mode:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		_owns_title_mouse_mode = Input.mouse_mode == Input.MOUSE_MODE_HIDDEN
		if not _owns_title_mouse_mode:
			_hide_title_cursor()


func cancel_save_pointer() -> bool:
	var layout := player.system_ui_renderer.save_layout
	if _slot_guard.is_empty() and not layout.has_capture():
		return false
	layout.cancel_press()
	_slot_guard = {}
	player.save_hovered_id = ""
	return true


func _save_pointer_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	if mb.button_index != MOUSE_BUTTON_LEFT:
		if mb.pressed and mb.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var repaint := false
			if player.system_ui_renderer.save_layout.has_capture() and not player._save_scroll_dragging:
				repaint = cancel_save_pointer()
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				handle_logical_click(pos, mb.button_index)
			else:
				var action := "scroll_up" if mb.button_index == MOUSE_BUTTON_WHEEL_UP else "scroll_down"
				commands.slot_picker({"type": action}, repaint)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_MIDDLE and not player.system_ui_renderer.save_layout.has_capture():
			# 444578 SaveDataMouseDown ignores the button; 4D87E0 forwards
			# raw middle down. Never arm an OnClick action or the rail here.
			if player.system_ui_renderer.hit_test_save_load(pos, player.save_scroll_top, player.app_state == AppState.SAVE_MENU).type == "slot":
				handle_logical_click(pos, MOUSE_BUTTON_MIDDLE) # Existing map guards still apply.
		return
	var layout := player.system_ui_renderer.save_layout
	var save_mode := player.app_state == AppState.SAVE_MENU
	if mb.pressed:
		if layout.has_capture():
			return
		# TSaveMenu binds rows and rail to OnMouseDown, buttons to OnClick.
		_slot_guard = {}
		var hit := layout.press(pos, player.save_scroll_top, save_mode)
		if hit.type in ["scroll_thumb", "scroll_track"]:
			_update_save_scroll_drag(pos)
		elif hit.type == "slot":
			commands.slot_picker(hit)
		elif layout.has_capture():
			_slot_guard = commands.slot_target(hit)
			if _slot_guard.is_empty():
				layout.cancel_press()
			else:
				player.save_hovered_id = _slot_guard.type
				player._render_current_state()
		return
	if not layout.has_capture():
		_slot_guard = {}
		return
	# The tree validates widget identity. A matching widget can still point
	# at a different slot, mode or VM by the time its OnClick would fire.
	var captured := _slot_guard
	var field := ""
	if (system_field_release_received.has_connections() or system_field_dispatched.has_connections()) \
			and layout.tree.capture == layout.tree.hit_test(pos):
		field = layout.tree.field_identity(layout.tree.capture)
	var released := layout.release(pos, player.save_scroll_top, save_mode)
	_slot_guard = {}
	player.save_hovered_id = String(player.system_ui_renderer.hit_test_save_load(pos, player.save_scroll_top, save_mode).type)
	player._render_current_state()
	if not captured.is_empty() and captured == commands.slot_target(released):
		var semantic := system_release_action(&"load", released) if owns_system_pointer(&"load") else ""
		if not semantic.is_empty():
			pointer_release_received.emit(&"load", semantic)
			if not field.is_empty():
				system_field_release_received.emit(&"load", field)
		var result := commands.slot_picker(released)
		if not semantic.is_empty():
			system_pointer_dispatched.emit(&"load", semantic, result)
			if not field.is_empty():
				system_field_dispatched.emit(&"load", field, result)


func _update_save_scroll_drag(pos: Vector2i) -> void:
	if pos.x < 0 or pos.y < 0:
		return # Outside the logical viewport: no spurious jump to the top.
	var next := player.system_ui_renderer.save_layout.scroll_top_at_y(pos.y)
	if next != player.save_scroll_top or player.save_hovered_id != "scroll_thumb":
		player.save_scroll_top = next
		player.save_hovered_id = "scroll_thumb"
		player._render_current_state()


func cancel_config_pointer() -> bool:
	var layout := player.system_ui_renderer.config_layout
	if not layout.has_capture():
		return false
	layout.cancel_press()
	player.cfg_hovered_id = ""
	return true


func _config_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		player.close_system_screen()
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	# The layout owns the actual component, not just the semantic setting.
	# Opposite arrows and multiple views of one setting are distinct targets.
	var layout := player.system_ui_renderer.config_layout
	if mb.pressed:
		if layout.has_capture():
			return
		var hit := layout.press(pos)
		if not layout.has_capture():
			return
		if hit.type == "slider_set":
			var field := _owned_slider_field(layout)
			if not field.is_empty() and system_field_drag_received.has_connections():
				system_field_drag_received.emit(&"config", field)
			var clears_hover := layout.hover_may_change_frame(player.cfg_hovered_id)
			player.cfg_hovered_id = hit.id
			if int(hit.value) != player.config_state.get_slider_value(hit.id):
				var result := commands.config(hit)
				if not field.is_empty() and system_field_drag_dispatched.has_connections():
					system_field_drag_dispatched.emit(&"config", field, result)
			elif clears_hover:
				player._render_current_state()
		else:
			player.cfg_hovered_id = _config_hover(hit)
			player._render_current_state()
		return
	if not layout.has_capture():
		return
	if not layout.captured_slider().is_empty():
		var clears_hover := layout.hover_may_change_frame(player.cfg_hovered_id)
		cancel_config_pointer()
		if clears_hover:
			player._render_current_state()
		return # Dropping a drag over a button must not activate it.
	var field := ""
	if (system_field_release_received.has_connections() or system_field_dispatched.has_connections()) \
			and layout.tree.capture == layout.tree.hit_test(pos):
		field = layout.tree.field_identity(layout.tree.capture)
	var released := layout.release(pos)
	player.cfg_hovered_id = _config_hover(player.system_ui_renderer.hit_test_config(pos))
	if released.type == "none":
		player._render_current_state()
	else:
		if released.get("id") == "cfg_exit" and player.sys_return_state == AppState.TITLE:
			# Original Return repaints the released button before the star
			# wipe freezes Config as its source. Publish only that source.
			player._render_current_state()
		var owned := owns_system_pointer(&"config")
		var semantic := system_release_action(&"config", released) if owned else ""
		var field_received: bool = owned and not field.is_empty() and released.type in ["button", "slider_step"]
		if not semantic.is_empty():
			pointer_release_received.emit(&"config", semantic)
		if field_received:
			system_field_release_received.emit(&"config", field)
		var result := commands.config(released)
		if not semantic.is_empty():
			system_pointer_dispatched.emit(&"config", semantic, result)
		if field_received:
			system_field_dispatched.emit(&"config", field, result)


static func _config_hover(hit: Dictionary) -> String:
	# A track handles pointer drags but has no idle focus appearance.
	return "" if hit.get("type") == "slider_set" else String(hit.get("hover", hit.get("id", "")))


func _owned_slider_field(layout: RefCounted) -> String:
	if not (system_field_drag_received.has_connections() or system_field_drag_dispatched.has_connections()) \
			or not owns_system_pointer(&"config") or layout.captured_slider().is_empty():
		return ""
	return layout.tree.field_identity(layout.tree.capture, "THyRGBPanel")


func _update_config_slider_drag(sid: String, pos: Vector2i) -> void:
	if pos.x < 0 or pos.y < 0:
		return
	var value := player.system_ui_renderer.config_slider_value_at(sid, pos.x)
	if value >= 0 and value != player.config_state.get_slider_value(sid):
		var field := _owned_slider_field(player.system_ui_renderer.config_layout)
		var result := commands.config({"type": "slider_set", "id": sid, "value": value})
		if not field.is_empty() and system_field_drag_dispatched.has_connections():
			system_field_drag_dispatched.emit(&"config", field, result)


func _backlog_button(pos: Vector2i, mb: InputEventMouseButton) -> void:
	var backlog := player.system_ui_renderer.backlog
	if mb.button_index != MOUSE_BUTTON_LEFT:
		if mb.pressed:
			match mb.button_index:
				MOUSE_BUTTON_RIGHT:
					backlog.cancel_press()
					commands.backlog("close")
				MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
					var repaint := backlog.has_capture()
					backlog.cancel_press()
					commands.backlog("up" if mb.button_index == MOUSE_BUTTON_WHEEL_UP else "down", repaint)
		return
	if mb.pressed:
		if backlog.has_capture():
			return
		match backlog.press(pos):
			"bar": _backlog_drag(pos)
			"close": commands.backlog("close")
			"up", "down": player._render_current_state()
	elif backlog.has_capture():
		var action := backlog.release(pos)
		if action.is_empty():
			player._render_current_state()
		else:
			# Even a clamped arrow release clears the pressed artwork.
			commands.backlog(action, true)


func _backlog_drag(pos: Vector2i) -> String:
	if pos.x < 0 or pos.y < 0:
		return ""
	var last := maxi(0, player._backlog_count() - KogadoHyMainPlayer.BACKLOG_ROWS)
	return commands.backlog_jump(player.system_ui_renderer.backlog.scroll_at_y(pos.y, last))


func handle_logical_move(logical_pos: Vector2i, allow_ui_enter: bool = true) -> void:
	if player.app_state == AppState.BACKLOG and player.system_ui_renderer.backlog.captured_scroll():
		_backlog_drag(logical_pos)
		return
	if player.app_state == AppState.CONFIG_MENU and not player._config_slider_capture.is_empty():
		_update_config_slider_drag(player._config_slider_capture, logical_pos)
		return
	if player._save_scroll_dragging:
		_update_save_scroll_drag(logical_pos)
		return
	if player.app_state in [AppState.MAP_EXIT, AppState.AVG_EXIT]:
		var hit := player.surface_renderer.hit_test_map_exit(logical_pos)
		if not commands.game_exit_sent and player.surface_renderer.captured_map_exit().is_empty() and hit != _game_exit_hover:
			_game_exit_hover = hit
			player._render_current_state()
		return
	if player._menu_owns_input():
		var menu := player.system_ui_renderer.menu_win
		var hit := player.system_ui_renderer.hit_test_menu_win(logical_pos)
		if menu.set_hovered(hit):
			if _focused and allow_ui_enter and menu.tree.capture.is_empty() and not hit.is_empty():
				commands.ui_sound("menu_enter", hit)
			player._render_current_state()
		return
	if player.app_state == AppState.OPENING:
		return # Decoder or fallback clock owns presentation.
	elif player.app_state == AppState.ENDING:
		player.extra_ui_renderer.render_ending_frame(player.ending_elapsed, player.ending_duration)
	elif player.app_state == AppState.TITLE:
		var hit := player.surface_renderer.hit_test_title(logical_pos, player.title_modal)
		if player.title_pressed.is_empty() and _focused and not commands.title_exit_sent:
			# Keyboard/initial modal focus is not the pointer's OnMouseEnter.
			# Neither a repaint nor a canceled release may synthesize it.
			var key := "" if hit.is_empty() else player.title_modal + ":" + hit
			if key != _title_pointer_cue_key and allow_ui_enter and not hit.is_empty():
				commands.ui_sound("title_enter", player.surface_renderer.title_mouse_enter_event(hit, player.title_modal))
			_title_pointer_cue_key = key
		if player.title_pressed.is_empty() and hit != player.title_hovered:
			player.title_hovered = hit
			player.surface_renderer.render_title_screen(player.title_hovered, player.title_pressed, player.title_modal)
		_move_title_cursor(logical_pos)
	elif player.app_state == AppState.AVG:
		if player.manual_mes_owns_input() or player.surface_renderer.avg_has_capture():
			return
		var st := player.build_avg_render_state()
		var hit := player.surface_renderer.hit_test_avg(logical_pos, st)
		var new_btn := String(hit.get("id", "")) if String(hit.get("type", "")) == "button" else ""
		var changed := false
		if new_btn != player.avg_hovered_btn:
			player.avg_hovered_btn = new_btn
			changed = true
		if String(hit.get("type", "")) == "choice":
			var idx := int(hit.get("index", 0))
			if idx != player.avg_selected_choice:
				player.avg_selected_choice = idx
				changed = true
		if changed:
			player.avg_dirty = true
			player._render_current_state()
	elif player.app_state == AppState.SAVE_MENU or player.app_state == AppState.LOAD_MENU:
		if player.system_ui_renderer.save_layout.has_capture() and not player._save_scroll_dragging:
			return
		var h := player.system_ui_renderer.hit_test_save_load(logical_pos, player.save_scroll_top, player.app_state == AppState.SAVE_MENU)
		var hid := String(h.get("type", ""))
		if hid != player.save_hovered_id:
			player.save_hovered_id = hid
			player._render_current_state()
	elif player.app_state == AppState.CONFIG_MENU:
		if player.system_ui_renderer.config_layout.has_capture():
			return
		var hid := _config_hover(player.system_ui_renderer.hit_test_config(logical_pos))
		if hid != player.cfg_hovered_id:
			player.cfg_hovered_id = hid
			player._render_current_state()
	elif player.app_state == AppState.MAP_SELECT:
		if player._map_pressed >= 0:
			return
		var p := player.extra_ui_renderer.hit_test_map(logical_pos, player._map_mask(), player.map_hovered_place)
		if p != player.map_hovered_place:
			player.map_hovered_place = p
			player._render_current_state()
	elif player.app_state == AppState.SONG_SELECT:
		if player.extra_ui_renderer.captured_song_select().is_empty() and _focused and player.is_visible_in_tree():
			if _set_song_select_hover(player.extra_ui_renderer.hit_test_song_select(logical_pos)):
				player._render_current_state()
	elif player.app_state == AppState.RANKING_MENU:
		if _pointer_allowed() and player.extra_ui_renderer.ranking.move(logical_pos):
			player._render_current_state()
	elif player.app_state == AppState.ALBUM_MENU and player.album_viewing_cg < 0 and not player.extra_ui_renderer.album_has_capture():
		if player.is_inside_tree() and (not _focused or not player.is_visible_in_tree()):
			return
		var renderer := player.extra_ui_renderer
		var dirty := renderer.set_album_button_hover(logical_pos)
		var ah := renderer.hit_test_album(logical_pos, player.album_page)
		# 452FF4 has no unlock test or matching MouseLeave. Only the
		# preview action (453214) checks the number of eligible variants.
		if ah.get("enter", "") == "ThumbNailMouseEnter" and player.album_hovered_slot != int(ah.slot):
			player.album_hovered_slot = int(ah.slot)
			dirty = true
		if dirty:
			player._render_current_state()
	elif player.app_state == AppState.MUSIC_MODE:
		if not player.extra_ui_renderer.captured_music_sel().is_empty() or not _focused or not player.is_visible_in_tree():
			return
		var mh := player.extra_ui_renderer.hit_test_music_sel(logical_pos)
		var hid := String(mh.get("id", "")) if String(mh.get("type", "")) == "action" else ""
		if hid != player.music_sel_hovered:
			player.music_sel_hovered = hid
			player._render_current_state()


func handle_logical_click(logical_pos: Vector2i, button: int = MOUSE_BUTTON_LEFT) -> String:
	if player.app_state in [AppState.MAP_EXIT, AppState.AVG_EXIT]:
		if player.app_state == AppState.AVG_EXIT and button == MOUSE_BUTTON_RIGHT:
			return commands.game_exit("no")
		if button != MOUSE_BUTTON_LEFT or not player.surface_renderer.captured_map_exit().is_empty():
			return ""
		_game_exit_button(logical_pos, true)
		return _game_exit_button(logical_pos, false)
	if player._menu_owns_input():
		var menu := player.system_ui_renderer.menu_win
		# While sliding, do not fall through to the underlying AVG or map input.
		if not menu.is_ready():
			return ""
		if button == MOUSE_BUTTON_RIGHT:
			menu.begin_close()
			player._render_current_state()
			return "menu_close"
		if button == MOUSE_BUTTON_LEFT:
			var action := player.system_ui_renderer.hit_test_menu_win(logical_pos)
			if not action.is_empty() and menu.begin_close(action):
				commands.ui_sound("menu_activate", action)
				player._render_current_state()
				return "menu_" + action
		return ""
	if player.app_state == AppState.OPENING:
		player.finish_opening(OpeningStop.MOUSE_DISMISS)
		return "opening_skip"
	if player.app_state == AppState.ENDING:
		# Only a mouse button press dismisses the ending, not wheel input.
		if button not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			return ""
		player.finish_ending()
		return "ending_skip"
	if player.app_state == AppState.TITLE:
		if commands.title_exit_sent:
			return ""
		if button == MOUSE_BUTTON_RIGHT and player.title_modal != "":
			commands.ui_sound("title_cancel", player.title_modal)
			_title_pointer_cue_key = ""
			player.title_modal = ""
			player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
			return "modal_cancel"
		if button != MOUSE_BUTTON_LEFT or (not player.title_modal.is_empty() and not player.title_pressed.is_empty()):
			return ""
		var hit := player.surface_renderer.hit_test_title(logical_pos, player.title_modal)
		if player.title_modal.is_empty():
			_cancel_title_press()
		return commands.title(hit)

	elif player.app_state == AppState.AVG:
		if player.manual_mes_owns_input():
			if not player.manual_mes_is_hidden() or not Rect2i(0, 0, 640, 480).has_point(logical_pos):
				return ""
			if button == MOUSE_BUTTON_RIGHT:
				# 4377A8: the settled hidden owner can stack MenuWin. The
				# menu consumes input until its own cancel/close completes.
				commands.open_menu_win()
				return "menu_open" if player.avg_menu_open else "menu_unavailable"
			if button == MOUSE_BUTTON_LEFT:
				return "restore_mes" if player.request_manual_mes(true) else ""
			return ""
		if button == MOUSE_BUTTON_WHEEL_UP:
			return "open_backlog" if commands.avg_command("backlog") else ""
		if button == MOUSE_BUTTON_RIGHT:
			commands.open_menu_win()
			return "menu_open" if player.avg_menu_open else "menu_unavailable"
		if button == MOUSE_BUTTON_LEFT and player.avg_mes_visible and player.mode_switch_owns_input():
			if not Rect2i(0, 0, 640, 480).has_point(logical_pos):
				return ""
			# 437798 -> 4369C4: background confirm, no moving control capture.
			player.advance_or_confirm()
			return "advance"
		if not player.avg_mes_visible:
			player.avg_mes_visible = true
			player.avg_dirty = true
			player._render_current_state()
			return "restore_mes"
		var st := player.build_avg_render_state()
		var hit := player.surface_renderer.hit_test_avg(logical_pos, st)
		return commands.avg(hit)

	elif player.app_state == AppState.SAVE_MENU or player.app_state == AppState.LOAD_MENU:
		match button:
			MOUSE_BUTTON_RIGHT: return commands.slot_picker({"type": "close"})
			MOUSE_BUTTON_WHEEL_UP: return commands.slot_picker({"type": "scroll_up"})
			MOUSE_BUTTON_WHEEL_DOWN: return commands.slot_picker({"type": "scroll_down"})
		if player.system_ui_renderer.save_layout.has_capture() or (player.sys_return_state == AppState.MAP_SELECT and button != MOUSE_BUTTON_LEFT):
			return "action_noop"
		var h := player.system_ui_renderer.hit_test_save_load(logical_pos, player.save_scroll_top, player.app_state == AppState.SAVE_MENU)
		if button == MOUSE_BUTTON_LEFT and h.type in ["scroll_thumb", "scroll_track"]:
			_update_save_scroll_drag(logical_pos)
			player.save_hovered_id = ""
			player._render_current_state()
			return "scroll_track"
		return commands.slot_picker(h)

	elif player.app_state == AppState.CONFIG_MENU:
		if button == MOUSE_BUTTON_RIGHT:
			player.close_system_screen()
			return "cfg_exit"
		if button != MOUSE_BUTTON_LEFT or player.system_ui_renderer.config_layout.has_capture():
			return ""
		var h := player.system_ui_renderer.hit_test_config(logical_pos)
		return commands.config(h)

	elif player.app_state == AppState.BACKLOG:
		match button:
			MOUSE_BUTTON_RIGHT: return commands.backlog("close")
			MOUSE_BUTTON_WHEEL_UP: return commands.backlog("up")
			MOUSE_BUTTON_WHEEL_DOWN: return commands.backlog("down")
		if button != MOUSE_BUTTON_LEFT or player.system_ui_renderer.backlog.has_capture():
			return ""
		var hit := player.system_ui_renderer.hit_test_backlog(logical_pos)
		return _backlog_drag(logical_pos) if hit == "bar" else commands.backlog(hit)

	elif player.app_state == AppState.MAP_SELECT:
		if button == MOUSE_BUTTON_RIGHT and commands.try_open_map_menu():
			return "menu_open"
		# Direct scripted clicks represent a complete gesture.
		if button != MOUSE_BUTTON_LEFT or player._map_pressed >= 0:
			return "map_none"
		_map_button(logical_pos, true)
		return _map_button(logical_pos, false)

	elif player.app_state == AppState.SONG_SELECT:
		if button == MOUSE_BUTTON_RIGHT:
			player.enter_title()
			return "ssel_exit"
		if button == MOUSE_BUTTON_LEFT and player.extra_ui_renderer.captured_song_select().is_empty():
			return commands.activate_song_select(player.extra_ui_renderer.hit_test_song_select(logical_pos))
		return ""

	elif player.app_state == AppState.RANKING_MENU:
		if button != MOUSE_BUTTON_LEFT or not player.extra_ui_renderer.ranking.tree.capture.is_empty():
			return ""
		_ranking_button(logical_pos, true)
		return _ranking_button(logical_pos, false)

	elif player.app_state == AppState.ALBUM_MENU:
		if player.extra_ui_renderer.album_has_capture() or not Rect2i(0, 0, 640, 480).has_point(logical_pos):
			return ""
		# 4D8408/4D4BF0 forward raw mouse buttons, unlike wheel (4D8E38).
		# Keep the existing right-back shortcut; 453760 just advances on down.
		if button not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			return ""
		if player.album_viewing_cg >= 0:
			if button != MOUSE_BUTTON_RIGHT and not player.extra_ui_renderer.album_picture_hit(logical_pos):
				return ""
			return commands.album_picture(button == MOUSE_BUTTON_RIGHT)
		if button == MOUSE_BUTTON_RIGHT:
			player.enter_title()
			return "album_exit"
		var ah := player.extra_ui_renderer.hit_test_album(logical_pos, player.album_page)
		if button != MOUSE_BUTTON_LEFT and ah.type != "thumb":
			return ""
		return commands.album(ah)

	elif player.app_state == AppState.MUSIC_MODE:
		if button == MOUSE_BUTTON_RIGHT:
			player.enter_title()
			return "music_exit"
		var mh := player.extra_ui_renderer.hit_test_music_sel(logical_pos)
		return commands.music(mh)
	return ""


# 42F1BC/DC -> 437928: No only dismisses the overlay. Yes asks the host
# to end this session once; never quit an embedding process from the player.
func _game_exit_button(pos: Vector2i, down: bool) -> String:
	if player.app_state not in [AppState.MAP_EXIT, AppState.AVG_EXIT] or commands.game_exit_sent:
		return ""
	var renderer := player.surface_renderer
	if down:
		if not renderer.captured_map_exit().is_empty():
			return ""
		_game_exit_hover = renderer.press_map_exit(pos)
	else:
		var action := renderer.release_map_exit(pos)
		if not action.is_empty():
			return commands.game_exit(action)
		_game_exit_hover = renderer.hit_test_map_exit(pos)
	player._render_current_state()
	return ""


func _handle_key(keycode: int) -> void:
	if player.app_state == AppState.AVG_EXIT:
		if keycode == KEY_ESCAPE:
			commands.game_exit("no")
		return
	if player.app_state == AppState.MAP_EXIT:
		return # 43507C: modal depth 2 only routes keys to an active MenuWin.
	if player._menu_owns_input():
		if keycode == KEY_ESCAPE and player.system_ui_renderer.menu_win.begin_close():
			player._render_current_state()
		return
	if player.app_state == AppState.MAP_SELECT:
		if keycode == KEY_ESCAPE:
			commands.try_open_map_menu()
		return
	if player.app_state == AppState.OPENING:
		player.finish_opening(OpeningStop.KEY_DISMISS)
		return
	if player.app_state == AppState.ENDING:
		if keycode == KEY_ESCAPE or keycode == KEY_ENTER or keycode == KEY_SPACE:
			player.finish_ending()
		return
	if player.app_state == AppState.TITLE:
		if player.title_modal.is_empty():
			if not player.title_pressed.is_empty() and keycode in [KEY_UP, KEY_DOWN, KEY_ENTER, KEY_SPACE, KEY_Z]:
				player.surface_renderer.cancel_title_press()
				player.surface_renderer.render_title_screen(player.title_hovered)
			if keycode == KEY_UP or keycode == KEY_DOWN:
				var actions := player.surface_renderer.get_title_action_ids()
				if not actions.is_empty():
					var focus := actions.find(player.title_hovered)
					var step := 1 if keycode == KEY_DOWN else -1
					focus = 0 if focus < 0 else clampi(focus + step, 0, actions.size() - 1)
					player.title_hovered = actions[focus]
					player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
			elif keycode in [KEY_ENTER, KEY_SPACE, KEY_Z] and player.surface_renderer.get_title_action_ids().has(player.title_hovered):
				commands.title(player.title_hovered)
		elif keycode in [KEY_ENTER, KEY_SPACE, KEY_Z] and player.title_modal == "side":
			player.surface_renderer.cancel_title_press()
			player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
			var chosen_side := player.title_hovered if (player.title_hovered == "dacapo" or player.title_hovered == "alfine") else "dacapo"
			commands.title(chosen_side)
		elif keycode == KEY_ESCAPE:
			commands.ui_sound("title_cancel", player.title_modal)
			_title_pointer_cue_key = ""
			player.title_modal = ""
			player.surface_renderer.render_title_screen(player.title_hovered, "", player.title_modal)
	elif player.app_state == AppState.AVG:
		if player.manual_mes_owns_input():
			if player.manual_mes_is_hidden():
				if keycode == KEY_ESCAPE: # 435127 -> 4372EC
					commands.open_menu_win()
				elif keycode in [KEY_ENTER, KEY_SPACE, KEY_Z, KEY_H]:
					player.request_manual_mes(true)
			return
		match keycode:
			KEY_ENTER, KEY_SPACE, KEY_Z:
				player.advance_or_confirm()
			KEY_UP:
				if player.engine.vm.waiting_choice and player.engine.vm.active_choices.size() > 0:
					player.avg_selected_choice = player.engine.vm.next_choice(player.avg_selected_choice, -1)
					player._render_current_state()
				else:
					commands.avg_command("backlog")
			KEY_DOWN:
				if player.engine.vm.waiting_choice and player.engine.vm.active_choices.size() > 0:
					player.avg_selected_choice = player.engine.vm.next_choice(player.avg_selected_choice, 1)
					player._render_current_state()
			KEY_A:
				commands.avg_command("auto")
			KEY_H:
				if not player.request_manual_mes(false):
					# The existing host shortcut outside native manual MesWin
					# keeps its legacy behavior; this is not a Novel fade.
					player.avg_mes_visible = not player.avg_mes_visible
					player._render_current_state()
			KEY_ESCAPE:
				commands.open_menu_win()
	elif player.app_state == AppState.SAVE_MENU or player.app_state == AppState.LOAD_MENU or player.app_state == AppState.CONFIG_MENU:
		if keycode == KEY_ESCAPE:
			player.close_system_screen()
	elif player.app_state == AppState.BACKLOG:
		if keycode == KEY_ESCAPE:
			player.close_system_screen()
		elif keycode == KEY_UP:
			commands.backlog("up")
		elif keycode == KEY_DOWN:
			commands.backlog("down")
	elif player.app_state == AppState.SONG_SELECT:
		if keycode in [KEY_ESCAPE, KEY_LEFT, KEY_RIGHT, KEY_ENTER, KEY_SPACE] and not player.extra_ui_renderer.captured_song_select().is_empty():
			clear_song_select_pointer()
			player._render_current_state()
		match keycode:
			KEY_ESCAPE: commands.activate_song_select("exit")
			KEY_LEFT: commands.activate_song_select("back")
			KEY_RIGHT: commands.activate_song_select("next")
			KEY_ENTER, KEY_SPACE: commands.activate_song_select("play")
	elif player.app_state == AppState.ALBUM_MENU:
		if keycode == KEY_ESCAPE:
			if player.album_viewing_cg >= 0:
				commands.close_album_picture()
			else:
				player.enter_title()
	elif player.app_state == AppState.MUSIC_MODE:
		if keycode == KEY_ESCAPE:
			player.enter_title()
