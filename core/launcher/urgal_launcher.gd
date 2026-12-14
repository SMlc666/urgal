class_name UrgalLauncher
extends Control

## ScummVM-style unified multi-engine launcher for Urgal.
## Registers all engine plugins, auto-detects a game directory, binds Core Layer 0+2
## services, and boots the matched engine.

const HY_SCENE := preload("res://scenes/main.tscn")

var registry: UrgalEngineRegistry = UrgalEngineRegistry.new()
var vfs: UrgalVFS = UrgalVFS.new()
var audio_clock: UrgalSampleAudioClock = UrgalSampleAudioClock.new()
var input_bus: UrgalInputBus = UrgalInputBus.new()
var save_sandbox: UrgalSaveSandbox = UrgalSaveSandbox.new()
var compositor: UrgalLayerCompositor = null
var active_engine: UrgalEngine = null
var active_player: Control = null
var _folder_dialog: FileDialog
var _patch_dialog: FileDialog
var mobile: Control
var hy_save_root := "user://urgal_launcher_saves"
var patch_store: UrgalPatchStore = UrgalPatchStore.new()
var cli_patch_path := ""
var _last_game_dir := ""
var _patch_status_label: Label = null

@onready var status_label: Label = $VBox/StatusLabel


func _ready() -> void:
	compositor = UrgalLayerCompositor.new()
	compositor.name = "LayerCompositor"
	add_child(compositor)

	register_builtin_engines()

	if OS.has_feature("android"):
		_start_mobile()
		return
	_setup_desktop_patch_controls()
	cli_patch_path = _parse_cli_arg("--patch=")
	var cli_dir := _parse_cli_game_dir()
	if cli_dir != "":
		var result := boot_game_dir(cli_dir)
		if not result.ok:
			push_error(result.message)
			if DisplayServer.get_name() == "headless":
				get_tree().quit(1)
	elif status_label != null:
		status_label.text = "Urgal Multi-Engine Runtime Ready | Registered Engines: %s\nChoose a game folder or pass -- --game-dir=/path/to/game." % ", ".join(registry.list_engine_ids())


func _start_mobile(grants: Variant = null, read_root := Callable()) -> void:
	$VBox.hide()
	compositor.hide()
	mobile = preload("res://core/launcher/mobile/session.gd").new()
	mobile.library.grants = grants
	if read_root.is_valid():
		mobile.library.read_root = read_root
	add_child(mobile)


func _choose_folder() -> void:
	if active_engine != null:
		return
	if _folder_dialog == null:
		_folder_dialog = FileDialog.new()
		_folder_dialog.name = "GameFolder"
		_folder_dialog.title = "Open game folder"
		_folder_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_folder_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_folder_dialog.dir_selected.connect(_open_selected_folder)
		add_child(_folder_dialog)
	_folder_dialog.popup_centered_ratio(0.8)


func _open_selected_folder(path: String) -> void:
	if active_engine == null:
		boot_game_dir(path)


func register_builtin_engines() -> void:
	registry.register_engine("kogado_hy", func() -> UrgalEngine: return UrgalKogadoHyEngine.new())
	registry.register_engine("entis_gls", func() -> UrgalEngine: return UrgalEntisGlsEngine.new())


func boot_game_dir(game_dir: String) -> Dictionary:
	var det := registry.detect_game(game_dir)
	if not bool(det.get("matched", false)):
		return _boot_failure(det, ERR_FILE_UNRECOGNIZED, "No matching engine found.")

	var eid := String(det["engine_id"])
	if eid == "kogado_hy":
		return _boot_hy(game_dir, det)

	var eng := registry.create_engine(eid)
	var next_saves := UrgalSaveSandbox.new()
	next_saves.configure(String(det["game_id"]))
	eng.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), compositor, UrgalInputBus.new(), next_saves)
	var err := eng.boot(game_dir)
	var player: Control = null
	if err == OK and eng.has_method("attach_player"):
		err = eng.call("attach_player", self)
		if err == OK:
			player = eng.call("get_player") as Control
			if player == null:
				err = ERR_CANT_CREATE
	if err != OK:
		eng.shutdown()
		return _boot_failure(det, err, "Could not start %s: %s" % [eid, error_string(err)])
	return _activate(eng, player, det)


