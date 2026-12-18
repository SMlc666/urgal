extends SceneTree
## Synthetic atlas and ROI checks through the AVG player. No proprietary assets.
const StageActors := preload("res://engines/kogado_hy/hy_stage_actors.gd")
const AID := 314
const ORIGIN := Vector2i(308, 228)
const EYE := ORIGIN + Vector2i(4, 4)
const FEA := ORIGIN + Vector2i(8, 10)
const REST := ORIGIN + Vector2i(0, 3)
const BASE := Color8(53, 78, 102)
const CHIN := [Color.RED, Color.GREEN, Color.BLUE]
var failures := 0


class Fixture extends RefCounted:
	var entries := {}

	func has_entry(key: String) -> bool:
		return entries.has(key)

	func read_entry(key: String) -> PackedByteArray:
		return entries.get(key, PackedByteArray())


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		printerr("FAIL: ", label)
		failures += 1


func _pixel(player: KogadoHyMainPlayer, pos: Vector2i) -> Color:
	return player.framebuffer.surface.image.get_pixelv(pos)


func _run() -> void:
	var player := KogadoHyMainPlayer.new()
	player._ensure_initialized()
	player.app_state = player.AppState.AVG
	var fs := Fixture.new()
	fs.entries = {
		"EyeAnime.csv": "#,#,#,#,!\r\n*,actor,x,y,\r\n#,314,4,4,\r\n#,314,0,0,\r\n#,315,0,0,\r\n#,oops,0,0,\r\n".to_utf8_buffer(),
		"FeaAnime.csv": "#,#,#,#,!\n*,actor,x,y,\n#,314,8,10,\n#,315,0,0,\n".to_utf8_buffer(),
	}
	player.vfs.mount_provider("EvCG", fs)
	var renderer := player.surface_renderer
	renderer.stage_actors._rng.seed = 1234
	renderer.configure(player.vfs, player.framebuffer)
	renderer._surface_cache["EvCG/srchr314"] = UrgalSurface.new(24, 24, BASE)
	renderer._surface_cache["EvCG/srchr315"] = UrgalSurface.new(24, 24, BASE)
	var eye := UrgalSurface.new(2, 4, Color.YELLOW)
	eye.fill_rect(Rect2i(0, 2, 2, 2), Color.ORANGE_RED)
	renderer._surface_cache["EvCG/sreye314.bmp"] = eye
	var fea := UrgalSurface.new(2, 6, Color.TRANSPARENT)
	for i in CHIN.size():
		fea.fill_rect(Rect2i(0, i * 2, 1, 2), CHIN[i])
	renderer._surface_cache["EvCG/srfea314.png"] = fea
	renderer._surface_cache["EvCG/sreye315.bmp"] = UrgalSurface.new(2, 3, Color.MAGENTA)
	renderer._surface_cache["EvCG/srfea315.png"] = UrgalSurface.new(2, 4, Color.MAGENTA)

	var vm := SR01ScriptVM.new()
	player.engine.vm = vm
	player._connect_vm_signals()
	vm.reset_execution()
	vm.code = PackedByteArray([0x65, 0])
	vm.stack.assign([AID, 1, -1])
	check(vm.step(), "authored 0x65 changes center actor")
	vm.waiting_click = true
	player._render_current_state()
	var pc := vm.pc
	var base_bytes: PackedByteArray = renderer._surface_cache["EvCG/srchr314"].image.get_data()
	var event_count := vm.event_log.size()
	check(_pixel(player, EYE) == BASE, "base art supplies the open BMP eye")
	check(_pixel(player, FEA) == CHIN[0], "PNG feather frame zero blends at authored origin")
	check(_pixel(player, FEA + Vector2i.RIGHT) == BASE, "transparent feather pixels preserve actor art")
	player._process(1.0 / 60.0)
	check(_pixel(player, FEA) == CHIN[0], "half a tick cannot advance feather")
	player._process(1.0 / 60.0)
	check(_pixel(player, FEA) == CHIN[0], "first 30Hz tick holds frame zero")
	player._process(1.0 / 30.0)
	check(_pixel(player, FEA) == CHIN[1], "second 30Hz tick shows feather frame one")
	player.avg_menu_open = true
	player._process(0.3)
	player.avg_menu_open = false
	player._render_current_state()
	check(_pixel(player, FEA) == CHIN[1], "MenuWin does not spend actor ticks")
	player.config_state.effect_mode = 1
	player._process(0.8)
	player.config_state.effect_mode = 0
	player._process(1.0 / 30.0)
	check(_pixel(player, FEA) == CHIN[1], "Simple Display freezes the stage effects clock")
	player._process(1.0 / 30.0)
	check(_pixel(player, FEA) == CHIN[2], "fourth active tick reaches third atlas cell")
	for i in 2:
		player._process(1.0 / 30.0)
	check(_pixel(player, FEA) == CHIN[1], "sixth active tick mirrors through cell one")
	for i in 2:
		player._process(1.0 / 30.0)
	check(_pixel(player, FEA) == CHIN[0], "eighth active tick returns to zero")
	player._process(0.5)
	check(_pixel(player, FEA) == CHIN[0], "one late native update doesn't fast-forward fifteen atlas ticks")
	player._process(0.0)
	check(_pixel(player, FEA) == CHIN[0], "same timer counter doesn't add another tick")

	var observed := {}
	for i in 90:
		player._process(1.0 / 30.0)
		observed[_pixel(player, EYE)] = true
		check(_pixel(player, REST) == BASE, "other actor pixels untouched")
	check(observed.has(Color.YELLOW) and observed.has(Color.ORANGE_RED) and observed.has(BASE),
		"open, half and closed BMP states occur during the same line and same click wait")
	check(vm.pc == pc and vm.waiting_click and vm.pending_voice_id == -1 and vm.event_log.size() == event_count,
		"presentation cannot advance the script or emit a voice command")
	check(base_bytes == renderer._surface_cache["EvCG/srchr314"].image.get_data(), "pose source is immutable")

	vm.waiting_click = false
	vm.stack.assign([315, 1, -1])
	vm.pc = 0
	check(vm.step(), "replacement actor")
	vm.waiting_click = true
	player._render_current_state()
	var initial := player.framebuffer.surface.image.get_data()
	for i in 71:
		player._process(1.0 / 30.0)
	check(player.framebuffer.surface.image.get_data() == initial and _pixel(player, EYE) == BASE,
		"invalidly sized atlases fail closed and replacement actors do not inherit old cells")
	_ownership(player)
	_transition(player)
	_clear_recenter(player)
	_blink_leadin_bound()
	player.free()
	_private_art()
	print("AVG actors: %d failures" % failures)
	quit(1 if failures else 0)



