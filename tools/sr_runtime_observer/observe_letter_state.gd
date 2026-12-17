extends SceneTree

## Private hosted projection of fixed route states. Runs the normal player
## scene and never synthesizes input, changes timing, or dumps text/pixels.
const MAIN = preload("res://scenes/main.tscn")
const IMAGE_HASH := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const SCRIPT_CRC := 0x306b85e3
const TARGET := Vector2i(370, 270)
const CURSORS := [134, 174, 210, 230]
const ROOM_NOVEL_WAITS := [484, 504, 536, 556, 596, 626, 648, 668, 688, 718]
const ROOM_WAIT := [790, 812, 834, 856, 868, 890, 912, 934, 956]
const ACTOR_ROUTE_WAITS := [956, 994, 1016, 1028, 1040, 1052, 1064, 1112, 1162]
const ACTOR_ROUTE_TIMERS := [972, 1072]
## a01_actor_motion_v2, exact authored TEXT/TIMER calendar after dispatch.
const ACTOR_V2_MINUTE := {956:5, 972:5, 994:5, 1016:5, 1028:5,
	1040:6, 1052:6, 1064:6, 1072:6, 1112:6, 1162:6}
const ROOM_ERASE := {538:536, 544:536, 546:536, 552:536, 554:536,
	650:648, 656:648, 658:648, 664:648, 666:648}
var output := ""
var last := ""
var p: KogadoHyMainPlayer
var prefix := ""
var clear_pair_nonce := ""
var room_projection := false
var env12_projection := false
var actor_projection := false
var actor_tail_projection := false
var natural_actor_projection := false
var sequence := 0
var last_write_ms := 0


func _initialize() -> void:
	output = OS.get_environment("SR_OPENING_LETTER_STATE_FILE")
	clear_pair_nonce = OS.get_environment("SR_OPENING_CLEAR_PAIR_NONCE")
	var room_opt := OS.get_environment("SR_OPENING_PORT_ROOM_STATE")
	room_projection = room_opt == "1"
	if not room_opt.is_empty() and (not room_projection or clear_pair_nonce.is_empty()):
		quit(2)
		return
	if not clear_pair_nonce.is_empty() and (clear_pair_nonce.length() != 32 or not clear_pair_nonce.is_valid_hex_number()):
		quit(2)
		return
	if room_projection:
		for digit in clear_pair_nonce:
			if not "0123456789abcdef".contains(digit):
				quit(2)
				return
	var env12_opt := OS.get_environment("SR_OPENING_PORT_ENV12_STATE")
	env12_projection = env12_opt == "1"
	if not env12_opt.is_empty() and (not env12_projection or not room_projection
			or AudioServer.get_driver_name() != "PulseAudio"):
		quit(2)
		return
	var actor_opt := OS.get_environment("SR_OPENING_PORT_ACTOR_STATE")
	actor_projection = actor_opt == "1"
	if not actor_opt.is_empty() and (not actor_projection or not room_projection or env12_projection):
		quit(2)
		return
	var tail_opt := OS.get_environment("SR_OPENING_PORT_ACTOR_TAIL_STATE")
	actor_tail_projection = tail_opt == "1"
	if not tail_opt.is_empty() and (not actor_tail_projection or not actor_projection):
		quit(2)
		return
	var natural_actor_opt := OS.get_environment("SR_OPENING_PORT_NATURAL_ACTOR_STATE")
	natural_actor_projection = natural_actor_opt == "1"
	if not natural_actor_opt.is_empty() and (not natural_actor_projection or not actor_projection
			or actor_tail_projection or AudioServer.get_driver_name() != "Dummy"):
		quit(2)
		return
	if not output.is_absolute_path() or output.get_file() != "letter-state" or FileAccess.file_exists(output):
		quit(2)
		return
	call_deferred("_begin")


func _begin() -> void:
	if change_scene_to_packed(MAIN) != OK:
		quit(2)
		return
	await scene_changed
	p = current_scene as KogadoHyMainPlayer
	if p == null:
		quit(2)
		return
	# Sample after the normal scene submits this frame; don't claim the
	# separate X server has already committed the same pixels.
	RenderingServer.frame_post_draw.connect(_observe)


