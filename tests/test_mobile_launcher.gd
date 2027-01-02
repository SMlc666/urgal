extends SceneTree

## Actual Urgal scene and both hosted players; only system picker and grant
## persistence are simulated. Run with an isolated user://.
const Pe := preload("res://tests/kogado_hy/fixture_pe_forms.gd")
const Hy := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Entis := preload("res://tests/test_entis_hosted_player.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const Importer := preload("res://engines/entis_gls/generated/scripts/android_game_import.gd")
var failures := 0


class Grants extends UrgalAndroidTreeGrant:
	var saved := ""
	var valid := true
	var fail := false
	var fail_commit := false
	var fail_stage_release := false
	var unknown_state := false
	var writes := 0
	var attempts := 0
	var permissions := {}
	var taken := PackedStringArray()
	var stage_releases := PackedStringArray()
	var release_observations := []
	var stage_observations := []
	var commit_observations := []
	var host_ref: WeakRef

	func watch_host(host: UrgalLauncher) -> void:
		host_ref = weakref(host)

	func _has_live_owner() -> bool:
		var host: UrgalLauncher = host_ref.get_ref() if host_ref != null else null
		return host != null and host.active_engine != null and is_instance_valid(host.active_player)

	func selected_root() -> String:
		return saved

	func persisted_read_grants() -> Dictionary:
		if unknown_state:
			return {}
		var snapshot := permissions.duplicate()
		if not saved.is_empty():
			if valid:
				snapshot[saved] = true
			else:
				snapshot.erase(saved)
		return snapshot

	func _permission_state(uri: String) -> int:
		if unknown_state:
			return GRANT_UNKNOWN
		if uri == saved and not valid:
			return GRANT_ABSENT
		return GRANT_PRESENT if permissions.has(uri) or (uri == saved and valid) else GRANT_ABSENT

	func _take_read_permission(uri: String) -> String:
		stage_observations.append({"uri": uri, "previous": saved, "live_owner": _has_live_owner()})
		if fail:
			return "授权未保留"
		taken.append(uri)
		permissions[uri] = true
		if uri == saved:
			valid = true
		return ""

	func _release_read_permission(uri: String) -> bool:
		if fail_stage_release:
			return false
		stage_releases.append(uri)
		release_observations.append({"uri": uri, "live_owner": _has_live_owner()})
		permissions.erase(uri)
		if uri == saved:
			valid = false
		return true

	func store_tree(uri: String, make_active := true) -> bool:
		# The real normal picker must not commit a selected directory until
		# a real hosted engine/player exists and its exact grant was staged.
		attempts += 1
		commit_observations.append({"uri": uri, "previous": saved, "live_owner": _has_live_owner(),
			"grant_present": has_read_grant(uri)})
		if fail_commit:
			return false
		writes += 1
		if make_active:
			saved = uri
			valid = true
		permissions[uri] = true
		return true


# Observe admission inside the ordinary engine boot, then perform the real
# authored Hy startup. No mock VM, alternate launch path, or bypass.
class GrantWitnessHy extends UrgalKogadoHyEngine:
	var grant_transport: Grants
	var expected_uri := ""
	var grant_at_boot := false
	var metadata_at_boot := ""
	var runtime_observations: Array
	var runtime_fault := ""

	func mobile_runtime_capability() -> Dictionary:
		runtime_observations.append({
			"main":OS.get_thread_caller_id()==OS.get_main_thread_id(),
			"grant":grant_transport.has_read_grant(expected_uri),
			"previous":grant_transport.selected_root()
		})
		return {"ok":true}

	func boot(p_game_dir: String) -> Error:
		grant_at_boot = grant_transport.has_read_grant(expected_uri)
		metadata_at_boot = grant_transport.selected_root()
		return super.boot(p_game_dir)

	func host_tick(delta: float) -> Dictionary:
		if not runtime_fault.is_empty():
			return {"error":runtime_fault}
		return super.host_tick(delta)


func _check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		push_error(reason)


func _initialize() -> void:
	if OS.get_cmdline_user_args() == PackedStringArray(["--test-session-compositor"]):
		call_deferred("_run_session_compositor")
	else:
		call_deferred("_run")


func _check_session_compositor() -> void:
	var fixture := DirAccess.create_temp("urgal-owned-compositor")
	_check(fixture != null, "create independent generated cross-engine compositor fixture")
	if fixture == null:
		return
	var base := fixture.get_current_dir()
	var hy := base.path_join("hy")
	var entis := base.path_join("entis")
	Hy._make_fixture(hy)
	DirAccess.make_dir_recursive_absolute(entis.path_join("system"))
	var entry := entis.path_join("system/yosuga.csx")
	var f := FileAccess.open(entry, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([1, 2, 3]))
	f.close()

	var host := Launcher.instantiate() as UrgalLauncher
	root.add_child(host)
	host.save_root = base.path_join("saves")
	var idle := host.compositor
	idle.configure_resolution(321, 123)
	_check(host.boot_game_dir(hy).ok, "launch a real generated Hy owner before cross-engine replacement")
	var first := host.active_player as KogadoHyMainPlayer
	var first_engine := host.active_engine
	var first_layer := host.compositor
	_check(first != null and first.engine.compositor == first_layer and first_layer != idle
		and first_layer.logical_size == Vector2i(640, 480) and idle.logical_size == Vector2i(321, 123),
		"the initial active compositor is owned by the committed Hy session, not the idle host")
	var child_count := host.get_child_count()
	# Entis detection and core boot configure 1280x800, then the corrupt
	# actual CSX causes its player initialization to fail. The existing
	# visible Hy owner's compositor must never have been touched.
	var failed := host.boot_game_dir(entis)
	print("SESSION_COMPOSITOR_FAILED_CANDIDATE_SIZE=", first_layer.logical_size)
	_check(not failed.ok and failed.detection.engine_id == "entis_gls" and host.active_player == first
		and host.active_engine == first_engine and first_engine.is_booted and host.compositor == first_layer
		and first_layer.logical_size == Vector2i(640, 480) and host.get_child_count() == child_count
		and first.is_title_boot_ready(), "a failed real Entis candidate cannot resize or detach the current Hy compositor")
	Entis._write_fixture(entry)
	_check(host.boot_game_dir(entis).ok, "the corrected generated Entis installation commits normally")
	var second := host.active_player
	var second_layer := host.compositor
	_check(second != null and second != first and host.active_engine is UrgalEntisGlsEngine
		and host.active_engine.compositor == second_layer and second_layer != first_layer and second_layer != idle
		and second_layer.logical_size == Vector2i(1280, 800)
		and first_layer.is_queued_for_deletion() and first_layer.get_parent() == null and first_engine.compositor == null,
		"successful replacement commits only its own compositor and retires exactly the old owner")
	host.stop_game()
	_check(host.active_player == null and host.compositor == idle and idle.logical_size == Vector2i(321, 123)
		and second_layer.is_queued_for_deletion() and second_layer.get_parent() == null,
		"stopping retires the committed compositor and returns the separate idle placeholder")
	await process_frame
	_check(not is_instance_valid(first_layer) and not is_instance_valid(second_layer) and is_instance_valid(idle),
		"deferred destruction releases both retired session compositors, never the idle owner")
	host.queue_free()
	await process_frame


func _run_session_compositor() -> void:
	await _check_session_compositor()
	print("SESSION_COMPOSITOR_OWNERSHIP=%s" % ("PASS" if failures == 0 else "FAIL"))
	quit(0 if failures == 0 else 1)


func _wait_ready(view: Variant) -> void:
	for i in 300:
		await process_frame
		if not view.visible or not view._busy:
			return
	_check(false, "Timed out waiting for mobile picker")


func _write_probe_marker(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	_check(file != null, "Write generated directory marker")
	if file != null:
		file.store_buffer(bytes)
		file.close()


func _check_siglus_mobile_preflight(host: UrgalLauncher, view: Variant, grants: Grants,
		base: String, hy: String, tree: String, locations: Dictionary) -> void:
	# These are generated layout markers, not executable Siglus games. A
	# mapped synthetic tree exercises the ordinary picker path; it is not a
	# physical Android document-provider acceptance.
	var previous := view.store.games.duplicate(true) as Dictionary
	var prior_grants := [grants.saved, grants.writes, grants.attempts, grants.valid]
	var prior_current: String = view.current
	var cases := [
		["siglus_dat", "siglus", "SiglusEngine", {"Scene.pck": "PCK", "Gameexe.dat": "DAT"}],
		["siglus_generated", "siglus", "SiglusEngine", {"Scene.pck": "PCK", "Gameexe.ini": "INI"}],
		["siglus_lower", "siglus", "SiglusEngine", {"scene.pck": "PCK"}],
		["reallive", "reallive", "RealLive", {"Gameexe.ini": "INI", "SEEN0000.TXT": "d0010000".hex_decode()}],
		["avg32", "avg32", "AVG32", {"Gameexe.ini": "INI", "DAT/SEEN0000.TXT": "TPC32"}],
		["uk2", "uk2", "UK2", {"UK2.CFG": "generated marker"}],
	]
	for spec: Array in cases:
		var path := base.path_join(String(spec[0]))
		var uri := "content://synthetic/tree/storage%%3A%s" % String(spec[0])
		var files: Dictionary = spec[3]
		for leaf: String in files:
			var raw: Variant = files[leaf]
			var bytes: PackedByteArray = raw if raw is PackedByteArray else String(raw).to_utf8_buffer()
			_write_probe_marker(path.path_join(leaf), bytes)
		var detected := host.registry.detect_game(path)
		_check(detected.get("engine_id") == "siglus" and detected.details.get("family") == spec[1],
			"Generated %s marker follows the ordinary detector" % spec[0])
		var direct := host.registry.inspect_mobile_directory(path)
		_check(not direct.ok and String(direct.get("reason", "")).contains(String(spec[2]))
			and String(direct.get("reason", "")).contains("尚未"),
			"%s is recognized on mobile but does not claim launch support" % spec[0])
		locations[uri] = path
		view._selected(true, [uri], 0)
		await _wait_ready(view)
		_check(view._message.visible and view._message.text == direct.get("reason")
			and view.candidate == tree and view.current == prior_current and host.active_engine == null,
			"Rejected %s preview keeps the previous usable game and its reason" % spec[0])
		_check([grants.saved, grants.writes, grants.attempts, grants.valid] == prior_grants
			and view.store.games == previous and view.store.get_game(uri).is_empty(),
			"Rejected %s preview cannot grant or register an unplayable game" % spec[0])

	# A stray data filename is a weak desktop candidate, not an independently
	# recognized scene layout that may hide a valid mobile game.
	_write_probe_marker(hy.path_join("Gameexe.dat"), "unrelated generated marker".to_utf8_buffer())
	var weak := host.registry.inspect_mobile_directory(hy)
	_check(weak.ok and weak.get("engine_id") == "kogado_hy", "Weak Gameexe.dat cannot hide valid Hy or its engine identity")
	_write_probe_marker(hy.path_join("Scene.pck"), "generated second layout".to_utf8_buffer())
	var mixed := host.registry.inspect_mobile_directory(hy)
	_check(not mixed.ok and String(mixed.get("reason", "")).contains("多款游戏"),
		"Two independently recognizable engine layouts must be refused as ambiguous")
	_check(DirAccess.remove_absolute(hy.path_join("Gameexe.dat")) == OK
		and DirAccess.remove_absolute(hy.path_join("Scene.pck")) == OK, "Restore generated Hy layout")

	# Missing and malformed companion files must not be advertised as Siglus family.
	var unknown := base.path_join("weak_marker")
	_write_probe_marker(unknown.path_join("Gameexe.dat"), "not a scene".to_utf8_buffer())
	_write_probe_marker(unknown.path_join("Gameexe.ini"), "INI".to_utf8_buffer())
	_write_probe_marker(unknown.path_join("SEEN0000.TXT"), "bad header".to_utf8_buffer())
	var invalid := host.registry.inspect_mobile_directory(unknown)
	_check(not invalid.ok and not String(invalid.get("reason", "")).contains("已识别"),
		"Generic marker or malformed scenario cannot claim mobile layout recognition")
	await _check_mobile_runtime_admission(host, view, grants, base, tree, locations)


# The fixture verifies the real normal shelf's worker/main boundary, not an
# Android feature override or a simulated pass for an unsupported game core.
class MobileRuntimeFixture extends UrgalEngine:
	var state: Dictionary
	var marker := ""
	var reported_id := ""

	func get_engine_id() -> String:
		return reported_id

	func matches_mobile_directory(path: String) -> bool:
		return FileAccess.file_exists(UrgalResourcePath.child(path, marker))

	func validate_mobile_directory(path: String) -> Dictionary:
		state.validation_threads.append(OS.get_thread_caller_id())
		return {"ok": matches_mobile_directory(path), "title": "Generated runtime fixture", "reason": "Missing fixture"}

	func mobile_runtime_capability() -> Dictionary:
		state.runtime_threads.append(OS.get_thread_caller_id())
		return {"ok": bool(state.allow), "reason": "Runtime capability refused by generated fixture"}


func _check_mobile_runtime_admission(host: UrgalLauncher, view: Variant, grants: Grants,
		base: String, previous: String, locations: Dictionary) -> void:
	var path := base.path_join("runtime-admission")
	var tree := "content://synthetic/tree/storage%3Aruntime-admission"
	_write_probe_marker(path.path_join("runtime.fixture"), "fixture".to_utf8_buffer())
	locations[tree] = path
	var state := {"allow": false, "factory_threads": [], "validation_threads": [], "runtime_threads": []}
	var unrelated := {"allow": true, "factory_threads": [], "validation_threads": [], "runtime_threads": []}
	host.registry.register_engine("runtime_fixture_factory", func() -> UrgalEngine:
		state.factory_threads.append(OS.get_thread_caller_id())
		var adapter := MobileRuntimeFixture.new()
		adapter.state = state
		adapter.marker = "runtime.fixture"
		adapter.reported_id = "runtime_fixture_reported"
		return adapter)
	host.registry.register_engine("unrelated_fixture_factory", func() -> UrgalEngine:
		unrelated.factory_threads.append(OS.get_thread_caller_id())
		var adapter := MobileRuntimeFixture.new()
		adapter.state = unrelated
		adapter.marker = "unrelated.fixture"
		adapter.reported_id = "unrelated_fixture"
		return adapter)
	var main_thread := OS.get_main_thread_id()
	var attempts := grants.attempts
	var writes := grants.writes
	var prior: String = String(view.candidate)
	var offers := [0]
	var observed_play := func(_uri: String) -> void: offers[0] += 1
	view.play_requested.connect(observed_play)

	view._selected(true, [tree], 0)
	await _wait_ready(view)
	_check(view.candidate == prior and view._message.visible
		and view._message.text == "Runtime capability refused by generated fixture"
		and state.validation_threads.size() == 1 and state.validation_threads[0] != main_thread
		and state.runtime_threads == [main_thread] and not unrelated.factory_threads.has(main_thread)
		and unrelated.runtime_threads.is_empty() and not unrelated.factory_threads.is_empty(),
		"Ordinary worker recognizes candidate; only selected runtime checks scene-thread capability before admission")

	state.allow = true
	view._selected(true, [tree], 0)
	await _wait_ready(view)
	_check(view.candidate == tree and view._last_engine_id == "runtime_fixture_reported"
		and state.runtime_threads == [main_thread, main_thread] and unrelated.runtime_threads.is_empty(),
		"Ready preview uses registered factory capability while preserving its reported identity")
	state.allow = false
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(view.candidate.is_empty() and view._message.visible
		and view._message.text == "Runtime capability refused by generated fixture"
		and state.runtime_threads == [main_thread, main_thread, main_thread]
		and offers[0] == 0 and host.active_engine == null and grants.attempts == attempts and grants.writes == writes,
		"Launch revalidates runtime on scene thread and refuses before any play or grant mutation")
	view.play_requested.disconnect(observed_play)

	var direct := host.registry.inspect_mobile_directory(path)
	_check(not direct.ok and String(direct.reason) == "Runtime capability refused by generated fixture"
		and state.runtime_threads.size() == 4 and state.runtime_threads[-1] == main_thread,
		"Direct registry inspection remains full runtime admission, not worker-only recognition")
	state.allow = true
	direct = host.registry.inspect_mobile_directory(path)
	_check(direct.ok and direct.engine_id == "runtime_fixture_reported" and state.runtime_threads[-1] == main_thread,
		"Direct positive inspection still reports the adapter identity")
	view._selected(true, [previous], 0)
	await _wait_ready(view)
	_check(view.candidate == previous, "Return to the original real generated Hy picker candidate")


func _capture(view: Variant, state: String) -> void:
	var target := OS.get_environment("URGAL_MOBILE_SHOTS")
	if target.is_empty():
		return
	if DisplayServer.get_name() == "headless" or not view.visible:
		_check(false, "Capture must use a live launcher viewport")
		return
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.get_size() != Vector2i(400, 720):
		_check(false, "Wrong viewport or no captured image")
		return
	var button: Rect2 = view._primary.get_global_rect()
	_check(Rect2(Vector2.ZERO, Vector2(400, 720)).encloses(button), "Primary action clipped: " + state)
	var sample := Vector2i(button.position + Vector2(25, button.size.y / 2.0))
	var ink := image.get_pixelv(sample)
	_check(ink.g < 0.45 and ink.r < 0.35 and image.get_pixel(5, 5).r > 0.85, "Missing action or background: " + state)
	_check(image.save_png(target.path_join(state + ".png")) == OK, "Unable to store " + state)


func _tap(button: Button) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = button.get_global_rect().get_center()
		root.push_input(event, true)


func _touch_start(player: KogadoHyMainPlayer) -> void:
	# Exercise Godot's own touch-to-mouse path, including window stretch,
	# translated content and the centered letterbox around a scaled framebuffer.
	var original := root.content_scale_size
	root.content_scale_size = Vector2i(1030, 650)
	await process_frame
	player.position = Vector2(17, 29)
	player.size = Vector2(980, 566)
	await process_frame
	_touch_title(player, "start")
	_check(player.app_state == player.AppState.AVG and player.avg_current_script == "a01", "Locked Start must enter Da Capo directly")
	root.content_scale_size = original
	await process_frame


func _touch_title(player: KogadoHyMainPlayer, action: String) -> void:
	var fb := player.framebuffer
	var rect := fb.get_global_rect()
	var logical := Vector2(fb.logical_size)
	var scale := minf(rect.size.x / logical.x, rect.size.y / logical.y)
	var start := player.surface_renderer.title_rect(action, player.title_modal)
	var center := Vector2(start.get_center()) + Vector2(0.5, 0.5)
	var viewport_pos := rect.get_center() + (center - logical * 0.5) * scale
	_check(scale != 1 and start.size == Vector2i(18, 10) and fb.screen_to_logical(viewport_pos) == start.get_center(), "Real title tree and scaled viewport")
	for down in [true, false]:
		var touch := InputEventScreenTouch.new()
		touch.window_id = root.get_window_id()
		touch.position = root.get_final_transform() * viewport_pos
		touch.pressed = down
		Input.parse_input_event(touch)
		Input.flush_buffered_events()
		if down:
			_check(player.title_pressed == action and player.app_state == player.AppState.TITLE, "Press must capture " + action)
		else:
			_check(player.title_pressed.is_empty(), "Release clears capture: " + action)


func _scene_table(bad_pc: bool) -> PackedByteArray:
	var table := PackedByteArray()
	table.resize(72)
	table.encode_u32(0, 64)
	table.encode_u32(4, 2)
	for i in 2:
		var offset := 8 + i * 32
		table.encode_u16(offset, 32)
		table.encode_u16(offset + 2, 3)
		table.encode_u32(offset + 4, [1, 109][i])
		table.encode_u32(offset + 8, 700 if bad_pc and i == 1 else 17)
		for j in 3:
			table[offset + 20 + j] = ["a01", "t01"][i].unicode_at(j)
	return table


func _check_unlocked(host: UrgalLauncher, grants: Grants, hy: String, tree: String, previous: String, valid_art: Dictionary) -> void:
	var view: Variant = host.mobile.library
	var fixture := DirAccess.create_temp("urgal-mobile-side")
	host.save_root = fixture.get_current_dir()
	var saves := UrgalSaveSandbox.new()
	saves.configure_installation("kogado_hy", "symphonic_rain", tree, host.save_root)
	var system := HySystemData.new()
	system.set_global_flag(0x3D, true)
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	_check(system.save_to_sandbox(codec, saves) == OK, "Write real unlocked SRSys")
	var initial := saves.read_bytes("SRSys.sav")
	var scripts := hy.path_join("Script.pak")
	var entry: PackedByteArray = codec.call("hypack_read_entry", scripts, "a01")
	var panel := Image.create(188, 108, false, Image.FORMAT_RGBA8)
	panel.fill(Color.BROWN)
	var clear := Image.create(188, 108, false, Image.FORMAT_RGBA8)
	clear.fill(Color.TRANSPARENT)
	var old_attempts := grants.attempts
	var no_focus := Image.create(18, 30, false, Image.FORMAT_RGBA8)
	no_focus.fill(Color.WHITE)
	no_focus.fill_rect(Rect2i(0, 10, 18, 10), Color.TRANSPARENT)
	for fault in ["all", "panel", "transparent", "first", "second", "disabled", "overlap",
			"callback", "focus", "absent_script", "bad_script", "bad_pc", "ok"]:
		var side := {"Enabled": fault != "disabled"}
		if fault == "overlap":
			side.merge({"OffsetX": 21, "OffsetY": 18})
		if fault == "callback":
			side.OnClick = "UnknownAction"
		Pe.write(hy.path_join("SR.exe"), 0x14c, true, false, {"OffsetX": 130}, side)
		var art := valid_art.duplicate()
		if fault not in ["all", "panel"]:
			art.RoutePanel = (clear if fault == "transparent" else panel).save_png_to_buffer()
		if fault not in ["all", "first"]:
			art.First = art.FixtureButton
		if fault not in ["all", "second"]:
			art.Second = art.FixtureButton
		if fault == "callback":
			# A valid fallback must not disguise a broken authored binding.
			art.merge({"TitleSidewind": art.RoutePanel, "TitleDacapo": art.First, "TitleAlfine": art.Second})
		if fault == "focus":
			art.First = no_focus.save_png_to_buffer()
		Hy._write_pack_entries(hy.path_join("SR.pak"), art)
		var routes := {"Scene": _scene_table(fault == "bad_pc"), "scr0001": entry, "t01": entry}
		if fault != "absent_script":
			var second := entry.duplicate()
			second.encode_u32(8, 109)
			routes.scr0109 = PackedByteArray([1, 2]) if fault == "bad_script" else second
		Hy._write_pack_entries(scripts, routes)
		view._selected(true, [tree], 0)
		await _wait_ready(view)
		_check(view.candidate == tree, "Side case reaches player: " + fault)
		view._primary.pressed.emit()
		await _wait_ready(view)
		var player := host.active_player as KogadoHyMainPlayer
		if fault != "ok":
			_check(player == null and host.active_engine == null and view.visible and view._message.visible \
				and grants.attempts == old_attempts and view.current == previous and grants.saved == previous \
				and saves.read_bytes("SRSys.sav") == initial, "Preserve previous folder and profile: " + fault)
			if player != null:
				host.stop_game()
				await _wait_ready(view)
			continue
		_check(player != null and grants.saved == tree and grants.attempts == old_attempts + 1, "Persist only complete unlocked title")
		if player == null:
			return
		_check(player.engine.vm.current_scene_alias == "a01" and player.engine.vm.script_id == 1 and player.title_modal.is_empty(), "Probe must not load t01 into the active VM")
		for action in ["back", "dacapo", "alfine"]:
			_touch_title(player, "start")
			_check(player.title_modal == "side" and player.surface_renderer.title_rect("dacapo", "side").position == Vector2i(74, 143), "Use moved authored SideWin")
			if action == "back":
				host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
				_check(player.title_modal.is_empty() and player.app_state == player.AppState.TITLE and player == host.active_player, "Android Back cancels SideWin, not the player")
			else:
				_touch_title(player, action)
				var expected := "scr0001" if action == "dacapo" else "scr0109"
				_check(player.app_state == player.AppState.AVG and player.avg_current_script == expected and player.engine.vm.script_id == (1 if action == "dacapo" else 109), "Touch routes to " + expected)
				player.enter_title()
		host.stop_game()
		await _wait_ready(view)


func _check_staged_token_ownership() -> void:
	var grants := Grants.new()
	var a := "content://synthetic/tree/storage%3Astaged-a"
	var b := "content://synthetic/tree/storage%3Astaged-b"
	var old := "content://synthetic/tree/storage%3Aretained"
	grants.permissions[old] = true
	grants.unknown_state = true
	_check(not grants.stage_tree(old).ok and grants.permissions.has(old)
		and grants.taken.is_empty() and grants.stage_releases.is_empty(),
		"Unknown permission state is not permission to acquire or revoke an existing grant")
	grants.unknown_state = false
	var first := grants.stage_tree(a)
	_check(first.ok and grants.has_read_grant(a) and grants.saved.is_empty()
		and not grants.stage_tree(b).ok, "One stage acquires read only and excludes overlapping stage")
	_check(not grants.rollback_staged_tree(int(first.token) + 1).is_empty() and grants.has_read_grant(a),
		"Stale token cannot withdraw the staged permission")
	grants.fail_stage_release = true
	_check(not grants.rollback_staged_tree(int(first.token)).is_empty() and grants.has_read_grant(a)
		and not grants.stage_tree(b).ok and not grants.has_read_grant(b),
		"Failed release is explicit and no new grant starts before owned cleanup")
	grants.fail_stage_release = false
	var second := grants.stage_tree(b)
	_check(second.ok and not grants.has_read_grant(a) and grants.has_read_grant(b)
		and grants.has_read_grant(old), "Next request retries precisely the owned failed cleanup")
	_check(not grants.rollback_staged_tree(int(first.token)).is_empty() and grants.has_read_grant(b)
		and grants.rollback_staged_tree(int(second.token)).is_empty() and not grants.has_read_grant(b)
		and grants.has_read_grant(old), "Consumed tokens and unrelated retained permissions cannot be released")


func _run() -> void:
	_check_staged_token_ownership()
	await _check_session_compositor()
	root.content_scale_size = Vector2i(400, 720)
	var grants := Grants.new()
	var host := Launcher.instantiate() as UrgalLauncher
	root.add_child(host)
	grants.watch_host(host)
	host._start_mobile(grants)
	var view: Variant = host.mobile.library
	for bounds in [Vector2(320, 568), Vector2(720, 360), Vector2(900, 1200)]:
		view.set_anchors_preset(Control.PRESET_TOP_LEFT)
		view.size = bounds
		for frame in 4:
			await process_frame
		_check(view._primary.size.y >= 48 and view._primary.get_global_rect().end.x <= bounds.x, "Touch target/width %s" % bounds)
		_check(view._scroll.size.y <= bounds.y and view._stack.size.x <= 440, "Scroll/card %s" % bounds)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _capture(view, "fresh")
	view._type_button.pressed.emit()
	_check(view._heading.get_theme_font_size("font_size") == 39, "Large type must scale heading")
	view._type_button.pressed.emit()
	_check(view._heading.get_theme_font_size("font_size") == 31, "Normal type must be restored")
	_check(view.current == "" and not view._other.visible, "Fresh app must invite selection")
	view._selected(false, [], 0)
	_check(grants.writes == 0 and not view._busy, "Cancel must leave no grant")
	view._selected(true, ["content://host/tree/one#escaped"], 0)
	_check(view._message.visible and grants.writes == 0, "Invalid tree must be rejected")
	var base := ProjectSettings.globalize_path("user://mobile-%s" % Time.get_ticks_usec())
	var hy := base.path_join("hy")
	var entis := base.path_join("entis")
	var tree := "content://synthetic/tree/storage%3Ahy"
	var other_tree := "content://synthetic/tree/storage%3Aentis"
	var fresh_bad := "content://synthetic/tree/storage%3Abad-new"
	var unrelated := "content://synthetic/tree/storage%3Aunrelated"
	grants.permissions[unrelated] = true
	var locations := {tree: hy, other_tree: entis, fresh_bad: hy}
	var read_root := func(uri: String) -> String: return locations.get(uri, "")
	view.read_root = read_root
	Hy._make_fixture(hy, false)
	_check(not host.registry.inspect_mobile_directory(hy).ok, "Missing side archives")
	for name in ["EvBG.pak", "EvCG.pak", "EvSE.pak"]:
		Hy._write_pack(hy.path_join(name), "fixture", PackedByteArray([1]))
	var layout := FileAccess.open(hy.path_join("SR.exe"), FileAccess.WRITE)
	layout.store_string("MZ")
	layout.close()
	var song_form := preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form("TSongSelectMenu")
	var synth_forms := FileAccess.open(hy.path_join("FixtureSong.exe"), FileAccess.WRITE)
	synth_forms.store_buffer(preload("res://tests/kogado_hy/fixture_title_dfm.gd").serialize(song_form))
	synth_forms.close()
	var exe := hy.path_join("SR.exe")
	_check(not host.registry.inspect_mobile_directory(hy).ok, "Reject two-byte MZ")
	Pe.write(exe, 0x8664)
	_check(not host.registry.inspect_mobile_directory(hy).ok, "Reject x64 rather than Delphi x86")
	Pe.write(exe, 0x14c, true, true)
	_check(not host.registry.inspect_mobile_directory(hy).ok, "Reject missing resource range")
	Pe.write(exe, 0x14c, false)
	_check(not host.registry.inspect_mobile_directory(hy).ok, "Reject incomplete title bindings")
	Pe.write(exe)
	var art := Image.create(200, 100, false, Image.FORMAT_RGBA8)
	art.fill(Color.CORNFLOWER_BLUE)
	var atlas := Image.create(18, 30, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.WHITE)
	var valid_art := {"FixtureBackground": art.save_png_to_buffer(), "FixtureButton": atlas.save_png_to_buffer()}
	Hy._write_pack_entries(hy.path_join("SR.pak"), valid_art)
	view._selected(true, [tree], 0)
	await _wait_ready(view)
	_check(view.candidate == tree and grants.writes == 0 and view._other.visible, "Preview must not persist")
	_check(view._last_engine_id == "kogado_hy" and view._description.text.contains("Kogado Hy"),
		"An admitted mobile preview must carry the independently chosen engine label")
	# A saved source URI may now point to a different recognized game. The
	# fresh preview uses the detected identity without updating the old row.
	_check(not view.store.upsert_game(tree, "Previous generated installation", "entis_gls",
		1000, false, "entis_gls_title").is_empty(), "Create previous shelf identity for reused URI")
	view._selected(true, [tree], 0)
	await _wait_ready(view)
	_check(view._description.text.contains("Kogado Hy") and not view._description.text.contains("Entis Gls")
		and view.store.get_game(tree).get("engine_id") == "entis_gls" and grants.writes == 0,
		"Fresh validated engine label wins over stale saved metadata without changing the row")
	_check(view.store.remove_game(tree), "Remove generated stale preview fixture")
	view._selected(true, [tree], 0)
	await _wait_ready(view)
	await _check_siglus_mobile_preflight(host, view, grants, base, hy, tree, locations)
	var runtime_observations: Array = []
	host.registry.register_engine("kogado_hy", func() -> UrgalEngine:
		var witness := GrantWitnessHy.new()
		witness.grant_transport = grants
		witness.expected_uri = tree
		witness.runtime_observations = runtime_observations
		return witness)
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_player is KogadoHyMainPlayer and grants.saved == tree and not view.visible, "Open Hy through mobile UI")
	var witnessed := host.active_engine as GrantWitnessHy
	_check(not runtime_observations.is_empty() and runtime_observations[0].main
		and not runtime_observations[0].grant and runtime_observations[0].previous.is_empty(),
		"Normal picker verified selected runtime on main thread before staging its exact grant")
	_check(witnessed != null and witnessed.grant_at_boot and witnessed.metadata_at_boot.is_empty(),
		"The actual normal engine boot sees persisted read authority before selected metadata commits")
	host.registry.register_engine("kogado_hy", func() -> UrgalEngine: return UrgalKogadoHyEngine.new())
	_check(not grants.stage_observations.is_empty() and grants.stage_observations[-1].uri == tree
		and grants.stage_observations[-1].previous.is_empty() and not grants.stage_observations[-1].live_owner
		and not grants.commit_observations.is_empty() and grants.commit_observations[-1].live_owner
		and grants.commit_observations[-1].grant_present and grants.has_read_grant(unrelated),
		"First normal picker launch stages permission before boot but commits metadata only with a real active player")
	if host.active_player != null:
		var player := host.active_player as KogadoHyMainPlayer
		await _touch_start(player)
		player.enter_title()
		player._performance.begin("SR01", true)
		await process_frame
		await process_frame
		var retry := host.mobile.overlay.get_node_or_null("Recovery/Buttons/Retry") as Button
		var leave := host.mobile.overlay.get_node_or_null("Recovery/Buttons/Return") as Button
		var reason := host.mobile.overlay.get_node_or_null("Recovery/Reason") as Label
		_check(retry != null and leave != null and reason != null and not host.mobile.overlay.keys.visible,
			"Offer touch recovery instead of inert typing keys")
		if retry and leave and reason:
			_check(host.mobile.overlay.recovery == player._forms.get("_rhythm_recovery_view")
				and reason.is_visible_in_tree() and reason.text == player._performance.error
				and reason.accessibility_name == player._performance.error,
				"Actual Story preparation failure reports its exact safe reason in one shared recovery view")
			_check(host.mobile.overlay.get_global_rect().encloses(host.mobile.overlay.recovery.get_global_rect())
				and host.mobile.overlay.recovery.get_global_rect().encloses(reason.get_global_rect())
				and host.mobile.overlay.recovery.get_global_rect().encloses(retry.get_global_rect())
				and host.mobile.overlay.recovery.get_global_rect().encloses(leave.get_global_rect()),
				"Both mobile actions and error stay inside the actual visible overlay")
			var old_request: int = player._performance._request
			_check(retry.is_visible_in_tree() and retry.size.y >= 48 and leave.text == "返回标题", "Accessible retry and correct story action")
			_tap(retry)
			_check(player._performance._request > old_request and not player.audio_mgr.bgm_player.playing, "Retry restarts preparation without stale audio")
			await process_frame
			await process_frame
			var active_request: int = player._performance._request
			host.mobile.overlay._recover(false, player.get_instance_id(), old_request)
			_check(player._performance._request == active_request and player.app_state == KogadoHyMainPlayer.AppState.MUSICU, "Reject stale return from previous song preparation")
			_tap(leave)
			_check(player.app_state == KogadoHyMainPlayer.AppState.TITLE, "Story failure returns to title without fabricating a result")
			await process_frame
			_check(not reason.is_visible_in_tree() and reason.text.is_empty(), "Retired Story error is cleared")
			var song := hy.path_join("Song/SR01")
			DirAccess.make_dir_recursive_absolute(song)
			# A valid generated chart and static backdrop reach the
			# deliberately unsupported nonzero-time program on the real
			# asynchronous Free Play preparation path, not a fake error.
			var backdrop := UrgalSurface.new(640, 300, Color8(33, 54, 75)).image.save_png_to_buffer()
			Hy._write_pack_entries(song.path_join("Song.pak"), {
				"song": "882000,10,key1,d".to_ascii_buffer(),
				"songbg": backdrop, "songbg.jpg": backdrop,
				"Anime.txt": ("[Load]\nBGPIC,0,songbg.jpg\n[Init]\nT0,BGPIC,0,0\n[Before]\n[Perform]\n" +
					"T1,BGPIC,0,0\n[After]\n").to_ascii_buffer()})
			_check(player.open_song_select(), "Synthetic song should be selectable")
			player._performance.begin("SR01", false)
			var pending_request: int = player._performance._request
			host.mobile.overlay._recover(false, player.get_instance_id(), pending_request)
			_check(player._performance.pending and player._performance._request == pending_request, "Old release must not interrupt a pending preparation")
			for tick in 120:
				await process_frame
				if not player._performance.pending and leave.is_visible_in_tree():
					break
			await process_frame
			_check(leave.is_visible_in_tree() and leave.text == "返回选曲" and not host.mobile.overlay.keys.visible, "Free Play failure offers song selection")
			_check(reason.is_visible_in_tree()
				and player._performance.error == "Song choreography unavailable: anime_nonzero_timestamp_unimplemented"
				and reason.text == player._performance.error
				and reason.accessibility_name == player._performance.error
				and host.mobile.overlay.recovery == player._forms.get("_rhythm_recovery_view"),
				"New Free Play owner reports its longer actual choreography refusal")
			_check(host.mobile.overlay.get_global_rect().encloses(host.mobile.overlay.recovery.get_global_rect())
				and host.mobile.overlay.recovery.get_global_rect().encloses(reason.get_global_rect())
				and host.mobile.overlay.recovery.get_global_rect().encloses(retry.get_global_rect())
				and host.mobile.overlay.recovery.get_global_rect().encloses(leave.get_global_rect()),
				"Long wrapped choreography reason keeps both mobile actions visible")
			# Exercise the actual host resize path while the same failure
			# is live; Android playing uses 1280x800, and the narrower
			# landscape control catches stale wrapping minimum sizes.
			var prior_scale := root.content_scale_size
			for viewport: Vector2i in [Vector2i(1280, 800), Vector2i(720, 360), prior_scale]:
				root.content_scale_size = viewport
				await process_frame
				await process_frame
				_check(reason.text == player._performance.error and reason.is_visible_in_tree()
					and host.mobile.overlay.get_global_rect().encloses(host.mobile.overlay.recovery.get_global_rect())
					and host.mobile.overlay.recovery.get_global_rect().encloses(reason.get_global_rect())
					and host.mobile.overlay.recovery.get_global_rect().encloses(retry.get_global_rect())
					and host.mobile.overlay.recovery.get_global_rect().encloses(leave.get_global_rect()),
					"Same failure stays fully visible through ordinary mobile viewport resize %s" % viewport)
			_tap(leave)
			_check(player.app_state == KogadoHyMainPlayer.AppState.SONG_SELECT and not player._performance.pending, "Return to Free Play without restarting audio")
			player.enter_title()
			DirAccess.remove_absolute(song.path_join("Song.pak"))
			DirAccess.remove_absolute(song)
			DirAccess.remove_absolute(hy.path_join("Song"))
		else:
			player._performance.recover(false)
		host.mobile._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		_check(paused, "Background must pause Hy")
		host.mobile._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		_check(not paused, "Resume the session we paused")
		# A real, active normal hosted owner returns an engine-step error.
		# Only the error injection is synthetic; actual teardown, shelf and
		# persisted grant metadata must follow the normal launcher path.
		var before := [grants.writes, grants.attempts, grants.stage_releases.size()]
		witnessed.runtime_fault = "generated native renderer rejected selector 123"
		host._process(0.0)
		await process_frame
		await process_frame
		_check(host.active_player == null and host.active_engine == null and view.visible
			and view.candidate == tree and view.current == tree and not view.freshly_picked
			and not view._busy and view._status_badge_label.text == "SAF 权限正常"
			and view._message.visible and view._message.text == witnessed.runtime_fault
			and grants.has_read_grant(tree) and grants.has_read_grant(unrelated)
			and [grants.writes, grants.attempts, grants.stage_releases.size()] == before,
			"Engine-step fault preserves exact authorization, shelf identity and its real error without regrant")
	_check(host.active_player == null and view.visible and view.candidate == tree, "Return from hosted fault must restore last game")
	await _capture(view, "return")
	grants.valid = false
	view.reload()
	_check(view.candidate == "" and view._message.visible and view._primary.text == "重新选择文件夹", "Expired grant recovery")
	await _capture(view, "expired")
	view._selected(true, [tree], 0)
	await _wait_ready(view)
	host.mobile._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_check(view.candidate == tree, "Resume after picker must retain temporary access")
	grants.fail = true
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(not grants.valid and grants.writes == 1 and host.active_player == null and view._message.visible and view.candidate == tree, "Failed reauthorization must not invent a grant")
	grants.fail = false
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(grants.valid and grants.writes == 2 and host.active_player != null, "Same revoked folder can be selected and persisted again")
	if host.active_player != null:
		host.stop_game()
		await _wait_ready(view)
	var release_before_existing := grants.stage_releases.size()
	grants.fail_commit = true
	view._selected(true, [tree], 0)
	await _wait_ready(view)
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_player == null and grants.saved == tree and grants.has_read_grant(tree)
		and grants.has_read_grant(unrelated) and grants.stage_releases.size() == release_before_existing
		and grants.commit_observations[-1].live_owner and grants.commit_observations[-1].grant_present,
		"Commit refusal retires real existing-grant player without revoking prior read permission")
	grants.fail_commit = false
	host.free()
	host = Launcher.instantiate() as UrgalLauncher
	root.add_child(host)
	grants.watch_host(host)
	host._start_mobile(grants, read_root)
	view = host.mobile.library
	await _wait_ready(view)
	_check(view.candidate == tree and not view.freshly_picked and host.active_player == null, "New launcher restores the reauthorized URI without auto-play")
	DirAccess.make_dir_recursive_absolute(entis.path_join("system"))
	for name: String in Importer.REQUIRED:
		var path := entis.path_join(name)
		if name.ends_with(".csx"):
			Entis._write_fixture(path)
			continue
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_buffer("456e7469731a0000".hex_decode())
		file.store_32(0x02000400)
		file.store_32(0)
		file.store_string("ERISA-Archive file")
		file.resize(64)
		file.close()
	view._selected(true, [other_tree], 0)
	await _wait_ready(view)
	_check(view.candidate == other_tree and grants.saved == tree, "Preview replacement without losing existing game")
	_check(view._last_engine_id == "entis_gls" and view._description.text.contains("Entis Gls"),
		"The successfully admitted replacement preview has the new engine label")
	await _capture(view, "confirm")
	grants.fail = true
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_player == null and grants.saved == tree and view.visible and view._message.visible \
		and view._message.text == "授权未保留", "Persist failure must roll back and keep the reason visible")
	grants.fail = false
	grants.fail_commit = true
	var release_before_new := grants.stage_releases.size()
	view._selected(true, [other_tree], 0)
	await _wait_ready(view)
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_player == null and host.active_engine == null and grants.saved == tree
		and grants.has_read_grant(tree) and grants.has_read_grant(unrelated) and not grants.has_read_grant(other_tree)
		and grants.commit_observations[-1].live_owner and grants.commit_observations[-1].grant_present
		and grants.stage_releases.size() == release_before_new + 1 and grants.stage_releases[-1] == other_tree
		and not grants.release_observations[-1].live_owner,
		"Failed fresh Entis metadata commit closes actual owner before revoking only acquired exact grant")
	grants.fail_commit = false
	view._selected(true, [other_tree], 0)
	await _wait_ready(view)
	view._primary.pressed.emit()
	await _wait_ready(view)
	for frame in 5:
		await process_frame
	_check(host.active_engine is UrgalEntisGlsEngine and grants.saved == other_tree and host.active_engine.get_runtime_status().running, "Enter hosted Cotopha main")
	host.stop_game()
	await _wait_ready(view)
	# A bootable background and matching PE do not prove that a finger can
	# activate the main action. Reject bad replacements before touching SAF.
	var old_writes := grants.writes
	var old_attempts := grants.attempts
	var transparent := Image.create(18, 30, false, Image.FORMAT_RGBA8)
	transparent.fill(Color.TRANSPARENT)
	var malformed := Image.create(18, 29, false, Image.FORMAT_RGBA8)
	malformed.fill(Color.WHITE)
	for bad in [null, PackedByteArray([1, 2, 3]), malformed.save_png_to_buffer(), transparent.save_png_to_buffer(),
			{"Enabled": false}, {"Visible": false}, {"OffsetX": 72}, {"OffsetY": 120}]:
		Pe.write(exe, 0x14c, true, false, bad if bad is Dictionary else {})
		var assets := valid_art.duplicate()
		if bad == null:
			assets.erase("FixtureButton")
		elif not bad is Dictionary:
			assets.FixtureButton = bad
		Hy._write_pack_entries(hy.path_join("SR.pak"), assets)
		var target := fresh_bad if bad == null else tree
		var before_release := grants.stage_releases.size()
		view._selected(true, [target], 0)
		await _wait_ready(view)
		_check(view.candidate == target, "Invalid atlas must be tested beyond header inspection")
		view._primary.pressed.emit()
		await _wait_ready(view)
		_check(host.active_player == null and host.active_engine == null and view.visible and view._message.visible \
			and view.current == other_tree and grants.saved == other_tree and grants.writes == old_writes \
			and grants.attempts == old_attempts, "No usable Start: preserve old game and grant")
		if target == fresh_bad:
			_check(not grants.has_read_grant(fresh_bad) and grants.stage_releases.size() == before_release + 1
				and grants.stage_releases[-1] == fresh_bad and not grants.release_observations[-1].live_owner,
				"Failed fresh actual Hy boot retires owner before revoking only the new grant")
		else:
			_check(grants.stage_releases.size() == before_release and grants.has_read_grant(tree),
				"Failed existing grant boot preserves prior permission")
		_check(grants.has_read_grant(other_tree) and grants.has_read_grant(unrelated),
			"Failed replacement leaves selected and unrelated grants intact")
		if host.active_player != null:
			host.stop_game()
			await _wait_ready(view)
	view.reload()
	await _wait_ready(view)
	_check(view.candidate == other_tree and not view.freshly_picked, "Last working game remains available after rejected replacements")
	await _check_unlocked(host, grants, hy, tree, other_tree, valid_art)
	var keys: Variant = preload("res://engines/kogado_hy/mobile/rhythm_keys.gd").new()
	root.add_child(keys)
	keys.position = Vector2.ZERO
	keys.size = Vector2(1000, 300)
	keys.show()
	var seen := []
	keys.key_pressed.connect(func(glyph: String) -> void: seen.append(glyph))
	for finger in [0, 1, 1]:
		var touch := InputEventScreenTouch.new()
		touch.index = finger
		touch.position = Vector2(50 + 100 * finger, 50)
		touch.pressed = true
		keys._input(touch)
	_check(seen == ["q", "w"], "Independent fingers, no repeated down")
	keys.queue_free()
	host.free()
	for directory in [hy, entis.path_join("system"), entis, base]:
		for name in DirAccess.get_files_at(directory):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(directory.path_join(name)))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(directory))
	if not failures:
		print("PASS mobile launcher: same-tree reauthorization, rollback, PE forms, scaled Start touch, rejected unplayable titles, unlocked SideWin Back and both script routes, touch retry and return, portrait/landscape, Hy, Cotopha, Back, pause, multi-touch")
	quit(1 if failures else 0)
