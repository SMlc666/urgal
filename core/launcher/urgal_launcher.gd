class_name UrgalLauncher
extends Control

## ScummVM-style unified multi-engine launcher for Urgal.
## Registers all engine plugins, auto-detects a game directory, binds Core Layer 0+2
## services, resolves universal UrgalPatchManifest overlays, and boots the matched engine.

const HY_SCENE := preload("res://scenes/main.tscn")

var registry: UrgalEngineRegistry = UrgalEngineRegistry.new()
var vfs: UrgalVFS = UrgalVFS.new()
var audio_clock: UrgalSampleAudioClock = UrgalSampleAudioClock.new()
var input_bus: UrgalInputBus = UrgalInputBus.new()
var save_sandbox: UrgalSaveSandbox = UrgalSaveSandbox.new()
var compositor: UrgalLayerCompositor = null
var active_engine: UrgalEngine = null
var active_player: Control = null
var active_patches: Array[UrgalPatchManifest] = []
var _folder_dialog: FileDialog
var mobile: Control
var hy_save_root := "user://urgal_launcher_saves"

@onready var status_label: Label = $VBox/StatusLabel


func _ready() -> void:
	compositor = UrgalLayerCompositor.new()
	compositor.name = "LayerCompositor"
	add_child(compositor)

	register_builtin_engines()

	if OS.has_feature("android"):
		_start_mobile()
		return
	var cli_dir := _parse_cli_game_dir()
	if cli_dir != "":
		var result := boot_game_dir(cli_dir)
		if not bool(result.get("ok", false)):
			push_error(String(result.get("message", "Boot failed.")))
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
	registry.register_engine("siglus", func() -> UrgalEngine: return UrgalSiglusEngine.new())


func boot_game_dir(game_dir: String) -> Dictionary:
	var det: Dictionary = registry.detect_game(game_dir)
	if not bool(det.get("matched", false)):
		return _boot_failure(det, ERR_FILE_UNRECOGNIZED, "No matching engine found.")

	var eid: String = String(det["engine_id"])
	var patch_engine_id: String = _resolve_patch_engine_id(eid, det)
	var patch_plan: Dictionary = resolve_game_patches(game_dir, patch_engine_id, String(det["game_id"]))
	if not bool(patch_plan.get("ok", false)):
		var patch_err: String = String(patch_plan.get("error", "Patch resolution failed."))
		return _boot_failure(det, ERR_INVALID_DATA, "Patch resolution failed for %s: %s" % [eid, patch_err])
	var resolved_patches: Array[UrgalPatchManifest] = _extract_manifest_list(patch_plan)

	if eid == "kogado_hy":
		return _boot_hy(game_dir, det, resolved_patches)
	if eid == "entis_gls" and not resolved_patches.is_empty():
		# The hosted AdvPlayer currently opens its own VFS; mounting the
		# launcher's VFS after boot never affected its resources.
		return _boot_failure(det, ERR_UNAVAILABLE, "Patches are not yet connected to the Entis player")

	var eng: UrgalEngine = registry.create_engine(eid)
	if eng == null:
		return _boot_failure(det, ERR_CANT_CREATE, "Could not create engine %s." % eid)

	var next_vfs: UrgalVFS = UrgalVFS.new()
	var next_saves: UrgalSaveSandbox = UrgalSaveSandbox.new()
	var save_id := String(det["game_id"])
	if eid == "siglus":
		# Detection currently identifies a family, not a unique game. Do not let
		# two unrelated roots share one game's writable save sandbox.
		var root_id := ProjectSettings.globalize_path(game_dir).simplify_path().rstrip("/")
		save_id += "_" + root_id.sha256_text().left(20)
	next_saves.configure(save_id)
	eng.bind_core(next_vfs, UrgalSampleAudioClock.new(), compositor, UrgalInputBus.new(), next_saves)
	if eng is UrgalSiglusEngine:
		(eng as UrgalSiglusEngine).resolved_launch_patches = resolved_patches
	var err: Error = eng.boot(game_dir)

	var player: Control = null
	if err == OK and eng.has_method("attach_player"):
		err = eng.call("attach_player", self)
		if err == OK:
			player = eng.call("get_player") as Control
			if player == null:
				err = ERR_CANT_CREATE
	if err != OK:
		var detail := String(eng.get_runtime_status().get("last_error", ""))
		eng.shutdown()
		return _boot_failure(det, err, "Could not start %s: %s" % [eid, detail if not detail.is_empty() else error_string(err)])
	return _activate(eng, player, det, resolved_patches)


