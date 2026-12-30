class_name HySystemUiRenderer
extends RefCounted

## Logical-pixel presentation and component bindings for the system screens:
##   1. TSubWinUnit.MenuWin (Menu01..09 in-game right-click menu)
##   2. TSaveMenu (SaveSaveScreen / SaveLoadScreen + 10-row slot list + scroll + buttons)
##   3. TConfigMenu (CfgBack + CfgParts 552x224 atlas + CfgMesBox opacity preview)
##   4. TSubWinUnit.NovelWin Backlog (BacklogBar/Up/Down/Pos + HyBitmapFont dialogue log)
## ZERO Godot Control widgets inside the game viewport.

const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const MenuWin := preload("res://engines/kogado_hy/hy_menu_win.gd")
var menu_win := MenuWin.new()
const BacklogBinding := preload("res://engines/kogado_hy/hy_backlog_binding.gd")
var backlog := BacklogBinding.new()
const SaveLayout := preload("res://engines/kogado_hy/hy_save_menu_layout.gd")
var save_layout := SaveLayout.new()
const ConfigBinding := preload("res://engines/kogado_hy/hy_config_binding.gd")
var config_layout := ConfigBinding.new()
var surface_renderer: HySurfaceRenderer = null
var _map_menu_dim_overlay: UrgalSurface = null
var _backlog_dim_overlay: UrgalSurface = null
var _load_projection: Array = []
var _config_projection: Array = []


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr
	set_save_form({})


# ==============================================================================
# 1. TSubWinUnit.MenuWin (Menu01..09)
# ==============================================================================

func set_subwin_form(form: Dictionary) -> void:
	menu_win.set_form(form)
	backlog.set_form(form)


func render_menu_win(over_map := false) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null or not menu_win.uses_authored_form:
		return false
	var dst := surface_renderer.framebuffer.surface
	# AVG MenuWin slides its buttons over the paused scene without darkening
	# it again. Preserve the separate map treatment pending a map witness.
	if over_map:
		if _map_menu_dim_overlay == null:
			_map_menu_dim_overlay = UrgalSurface.new(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H, Color(0.0, 0.0, 0.0, 0.35))
		dst.blit_alpha(_map_menu_dim_overlay, Rect2i(0, 0, HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H), Vector2i.ZERO)
	menu_win.paint(dst, surface_renderer.load_surface)
	surface_renderer.framebuffer.present()
	return true


func hit_test_menu_win(logical_pos: Vector2i) -> String:
	return menu_win.hit_test(logical_pos)


# ==============================================================================
# 2. TSaveMenu (Save / Load 640x480)
# ==============================================================================

func set_save_form(form: Dictionary) -> void:
	_load_projection.clear()
	if surface_renderer != null:
		save_layout.set_form(form, surface_renderer.load_surface)


# SaveLoadScreen already carries a translucent surround, shadow and opaque
# panel. Compose once per open, before painting rows. Never capture a previous
# modal frame, the title pointer or a highlighted button as the next underlay.
func title_load_backdrop() -> UrgalSurface:
	var overlay := surface_renderer.load_surface("SR/SaveLoadScreen")
	if overlay == null or not overlay.is_valid() or not surface_renderer.paint_title_base():
		return null
	var dst := surface_renderer.framebuffer.surface
	dst.blit_alpha(overlay, Rect2i(Vector2i.ZERO, overlay.image.get_size()), Vector2i.ZERO)
	return UrgalSurface.from_image(dst.image)


func render_save_load(is_save_mode: bool, slots_meta: Array[Dictionary], scroll_top: int, selected_slot: int, hovered_id: String = "", pressed_id: String = "", backdrop: UrgalSurface = null) -> bool:
	_load_projection.clear()
	if surface_renderer == null or surface_renderer.framebuffer == null or not save_layout.uses_authored_form:
		return false
	var dst := surface_renderer.framebuffer.surface
	var bg_path := "SR/SaveSaveScreen" if is_save_mode else "SR/SaveLoadScreen"
	var bg := backdrop if not is_save_mode and backdrop != null else surface_renderer.load_surface(bg_path)
	if bg == null or not bg.is_valid():
		return false
	dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)

	save_layout.paint(dst, surface_renderer.font, is_save_mode, slots_meta, scroll_top, selected_slot, hovered_id, pressed_id)
	var fb := surface_renderer.framebuffer
	if not is_save_mode and backdrop != null:
		_load_projection = [fb.new_input_projection(), fb.get_instance_id(), save_layout.tree.get_instance_id(), scroll_top, selected_slot]
		fb.present_input_projection(_load_projection[0])
	else:
		fb.present()
	return true


func hit_test_save_load(logical_pos: Vector2i, scroll_top: int, is_save_mode: bool = true) -> Dictionary:
	return save_layout.hit_test(logical_pos, scroll_top, is_save_mode)