func _blink_leadin_bound() -> void:
	# Find a deterministic seed for the native-sized maximum 0..59 lead-in.
	var random := RandomNumberGenerator.new()
	var witness_seed := -1
	for n in range(1024):
		random.seed = n
		if random.randi_range(0, 59) == 59:
			witness_seed = n
			break
	check(witness_seed >= 0, "a maximum-jitter seed exists")
	if witness_seed < 0:
		return
	var actors := StageActors.new()
	actors._rng.seed = witness_seed
	var slot := StageActors.Slot.new()
	# Exact reachable state just after the first authored blink burst.
	slot.blink_counter = 1000
	var phases: Array[int] = []
	for tick in range(1, 166):
		if actors._tick_eye(slot):
			phases.append(tick)
	check(phases == [159, 161, 163, 165],
		"the genuine blink clock may need 165 deliveries; 150 can see no phase")


func _transition(player: KogadoHyMainPlayer) -> void:
	var sr := player.surface_renderer
	var vm := player.engine.vm
	vm.reset_execution()
	sr.stage_actors.reset()
	vm.waiting_click = false
	vm.pc = 0
	vm.stack.assign([AID, 1, -1])
	check(vm.step(), "return to first actor")
	vm.waiting_click = true
	for i in 4:
		player._process(1.0 / 30.0)
	check(_pixel(player, FEA) == CHIN[2], "outgoing actor has advanced")
	var slot = sr.stage_actors._slots[1]
	# Directly set proven native counter states, independently of seeded RNG.
	slot.blink_counter = 1015
	for expected in [Color.YELLOW, Color.ORANGE_RED, Color.YELLOW, BASE,
			Color.YELLOW, Color.ORANGE_RED, Color.YELLOW, BASE]:
		player._process(1.0 / 30.0)
		check(_pixel(player, EYE) == expected, "exact first native blink burst")
		player._process(1.0 / 30.0)
		check(_pixel(player, EYE) == expected, "same eye pose on odd counter")
	slot.blink_counter = 3007
	for expected in [Color.YELLOW, Color.ORANGE_RED, Color.YELLOW, BASE]:
		player._process(1.0 / 30.0)
		check(_pixel(player, EYE) == expected, "exact second native blink burst")
		player._process(1.0 / 30.0)
		check(_pixel(player, EYE) == expected, "same short-blink pose on odd counter")

	# Snapshot construction may sample an actor pose but cannot spend ticks,
	# restart the actor or mutate the outgoing image when the caller changes banks.
	var old_phase: int = slot.feather_frame
	sr.snapshot_stage_for_effect(player.build_avg_render_state(), HyStageTransition.legacy(1))
	check(sr._prev_stage_surface.image.get_pixelv(FEA) == CHIN[old_phase],
		"outgoing stage snapshot contains the old actor's actual overlay")
	var outgoing := sr._prev_stage_surface.image.get_data()
	var before_count: int = slot.blink_counter
	sr.render_avg_frame(player.build_avg_render_state(), false)
	check(slot.blink_counter == before_count, "transition drawing isn't an update")
	sr._surface_cache["EvCG/sreye315.bmp"] = UrgalSurface.new(2, 3, Color.MAGENTA)
	sr._surface_cache["EvCG/srfea315.png"] = UrgalSurface.new(2, 4, Color.MAGENTA)
	sr.commit_stage_actors([-1, 315, -1])
	var incoming := player.build_avg_render_state()
	incoming.chars = [-1, 315, -1]
	sr.render_avg_frame(incoming, false)
	check(sr._next_stage_surface.image.get_pixelv(FEA) == BASE
		and sr._prev_stage_surface.image.get_data() == outgoing,
		"destination bank cannot leak stale atlas cells into either transition image")


