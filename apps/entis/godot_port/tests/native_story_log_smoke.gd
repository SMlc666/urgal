extends SceneTree

const VM = preload("res://scripts/csx_vm.gd")
const Host = preload("res://scripts/csx_host.gd")
const TestSupport = preload("res://tests/test_support.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var game := TestSupport.resolve_game_dir(args)
	if game.is_empty():
		push_error("FAIL pass the real game directory")
		quit(1)
		return
	var filename := "novel.log"
	var script := game.path_join("system/yosuga.csx")
	var before := FileAccess.get_sha256(script)
	var host := Host.new(game)
	host.save_dir = TestSupport.new_save_dir("native_story_log")
	var vm := VM.new(host)
	var loaded := vm.load_csx(script)
	var first := vm.call_function_sync("OutputLogText", [filename, "alpha\r\n"], 20000)
	var second := vm.call_function_sync("OutputLogText", [filename, "βeta\r\n"], 20000)
	var result := FileAccess.get_file_as_string(host.get_save_path(filename))
	var rejected := vm.call_function_sync("OutputLogText", ["../escape.log", "refuse"], 20000)
	var good: bool = loaded.get("ok", false) and first.get("ok", false) and second.get("ok", false) and rejected.get("ok", false) and rejected.get("result") == 1 and not FileAccess.file_exists(host.get_save_path("escape.log")) and result == "alpha\r\nβeta\r\n" and FileAccess.get_sha256(script) == before
	vm.shutdown_runtime()
	host.shutdown_runtime()
	TestSupport.remove_test_saves(host.save_dir)
	if not good:
		printerr("FAIL original CSX OutputLogText append: first=%s second=%s size=%d" % [first.get("error", str(first.get("result", "?"))), second.get("error", str(second.get("result", "?"))), result.length()])
		quit(1)
		return
	print("PASS Original CSX OutputLogText writes and appends, with isolated save and unchanged input")
	quit(0)
