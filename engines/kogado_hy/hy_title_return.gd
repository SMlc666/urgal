extends RefCounted

## Supervisor-owned presentation. A submitted route freezes the last published
## screen, even if its old modal now closes. The three surfaces do not alias.
enum Phase { ARRIVING, WAITING, REVEALING }
const HZ := 30.0
const FADE_TICKS := 32
const FULL := Rect2i(0, 0, 640, 480)

# Opt-in witness of the existing Noise endpoint before the player unlocks
# Title. No extra submission, new frame source, or inference from elapsed time.
signal terminal_title_submitted(sequence: int)

var _phase := Phase.ARRIVING
var _phase_time := 0.0
var _wait: HyTitleProfile.WaitPage
var _rule_path := ""
var _rule := PackedByteArray()
var _wait_pixels := PackedByteArray()
var _title_pixels := PackedByteArray()


func clear() -> void:
	_phase = Phase.ARRIVING
	_phase_time = 0.0
	_wait = null
	_rule_path = ""
	_rule.clear()
	_wait_pixels.clear()
	_title_pixels.clear()


func submit(host: KogadoHyMainPlayer) -> bool:
	var profile := host.engine.profile
	if profile == null:
		return false
	var path := profile.title_return_rule()
	if path.is_empty() or not host.vfs.exists(path):
		return false
	var page := profile.title_wait_page()
	if page == null or not page.bind_atlas(host.surface_renderer):
		return false
	_rule_path = path
	_wait = page
	page.capture_source(host.surface_renderer, host.engine.codec)
	host._prepare_title_state(host.AppState.TITLE_RETURN)
	# The outgoing frame is already visible. Do not synthesize an extra draw.
	return true


func _ticks() -> int:
	return clampi(floori(_phase_time * HZ + 0.000001), 0, FADE_TICKS)


func tick(host: KogadoHyMainPlayer, delta: float) -> void:
	delta = maxf(0.0, delta)
	match _phase:
		Phase.ARRIVING:
			# 41F8C0 type 0 closes on Wait0, including after a late frame.
			var advance := minf(delta, maxf(0.0, FADE_TICKS / HZ - _phase_time))
			_phase_time += advance
			if _wait.advance(advance):
				paint(host)
			if _ticks() == FADE_TICKS:
				_phase = Phase.WAITING
				_phase_time = 0.0
		Phase.WAITING:
			# 41F300 starts the heartbeat before Title assembly. Do not
			# impose a fixed loading time or paint the heartbeat over Title.
			if _wait.advance(delta):
				paint(host)
			var target := UrgalSurface.new(FULL.size.x, FULL.size.y, Color.BLACK)
			var mask := host.surface_renderer.load_surface(_rule_path)
			if (mask == null or not mask.is_valid() or mask.image.get_size() != FULL.size
					or not host.surface_renderer.paint_title_base_into(target)):
				# Do not substitute another selector or replay title cleanup.
				host._complete_title_return(false)
				return
			_wait_pixels = host.framebuffer.surface.image.get_data()
			_title_pixels = target.image.get_data()
			_rule = HyStageTransition.rule_mask_values(mask.image)
			host._start_title_bgm() # 41FE8F starts playback before the Noise reveal.
			_phase = Phase.REVEALING
			_phase_time = 0.0
		Phase.REVEALING:
			var prior := _ticks()
			_phase_time += delta
			var tick := _ticks()
			if tick != prior:
				paint(host)
			if tick == FADE_TICKS:
				host._complete_title_return(true)


func paint(host: KogadoHyMainPlayer) -> void:
	var fb := host.framebuffer
	var dst := fb.surface
	var terminal := false
	var before := fb.perf_submit_sequence
	if _phase == Phase.REVEALING:
		# Supervisor selector 29 resolves to 0x0e (41F811→41F847);
		# 411E8B[14]→412488 uses the same 4116AC elemental blend.
		# Reuse solely that operation, not the script Stage selector map.
		var tick := _ticks()
		var pixels := HyStageTransition.blend_rule_rgba(_wait_pixels, _title_pixels,
			_rule, tick, 14, host.surface_renderer.blend_codec)
		dst.image.set_data(FULL.size.x, FULL.size.y, false, Image.FORMAT_RGBA8, pixels)
		terminal = tick == FADE_TICKS and terminal_title_submitted.has_connections() and pixels == _title_pixels
	else:
		_wait.paint(dst)
	fb.present()
	if terminal and fb.perf_submit_sequence == before + 1:
		terminal_title_submitted.emit(fb.perf_submit_sequence)
