class_name UrgalLauncher
extends Control

## Engine-agnostic presentation and ownership. The application scene supplies
## the adapter registry; candidates boot before the active session is retired.

const PostFilterHost := preload("res://addons/urgal_core/render/filters/post_filter_host.gd")
const PostFilterChain := preload("res://addons/urgal_core/render/filters/post_filter_chain.gd")
const HostInteractionModal := preload("res://addons/urgal_core/engine/host_interaction_modal.gd")
const DesktopMode := preload("res://addons/urgal_core/platform/desktop_window_mode.gd")

# One owner from staging to retirement. Cleanup can synchronously launch
# another game, so it must not look up a filter or services on the launcher.
class HostedSession:
	var engine: UrgalEngine
	var compositor: UrgalLayerCompositor
	var filters: UrgalPostFilterHost
	var patches: Array[UrgalPatchManifest] = []
	var interaction: Control

	func retire_interaction() -> void:
		var old := interaction
		interaction = null
		UrgalEngine.retire_hosted_player(old)

	func retire() -> void:
		retire_interaction()
		engine.shutdown()
		if filters != null:
			filters.detach()
			filters.queue_free()
		if engine.vfs != null:
			engine.vfs.clear()
		if engine.audio_clock != null:
			engine.audio_clock.stop()
		# Retire this exact session's compatibility drawing service, never
		# the launcher's current service after a synchronous shutdown callback.
		var ending_compositor := compositor
		compositor = null
		if engine.compositor == ending_compositor:
			engine.compositor = null
		if is_instance_valid(ending_compositor):
			ending_compositor.hide()
			ending_compositor.process_mode = Node.PROCESS_MODE_DISABLED
			ending_compositor.queue_free()
			if ending_compositor.get_parent() != null:
				ending_compositor.get_parent().remove_child(ending_compositor)


var registry := UrgalEngineRegistry.new()
var _idle_compositor: UrgalLayerCompositor
var compositor: UrgalLayerCompositor:
	get: return _session.compositor if _session != null else _idle_compositor
var _desktop_mode := DesktopMode.new()
var _session: HostedSession
var _starting := false
var active_engine: UrgalEngine:
	get: return _session.engine if _session != null else null
var active_player: Control:
	get: return active_engine.get_player() if active_engine != null else null
var vfs: UrgalVFS:
	get: return active_engine.vfs if active_engine != null else null
var audio_clock: UrgalSampleAudioClock:
	get: return active_engine.audio_clock if active_engine != null else null
var input_bus: UrgalInputBus:
	get: return active_engine.input_bus if active_engine != null else null
var save_sandbox: UrgalSaveSandbox:
	get: return active_engine.save_sandbox if active_engine != null else null
var post_filter_host: PostFilterHost:
	get: return _session.filters if _session != null else null
var active_patches: Array[UrgalPatchManifest]:
	get:
		if _session != null:
			return _session.patches
		return []
var _folder_dialog: FileDialog
var mobile: Control
var save_root := "user://urgal_launcher_saves"

@onready var status_label: Label = get_node_or_null("VBox/StatusLabel")


func _ready() -> void:
	if not is_instance_valid(_idle_compositor):
		_idle_compositor = UrgalLayerCompositor.new()
		_idle_compositor.name = "IdleLayerCompositor"
		add_child(_idle_compositor)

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
	_idle_compositor.hide()
	mobile = preload("res://core/launcher/mobile/session.gd").new()
	var tree_grants: Variant = grants if grants != null else _create_folder_grants()
	mobile.library.configure_host(registry, tree_grants, save_root, read_root)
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
	if _starting:
		return {"ok": false, "error": ERR_BUSY, "detection": {}, "message": "Another launch is already in progress."}
	_starting = true
	var result := _start_candidate(game_dir, source_identity, patch_options, filter_chain, filter_bounds)
	_starting = false
	return result


