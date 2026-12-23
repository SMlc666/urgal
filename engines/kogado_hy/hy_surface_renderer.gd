class_name HySurfaceRenderer
extends RefCounted

## 100% Original-Faithful 640x480 Pixel Surface Renderer for Kogado Hy / Symphonic Rain.
## ZERO Godot Control game UI widgets: renders TTitleMenu, TStageUnit (with live
## FadeMask00..16 rule-wipe transitions & Sreffect rain overlay), and TSubWinUnit
## strictly from original SR.pak / EvBG.pak / EvCG.pak bitmaps at verbatim SR.exe DFM
## pixel coordinates, with HyBitmapFont software glyph rasterization and exact hit-testing.

## Opt-in proof of this exact AVG CPU texture submission, not GPU presentation.
signal avg_cpu_submitted(projection: int, state: Dictionary)

const WIDTH := HyOriginalLayout.SCREEN_W
const HEIGHT := HyOriginalLayout.SCREEN_H

const SubWin := preload("profiles/sr_subwin.gd")
const StageActors := preload("hy_stage_actors.gd")
const TitlePanels := preload("profiles/sr_title_panels.gd")
# 00433840: 8 slide-in ticks, 60 hold ticks, 8 slide-out ticks.
# Switching states consumes a separate dispatch after each countdown.
const PLACE_HIDE_TICK := 8 + 1 + 60 + 1 + 8 + 1

var vfs: UrgalVFS = null
var framebuffer: UrgalFramebuffer = null
var font: HyBitmapFont = null
var _surface_cache: Dictionary = {} # virtual_path -> UrgalSurface
var _subwin: SubWin
var _title_layers := {}
var _unbound_title := TitlePanels.new()
var _dfm_title_root := {}
var _invalid_title_layers := {}
var _map_exit: TitlePanels
var title_music_visible := true
var _title_cursor_pos := Vector2i(-1, -1)
var _title_under_cursor: Image
var rain_effect: HyRainEffect = HyRainEffect.new()
var _last_rain_time: float = -1.0
var _last_bg_surface: UrgalSurface = null
var _stage_base_source: Image = null
var _stage_base_color: Image = null
var stage_actors := StageActors.new()
var _window_weather: HyRainEffect
var _window_weather_asset := -1
var _window_weather_source: Image
var _window_weather_mask: Image
var _window_weather_bounds := Rect2i()
var _window_weather_unmasked := false
var _window_weather_unmasked_ink := false
var _window_weather_fraction := 0.0

# Live stage transition state, resolved by the title profile.
var _prev_stage_surface: UrgalSurface = null
var _next_stage_surface: UrgalSurface = null
var blend_codec: Object:
	set(value):
		blend_codec = value
		if framebuffer != null and framebuffer.surface != null:
			framebuffer.surface.partial_alpha_codec = value
var _stage_effect: HyStageTransition
const StageHalo := preload("res://engines/kogado_hy/sr_halo_transition.gd")
const RetainedWeather := preload("hy_retained_window_weather.gd")
var _retained_weather: RetainedWeather
var _stage_water: HyStageWater
var _stage_halo: StageHalo
var _warned_missing_halo := false
var _stage_draw_phase := 0
var _stage_draw_last_tick := 0
var _stage_rule_source: Image
var _stage_rule_values := PackedByteArray()
var _missing_stage_rule_warnings := {}
var _warned_missing_water := false
var _transition_progress: float = 1.0


func _init() -> void:
	font = HyBitmapFont.new(HyOriginalLayout.MES_FONT_SIZE)


func configure(p_vfs: UrgalVFS, p_fb: UrgalFramebuffer) -> void:
	vfs = p_vfs
	_retained_weather = null
	if _stage_effect != null and _stage_effect.draw_stepped:
		set_transition_progress(1.0)
	_stage_halo = null
	_warned_missing_halo = false
	_stage_water = null
	_warned_missing_water = false
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(WIDTH, HEIGHT)
		framebuffer.surface.partial_alpha_codec = blend_codec


func clear_game_asset_cache() -> void:
	_surface_cache.clear()
	reset_stage_actor_assets()


func reset_stage_actor_assets() -> void:
	stage_actors.clear_assets()
	for key: String in _surface_cache.keys():
		if key.begins_with("EvCG/sreye") or key.begins_with("EvCG/srfea"):
			_surface_cache.erase(key)


func commit_stage_actors(chars: Array, move_mode: int = 0) -> void:
	stage_actors.commit(chars, vfs, load_surface, move_mode)


func has_cached_surface(virtual_path: String) -> bool:
	return _surface_cache.has(virtual_path)


func load_surface(virtual_path: String) -> UrgalSurface:
	if _surface_cache.has(virtual_path):
		return _surface_cache[virtual_path]
	if vfs == null:
		return null
	var raw := vfs.read_bytes(virtual_path)
	if raw.is_empty():
		return null
	var surf := UrgalSurface.from_bytes(raw)
	if surf != null and surf.is_valid():
		# Keep proof from the successfully decoded input, not its eventual
		# RGBA8 pixels. An opaque PNG can still allocate a native cover.
		if virtual_path.begins_with("EvBG/srbg"):
			var format := UrgalMediaDecoder.detect_format(raw)
			if format == "bmp" or format == "jpg":
				surf.set_meta(&"hy_has_no_weather_cover", true)
		_surface_cache[virtual_path] = surf
	return surf


func clear(color: Color = Color(0, 0, 0, 1)) -> void:
	if framebuffer != null and framebuffer.surface != null:
		framebuffer.surface.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), color)


func blit_sprite_block(surf: UrgalSurface, block_idx: int, num_blocks: int, dst_pos: Vector2i, alpha_255: int = 255) -> void:
	## Slices vertical spritesheet frame (THyRGBBtn NumBlock) and alpha-blends onto framebuffer.
	if framebuffer == null or framebuffer.surface == null or surf == null or not surf.is_valid():
		return
	var nb := maxi(1, num_blocks)
	var fh := int(surf.get_height() / nb)
	var idx := clampi(block_idx, 0, nb - 1)
	var src_rect := Rect2i(0, idx * fh, surf.get_width(), fh)
	framebuffer.surface.blit_alpha(surf, src_rect, dst_pos, alpha_255)


