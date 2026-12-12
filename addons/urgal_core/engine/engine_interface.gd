class_name UrgalEngine
extends RefCounted

var vfs: UrgalVFS = null
var audio_clock: UrgalSampleAudioClock = null
var compositor: UrgalLayerCompositor = null
var input_bus: UrgalInputBus = null
var save_sandbox: UrgalSaveSandbox = null
var game_dir: String = ""
var is_booted: bool = false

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

func get_runtime_status() -> Dictionary:
	return {"engine_id": get_engine_id(), "booted": is_booted, "game_dir": game_dir}

func shutdown() -> void:
	is_booted = false