func _private_art() -> void:
	# Only a read-only archive binding / ROI check: no game boot, Audio, Wine,
	# script execution, original image export or player-profile writes.
	var dir := OS.get_environment("KOGADO_SR_DIR")
	if dir.is_empty():
		print("AVG actor original-art binding: NOT_RUN (no local originals)")
		return
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	var pack := HyPackVFSProvider.new()
	if codec == null or not pack.open(dir.path_join("EvCG.pak"), codec):
		check(false, "requested original EvCG pack could not be opened")
		return
	var fs := UrgalVFS.new()
	fs.mount_provider("EvCG", pack)
	var fb := UrgalFramebuffer.new()
	var sr := HySurfaceRenderer.new()
	sr.configure(fs, fb)
	var chars := [-1, 90, -1]
	sr.commit_stage_actors(chars)
	var slot = sr.stage_actors._slots[1]
	check(sr.stage_actors._eyes.size() == 23 and sr.stage_actors._feathers.size() == 12,
		"original EyeAnime and FeaAnime record counts")
	check(slot.eye != null and slot.feather != null, "original actor 90 binds both formats")
	if slot.eye == null or slot.feather == null:
		fb.free()
		return
	check(slot.eye.origin == Vector2i(124, 112) and slot.eye.cell == Vector2i(66, 42) and not slot.eye.alpha,
		"original actor 90 eye placement, native BMP cell size and format")
	check(slot.feather.origin == Vector2i(78, 199) and slot.feather.cell == Vector2i(156, 43) and slot.feather.alpha,
		"original actor 90 feather placement, native 3-cell PNG size and format")
	var state := {"chars": chars}
	var eye := Rect2i(284, 112, 66, 42)
	var feather := Rect2i(238, 199, 156, 43)
	sr.render_avg_frame(state, false)
	var open_eye := fb.surface.image.get_region(eye).get_data()
	var resting_fea := fb.surface.image.get_region(feather).get_data()
	var baseline := fb.surface.image.duplicate()
	baseline.fill_rect(eye, Color.BLACK)
	baseline.fill_rect(feather, Color.BLACK)
	slot.blink_counter = 1015
	for i in 3:
		sr.stage_actors.advance(1.0 / 30.0, true)
		sr.render_avg_frame(state, false)
	check(open_eye != fb.surface.image.get_region(eye).get_data(), "original blink changes correct 640×480 eye ROI")
	check(resting_fea != fb.surface.image.get_region(feather).get_data(), "original feather changes shoulder ROI")
	var painted := fb.surface.image.duplicate()
	painted.fill_rect(eye, Color.BLACK)
	painted.fill_rect(feather, Color.BLACK)
	check(painted.get_data() == baseline.get_data(), "no pixel changes outside the two original ROIs")
	fb.free()
	print("AVG actor original-art binding: exercised actor 90, two independent ROIs")



