class_name UrgalLauncher
extends Control

## Engine-agnostic presentation and ownership. The application scene supplies
## the adapter registry; candidates boot before the active session is retired.

var registry: UrgalEngineRegistry = UrgalEngineRegistry.new()
var vfs: UrgalVFS = UrgalVFS.new()
var audio_clock: UrgalSampleAudioClock = UrgalSampleAudioClock.new()
var input_bus: UrgalInputBus = UrgalInputBus.new()
var save_sandbox: UrgalSaveSandbox = UrgalSaveSandbox.new()
const PostFilterHost := preload("res://addons/urgal_core/render/filters/post_filter_host.gd")
const PostFilterChain := preload("res://addons/urgal_core/render/filters/post_filter_chain.gd")
const DesktopMode := preload("res://addons/urgal_core/platform/desktop_window_mode.gd")
var _desktop_mode := DesktopMode.new()

var compositor: UrgalLayerCompositor = null
var post_filter_host: PostFilterHost = null
var active_engine: UrgalEngine = null
var active_player: Control = null
var active_patches: Array[UrgalPatchManifest] = []
var _folder_dialog: FileDialog
var mobile: Control
var save_root := "user://urgal_launcher_saves"

@onready var status_label: Label = get_node_or_null("VBox/StatusLabel")


func _ready() -> void:
	compositor = UrgalLayerCompositor.new()
	compositor.name = "LayerCompositor"
	add_child(compositor)

	post_filter_host = PostFilterHost.new()
	post_filter_host.name = "PostFilterHost"
	add_child(post_filter_host)

	_register_engines()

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
	mobile.library.registry = registry
	mobile.library.grants = grants if grants != null else _create_folder_grants()
	if read_root.is_valid():
		mobile.library.read_root = read_root
	add_child(mobile)


func _create_folder_grants() -> UrgalAndroidTreeGrant:
	return UrgalAndroidTreeGrant.new()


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


func _register_engines() -> void:
	pass # Composition root supplies concrete adapters.


func boot_game_dir(game_dir: String, source_identity := "", patch_options: Dictionary = {}, filter_chain: Array = [], filter_bounds := Rect2()) -> Dictionary:
	var det := registry.detect_game(game_dir)
	if not bool(det.get("matched", false)):
		return _boot_failure(det, ERR_FILE_UNRECOGNIZED, "No matching engine found.")
	var eid := String(det["engine_id"])
	var eng := registry.create_engine(eid)
	if eng == null:
		return _boot_failure(det, ERR_CANT_CREATE, "Could not create engine %s." % eid)
	var canonical_root := eng.installation_root(game_dir)
	var title_id := String(det["game_id"])
	var patch_plan := UrgalPatchCatalog.resolve(canonical_root, eng.patch_target_id(det), title_id, patch_options)
	if not bool(patch_plan.get("ok", false)):
		return _boot_failure(det, ERR_INVALID_DATA, "Patch resolution failed for %s: %s" % [eid, patch_plan["error"]])
	var patches := _extract_manifest_list(patch_plan)
	var next_saves := UrgalSaveSandbox.new()
	var identity := source_identity if not source_identity.is_empty() else canonical_root
	var err := next_saves.configure_installation(eid, title_id, identity, save_root)
	if err != OK:
		return _boot_failure(det, err, "Unable to open the installation save directory: %s" % error_string(err))
	eng.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), compositor, UrgalInputBus.new(), next_saves)
	var initial_bounds := filter_bounds if filter_bounds.size.x > 0.0 and filter_bounds.size.y > 0.0 else Rect2(Vector2.ZERO, size if size.x > 0.0 and size.y > 0.0 else Vector2(1280, 720))
	var mount_parent: Control = self
	var staging_host: PostFilterHost = null
	if post_filter_host != null and PostFilterChain.has_enabled_nodes(filter_chain):
		staging_host = PostFilterHost.new()
		staging_host.name = "PostFilterHostStaging"
		add_child(staging_host)
		mount_parent = staging_host.prepare_mount_parent(filter_chain, initial_bounds, self)
		if staging_host.is_bypassed():
			staging_host.detach()
			staging_host.queue_free()
			staging_host = null
	err = eng.start_hosted(canonical_root, mount_parent, det, patches, mobile != null)
	if err == OK:
		err = eng.take_over_from(active_engine)
	if err != OK:
		var detail := eng.host_boot_error()
		eng.shutdown()
		if staging_host != null:
			staging_host.detach()
			staging_host.queue_free()
		return _boot_failure(det, err, "Could not start %s: %s" % [eid, detail if not detail.is_empty() else error_string(err)])
	eng.close_requested.connect(_close_session.bind(eng.get_instance_id()), CONNECT_DEFERRED)
	var res := _activate(eng, eng.get_player(), det, patches)
	if staging_host != null:
		var old_host := post_filter_host
		post_filter_host = staging_host
		post_filter_host.name = "PostFilterHost"
		if old_host != null and is_instance_valid(old_host):
			old_host.detach()
			old_host.queue_free()
		post_filter_host.activate_mounted(eng, eng.get_player(), initial_bounds)
	return res


