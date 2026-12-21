extends SceneTree

## End-to-end launcher handoff. Without a private SR directory create tiny
## synthetic packs, never requiring or storing the original game's assets.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const TitleDriver := preload("res://tools/runtime_compare/drivers/hy_start_wait.gd")
const TitleChannel := preload("res://tools/runtime_compare/drivers/hy_title_channel.gd")
var failures := 0
var extra_input := 0
var _title_discovery_exercised := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-hy-title-channel-v1":
		call_deferred("_run_title_channel", args.slice(1))
	elif args.size() == 2 and args[0] == "--stage-generated-hy-title-fixture":
		call_deferred("_stage_title_fixture", args[1])
	else:
		call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1


static func _write_pack(path: String, entry: String, content: PackedByteArray) -> void:
	_write_pack_entries(path, {entry: content})


static func _write_pack_entries(path: String, entries: Dictionary) -> void:
	var data := PackedByteArray()
	var table := PackedByteArray()
	for entry in entries:
		var content: PackedByteArray = entries[entry]
		var record := String(entry).to_ascii_buffer()
		record.resize(48)
		record.encode_u32(24, data.size())
		record.encode_u32(28, content.size())
		record.encode_u32(32, content.size())
		data.append_array(content)
		table.append_array(record)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("HyPack")
	f.store_16(3)
	f.store_32(data.size())
	f.store_32(entries.size())
	f.store_buffer(data)
	f.store_buffer(table)
	f.store_16(0)
	f.close()


static func _make_fixture(path: String, authored := true, wait_click := false) -> void:
	DirAccess.make_dir_recursive_absolute(path)
	var img := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	img.fill(Color.CORNFLOWER_BLUE)
	var modal := UrgalSurface.new(188, 108, Color8(15, 20, 64)).image.save_png_to_buffer()
	var button := UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer()
	_write_pack_entries(path.path_join("SR.pak"), {"TitleBack": img.save_png_to_buffer(),
		"TitleSidewind": modal, "TitleDacapo": button, "TitleAlfine": button})
	if authored:
		var forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
		var stream := FileAccess.open(path.path_join("FixtureRuntime.exe"), FileAccess.WRITE)
		stream.store_buffer(TitleFixture.serialize(forms.title()))
		stream.close()
	# One function "main", containing one HALT or click wait. Resolve through the
	# documented alias fallback so the fixture needs no external scene index.
	var data := "SR01".to_ascii_buffer()
	data.resize(52)
	data.encode_u32(8, 1)
	data.encode_u32(28, 52)
	data.encode_u32(32, 19)
	data.encode_u32(36, 1)
	data.encode_u32(40, 71)
	data.resize(64)
	data.encode_u32(52, 19)
	data.encode_u16(56, 5)
	data.encode_u32(60, 2)
	data.append_array("main".to_ascii_buffer())
	data.append_array(PackedByteArray([0, 0x49 if wait_click else 0x0f, 0]))
	_write_pack(path.path_join("Script.pak"), "a01", data)


func _check_bound_title_readiness(host: UrgalLauncher, root_path: String) -> void:
	var good := root_path.path_join("renamed")
	var bad := root_path.path_join("broken")
	for directory in [good, bad]:
		_make_fixture(directory, false)
		# The loader scans embedded TPF0; this file has no executable code.
		var form := FileAccess.open(directory.path_join("FixtureLayout.exe"), FileAccess.WRITE)
		form.store_buffer(TitleFixture.form_bytes())
		form.close()
	var authored := Image.create(200, 100, false, Image.FORMAT_RGBA8)
	authored.fill(Color.CORNFLOWER_BLUE)
	_write_pack(good.path_join("SR.pak"), "FixtureBackground", authored.save_png_to_buffer())
	_write_pack_entries(bad.path_join("SR.pak"), {
		"FixtureBackground": PackedByteArray([1, 2, 3]),
		"TitleBack": authored.save_png_to_buffer(),
	})
	host.save_root = root_path.path_join("bound-title-saves")
	var renamed := host.boot_game_dir(good)
	var previous := host.active_player as KogadoHyMainPlayer
	_check(renamed.ok and previous != null and not previous.vfs.exists("SR/TitleBack") \
		and previous.framebuffer.surface.image.get_pixel(17, 22) == Color.CORNFLOWER_BLUE,
		"Valid bound title art must boot without a legacy TitleBack asset")
	var rejected := host.boot_game_dir(bad)
	_check(not rejected.ok and host.active_player == previous and previous != null and previous.engine.is_booted,
		"Malformed bound title art may not replace a running player, even with valid legacy TitleBack")
	host.stop_game()
	# Exercise the actual standalone CLI entry rather than only its argument
	# parser or a hosted instance. Both subprocesses use these synthetic packs.
	var good_log: Array = []
	var bad_log: Array = []
	var good_status := _standalone_title(good, good_log)
	var bad_status := _standalone_title(bad, bad_log)
	_check(good_status == 0 and "".join(good_log).contains("Standalone title ready:"),
		"Standalone rejected valid bound art without legacy TitleBack")
	_check(bad_status == 1 and not "".join(bad_log).contains("Standalone title ready:"),
		"Standalone accepted malformed bound art with valid legacy TitleBack")
	for directory in [good, bad]:
		for file in ["FixtureLayout.exe", "SR.pak", "Script.pak"]:
			DirAccess.remove_absolute(directory.path_join(file))
		DirAccess.remove_absolute(directory)



