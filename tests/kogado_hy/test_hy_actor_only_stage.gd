extends SceneTree
## Stage mode 3 through real SR01 opcodes, public synthetic art only.
const Actors := preload("res://engines/kogado_hy/hy_stage_actors.gd")
const CENTER := Vector2i(319, 239)
const BACK := Vector2i(15, 180)
const BODY_OLD := Color8(230, 76, 68)
const EYE_OLD := Color8(34, 160, 219, 141)
const FEA_OLD := Color8(219, 24, 82, 173)
const BODY_NEW := Color8(41, 201, 115)
const EYE_NEW := Color8(238, 37, 150, 115)
const FEA_NEW := Color8(57, 91, 242, 150)
var failures := 0


class Fixture extends RefCounted:
	var entries := {}
	func has_entry(key: String) -> bool:
		return entries.has(key)
	func read_entry(key: String) -> PackedByteArray:
		return entries.get(key, PackedByteArray())


class CountingCodec extends RefCounted:
	var codec: Object
	var calls := 0
	func actor_alpha_q7_rgba(dst: PackedByteArray, src: PackedByteArray, q: int, opaque: int) -> PackedByteArray:
		calls += 1
		return codec.call("actor_alpha_q7_rgba", dst, src, q, opaque)


class ProbePlayer extends KogadoHyMainPlayer:
	var frames: Array = []
	func _render_current_state() -> void:
		super._render_current_state()
		frames.append([engine.vm.pc, engine.vm.ret_reg, surface_renderer.stage_actors._phase])


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _activate(p: ProbePlayer, chars: Array) -> SR01ScriptVM:
	var vm := p.engine.vm
	p.avg_skip_mode = false
	p.config_state.effect_mode = 0
	p.surface_renderer.set_transition_progress(1.0)
	p.surface_renderer.stage_actors.reset()
	vm.reset_execution()
	vm.active_bg = -2
	vm.pending_bg = -3
	vm.rain_level = 2
	vm.rain_audio_id = 8
	vm.active_chars.assign(chars)
	vm.pending_chars.assign(chars)
	p._last_committed_stage_state = {"bg_id": -2, "stage_asset": -2, "chars": chars.duplicate()}
	p._last_committed_stage_state.merge(HySurfaceRenderer.stage_variant(-2, vm.time_hour, vm.place_id))
	p.surface_renderer.set_window_weather_stage(p._last_committed_stage_state)
	p.surface_renderer.commit_stage_actors(chars)
	p.frames.clear()
	return vm


func _push(buf: PackedByteArray, value: int) -> PackedByteArray:
	var out := PackedByteArray([1, 0, 0, 0, 0, 0])
	out.encode_s32(2, value)
	buf.append_array(out)
	return buf


func _dispatch(p: ProbePlayer, opcode: int, operands: Array) -> int:
	var vm := p.engine.vm
	vm.code = PackedByteArray()
	for value in operands:
		vm.code = _push(vm.code, int(value))
	vm.code.append_array(PackedByteArray([opcode, 0]))
	var next := vm.code.size()
	vm.code = _push(vm.code, 87)
	vm.code.append_array(PackedByteArray([0x2a, 0, 0x49, 0]))
	p._step_vm_until_pause()
	p._render_current_state()
	return next


func _pixel(p: ProbePlayer, pos: Vector2i) -> Color:
	return p.framebuffer.surface.image.get_pixelv(pos)


func _mix(dst: Color, src: Color, opacity: int) -> Color:
	var weight := floori(src.a8 * opacity / 255.0)
	return Color8(dst.r8 + floori((src.r8 - dst.r8) * weight / 128.0),
		dst.g8 + floori((src.g8 - dst.g8) * weight / 128.0),
		dst.b8 + floori((src.b8 - dst.b8) * weight / 128.0))


func _tiles(frame: Color) -> UrgalSurface:
	var tiles := UrgalSurface.new(2, 6, Color.TRANSPARENT)
	for y in [0, 2, 4]:
		tiles.image.set_pixel(0, y, frame)
	return tiles


