extends SceneTree
## Synthetic title/GUI pointer and dedicated system SE slot regression.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const RAIN01 := "SR/SysSERain01.adp"
const RAIN02 := "SR/SysSERain02.adp"
const RAIN03 := "SR/SysSERain03.adp"
const PAGE := "SR/SysSEPage.adp"
const CLICK04 := "SR/SysSEClick04.adp"
const CLICK05 := "SR/SysSEClick05.adp"
const CLICK03 := "SR/SysSEClick03.adp"
const CLICK06 := "SR/SysSEClick06.adp"
var failures := 0


class SpyAudio extends HyAudioManager:
	var paths: Array[String] = []
	var gains: Array[int] = []

	func play_ui_se(path: String, master: int) -> AudioStreamWAV:
		if not path.is_empty():
			paths.append(path)
			gains.append(master)
		return null


class TestProvider extends RefCounted:
	var read_count := 0

	func has_entry(path: String) -> bool:
		return path.get_file() in ["fixture.wav", "second.wav", "missing.adp"]

	func read_entry(path: String) -> PackedByteArray:
		if path.get_file() == "missing.adp":
			return PackedByteArray()
		read_count += 1
		var raw := PackedByteArray()
		# Real AudioStreamPlayer lifetime without relying on device-clock progress.
		raw.resize(44 + 88200)
		for item: Array in [[0, "RIFF"], [8, "WAVEfmt "], [36, "data"]]:
			var magic: PackedByteArray = String(item[1]).to_ascii_buffer()
			for i in magic.size():
				raw[int(item[0]) + i] = magic[i]
		raw.encode_u32(4, raw.size() - 8)
		raw.encode_u32(16, 16)
		raw.encode_u16(20, 1)
		raw.encode_u16(22, 1)
		raw.encode_u32(24, 44100)
		raw.encode_u32(28, 88200)
		raw.encode_u16(32, 2)
		raw.encode_u16(34, 16)
		raw.encode_u32(40, raw.size() - 44)
		raw.encode_s16(44, 117 if path.get_file() == "fixture.wav" else -117)
		raw.encode_s16(46, 96)
		return raw


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func click(p: KogadoHyMainPlayer, pos: Vector2i, down: bool, canceled: bool = false) -> void:
	var e := InputEventMouseButton.new()
	var rect := p.framebuffer.get_global_rect()
	var scale := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	e.position = rect.get_center() + (Vector2(pos) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.canceled = canceled
	check(p.framebuffer.screen_to_logical(e.position) == pos, "Window click must land in authored logical dimensions")
	p.get_viewport().push_input(e, true)


func _forms() -> void:
	root.size = Vector2i(970, 739)
	var p := KogadoHyMainPlayer.new()
	var spy := SpyAudio.new()
	p.audio_mgr.free()
	p.audio_mgr = spy
	if not Isolation.attach(root, p):
		check(false, "isolated host")
		p.free()
		return
	await process_frame
	await process_frame
	p.framebuffer.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2(23, 19)
	p.framebuffer.size = Vector2(901, 687)
	p.engine.profile = SrTitleProfile.new()
	p.config_state.se_vol = 37
	var form := HyDfmLoader.parse_tpf0_bytes(TitleFixture.form_bytes())
	for button: Dictionary in form.children:
		if button.name in ["BtnStart", "BtnLoad", "BtnFreePlay"]:
			button.props.OnMouseEnter = "BtnMouseEnter"
	# Config deliberately lacks an authored MouseEnter.
	var r := p.surface_renderer
	r._surface_cache["SR/FixtureBackground"] = UrgalSurface.new(200, 100, Color.BLACK)
	r._surface_cache["SR/FixtureButton"] = UrgalSurface.new(18, 36, Color.WHITE)
	r.set_title_form(form)
	p.system_data.set_global_flag(0x3D)
	p.enter_title()
	var a := Vector2i(60, 33)
	var b := Vector2i(25, 33)
	var cfg := Vector2i(90, 33)
	var off := Vector2i(300, 190)
	check(r.hit_test_title(a) == "start" and r.hit_test_title(b) == "load"
		and r.hit_test_title(cfg) == "config", "actual DFM gesture controls are mounted")
	p.handle_logical_move(a)
	p.handle_logical_move(a + Vector2i(1, 0))
	r.render_title_screen("start")
	p.handle_logical_move(Vector2i(129, 72)) # disabled Free Play
	p.handle_logical_move(cfg) # clickable but no authored MouseEnter
	p.handle_logical_move(b)
	p.handle_logical_move(off)
	p.handle_logical_move(b)
	check(spy.paths == [RAIN02, RAIN02, RAIN02] and spy.gains == [37, 37, 37],
		"only physical enter/re-enter of an eligible authored control uses the current SE volume")
	spy.paths.clear()
	click(p, b, true)
	p.handle_logical_move(a)
	click(p, a, false)
	click(p, a, true)
	click(p, a, false, true)
	click(p, a, false)
	click(p, a, true)
	p._forms.window_event(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.handle_logical_move(b)
	p._forms.window_event(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	click(p, a, false)
	check(spy.paths.is_empty() and p.title_modal.is_empty(), "drag-away, canceled and stale releases are silent")
	click(p, a, true)
	check(spy.paths.is_empty(), "down is not OnClick")
	click(p, a, false)
	click(p, a, false)
	check(spy.paths == [RAIN03] and p.title_modal == "side", "matching release emits one cue and opens SideWin")
	spy.paths.clear()
	check(p.handle_logical_click(off, MOUSE_BUTTON_RIGHT) == "modal_cancel" and spy.paths == [PAGE],
		"intentional native right-dialog close is not a canceled capture")
	spy.paths.clear()
	p._actions.title("exit")
	p._actions.title("no")
	p._actions.title("exit")
	var exit_calls: Array[int] = []
	p.exit_requested.connect(func(): exit_calls.append(1))
	p._actions.title("yes")
	p._actions.title("yes")
	check(spy.paths == [PAGE, PAGE, PAGE] and exit_calls.size() == 1,
		"Quit opens with Page, No plays Page, native Yes has no cue and submits once")

	spy.paths.clear()
	p.open_load_menu(p.AppState.TITLE)
	check(p._actions.slot_picker({"type": "slot", "slot": 0}) == "action_noop" and spy.paths == [CLICK04],
		"raw empty slot still emits native MouseDown click; it never arms Load")
	p._actions.slot_picker({"type": "action"})
	check(spy.paths == [CLICK04], "disabled Load action is silent")
	p._actions.slot_picker({"type": "close"})
	check(spy.paths == [CLICK04, CLICK05], "Close has a separate authored accepted button cue")

	spy.paths.clear()
	p.open_config_menu(p.AppState.TITLE)
	p._actions.config({"type": "slider_step", "id": "bgm_vol", "delta": 1})
	p._actions.config({"type": "button", "id": "fps_30", "group": "fps", "val": 2})
	p._actions.config({"type": "button", "id": "cfg_exit", "group": "action", "val": "exit"})
	check(spy.paths == [CLICK03, CLICK06], "not every Config widget has the same sound; slider and different buttons are separate")

	spy.paths.clear()
	p.app_state = p.AppState.AVG
	p.avg_menu_open = true
	var menu := p.system_ui_renderer.menu_win
	menu.open(true, 1)
	var rows := menu.get_paint_rows()
	var disabled: Rect2i = rows[0].rect
	var enabled: Rect2i = rows[1].rect
	p.handle_logical_move(disabled.get_center())
	click(p, disabled.get_center(), true)
	click(p, disabled.get_center(), false)
	check(spy.paths.is_empty(), "disabled MenuWin component is silent")
	p.handle_logical_move(enabled.get_center())
	p.handle_logical_move(enabled.get_center())
	click(p, enabled.get_center(), true)
	click(p, disabled.get_center(), false)
	check(spy.paths == [RAIN02], "MenuWin hover runs once, mismatched release cannot play a click")
	click(p, enabled.get_center(), true)
	click(p, enabled.get_center(), false)
	check(spy.paths == [RAIN02, RAIN01], "MenuWin matching release is Rain01, not a generic title click")
	p.free()


func _audio_boundary() -> void:
	var vfs := UrgalVFS.new()
	var provider := TestProvider.new()
	vfs.mount_provider("SR", provider)
	var manager := HyAudioManager.new()
	manager.configure(null, vfs)
	if not manager.has_method("play_ui_se"):
		check(false, "there must be a real named system SE slot")
		manager.free()
		return
	var wav: AudioStreamWAV = manager.call("play_ui_se", "SR/fixture.wav", 50)
	var ui := manager.get_node_or_null("SystemSEPlayer") as AudioStreamPlayer
	check(wav != null and ui != null and ui.stream == wav and wav.mix_rate == 44100
		and wav.data.decode_s16(0) == 117 and wav.loop_mode == AudioStreamWAV.LOOP_DISABLED,
		"normal shared decoder feeds a dedicated nonlooping system sample")
	check(ui != null and is_equal_approx(ui.volume_db, -20.0), "50 uses native 0.4 dB steps")
	check(manager.last_se_id == -1 and manager.se_player.stream == null
		and manager.bgm_player.stream == null, "VM SE and BGM unchanged")
	var same: AudioStreamWAV = manager.call("play_ui_se", "SR/fixture.wav", 0)
	check(same == wav and provider.read_count == 1 and ui != null and ui.volume_db == -100.0,
		"identical source stream is reused with current master gain and no additional decode")
	manager.stop_all()
	check(ui != null and ui.stream == wav, "handoff does not unload a separate system cue")
	manager.configure(null, vfs)
	check(ui != null and ui.stream == null, "new underlying archive tears down old system slot")
	check(manager.call("play_ui_se", "SR/missing.adp", 100) == null, "missing sample cannot trigger another slot")

	manager.free()


func _live_gain() -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		check(false, "isolated live-gain host")
		p.free()
		return
	p.set_process(false)
	var vm := SR01ScriptVM.new()
	vm.se_volume_pct = 60
	p.engine.vm = vm
	var provider := TestProvider.new()
	p.vfs.mount_provider("SR", provider)
	var audio := p.audio_mgr
	audio.configure(null, p.vfs)
	audio.se_placement = HyAudioManager.SourcePlacement.new(Vector2i(0, 20))
	p.config_state.se_vol = 50
	p.config_state.rear_vol = 80
	p.config_state.bgm_vol = 37
	p.apply_config()
	var wav := audio.play_ui_se("SR/fixture.wav", 50)
	var player := audio.ui_se_player
	var transport := player.get_stream_playback()
	check(wav != null and transport != null and player.playing and player.volume_db == -20.0,
		"live named sample starts on the actual dedicated player")
	# Rear VM SE has its own master and script multiplier. No test device
	# clock or actual sound hardware is needed to distinguish transport identity.
	var unrelated: AudioStreamWAV = wav.duplicate()
	audio.se_player.stream = unrelated
	audio.se_player.play()
	audio.bgm_player.stream = unrelated
	audio.bgm_player.play()
	var vm_transport := audio.se_player.get_stream_playback()
	var bgm_transport := audio.bgm_player.get_stream_playback()
	var vm_db := audio.se_player.volume_db
	var bgm_db := audio.bgm_player.volume_db
	check(vm_transport != null and bgm_transport != null and is_equal_approx(audio.se_player.volume_linear, 0.48),
		"independent rear VM SE uses 80 × 60%, not the UI master")
	p.app_state = p.AppState.CONFIG_MENU
	p._actions.config({"type": "slider_step", "id": "se_vol", "delta": -1})
	check(p.config_state.se_vol == 49 and is_equal_approx(player.volume_db, -20.4),
		"quiet Config step updates the master on the currently playing UI cue")
	for item in [[0, -100.0], [1, -39.6], [99, -0.4], [100, 0.0]]:
		p._actions.config({"type": "slider_set", "id": "se_vol", "value": item[0]})
		check(is_equal_approx(player.volume_db, item[1]), "live UI gain point %d" % int(item[0]))
		check(audio.ui_se_player == player and player.playing and player.stream == wav
			and player.get_stream_playback() == transport and provider.read_count == 1,
			"changing master never replaces, reloads or replays the SystemSE transport")
		check(audio.se_player.stream == unrelated and audio.se_player.get_stream_playback() == vm_transport
			and is_equal_approx(audio.se_player.volume_db, vm_db)
			and audio.bgm_player.stream == unrelated and audio.bgm_player.get_stream_playback() == bgm_transport
			and is_equal_approx(audio.bgm_player.volume_db, bgm_db),
			"live SystemSE update leaves the independent rear VM SE and BGM sources unchanged")
	for active in [player, audio.se_player, audio.bgm_player]:
		active.stop()
		active.stream = null
	p.free()


func _run() -> void:
	await _forms()
	_audio_boundary()
	_live_gain()
	await create_timer(0.08).timeout # Allow Dummy to retire stopped playback objects.
	if failures == 0:
		print("[PASS] Hy authored system UI sound timing and separate named channel")
	quit(1 if failures > 0 else 0)