func _check_startup_patch(host: UrgalLauncher) -> void:
	var fixture := DirAccess.create_temp("urgal-hy-startup-patch")
	var game_dir := fixture.get_current_dir()
	_make_fixture(game_dir)
	var manifest := game_dir.path_join("urgal_patch.toml")
	var overlay := game_dir.path_join("overlay/SR")
	DirAccess.make_dir_recursive_absolute(overlay)
	var image := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	var patched := FileAccess.open(overlay.path_join("TitleBack"), FileAccess.WRITE)
	patched.store_buffer(image.save_png_to_buffer())
	patched.close()

	var sha := FileAccess.get_sha256(game_dir.path_join("SR.pak"))
	var config := "id = 'title_test'\nengine = 'kogado_hy'\ntarget_game_ids = ['symphonic_rain']\n[target_sha256]\n'SR.pak' = '%s'\n[[file_overlays]]\npath = 'overlay'\n"
	var f := FileAccess.open(manifest, FileAccess.WRITE)
	f.store_string(config % sha)
	f.close()
	host.save_root = game_dir.path_join("saves")
	var accepted := host.boot_game_dir(game_dir)
	var player := host.active_player as KogadoHyMainPlayer
	_check(accepted.ok and player != null and int(accepted.get("patch_count", 0)) == 1, "Launcher did not apply the checked Hy patch")
	if player != null:
		_check(player.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.RED.to_rgba32(),
			"The first visible title must use the overlay rather than paint the base game then mount")
	var bad := FileAccess.open(manifest, FileAccess.WRITE)
	bad.store_string(config % "0".repeat(64))
	bad.close()
	var refused := host.boot_game_dir(game_dir)
	_check(not refused.ok and host.active_player == player, "Wrong-build patch must not replace the running game")
	host.stop_game()
	DirAccess.remove_absolute(manifest)
	var reset := host.boot_game_dir(game_dir)
	var original := host.active_player as KogadoHyMainPlayer
	_check(reset.ok and original != null and original.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32(),
		"Removing the overlay must restore the first original title frame")
	host.stop_game()