func _start_candidate(game_dir: String, source_identity: String, patch_options: Dictionary,
		filter_chain: Array, filter_bounds: Rect2) -> Dictionary:
	var installation := registry.locate_installation(game_dir)
	var det := installation.detection
	if not bool(det.get("matched", false)):
		return _boot_failure(det, ERR_FILE_UNRECOGNIZED, "No matching engine found.")
	var eid := String(det["engine_id"])
	var eng := installation.engine
	if eng == null:
		return _boot_failure(det, ERR_CANT_CREATE, "Could not create engine %s." % eid)
	var canonical_root := installation.root
	var title_id := String(det["game_id"])
	var patch_plan := UrgalPatchCatalog.resolve(canonical_root, installation.patch_target, title_id, patch_options)
	if not bool(patch_plan.get("ok", false)):
		return _boot_failure(det, ERR_INVALID_DATA, "Patch resolution failed for %s: %s" % [eid, patch_plan["error"]])
	var candidate := HostedSession.new()
	candidate.engine = eng
	candidate.patches.assign(patch_plan["ordered"])
	eng.native_base_exclusions = patch_plan.get("native_base_exclusions", PackedStringArray())
	var next_saves := UrgalSaveSandbox.new()
	var identity := source_identity if not source_identity.is_empty() else canonical_root
	var err := next_saves.configure_installation(eid, title_id, identity, save_root)
	if err != OK:
		return _boot_failure(det, err, "Unable to open the installation save directory: %s" % error_string(err))
	# Every staged core gets its own hidden service. A later failed boot
	# can neither resize nor publish into the active owner's compositor.
	candidate.compositor = UrgalLayerCompositor.new()
	candidate.compositor.name = "SessionLayerCompositorStaging"
	candidate.compositor.hide()
	add_child(candidate.compositor)
	eng.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), candidate.compositor, UrgalInputBus.new(), next_saves)
	var initial_bounds := filter_bounds if filter_bounds.size.x > 0.0 and filter_bounds.size.y > 0.0 else Rect2(Vector2.ZERO, size if size.x > 0.0 and size.y > 0.0 else Vector2(1280, 720))
	var mount_parent: Control = self
	if PostFilterChain.has_enabled_nodes(filter_chain):
		candidate.filters = PostFilterHost.new()
		candidate.filters.name = "PostFilterHostStaging"
		add_child(candidate.filters)
		mount_parent = candidate.filters.prepare_mount_parent(filter_chain, initial_bounds, self)
		if candidate.filters.is_bypassed():
			candidate.filters.queue_free()
			candidate.filters = null
	err = eng.start_hosted(canonical_root, mount_parent, det, candidate.patches, mobile != null)
	if err == OK:
		err = eng.take_over_from(active_engine)
	if err != OK:
		var detail := eng.host_boot_error()
		candidate.retire()
		return _boot_failure(det, err, "Could not start %s: %s" % [eid, detail if not detail.is_empty() else error_string(err)])
	return _activate(candidate, det, initial_bounds)


func _close_session(engine_id: int) -> void:
	if active_engine != null and active_engine.get_instance_id() == engine_id:
		if mobile != null and mobile.has_method("should_close_session") and not bool(mobile.call("should_close_session", active_engine)):
			return
		stop_game()


func _boot_failure(det: Dictionary, err: Error, message: String) -> Dictionary:
	if active_engine == null and status_label != null:
		status_label.text = message
	return {"ok": false, "error": err, "detection": det, "message": message}


