extends RefCounted

## Optional local wall span for the successful Wait preparation, not CPU time.
signal wait_preparation_spanned(begin_us: int, end_us: int)

## Only a submitted route enters this controller. Painting an already
## presented frame never advances preparation or dispatches VM instructions.
enum Phase { ARRIVING, PREPARING, DEPARTING }
var _phase := Phase.ARRIVING
var _page: HyTitleProfile.WaitPage
var _target := ""
var _script_file := ""
var _prepared_vm: SR01ScriptVM


func clear() -> void:
	_page = null
	_target = ""
	_script_file = ""
	_phase = Phase.ARRIVING
	_prepared_vm = null


func cancel(host: KogadoHyMainPlayer) -> void:
	if _prepared_vm != null:
		host.audio_mgr.stop_rain()
	clear()


func submit(host: KogadoHyMainPlayer, side: String) -> bool:
	var profile := host.engine.profile
	var page := profile.title_wait_page() if profile != null else null
	if page == null:
		return host.start_side(side)
	if not profile.is_side_unlocked(side, host.system_data.sys_global_flags):
		return false
	var target := profile.get_side_entry_scene(side)
	if target.is_empty():
		return false
	if not page.bind_atlas(host.surface_renderer):
		return host.start_side(side)
	_page = page
	_target = target
	host.app_state = host.AppState.TITLE_ENTRY
	# leave_screen has removed the software cursor. Capture the actual page
	# (including SideWin if it was visible) before clearing modal state.
	page.capture_source(host.surface_renderer, host.engine.codec)
	host.title_modal = ""
	# 4206FA..4206FF requests a fade; retire the other old sources
	# without dropping the outgoing BGM slot.
	var title_owned := host.audio_mgr.owns_title_bgm()
	host.audio_mgr.stop_title_bgm(true)
	host.audio_mgr.stop_all(title_owned)
	paint(host)
	return true


func paint(host: KogadoHyMainPlayer) -> void:
	_page.paint(host.framebuffer.surface)
	host.framebuffer.present()


func tick(host: KogadoHyMainPlayer, delta: float) -> void:
	if _prepared_vm != null and host.engine.vm != _prepared_vm:
		host.enter_title()
		return
	if _phase == Phase.PREPARING:
		# Wait keeps the display and input while a proven cold prefix prepares.
		if _page.advance(delta):
			paint(host)
		var preparation_begin := Time.get_ticks_usec() if wait_preparation_spanned.has_connections() else -1
		var loaded := host.engine.load_scene(_target)
		if loaded.is_empty():
			host.enter_title()
			return
		_script_file = String(loaded.get("script_file", _target))
		if host._can_prepare_cold_wait_prefix():
			if not host._prepare_cold_wait_prefix(_script_file):
				host.enter_title()
				return
			_prepared_vm = host.engine.vm
		_page.depart(host.framebuffer.surface)
		_phase = Phase.DEPARTING
		if preparation_begin >= 0:
			wait_preparation_spanned.emit(preparation_begin, Time.get_ticks_usec())
		return
	if _page.advance(delta):
		paint(host)
	if _page.fading():
		return
	if _phase == Phase.ARRIVING:
		_phase = Phase.PREPARING
	elif _prepared_vm != null:
		# Consume ownership before the screen setter cancels an unconsumed entry.
		_prepared_vm = null
		host._promote_prepared_cold_wait_prefix()
	else:
		host._activate_scene(_script_file, PackedStringArray(), PackedStringArray(), true)