func _entry_and_clock(p: ProbePlayer) -> void:
	var vm := _activate(p, [-1, 101, -1])
	var sr := p.surface_renderer
	var actors := sr.stage_actors
	var old = actors._slots[1]
	old.feather_tick = 3
	old.eye_frame = 2
	var events: Array = []
	var record := func(cmd, args):
		events.append([cmd, args])
	vm.audio_command.connect(record)
	var pend := _dispatch(p, 0x65, [102, 1, 2])
	check(actors.motion_active() and actors._phase == 0 and vm.waiting_stage and vm.pc == pend
		and not vm.step(), "raw2 begin and opcode barrier before the following operand")
	check(vm.active_bg == -2 and vm.pending_bg == -3 and vm.rain_level == 2
		and vm.rain_audio_id == 8 and events.is_empty() and _pixel(p, BACK) == Color.BLACK
		and sr._window_weather_asset == -1 and sr._prev_stage_surface == null
		and p._last_committed_stage_state.bg_id == -2 and not sr.is_transition_active(),
		"raw2 does not wipe/activate pending background, advance weather ownership, or issue rain audio")
	check(actors._outgoing[1] == old and actors._slots[1] != old
		and _pixel(p, CENTER) != BODY_NEW, "real p0 preserves visible outgoing actor with frozen record")
	var stamps := p.frames.size()
	p._process(0.0)
	p._process(1.0 / 60.0)
	check(actors._phase == 0 and p.frames.size() == stamps, "zero and half tick do not move or paint")
	p._process(1.0 / 60.0)
	p._process(1.0)
	check(actors._phase == 2 and p.frames.size() == stamps + 2,
		"half+half and one long delivery each advance once and paint once")
	p._process(1.0 / 30.0)
	p._process(1.0 / 30.0)
	var expected := Color.BLACK
	for layer in [BODY_OLD, EYE_OLD, FEA_OLD, BODY_NEW, EYE_NEW, FEA_NEW]:
		expected = _mix(expected, layer, 64)
	check(_pixel(p, CENTER) == expected, "center p4 exact old body/eye/feather then new body/eye/feather RGB8 Q7")
	var plain := _mix(_mix(Color.BLACK, BODY_OLD, 64), BODY_NEW, 64)
	check(_pixel(p, CENTER + Vector2i.RIGHT) == plain,
		"fully transparent pixels of two overlay planes don't color underlying body")
	check(old.feather_tick == 3 and old.eye_frame == 2 and actors._slots[1].feather_tick == 4,
		"outgoing cells frozen independently of active current actor clocks")
	for i in 3:
		p._process(1.0 / 30.0)
	check(actors._phase == 7 and vm.ret_reg == 0 and vm.waiting_stage
		and p.frames.size() == stamps + 7, "p7 is still blocked")
	p._process(1.0 / 30.0)
	check(p.frames.back() == [pend, 0, 8] and vm.waiting_stage and not actors.motion_active()
		and _pixel(p, CENTER + Vector2i.RIGHT) == BODY_NEW and actors._outgoing[1] == null,
		"p8 presents clean current bank before releasing VM")
	p._process(0.0)
	check(vm.ret_reg == 87 and not vm.waiting_stage and events.is_empty(),
		"next app update, not p8 display, resumes following script")
	vm.audio_command.disconnect(record)


func _directions(p: ProbePlayer) -> void:
	for lead in [0, 2]:
		var tail: int = 2 - lead
		var bank: Array = [101, -1, 101]
		bank[lead] = 102
		var vm := _activate(p, bank)
		var actors := p.surface_renderer.stage_actors
		var outgoing = actors._slots[lead]
		var donor = actors._slots[tail]
		var initial_donor := Vector2i(160 * (tail + 1) - 1, 239)
		donor.feather_tick = 5
		var pend := _dispatch(p, 0x66, [lead, 2])
		check(vm.active_chars == [-1, 101, -1] and vm.pc == pend and vm.waiting_stage
			and actors._slots[1] == donor and actors._outgoing[lead] == outgoing
			and actors._slots[tail] != donor, "raw2 0x66 retains and consumes correct donor with lead %d" % lead)
		check(_pixel(p, initial_donor + Vector2i.RIGHT) == BODY_OLD,
			"opposing donor starts at its actual previous flank %d" % tail)
		p.config_state.effect_mode = 1
		for i in 4:
			p._process(1.0 / 30.0)
		var midpoint := CENTER + Vector2i((tail - 1) * 80 + 1, 0)
		var outgoing_start := Vector2i(160 * (lead + 1) - 1, 239)
		var outgoing_mid := outgoing_start + Vector2i((lead - 1) * 80 + 1, 0)
		check(actors._phase == 4 and _pixel(p, midpoint) == BODY_OLD
			and _pixel(p, outgoing_mid) == _mix(Color.BLACK, BODY_NEW, 64)
			and _pixel(p, initial_donor + Vector2i.RIGHT) == Color.BLACK
			and donor.feather_tick == 5, "Simple owns phase but freezes clocks and paints both banks %d" % lead)
		p.avg_skip_mode = true
		p._process(0.0)
		check(actors._phase == 4 and vm.waiting_stage, "force cannot run without delivered tick")
		p._process(1.0 / 30.0)
		check(p.frames.back() == [pend, 0, 8] and vm.waiting_stage,
			"late unprotected force publishes terminal before VM resume")


