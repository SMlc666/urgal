extends SceneTree
## Opt-in port-side regression. Supply URGAL_SR_DIR and URGAL_HY_ROUTE_PLAN
## to a headless, imported project with the native extension. No fixture is
## generated from the run being evaluated. See docs/HY_ROUTE_REPLAY.md.
const State := KogadoHyMainPlayer.AppState


class Driver extends KogadoHyMainPlayer:
	var scenes := 1
	var unknown := false
	var returns := 0
	var lines := 0
	var trace := PackedStringArray()

	func _on_vm_scene(alias: String) -> void:
		unknown = unknown or not engine.vm.unimplemented_opcodes.is_empty()
		scenes += 1
		trace.append("scene:" + alias)
		super(alias)

	func _on_vm_return_title() -> void:
		returns += 1
		super()

	func _on_vm_dialogue(speaker: String, text: String) -> void:
		lines += 1
		super(speaker, text)

	# Route control flow, not visual/audio fidelity. Keep real media and
	# performance handoffs, but avoid presenting every accelerated AVG frame.
	func _on_vm_stage(_cmd: String, _args: Array) -> void:
		pass

	func _on_vm_audio(_cmd: String, _args: Array) -> void:
		pass

	func _render_current_state() -> void:
		if app_state in [State.OPENING, State.ENDING]:
			super()


static func _integer(value: Variant, low: int, high: int) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and value >= low and value <= high and int(value) == value


static func _characters(value: Variant, alphabet: String) -> bool:
	if not value is String:
		return false
	for ch in value:
		if not alphabet.contains(ch):
			return false
	return true


static func _valid(rows: Variant) -> bool:
	if not rows is Array or rows.size() != 9:
		return false
	var seen := {}
	for row in rows:
		if not row is Dictionary or row.size() != 9 or not row.has_all(["side", "decisions", "performances", "media", "ending", "scenes", "lines", "digest", "bank"]):
			return false
		if row.side not in ["dacapo", "alfine"] or not _characters(row.decisions, "0123456789") \
				or not _characters(row.performances, "HM") or not _characters(row.media, "O0123") \
				or not _characters(row.digest, "0123456789abcdef") or row.digest.length() != 64:
			return false
		if not _integer(row.scenes, 1, 200000) or not _integer(row.lines, 1, 200000) \
				or not _integer(row.ending, 52, 60) or not row.bank is Array or seen.has(int(row.ending)):
			return false
		seen[int(row.ending)] = true
		var bank := {}
		for bit in row.bank:
			if not _integer(bit, 0, 63) or bank.has(int(bit)):
				return false
			bank[int(bit)] = true
		for bit in range(52, 61):
			if bank.has(bit) != seen.has(bit):
				return false
	return true


static func _matches(row: Dictionary, scenes: int, lines: int, trace: PackedStringArray, flags: Dictionary) -> bool:
	if scenes != int(row.scenes) or lines != int(row.lines) or "\n".join(trace).sha256_text() != row.digest:
		return false
	if flags.size() != row.bank.size():
		return false
	for bit in row.bank:
		if not flags.get(int(bit), false):
			return false
	return true


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	var plan := OS.get_environment("URGAL_HY_ROUTE_PLAN")
	if game.is_empty() or plan.is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty() \
			or DisplayServer.get_name() != "headless" or not ClassDB.class_exists("UrgalHyCodec"):
		push_error("Need headless native build, URGAL_SR_DIR, URGAL_HY_ROUTE_PLAN and no autoboot")
		quit(1)
		return
	var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(plan))
	var profile := DirAccess.create_temp("hy-route-replay")
	if not _valid(rows) or profile == null:
		push_error("Invalid nine-route fixture or isolated profile unavailable")
		quit(1)
		return
	var old := {}
	var totals := Vector3i.ZERO
	for i in range(rows.size()):
		var row: Dictionary = rows[i]
		var p := Driver.new()
		p._ensure_initialized()
		p.saves.configure("symphonic_rain", profile.get_current_dir())
		root.add_child(p)
		p.set_process(false)
		var reason := "cold boot/profile mismatch"
		if p.boot_game(game) == OK and old == p.system_data.sys_global_flags:
			reason = _walk(p, row)
		old = p.system_data.sys_global_flags.duplicate()
		totals += Vector3i(p.scenes, p.lines, row.performances.length())
		p._performance.retire()
		p.stop_opening_mpeg()
		p.audio_mgr.stop_all()
		p.free()
		await process_frame
		if not reason.is_empty():
			push_error("Route %d: %s" % [i + 1, reason])
			quit(1)
			return
		print("PASS route %d: scenes=%d lines=%d charts=%d" % [i + 1, row.scenes, row.lines, row.performances.length()])
	await create_timer(0.2).timeout
	print("PASS port route matrix: 9 cold reloads, 6 good + 3 bad; scenes=%d lines=%d charts=%d" % [totals.x, totals.y, totals.z])
	quit(0)


