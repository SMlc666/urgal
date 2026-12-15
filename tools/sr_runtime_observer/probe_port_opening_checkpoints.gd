extends SceneTree

const Isolation = preload("res://tests/kogado_hy/isolated_player.gd")
const Main = preload("res://scenes/main.tscn")
const A01_SCRIPT_CHECKSUM := 0x306b85e3
var failures := 0
var unavailable := false

func _initialize() -> void:
	call_deferred("_run")

func expect(value: bool, label: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL ", label)

func body_count(im: Image) -> int:
	var total := 0
	for y in range(86, 336):
		for x in range(640):
			var c := im.get_pixel(x, y)
			if c.r8 != 0 or c.g8 != 0 or c.b8 != 0:
				total += 1
	return total

func state(p: KogadoHyMainPlayer) -> Dictionary:
	var vm := p.engine.vm
	var stage := p._last_committed_stage_state
	var id := int(stage.get("stage_asset", -1))
	var source_found := false
	if id >= 0:
		for pat in ["EvBG/srbg%03d", "EvBG/srbg%04d", "EvCG/srbg%03d"]:
			if p.vfs.exists(pat % id):
				source_found = true
	var calendar := {}
	if p.app_state == p.AppState.AVG:
		var tree := p.surface_renderer._avg_panels().tree
		for node in ["DateWin", "TimeWin"]:
			if tree.node(node).is_empty():
				continue
			var rect := tree.rect(node)
			var clip := rect.intersection(Rect2i(0, 0, 640, 480))
			calendar[node] = {"visible": tree.visible(node),
				"rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
				"viewport_area": clip.get_area() if clip.has_area() else 0}
	return {"pc": int(vm.pc), "stage_wait": bool(vm.waiting_stage), "rain_requested": vm.rain_audio_id,
		"rain_in_mixer": p.audio_mgr.rain_id, "date": [vm.date_month, vm.date_day],
		"time": [vm.time_hour, vm.time_minute], "script_rain": bool(vm.rain_active),
		"stage_asset": id, "stage_asset_present": source_found,
		"stage_perspective_rain": bool(stage.get("perspective_rain", false)),
		"calendar": calendar, "nonblack_body": body_count(p.framebuffer.surface.image)}

func _run_hz(hz: int, source: String) -> void:
	var p := Main.instantiate() as KogadoHyMainPlayer
	if not Isolation.attach(root, p) or (not p.engine.is_booted and p.boot_game(source) != OK):
		unavailable = true
		p.free()
		return
	p.set_process(false)
	await process_frame
	var bounds := p.framebuffer.get_global_rect()
	var scale := minf(bounds.size.x / 640.0, bounds.size.y / 480.0)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = bounds.get_center() + (Vector2(p.surface_renderer.title_rect("start").get_center()) - Vector2(320, 240)) * scale
		root.push_input(event, true)
	if p.app_state != p.AppState.TITLE_ENTRY:
		expect(false, "viewport press/release did not start")
		p.free()
		return
	var dt := 1.0 / float(hz)
	var page = p._entry._page
	for i in range(300):
		if p._entry._phase != p._entry.Phase.ARRIVING:
			break
		p._process(dt)
	if p.engine.vm == null or p.engine.vm.current_scene_alias != "a01" \
			or p.engine.vm.script_id != 1 or p.engine.vm.script_checksum != A01_SCRIPT_CHECKSUM:
		unavailable = true
		p.free()
		return
	var wait_full := state(p)
	expect(p._entry._phase == p._entry.Phase.PREPARING and wait_full.pc == 22 and not wait_full.stage_wait
		and wait_full.nonblack_body == 0 and wait_full.rain_requested == -1, "arrival presents Wait before any Stage or rain dispatch")
	p._process(dt)
	var dep_origin := state(p)
	var paths := p.engine.profile.resolve_rain_pair(dep_origin.rain_requested)
	var pair_available := paths.size() == 2 and p.vfs.exists(paths[0]) and p.vfs.exists(paths[1])
	var rain := p.audio_mgr.rain_player
	var rain_handle := rain.get_stream_playback() if rain != null and rain.playing else null
	expect(dep_origin.rain_requested == 2 and (not pair_available or rain_handle != null),
		"the approved rain request arrives before the departure begins")
	expect(p._entry._phase == p._entry.Phase.DEPARTING and dep_origin.pc == 56 and dep_origin.stage_wait and p.avg_transition_elapsed == 0.0
		and body_count(page._target) == 0, "prepared stage waits while the departure target remains opaque black")
	for i in range(300):
		if page._step() >= 31 or p.app_state != p.AppState.TITLE_ENTRY:
			break
		p._process(dt)
	var dep_last := state(p)
	expect(page._step() == 31 and dep_last.pc == 56 and dep_last.stage_wait and p.avg_transition_elapsed == 0.0
		and dep_last.nonblack_body == 0, "penultimate still belongs to Wait")
	for i in range(12):
		if p.app_state != p.AppState.TITLE_ENTRY:
			break
		p._process(dt)
	var avg_origin := state(p)
	expect(not pair_available or (rain_handle != null and rain.get_stream_playback() == rain_handle),
		"AVG promotion does not restart the present rain loop")
	expect(p.app_state == p.AppState.AVG and avg_origin.pc == 56 and avg_origin.stage_wait
		and avg_origin.nonblack_body == 0, "activation promotes the prepared first Stage before its first body update")
	var avg_live := avg_origin.duplicate()
	var n := 0
	while n < 8 and avg_live.nonblack_body == 0:
		p._process(dt)
		n += 1
		avg_live = state(p)
	expect(avg_live.pc == 56 and avg_live.stage_wait and avg_live.nonblack_body > 0,
		"first changed body still belongs to first Stage")
	print("PORT_OPENING_CHECKPOINT ", JSON.stringify({"hz": hz, "rain_assets_present": pair_available, "arrival": wait_full,
		"departure_0": dep_origin, "departure_31": dep_last, "avg_0": avg_origin,
		"avg_first_body_host_deliveries": n, "avg_first_body": avg_live}))
	p.free()

func _run() -> void:
	var source := OS.get_environment("URGAL_SR_DIR")
	if source.is_empty() or not DirAccess.dir_exists_absolute(source):
		print("PORT_OPENING_STATUS=NOT_RUN")
		quit(2)
		return
	for speed in [30, 60, 120]:
		await _run_hz(speed, source)
		if unavailable:
			print("PORT_OPENING_STATUS=NOT_RUN")
			quit(2)
			return
	print("PORT_OPENING_STATUS=PASS" if failures == 0 else "PORT_OPENING_STATUS=FAIL")
	quit(0 if failures == 0 else 1)