func _activate(candidate: HostedSession, det: Dictionary, bounds: Rect2) -> Dictionary:
	# Only replace a running session after its successor has actually booted.
	stop_game()
	_session = candidate
	var eng := candidate.engine
	var player := eng.get_player()
	eng.close_requested.connect(_close_session.bind(eng.get_instance_id()), CONNECT_DEFERRED)
	eng.desktop_fullscreen_requested.connect(_select_desktop_mode.bind(eng.get_instance_id()), CONNECT_DEFERRED)
	if candidate.filters != null:
		candidate.filters.name = "PostFilterHost"
		candidate.filters.activate_mounted(eng, player, bounds)
	if has_node("VBox"):
		$VBox.visible = player == null
	if is_instance_valid(_idle_compositor):
		_idle_compositor.hide()
	candidate.compositor.name = "SessionLayerCompositor"
	candidate.compositor.visible = player == null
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
	# The node can be removed without an explicit stop. Its old signals may
	# still fire synchronously, but a departing host cannot accept a new game.
	var was_starting := _starting
	_starting = true
	_retire_session()
	_starting = was_starting


func _retire_session() -> bool:
	var ending := _session
	_session = null
	_desktop_mode.restore()
	if ending == null:
		return false
	ending.retire()
	return true


func stop_game(problem := "") -> void:
	if not _retire_session() or _session != null:
		return # Never reset a replacement activated during old tree cleanup.
	if mobile != null:
		mobile.returned(problem)
	else:
		if has_node("VBox"):
			$VBox.show()
		if is_instance_valid(_idle_compositor):
			_idle_compositor.show()
	if status_label != null:
		status_label.text = "Urgal Multi-Engine Runtime Ready"


func _process(delta: float) -> void:
	if active_engine == null:
		return
	var ticked := _session
	var step := ticked.engine.host_tick(delta)
	if _session != ticked:
		return # A result belongs only to the session that produced it.
	var problem := String(step.get("error", ""))
	if not problem.is_empty():
		stop_game(problem)
		if _session != null:
			return # The old shutdown may itself have started a new game.
		if mobile == null and status_label != null:
			status_label.text = problem
	elif bool(step.get("quit", false)):
		stop_game()
	elif step.get("interaction") is Dictionary:
		_present_host_interaction(ticked,step["interaction"])


func _present_host_interaction(owner: HostedSession, message: Dictionary) -> void:
	if _session != owner or message.is_empty(): return
	if is_instance_valid(owner.interaction) and owner.interaction.request_id == message.get("request_id") and \
			owner.interaction.generation == message.get("generation"):
		# The leased prompt is immutable until a new identity; retain its
		# mounted UI without repeated UTF-8 allocations on every idle tick.
		return
	if not HostInteractionModal.valid_message(message):
		stop_game("Invalid native host message")
		return
	if is_instance_valid(owner.interaction):
		owner.retire_interaction()
	var modal := HostInteractionModal.new()
	owner.interaction = modal
	add_child(modal)
	modal.configure(message)
	modal.answered.connect(_answer_host_interaction.bind(owner,modal))


func _answer_host_interaction(request_id: int, generation: int, action: int, owner: HostedSession, modal: Control) -> void:
	if _session != owner or owner.interaction != modal: return
	var result := owner.engine.host_respond_interaction(request_id,generation,action)
	if _session != owner: return
	if not bool(result.get("ok",false)):
		stop_game(String(result.get("error","Native host message failed")))
		return
	owner.retire_interaction()


func has_host_interaction() -> bool:
	return _session != null and is_instance_valid(_session.interaction)



func get_post_filter_status() -> Dictionary:
	if post_filter_host == null:
		return PostFilterHost.bypassed_status()
	return post_filter_host.get_status()


func layout_post_filters(bounds: Rect2) -> void:
	if active_engine == null:
		return
	if post_filter_host != null and not post_filter_host.is_bypassed():
		post_filter_host.layout_bounds(bounds)
	else:
		active_engine.layout_mobile_player(bounds)


func _unhandled_input(event: InputEvent) -> void:
	if has_host_interaction():
		get_viewport().set_input_as_handled()
		return
	if active_engine == null:
		return
	var forwarded := post_filter_host.transform_host_input(event) if post_filter_host != null else event
	if active_engine.host_input(forwarded):
		get_viewport().set_input_as_handled()


static func _parse_cli_game_dir() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--game-dir="):
			return arg.substr("--game-dir=".length())
	return ""