func get_sprite_block_rect(res_path: String, x: int, y: int, num_blocks: int) -> Rect2i:
	var surf := load_surface(res_path)
	if surf == null or not surf.is_valid():
		return Rect2i(x, y, 0, 0)
	var fh := int(surf.get_height() / maxi(1, num_blocks))
	return Rect2i(x, y, surf.get_width(), fh)


# =============================================================================
# 1. TTitleMenu (Exact SR.exe 0x20FD7C Layout + SideWin + ExitWin + Hit-Testing)
# =============================================================================

## Bind the title and its modals to Hy runtime coordinates. Delphi stores named
## components as siblings with a Parent property. Left/Top are design-time,
## while OffsetX/OffsetY compose along the runtime parent graph.
func set_title_form(form: Dictionary) -> void:
	cancel_title_press()
	_title_layers.clear()
	_dfm_title_root.clear()
	_invalid_title_layers.clear()
	for phase in ["", "side", "exit"]:
		var layer := TitlePanels.new()
		if form.get("class") == "TTitleMenu" and layer.bind(form, phase, load_surface, _blit_title_alpha):
			_title_layers[phase] = layer
			if phase == "":
				_dfm_title_root = layer.buttons
		elif not layer.tree.node(TitlePanels.PHASES[phase][0]).is_empty():
			# An authored but malformed modal must not acquire input.
			_invalid_title_layers[phase] = true


func _title_layer(phase: String) -> TitlePanels:
	var layer: TitlePanels = _title_layers.get(phase, _unbound_title)
	if phase == "":
		layer.set_music(title_music_visible)
	return layer


func has_authored_title_layer(phase: String) -> bool:
	return _title_layers.has(phase) and _title_layers[phase].can_paint(load_surface)


func title_rect(action: String, modal: String = "") -> Rect2i:
	var layer := _title_layer(modal)
	var id: Variant = layer.buttons.find_key(action)
	return Rect2i() if id == null else layer.tree.rect(id)


func has_touch_title_action(action: String, modal := "", focused := false) -> bool:
	# Inspect the actual owner. Never substitute keyboard focus for
	# a reachable target.
	if _invalid_title_layers.has(modal) or (modal.is_empty() and not _dfm_title_root.values().has(action)):
		return false
	var layer := _title_layer(modal)
	var id: Variant = layer.buttons.find_key(action)
	if id == null or not layer.tree.interactive(id):
		return false
	var bounds := layer.tree.rect(id)
	if not bounds.has_area() or not Rect2i(0, 0, WIDTH, HEIGHT).encloses(bounds) \
			or hit_test_title(bounds.get_center(), modal) != action:
		return false
	if not modal.is_empty() and (not layer.tree.rect(layer.panel).encloses(bounds) \
			or not _paintable_title_node(layer, layer.panel)):
		return false
	return _paintable_title_node(layer, id) and (not focused or _paintable_title_node(layer, id, true))


func _paintable_title_node(layer: TitlePanels, id: String, focused := false) -> bool:
	var tree := layer.tree
	var bounds := tree.rect(id)
	if not tree.visible(id) or not bounds.has_area() or not Rect2i(0, 0, WIDTH, HEIGHT).encloses(bounds):
		return false
	var state: Dictionary = tree.node(id).state
	var art := load_surface(state.asset)
	var blocks := int(state.blocks)
	var index := tree.frame(id, focused)
	if art == null or not art.is_valid() or blocks < 1 or index < 0 or index >= blocks \
			or art.get_height() % blocks != 0:
		return false
	var tile := Vector2i(art.get_width(), int(art.get_height() / blocks))
	var crop := Rect2i(Vector2i(0, index * tile.y), bounds.size.min(tile))
	return crop.has_area() and art.image.get_region(crop).get_used_rect().has_area()


func get_title_action_ids() -> PackedStringArray:
	return _title_layer("").actions()


func title_mouse_enter_event(action: String, modal: String) -> String:
	var layer := _title_layer(modal)
	var id: Variant = layer.buttons.find_key(action)
	return "" if id == null else layer.tree.event_name(id, "OnMouseEnter")


func press_title(pos: Vector2i, modal: String) -> String:
	cancel_title_press()
	var layer := _title_layer(modal)
	var action: String = layer.buttons.get(layer.tree.press(pos), "")
	if action.is_empty():
		layer.tree.cancel_press()
	return action


func release_title(pos: Vector2i, modal: String) -> String:
	var layer := _title_layer(modal)
	var action: String = layer.buttons.get(layer.tree.release(pos), "")
	cancel_title_press()
	return action


func captured_title() -> String:
	for layer: TitlePanels in _title_layers.values():
		if not layer.tree.capture.is_empty():
			layer.set_music(title_music_visible)
			return layer.buttons.get(layer.tree.capture, "")
	return ""


func cancel_title_press() -> void:
	for layer: TitlePanels in _title_layers.values():
		layer.tree.cancel_press()


func _parse_map_exit(form: Dictionary) -> Dictionary:
	var layer := TitlePanels.new()
	if form.get("class") == "TExitUnit" and layer.bind(form, "map", load_surface, _blit_title_alpha):
		return {"layer": layer}
	return {}


func prepare_map_exit(form: Dictionary) -> bool:
	_map_exit = null
	var layer: TitlePanels = _parse_map_exit(form).get("layer")
	if layer == null or not layer.usable_confirmation(load_surface):
		return false
	_map_exit = layer
	return true


func render_map_exit(hover: String, pressed: String) -> void:
	if _map_exit != null:
		_map_exit.draw(framebuffer.surface, load_surface, hover, pressed)
		framebuffer.present()


