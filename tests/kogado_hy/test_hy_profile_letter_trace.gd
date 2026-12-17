extends SceneTree
## Generated metadata and authored-form stand-ins; never original-game evidence.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const FIXTURE := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const SUBWIN := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
const TREE := "0123456789abcdef0123456789abcdef01234567"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)


func _rows(path: String) -> Array:
	var rows := []
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		rows.append(JSON.parse_string(line))
	return rows


func _run() -> void:
	var tmp := DirAccess.create_temp("urgal-hy-letter")
	if tmp == null:
		quit(1)
		return
	var folder := tmp.get_current_dir()
	var trace := folder.path_join("trace")
	var file := trace.path_join(UrgalRuntimeTrace.BASENAME)
	DirAccess.make_dir_absolute(trace)
	OS.set_environment(UrgalRuntimeTrace.DIRECTORY_ENV, trace)
	OS.set_environment(UrgalRuntimeTrace.BUILD_ENV, TREE)
	OS.set_environment(UrgalRuntimeTrace.EVENTS_ENV, "hy.wait.presented,hy.wait.presented")
	_check(UrgalRuntimeTrace.begin("hy_port_v1") == null and not FileAccess.file_exists(file),
		"invalid event filter must not create a ready trace")
	OS.set_environment(UrgalRuntimeTrace.EVENTS_ENV, "hy.wait.presented")
	var path := folder.path_join("sr")
	FIXTURE._make_fixture(path)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.hy_save_root = folder.path_join("saves")
	root.add_child(host)
	if not host.boot_game_dir(path).ok:
		quit(1)
		return
	var p := host.active_player as KogadoHyMainPlayer
	var vm := p.engine.vm
	var header := {"schema": 1.0, "adapter": "hy_port_v1", "fingerprint": TREE, "status": "ready"}
	_check(_rows(file) == [header], "title event is outside the letter-only profile")
	p.app_state = p.AppState.AVG
	vm.current_scene_alias = "a01"
	vm.script_id = 1
	vm.script_checksum = 0x306B85E3
	vm.pc = 134
	vm.active_bg = 1585
	vm.novel_mode = true
	vm.message_visible = true
	vm.waiting_click = true
	vm.halted = false
	vm.message_buffer = "役"
	p.avg_visible_chars = 1.0
	p._render_current_state()
	_check(_rows(file) == [header], "matching VM offset without authored proof must not qualify")
	vm.authored_image_sha = SrTitleProfile.A01_IMAGE_SHA.hex_decode()
	p._render_current_state()
	_check(_rows(file) == [header], "fallback renderer is not the authored checkpoint")
	var form := SUBWIN._fallback()
	form["class"] = "TSubWinUnit"
	p.surface_renderer.set_subwin_form(form)
	_check(p.surface_renderer._avg_panels().authored, "synthetic form stand-in must bind as authored")
	p.avg_visible_chars = 0.0
	p._render_current_state()
	_check(_rows(file) == [header], "incomplete text is not a letter wait")
	p.avg_visible_chars = 1.0
	vm.waiting_click = false
	p._render_current_state()
	_check(_rows(file) == [header], "painting finished text is not itself a wait")
	vm.waiting_click = true
	p.avg_mes_visible = false
	p._render_current_state()
	_check(_rows(file) == [header], "hidden letter is not a presented wait")
	p.avg_mes_visible = true
	p._render_current_state()
	p._render_current_state()
	vm.pc = 790
	vm.novel_mode = false
	p._render_current_state()
	p._render_current_state()
	host.stop_game()
	var rows := _rows(file)
	_check(rows.size() == 4 and rows.front() == header and rows.back() == {"end": true},
		"two settled waits must be emitted once each")
	if rows.size() == 4:
		var fields := {"alias": "a01", "script": 1.0, "image": SrTitleProfile.A01_IMAGE_SHA,
			"crc": 812352995.0, "pc": 134.0, "presentation": "novel"}
		_check(rows[1] == {"event": "hy.wait.presented", "t_us": 0.0, "fields": fields},
			"the first settled wait is a typed state rather than a route result")
		fields["pc"] = 790.0
		fields["presentation"] = "message"
		_check(rows[2].event == "hy.wait.presented" and rows[2].fields == fields,
			"the second wait uses the same collection site")
	if failures == 0:
		print("PASS hy_profile_letter_trace: generated authored metadata and real renderer")
	quit(1 if failures else 0)
