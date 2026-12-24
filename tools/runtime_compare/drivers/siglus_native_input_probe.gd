extends SceneTree

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3 or args[0] != "--generated-siglus-observation" \
			or not args[1].begins_with("--game-dir=") or (args.size() == 3 and args[2] != "--old-core"):
		quit(2)
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.set_process(false)
	var engine := launcher.active_engine as UrgalSiglusEngine
	if engine == null:
		quit(2)
		return
	await process_frame
	var retirement := RETIREMENT.new()
	var playback_bound := retirement.watch(engine._audio_player)
	var core := engine.core_host
	var no_boot_receipt: bool = core.call("observe_input_json") == ""
	launcher._process(0.016)
	var text: String = core.call("observe_input_json")
	var ok := no_boot_receipt
	if args.size() == 3:
		ok = ok and text.is_empty()
	else:
		var first: Variant = JSON.parse_string(text)
		ok = ok and first is Dictionary and first.get("frame") == 1 and first.get("offers") == 3
		var enter := InputEventKey.new()
		enter.keycode = KEY_ENTER
		enter.pressed = true
		ok = ok and engine.host_input(enter) and core.call("observe_input_json") == ""
		launcher._process(0.016)
		var held: Variant = JSON.parse_string(core.call("observe_input_json"))
		ok = ok and held is Dictionary and held.get("consumed") == 0
		enter.pressed = false
		ok = ok and engine.host_input(enter)
		launcher._process(0.016)
		var after: Variant = JSON.parse_string(core.call("observe_input_json"))
		ok = ok and after is Dictionary and after.get("frame") == 3 and after.get("offers") == 2 				and after.get("consumed") == 1 and after.get("consumed_wait_sequence") == first.get("wait_sequence")
	launcher.stop_game()
	ok = ok and playback_bound and await retirement.wait_for_all(self)
	if ok:
		print("SIGLUS_INPUT_OBSERVATION=GODOT_PORT_BRIDGE_PASS")
	quit(0 if ok else 2)