func hit_test_map_exit(pos: Vector2i) -> String:
	return "" if _map_exit == null else _map_exit.pick(pos)


func press_map_exit(pos: Vector2i) -> String:
	return "" if _map_exit == null else _map_exit.buttons.get(_map_exit.tree.press(pos), "")


func release_map_exit(pos: Vector2i) -> String:
	return "" if _map_exit == null else _map_exit.buttons.get(_map_exit.tree.release(pos), "")


func map_exit_rect(action: String) -> Rect2i:
	if _map_exit == null:
		return Rect2i()
	var id: Variant = _map_exit.buttons.find_key(action)
	return Rect2i() if id == null else _map_exit.tree.rect(id)


func captured_map_exit() -> String:
	return "" if _map_exit == null else _map_exit.buttons.get(_map_exit.tree.capture, "")


func cancel_map_exit_press() -> void:
	if _map_exit != null:
		_map_exit.tree.cancel_press()


func _blit_title_alpha(art: Image, src: Rect2i, pos: Vector2i, target: Image) -> void:
	# THyRGBPanel.Draw -> HyAlphaMask -> RGBAlphaOutChannel32 (004C5554).
	# The scalar path rounds alpha up to seven bits, then arithmetic-shifts
	# a signed product. Use it for Hy panels, not the shared surface.
	var clip := Rect2i(pos, src.size).intersection(Rect2i(Vector2i.ZERO, target.get_size()))
	if not clip.has_area():
		return
	var source := art.get_region(Rect2i(src.position + clip.position - pos, clip.size)).get_data()
	var dest := target.get_region(clip).get_data()
	for i in range(0, source.size(), 4):
		var weight := (source[i + 3] + 1) >> 1
		if weight == 0:
			continue
		for channel in range(3):
			var j := i + channel
			dest[j] += ((source[j] - dest[j]) * weight) >> 7
	var result := Image.create_from_data(clip.size.x, clip.size.y, false, Image.FORMAT_RGBA8, dest)
	target.blit_rect(result, Rect2i(Vector2i.ZERO, clip.size), clip.position)


# The game saves the covered pixels before drawing the cursor, then restores
# them before reusing the backbuffer. Keep the presented frame capturable.
func move_title_cursor(pos: Vector2i, present: bool = true) -> bool:
	if _title_cursor_pos == pos:
		return _title_under_cursor != null
	if _title_under_cursor != null:
		framebuffer.surface.image.blit_rect(_title_under_cursor,
			Rect2i(Vector2i.ZERO, _title_under_cursor.get_size()), _title_cursor_pos)
		_title_under_cursor = null
	elif pos == Vector2i(-1, -1):
		return false
	_title_cursor_pos = pos
	_draw_title_cursor()
	if present:
		framebuffer.present()
	return _title_under_cursor != null


func _draw_title_cursor() -> void:
	_title_under_cursor = null
	if not Rect2i(0, 0, WIDTH, HEIGHT).has_point(_title_cursor_pos):
		return
	var art := load_surface("SR/Cursor")
	if art == null or art.get_width() < 32 or art.get_height() < 32:
		_title_cursor_pos = Vector2i(-1, -1)
		return
	# 00419680 / 0041A782: hotspot (0,0), source x=32*frame. Frame 1
	# belongs to Internet Ranking, not a pressed title button.
	var size := Vector2i(32, 32).min(Vector2i(WIDTH, HEIGHT) - _title_cursor_pos)
	_title_under_cursor = framebuffer.surface.image.get_region(Rect2i(_title_cursor_pos, size))
	_blit_title_alpha(art.image, Rect2i(Vector2i.ZERO, size), _title_cursor_pos, framebuffer.surface.image)


# Compose without uploading a cursor or a transient intermediate title.
func paint_title_base(hovered_id: String = "", pressed_id: String = "") -> bool:
	if framebuffer == null or framebuffer.surface == null:
		return false
	return paint_title_base_into(framebuffer.surface, hovered_id, pressed_id)


func paint_title_base_into(dst: UrgalSurface, hovered_id: String = "", pressed_id: String = "") -> bool:
	if not has_authored_title_layer(""):
		return false
	dst.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color.BLACK)
	return _title_layer("").draw(dst, load_surface, hovered_id, pressed_id)


func render_title_screen(hovered_id: String = "", pressed_id: String = "", modal: String = "") -> bool:
	if not modal.is_empty() and not has_authored_title_layer(modal):
		return false
	if not paint_title_base(hovered_id if modal.is_empty() else "", pressed_id if modal.is_empty() else ""):
		return false
	if modal in ["side", "exit"]:
		_title_layer(modal).draw(framebuffer.surface, load_surface, hovered_id, pressed_id)
	_draw_title_cursor()
	framebuffer.present()
	return true


func hit_test_title(logical_pos: Vector2i, modal: String = "") -> String:
	if logical_pos.x < 0 or logical_pos.y < 0:
		return ""
	return _title_layer(modal if modal in ["side", "exit"] else "").pick(logical_pos)


# =============================================================================
# 2. TStageUnit Transitions & Live Sreffect Rain Overlay (Slice E)
# =============================================================================

static func crossfade(src: PackedByteArray, dst: PackedByteArray, weight: int, codec: Object) -> PackedByteArray:
	if codec != null and codec.has_method("crossfade_rgba"):
		return codec.call("crossfade_rgba", src, dst, weight)
	# Older extensions and extension-free fixtures use the same integer rule.
	for i in src.size():
		src[i] = (src[i] * (128 - weight) + dst[i] * weight) >> 7
	return src


func snapshot_stage_for_transition(prev_state: Dictionary, transition_id: int, uniform := false) -> void:
	var effect := HyStageTransition.new(HyStageTransition.Paint.UNIFORM) if uniform else HyStageTransition.legacy(transition_id)
	snapshot_stage_for_effect(prev_state, effect)


func _stage_rule_asset(path: String) -> UrgalSurface:
	var mask := load_surface(path)
	if mask == null or mask.get_width() != WIDTH or mask.get_height() != HEIGHT:
		return null
	return mask