func _set_pose(player: KogadoHyMainPlayer, id: int, slot: int, selector: int) -> void:
	_actor_opcode(player.engine.vm, 0x65, [id, slot, selector])


func _actor_opcode(vm: SR01ScriptVM, opcode: int, operands: Array[int]) -> void:
	vm.waiting_click = false
	vm.waiting_stage = false
	vm.code = PackedByteArray([opcode, 0])
	vm.stack.assign(operands)
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack.is_empty(),
		"authored 0x%02X consumes exactly %d operands" % [opcode, operands.size()])


func _ownership(player: KogadoHyMainPlayer) -> void:
	var sr := player.surface_renderer
	var vm := player.engine.vm
	_renderer_fixture_315(player)
	# Actor 314 plays the role with real opaque eye and translucent feather
	# sheets. Prime both states independently before committing each route.
	for added in [0, 2]:
		vm.reset_execution()
		sr.stage_actors.reset()
		_set_pose(player, AID, 1, -1)
		var center = sr.stage_actors._slots[1]
		_prime(center)
		# Selector 2 is what the original scripts use for this branch.
		_set_pose(player, 315, added, 2)
		var moved = sr.stage_actors._slots[2 - added]
		check(moved == center and _phase(moved) == [1012, 2, 4, 2],
			"character-only 0x65 auto shift toward %d preserves both layer phases" % (2 - added))
		check(_phase(sr.stage_actors._slots[added]) == [0, 0, 0, 0],
			"entering pose at %d gets fresh phases" % added)
		check(vm._char_shift_mode == 0, "native commit consumes pending shift intent")
		sr.set_transition_progress(1.0)

	for lead in [0, 2]:
		var tail: int = 2 - lead
		vm.reset_execution()
		sr.stage_actors.reset()
		_set_pose(player, 315, tail, -1)
		_set_pose(player, AID, 1, -1)
		var old_tail = sr.stage_actors._slots[tail]
		var old_center = sr.stage_actors._slots[1]
		_prime(old_center)
		_prime(old_tail)
		old_tail.blink_counter = 3004
		old_tail.feather_tick = 6
		old_tail.feather_frame = 1
		vm.code = PackedByteArray([0x85 if lead == 0 else 0x84, 0])
		vm.pc = 0
		check(vm.step(), "native explicit shift")
		check(sr.stage_actors._slots[lead] == old_center and _phase(old_center) == [1012, 2, 4, 2]
			and sr.stage_actors._slots[1] == old_tail and _phase(old_tail) == [3004, 2, 6, 1]
			and sr.stage_actors._slots[tail].actor_id == -1,
			"explicit opcode consumes both native donors in order for lead %d" % lead)

	# A full background opcode may consume an already pending shift
	# intent, but cannot use the character-only bank's transfer rules.
	vm.reset_execution()
	sr.stage_actors.reset()
	_set_pose(player, AID, 1, -1)
	_prime(sr.stage_actors._slots[1])
	vm.code = PackedByteArray([0x5f, 0, 0x61, 0])
	vm.pc = 0
	vm.stack.assign([315, 2])
	check(vm.step() and vm._char_shift_mode == 1, "deferred 0x5f retains mode for next commit")
	vm.stack.assign([-1])
	check(vm.step() and vm._char_shift_mode == 0, "0x61 consumes deferred mode")
	check(sr.stage_actors._slots[0].actor_id == AID and _phase(sr.stage_actors._slots[0]) == [0, 0, 0, 0],
		"full 0x61 background path loads newly placed actor without copying the old slot")
	sr.set_transition_progress(1.0)

	# Mode 0 never transfers between slots by actor ID. The old pose can
	# have the same ID as a newly instantiated actor on a full BG route.
	vm.reset_execution()
	sr.stage_actors.reset()
	_set_pose(player, AID, 1, -1)
	var old = sr.stage_actors._slots[1]
	_prime(old)
	_set_pose(player, AID, 0, 1)
	check(sr.stage_actors._slots[0] != sr.stage_actors._slots[2]
		and _phase(sr.stage_actors._slots[2]) == [0, 0, 0, 0],
		"0x65 operand 1 uses BG path: equal ID in another slot does not move clocks")
	check(_phase(sr.stage_actors._slots[0]) == [0, 0, 0, 0], "same id at two slots gets independent records")
	_prime(sr.stage_actors._slots[2])
	check(_phase(sr.stage_actors._slots[0]) == [0, 0, 0, 0], "duplicate id on left stays independent")
	_set_pose(player, AID, 1, -1)
	_prime(sr.stage_actors._slots[1])
	_set_pose(player, 315, 1, -1)
	check(_phase(sr.stage_actors._slots[1]) == [0, 0, 0, 0]
		and _phase(sr.stage_actors._slots[2]) == [1012, 2, 4, 2],
		"replace only the targeted center; unrelated duplicate's states remain")
	sr.set_transition_progress(1.0)