func _boot_hy(
	game_dir: String,
	det: Dictionary,
	resolved_patches: Array[UrgalPatchManifest] = []
) -> Dictionary:
	# Detection alone does not mean an arbitrary HyPack title is playable.
	if String(det["game_id"]) != "symphonic_rain":
		return _boot_failure(det, ERR_UNAVAILABLE, "No player for this HyPack profile.")
	# Do not boot a second registry instance. The shared scene owns its engine,
	# signals, renderers and Godot input. Its embedded _ready does not auto-boot.
	var player := HY_SCENE.instantiate() as KogadoHyMainPlayer
	player.hosted_by_launcher = true
	add_child(player)
	player.saves.configure(String(det["game_id"]), hy_save_root)
	var err := player.boot_game(game_dir, resolved_patches)

	# Keep keyboard-only desktop titles usable. A touch-first host cannot
	# commit a grant for a title with no reachable, painted Start button.
	if err == OK and not player.is_title_boot_ready(mobile != null):
		err = ERR_FILE_CORRUPT
	if err != OK:
		var message := player.engine.patch_boot_error
		player.engine.shutdown()
		player.free()
		return _boot_failure(det, err, message if not message.is_empty() else "Could not load the Hy title or entry script.")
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
	return _activate(player.engine, player, det, resolved_patches)


func _hy_exit(player_id: int) -> void:
	if active_player != null and active_player.get_instance_id() == player_id:
		stop_game()


func _boot_failure(det: Dictionary, err: Error, message: String) -> Dictionary:
	if active_engine == null and status_label != null:
		status_label.text = message
	return {"ok": false, "error": err, "detection": det, "message": message}


func _activate(
	eng: UrgalEngine,
	player: Control,
	det: Dictionary,
	resolved_patches: Array[UrgalPatchManifest] = []
) -> Dictionary:
	# Only replace a running session after its successor has actually booted.
	stop_game()
	active_engine = eng
	active_player = player
	active_patches = resolved_patches.duplicate()
	vfs = eng.vfs
	input_bus = eng.input_bus
	audio_clock = eng.audio_clock
	save_sandbox = eng.save_sandbox
	if has_node("VBox"):
		$VBox.visible = player == null
	if compositor != null:
		compositor.visible = player == null
	var status: Dictionary = eng.get_runtime_status()
	var phase := "Starting" if player != null else "Detected"
	if player is KogadoHyMainPlayer or bool(status.get("running", false)):
		phase = "Running"
	var status_text: String = "%s [%s] %s" % [phase, String(det["engine_id"]), String(det["title"])]
	if status_label != null:
		status_label.text = status_text
	print("[Urgal] ", status_text)
	return {
		"ok": true,
		"engine_id": det["engine_id"],
		"detection": det,
		"status": status,
		"patch_count": active_patches.size(),
	}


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
	active_patches.clear()
	vfs.clear()
	audio_clock.stop()
	if mobile != null:
		mobile.returned()
	else:
		if has_node("VBox"):
			$VBox.show()
		if compositor != null:
			compositor.show()
	if status_label != null:
		status_label.text = "Urgal Multi-Engine Runtime Ready"


func _process(delta: float) -> void:
	# Hy's node drives its VM/Musicu; its engine.tick only drives the shared
	# sample clock. Do not manually call the node's _process a second time.
	if active_engine is UrgalSiglusEngine:
		var siglus := active_engine as UrgalSiglusEngine
		siglus.tick(delta)
		if siglus.last_step_flags < 0:
			var problem := siglus.last_error
			stop_game()
			if status_label != null:
				status_label.text = problem
		elif (siglus.last_step_flags & UrgalSiglusEngine.QUIT_REQUESTED) != 0:
			stop_game()
		return
	if active_player != null and not active_player is KogadoHyMainPlayer:
		return
	if active_engine != null and active_engine.is_booted:
		active_engine.tick(delta)