func _water_available(paths: PackedStringArray) -> bool:
	if vfs == null or paths.size() != 3 or framebuffer == null or framebuffer.surface == null:
		return false
	if framebuffer.surface.get_width() != WIDTH or framebuffer.surface.get_height() != HEIGHT:
		return false
	var water := HyStageWater.new(blend_codec)
	if not water.configure(vfs.read_bytes(paths[0]), vfs.read_bytes(paths[1]), vfs.read_bytes(paths[2])):
		return false
	_stage_water = water
	return true


func stage_effect_for_presentation(effect: HyStageTransition) -> HyStageTransition:
	if effect.paint == HyStageTransition.Paint.HALO:
		var halo := StageHalo.new()
		if halo.bind(load_surface, effect.resources):
			_stage_halo = halo
			return effect
		_stage_halo = null
		if not _warned_missing_halo:
			_warned_missing_halo = true
			push_warning("Hy stage Halo unavailable: missing or invalid exact bitmap")
		# Tolerant port fallback, not the native null-stream/exception path.
		return HyStageTransition.new(HyStageTransition.Paint.MISSING_HALO, effect.kernel)
	if effect.paint == HyStageTransition.Paint.WATER:
		if _water_available(effect.resources):
			return effect
		if not _warned_missing_water:
			_warned_missing_water = true
			push_warning("Hy stage Water unavailable: missing or invalid lookup table or stage geometry")
		return HyStageTransition.new(HyStageTransition.Paint.MISSING_WATER, effect.kernel)
	if effect.paint != HyStageTransition.Paint.RULE or _stage_rule_asset(effect.mask_path) != null:
		return effect
	if not _missing_stage_rule_warnings.has(effect.mask_path):
		_missing_stage_rule_warnings[effect.mask_path] = true
		push_warning("Hy stage rule mask missing or invalid: " + effect.mask_path)
	# Do not block the VM for an operator we cannot present. Use the
	# existing nonblocking uniform visual fallback without guessing aliases.
	return HyStageTransition.new(HyStageTransition.Paint.MISSING_RULE, effect.kernel, 0, effect.mask_path)


func _draw_stage_rule(mask: UrgalSurface) -> void:
	if _stage_rule_source != mask.image:
		_stage_rule_source = mask.image
		_stage_rule_values = HyStageTransition.rule_mask_values(mask.image)
	var tick := roundi(_transition_progress * _stage_effect.ticks)
	var pixels := HyStageTransition.blend_rule_rgba(_prev_stage_surface.image.get_data(),
		_next_stage_surface.image.get_data(), _stage_rule_values, tick, _stage_effect.kernel, blend_codec)
	framebuffer.surface.image.set_data(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8, pixels)


func snapshot_stage_for_effect(prev_state: Dictionary, effect: HyStageTransition,
		retain_type5_weather := false) -> void:
	if _prev_stage_surface == null:
		_prev_stage_surface = UrgalSurface.new(WIDTH, HEIGHT, Color(0, 0, 0, 1))
	_retained_weather = null
	var valid_mask := _window_weather_mask != null and _window_weather_mask.get_size() == Vector2i(WIDTH, HEIGHT)
	# Normal Stage refreshes both surfaces at 42CB74..42CB8E before
	# dispatching uniform kernels 0/1 (411EC7 / 411ED7 -> 411FF0).
	var live_old_blend := (effect.paint == HyStageTransition.Paint.RULE and effect.kernel == 14) \
		or (effect.paint == HyStageTransition.Paint.UNIFORM and effect.kernel in [0, 1])
	if retain_type5_weather and live_old_blend \
			and (valid_mask or _window_weather_unmasked) \
			and not prev_state.get("perspective_rain", false) and not prev_state.get("rain_active", false):
		_retained_weather = RetainedWeather.new(_window_weather, _window_weather_mask,
			int(prev_state.get("rain_level", 0)), _window_weather_unmasked_ink)
	_render_stage_to(_prev_stage_surface, prev_state, false, _retained_weather)
	if _retained_weather != null and _retained_weather.base == null:
		_retained_weather = null
	_stage_effect = effect
	_transition_progress = 0.0
	if effect.draw_stepped:
		_stage_draw_phase = 0
		_stage_draw_last_tick = 0
	if effect.paint == HyStageTransition.Paint.WATER:
		_stage_water.begin(_prev_stage_surface.image.get_data())


func is_stage_draw_stepped() -> bool:
	return is_transition_active() and _stage_effect.draw_stepped


func advance_stage_draw(ticks: int, skip: bool) -> bool:
	# Water 4122F0 and related local-draw kernels advance only one
	# phase per changed timer counter, including after a delayed frame.
	# Report a new phase, not whether the whole effect has finished.
	if skip:
		return set_transition_progress(1.0)
	if ticks <= _stage_draw_last_tick:
		return false
	_stage_draw_last_tick = ticks
	_stage_draw_phase += 1
	return set_transition_progress(float(_stage_draw_phase) / _stage_effect.ticks)


func _blend_water_stage(old: PackedByteArray, incoming: PackedByteArray, weight: int) -> PackedByteArray:
	return crossfade(old, incoming, weight, blend_codec)


func _draw_stage_water() -> void:
	var pixels := _stage_water.draw(_next_stage_surface.image.get_data(), _stage_draw_phase, _blend_water_stage)
	if pixels.size() == HyStageWater.FRAME_BYTES:
		framebuffer.surface.image.set_data(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8, pixels)
	else:
		framebuffer.surface.blit_rect(_next_stage_surface, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO)


func _blend_halo_stage(old: PackedByteArray, incoming: PackedByteArray, weight: int) -> PackedByteArray:
	return crossfade(old, incoming, weight, blend_codec)


