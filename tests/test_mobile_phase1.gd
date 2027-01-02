extends SceneTree

## Unit and integration checks for Issue #484 Phase 1 mobile launcher features:
## multi-game bookshelf (Hy + Entis), incremental playtime persistence across
## pause/checkpoint/process-kill, SAF permission badges & batch lookup,
## transactional remove/rollback, light/dark themes, cross-engine double-back
## exit confirmation, and multi-engine landscape cutout layout.

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const Grant := preload("res://addons/urgal_core/platform/android_tree_grant.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const Pe := preload("res://tests/kogado_hy/fixture_pe_forms.gd")
const Hy := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const EntisTest := preload("res://tests/test_entis_hosted_player.gd")

var failures := 0
var checks := 0


class MultiGrants extends UrgalAndroidTreeGrant:
	var active := ""
	var valid_trees := {} # uri -> bool
	var released := []
	var fail_release := false
	var batch_queries := 0
	var single_queries := 0

	func selected_root() -> String:
		return active

	func persisted_read_grants() -> Dictionary:
		batch_queries += 1
		var out := {}
		for k: String in valid_trees.keys():
			if bool(valid_trees[k]):
				out[k] = true
		return out

	func has_read_grant(path: String) -> bool:
		single_queries += 1
		return bool(valid_trees.get(path, false))

	func _permission_state(uri: String) -> int:
		return GRANT_PRESENT if bool(valid_trees.get(uri, false)) else GRANT_ABSENT

	func _take_read_permission(uri: String) -> String:
		valid_trees[uri] = true
		return ""

	func _release_read_permission(uri: String) -> bool:
		if fail_release:
			return false
		valid_trees.erase(uri)
		released.append(uri)
		return true

	func store_tree(uri: String, make_active := true) -> bool:
		if make_active:
			active = uri
		valid_trees[uri] = true
		return true

	func release_tree(path: String) -> bool:
		if fail_release:
			return false
		valid_trees.erase(path)
		released.append(path)
		if active == path:
			active = ""
			for k: String in valid_trees.keys():
				if bool(valid_trees[k]):
					active = k
					break
		return true

	func release_game_tree(path: String, retain_permission: bool, fallback_games: PackedStringArray) -> bool:
		if fail_release:
			return false
		if not retain_permission:
			valid_trees.erase(path)
			released.append(path)
		if active == path:
			active = ""
			for k: String in fallback_games:
				if k != path and bool(valid_trees.get(k, false)):
					active = k
					break
		return true


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func _initialize() -> void:
	call_deferred("_run")


func _wait_ready(view: Variant) -> void:
	for _i in 300:
		await process_frame
		if not view.visible or not view._busy:
			return
	_check(false, "Timed out waiting for mobile library")


static func _make_entis_mobile_fixture(dir: String, finish := false) -> void:
	var sys := dir.path_join("system")
	DirAccess.make_dir_recursive_absolute(sys)
	var noa_header := "456e7469731a0000".hex_decode()
	var id_buf := PackedByteArray()
	id_buf.resize(8)
	id_buf.encode_u32(0, 0x02000400)
	id_buf.encode_u32(4, 0)
	noa_header.append_array(id_buf)
	noa_header.append_array("ERISA-Archive file".to_ascii_buffer())
	noa_header.resize(64)
	for rel: String in [
		"data1.noa", "data2.noa", "sound.noa", "voice.noa",
		"system/frame.noa", "system/option.noa", "system/title.noa",
	]:
		var f := FileAccess.open(dir.path_join(rel), FileAccess.WRITE)
		f.store_buffer(noa_header)
		f.close()
	EntisTest._write_fixture(sys.path_join("yosuga.csx"), finish)


func _test_store_grants_and_rollback(tmp: String) -> void:
	var legacy := tmp.path_join("legacy.cfg")
	var lcfg := ConfigFile.new()
	lcfg.set_value("library", "large", true)
	lcfg.save(legacy)

	var cfg_path := tmp.path_join("library.cfg")
	var s := Store.new(cfg_path, legacy)
	s.load_store()
	_check(s.large_text, "Migrate legacy large text preference")
	_check(s.theme_mode == "light" and s.keep_screen_on and not s.double_back_exit and s.cutout_mode == "safe_area",
		"Expected Phase 1 default preferences")

	var u1 := "content://synthetic/tree/storage%3Ag1"
	var u2 := "content://synthetic/tree/storage%3Ag2"
	s.upsert_game(u1, "Game One", "kogado_hy", 1000)
	s.upsert_game(u2, "Game Two", "entis_gls", 2000)
	s.record_play_session(u1, 95, 3000)
	s.theme_mode = "dark"
	s.keep_screen_on = false
	s.double_back_exit = true
	s.cutout_mode = "centered_full"
	_check(s.save_store(), "Save multi-game store atomically")

	var s2 := Store.new(cfg_path, legacy)
	s2.load_store()
	_check(s2.theme_mode == "dark" and not s2.keep_screen_on and s2.double_back_exit and s2.cutout_mode == "centered_full",
		"Reload persisted theme and habit preferences")
	var ordered := s2.ordered_games()
	_check(ordered.size() == 2 and String(ordered[0].uri) == u1 and int(ordered[0].play_seconds) == 95,
		"Most recently played game appears first with accumulated playtime")
	_check(Store.format_playtime(0) == "尚未游玩", "Zero playtime label")
	_check(Store.format_playtime(45) == "不足 1 分钟", "Sub-minute playtime label")
	_check(Store.format_playtime(720) == "12 分钟", "Minute playtime label")
	_check(Store.format_playtime(4500) == "1 小时 15 分钟", "Hour+minute playtime label")
	_check(Store.format_last_played(3000, 3030) == "刚刚", "Just-now last played label")
	_check(Store.format_last_played(3000, 3900) == "15 分钟前", "Minutes-ago last played label")

	# Transactional rollback: save_store failure on remove_game must keep memory == disk
	var bad_path := tmp.path_join("nonexistent_dir/library.cfg")
	s2.path = bad_path
	_check(not s2.remove_game(u2), "remove_game returns false when config path is unwritable")
	_check(s2.ordered_games().size() == 2 and s2.games.has(u2),
		"Failed remove_game rolls back in-memory entry to match disk")
	s2.path = cfg_path
	_check(s2.remove_game(u2) and s2.ordered_games().size() == 1, "Remove game succeeds on writable path")

	var before := s2.get_game(u1).duplicate(true)
	var before_bytes := FileAccess.get_file_as_bytes(cfg_path)
	var journal := cfg_path + ".new"
	_check(DirAccess.make_dir_absolute(journal) == OK, "Block the real ConfigFile staging name")
	_check(s2.upsert_game(u2, "Ghost", "entis_gls", 4000).is_empty() and not s2.games.has(u2),
		"A failed new installation write must not create a ghost shelf entry")
	_check(s2.upsert_game(u1, "Renamed", "other", 4100, true, "changed").is_empty()
		and s2.get_game(u1) == before, "A failed existing installation write keeps the complete original row")
	_check(s2.record_play_session(u1, 35, 4200).is_empty() and s2.get_game(u1) == before,
		"A failed playtime write cannot advance the in-memory time or timestamp")
	var replacement := before.duplicate(true)
	replacement["title"] = "Replacement"
	_check(not s2.restore_game(replacement) and s2.get_game(u1) == before
		and FileAccess.get_file_as_bytes(cfg_path) == before_bytes,
		"A failed restoration preserves prior memory and persisted bytes")
	_check(DirAccess.remove_absolute(journal) == OK, "Unblock the real ConfigFile staging name")
	_check(int(s2.record_play_session(u1, 35, 4200).get("play_seconds", 0)) == 130,
		"A successful retry counts the same time exactly once")

	# Multi-tree SAF config persistence + write-failure guard
	var grant_cfg := tmp.path_join("grants.cfg")
	var g := Grant.new(grant_cfg)
	_check(g.store_root(u1) and g.store_root(u2), "Store multiple SAF trees")
	_check(g.selected_root() == u2, "Latest stored tree becomes active")
	var trees := g.remembered_trees()
	_check(trees.size() == 2 and trees.has(u1) and trees.has(u2), "Keep previous tree when storing a second game")

	var g_bad := Grant.new(tmp.path_join("missing_grant_dir/grants.cfg"))
	_check(not g_bad.release_tree(u2), "release_tree fails cleanly when config cannot be saved")

	_check(g.release_tree(u2) and g.selected_root() == u1 and g.remembered_trees().size() == 1,
		"Releasing active tree falls back to remaining remembered tree")

	var patch := "content://synthetic/tree/storage%3Apatch"
	var g_roles := Grant.new(tmp.path_join("grant-roles.cfg"))
	_check(g_roles.store_tree(patch, false) and g_roles.store_root(u2) and g_roles.store_root(u1),
		"Store patch-only, next game, and active-game grants in that order")
	if g_roles.has_method("release_game_tree"):
		_check(bool(g_roles.call("release_game_tree", u1, true, PackedStringArray([u2]))),
			"Remove the active game role while its patch role retains read permission")
		var restarted := Grant.new(g_roles.path)
		_check(restarted.selected_root() == u2 and restarted.remembered_trees().has(u1)
			and restarted.remembered_trees().has(patch), "Game and patch ownership survive restarting the grant store")
		_check(bool(restarted.call("release_game_tree", u2, false, PackedStringArray())),
			"Remove the last remembered game")
		_check(restarted.selected_root().is_empty() and not restarted.remembered_trees().has(u2)
			and restarted.remembered_trees().has(patch), "Patch-only permissions never become a selected game")
	else:
		_check(false, "No grant removal path can preserve a patch role while selecting another game")


func _test_multi_engine_ui_habits_and_lifecycle(tmp: String) -> void:
	root.content_scale_size = Vector2i(400, 720)
	var hy := tmp.path_join("hy")
	Hy._make_fixture(hy, false)
	for name in ["EvBG.pak", "EvCG.pak", "EvSE.pak"]:
		Hy._write_pack(hy.path_join(name), "fixture", PackedByteArray([1]))
	Pe.write(hy.path_join("SR.exe"))
	var art := Image.create(200, 100, false, Image.FORMAT_RGBA8)
	art.fill(Color.CORNFLOWER_BLUE)
	var atlas := Image.create(18, 30, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.WHITE)
	Hy._write_pack_entries(hy.path_join("SR.pak"), {
		"FixtureBackground": art.save_png_to_buffer(),
		"FixtureButton": atlas.save_png_to_buffer(),
	})

	var entis := tmp.path_join("entis")
	_make_entis_mobile_fixture(entis, false)

	var tree_hy := "content://synthetic/tree/storage%3Ahy1"
	var tree_entis := "content://synthetic/tree/storage%3Aentis1"
	var grants := MultiGrants.new()
	var patch_only := "content://synthetic/tree/storage%3Ashared-patch"
	grants.valid_trees[patch_only] = true
	var host := Launcher.instantiate() as UrgalLauncher
	root.add_child(host)
	host._start_mobile(grants, func(uri: String) -> String:
		if uri == tree_hy:
			return hy
		if uri == tree_entis:
			return entis
		return ""
	)
	var view: Variant = host.mobile.library
	var ui_cfg := tmp.path_join("ui-lib.cfg")
	view.store = Store.new(ui_cfg, tmp.path_join("ui-legacy.cfg"))
	view._settings_panel.store = view.store
	view.store.load_store()
	view._apply_appearance()
	await _wait_ready(view)

	# Deterministic clock for playtime & double-back verification (no direct _session_accum_ms edits)
	var fake_now := [10000]
	host.mobile.clock_msec = func() -> int: return int(fake_now[0])

	# Theme switching & settings save-failure rollback (P2-5)
	_check(not view.is_dark_theme() and view._fill.color == ThemeUtil.LIGHT["bg"], "Default to light paper theme")
	view._settings_button.pressed.emit()
	await process_frame
	_check(view._settings_panel.visible and not view._stack.visible, "Open mobile settings panel")
	view._font_panel.closed.emit() # A delayed signal from an inactive view.
	_check(view._settings_panel.visible and not view._stack.visible, "An inactive panel cannot close the live settings page")
	if not view._settings_panel.visible:
		view._settings_button.pressed.emit()
	view._manage_panel.filter_panel_requested.emit(tree_hy)
	_check(view._settings_panel.visible and not view._filter_panel.visible,
		"A stale manage-page request cannot open filters on top of settings")
	if not view._settings_panel.visible:
		view._settings_button.pressed.emit()

	view.store.path = tmp.path_join("no_such_dir/ui-lib.cfg")
	view._settings_panel._theme_dark.pressed.emit()
	await process_frame
	_check(view.store.theme_mode == "light" and view._settings_panel._error_label.visible,
		"Settings save failure rolls back preference and shows error")
	view.store.path = ui_cfg
	view._settings_panel._theme_dark.pressed.emit()
	await process_frame
	_check(view.is_dark_theme() and view._fill.color == ThemeUtil.DARK["bg"] and not view._settings_panel._error_label.visible,
		"Switch to dark night-reading theme clears error")
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(not view._settings_panel.visible and view._stack.visible, "Back closes settings panel")

	# Large text propagation
	view._type_button.pressed.emit()
	await process_frame
	_check(view._font_panel._sample.get_theme_font_size("font_size") == ThemeUtil.scale_px(21, true),
		"Large text scales font preview sample")
	_check(view._settings_panel._heading.get_theme_font_size("font_size") == ThemeUtil.scale_px(28, true),
		"Large text scales settings heading")
	view._type_button.pressed.emit()
	view._settings_panel._theme_light.pressed.emit()
	await process_frame

	# Enable double-back guard
	view._settings_panel._double_back_btn.pressed.emit()
	_check(view.store.double_back_exit, "Enable double-back guard")

	# 1) Launch Hy and verify P1-1 (in-game Back != exit; Title Back == double-back),
	#    P1-4 (checkpoint + pause + simulated process kill + no double-counting)
	view._selected(true, [tree_hy], 0)
	await _wait_ready(view)
	_check(view._status_badge.visible and view._status_badge_label.text == "待确认授权",
		"Freshly picked folder shows pending badge")
	# P2-4: top SAF badge recolors immediately when toggling dark theme
	var light_badge_bg: Color = (view._status_badge.get_theme_stylebox("panel") as StyleBoxFlat).bg_color
	view._settings_panel._theme_dark.pressed.emit()
	await process_frame
	var dark_badge_bg: Color = (view._status_badge.get_theme_stylebox("panel") as StyleBoxFlat).bg_color
	_check(light_badge_bg != dark_badge_bg and dark_badge_bg == ThemeUtil.DARK["badge_new_bg"],
		"Top SAF status badge recolors on theme switch")
	view._settings_panel._theme_light.pressed.emit()
	await process_frame

	var launched_identity := host.registry.detect_game(hy)
	var launch_write := ui_cfg + ".new"
	_check(DirAccess.make_dir_absolute(launch_write) == OK, "Block the initial library registration write")
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_engine != null and host.active_engine.get_engine_id() == "kogado_hy" and not view.visible,
		"Launch Hy into active session")
	_check(view.store.get_game(tree_hy).is_empty(), "A failed initial registration must not publish a ghost row")
	_check(DirAccess.remove_absolute(launch_write) == OK, "Leave the live game running and restore library writes")
	# UI metadata can move on independently; the checkpoint belongs to the launched installation.
	view._last_title = "Unrelated shelf title"
	view._last_engine_id = "unrelated_engine"

	# P1-1: Hy in-game / modal Back must NOT trigger exit toast or exit
	var hy_player: Variant = host.active_player
	hy_player.title_modal = "settings"
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(host.active_engine != null and not host.mobile._toast_panel.visible,
		"Hy non-title/modal Back forwards ESC immediately without showing exit toast")
	hy_player.title_modal = ""

	# P1-4: Real lifecycle playtime persistence (periodic checkpoint + pause + simulated process kill)
	fake_now[0] += 31000 # +31s foreground -> triggers 30s periodic checkpoint
	host.mobile._process(0.016)
	var after_ckpt := Store.new(ui_cfg, tmp.path_join("ui-legacy.cfg"))
	after_ckpt.load_store()
	_check(int(after_ckpt.get_game(tree_hy).get("play_seconds", 0)) == 31,
		"Periodic checkpoint persists playtime to disk while running")
	var registered := after_ckpt.get_game(tree_hy)
	_check(launched_identity.matched and String(registered.get("engine_id", "")) == String(launched_identity.engine_id)
		and String(registered.get("game_id", "")) == String(launched_identity.game_id)
		and String(registered.get("title", "")) == String(launched_identity.title),
		"Recovering the first checkpoint must persist the exact launched title and identity, not a blank or current UI row")

	fake_now[0] += 15000 # +15s foreground before pause
	var blocked_write := ui_cfg + ".new"
	_check(DirAccess.make_dir_absolute(blocked_write) == OK, "Block one live playtime checkpoint")
	host.mobile._persist_playtime()
	_check(host.mobile._session_accum_ms == 15000 and int(view.store.get_game(tree_hy).play_seconds) == 31,
		"Failed live checkpoint leaves pending time and never advances the saved shelf row")
	_check(DirAccess.remove_absolute(blocked_write) == OK, "Allow the paused checkpoint to retry")
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var after_pause := Store.new(ui_cfg, tmp.path_join("ui-legacy.cfg"))
	after_pause.load_store()
	_check(int(after_pause.get_game(tree_hy).get("play_seconds", 0)) == 46,
		"Background pause persists incremental playtime to survive process kill")

	# Repeated pause & long background interval must NOT double-count or include background time
	fake_now[0] += 10000
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	fake_now[0] += 90000 # 100s total in background
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_RESUMED) # duplicate resume
	fake_now[0] += 15000 # +15s foreground after resume

	# P1-1: Hy Title Back with double_back_exit enabled
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(host.active_engine != null and host.mobile._toast_panel.visible,
		"First Title Back shows confirmation toast and keeps Hy running")
	fake_now[0] += 500
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	await _wait_ready(view)
	_check(host.active_engine == null and view.visible and not host.mobile._toast_panel.visible,
		"Second Title Back within window exits Hy to bookshelf")
	var after_exit := Store.new(ui_cfg, tmp.path_join("ui-legacy.cfg"))
	after_exit.load_store()
	_check(int(after_exit.get_game(tree_hy).get("play_seconds", 0)) == 61,
		"Total persisted playtime equals 31 + 15 + 15 = 61s with zero background/duplicate inflation")

	# 2) Launch Entis consecutively and verify P1-3 (landscape cutout bounds on Entis)
	view._selected(true, [tree_entis], 0)
	await _wait_ready(view)
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_engine != null and host.active_engine.get_engine_id() == "entis_gls" and host.active_player != null,
		"Launch Entis consecutively from mobile bookshelf")

	var entis_player: Variant = host.active_player
	var inset_bounds := Rect2(48, 0, 1184, 760)
	var full_bounds := Rect2(0, 0, 1280, 800)
	host.active_engine.layout_mobile_player(inset_bounds)
	var safe_rect_insets: Rect2 = entis_player.call("_native_canvas_safe_rect")
	_check(safe_rect_insets.is_equal_approx(inset_bounds),
		"Entis honors safe_area mobile layout bounds")
	host.active_engine.layout_mobile_player(full_bounds)
	var safe_rect_full: Rect2 = entis_player.call("_native_canvas_safe_rect")
	_check(safe_rect_full.is_equal_approx(full_bounds),
		"Entis honors centered_full mobile layout bounds")

	# P1-1: Entis Back does NOT falsely show exit toast while game handles its own Back,
	# and natural authored exit (_finish_native_application) cleanly returns even with double_back_exit=true
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(host.active_engine != null and not host.mobile._toast_panel.visible,
		"Entis Back does not falsely show host exit toast")
	entis_player.call("_finish_native_application")
	await process_frame
	await _wait_ready(view)
	_check(host.active_engine == null and view.visible,
		"Entis authored exit returns cleanly to bookshelf")

	# Shelf now holds BOTH Hy and Entis; verify P3-1 batch query (1 batch call, 0 single calls during rebuild)
	grants.batch_queries = 0
	grants.single_queries = 0
	view._rebuild_shelf()
	await process_frame
	_check(view._shelf_list.get_child_count() == 2 and grants.batch_queries == 1 and grants.single_queries == 0,
		"Shelf rebuild uses single batch persisted_read_grants() query across all games")

	# Switch back to Hy directly from the shelf card
	view._select_saved_game(tree_hy, true)
	await _wait_ready(view)
	_check(host.active_engine != null and host.active_engine.get_engine_id() == "kogado_hy",
		"Reopen Hy directly from multi-game shelf")
	host.stop_game()
	await _wait_ready(view)

	# P2-1: Revoking non-active shelf game's grant refreshes badge on RESUMED
	grants.valid_trees[tree_entis] = false
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame
	var found_warn := false
	for card: Node in view._shelf_list.get_children():
		for node: Node in card.find_children("*", "Label", true, false):
			if node is Label and node.text == "需重新授权":
				found_warn = true
				break
	_check(found_warn, "Resuming foreground refreshes SAF badges for all shelf entries")
	grants.valid_trees[tree_entis] = true
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await process_frame

	# P1-2: Failed release_tree rolls back library store and shows error
	grants.fail_release = true
	view._remove_saved_game(tree_hy)
	await process_frame
	_check(view.store.games.has(tree_hy) and view._shelf_list.get_child_count() == 2 and view._message.visible,
		"Failed SAF release rolls back store removal and reports error")
	grants.fail_release = false

	# P2-2: Removing active game (tree_hy) when fallback game (tree_entis) has valid grant
	# auto-validates tree_entis instead of showing 'SAF 权限已失效'
	_check(view.store.add_extra_patch_dir(tree_entis, tree_hy)
		and view.store.add_extra_patch_dir(tree_entis, patch_only), "Game B uses both a shared tree and a patch-only tree")
	view._remove_saved_game(tree_hy)
	await _wait_ready(view)
	_check(view._shelf_list.get_child_count() == 1 and not grants.released.has(tree_hy)
		and grants.has_read_grant(tree_hy) and view.current == tree_entis and view.candidate == tree_entis
		and view._status_badge_label.text == "SAF 权限正常",
		"Removing active A retains B's patch permission and opens B, not a patch-only tree")

	view._open_manage(tree_entis)
	view._manage_panel._filter_btn.pressed.emit()
	_check(view._filter_panel.visible and not view._manage_panel.visible, "Management opens filters for its current game")
	view._settings_panel.closed.emit()
	_check(view._filter_panel.visible and not view._stack.visible, "A hidden top-level page cannot close the nested filter page")
	if not view._filter_panel.visible:
		view._open_manage(tree_entis)
		view._manage_panel._filter_btn.pressed.emit()
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check(view._manage_panel.visible and not view._filter_panel.visible and not view._stack.visible,
		"System Back from nested filters restores management, not the shelf or another game")
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check(view._stack.visible and not view._manage_panel.visible, "Second Back returns to the shelf")
	view._font_button.pressed.emit()
	view._font_panel._picking = true # A native file dialog owns the pending selection.
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check(view._font_panel.visible and not view._stack.visible, "Pending font picker consumes Back without leaving its page")
	view._font_panel._picking = false
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check(view._stack.visible and not view._font_panel.visible, "After picker completion Back closes the same font page")
	host.free()


func _run() -> void:
	var temp := DirAccess.create_temp("urgal-mobile-phase1")
	var tmp := temp.get_current_dir()
	_test_store_grants_and_rollback(tmp)
	await _test_multi_engine_ui_habits_and_lifecycle(tmp)
	print("Phase 1 mobile checks: ", checks, "; failures=", failures)
	quit(1 if failures else 0)