func _check_read_handoff(host: UrgalLauncher, fixture: String) -> void:
	host.save_root = fixture.path_join("read-handoff")
	_make_fixture(fixture)
	var initial := host.boot_game_dir(fixture)
	var first := host.active_player as KogadoHyMainPlayer
	_check(initial.ok and first != null, "boot real hosted Hy for read-history handoff")
	if first == null:
		return
	var ledger := first.system_data.authored_reads
	var script_sha := HySaveFormat.slot_digest("owned synthetic file for launcher".to_ascii_buffer())
	var a: String = ledger.key_for(script_sha, 8, 1)
	var b: String = ledger.key_for(script_sha, 8, 2)
	var c: String = ledger.key_for(script_sha, 8, 3)
	ledger.mark_key(a)
	_check(first.flush_authored_reads() == OK, "seed the current profile")
	var written := first.saves.read_bytes(ledger.FILE)
	ledger.mark_key(b)
	var lock := first.saves.get_file_path(ledger.LOCK)
	var acquired := DirAccess.make_dir_absolute(lock) == OK
	_check(acquired, "hold a competing author-read lock")
	if acquired:
		var rejected := host.boot_game_dir(fixture)
		_check(not rejected.ok and host.active_player == first and first.engine.is_booted
			and ledger.dirty and first.saves.read_bytes(ledger.FILE) == written,
			"failed handoff keeps old live player, accepted pending read and original file")
		_check(DirAccess.remove_absolute(lock) == OK, "remove test-owned lock")
	var replacement := host.boot_game_dir(fixture)
	var second := host.active_player as KogadoHyMainPlayer
	_check(replacement.ok and second != null and is_instance_valid(first) and first.is_queued_for_deletion()
		and first.get_parent() == null,
		"same-project launcher really switches to a new Hy player")
	if second == null:
		return
	var next := second.system_data.authored_reads
	_check(next.has_key(a) and next.has_key(b) and not next.dirty,
		"successor immediately sees old player's last flush, not the pre-activation snapshot")
	next.mark_key(c)
	var reopen := host.boot_game_dir(fixture)
	var third := host.active_player as KogadoHyMainPlayer
	_check(reopen.ok and third != null and second.is_queued_for_deletion() and second.get_parent() == null,
		"second same-project handoff succeeds")
	if third != null:
		var persisted := third.system_data.authored_reads
		_check(persisted.has_key(a) and persisted.has_key(b) and persisted.has_key(c),
			"successive actual launcher switches preserve every accepted read")
	host.stop_game()



func _standalone_title(directory: String, logs: Array) -> int:
	return OS.execute(OS.get_executable_path(), ["--headless", "--audio-driver", "Dummy",
		"--path", ProjectSettings.globalize_path("res://"), "--quit-after", "3",
		"res://scenes/main.tscn", "--", "--game-dir=" + directory], logs, true)


func _click(fb: UrgalFramebuffer, pos: Vector2) -> void:
	_button(fb, pos, true)
	_button(fb, pos, false)


func _button(fb: UrgalFramebuffer, pos: Vector2, down: bool) -> void:
	var rect := fb.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = down
	mouse.position = rect.get_center() + (pos - Vector2(320, 240)) * scale_factor
	root.push_input(mouse, true)


static func _make_title_offer_fixture(game: String, free_enabled: bool, delayed := false) -> void:
	_make_fixture(game, false, true)
	var form := preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title()
	for node: Dictionary in form.children:
		if node.name == "TitleStart":
			node.props.OffsetX = 357
			node.props.OffsetY = 148
		elif node.name == "TitleFree":
			node.props.OffsetX = 411
			node.props.OffsetY = 276
			node.props.Enabled = free_enabled
	var stream := FileAccess.open(game.path_join("FixtureRuntime.exe"), FileAccess.WRITE)
	stream.store_buffer(TitleFixture.serialize(form))
	stream.store_buffer(TitleFixture.serialize(preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form("TSongSelectMenu")))
	stream.close()
	var button := UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer()
	var art := {
		"TitleBack": UrgalSurface.new(640, 480, Color.CORNFLOWER_BLUE).image.save_png_to_buffer(),
		"TitleStart": button, "TitleFree": button,
		"SSelBG": UrgalSurface.new(640, 480, Color.DARK_SLATE_GRAY).image.save_png_to_buffer(),
		"SSelBtnPlay": UrgalSurface.new(48, 180, Color.ORANGE).image.save_png_to_buffer(),
	}
	if delayed:
		# Generated assets activate the actual Start Wait and Free Play wipe;
		# no callback, timing hook, or destination in the channel is replaced.
		art["Wait"] = UrgalSurface.new(240, 352, Color.CORAL).image.save_png_to_buffer()
		art["FadeMask14_Windmill.bmp"] = UrgalSurface.new(640, 480, Color.GRAY).image.save_png_to_buffer()
	_write_pack_entries(game.path_join("SR.pak"), art)
	var song := game.path_join("Song/SR01")
	DirAccess.make_dir_recursive_absolute(song)
	_write_pack(song.path_join("Song.pak"), "songtitle", button)


# One-way setup for testing the real child entry on the same generated assets.
func _stage_title_fixture(folder: String) -> void:
	var dir := DirAccess.open(folder) if folder.is_absolute_path() else null
	if not folder.get_file().begins_with("urgal-hy-authored-fixture-") or dir == null \
			or not dir.get_directories().is_empty() or not dir.get_files().is_empty():
		quit(2)
		return
	_make_title_offer_fixture(folder.path_join("game"), true, true)
	print("HY_GENERATED_TITLE_FIXTURE=READY")
	quit(0)