func _draw_stage_halo() -> void:
	var pixels := _stage_halo.frame(_prev_stage_surface.image.get_data(),
		_next_stage_surface.image.get_data(), _stage_draw_phase, _blend_halo_stage)
	if pixels.size() == WIDTH * HEIGHT * 4:
		framebuffer.surface.image.set_data(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8, pixels)
	else:
		framebuffer.surface.blit_rect(_next_stage_surface, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO)


func set_transition_progress(progress: float) -> bool:
	var before := _transition_progress
	_transition_progress = clampf(progress, 0.0, 1.0)
	if _transition_progress >= 1.0:
		_retained_weather = null
		_stage_halo = null
		if _stage_effect != null and _stage_effect.paint == HyStageTransition.Paint.WATER and _stage_water != null:
			_stage_water = null
		_stage_effect = null
	return _transition_progress != before


func is_transition_active() -> bool:
	return _stage_effect != null and _prev_stage_surface != null and _transition_progress < 1.0


# 42A58A -> 40AF9F -> 4CCFD0 loads PNG color and weather-mask planes
# separately. The full-screen stage color is opaque; keep the raw cached
# background available for weather, never change alpha on other layers.
func _paint_stage_base(target: UrgalSurface, bg: UrgalSurface) -> void:
	if _stage_base_source != bg.image:
		_stage_base_source = bg.image
		_stage_base_color = bg.image
		if bg.image.detect_alpha() != Image.ALPHA_NONE:
			# Loaded stage assets are immutable. Cache one color plane so
			# rain and text redraws don't reconvert the 640x480 source.
			_stage_base_color = bg.image.duplicate()
			_stage_base_color.convert(Image.FORMAT_RGB8)
			_stage_base_color.convert(Image.FORMAT_RGBA8)
	target.image.blit_rect(_stage_base_color, Rect2i(0, 0, mini(WIDTH, bg.get_width()),
		mini(HEIGHT, bg.get_height())), Vector2i.ZERO)
	_last_bg_surface = bg


func set_window_weather_stage(variant: Dictionary) -> void:
	var asset := int(variant.get("stage_asset", -1)) if variant.get("masked_window_rain", false) else -1
	if asset == _window_weather_asset:
		return
	_window_weather_asset = asset
	_bind_window_weather_source(null)


func _bind_window_weather_source(source: Image, unmasked := false) -> void:
	if _window_weather_source == source and _window_weather_unmasked == unmasked:
		return
	_window_weather_source = source
	_window_weather_mask = null
	_window_weather_bounds = Rect2i()
	_window_weather_unmasked = unmasked
	_window_weather_unmasked_ink = false
	if _retained_weather == null:
		_window_weather_fraction = 0.0
	if source == null:
		return
	if unmasked:
		# On an entirely saturated canvas, the authored effect exists but
		# cannot change a pixel. Don't submit invisible weather-only frames.
		for pixel in source.get_data().to_int32_array():
			if (pixel & 0xffffff) != 0xffffff:
				_window_weather_unmasked_ink = true
				break
	else:
		_window_weather_bounds = _window_mask_bounds_with_ink(source)
		if _window_weather_bounds.has_area():
			_window_weather_mask = source
	if unmasked or _window_weather_mask != null:
		# 429F2D and 42A721 avoid reseeding while selector and art agree.
		if _window_weather == null:
			_window_weather = HyRainEffect.new(0, true)
		else:
			_window_weather.reset()


static func _window_mask_bounds_with_ink(source: Image) -> Rect2i:
	# Masks with A<8 everywhere cannot add a single RGB byte in Type 5.
	var bounds := source.get_used_rect().intersection(Rect2i(0, 0, WIDTH, HEIGHT))
	if not bounds.has_area():
		return Rect2i()
	var bytes := source.get_data()
	var stride := source.get_width() * 4
	for y in range(bounds.position.y, bounds.end.y):
		var row := y * stride
		for x in range(bounds.position.x, bounds.end.x):
			if bytes[row + x * 4 + 3] >= 8:
				return bounds
	return Rect2i()


func advance_window_weather(delta: float, simple: bool) -> bool:
	# 42CA28 updates bank 0, then enabled bank 1 only while retained.
	# Simple mode does not advance either field.
	var bank0 := _window_weather_mask != null or _window_weather_unmasked
	if simple or (not bank0 and _retained_weather == null):
		return false
	_window_weather_fraction += maxf(0.0, delta) * 30.0
	var ticks := floori(_window_weather_fraction + 0.000001)
	_window_weather_fraction -= ticks
	if ticks <= 0:
		return false
	# 42C5C2 regenerates once for a delivered delta >= the remaining ticks.
	var changed := bank0 and _window_weather.advance_ticks(ticks) \
		and (_window_weather_mask != null or _window_weather_unmasked_ink)
	if _retained_weather != null and _retained_weather.advance(_prev_stage_surface, ticks):
		changed = true
	return changed


func has_submitted_auto_mes(presented: Dictionary) -> bool:
	return presented.get("mes_visible", false) and not presented.get("novel_mode", true) \
		and presented.get("manual_mes_cut", 0) == -1 and presented.get("auto_mode", false) \
		and has_painted_auto_animation()


func stamp_stage_draw(state: Dictionary) -> Dictionary:
	if is_stage_draw_stepped():
		state["stage_draw_owner"] = _stage_effect.get_instance_id()
		state["stage_draw_phase"] = _stage_draw_phase
	return state