func _clear_recenter(player: KogadoHyMainPlayer) -> void:
	var sr := player.surface_renderer
	var vm := player.engine.vm
	for cleared in [0, 2]:
		var survivor_slot: int = 2 - cleared
		for selector in [0, 1, 2]:
			vm.reset_execution()
			sr.stage_actors.reset()
			_set_pose(player, 315, cleared, 0)
			_set_pose(player, AID, survivor_slot, 0)
			var donor = sr.stage_actors._slots[survivor_slot]
			_prime(donor)
			_actor_opcode(vm, 0x66, [cleared, selector])
			check(vm.active_chars == [-1, AID, -1] and vm.pending_chars == vm.active_chars
				and vm._char_shift_mode == 0,
				"0x66 recenters the survivor after clear %d / selector %d" % [cleared, selector])
			var center = sr.stage_actors._slots[1]
			check(center.actor_id == AID and sr.stage_actors._slots[0].actor_id == -1
				and sr.stage_actors._slots[2].actor_id == -1,
				"renderer binds only the centered survivor")
			if selector == 2:
				check(center == donor and _phase(center) == [1012, 2, 4, 2],
					"selector 2 moves both donor layer phases when clearing slot %d" % cleared)
			else:
				check(center != donor and _phase(center) == [0, 0, 0, 0],
					"full selector %d must not transfer a donor record across slots" % selector)
			sr.set_transition_progress(1.0)

		# Adding a second actor would move the centered pose. Clearing what
		# was just added before commit must cancel the move (both directions).
		vm.reset_execution()
		sr.stage_actors.reset()
		_set_pose(player, AID, 1, 0)
		var original = sr.stage_actors._slots[1]
		_prime(original)
		_actor_opcode(vm, 0x5f, [315, cleared])
		var flanks := [315, -1, AID] if cleared == 0 else [AID, -1, 315]
		check(vm.pending_chars == flanks and vm._char_shift_mode == (2 if cleared == 0 else 1),
			"pending 0x5F moves the center toward the trailing side")
		_actor_opcode(vm, 0x60, [cleared])
		check(vm.active_chars == [-1, AID, -1] and vm.pending_chars == vm.active_chars
			and vm._char_shift_mode == 0 and sr.stage_actors._slots[1] == original,
			"add-then-clear reverses the pending move without a render commit")
		_set_pose(player, -7, cleared, 2)
		check(vm.active_chars == [-1, AID, -1] and sr.stage_actors._slots[1] == original
			and _phase(original) == [1012, 2, 4, 2],
			"negative 0x65 operand clears canonically without restarting an unmoved pose")
		sr.set_transition_progress(1.0)

	# A deferred clear must change the pending bank only. The next ordinary
	# clear erases its stale move intent even when the requested slot is empty.
	vm.reset_execution()
	sr.stage_actors.reset()
	_set_pose(player, AID, 2, 0)
	_actor_opcode(vm, 0x60, [0])
	check(vm.pending_chars == [-1, -1, AID] and vm._char_shift_mode == 0,
		"clearing an empty flank cannot recenter a lone actor")
	_set_pose(player, 315, 0, 0)
	_actor_opcode(vm, 0x60, [0])
	check(vm.pending_chars == [-1, AID, -1] and vm.active_chars == [315, -1, AID]
		and vm._char_shift_mode == 1 and sr.stage_actors._slots[1].actor_id == -1,
		"0x60 alone stages the recenter, leaving the published actor bank untouched")
	_actor_opcode(vm, 0x60, [3])
	check(vm.pending_chars == [-1, AID, -1] and vm._char_shift_mode == 1,
		"invalid pending slot cannot cancel the move")
	_actor_opcode(vm, 0x60, [2])
	check(vm.pending_chars == [-1, AID, -1] and vm.active_chars == [315, -1, AID]
		and vm._char_shift_mode == 0, "clear of an empty flank cancels a stale pending move")
	_set_pose(player, -2, 1, 2)
	check(vm.active_chars == [-1, -1, -1], "negative 0x65 can clear the remaining center")

	# Negative 0x65 clears with the same recenter branch, but must not
	# overwrite an occupied center or move the only occupied flank.
	for center_id in [-1, AID]:
		vm.reset_execution()
		sr.stage_actors.reset()
		_set_pose(player, 315, 0, 0)
		_set_pose(player, 315, 2, 0)
		if center_id >= 0:
			_set_pose(player, center_id, 1, 0)
		_set_pose(player, -4, 2, 2)
		var expected := [-1, 315, -1] if center_id < 0 else [315, center_id, -1]
		check(vm.active_chars == expected, "negative 0x65 recenter requires an empty center")
		if center_id >= 0:
			_actor_opcode(vm, 0x60, [2])
			check(vm.pending_chars == expected and vm._char_shift_mode == 0,
				"clearing an already empty flank must not move the opposite side")
		sr.set_transition_progress(1.0)


func _renderer_fixture_315(player: KogadoHyMainPlayer) -> void:
	# Turn the malformed second pose from the first test into valid atlases
	# for independent nonzero state checks.
	player.surface_renderer._surface_cache["EvCG/sreye315.bmp"] = UrgalSurface.new(2, 4, Color.MAGENTA)
	player.surface_renderer._surface_cache["EvCG/srfea315.png"] = UrgalSurface.new(2, 6, Color.MAGENTA)


func _prime(slot) -> void:
	slot.blink_counter = 1012
	slot.eye_frame = 2
	slot.feather_tick = 4
	slot.feather_frame = 2


func _phase(slot) -> Array[int]:
	return [slot.blink_counter, slot.eye_frame, slot.feather_tick, slot.feather_frame]