# Generated assets exercise exactly the same owned channel as a staged install.
func _run_title_channel(args: PackedStringArray) -> void:
	if args.size() != 2 or args[1] not in ["both", "start-only", "both-delayed"]:
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-hy-title-fixture")
	if temp == null:
		quit(2)
		return
	var fixture := temp.get_current_dir()
	var game := fixture.path_join("game")
	_make_title_offer_fixture(game, args[1] != "start-only", args[1] == "both-delayed")
	var result := await TitleChannel.serve(self, game, args[0])
	temp = null
	TitleChannel.finish(self, args[0], result if not DirAccess.dir_exists_absolute(fixture) else {})


func _check_title_request_framing() -> void:
	var nonce := "a".repeat(32)
	var valid := (nonce + ":X").to_ascii_buffer()
	var cases := [
		[valid, "X"], [(nonce + ":S").to_ascii_buffer(), "S"], [(nonce + ":F").to_ascii_buffer(), "F"],
		[valid.slice(0, 33), ""], [valid + PackedByteArray([0]), ""],
		[valid + PackedByteArray([10]), ""], [valid + valid, ""],
		[("b" + nonce.substr(1) + ":X").to_ascii_buffer(), ""], [(nonce + ":C").to_ascii_buffer(), ""],
	]
	for win_padding: bool in [false, true]:
		for entry: Array in cases:
			var payload: PackedByteArray = entry[0]
			var offset: Array[int] = [0]
			var reader := func(count: int) -> PackedByteArray:
				var finish := mini(offset[0] + count, payload.size())
				var block := payload.slice(offset[0], finish)
				offset[0] = finish
				if win_padding and not block.is_empty():
					block.resize(count)
				return block
			_check(TitleChannel._read_request(reader, nonce) == entry[1], "Require one exact title request and EOF")


func _check_title_discovery(host: UrgalLauncher) -> void:
	var before := failures
	var temp := DirAccess.create_temp("urgal-hy-title-offer")
	if temp == null:
		_check(false, "Create owned title-discovery fixture")
		return
	var fixture := temp.get_current_dir()
	for selected: String in ["start", "free_play"]:
		var game := fixture.path_join(selected)
		_make_title_offer_fixture(game, true)
		host.save_root = fixture.path_join(selected + "-saves")
		if not host.boot_game_dir(game).ok:
			_check(false, "Independent live game boot for each title branch")
			return
		await process_frame
		var p := host.active_player as KogadoHyMainPlayer
		var offer := TitleDriver.observe_title_actions(host)
		_check(offer.get("targets", {}).keys() == ["start", "free_play"], "One live title exposes both supported choices")
		if offer.is_empty() or not offer.targets.has(selected):
			host.stop_game()
			continue
		var layer := p.surface_renderer._title_layer("")
		var id: String = layer.buttons.find_key(selected)
		var original: Rect2i = layer.tree.node(id).local
		layer.tree.set_rect(id, Rect2i(original.position + Vector2i(40, 0), original.size))
		_check(TitleDriver.submit_title_action(host, offer, selected).is_empty()
			and p.app_state == p.AppState.TITLE and p.title_pressed.is_empty(),
			"Old moved target must not receive input and its offer is spent")
		layer.tree.set_rect(id, original)
		var fresh := TitleDriver.observe_title_actions(host)
		var receipt := TitleDriver.submit_title_action(host, fresh, selected)
		var expected := "story_wait" if selected == "start" else "song_select"
		_check(receipt == {"accepted": selected, "scene": expected},
			"Actual release and independently observed branch agree")
		_check(TitleDriver.submit_title_action(host, fresh, selected).is_empty()
			and p.saves.list_files().is_empty(), "Spent offers cannot replay, no saves touched")
		host.stop_game()

	var game := fixture.path_join("one-offer")
	_make_title_offer_fixture(game, false)
	host.save_root = fixture.path_join("one-offer-saves")
	if not host.boot_game_dir(game).ok:
		_check(false, "Boot disabled-title-button fixture")
		return
	await process_frame
	var p := host.active_player as KogadoHyMainPlayer
	var live := TitleDriver.observe_title_actions(host)
	_check(live.get("targets", {}).keys() == ["start"]
		and TitleDriver.submit_title_action(host, live, "free_play").is_empty()
		and p.app_state == p.AppState.TITLE and p.title_pressed.is_empty(),
		"Authored disabled Free Play is an absent scoped offer, not a failed dispatch")
	host.stop_game()
	if failures == before:
		_title_discovery_exercised = true
		print("HY_PORT_TITLE_DISCOVERY=PASS branches=2")