# Keep the ordinary idle proof; a local-draw stage may also preserve its
# last submission while the same foreground rain and draw phase are held.
func can_step_unpainted_rain(vm: SR01ScriptVM, presented: Dictionary, stage: Dictionary,
		visible_chars: float, effect_mode: int) -> bool:
	var perspective := bool(stage.get("perspective_rain", false))
	var held: bool = vm.waiting_click and not vm.waiting_stage and not is_transition_active() \
		and presented.get("waiting_click", false)
	if vm.waiting_stage and not vm.waiting_click and vm.rain_active and not perspective and is_stage_draw_stepped():
		held = presented.get("stage_draw_owner") == _stage_effect.get_instance_id() \
			and presented.get("stage_draw_phase") == _stage_draw_phase \
			and stage.has("stage_asset") and stage.get("bg_id") == vm.active_bg \
			and presented.get("stage_asset") == stage.get("stage_asset") \
			and presented.get("chars") == vm.active_chars and int(presented.get("manual_mes_cut", 0)) < 0
	return held and not vm.waiting_choice and not vm.revealing_text \
		and vm.pause_phase == SR01ScriptVM.Pause.NONE and not vm.visibility_yield and vm.wait_timer_ms <= 0 \
		and visible_chars >= float(vm.message_buffer.length()) and not avg_has_capture() \
		and (vm.rain_active or (perspective and stage.get("bg_id") == vm.active_bg)) \
		and presented.get("bg_id") == vm.active_bg \
		and presented.get("rain_active") == vm.rain_active and presented.get("perspective_rain", false) == perspective \
		and presented.get("rain_level") == vm.rain_level and presented.get("effect_mode") == effect_mode


func advance_unpainted_rain(rain_time: float, presented: Dictionary) -> bool:
	if advance_script_rain_clock(rain_time):
		return true
	# The image is unchanged. Keep its modal-backdrop reuse stamp current
	# without claiming another CPU projection or texture submission.
	presented.rain_time = rain_time
	return false


func advance_script_rain_clock(rain_time: float) -> bool:
	var prior := _last_rain_time
	_last_rain_time = rain_time
	# Paint the first eligibility/unbound delivery. Do not spend elapsed
	# time twice when rendering at the same timestamp as an idle tick.
	if prior < 0.0 or rain_time < prior:
		return true
	return rain_time > prior and rain_effect.step(rain_time - prior)


func _render_stage_to(target: UrgalSurface, state: Dictionary, bind_weather: bool = false,
		record_weather: RetainedWeather = null) -> void:
	if target == null or not target.is_valid():
		return
	var bg_id: int = int(state.get("bg_id", -2))
	var bg_entry: String = String(state.get("bg_entry", ""))
	var stage_bg: UrgalSurface
	if bg_entry != "":
		var bg := load_surface("EvBG/" + bg_entry)
		if bg != null:
			_paint_stage_base(target, bg)
		else:
			target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(0, 0, 0, 1))
	elif bg_id == -3:
		target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(1, 1, 1, 1))
	elif bg_id >= 0:
		stage_bg = _resolve_stage_surface(int(state.stage_asset)) if state.has("stage_asset") else _resolve_bg_surface(bg_id)
		if stage_bg != null:
			_paint_stage_base(target, stage_bg)
		else:
			target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(0, 0, 0, 1))
	else:
		target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(0, 0, 0, 1))

	# Only the actual running stage can change scheduler eligibility.
	# Snapshots render the retained phase without invalidating it.
	var weather_source: Image
	var unmasked := false
	if stage_bg != null and bool(state.get("masked_window_rain", false)) \
			and int(state.get("stage_asset", -1)) == _window_weather_asset:
		if stage_bg.has_meta(&"hy_has_no_weather_cover"):
			# 42A59B drops Type5 for packed quotient 1 if cover did not
			# load. 429F2D checks unchanged art/type FIRST, so a running
			# Type5 on that same art remains bound across 0→1.
			var same_field := _window_weather_unmasked and _window_weather_source == stage_bg.image
			if stage_bg.image.get_size() == Vector2i(WIDTH, HEIGHT) and (bg_id < 1000 or same_field):
				weather_source = stage_bg.image
				unmasked = true
		elif _stage_base_source != _stage_base_color:
			weather_source = _stage_base_source
	if bind_weather:
		_bind_window_weather_source(weather_source, unmasked)
	if weather_source != null and weather_source == _window_weather_source:
		var tier := int(state.get("rain_level", 0))
		if unmasked:
			if _window_weather_unmasked_ink:
				_window_weather.render_unmasked_window(target, tier)
			if record_weather != null:
				record_weather.base = _stage_base_color
		elif weather_source == _window_weather_mask:
			# Loaded stage sources are immutable. Outside the already
			# validated alpha support, the native lift is always zero.
			_window_weather.render_masked_window(target, weather_source, tier, _window_weather_bounds)
			if record_weather != null:
				record_weather.base = _stage_base_color

	# Background Rain Layer (exact script_engine.c FUN_0042d9d8 case 1: behind characters; skipped in Simple effect_mode=1)
	var perspective := bool(state.get("perspective_rain", false))
	if perspective or (bool(state.get("rain_active", false)) and int(state.get("effect_mode", 0)) == 0):
		advance_script_rain_clock(float(state.get("rain_time", 0.0)))
		if perspective:
			rain_effect.render_perspective(target, int(state.get("rain_level", 0)))
		else:
			rain_effect.render_layer(target, int(state.get("rain_level", 1)), false)

	if record_weather != null and record_weather.base != null:
		target = record_weather.record(target)
	# Both TStageUnit BG panels put the stage masks above WeatherBack but
	# below characters. Their visibility belongs to the stage, not the HUD.
	var asset := int(state.get("stage_asset", stage_asset_id(bg_id)))
	if bg_id >= 0 and bg_id != 997 and asset >= 0 and asset < 500 and bg_entry.is_empty():
		var top := load_surface("SR/StageMaskT")
		var bottom := load_surface("SR/StageMaskB")
		if top != null:
			target.blit_alpha(top, Rect2i(), Vector2i.ZERO)
		if bottom != null:
			# Panel creation replaces the DFM design offset using the loaded strip.
			target.blit_alpha(bottom, Rect2i(), Vector2i(0, HEIGHT - bottom.get_height()))

	# Motion banks are live-stage only; a full-stage snapshot must not
	# capture actors from an unrelated in-progress actor draw.
	if bind_weather and stage_actors.motion_active():
		stage_actors.paint_motion(target, _resolve_char_surface, HEIGHT)
		return
	# 3-Slot Character Layer (Right, Left, Center matching TStageUnit paint order)
	var chars: Array = state.get("chars", [-1, -1, -1])
	if chars.size() == 3:
		for slot_idx in [2, 0, 1]:
			var cid: int = int(chars[slot_idx])
			if cid >= 0:
				var csurf := _resolve_char_surface(cid)
				if csurf != null:
					var origin := StageActors.origin_for(slot_idx,
						Vector2i(csurf.get_width(), csurf.get_height()), HEIGHT)
					target.blit_alpha(csurf, Rect2i(0, 0, csurf.get_width(), csurf.get_height()), origin)
					stage_actors.paint(target, slot_idx, cid, origin, bind_weather)