func _noop_and_skip(p: ProbePlayer) -> void:
	for bank in [[-1, -1, -1], [-1, 0, -1]]:
		var vm := _activate(p, bank)
		var actors := p.surface_renderer.stage_actors
		var pc := _dispatch(p, 0x65, [bank[1], 1, 2])
		var count := p.frames.size()
		for i in 7:
			p._process(1.0 / 30.0)
		check(actors._phase == 7 and vm.ret_reg == 0 and vm.waiting_stage
			and p.frames.size() == count, "equal/empty loads still block but don't repaint an unchanged frame")
		p._process(1.0 / 30.0)
		check(p.frames.size() == count + 1 and p.frames.back() == [pc, 0, 8],
			"no-op still has a clean terminal presentation boundary")
		p._process(0.0)
		check(vm.ret_reg == 87, "no-op resumes on later app update only")
	var vm := _activate(p, [-1, 101, -1])
	p.avg_skip_mode = true
	vm.dispatch_override = true
	_dispatch(p, 0x65, [102, 1, 2])
	p._process(1.0 / 30.0)
	check(p.surface_renderer.stage_actors._phase == 1 and vm.waiting_stage,
		"dispatch override protects motion from held skip")
	vm = _activate(p, [-1, 101, -1])
	p.avg_skip_mode = true
	var pc := _dispatch(p, 0x65, [102, 1, 2])
	check(_pixel(p, CENTER + Vector2i.RIGHT) == BODY_NEW and vm.waiting_stage,
		"unprotected entry displays the cut bank but not following script early")
	p._process(0.0)
	check(p.surface_renderer.stage_actors._phase == 0 and vm.waiting_stage,
		"entry skip cannot finish on zero delta")
	p._process(1.0 / 30.0)
	check(p.frames.back() == [pc, 0, 8] and vm.waiting_stage,
		"entry skip still publishes terminal on first nonzero delivery")