func _write(value: String) -> void:
	var now := Time.get_ticks_msec()
	if value == last and (clear_pair_nonce.is_empty() or value == "other" or now - last_write_ms < 40):
		return
	var encoded := value
	if not clear_pair_nonce.is_empty():
		sequence += 1
		encoded = "%s %d %s" % [clear_pair_nonce, sequence, value]
	var tmp := output + ".next"
	var sink := FileAccess.open(tmp, FileAccess.WRITE)
	if sink == null:
		quit(2)
		return
	sink.store_string(encoded)
	var status := sink.get_error()
	sink.close()
	if status != OK or DirAccess.rename_absolute(tmp, output) != OK:
		quit(2)
		return
	last = value
	last_write_ms = now


func _observe() -> void:
	var vm := p.engine.vm
	if vm == null or p.app_state != p.AppState.AVG or vm.script_id != 1 or vm.script_checksum != SCRIPT_CRC \
			or p.avg_skip_mode or p.avg_auto_mode:
		_write("other")
		return
	var clear_pair := not clear_pair_nonce.is_empty()
	if clear_pair and (p.config_state.fps_mode != 0 or p.config_state.text_speed != 100
			or vm.authored_image_sha.hex_encode() != IMAGE_HASH):
		_write("other")
		return
	if actor_projection and (vm.pc in ACTOR_ROUTE_WAITS or vm.pc in ACTOR_ROUTE_TIMERS \
			or (actor_tail_projection and vm.pc == 1184)):
		_write(_actor_route(vm))
		return
	if env12_projection and vm.pc == 972:
		_write("env12 timer" if not vm.waiting_click and vm.pause_phase == vm.Pause.TIMER
				and vm.wait_timer_ms > 0 and _env12_state(vm, true) else "other")
		return
	if room_projection and not vm.halted and not vm.waiting_click:
		if vm.novel_mode and vm.text_speed == 60 and vm.pause_phase == vm.Pause.NONE and ROOM_ERASE.has(vm.pc):
			_write("erase %d" % ROOM_ERASE[vm.pc])
			return
		if vm.pc == 698 and vm.novel_mode and vm.text_speed == 60 and vm.pause_phase == vm.Pause.TIMER and vm.wait_timer_ms > 0:
			_write("timer 698")
			return
		if vm.pc == 720 and vm.novel_mode and not vm.revealing_text:
			_write("room 720")
			return
		if not vm.novel_mode and not vm.message_visible and not vm.revealing_text:
			if (vm.pc == 736 or (vm.pc == 758 and vm.active_bg == 1260)) and vm.pause_phase == vm.Pause.TIMER and vm.wait_timer_ms > 0:
				_write("room %d" % vm.pc)
				return
			if vm.pc == 750 and vm.active_bg == 1260:
				_write("room 750")
				return
	if clear_pair and vm.pc in [446, 452, 454, 460, 462] and vm.novel_mode and not vm.waiting_click \
			and vm.text_speed == 60 and vm.pause_phase == vm.Pause.NONE and vm.message_buffer.length() <= 55:
		_write("clear")
		return
	var candidate_wait: bool = vm.pc in CURSORS or (clear_pair and vm.pc in [272, 302, 322, 342, 372, 402, 424, 444]) \
			or (room_projection and (vm.pc in ROOM_NOVEL_WAITS or vm.pc in ROOM_WAIT)) or (env12_projection and vm.pc == 994)
	if candidate_wait and vm.waiting_click and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE \
			and p.avg_visible_chars == vm.message_buffer.length():
		if vm.authored_image_sha.hex_encode() != IMAGE_HASH:
			_write("other")
			return
		var panels := p.surface_renderer._avg_panels()
		var tree := panels.tree
		if room_projection and (not panels.authored or vm.halted):
			_write("other")
			return
		if room_projection and (vm.pc in ROOM_WAIT or (env12_projection and vm.pc == 994)):
			if not vm.halted and not vm.novel_mode and vm.message_visible and vm.active_bg == 1260 \
					and vm.text_speed == 200 and panels.authored and tree.visible("MesWin") and tree.visible("MesWait") \
					and not tree.visible("NovelWin") and not tree.visible("NovelWait") \
					and tree.rect("MesWin") == Rect2i(50, 322, 545, 124) \
					and tree.rect("MesWait") == Rect2i(612, 452, 20, 20) \
					and p.surface_renderer.hit_test_avg(TARGET, p.build_avg_render_state()).get("type") == "advance":
				if env12_projection and vm.pc in [956,994] and not _env12_state(vm, vm.pc == 994):
					_write("other")
				elif env12_projection and vm.pc in [956,994]:
					_write("env12 pre" if vm.pc == 956 else "env12 final")
				elif natural_actor_projection and vm.pc == 790:
					_write("actor room 790")
				else:
					_write("ordinary %d" % vm.pc)
			else:
				_write("other")
			return
		if vm.pc == 174:
			if not vm.novel_mode and vm.message_visible and vm.active_bg == 1585 \
					and tree.visible("MesWin") and tree.visible("MesWait") and not tree.visible("NovelWait") \
					and tree.rect("MesWin") == Rect2i(50, 322, 545, 124) \
					and p.surface_renderer.hit_test_avg(TARGET, p.build_avg_render_state()).get("type") == "advance":
				_write("interlude")
			else:
				_write("other")
			return
		var book := tree.rect("NovelWait")
		if not vm.novel_mode or not tree.visible("NovelWait") or book.size != Vector2i(20, 20) \
				or p.surface_renderer.hit_test_avg(TARGET, p.build_avg_render_state()).get("type") != "advance":
			_write("other")
			return
		if vm.pc == 230 or (clear_pair and vm.pc == 444):
			if vm.text_speed != 60 or p.config_state.text_speed != 100:
				_write("other")
				return
			prefix = vm.message_buffer
		_write("wait %d %d %d" % [vm.pc, book.position.x, book.position.y])
		return
	if not clear_pair and vm.pc == 250 and vm.novel_mode and vm.revealing_text and not vm.waiting_click and not prefix.is_empty() \
			and vm.message_buffer.begins_with(prefix) and p.audio_mgr.last_voice_id == 1004:
		var start := vm.message_buffer.length() - 25
		# Exactly the two authored newline cells precede the new 25-cell text.
		if start == prefix.length() + 2:
			var visible := int(p.avg_visible_chars) - start
			if visible >= 0:
				_write("reveal %d" % mini(visible, 2))
				return
	_write("other")