func _render_rain_overlay(target: UrgalSurface, rain_level: int, rain_time: float, _effect_mode: int) -> void:
	## Exact SR.exe Sreffect Foreground Rain Layer (script_engine.c FUN_0042e0a0 case 1: indices 64..64+count-1).
	if target == null or not target.is_valid():
		return
	advance_script_rain_clock(rain_time)
	rain_effect.render_layer(target, rain_level, true)


# =============================================================================
# 3. TStageUnit + TSubWinUnit (Exact 640x480 AVG Compositing + Hit-Testing)
# =============================================================================

func render_avg_frame(state: Dictionary, publish: bool = true) -> bool:
	if framebuffer == null or framebuffer.surface == null:
		return false

	# 1-2. Stage layer (BG + 3-slot characters), optionally with a stage transition.
	if is_transition_active():
		if _next_stage_surface == null:
			_next_stage_surface = UrgalSurface.new(WIDTH, HEIGHT, Color(0, 0, 0, 1))
		_render_stage_to(_next_stage_surface, state, true)
		if _stage_effect.paint == HyStageTransition.Paint.UNIFORM:
			var weight := roundi(_transition_progress * 128.0)
			framebuffer.surface.image.set_data(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8,
				crossfade(_prev_stage_surface.image.get_data(), _next_stage_surface.image.get_data(), weight, blend_codec))
		elif _stage_effect.paint == HyStageTransition.Paint.WATER:
			_draw_stage_water()
		elif _stage_effect.paint == HyStageTransition.Paint.HALO:
			_draw_stage_halo()
		else:
			var paint := _stage_effect.paint
			var rule := _stage_rule_asset(_stage_effect.mask_path) if paint == HyStageTransition.Paint.RULE else null
			if rule != null:
				_draw_stage_rule(rule)
			else:
				framebuffer.surface.blit_rect(_prev_stage_surface, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO)
				var prog_byte := clampi(int(_transition_progress * 255.0), 0, 255)
				var legacy_mask := load_surface(_stage_effect.mask_path) if (
					paint == HyStageTransition.Paint.LEGACY and not _stage_effect.mask_path.is_empty()
				) else null
				if legacy_mask != null:
					framebuffer.surface.blit_mask_wipe(_next_stage_surface, legacy_mask, prog_byte)
				else:
					# Missing masks and specialized kernels stay visibly usable
					# without claiming the unchecked native operator.
					framebuffer.surface.blit_alpha(_next_stage_surface, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO, prog_byte)
	else:
		_render_stage_to(framebuffer.surface, state, true)

	# 2.5. Live Sreffect Rain Overlay (0x69 RAIN_LEVEL / 0x6A RAIN_ON)
	if bool(state.get("rain_active", false)):
		_render_rain_overlay(
			framebuffer.surface,
			int(state.get("rain_level", 1)),
			float(state.get("rain_time", 0.0)),
			int(state.get("effect_mode", 0))
		)

	var ui := _avg_panels()
	if int(state.get("manual_mes_cut", -1)) < 0:
		ui.draw_calendar(framebuffer.surface, state)
		var tick := int(state.get("place_tick", -1))
		if tick >= 0 and tick < PLACE_HIDE_TICK:
			ui.draw_place(framebuffer.surface, place_path(int(state.get("place_label_id", 0))), tick)
	ui.draw(framebuffer.surface, font, state)
	if publish:
		if avg_cpu_submitted.has_connections():
			var projection := framebuffer.new_input_projection()
			framebuffer.present_input_projection(projection)
			if framebuffer.submitted_input_projection == projection:
				avg_cpu_submitted.emit(projection, state)
		else:
			framebuffer.present()
	return true


func set_subwin_form(form: Dictionary) -> void:
	_subwin = SubWin.new()
	_subwin.bind(form, load_surface, blend_codec)


func _avg_panels() -> SubWin:
	if _subwin == null:
		set_subwin_form({})
	return _subwin


func has_painted_auto_animation() -> bool:
	return _subwin != null and _subwin.has_painted_auto_animation()


func avg_button_animation_changes(action: String, selected_tick: int, avg_tick: int) -> bool:
	return _subwin != null and _subwin.button_animation_changes(action, selected_tick, avg_tick)


func avg_button_release_changes(action: String, avg_tick: int) -> bool:
	return _subwin != null and _subwin.button_release_changes(action, avg_tick)


func advance_wait(novel: bool, delta: float) -> bool:
	return _avg_panels().advance_wait(novel, delta)


func wait_tick(novel: bool) -> int:
	return _subwin.wait_tick(novel) if _subwin != null else 0


func menu_backdrop_matches(before: Dictionary, after: Dictionary) -> bool:
	if before == after:
		return true
	# The NovelWait clock can advance without changing its displayed
	# tile. Reuse only a stable visible Novel click wait, and only when
	# every other part of the last neutral AVG presentation is exact.
	if _subwin == null or before.size() != after.size() or not after.get("novel_mode", false) \
			or not after.get("mes_visible", false) or not after.get("waiting_click", false) \
			or after.get("novel_panel_busy", false) or int(after.get("manual_mes_cut", -1)) >= 0:
		return false
	var old_tick: Variant = before.get("wait_tick")
	var new_tick: Variant = after.get("wait_tick")
	if not (old_tick is int and new_tick is int) or not _subwin.same_novel_wait_interval(old_tick, new_tick):
		return false
	for key in before:
		if key != "wait_tick" and (not after.has(key) or before[key] != after[key]):
			return false
	return true