# ==============================================================================
# 3. TConfigMenu (CfgBack + CfgParts + CfgMesBox)
# ==============================================================================

func set_config_form(form: Dictionary) -> void:
	_config_projection.clear()
	config_layout.set_form(form)


func render_config(cfg: HyConfigState, hovered_id: String = "", publish: bool = true) -> bool:
	_config_projection.clear()
	if surface_renderer == null or surface_renderer.framebuffer == null or cfg == null or not config_layout.uses_authored_form:
		return false
	var dst := surface_renderer.framebuffer.surface
	dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.95, 0.95, 0.96, 1.0))
	config_layout.paint(dst, surface_renderer.load_surface, cfg, hovered_id)
	var fb := surface_renderer.framebuffer
	_config_projection = [fb.new_input_projection(), fb.get_instance_id(), config_layout.tree.get_instance_id(), cfg.to_dict()]
	if publish:
		fb.present_input_projection(_config_projection[0])
	return true


# Exactly the ordinary CPU submission, including the final Config wipe frame.
func config_input_projection() -> int:
	return int(_config_projection[0]) if not _config_projection.is_empty() else 0


func has_submitted_config_projection(fb: UrgalFramebuffer, cfg: HyConfigState) -> bool:
	if (surface_renderer == null or fb != surface_renderer.framebuffer or not fb.is_visible_in_tree()
			or not config_layout.uses_authored_form or fb.submitted_input_projection <= 0
			or _config_projection != [fb.submitted_input_projection, fb.get_instance_id(),
				config_layout.tree.get_instance_id(), cfg.to_dict()]):
		return false
	var tree := config_layout.tree
	var root := tree.node("ConfigPanel")
	return not root.is_empty() and tree.visible("ConfigPanel") and ComponentTree.sprite_tile(
		surface_renderer.load_surface(root.state.asset), root.state).has_area()


func has_submitted_load_projection(fb: UrgalFramebuffer, top: int, selected: int) -> bool:
	return surface_renderer != null and fb == surface_renderer.framebuffer and fb.is_visible_in_tree() \
		and save_layout.uses_authored_form and fb.submitted_input_projection > 0 and _load_projection == [
			fb.submitted_input_projection, fb.get_instance_id(), save_layout.tree.get_instance_id(), top, selected]


func hit_test_config(logical_pos: Vector2i) -> Dictionary:
	return config_layout.hit_test(logical_pos)


func config_slider_value_at(id: String, logical_x: int) -> int:
	return config_layout.value_at(id, logical_x)


# ==============================================================================
# 4. TSubWinUnit.NovelWin Backlog (BacklogBar/Up/Down/Pos)
# ==============================================================================

func paint_backlog_backdrop() -> void:
	if surface_renderer == null or surface_renderer.framebuffer == null or not backlog.uses_authored_form:
		return
	var dst := surface_renderer.framebuffer.surface
	# The ordinary modal owner freezes the result of this fixed overlay
	# with its paused AVG base, before any history or thumb is drawn.
	if _backlog_dim_overlay == null:
		_backlog_dim_overlay = UrgalSurface.new(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H, Color(0.02, 0.04, 0.08, 0.78))
	dst.blit_alpha(_backlog_dim_overlay, Rect2i(0, 0, HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H), Vector2i.ZERO)


func render_backlog(dialogue_log: Array[Dictionary], scroll_offset: int, visible_lines: int = 8,
		native_history: PackedStringArray = PackedStringArray(), backdrop_prepared := false) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null or not backlog.uses_authored_form:
		return false
	var dst := surface_renderer.framebuffer.surface
	if not backdrop_prepared:
		paint_backlog_backdrop()

	# Translate history text into the live NovelText drawing panel.
	var total := native_history.size() + dialogue_log.size()
	var max_scroll := maxi(0, total - visible_lines)
	var start_idx := clampi(scroll_offset, 0, max_scroll)
	var end_idx := mini(total, start_idx + visible_lines)
	var font := surface_renderer.font
	var bounds := backlog.tree.rect("NovelText")
	if font != null and backlog.tree.visible("NovelText"):
		var y := bounds.position.y + 4
		for i in range(start_idx, end_idx):
			var line: String
			if i < native_history.size():
				line = native_history[i]
			else:
				line = SR01ScriptVM.backlog_line(dialogue_log[i - native_history.size()])
			if y >= bounds.end.y:
				break
			font.draw_text_wrapped(dst, line, Rect2i(bounds.position.x, y, bounds.size.x, mini(42, bounds.end.y - y)), Color.WHITE, Color(0, 0, 0, 0.85), 17)
			y += 46

	backlog.paint(dst, surface_renderer.load_surface, start_idx, max_scroll)
	surface_renderer.framebuffer.present()
	return true


func hit_test_backlog(logical_pos: Vector2i) -> String:
	return backlog.hit_test(logical_pos)