func _run() -> void:
	_check_title_request_framing()
	var host := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(host)
	var fixture := OS.get_cache_dir().path_join("urgal_launcher_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(fixture):
		push_error("Refusing to reuse an existing test directory")
		quit(1)
		return
	_check(host.save_root == "user://urgal_launcher_saves", "Standalone saves must stay separate")
	host.save_root = fixture.path_join("fresh")
	_make_fixture(fixture)
	var shared_legacy := UrgalSaveSandbox.new()
	shared_legacy.configure("symphonic_rain", host.save_root)
	var marker := "Legacy fixture cannot be attributed to this installation".to_utf8_buffer()
	_check(shared_legacy.write_bytes_atomic("manual-recovery.txt", marker) == OK, "Seed unrelated legacy fixture")
	var choose := host.get_node("VBox/ChooseFolder") as Button
	choose.pressed.emit()
	var dialog := host.get_node("GameFolder") as FileDialog
	dialog.current_dir = fixture
	dialog.get_ok_button().pressed.emit()
	var p := host.active_player as KogadoHyMainPlayer
	_check(not dialog.visible and p != null, "Synthetic Hy folder selection did not produce a player")
	if p != null:
		_check(host.active_engine == p.engine and host.vfs == p.vfs and host.input_bus == p.input_bus \
			and host.audio_clock == p.clock and host.save_sandbox == p.saves, "Launcher must use player's services")
		_check(not host.get_node("VBox").visible and not host.compositor.visible, "Launcher obscures player")
		_check(p.saves.get_game_dir() == host.save_root.path_join(UrgalSaveSandbox.installation_id("kogado_hy", "symphonic_rain", fixture)) \
			and shared_legacy.read_bytes("manual-recovery.txt") == marker and p.saves.list_files().is_empty() \
			and not p.system_data.has_global_flag(0x3D), "Synthetic fresh profile must start empty")
		_check(p.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32(), "Title not drawn")
		p.clock.enable_manual_mode()
		host._process(0.025)
		p._process(0.025)
		_check(is_equal_approx(p.clock.get_time_sec(), 0.025), "Clock must tick exactly once")
		host.input_bus.action_triggered.connect(func(_a, _b, _c): extra_input += 1)
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.pressed = true
		host._unhandled_input(key)
		_check(extra_input == 0, "Input double-dispatched")
		var down := InputEventKey.new()
		down.keycode = KEY_DOWN
		down.pressed = true
		p._input(down)
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.title_modal.is_empty() and p.avg_current_script == "a01",
			"Fresh focused Start must load the synthetic a01 without showing SideWin")
		# Prepare a separate SRSys and verify a new player loads it at boot.
		var prepared := UrgalSaveSandbox.new()
		host.save_root = fixture.path_join("prepared")
		prepared.configure_installation("kogado_hy", "symphonic_rain", fixture, host.save_root)
		var unlocked := HySystemData.new()
		unlocked.set_global_flag(0x3D, true)
		_check(unlocked.save_to_sandbox(p.engine.codec, prepared) == OK, "Failed to stage SRSys")
		p.exit_requested.emit()
		var prepared_boot := host.boot_game_dir(fixture)
		await process_frame
		_check(host.active_player != null, "A deferred exit stopped the replacement player")
		p = host.active_player as KogadoHyMainPlayer
		_check(prepared_boot.ok and p != null and p.saves.get_game_dir() == prepared.get_game_dir() \
			and p.system_data.has_global_flag(0x3D), "Prepared player must load side unlock from its own profile")
		if p == null:
			quit(1)
			return
		p._input(down)
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.TITLE and p.title_modal == "side",
			"Flag 0x3D focused Start must enter SideWin, not AVG")
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.avg_current_script == "a01",
			"Confirming Da Capo in SideWin must load the same synthetic a01")
		_write_pack(fixture.path_join("Script.pak"), "a01", PackedByteArray([0]))
		var rejected := host.boot_game_dir(fixture)
		_check(not rejected.ok and host.active_player == p and host.active_engine == p.engine and p.engine.is_booted,
			"Corrupt game must not replace a running player")
		var previous := p.engine
		p.exit_requested.emit()
		await process_frame
		_check(not previous.is_booted and not is_instance_valid(p) and host.active_engine == null \
			and host.get_node("VBox").visible, "Teardown must release the player and restore the chooser")
	_check_read_handoff(host, fixture)
	for file in ["SR.pak", "Script.pak", "FixtureRuntime.exe"]:
		DirAccess.remove_absolute(fixture.path_join(file))
	_check_bound_title_readiness(host, fixture)
	_check_startup_patch(host)
	await _check_title_discovery(host)
	_check(_title_discovery_exercised, "Title discovery did not finish both branches and refusal controls")

	var sr := OS.get_environment("URGAL_SR_DIR")
	if sr.is_empty():
		sr = OS.get_environment("KOGADO_SR_DIR")
	if not sr.is_empty():
		for cycle in range(2):
			host.save_root = fixture.path_join("live-%d" % cycle)
			if cycle == 0:
				choose.pressed.emit()
				dialog.current_dir = sr
				dialog.get_ok_button().pressed.emit()
				_check(not dialog.visible, "Chooser must close before entering Hy")
			else:
				_check(host.boot_game_dir(sr).ok, "Direct Hy boot failed")
			p = host.active_player as KogadoHyMainPlayer
			_check(p != null, "Real Hy title boot failed")
			if p != null:
				await process_frame
				_check(p.engine.game_dir == sr.rstrip("/") and p.app_state == KogadoHyMainPlayer.AppState.TITLE, "Wrong title selection")
				_check(p.saves.get_game_dir() == host.save_root.path_join(UrgalSaveSandbox.installation_id("kogado_hy", "symphonic_rain", sr)) \
					and p.saves.list_files().is_empty() and not p.system_data.has_global_flag(0x3D),
					"Real boot must not inherit synthetic or previous live saves")
				_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("start").get_center()))
				_check(p.title_modal.is_empty(), "Fresh Start must bypass SideWin")
				_check(preload("res://tests/kogado_hy/isolated_player.gd").advance_title_entry(p), "Submitted Start completes both page transitions")
				_check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
				_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.avg_current_script == "scr0001" \
					and p.engine.vm.dialogue_log.size() == 1 and not p.engine.vm.message_buffer.is_empty(), "Expected first Da Capo dialogue")
				print("[Urgal] Live launcher: first dialogue count=", p.engine.vm.dialogue_log.size())
				if cycle == 0:
					host.stop_game()
				else:
					p.enter_title()
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("exit").get_center()))
					_check(p.title_modal == "exit", "Real Title Exit opens confirmation")
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("no", "exit").get_center()))
					_check(p.title_modal.is_empty() and host.active_player == p, "Real No stays on title")
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("exit").get_center()))
					_button(p.framebuffer, Vector2(p.surface_renderer.title_rect("yes", "exit").get_center()), true)
					_check(p.title_pressed == "yes" and host.active_player == p, "Real Yes waits for release")
					_button(p.framebuffer, Vector2(p.surface_renderer.title_rect("yes", "exit").get_center()), false)
					await process_frame
					_check(host.get_node("VBox").visible, "Real confirmation returns to the chooser")
				await process_frame
				_check(not is_instance_valid(p) and host.active_player == null and host.active_engine == null,
					"Live handoff %d left a player attached" % cycle)
		# The audio thread retires stopped WAV playback asynchronously.
		var deadline := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < deadline:
			await process_frame
	host.free()
	for profile in ["fresh", "prepared", "read-handoff", "bound-title-saves", "live-0", "live-1"]:
		var profile_root := fixture.path_join(profile)
		if DirAccess.dir_exists_absolute(profile_root):
			for profile_id: String in DirAccess.get_directories_at(profile_root):
				var game := profile_root.path_join(profile_id)
				for file in DirAccess.get_files_at(game):
					DirAccess.remove_absolute(game.path_join(file))
				DirAccess.remove_absolute(game)
			DirAccess.remove_absolute(profile_root)
	_check(DirAccess.remove_absolute(fixture) == OK, "Fixture cleanup failed")
	print("[Urgal] Launcher/Hy handoff failures=", failures)
	quit(1 if failures > 0 else 0)