func _boot_hy(game_dir: String, det: Dictionary) -> Dictionary:
	# Detection alone does not mean an arbitrary HyPack title is playable.
	if det["game_id"] != "symphonic_rain":
		return _boot_failure(det, ERR_UNAVAILABLE, "No player for this HyPack profile.")
	# Do not boot a second registry instance. The shared scene owns its engine,
	# signals, renderers and Godot input. Its embedded _ready does not auto-boot.
	_last_game_dir = game_dir
	var player := HY_SCENE.instantiate() as KogadoHyMainPlayer
	add_child(player)
	player.saves.configure(String(det["game_id"]), hy_save_root)
	var resolved_patch := _resolve_patch_for_boot(game_dir, "kogado_hy", String(det["game_id"]))
	var err := player.boot_game(game_dir)
	if err == OK and resolved_patch != null:
		player.engine.apply_patch(resolved_patch)
		# Re-apply current scene with patch active so entry text/assets see the overlay.
		if player.engine.vm != null and not player.engine.vm.current_scene_alias.is_empty():
			player.engine.load_scene(player.engine.vm.current_scene_alias)
	# Keep keyboard-only desktop titles usable. A touch-first host cannot
	# commit a grant for a title with no reachable, painted Start button.
	if err == OK and not player.is_title_boot_ready(mobile != null):
		err = ERR_FILE_CORRUPT
	if err != OK:
		player.engine.shutdown()
		player.free()
		return _boot_failure(det, err, "Could not load the Hy title or entry script.")
	var previous := active_player as KogadoHyMainPlayer
	if previous != null and previous.system_data.authored_reads.dirty \
			and previous.system_data.authored_reads.is_same_profile(player.saves):
		# The successor loaded the shared profile before the outgoing player
		# could flush. Keep the outgoing session on a real write conflict;
		# otherwise refresh the booted successor before _activate frees it.
		err = previous.flush_authored_reads()
		if err == OK:
			err = player.system_data.authored_reads.refresh_from(player.saves)
		if err != OK:
			player.engine.shutdown()
			player.free()
			return _boot_failure(det, err, "Could not hand off the dialogue-read history; the previous game stays open.")
	# A player must not free itself during input dispatch or stop a successor.
	player.exit_requested.connect(_hy_exit.bind(player.get_instance_id()), CONNECT_DEFERRED)
	return _activate(player.engine, player, det)


func _hy_exit(player_id: int) -> void:
	if active_player != null and active_player.get_instance_id() == player_id:
		stop_game()


func _boot_failure(det: Dictionary, err: Error, message: String) -> Dictionary:
	if active_engine == null:
		status_label.text = message
	return {"ok": false, "error": err, "detection": det, "message": message}


func _activate(eng: UrgalEngine, player: Control, det: Dictionary) -> Dictionary:
	# Only replace a running session after its successor has actually booted.
	stop_game()
	active_engine = eng
	active_player = player
	vfs = eng.vfs
	input_bus = eng.input_bus
	audio_clock = eng.audio_clock
	save_sandbox = eng.save_sandbox
	$VBox.visible = player == null
	compositor.visible = player == null
	var status := eng.get_runtime_status()
	var phase := "Starting" if player != null else "Detected"
	if player is KogadoHyMainPlayer or bool(status.get("running", false)):
		phase = "Running"
	status_label.text = "%s [%s] %s" % [phase, det["engine_id"], det["title"]]
	print("[Urgal] ", status_label.text)
	return {"ok": true, "engine_id": det["engine_id"], "detection": det, "status": status}


func stop_game() -> void:
	if active_engine == null:
		return
	if active_player is KogadoHyMainPlayer:
		var hy := active_player as KogadoHyMainPlayer
		hy.stop_opening_mpeg()
		hy.audio_mgr.stop_all()
		hy.free()
	# Other hosted adapters own their player teardown.
	active_engine.shutdown()
	active_engine = null
	active_player = null
	vfs.clear()
	audio_clock.stop()
	if mobile != null:
		mobile.returned()
	else:
		$VBox.show()
		compositor.show()
	status_label.text = "Urgal Multi-Engine Runtime Ready"


func _process(delta: float) -> void:
	# Hy's node drives its VM/Musicu; its engine.tick only drives the shared
	# sample clock. Do not manually call the node's _process a second time.
	if active_player != null and not active_player is KogadoHyMainPlayer:
		return
	if active_engine != null and active_engine.is_booted:
		active_engine.tick(delta)