## No PCM, timeline or names leave this read-only projection.
func _env12_state(vm: SR01ScriptVM, selected: bool) -> bool:
	var cfg := p.config_state
	var audio := p.audio_mgr
	if vm.halted or vm.novel_mode or vm.active_bg != 1260 or vm.text_speed != 200 \
			or cfg.bgm_vol != 0 or cfg.voice_vol != 0 or cfg.rear_vol != 0 or cfg.se_vol != 100 \
			or vm.env_volume_pct != 100 or vm.pending_env_pair != Vector2i.ZERO \
			or audio._env_target != 100 or vm.event_log.size() > 256:
		return false
	var dispatches := 0
	for entry in vm.event_log:
		if entry.get("op") == "ENV_PLAY":
			if entry.get("id") != 12 or entry.get("flag") != false:
				return false
			dispatches += 1
	if not selected:
		return dispatches == 0 and vm.active_env_id != 12 and audio.last_env_id != 12
	var host := audio.env_player
	if host == null or not host.playing or not host.stream is AudioStreamWAV:
		return false
	var wav := host.stream as AudioStreamWAV
	return dispatches == 1 and vm.active_env_id == 12 and vm.active_env_pair == Vector2i.ZERO \
			and audio.last_env_id == 12 and audio.env_placement.raw == Vector2i.ZERO \
			and audio._env_gain == 100 and is_zero_approx(host.volume_db) \
			and wav.loop_mode == AudioStreamWAV.LOOP_FORWARD