func _walk(p: Driver, row: Dictionary) -> String:
	var start := p._actions.title("start")
	if start == "open_side":
		start = p._actions.title(row.side)
	if start != "start_" + row.side:
		return "side unavailable"
	# This observer also runs against revisions before the title loading
	# controller existed. Where it exists, drive the ordinary host ticks;
	# never call scene activation or mark the Wait page complete ourselves.
	var entry := int(State.get("TITLE_ENTRY", -1))
	for _tick in range(96):
		if p.app_state != entry:
			break
		p._process(1.0 / 30.0)
	if p.app_state != State.AVG:
		return "submitted title did not enter AVG"
	var inputs := String(row.decisions)
	var charts := String(row.performances)
	var media := String(row.media)
	var vm := p.engine.vm
	for _step in range(200000):
		if p.app_state == State.TITLE:
			if not vm.halted or p.returns != 1 or p.unknown or not vm.unimplemented_opcodes.is_empty():
				return "unexpected terminal or unimplemented opcode"
			if not inputs.is_empty() or not charts.is_empty() or not media.is_empty():
				return "unconsumed events"
			var cold := HySystemData.new()
			if not cold.load_from_sandbox(p.engine.codec, p.saves) or cold.sys_global_flags != p.system_data.sys_global_flags:
				return "unsaved progress"
			if not _matches(row, p.scenes, p.lines, p.trace, cold.sys_global_flags):
				return "trace or ending differs"
			var good := 0
			var bad := 0
			for bit in row.bank:
				if int(bit) in [52, 54, 56, 58, 59, 60]:
					good += 1
				elif int(bit) in [53, 55, 57]:
					bad += 1
			if cold.get_good_end_count() != good or cold.get_bad_end_count() != bad:
				return "Album count differs"
			return ""
		elif p.app_state == State.MUSICU:
			var mu := p.engine.musicu
			if charts.is_empty() or not p._performance.can_judge() or not mu.is_playing or mu.notes.is_empty():
				return "unexpected or unavailable chart"
			if charts[0] == "H":
				for note in mu.notes:
					mu.set_clock_pcm(note.pcm_pos)
					if not mu.handle_key_press(note.key).matched:
						return "note not judged"
			charts = charts.substr(1)
			mu.set_clock_pcm(mu.duration_pcm)
			if not mu.is_finished:
				return "chart incomplete"
			p.trace.append("chart:%s:%d" % [p.musicu_song_code, mu.gauge])
			if p.finish_musicu_session(false).is_empty():
				return "chart result absent"
		elif p.app_state in [State.ENDING, State.OPENING]:
			var movie := p.app_state == State.OPENING
			var kind := "O" if movie else str(p.ending_id)
			if not media.begins_with(kind) or (movie and not p.opening_mpeg_active) \
					or vm.waiting_media != (SR01ScriptVM.Media.OPENING if movie else SR01ScriptVM.Media.ENDING):
				return "unexpected or unavailable media"
			media = media.substr(1)
			p.trace.append("media:" + kind)
			if p.handle_logical_click(Vector2i(320, 240)) != ("opening_skip" if movie else "ending_skip"):
				return "media skip failed"
		elif vm.waiting_map or vm.waiting_choice:
			if inputs.is_empty():
				return "missing decision"
			var sel := int(inputs[0])
			inputs = inputs.substr(1)
			if vm.waiting_map:
				if not p._actions.choose_map(sel):
					return "disabled map tag"
			else:
				if not vm.choice_enabled(vm.active_choices, sel):
					return "disabled choice"
				p.avg_selected_choice = sel
				p.advance_or_confirm()
		elif vm.halted or p.app_state != State.AVG:
			return "unexpected stop"
		elif vm.waiting_click:
			p.advance_or_confirm()
		else:
			p._process(1000.0 if vm.revealing_text else maxf(vm.wait_timer_ms / 1000.0, 0.02))
	return "step budget exhausted"
