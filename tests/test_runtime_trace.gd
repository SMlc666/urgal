extends SceneTree

## Exercise the common wire through both actual hosted game paths with
## generated packs/CSX. This is not an original-game parity test.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const HY := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const CSX := preload("res://tests/test_entis_hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const TREE := "0123456789abcdef0123456789abcdef01234567"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


static func _function(name: String, body: PackedByteArray) -> PackedByteArray:
	return PackedByteArray([4]) + CSX._name(name) + CSX._u32(0) + body + PackedByteArray([9, 0])


static func _call(name: String, argc: int = 0) -> PackedByteArray:
	return PackedByteArray([8, 5]) + CSX._u32(argc) + CSX._name(name)


static func _write_entis(directory: String) -> void:
	DirAccess.make_dir_recursive_absolute(directory.path_join("system"))
	var functions := CSX._u32(0) + CSX._u32(0) + CSX._u32(3)
	var code := PackedByteArray()
	for entry in [
		["main", _call("Title")],
		["Title", _call("GetCommand")],
		["GetCommand", PackedByteArray([2, 0, 4]) + CSX._u32(60000) + _call("Sleep", 1)],
	]:
		functions.append_array(CSX._u32(code.size()) + CSX._name(entry[0]))
		code.append_array(_function(entry[0], entry[1]))
	var body := CSX._section("image", code) + CSX._section("function", functions)
	var header := "456e7469731a0000".hex_decode() + CSX._u32(0xffffffff) + CSX._u32(0)
	header.append_array("Cotopha Image file".to_ascii_buffer())
	header.resize(56)
	var file := FileAccess.open(directory.path_join("system/yosuga.csx"), FileAccess.WRITE)
	file.store_buffer(header + CSX._u32(body.size()) + CSX._u32(0) + body)


static func _rows(directory: String) -> Array:
	var result := []
	var bytes := FileAccess.get_file_as_string(directory.path_join(UrgalRuntimeTrace.BASENAME))
	for line in bytes.split("\n", false):
		result.append(JSON.parse_string(line))
	return result


static func _header(adapter: String) -> Dictionary:
	return {"schema": 1.0, "adapter": adapter, "fingerprint": TREE, "status": "ready"}


func _trace_at(dir: String, build: String = TREE) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	OS.set_environment(UrgalRuntimeTrace.DIRECTORY_ENV, dir)
	OS.set_environment(UrgalRuntimeTrace.BUILD_ENV, build)


# Synthetic candidate frames test the real hosted projection hook's filter.
# They do not prove that an original or port accepted a New Game input.
func _probe_new_game_hook(player: Variant, trace_dir: String) -> void:
	for step in [[0x2525F, "00_Z000"], [0x251EB, "00_Z005"], [0x251EB, "00_Z000"], [0x251EB, "00_Z000"]]:
		var frame := VM.StackFrame.new("ScenarioLoop", int(step[0]))
		frame.add_local("func", step[1])
		player.vm.call_stack.push_back(frame)
		player._publish_runtime_canvas()
		player.vm.call_stack.pop_back()
		if step[0] != 0x251EB or step[1] != "00_Z000":
			_check(_rows(trace_dir).size() == 2, "Wrong caller or scene must not emit new-game checkpoint")
	var rows := _rows(trace_dir)
	if rows.size() != 3:
		_check(false, "Emit only one new-game route checkpoint")
	elif rows[2].get("event") != "scene.entered" or int(rows[2].get("t_us", -1)) <= 0 \
			or rows[2].get("fields") != {"scene": "00_Z000"}:
		_check(false, "Wrong new-game checkpoint shape")