## Fixed port-only story projection. A01 crosses 18:05 to 18:06 at the
## exact authored PC boundary (before 1040), not on host wall time.
## Original endpoint and both optical acquisitions remain independent.
func _actor_route(vm: SR01ScriptVM) -> String:
	var tail := actor_tail_projection and vm.pc == 1184
	if vm.halted or vm.novel_mode or vm.waiting_stage or vm.visibility_yield \
			or vm.active_bg != 1260 or vm.place_id != 2 or vm.text_speed != 200 \
			or vm.date_month != 11 or vm.date_day != 27 or vm.time_hour != 18 \
			or vm.time_minute != (6 if tail else int(ACTOR_V2_MINUTE.get(vm.pc, -1))) \
			or p.config_state.effect_mode != 0 or p.avg_menu_open or p._page_wipe.active():
		return "other"
	var r := p.surface_renderer
	var stage := p._last_committed_stage_state
	var chars := [-1, 90, -1] if vm.pc == 1162 or tail else [-1, -1, -1]
	if vm.active_chars != chars or stage.get("chars", []) != chars or stage.get("bg_id", -1) != 1260 \
			or stage.get("stage_asset", -1) != 265 or not stage.get("masked_window_rain", false) \
			or r.is_transition_active() or r.stage_actors.motion_active():
		return "other"
	if vm.pc == 956 or vm.pc == 972 or vm.pc == 994:
		# Selection ledger, not PCM, monitor controls or even audio driver.
		if not _actor_route_env(vm, vm.pc != 956):
			return "other"
	elif vm.pc < 1112 and vm.active_env_id != 12:
		return "other"
	elif vm.pc >= 1112 and vm.active_env_id >= 0:
		return "other"
	if vm.pc in ACTOR_ROUTE_TIMERS:
		if vm.waiting_click or vm.revealing_text or vm.pause_phase != vm.Pause.TIMER \
				or vm.pause_ticks < 0 or vm.pause_ticks > (60 if vm.pc == 972 else 45):
			return "other"
		return "actor env timer" if vm.pc == 972 else "actor timer %d" % vm.pause_ticks
	if not vm.waiting_click or vm.revealing_text or vm.pause_phase != vm.Pause.NONE \
			or not vm.message_visible or p.avg_visible_chars != vm.message_buffer.length():
		return "other"
	var panels := r._avg_panels()
	var tree := panels.tree
	if not panels.authored or not tree.visible("MesWin") or not tree.visible("MesWait") \
			or tree.visible("NovelWin") or tree.visible("NovelWait") \
			or tree.rect("MesWin") != Rect2i(50, 322, 545, 124) \
			or tree.rect("MesWait") != Rect2i(612, 452, 20, 20) \
			or r.hit_test_avg(TARGET, p.build_avg_render_state()).get("type") != "advance":
		return "other"
	if vm.pc == 956:
		return "actor env pre"
	if vm.pc == 994:
		return "actor env final"
	# The endpoint's clock panel geometry is a coverage guard. Do not
	# require a loaded eye/feather or active rain mask; missing effects
	# in these known apertures are precisely what the optical arm tests.
	if vm.pc == 1162 or tail:
		if not tree.visible("TimeWin") or tree.rect("TimeWin") != Rect2i(559, 0, 81, 26) \
				or tree.rect("TimeSep") != Rect2i(594, 2, 11, 21):
			return "other"
		var body := r._resolve_char_surface(90)
		if body == null or body.get_width() != 320 or body.get_height() != 480 \
				or r.StageActors.origin_for(1, Vector2i(320,480), 480) != Vector2i(160,0):
			return "other"
	return "actor tail wait 1184" if tail else "actor wait %d" % vm.pc


func _actor_route_env(vm: SR01ScriptVM, selected: bool) -> bool:
	if vm.event_log.size() > 256 or vm.pending_env_pair != Vector2i.ZERO:
		return false
	var dispatches := 0
	for entry in vm.event_log:
		if entry.get("op") == "ENV_PLAY":
			if entry.get("id") != 12 or entry.get("flag") != false:
				return false
			dispatches += 1
	return (dispatches == 1 and vm.active_env_id == 12 and vm.active_env_pair == Vector2i.ZERO) \
		if selected else dispatches == 0 and vm.active_env_id != 12
