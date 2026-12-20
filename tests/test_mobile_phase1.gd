extends SceneTree

## Unit and integration checks for Issue #484 Phase 1 mobile launcher features:
## multi-game bookshelf, playtime tracking, SAF permission badges, light/dark
## night-reading theme, unified typography, and mobile gameplay habits.

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const Grant := preload("res://addons/urgal_core/platform/android_tree_grant.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const Pe := preload("res://tests/kogado_hy/fixture_pe_forms.gd")
const Hy := preload("res://tests/kogado_hy/test_hy_launcher.gd")

var failures := 0
var checks := 0


class MultiGrants:
	var active := ""
	var valid_trees := {} # uri -> bool
	var released := []

	func selected_root() -> String:
		return active

	func has_read_grant(path: String) -> bool:
		return bool(valid_trees.get(path, false))

	func remember_tree(path: String) -> String:
		active = path
		valid_trees[path] = true
		return ""

	func release_tree(path: String) -> bool:
		valid_trees.erase(path)
		released.append(path)
		if active == path:
			active = ""
			for k: String in valid_trees.keys():
				if bool(valid_trees[k]):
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


func _test_store_and_grants(tmp: String) -> void:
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
	_check(s2.remove_game(u2) and s2.ordered_games().size() == 1, "Remove game from store")

	# Multi-tree SAF config persistence
	var grant_cfg := tmp.path_join("grants.cfg")
	var g := Grant.new(grant_cfg)
	_check(g.store_root(u1) and g.store_root(u2), "Store multiple SAF trees")
	_check(g.selected_root() == u2, "Latest stored tree becomes active")
	var trees := g.remembered_trees()
	_check(trees.size() == 2 and trees.has(u1) and trees.has(u2), "Keep previous tree when storing a second game")
	_check(g.release_tree(u2) and g.selected_root() == u1 and g.remembered_trees().size() == 1,
		"Releasing active tree falls back to remaining remembered tree")


func _test_ui_theme_shelf_and_habits(tmp: String) -> void:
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

	var tree1 := "content://synthetic/tree/storage%3Ahy1"
	var tree2 := "content://synthetic/tree/storage%3Ahy2"
	var grants := MultiGrants.new()
	var host := Launcher.instantiate() as UrgalLauncher
	root.add_child(host)
	host._start_mobile(grants, func(uri: String) -> String: return hy if uri in [tree1, tree2] else "")
	var view: Variant = host.mobile.library
	view.store = Store.new(tmp.path_join("ui-lib.cfg"), tmp.path_join("ui-legacy.cfg"))
	view._settings_panel.store = view.store
	view.store.load_store()
	view._apply_appearance()
	await _wait_ready(view)

	# Theme switching & large text propagation to font and settings panels
	_check(not view.is_dark_theme() and view._fill.color == ThemeUtil.LIGHT["bg"], "Default to light paper theme")
	view._settings_button.pressed.emit()
	await process_frame
	_check(view._settings_panel.visible and not view._stack.visible, "Open mobile settings panel")
	view._settings_panel._theme_dark.pressed.emit()
	await process_frame
	_check(view.is_dark_theme() and view._fill.color == ThemeUtil.DARK["bg"], "Switch to dark night-reading theme")
	# Back closes settings panel
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(not view._settings_panel.visible and view._stack.visible, "Back closes settings panel")

	# Large text propagates to font_panel and settings_panel
	view._type_button.pressed.emit()
	await process_frame
	_check(view._font_panel._sample.get_theme_font_size("font_size") == ThemeUtil.scale_px(21, true),
		"Large text scales font preview sample")
	_check(view._settings_panel._heading.get_theme_font_size("font_size") == ThemeUtil.scale_px(28, true),
		"Large text scales settings heading")
	view._type_button.pressed.emit()
	view._settings_panel._theme_light.pressed.emit()
	await process_frame

	# Launch first game, verify shelf entry + double-back guard + playtime recording
	view._settings_panel._double_back_btn.pressed.emit()
	_check(view.store.double_back_exit, "Enable double-back guard")

	view._selected(true, [tree1], 0)
	await _wait_ready(view)
	_check(view._status_badge.visible and view._status_badge_label.text == "待确认授权",
		"Freshly picked folder shows pending badge")
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_engine != null and not view.visible, "Launch game into active session")

	# First Back press with double-back guard enabled must NOT exit, and must show toast
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(host.active_engine != null and host.mobile._toast_panel.visible,
		"First Back shows confirmation toast and keeps game running")
	# Simulate foreground elapsed time and press Back a second time within window
	host.mobile._session_accum_ms += 125000
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	await _wait_ready(view)
	_check(host.active_engine == null and view.visible and not host.mobile._toast_panel.visible,
		"Second Back within window exits to library and hides toast")
	var saved_entry: Dictionary = view.store.get_game(tree1)
	_check(int(saved_entry.get("play_seconds", 0)) >= 125 and int(saved_entry.get("last_played_unix", 0)) > 0,
		"Session return persists foreground playtime and timestamp")
	_check(view._shelf_box.visible and view._shelf_list.get_child_count() == 1,
		"Multi-game shelf displays launched game")
	_check(view._status_badge_label.text == "SAF 权限正常", "Valid grant shows healthy SAF badge")

	# Add second game and verify multi-game shelf + expired SAF badge on first game
	view.store.upsert_game(tree2, "Second Title", "entis_gls", 10)
	grants.valid_trees[tree2] = false
	view._rebuild_shelf()
	await process_frame
	_check(view._shelf_list.get_child_count() == 2, "Shelf shows both games")
	var second_card: Node = view._shelf_list.get_child(1)
	var found_warn := false
	for node: Node in second_card.find_children("*", "Label", true, false):
		if node is Label and node.text == "需重新授权":
			found_warn = true
			break
	_check(found_warn, "Revoked shelf game displays visible SAF reauthorization badge")

	# Removing second game updates shelf and calls release_tree
	view._remove_saved_game(tree2)
	await process_frame
	_check(view._shelf_list.get_child_count() == 1 and grants.released.has(tree2),
		"Removing game cleans store and releases SAF tree")

	host.free()


func _run() -> void:
	var temp := DirAccess.create_temp("urgal-mobile-phase1")
	var tmp := temp.get_current_dir()
	_test_store_and_grants(tmp)
	await _test_ui_theme_shelf_and_habits(tmp)
	print("Phase 1 mobile checks: ", checks, "; failures=", failures)
	quit(1 if failures else 0)