func _close_session(engine_id: int) -> void:
	if active_engine != null and active_engine.get_instance_id() == engine_id:
		if mobile != null and mobile.has_method("should_close_session") and not bool(mobile.call("should_close_session", active_engine)):
			return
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
	eng.desktop_fullscreen_requested.connect(_select_desktop_mode.bind(eng.get_instance_id()), CONNECT_DEFERRED)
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
	if bool(status.get("running", false)):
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


func _select_desktop_mode(fullscreen: bool, engine_id: int) -> void:
	if mobile != null or active_engine == null or active_engine.get_instance_id() != engine_id \
			or not is_instance_valid(active_player) or active_player.get_viewport() != get_viewport():
		return
	_desktop_mode.select(DesktopMode.x11_root(self), fullscreen)


func _exit_tree() -> void:
	_desktop_mode.restore()


func stop_game() -> void:
	if active_engine == null:
		return
	var ending := active_engine
	active_engine = null
	active_player = null
	active_patches.clear()
	_desktop_mode.restore()
	ending.shutdown()
	detach_post_filters()
	if ending.vfs != null:
		ending.vfs.clear()
	if ending.audio_clock != null:
		ending.audio_clock.stop()
	if active_engine != null:
		return # Never reset a replacement activated during old tree cleanup.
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
	if active_engine == null:
		return
	var step := active_engine.host_tick(delta)
	var problem := String(step.get("error", ""))
	if not problem.is_empty():
		stop_game()
		if mobile != null:
			mobile.library._error(problem)
		elif status_label != null:
			status_label.text = problem
	elif bool(step.get("quit", false)):
		stop_game()


func get_post_filter_status() -> Dictionary:
	if post_filter_host == null:
		return {"has_active_filters": false, "bypassed": true, "skipped_nodes": [], "active_nodes": PackedStringArray(), "pass_count": 0}
	return post_filter_host.get_status()


func layout_post_filters(bounds: Rect2) -> void:
	if active_engine == null:
		return
	if post_filter_host != null and not post_filter_host.is_bypassed():
		post_filter_host.layout_bounds(bounds)
	else:
		active_engine.layout_mobile_player(bounds)


func detach_post_filters() -> void:
	if post_filter_host != null:
		post_filter_host.detach()


func _unhandled_input(event: InputEvent) -> void:
	if active_engine == null:
		return
	var forwarded := post_filter_host.transform_host_input(event) if post_filter_host != null else event
	if active_engine.host_input(forwarded):
		get_viewport().set_input_as_handled()


static func resolve_game_patches(game_dir: String, engine_id: String, game_id: String = "") -> Dictionary:
	return UrgalPatchCatalog.resolve(game_dir, engine_id, game_id)


static func apply_resolved_patches(target_vfs: UrgalVFS, manifests: Array[UrgalPatchManifest], engine_id: String) -> Dictionary:
	return UrgalPatchCatalog.apply(target_vfs, manifests, engine_id)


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
