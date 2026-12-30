class_name UrgalEngine
extends RefCounted

signal close_requested
## Only an active application host may honor a user's explicit request.
signal desktop_fullscreen_requested(fullscreen: bool)

var _host_error := ""

var vfs: UrgalVFS = null
var audio_clock: UrgalSampleAudioClock = null
var compositor: UrgalLayerCompositor = null
var input_bus: UrgalInputBus = null
var save_sandbox: UrgalSaveSandbox = null
var game_dir: String = ""
var is_booted: bool = false
var native_base_exclusions := PackedStringArray()

func get_engine_id() -> String:
	return "base"

func get_engine_name() -> String:
	return "Urgal Base Engine"

func get_supported_titles() -> PackedStringArray:
	return PackedStringArray()

func probe_game_dir(_dir_path: String) -> Dictionary:
	return {"matched": false, "confidence": 0.0, "game_id": "", "title": "", "details": {}}

func bind_core(
	p_vfs: UrgalVFS,
	p_clock: UrgalSampleAudioClock,
	p_compositor: UrgalLayerCompositor,
	p_input: UrgalInputBus,
	p_saves: UrgalSaveSandbox
) -> void:
	vfs = p_vfs
	audio_clock = p_clock
	compositor = p_compositor
	input_bus = p_input
	save_sandbox = p_saves

func boot(p_game_dir: String) -> Error:
	game_dir = p_game_dir
	is_booted = true
	return OK

func tick(_delta_sec: float) -> void:
	pass

func handle_input(_event_info: Dictionary) -> void:
	pass

## Hosted adapters own their player and report acceptance explicitly. This
## contract is shared by the desktop launcher and the mobile library.
func installation_root(path: String) -> String:
	return UrgalResourcePath.canonical(path)


func patch_target_id(_detection: Dictionary) -> String:
	return get_engine_id()


func supports_hosted_patches() -> bool:
	return false


func configure_hosted_patches(patches: Array[UrgalPatchManifest]) -> Error:
	if not patches.is_empty():
		_host_error = "This player does not support hosted patches"
		return ERR_UNAVAILABLE
	return OK


## An engine may reject a detected installation before the shared startup
## transaction mounts it. The normal host/ownership checks are not repeated
## in engine-specific launch overrides.
func validate_hosted_installation(_detection: Dictionary) -> Error:
	return OK


## A node can still be inside the SceneTree after queue_free() on its
## mount or any containing host. Do not start a native/core session there.
static func hosted_mount_ready(parent: Control) -> bool:
	if not is_instance_valid(parent) or not parent.is_inside_tree():
		return false
	var node: Node = parent
	while node != null:
		if node.is_queued_for_deletion():
			return false
		node = node.get_parent()
	return true


func start_hosted(path: String, parent: Control, detection: Dictionary,
		patches: Array[UrgalPatchManifest], require_touch: bool) -> Error:
	_host_error = ""
	if is_booted or is_instance_valid(get_player()):
		return ERR_ALREADY_IN_USE
	if not hosted_mount_ready(parent):
		_host_error = "Hosted player requires a live mount parent"
		return ERR_UNCONFIGURED
	var error := validate_hosted_installation(detection)
	if error == OK:
		error = configure_hosted_patches(patches)
	if error == OK:
		error = boot(path)
	if error == OK:
		error = attach_hosted_player(parent, detection, require_touch)
	if error == OK:
		var player := get_player()
		if not is_booted or not hosted_mount_ready(parent) or not hosted_mount_ready(player) or not parent.is_ancestor_of(player):
			_host_error = "Engine did not provide a usable hosted player"
			return ERR_CANT_CREATE
	return error


func attach_hosted_player(_parent: Control, _detection: Dictionary, _require_touch: bool) -> Error:
	return ERR_UNAVAILABLE


func get_player() -> Control:
	return null


func take_over_from(_outgoing: UrgalEngine) -> Error:
	return OK


func host_tick(delta_sec: float) -> Dictionary:
	tick(delta_sec)
	return {}


## A host_tick may expose an exact owned native message in its "interaction"
## field. Only a real launcher user action should respond to that identity.
func host_respond_interaction(_request_id: int, _generation: int, _action: int) -> Dictionary:
	return {"ok":false, "error":"The active engine cannot answer this host message."}


func host_input(_event: InputEvent) -> bool:
	# Node-owned players receive viewport input directly.
	return false


func matches_mobile_directory(_path: String) -> bool:
	return false


func validate_mobile_directory(_path: String) -> Dictionary:
	return {"ok": false, "reason": "This engine cannot open that folder on mobile."}


## Optional runtime admission after worker-side file recognition. Native
## libraries and platform authorities must be checked on the scene thread.
func mobile_runtime_capability() -> Dictionary:
	return {"ok": true}


func install_mobile_library_options(_library: Control) -> void:
	pass


func create_mobile_overlay(_library: Control) -> UrgalMobileOverlay:
	return null


func mobile_back() -> void:
	request_close()


func layout_mobile_player(bounds: Rect2) -> void:
	var player := get_player()
	if player != null:
		player.set_anchors_preset(Control.PRESET_TOP_LEFT)
		player.position = bounds.position
		player.size = bounds.size


func host_boot_error() -> String:
	var explicit_error := String(get_runtime_status().get("last_error", ""))
	return explicit_error if not explicit_error.is_empty() else _host_error


func request_close() -> void:
	close_requested.emit()


static func retire_hosted_player(player: Control) -> void:
	if not is_instance_valid(player):
		return
	player.hide()
	player.process_mode = Node.PROCESS_MODE_DISABLED
	player.set_process_input(false)
	player.set_process_unhandled_input(false)
	player.queue_free()
	if player.get_parent() != null:
		player.get_parent().remove_child(player)


func get_runtime_status() -> Dictionary:
	return {"engine_id": get_engine_id(), "booted": is_booted, "game_dir": game_dir}

func shutdown() -> void:
	is_booted = false
