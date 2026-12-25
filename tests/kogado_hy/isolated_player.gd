extends RefCounted

const Extras := preload("res://tests/kogado_hy/fixture_extra_forms.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

const A01_SCRIPT_PAK := "30eee69612687ca0a649660f2ed9521bc682fce2c156c97c380b2784ae945871"
const A01_IMAGE := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"


## Test-only. Configure before adding the node: _ready can boot from KOGADO_SR_DIR.
static func attach(root: Window, player: KogadoHyMainPlayer) -> bool:
	var profile := DirAccess.create_temp("urgal-hy-test")
	if profile == null:
		push_error("Cannot create an isolated Hy test profile")
		return false
	# Keep the auto-deleting directory alive for precisely this player's lifetime.
	player.set_meta("_test_profile", profile)
	player._ensure_initialized()
	# Explicit synthetic authoring for tests that drive a player without
	# booting installed assets. Actual boot overwrites these form bindings.
	player.surface_renderer.set_title_form(Forms.title())
	player.extra_ui_renderer.bind_forms(Extras.get_form)
	player.musicu_renderer.set_musicu_form(Forms.musicu())
	player.system_ui_renderer.set_subwin_form(Forms.subwin())
	player.system_ui_renderer.set_config_form(Forms.config())
	player.vfs.mount_provider("SR", Forms.SaveArt.new(), -100)
	player.system_ui_renderer.set_save_form(Forms.save())
	player.saves.configure("symphonic_rain", profile.get_current_dir())
	root.add_child(player)
	return true


## Legacy smoke clients and the generated regression use the actual framebuffer
## path; do not add production-only helpers for asset probes or alternate painters.
static func smoke_authored_render(renderer: HySurfaceRenderer, extra: HyExtraUiRenderer,
		profile: HyTitleProfile) -> bool:
	for asset in ["SR/TitleBack", "SR/TitleStart", "EvBG/srbg010", "SR/MesBack", "SR/MesFrame", "SR/MusicScreen"]:
		if renderer.load_surface(asset) == null:
			return false
	var effect := profile.stage_transition(26)
	if effect.paint != HyStageTransition.Paint.RULE or effect.mask_path != "SR/FadeMask14_Windmill" \
			or renderer.stage_effect_for_presentation(effect) != effect:
		return false
	renderer.set_transition_progress(1.0)
	var stage := {"bg_entry": "srbg010", "mes_visible": true, "message": "", "waiting_click": true}
	if not renderer.render_title_screen("start") or not renderer.render_avg_frame(stage) \
			or not extra.render_music_sel(0, false, false, false):
		return false
	stage.mes_visible = false
	renderer.snapshot_stage_for_effect({"bg_id": -2, "mes_visible": false}, effect)
	if not renderer.is_transition_active() or not renderer.render_avg_frame(stage):
		return false
	renderer.set_transition_progress(0.5)
	if not renderer.render_avg_frame(stage):
		return false
	renderer.set_transition_progress(1.0)
	return not renderer.is_transition_active() and renderer.render_avg_frame(stage)


static func smoke_stage_rain(renderer: HySurfaceRenderer, bg_entry: String) -> bool:
	var art := renderer.load_surface("EvBG/" + bg_entry)
	if art == null:
		return false
	renderer.set_transition_progress(1.0)
	var stage := {"bg_entry": bg_entry, "mes_visible": false}
	if not renderer.render_avg_frame(stage) or renderer._last_bg_surface != art:
		return false
	# Exercise the VM's actual intensity-to-tier and RainOn opcodes. The
	# compositor consumes tier 2, not the raw intensity as a particle count.
	var weather := SR01ScriptVM.new()
	weather.code = PackedByteArray([1, 0, 100, 0, 0, 0, 0x91, 0, 0x6a, 0])
	if weather.run_steps(3, false, false) != 3 or not weather.rain_active or weather.rain_level != 2 \
			or HyRainEffect.get_drop_count(weather.rain_level) != 38:
		return false
	stage.rain_active = weather.rain_active
	stage.rain_level = weather.rain_level
	return renderer.render_avg_frame(stage)


## Deliver each 30 Hz MenuWin phase separately, not an elapsed-time batch.
static func deliver_menu_phases(player: KogadoHyMainPlayer, count: int = 13) -> void:
	for _phase in range(count):
		player._process(1.0 / 30.0)


## Real Start input, unlike programmatic start_side(), presents a Wait
## page, initializes the script, and only then fades into the AVG panel.
static func advance_title_entry(player: KogadoHyMainPlayer) -> bool:
	if player.app_state != player.AppState.TITLE_ENTRY:
		return false
	player._process(32.0 / 30.0)
	player._process(0.0)
	player._process(31.0 / 30.0)
	if player.app_state != player.AppState.TITLE_ENTRY or player.engine.vm.waiting_stage != (player._entry._prepared_vm == player.engine.vm):
		return false
	player._process(1.0 / 30.0)
	return player.app_state == player.AppState.AVG


## Wait for the bounded two-phase title return in tests that need the next page.
static func finish_title_return(player: KogadoHyMainPlayer) -> bool:
	if player.app_state == player.AppState.TITLE_RETURN:
		player._process(32.0 / 30.0)
		player._process(0.0)
		player._process(32.0 / 30.0)
	return player.app_state == player.AppState.TITLE


## Advance only the measured scr0001 intro. Check both sides of each timer;
## no VM field is mutated and a direct jump to the letter must fail.
static func advance_a01_intro(player: KogadoHyMainPlayer) -> bool:
	var vm := player.engine.vm
	for barrier in [[0x40, 2360, 5000], [0x56, 1585, 3000]]:
		# Fade and timer are separate controller phases. The PUSH and
		# WAIT must remain unexecuted until the last uniform-blend tick.
		if vm.pc != barrier[0] - 8 or vm.active_bg != barrier[1] or vm.wait_timer_ms != 0 or not vm.waiting_stage:
			return false
		player._process(31.0 / 30.0)
		if vm.pc != barrier[0] - 8 or vm.wait_timer_ms != 0 or not vm.waiting_stage:
			return false
		player._process(1.0 / 30.0)
		# Terminal draw, Stage release and the timer opcode are separate
		# deliveries. A zero-delta pass cannot stand in for either tick.
		if (player.surface_renderer.is_transition_active() or not vm.waiting_stage
				or vm.pc != barrier[0] - 8 or vm.wait_timer_ms != 0):
			return false
		player._process(0.0)
		if not vm.waiting_stage or vm.pc != barrier[0] - 8 or vm.wait_timer_ms != 0:
			return false
		player._process(1.0 / 30.0)
		if (vm.waiting_stage or vm.pause_phase != vm.Pause.RELEASED
				or vm.pc != barrier[0] - 8 or vm.wait_timer_ms != 0):
			return false
		player._process(0.0)
		if vm.pause_phase != vm.Pause.RELEASED or vm.pc != barrier[0] - 8 or vm.wait_timer_ms != 0:
			return false
		player._process(1.0 / 30.0)
		if vm.script_id != 1 or vm.pc != barrier[0] or vm.active_bg != barrier[1] \
				or vm.wait_timer_ms != barrier[2] or not vm.dialogue_log.is_empty() or vm.novel_mode:
			return false
		player._process((float(barrier[2]) - 1.0) / 1000.0)
		if vm.wait_timer_ms != 1 or vm.pc != barrier[0] or not vm.dialogue_log.is_empty():
			return false
		player._process(0.001)
		if vm.pc != barrier[0] or vm.pause_ticks != 0 or vm.pause_phase != vm.Pause.TIMER:
			return false
		player._process(1.0 / 30)
		if vm.pc != barrier[0] or vm.pause_phase != vm.Pause.RELEASED:
			return false
		player._process(1.0 / 30)
	# The authored hidden 0x46 changes mode at PC 94 without drawing.
	# Only the next positive delivery can enter the Novel reveal.
	if vm.pc != 94 or not vm.novel_mode or vm.pause_phase != vm.Pause.RELEASED \
			or not vm.dialogue_log.is_empty():
		return false
	player._process(0.0)
	if vm.pc != 94 or vm.pause_phase != vm.Pause.RELEASED:
		return false
	player._process(1.0 / 30.0)
	var prefix := vm.message_buffer
	for step in range(6):
		if vm.pause_phase != vm.Pause.NOVEL_IN or player.build_avg_render_state().novel_step != step \
				or not vm.dialogue_log.is_empty() or vm.message_buffer != prefix:
			return false
		player._process(1.0 / 30)
	if vm.pause_phase != vm.Pause.RELEASED or not vm.dialogue_log.is_empty():
		return false
	player._process(1.0 / 30)
	return vm.pc == 0x84 and vm.revealing_text and vm.novel_mode and vm.dialogue_log.size() == 1


## Complete this authored line without allowing one host delivery to also
## dispatch its 0x49 wait. This models an already completed typewriter, not
## the natural time-to-first-glyph measurement.
static func advance_a01_first_wait(player: KogadoHyMainPlayer) -> bool:
	var vm := player.engine.vm
	if vm == null or vm.pc != 0x84 or not vm.revealing_text or not vm.dispatch_override:
		return false
	player._process(10.0)
	if (vm.pc != 0x84 or vm.pause_phase != vm.Pause.RELEASED or not vm.dispatch_override
			or vm.waiting_click or int(player.avg_visible_chars) != vm.message_buffer.length()):
		return false
	player._process(0.0)
	if vm.pc != 0x84 or vm.waiting_click:
		return false
	player._process(1.0 / 30.0)
	return vm.pc == 0x86 and vm.waiting_click and not vm.revealing_text and not vm.dispatch_override


## One user confirmation starts the native 0x46 mode switch. Complete its
## terminal paint/release before expecting the next authored text instruction.
static func advance_a01_second_line(player: KogadoHyMainPlayer) -> bool:
	var vm := player.engine.vm
	if vm == null or vm.pc != 0x86 or not vm.waiting_click:
		return false
	var lines := vm.dialogue_log.size()
	player.advance_or_confirm()
	if vm.pc != 0x8e or vm.pause_phase != vm.Pause.MODE_SWITCH or vm.novel_mode or vm.waiting_click:
		return false
	for _tick in range(5):
		player._process(1.0 / 30.0)
		if vm.pc != 0x8e or vm.pause_phase != vm.Pause.MODE_SWITCH or vm.dialogue_log.size() != lines:
			return false
	player._process(1.0 / 30.0)
	if vm.pc != 0x8e or vm.pause_phase != vm.Pause.MODE_SWITCH_RELEASED or vm.dialogue_log.size() != lines:
		return false
	player._process(0.0)
	if vm.pc != 0x8e or vm.pause_phase != vm.Pause.MODE_SWITCH_RELEASED:
		return false
	player._process(1.0 / 30.0)
	return vm.pc == 0xac and vm.dialogue_log.size() == lines + 1 and vm.revealing_text and not vm.waiting_click


## Hosted a01 stops at the opening movie even during automated script runs.
## Require a decoded frame and a blocked VM, then skip via ordinary user input.
static func skip_a01_movie(player: KogadoHyMainPlayer) -> bool:
	var vm := player.engine.vm
	var movie_pc := vm.pc
	if vm.script_id != 1 or movie_pc != 2472 or vm.waiting_media != SR01ScriptVM.Media.OPENING \
			or player.app_state != player.AppState.OPENING or not player.opening_mpeg_active \
			or player.opening_frames_decoded < 1 or vm.run_steps(1, true) != 0 or vm.pc != movie_pc:
		return false
	var click := InputEventMouseButton.new()
	click.position = player.framebuffer.get_global_rect().get_center()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	player.get_viewport().push_input(click, true)
	var resumed := vm.pc
	click.pressed = false
	player.get_viewport().push_input(click, true)
	return player.app_state == player.AppState.AVG and player.engine.vm == vm \
		and vm.waiting_media == SR01ScriptVM.Media.NONE and not player.opening_mpeg_active \
		and resumed > movie_pc and vm.pc == resumed and vm.wait_timer_ms == 2000


## VM-only traces have no movie host. Only the first instruction needs
## analysis-mode advancement. Resume strict stepping up to the authored wait.
static func advance_unhosted_a01_movie(vm: SR01ScriptVM) -> bool:
	return vm.script_id == 1 and vm.pc == 2472 and vm.waiting_media == SR01ScriptVM.Media.OPENING \
		and not vm.step() and vm.pc == 2472 and vm.run_steps(1, true, false) == 1 \
		and vm.waiting_media == SR01ScriptVM.Media.NONE and vm.run_steps(16, false, false) == 9 \
		and vm.pc == 2508 and vm.wait_timer_ms == 2000


static func authored_click(player: KogadoHyMainPlayer, logical: Vector2) -> void:
	var rect := player.framebuffer.get_global_rect()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = rect.position + logical * rect.size / Vector2(640, 480)
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		player.get_viewport().push_input(event, true)


static func authored_key(player: KogadoHyMainPlayer, code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.location = KEY_LOCATION_LEFT if code == KEY_CTRL else KEY_LOCATION_UNSPECIFIED
	event.pressed = pressed
	player.get_viewport().push_input(event, true)


## One authored Title→A01 room entry shared by the calendar and Skip checks.
## Optional observer samples VM state before each delivery and may refuse it.
static func advance_a01_room_wait(player: KogadoHyMainPlayer, observe := Callable()) -> Vector2i:
	authored_click(player, player.surface_renderer.title_rect("start").get_center())
	for _tick in range(300):
		if player.app_state == player.AppState.AVG:
			break
		player._process(1.0 / 30.0)
	var confirms := 0
	for tick in range(12000):
		var vm := player.engine.vm
		if player.app_state != player.AppState.AVG or vm == null or vm.script_id != 1 or vm.pc > 1162:
			break
		if observe.is_valid() and not observe.call(vm):
			break
		if vm.waiting_click and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE:
			if vm.pc == 1162:
				return Vector2i(confirms, tick)
			authored_key(player, KEY_ENTER, true)
			authored_key(player, KEY_ENTER, false)
			confirms += 1
		player._process(1.0 / 30.0)
		if tick % 10 == 0:
			await player.get_tree().process_frame
	return Vector2i(-1, -1)