func _unhandled_input(event: InputEvent) -> void:
	if active_engine is UrgalSiglusEngine:
		if (active_engine as UrgalSiglusEngine).forward_viewport_input(event):
			get_viewport().set_input_as_handled()
		return
	if active_player != null:
		return
	if active_engine != null and active_engine.is_booted:
		var ev: Dictionary = input_bus.dispatch_event(event)
		if String(ev["type"]) != "none":
			active_engine.handle_input(ev)


static func resolve_game_patches(game_dir: String, engine_id: String, game_id: String = "") -> Dictionary:
	var manifest_paths: PackedStringArray = _discover_patches_dir_manifests(game_dir)
	if manifest_paths.is_empty():
		return {"ok": true, "error": "", "ordered": []}

	var manifests: Array = []
	for mp: String in manifest_paths:
		var load_res: Dictionary = UrgalPatchManifest.load_from_file(mp)
		if not bool(load_res.get("ok", false)):
			return {
				"ok": false,
				"error": "Failed to load %s: %s" % [mp, String(load_res.get("error", "invalid manifest"))],
				"ordered": [],
			}
		var manifest: UrgalPatchManifest = load_res["manifest"]
		manifests.append(manifest)

	var resolved: Dictionary = UrgalPatchManifest.resolve_for_game(manifests, engine_id, game_id, game_dir)
	if not bool(resolved.get("ok", false)):
		var errs: Array = resolved.get("errors", [])
		var err_parts: PackedStringArray = PackedStringArray()
		for item: Variant in errs:
			err_parts.append(str(item))
		return {
			"ok": false,
			"error": "; ".join(err_parts),
			"ordered": [],
		}

	return {
		"ok": true,
		"error": "",
		"ordered": resolved.get("ordered", []),
	}


static func apply_resolved_patches(
	target_vfs: UrgalVFS,
	resolved_manifests: Array[UrgalPatchManifest],
	engine_id: String
) -> Dictionary:
	if target_vfs == null:
		return {"ok": false, "error": "UrgalVFS is null", "applied": 0}
	var total_applied: int = 0
	for manifest: UrgalPatchManifest in resolved_manifests:
		var apply_res: Dictionary = manifest.apply_to_vfs(target_vfs, engine_id)
		if not bool(apply_res.get("ok", false)):
			return {
				"ok": false,
				"error": String(apply_res.get("error", "Failed to apply patch")),
				"applied": total_applied,
			}
		total_applied += int(apply_res.get("applied", 0))
	return {"ok": true, "error": "", "applied": total_applied}


static func _discover_patches_dir_manifests(game_dir: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if game_dir.is_empty() or UrgalResourcePath.is_saf(game_dir):
		return out
	var root_dir: String = game_dir.rstrip("/")
	var root_manifest: String = root_dir.path_join("urgal_patch.toml")
	if FileAccess.file_exists(root_manifest):
		out.append(root_manifest)
	for sub: String in ["patches", "patch"]:
		var patches_dir: String = root_dir.path_join(sub)
		var da: DirAccess = DirAccess.open(patches_dir)
		if da == null:
			continue
		da.list_dir_begin()
		while true:
			var entry: String = da.get_next()
			if entry.is_empty():
				break
			if entry == "." or entry == "..":
				continue
			var full: String = patches_dir.path_join(entry)
			if da.current_is_dir():
				var nested: String = full.path_join("urgal_patch.toml")
				if FileAccess.file_exists(nested):
					out.append(nested)
			elif entry.to_lower().ends_with(".toml"):
				out.append(full)
		da.list_dir_end()
	out.sort()
	return out


static func _resolve_patch_engine_id(eid: String, det: Dictionary) -> String:
	if eid == "siglus":
		var details_var: Variant = det.get("details", {})
		if details_var is Dictionary:
			var details: Dictionary = details_var
			var fam: String = String(details.get("family", "")).strip_edges().to_lower()
			if not fam.is_empty():
				return fam
	return eid


static func _extract_manifest_list(patch_plan: Dictionary) -> Array[UrgalPatchManifest]:
	var out: Array[UrgalPatchManifest] = []
	var ordered_var: Variant = patch_plan.get("ordered", [])
	if ordered_var is Array:
		var ordered_arr: Array = ordered_var
		for item: Variant in ordered_arr:
			if item is UrgalPatchManifest:
				out.append(item)
	return out


static func _parse_cli_game_dir() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--game-dir="):
			return arg.substr("--game-dir=".length())
	return ""
