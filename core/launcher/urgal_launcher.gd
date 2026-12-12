class_name UrgalLauncher
extends Control

## ScummVM-style unified multi-engine launcher for Urgal.
## Registers all engine plugins, auto-detects a game directory, binds Core Layer 0+2
## services, and boots the matched engine.

var registry: UrgalEngineRegistry = UrgalEngineRegistry.new()
var vfs: UrgalVFS = UrgalVFS.new()
var audio_clock: UrgalSampleAudioClock = UrgalSampleAudioClock.new()
var input_bus: UrgalInputBus = UrgalInputBus.new()
var save_sandbox: UrgalSaveSandbox = UrgalSaveSandbox.new()
var compositor: UrgalLayerCompositor = null
var active_engine: UrgalEngine = null

@onready var status_label: Label = $VBox/StatusLabel


func _ready() -> void:
	compositor = UrgalLayerCompositor.new()
	compositor.name = "LayerCompositor"
	add_child(compositor)

	register_builtin_engines()

	var cli_dir := _parse_cli_game_dir()
	if cli_dir != "":
		boot_game_dir(cli_dir)
	elif status_label != null:
		status_label.text = "Urgal Multi-Engine Runtime Ready | Registered Engines: %s\nPass -- --game-dir=/path/to/game to launch." % ", ".join(registry.list_engine_ids())


func register_builtin_engines() -> void:
	registry.register_engine("kogado_hy", func() -> UrgalEngine: return UrgalKogadoHyEngine.new())
	registry.register_engine("entis_gls", func() -> UrgalEngine: return UrgalEntisGlsEngine.new())


func boot_game_dir(game_dir: String) -> Dictionary:
	var det := registry.detect_game(game_dir)
	if not bool(det.get("matched", false)):
		if status_label != null:
			status_label.text = "No matching engine found for: " + game_dir
		return {"ok": false, "detection": det}

	var eid := String(det["engine_id"])
	var eng := registry.create_engine(eid)
	save_sandbox.configure(String(det["game_id"]))
	eng.bind_core(vfs, audio_clock, compositor, input_bus, save_sandbox)
	var err := eng.boot(game_dir)
	if err != OK:
		return {"ok": false, "error": err, "detection": det}

	active_engine = eng
	if status_label != null:
		status_label.text = "Running [%s] %s (%s)" % [eid, String(det["title"]), game_dir]
	return {"ok": true, "engine_id": eid, "detection": det, "status": eng.get_runtime_status()}


func _process(delta: float) -> void:
	if active_engine != null and active_engine.is_booted:
		active_engine.tick(delta)


func _unhandled_input(event: InputEvent) -> void:
	if active_engine != null and active_engine.is_booted:
		var ev := input_bus.dispatch_event(event)
		if ev["type"] != "none":
			active_engine.handle_input(ev)


static func _parse_cli_game_dir() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--game-dir="):
			return arg.substr("--game-dir=".length())
	return ""