func _run() -> void:
	_check(UrgalRuntimeTrace._is_local_trace_path("C:/isolated/trace", true)
		and not UrgalRuntimeTrace._is_local_trace_path("C:/isolated/trace", false)
		and UrgalRuntimeTrace._is_local_trace_path("/tmp/isolated/trace", false),
		"Only the host's local absolute paths can receive trace data")
	for invalid in ["res://trace", "user://trace", "//server/share", "C:relative", "/tmp/../trace"]:
		_check(not UrgalRuntimeTrace._is_local_trace_path(invalid, true),
			"Trace path must be local and normalized")
	var state := DirAccess.create_temp("urgal-runtime-trace")
	if state == null:
		quit(1)
		return
	var location := state.get_current_dir()
	var hy := location.path_join("sr")
	var entis := location.path_join("entis")
	HY._make_fixture(hy)
	_write_entis(entis)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.hy_save_root = location.path_join("saves")
	root.add_child(host)

	# A build ID without a local output directory never enables telemetry.
	var off := location.path_join("off")
	_trace_at(off)
	OS.unset_environment(UrgalRuntimeTrace.DIRECTORY_ENV)
	_check(host.boot_game_dir(hy).ok, "Opt-out must not affect real Hy boot")
	_check((host.active_player as KogadoHyMainPlayer)._runtime_trace == null, "Trace must be opt-in")
	host.stop_game()
	_check(not FileAccess.file_exists(off.path_join(UrgalRuntimeTrace.BASENAME)), "Opt-out must not create output")

	var hy_trace := location.path_join("hy-trace")
	_trace_at(hy_trace)
	_check(host.boot_game_dir(hy).ok, "Generated Hy packs must achieve the real title")
	var hy_player := host.active_player as KogadoHyMainPlayer
	if hy_player != null:
		hy_player.enter_title()
	host.stop_game()

	for polled in [false, true]:
		var entis_trace := location.path_join("entis-%s" % polled)
		_trace_at(entis_trace)
		var boot := host.boot_game_dir(entis)
		_check(boot.ok, "Generated Entis CSX must start the real hosted scheduler")
		var player: Variant = host.active_player
		if player != null and boot.ok:
			var vm: Variant = player.vm
			var window: Variant = vm.create_object("Window")
			vm.data_vars.resize(5)
			vm.data_vars[4] = {"name": "window", "value": window}
			if polled:
				var command: Variant = vm.create_object("Command")
				_check(vm._dispatch_window_method(window, "GetCommand", [command, 0]) == 0,
					"Generated HostWindow must poll its real command queue")
			_check(_rows(entis_trace) == [_header("entis_port_v1")], "Initial app/boot is not an authored title")
			for _frame in range(3):
				await process_frame
			_check(player._native_stack_contains("Title") and player._native_stack_contains("GetCommand"),
				"Generated CSX must actually execute Title → GetCommand")
			if polled:
				_probe_new_game_hook(player, entis_trace)
		host.stop_game()
		var expected := [_header("entis_port_v1")]
		if polled:
			expected.append({"event": "scene.ready", "t_us": 0.0, "fields": {"scene": "title"}})
		expected.append({"end": true})
		var rows := _rows(entis_trace)
		if polled and rows.size() == 4:
			rows.remove_at(2) # Validated separately; clock is live.
		_check(rows == expected, "Wrong Entis trace for command poll=%s: %s" % [polled, _rows(entis_trace)])

	var hy_rows := [_header("hy_port_v1"), {"event": "scene.ready", "t_us": 0.0, "fields": {"scene": "title"}}, {"end": true}]
	_check(_rows(hy_trace) == hy_rows, "Hy must publish one title and one terminal row: %s" % [_rows(hy_trace)])
	_trace_at(hy_trace)
	_check(UrgalRuntimeTrace.begin("hy_port_v1") == null and _rows(hy_trace) == hy_rows,
		"Existing outputs must not be reopened or replaced")
	_trace_at(location.path_join("bad-build"), "bad-build-id")
	_check(UrgalRuntimeTrace.begin("hy_port_v1") == null, "Unregistered build label must not start the writer")

	OS.unset_environment(UrgalRuntimeTrace.DIRECTORY_ENV)
	OS.unset_environment(UrgalRuntimeTrace.BUILD_ENV)
	host.free()
	if failures == 0:
		print("PASS runtime_trace: same JSONL transport through Hy and Entis; fixture assets only")
	quit(1 if failures else 0)