func reset_scene_presentation() -> void:
	reset_calendar()
	if _subwin != null:
		_subwin.clear_novel_wait_layout()


func reset_calendar() -> void:
	if _subwin != null:
		_subwin.reset_calendar()


func tick_calendar(delta: float, skip: bool) -> bool:
	return _subwin != null and _subwin.tick_calendar(delta, skip)


func tick_time_separator(delta: float) -> bool:
	return _avg_panels().tick_time_separator(delta)


func time_separator_visible() -> bool:
	return _avg_panels().time_separator_visible()


func seed_entry_calendar(state: Dictionary) -> void:
	_avg_panels().seed_entry_calendar(state)


func retarget_mode_calendar(state: Dictionary, immediate := false) -> void:
	_avg_panels().retarget_mode_calendar(state, immediate)


func request_calendar(cmd: String, enabled: bool, immediate: bool, state: Dictionary) -> void:
	_avg_panels().request_calendar(cmd, enabled, immediate, state)


func subwin_rect(id: String) -> Rect2i:
	return _avg_panels().tree.rect(id)


func avg_has_capture() -> bool:
	return _subwin != null and not _subwin.tree.capture.is_empty()


func cancel_avg_press() -> void:
	if _subwin != null:
		_subwin.tree.cancel_press()


func release_avg(pos: Vector2i, state: Dictionary) -> String:
	return _avg_panels().release(pos, state)


func hit_test_avg(logical_pos: Vector2i, state: Dictionary, press: bool = false) -> Dictionary:
	if logical_pos.x < 0 or logical_pos.y < 0:
		return {"type": "none"}
	return _avg_panels().hit(logical_pos, state, press)


func _draw_mes_btn(btn: Dictionary, frame: int, anim_tick: int = 0) -> void:
	_avg_panels().draw_button(framebuffer.surface, btn.id, frame, anim_tick)


static func place_path(label_id: int) -> String:
	# 00433720: AvgPlace%02d.png. HyPack exposes the extensionless stem.
	return "SR/AvgPlace%02d" % label_id


# SR 429E40 separates variant from asset before drawing or unlocking CGs.
# Leave raw stage/save state and special commands (e.g. 998/999) alone.
static func stage_asset_id(code: int) -> int:
	if code >= 1000 and code < 4000 and code % 1000 < 700:
		return code % 1000
	return code


# 436B9D passes SR10 +950 / +13B8 into 429B08/10 at stage commit.
# Keep art fixed until the next draw, even if the script edits its clock.
static func stage_variant(code: int, hour: int, place: int) -> Dictionary:
	var asset := stage_asset_id(code)
	var perspective := false
	var masked_window := false
	if asset >= 0 and asset < 500:
		# 405524 period and 429EAA..429F27 bank selection.
		var period := 2 if hour < 6 or hour >= 19 else 3 if hour < 10 else 1 if hour >= 17 else 0
		asset = asset - asset % 10 + (4 if place in [1, 2, 3] else 0) + period
		# 429EDB + 585A38: effect 6, background only. Not VM RAIN_ON.
		var bank := int(code / 1000)
		perspective = place == 2 and bank == 2
		# 429EE9..429EF9: packed bank 3 is a different effect (Type 7).
		masked_window = place == 2 and bank in [0, 1]
	return {"stage_asset": asset, "perspective_rain": perspective, "masked_window_rain": masked_window}


func _resolve_stage_surface(asset: int) -> UrgalSurface:
	var art := _resolve_bg_surface(asset)
	if art == null and asset >= 0 and asset < 500:
		# 42A329..42A560: wet dusk/morning can substitute for one another;
		# missing ordinary variants fall back to the same decade's day art.
		var slot := asset % 10
		if slot in [5, 7]:
			art = _resolve_bg_surface(asset + 2 if slot == 5 else asset - 2)
		if art == null and slot != 0:
			art = _resolve_bg_surface(asset - slot)
	return art


func _resolve_bg_surface(bg_id: int) -> UrgalSurface:
	var asset_id := stage_asset_id(bg_id)
	for pat in ["EvBG/srbg%03d", "EvBG/srbg%04d", "EvCG/srbg%03d"]:
		var s := load_surface(pat % asset_id)
		if s != null:
			return s
	return null


func _resolve_char_surface(char_id: int) -> UrgalSurface:
	for pat in ["EvCG/srchr%03d", "EvCG/srchr%04d"]:
		var s := load_surface(pat % char_id)
		if s != null:
			return s
	return null


# =============================================================================
# 4. Convenience & Rule-Wipe Helpers (Backward-Compatible with Smoke Tests)
# =============================================================================

func composite_original_title() -> bool:
	return render_title_screen("start", "", "")


func composite_original_adv_frame(bg_entry: String, show_mes_box: bool = true) -> bool:
	return render_avg_frame({
		"bg_entry": bg_entry,
		"mes_visible": show_mes_box,
		"message": "",
		"waiting_click": show_mes_box,
	})


func composite_original_music_screen() -> bool:
	if framebuffer == null or framebuffer.surface == null:
		return false
	var mscreen := load_surface("SR/MusicScreen")
	if mscreen == null:
		return false
	framebuffer.surface.blit_rect(mscreen, Rect2i(0, 0, mini(WIDTH, mscreen.get_width()), mini(HEIGHT, mscreen.get_height())), Vector2i.ZERO)
	framebuffer.present()
	return true


func apply_rule_wipe(target_bg_entry: String, mask_entry: String, progress_0_255: int) -> bool:
	if framebuffer == null or framebuffer.surface == null:
		return false
	var dst_bg := load_surface("EvBG/" + target_bg_entry)
	var mask := load_surface("SR/" + mask_entry)
	if dst_bg == null or mask == null:
		return false
	framebuffer.surface.blit_mask_wipe(dst_bg, mask, progress_0_255)
	framebuffer.present()
	return true