func _unhandled_input(event: InputEvent) -> void:
	if active_player != null:
		return
	if active_engine != null and active_engine.is_booted:
		var ev := input_bus.dispatch_event(event)
		if ev["type"] != "none":
			active_engine.handle_input(ev)


func _setup_desktop_patch_controls() -> void:
	if not has_node("VBox"):
		return
	var vbox := $VBox
	_patch_status_label = Label.new()
	_patch_status_label.name = "PatchStatusLabel"
	vbox.add_child(_patch_status_label)
	var row := HBoxContainer.new()
	row.name = "PatchControls"
	vbox.add_child(row)
	var select_btn := Button.new()
	select_btn.text = "Select patch…"
	select_btn.pressed.connect(_choose_patch)
	row.add_child(select_btn)
	var disable_btn := Button.new()
	disable_btn.text = "Disable patch"
	disable_btn.pressed.connect(_disable_patch)
	row.add_child(disable_btn)
	var rollback_btn := Button.new()
	rollback_btn.text = "Rollback patch"
	rollback_btn.pressed.connect(_rollback_patch)
	row.add_child(rollback_btn)
	_refresh_patch_status()


func _refresh_patch_status() -> void:
	if _patch_status_label == null:
		return
	var st := patch_store.get_status("kogado_hy", "symphonic_rain")
	if bool(st.get("enabled", false)):
		var act: Dictionary = st.active
		_patch_status_label.text = "Patch: %s v%s (%s)" % [
			String(act.get("patch_id", "")),
			String(act.get("patch_version", "")),
			String(act.get("title", "")),
		]
	else:
		_patch_status_label.text = "Patch: None (Original)"
	var err_msg := String(st.get("last_error", ""))
	if not err_msg.is_empty():
		_patch_status_label.text += " | Last error: " + err_msg


func _choose_patch() -> void:
	if active_engine != null:
		return
	if _patch_dialog == null:
		_patch_dialog = FileDialog.new()
		_patch_dialog.name = "PatchFile"
		_patch_dialog.title = "Select patch archive (.urgalpatch)"
		_patch_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_patch_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_patch_dialog.filters = PackedStringArray(["*.urgalpatch ; Urgal Patch", "*.zip ; Zip Archive"])
		_patch_dialog.file_selected.connect(_on_patch_selected)
		add_child(_patch_dialog)
	_patch_dialog.popup_centered_ratio(0.8)


func _on_patch_selected(path: String) -> void:
	if _last_game_dir.is_empty():
		cli_patch_path = path
		if _patch_status_label != null:
			_patch_status_label.text = "Patch staged (will validate on game open): " + path.get_file()
		return
	patch_store.import_and_enable_file(path, _last_game_dir, "kogado_hy", "symphonic_rain")
	_refresh_patch_status()


func _disable_patch() -> void:
	cli_patch_path = ""
	patch_store.disable("kogado_hy", "symphonic_rain")
	_refresh_patch_status()


func _rollback_patch() -> void:
	cli_patch_path = ""
	if _last_game_dir.is_empty():
		patch_store.disable("kogado_hy", "symphonic_rain")
	else:
		patch_store.rollback("kogado_hy", "symphonic_rain", _last_game_dir)
	_refresh_patch_status()


func _resolve_patch_for_boot(game_dir: String, engine_id: String, game_id: String) -> UrgalPatchPackage:
	if not cli_patch_path.is_empty():
		var res := patch_store.import_and_enable_file(cli_patch_path, game_dir, engine_id, game_id)
		_refresh_patch_status()
		if bool(res.get("ok", false)):
			return res.get("package", null) as UrgalPatchPackage
		push_warning("[UrgalPatch] CLI patch rejected: " + String(res.get("message", "")))
	var loaded := patch_store.load_active_package(engine_id, game_id, game_dir)
	_refresh_patch_status()
	if bool(loaded.get("ok", false)) and bool(loaded.get("enabled", false)):
		return loaded.get("package", null) as UrgalPatchPackage
	return null


static func _parse_cli_arg(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	return ""


static func _parse_cli_game_dir() -> String:
	return _parse_cli_arg("--game-dir=")