func _ctrl(down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_CTRL
	event.physical_keycode = KEY_CTRL
	event.location = KEY_LOCATION_LEFT
	event.pressed = down
	root.push_input(event, true)


func _ctrl_after_cut(p: ProbePlayer) -> void:
	# Keep the synthetic VM/art, but let the root Window own Ctrl delivery.
	var game := OS.get_environment("KOGADO_SR_DIR")
	var had_game := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	root.add_child(p)
	if had_game:
		OS.set_environment("KOGADO_SR_DIR", game)
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	var actors := p.surface_renderer.stage_actors
	for trial in [1, 2]:
		var vm := _activate(p, [-1, 101, -1] if trial == 1 else [101, -1, 102])
		var before = actors._slots[1 if trial == 1 else 0]
		before.feather_tick = 5
		var audio: Array = []
		var remember := func(cmd, _args): audio.append(cmd)
		vm.audio_command.connect(remember)
		_ctrl(true)
		check(p._skip_unprotected(), "raw Ctrl owns the entry Skip")
		var pc := _dispatch(p, 0x65 if trial == 1 else 0x66, [102, 2, 2] if trial == 1 else [2, 2])
		var rest := Vector2i(160 if trial == 1 else 320, 239)
		check(actors._phase == 0 and _pixel(p, rest) == BODY_OLD,
			"held entry keeps the published cut bank")
		_ctrl(false)
		check(not p._skip_unprotected(), "raw keyup clears Skip before any delivered tick")
		p._process(0.0)
		check(actors._phase == 0 and _pixel(p, rest) == BODY_OLD and vm.pc == pc,
			"keyup at zero delta does not spend the successor phase")
		p._process(0.25) # Several elapsed logical ticks, one delivered phase.
		# Native applied the raw move mode to the already-cut bank.
		# Mode 1: at p1 outgoing left -20, incoming left +140 and
		# incoming right +140. Mode 2: centered survivor -140.
		var moved := Vector2i(300 if trial == 1 else 180, 239)
		var blend := Vector2i(140 if trial == 1 else 320, 239)
		var blend_expected := _mix(Color.BLACK, BODY_OLD, 112) if trial == 1 else Color.BLACK
		check(actors._phase == 1 and vm.pc == pc and vm.waiting_stage
			and _pixel(p, moved) == BODY_OLD and _pixel(p, blend) == blend_expected
			and _pixel(p, rest) == Color.BLACK, "released cut bank traverses native phase 1 in move mode %d" % trial)
		check(actors._slots[0 if trial == 1 else 1] != before and before.feather_tick == 5,
			"the released transient does not reuse or advance a pre-cut actor record")
		for i in 7:
			p._process(1.0 / 30.0)
		check(p.frames.back() == [pc, 0, 8] and vm.waiting_stage and _pixel(p, rest) == BODY_OLD,
			"release still presents the clean cut bank at p8 before dispatch")
		check(vm.active_bg == -2 and vm.pending_bg == -3 and vm.rain_audio_id == 8
			and audio.is_empty() and vm.dialogue_log.is_empty() and vm.session_history.is_empty(),
			"the raw actor wait does not commit the background, update rain audio or touch dialogue")
		vm.audio_command.disconnect(remember)
	var vm := _activate(p, [-1, 101, -1])
	_ctrl(true)
	var held_pc := _dispatch(p, 0x65, [102, 2, 2])
	p._process(1.0 / 30.0)
	check(p.frames.back() == [held_pc, 0, 8] and _pixel(p, Vector2i(160, 239)) == BODY_OLD,
		"held Ctrl forces terminal on the first positive delivery")
	_ctrl(false)
	for after_p1 in [false, true]:
		vm = _activate(p, [-1, 101, -1])
		_ctrl(true)
		var again_pc := _dispatch(p, 0x65, [102, 2, 2])
		_ctrl(false)
		p._process(1.0 / 30.0 if after_p1 else 0.0)
		check(actors._phase == (1 if after_p1 else 0) and vm.pc == again_pc,
			"release advances at most one actor phase before a re-hold")
		_ctrl(true)
		p._process(1.0 / 30.0)
		check(p.frames.back() == [again_pc, 0, 8] and vm.waiting_stage,
			"a re-hold forces the next delivered phase to terminal")
		_ctrl(false)
	vm = _activate(p, [-1, 101, -1])
	vm.dispatch_override = true
	_ctrl(true)
	check(not p._skip_unprotected(), "protected dispatch sees raw Ctrl but does not allow a cut")
	_dispatch(p, 0x65, [102, 2, 2])
	check(_pixel(p, Vector2i(320, 239)) == BODY_OLD and _pixel(p, Vector2i(160, 239)) == Color.BLACK,
		"protected Ctrl keeps the ordinary center-to-flank route")
	_ctrl(false)


func _bank_order(p: ProbePlayer) -> void:
	var vm := _activate(p, [101, 102, 103])
	var sr := p.surface_renderer
	var accent := Color8(243, 97, 42)
	var bridge := CountingCodec.new()
	if ClassDB.class_exists("UrgalHyCodec"):
		bridge.codec = ClassDB.instantiate("UrgalHyCodec")
		if bridge.codec != null and bridge.codec.has_method("actor_alpha_q7_rgba"):
			sr.blend_codec = bridge
	for pose in [[101, BODY_OLD], [102, BODY_NEW], [103, accent]]:
		sr._surface_cache["EvCG/srchr%03d" % int(pose[0])] = UrgalSurface.new(520, 2, pose[1])
	vm.pending_chars.assign([102, 103, 101])
	_dispatch(p, 0x65, [103, 1, 2])
	for i in 4:
		p._process(1.0 / 30.0)
	var expected := Color.BLACK
	for body in [accent, BODY_OLD, BODY_NEW, BODY_OLD, BODY_NEW, accent]:
		expected = _mix(expected, body, 64)
	check(_pixel(p, CENTER) == expected, "overlapping stage panels paint old R,L,C before new R,L,C")
	if sr.blend_codec == bridge:
		check(bridge.calls > 0 and p.framebuffer.surface.partial_alpha_codec == bridge,
			"large active frame regions use the assigned native codec, with the same visual output")
		sr.blend_codec = null


func _clipped_rgb() -> void:
	var clear := Color8(44, 130, 63, 79)
	var dst := UrgalSurface.new(3, 3, clear)
	var src := UrgalSurface.new(4, 4, Color8(255, 0, 200, 185))
	# A negative screen origin must advance both source coordinates.
	var kept := Color8(29, 225, 13, 197)
	src.image.set_pixel(2, 2, kept)
	Actors._blit_actor(dst, src, Rect2i(1, 1, 2, 2), Vector2i(-1, -1), 48, false)
	var expected := _mix(clear, kept, 48)
	expected.a8 = clear.a8
	check(dst.image.get_pixel(0, 0) == expected
		and dst.image.get_pixel(1, 0) == clear and dst.image.get_pixel(0, 1) == clear,
		"negative clipped body/atlas sample shifts source and preserves destination alpha")


func _clock_and_retained(p: ProbePlayer) -> void:
	var vm := _activate(p, [-1, 101, -1])
	var sr := p.surface_renderer
	vm.active_bg = 260
	vm.pending_bg = 1260
	vm.place_id = 2
	vm.time_hour = 9
	vm.time_minute = 27
	var variant := HySurfaceRenderer.stage_variant(vm.active_bg, vm.time_hour, vm.place_id)
	p._last_committed_stage_state = {"bg_id": vm.active_bg, "chars": vm.active_chars.duplicate()}
	p._last_committed_stage_state.merge(variant)
	sr.set_window_weather_stage(variant)
	var marker := Color8(31, 49, 87)
	var room := UrgalSurface.new(640, 480, marker)
	room.image.set_pixel(16, 172, Color8(30, 48, 86, 128))
	sr._surface_cache["EvBG/srbg%03d" % int(variant.stage_asset)] = room
	var state := p.build_avg_render_state()
	sr.request_calendar("SCREEN_FX2", true, true, state)
	vm.screen_fx2 = true
	p._render_current_state()
	var old_mask := sr._window_weather_mask
	var pc := _dispatch(p, 0x65, [102, 1, 2])
	check(sr._window_weather_asset == variant.stage_asset and sr._window_weather_mask == old_mask
		and old_mask != null and _pixel(p, BACK) == marker,
		"actor draw preserves an existing masked background source and background pixels")
	var clock := sr.time_separator_visible()
	for i in 4:
		p._process(1.0 / 8.0)
	check(vm.pc == pc and vm.time_hour == 9 and vm.time_minute == 27 and
		sr.time_separator_visible() != clock and sr._window_weather_mask == old_mask,
		"current clock cadence still runs over an actor-only draw with active masked weather")
	var retained := UrgalSurface.new(640, 480, Color.BLACK)
	state = p.build_avg_render_state()
	state.chars = [-1, -1, -1]
	sr._render_stage_to(retained, state)
	check(retained.image.get_pixelv(CENTER) == marker,
		"detached render uses its own stage bank, not live outgoing or incoming motion")


func _codec_fallback() -> void:
	var codec: Object = ClassDB.instantiate("UrgalHyCodec") if ClassDB.class_exists("UrgalHyCodec") else null
	var dst := PackedByteArray()
	var src := PackedByteArray()
	for a in 256:
		dst.append_array(PackedByteArray([a, 255 - a, 71, a / 3]))
		src.append_array(PackedByteArray([255 - a, a, 105, a]))
	for q in [0, 16, 32, 48, 64, 80, 96, 112, 128]:
		for opaque in [false, true]:
			var got := Actors.mix_actor_rgba(dst, src, q, opaque)
			var expected := PackedByteArray()
			for a in 256:
				var back := Color8(a, 255 - a, 71)
				var fore := Color8(255 - a, a, 105, 255 if opaque else a)
				var mix := _mix(back, fore, q)
				expected.append_array(PackedByteArray([mix.r8, mix.g8, mix.b8, a / 3]))
			check(got == expected, "fallback RGB floor/alpha exact")
			if codec != null:
				check(codec.has_method("actor_alpha_q7_rgba")
					and codec.call("actor_alpha_q7_rgba", dst, src, q, int(opaque)) == expected,
					"actual GDExt actor alpha matches independent scalar oracle")


func _next_dispatch_barriers(p: ProbePlayer) -> void:
	for successor in [0x43, 0x48]:
		var vm := _activate(p, [-1, 101, -1])
		var stream := _push(PackedByteArray(), 102)
		stream = _push(stream, 1)
		stream = _push(stream, 2)
		stream.append_array(PackedByteArray([0x65, 0]))
		var pc := stream.size()
		if successor == 0x48:
			stream = _push(stream, 321)
		stream.append_array(PackedByteArray([successor, 0]))
		stream = _push(stream, 73)
		stream.append_array(PackedByteArray([0x2a, 0, 0x49, 0]))
		vm.code = stream
		p._step_vm_until_pause()
		p._render_current_state()
		p._process(1.0 / 30.0)
		p.avg_menu_open = true
		p._process(1.0)
		check(p.surface_renderer.stage_actors._phase == 1 and vm.pc == pc
			and not vm.visibility_yield and vm.wait_timer_ms == 0, "modal input cannot spend a motion or successor tick")
		p.avg_menu_open = false
		for i in 7:
			p._process(1.0 / 30.0)
		check(p.frames.back() == [pc, 0, 8] and vm.waiting_stage
			and not vm.visibility_yield and vm.wait_timer_ms == 0 and not vm.message_visible,
			"terminal paint defers next genuine SR01 visibility or timer")
		p._process(4.0)
		if successor == 0x43:
			check(vm.message_visible and vm.visibility_yield and vm.ret_reg == 0 and vm.pc == pc + 2,
				"visibility edge yields a separate app delivery")
			p._process(0.0)
			check(vm.ret_reg == 73 and vm.waiting_click, "dispatch resumes after presented visibility edge")
		else:
			check(vm.wait_timer_ms == 321 and vm.ret_reg == 0 and vm.pc == pc + 8,
				"new timer sees its full budget despite a large successor tick")


func _scene_frame_hash(p: ProbePlayer) -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(p.framebuffer.surface.image.get_data())
	return digest.finish().hex_encode()


# A fresh ordinary scene and a restored numbered checkpoint share a host,
# but not its prior actor/transition/weather or manual presentation state.
func _scene_replacement() -> void:
	if not ClassDB.class_exists("UrgalHyCodec"):
		print("SKIP native-codec scene replacement")
		return
	var fixture := preload("res://tests/kogado_hy/test_hy_script_calendar.gd").new()
	var a := PackedByteArray()
	for command in [[902, 0x72], [2, 0x76], [260, 0x5c]]:
		a.append_array(fixture._ins(command[1], command[0]))
	_push(a, 101)
	a.append_array(fixture._ins(0x5f, 1))
	for command in [[0, 0x61], [5, 0x6c], [10, 0x45], [1, 0x40]]:
		a.append_array(fixture._ins(command[1], command[0]))
	a.append_array(PackedByteArray([0x49, 0, 0x0f, 0]))
	var b := fixture._ins(0x72, 1800)
	b.append_array(fixture._ins(0x5c, 20))
	_push(b, 102)
	b.append_array(fixture._ins(0x5f, 1))
	b.append_array(fixture._ins(0x61, 0))
	b.append_array(PackedByteArray([0x49, 0, 0x0f, 0]))
	var image_a := fixture._script(a, "generated scene".to_ascii_buffer())
	var image_b := fixture._script(b, PackedByteArray())
	image_b.encode_u32(8, 2)
	fixture.free()
	var p := ProbePlayer.new()
	p.engine.vm = SR01ScriptVM.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "isolated scene replacement player")
		p.free()
		return
	p.set_process(false)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.profile = SrTitleProfile.new()
	p._connect_vm_signals()
	var source := Fixture.new()
	source.entries = {"scr0001": image_a, "scr0002": image_b,
		"AvgPlace05": UrgalSurface.new(100, 32, Color.RED).image.save_png_to_buffer()}
	p.vfs.mount_provider("Script", source)
	p.vfs.mount_provider("SR", source)
	var sr := p.surface_renderer
	var room := UrgalSurface.new(640, 480, Color8(31, 49, 87))
	room.image.set_pixel(16, 172, Color8(31, 49, 87, 128))
	sr._surface_cache["EvBG/srbg267"] = room
	sr._surface_cache["EvBG/srbg021"] = UrgalSurface.new(640, 480, Color.BLUE)
	sr._surface_cache["EvCG/srchr101"] = UrgalSurface.new(2, 2, BODY_OLD)
	sr._surface_cache["EvCG/srchr102"] = UrgalSurface.new(2, 2, BODY_NEW)
	check(p.start_new_game("scr0001") and p.engine.vm.revealing_text, "ordinary first scene reaches its generated text")
	p._process(8.0 / 30.0)
	var visible := p.avg_visible_chars
	var saved_stage := p._last_committed_stage_state.duplicate(true)
	var first_actor := sr.stage_actors._slots[1]
	check(visible > 0.0 and visible < p.engine.vm.message_buffer.length() and p.avg_place_tick == 8
		and first_actor.actor_id == 101 and sr._window_weather_asset == 267 and sr._window_weather_mask != null,
		"actual partial text, place clock, committed actor and masked weather before save")
	var hashes := PackedStringArray([_scene_frame_hash(p)])
	p.avg_selected_choice = 2
	if p.save_slot(0) != OK:
		check(false, "real native checkpoint for scene replacement")
		p.free()
		return
	check(p.start_new_game("scr0002") and p.engine.vm.waiting_click and p.avg_visible_chars == 0.0
		and p.avg_selected_choice == 0 and p.avg_place_tick == -1 and sr._window_weather_asset == -1
		and sr.stage_actors._slots[1].actor_id == 102 and sr.stage_actors._slots[1] != first_actor
		and _pixel(p, CENTER) == BODY_NEW, "fresh scene retires prior stage, weather, place and reveal")
	hashes.append(_scene_frame_hash(p))
	var other_actor := sr.stage_actors._slots[1]
	for skip in [false, true]:
		p.avg_skip_mode = skip
		p.avg_auto_mode = not skip
		check(p.load_slot(0) and p.engine.vm.revealing_text and p.avg_visible_chars == visible
			and p.avg_selected_choice == 2 and p.avg_place_tick == 8 and not p.avg_auto_mode and not p.avg_skip_mode
			and p._last_committed_stage_state == saved_stage and sr._window_weather_asset == 267
			and sr.stage_actors._slots[1].actor_id == 101 and sr.stage_actors._slots[1] != other_actor
			and not sr.is_transition_active() and not sr.stage_actors.motion_active() and _pixel(p, CENTER) == BODY_OLD,
			"restored scene owns the saved stage and reveal, never an earlier active owner")
		other_actor = sr.stage_actors._slots[1]
		hashes.append(_scene_frame_hash(p))
	check(hashes[2] == hashes[3], "repeated restore publishes the same full generated CPU frame")
	print("SCENE_REPLACEMENT_RGBA ", hashes)
	p.free()
	print("Native scene replacement: ordinary Start, real Save/Load and retained CPU actor/weather output")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var p := ProbePlayer.new()
	p._ensure_initialized()
	p.app_state = p.AppState.AVG
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	var provider := Fixture.new()
	provider.entries = {
		"EyeAnime.csv": "#,101,0,0,\n#,102,0,0,\n".to_utf8_buffer(),
		"FeaAnime.csv": "#,101,0,0,\n#,102,0,0,\n".to_utf8_buffer(),
	}
	p.vfs.mount_provider("EvCG", provider)
	var cache := p.surface_renderer._surface_cache
	cache["EvCG/srchr101"] = UrgalSurface.new(2, 2, BODY_OLD)
	cache["EvCG/srchr102"] = UrgalSurface.new(2, 2, BODY_NEW)
	cache["EvCG/sreye101.png"] = _tiles(EYE_OLD)
	cache["EvCG/sreye102.png"] = _tiles(EYE_NEW)
	cache["EvCG/srfea101.png"] = _tiles(FEA_OLD)
	cache["EvCG/srfea102.png"] = _tiles(FEA_NEW)
	_entry_and_clock(p)
	_directions(p)
	_noop_and_skip(p)
	_clipped_rgb()
	_clock_and_retained(p)
	_ctrl_after_cut(p)
	_bank_order(p)
	_next_dispatch_barriers(p)
	_codec_fallback()
	_scene_replacement()
	p.free()
	print("AVG actor-only Stage: %d failures" % failures)
	quit(1 if failures else 0)
