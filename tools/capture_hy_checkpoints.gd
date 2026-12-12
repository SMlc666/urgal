extends SceneTree

## Private real-resource smoke test. Use tools/capture_hy_checkpoints.sh.
## This driver records both ports; it does not claim original-game parity.

var out_dir: String
var rows := []
var rgb_rows := []


func _initialize() -> void:
	call_deferred("_run")


func _write(path: String, obj: Variant) -> bool:
	var f := FileAccess.open(out_dir.path_join(path), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(obj, "  "))
	f.flush()
	return f.get_error() == OK


func _checkpoint(p: KogadoHyMainPlayer, id: String) -> bool:
	var image: Image = p.framebuffer.surface.image.duplicate()
	if image.get_size() != Vector2i(640, 480) or image.get_format() != Image.FORMAT_RGBA8:
		return false
	if image.save_png(out_dir.path_join(id + ".rgba.png")) != OK:
		return false
	# The optional RGB export is explicit, only for a fully opaque image.
	if image.detect_alpha() == Image.ALPHA_NONE:
		image.convert(Image.FORMAT_RGB8)
		if image.save_png(out_dir.path_join(id + ".rgb.png")) != OK:
			return false
		rgb_rows.append({"id": id, "pixels": id + ".rgb.png"})
	var vm := p.engine.vm
	var state := {
		"scene": vm.current_scene_alias,
		"script_id": vm.script_id,
		"pc": vm.pc,
		"stack": vm.stack,
		"call_stack": vm.call_stack,
		"wait_ms": vm.wait_timer_ms,
		"waiting_click": vm.waiting_click,
		"waiting_choice": vm.waiting_choice,
		"dialogue_count": vm.dialogue_log.size(),
		"app_state": KogadoHyMainPlayer.AppState.keys()[p.app_state],
	}
	if p.app_state == KogadoHyMainPlayer.AppState.TITLE:
		state["modal"] = p.title_modal
		state["hover"] = p.title_hovered
	if not _write(id + ".json", state):
		return false
	rows.append({"id": id, "pixels": id + ".rgba.png", "state": id + ".json"})
	return true


func _record(p: KogadoHyMainPlayer) -> bool:
	if p.app_state != KogadoHyMainPlayer.AppState.TITLE or not _checkpoint(p, "title-default"):
		return false
	p.handle_logical_move(Vector2i(620, 460))
	if not _checkpoint(p, "title"):
		return false
	p.handle_logical_move(Vector2i(80, 48))
	if p.handle_logical_click(Vector2i(80, 48)) != "open_side" or not _checkpoint(p, "side"):
		return false
	p.handle_logical_move(Vector2i(300, 225))
	if p.handle_logical_click(Vector2i(300, 225)) != "start_dacapo":
		return false
	if p.engine.vm.dialogue_log.size() != 1 or p.engine.vm.message_buffer.is_empty():
		return false
	p.advance_or_confirm()
	if not p.engine.vm.waiting_click or p.engine.vm.dialogue_log.size() != 1 \
			or int(p.avg_visible_chars) != p.engine.vm.message_buffer.length():
		return false
	if not _checkpoint(p, "first-pause"):
		return false
	if rgb_rows.size() == rows.size() and not _write("rgb.json", {"version": 1, "checkpoints": rgb_rows}):
		return false
	return _write("manifest.json", {"version": 1, "checkpoints": rows})


func _run() -> void:
	out_dir = OS.get_environment("HY_CAPTURE_OUT")
	var sr := OS.get_environment("URGAL_SR_DIR")
	var entry := OS.get_environment("HY_CAPTURE_ENTRY")
	if not out_dir.is_absolute_path() or not DirAccess.dir_exists_absolute(out_dir) \
			or out_dir.simplify_path().begins_with(ProjectSettings.globalize_path("res://")) \
			or sr.is_empty() or entry not in ["standalone", "launcher"]:
		push_error("Use the private checkpoint wrapper with a destination outside the checkout")
		quit(2)
		return
	var p: KogadoHyMainPlayer
	var host: UrgalLauncher
	if entry == "standalone":
		p = load("res://scenes/main.tscn").instantiate()
		root.add_child(p)
		if p.boot_game(sr) != OK:
			quit(1)
			return
	else:
		host = load("res://scenes/urgal_main.tscn").instantiate()
		root.add_child(host)
		if not host.boot_game_dir(sr).ok or not host.active_player is KogadoHyMainPlayer:
			quit(1)
			return
		p = host.active_player
	await process_frame
	var ok := _record(p)
	if host != null:
		host.stop_game()
		host.free()
	else:
		p.free()
	if not ok:
		push_error("Could not capture all required Hy checkpoints")
	quit(0 if ok else 1)
