class_name HySurfaceRenderer
extends RefCounted

## 100% Original-Faithful 640x480 Pixel Surface Renderer for Kogado Hy / Symphonic Rain.
## ZERO Godot Control game UI widgets: renders TTitleMenu, TStageUnit (with live
## FadeMask00..16 rule-wipe transitions & Sreffect rain overlay), and TSubWinUnit
## strictly from original SR.pak / EvBG.pak / EvCG.pak bitmaps at verbatim SR.exe DFM
## pixel coordinates, with HyBitmapFont software glyph rasterization and exact hit-testing.

const WIDTH := HyOriginalLayout.SCREEN_W
const HEIGHT := HyOriginalLayout.SCREEN_H

# Authored DFM event names map to the port's existing title actions. Keep both
# ranking entries present; they do not implement a ranking screen or networking.
const TITLE_ROOT_ACTIONS := {
	"BtnStartClick": "start", "BtnLoadClick": "load", "BtnAlbumClick": "album",
	"BtnMusicClick": "music", "BtnFreePlayClick": "free_play", "BtnRankingClick": "ranking",
	"BtnNetRankingClick": "net_rank", "BtnConfigClick": "config", "BtnExitClick": "exit",
}
# 00433840: 8 slide-in ticks, 60 hold ticks, 8 slide-out ticks.
# Switching states consumes a separate dispatch after each countdown.
const PLACE_HIDE_TICK := 8 + 1 + 60 + 1 + 8 + 1

var vfs: UrgalVFS = null
var framebuffer: UrgalFramebuffer = null
var font: HyBitmapFont = null
var _surface_cache: Dictionary = {} # virtual_path -> UrgalSurface
var _dfm_modals: Dictionary = {}
var _map_exit_layout := {}
var _dfm_title_root: Dictionary = {}
var _legacy_title_root: Dictionary = {}
var title_music_visible := true
var _title_cursor_pos := Vector2i(-1, -1)
var _title_under_cursor: Image
var rain_effect: HyRainEffect = HyRainEffect.new()
var _last_rain_time: float = -1.0
var _last_bg_surface: UrgalSurface = null

# Live Stage Transition state (FadeMask00..16 rule-wipe / crossfade)
var _prev_stage_surface: UrgalSurface = null
var _next_stage_surface: UrgalSurface = null
var _transition_id: int = -1
var _transition_progress: float = 1.0


func _init() -> void:
	font = HyBitmapFont.new(HyOriginalLayout.MES_FONT_SIZE)


func configure(p_vfs: UrgalVFS, p_fb: UrgalFramebuffer) -> void:
	vfs = p_vfs
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(WIDTH, HEIGHT)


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
	_dfm_modals.clear()
	_dfm_title_root = {}
	var components: Dictionary = {}
	for child in form.get("children", []):
		var name := String(child.get("name", ""))
		if not name.is_empty():
			if components.has(name):
				return
			components[name] = child
	_dfm_title_root = _parse_title_root(form, components)
	_dfm_modals["side"] = _parse_title_modal(form, components, "SideWin", "SideFrame",
		{"SideBtnDacapoClick": "dacapo", "SideBtnAlfineClick": "alfine"}, true)
	_dfm_modals["exit"] = _parse_title_modal(form, components, "ExitWin", "ExitFrame",
		{"ExitBtnYesClick": "yes", "ExitBtnNoClick": "no"}, false)


# TExitUnit is a separate form, attached to the current game panel by
# 420923. Unlike TTitleMenu it has no Text: 42EF0C assigns these three assets.
func prepare_map_exit(form: Dictionary) -> bool:
	_map_exit_layout = {}
	var layout := _parse_map_exit(form)
	if layout.is_empty():
		layout = {"frame": {"res": HyOriginalLayout.EXIT_FRAME_RES,
			"rect": Rect2i(HyOriginalLayout.EXIT_FRAME_POS, Vector2i(208, 108))}, "buttons": []}
		for item in HyOriginalLayout.EXIT_BUTTONS:
			layout.buttons.append({"id": item.id, "res": item.res, "blocks": 3,
				"rect": Rect2i(item.x, item.y, 46, 22)})
	# Never let missing or unusable art create invisible confirmation targets.
	for item in [layout.frame] + layout.buttons:
		var art := load_surface(item.res)
		var rect: Rect2i = item.rect
		var blocks := int(item.get("blocks", 1))
		if art == null or not art.is_valid() or art.get_width() != rect.size.x or art.get_height() != rect.size.y * blocks:
			return false
		if not art.image.get_region(Rect2i(Vector2i.ZERO, rect.size)).get_used_rect().has_area():
			return false
		# THyRGBBtn.ChangeState (4DC2C4): PatFocus and PatDown are counts.
		item.pat_focus = 1
		item.pat_down = 2
	_map_exit_layout = layout
	return true


func _parse_map_exit(form: Dictionary) -> Dictionary:
	if form.get("class", "") != "TExitUnit":
		return {}
	var spec := form.duplicate(true)
	var nodes := {}
	for child in spec.get("children", []):
		var name := String(child.get("name", ""))
		if nodes.has(name):
			return {}
		nodes[name] = child
		if name in ["ExitFrame", "ExitYes", "ExitNo"]:
			var props: Dictionary = child.get("props", {})
			props["Text"] = name + ".png"
			if name != "ExitFrame" and (props.get("OnClick", "") != name + "Click" or props.get("NumBlock", 1) != 3):
				return {}
	var layout := _parse_title_modal(spec, nodes, "ExitWin", "ExitFrame",
		{"ExitYesClick": "yes", "ExitNoClick": "no"}, false)
	if layout.is_empty():
		return {}
	var frame: Rect2i = layout.frame.rect
	if not Rect2i(0, 0, WIDTH, HEIGHT).encloses(frame) or not layout.frame.visible or layout.frame.blocks != 1:
		return {}
	for button in layout.buttons:
		if not frame.encloses(button.rect) or not button.visible or not button.interactive or button.blocks != 3:
			return {}
	var first: Rect2i = layout.buttons[0].rect
	return {} if first.intersects(layout.buttons[1].rect) else layout


func render_map_exit(hover: String, pressed: String) -> void:
	_draw_title_component(_map_exit_layout.frame, "", "")
	for button in _map_exit_layout.buttons:
		_draw_title_component(button, hover, pressed)
	framebuffer.present()


func hit_test_map_exit(pos: Vector2i) -> String:
	for button in _map_exit_layout.get("buttons", []):
		if button.rect.has_point(pos):
			return button.id
	return ""


func _parse_title_root(form: Dictionary, components: Dictionary) -> Dictionary:
	var host: Dictionary = components.get("TitleMenuPanel", {})
	var panel: Dictionary = components.get("TitleMenu", {})
	var host_props: Dictionary = host.get("props", {})
	var panel_props: Dictionary = panel.get("props", {})
	if form.get("class", "") != "TTitleMenu" or host.get("class", "") != "THyRGBPanel" \
			or panel.get("class", "") != "THyRGBPanel" or panel_props.get("Parent", "") != "TitleMenuPanel":
		return {}
	var background := _title_component_descriptor(panel_props, _hy_offset(host_props))
	if background.is_empty():
		return {}
	background["visible"] = bool(background["visible"]) and bool(host_props.get("Visible", true))
	var rect: Rect2i = background["rect"]
	# The nine native title buttons declare 8×8 but are sized from loaded
	# sprite frames at runtime. ExeTimeText/ScrTimeText are authored hidden
	# diagnostics, outside this roster of known button actions.
	var buttons := _parse_title_buttons(form, "TitleMenu", rect.position, TITLE_ROOT_ACTIONS, true)
	return {"background": background, "buttons": buttons} if not buttons.is_empty() else {}


func _parse_title_modal(form: Dictionary, components: Dictionary, window_name: String,
		frame_name: String, actions: Dictionary, auto_size_buttons: bool) -> Dictionary:
	var window: Dictionary = components.get(window_name, {})
	var frame: Dictionary = components.get(frame_name, {})
	var frame_props: Dictionary = frame.get("props", {})
	if window.get("class", "") != "THyRGBPanel" or frame.get("class", "") != "THyRGBPanel" \
			or frame_props.get("Parent", "") != window_name:
		return {}
	var window_props: Dictionary = window.get("props", {})
	var frame_descriptor := _title_component_descriptor(frame_props, _hy_offset(window_props))
	if frame_descriptor.is_empty():
		return {}
	var frame_rect: Rect2i = frame_descriptor["rect"]
	var buttons := _parse_title_buttons(form, frame_name, frame_rect.position, actions, auto_size_buttons)
	if buttons.is_empty():
		return {}
	# SideWin and ExitWin start hidden in the authored form. The host's active
	# modal state makes the window visible without overriding its children.
	return {"frame": frame_descriptor, "buttons": buttons}


func _parse_title_buttons(form: Dictionary, parent: String, origin: Vector2i,
		actions: Dictionary, auto_size: bool) -> Array[Dictionary]:
	var buttons: Array[Dictionary] = []
	var seen := {}
	for child in form.get("children", []):
		var props: Dictionary = child.get("props", {})
		if child.get("class", "") != "THyRGBBtn" or props.get("Parent", "") != parent:
			continue
		var action: String = actions.get(props.get("OnClick", ""), "")
		if action.is_empty() or seen.has(action):
			buttons.clear()
			return buttons
		var descriptor := _title_component_descriptor(props, origin, auto_size)
		if descriptor.is_empty():
			buttons.clear()
			return buttons
		if form.get("class") == "TTitleMenu":
			# THyRGBBtn.ChangeState (4DC2C4): DFM Pat* are counts, not
			# indices. SideWin and ExitWin follow the same rule as the root.
			var normal := maxi(1, int(props.get("PatNormal", 1)))
			var focus := maxi(0, int(props.get("PatFocus", 0)))
			var selected := maxi(0, int(props.get("PatSelected", 0)))
			descriptor.pat_normal = 0
			descriptor.pat_focus = normal if focus else 0
			descriptor.pat_down = normal + focus + selected if int(props.get("PatDown", 0)) > 0 else descriptor.pat_focus
		descriptor["id"] = action
		buttons.append(descriptor)
		seen[action] = true
	if seen.size() != actions.size():
		buttons.clear()
	return buttons


func _hy_offset(props: Dictionary) -> Vector2i:
	return Vector2i(int(props.get("OffsetX", 0)), int(props.get("OffsetY", 0)))


func _title_component_descriptor(props: Dictionary, parent_origin: Vector2i, default_auto_size: bool = false) -> Dictionary:
	var filename := String(props.get("Text", ""))
	var size := Vector2i(int(props.get("SizeX", 0)), int(props.get("SizeY", 0)))
	var auto_size := bool(props.get("AutoSize", default_auto_size))
	if filename.is_empty() or filename.get_file() != filename or filename.contains("\\") \
			or (not auto_size and (size.x <= 0 or size.y <= 0)):
		return {}
	return {
		"rect": Rect2i(parent_origin + _hy_offset(props), size),
		"res": "SR/" + filename.get_basename(),
		"blocks": maxi(1, int(props.get("NumBlock", 1))),
		"auto_size": auto_size,
		"pat_normal": int(props.get("PatNormal", 0)),
		"pat_focus": int(props.get("PatFocus", 0)),
		"pat_down": int(props.get("PatDown", 0)),
		"visible": bool(props.get("Visible", true)),
		"interactive": bool(props.get("MouseControl", true)) and bool(props.get("Enabled", true)),
	}


func _title_modal_layout(modal: String) -> Dictionary:
	var authored: Dictionary = _dfm_modals.get(modal, {})
	if not authored.is_empty():
		return authored
	# Preserve support for installations that do not include a usable EXE.
	var buttons: Array[Dictionary] = []
	var fallback := HyOriginalLayout.SIDE_BUTTONS if modal == "side" else HyOriginalLayout.EXIT_BUTTONS
	for old in fallback:
		buttons.append({
			"id": old["id"],
			"res": old["res"],
			"rect": Rect2i(int(old["x"]), int(old["y"]), 0, 0),
			"blocks": old["blocks"],
			"pat_focus": 1, "pat_down": 2,
		})
	var frame_art := HyOriginalLayout.SIDE_FRAME_RES if modal == "side" else HyOriginalLayout.EXIT_FRAME_RES
	var frame_pos := HyOriginalLayout.SIDE_FRAME_POS if modal == "side" else HyOriginalLayout.EXIT_FRAME_POS
	return {"frame": {"res": frame_art, "rect": Rect2i(frame_pos, Vector2i.ZERO)}, "buttons": buttons}


func _title_component_rect(component: Dictionary, art: UrgalSurface) -> Rect2i:
	var rect: Rect2i = component["rect"]
	if bool(component.get("auto_size", false)) or not rect.has_area():
		# Title and SideWin buttons have 8×8 designer placeholders. Their loaded
		# sprite frames set the on-screen size unless AutoSize is disabled.
		rect.size = Vector2i(art.get_width(), int(art.get_height() / int(component.get("blocks", 1))))
	return rect


func _draw_title_component(component: Dictionary, hovered_id: String, pressed_id: String) -> void:
	var art := load_surface(String(component["res"]))
	if art == null or not art.is_valid():
		return
	var rect := _title_component_rect(component, art)
	var blocks := int(component.get("blocks", 1))
	var index := int(component.get("pat_normal", 0))
	var action := String(component.get("id", ""))
	if not action.is_empty():
		if action == pressed_id:
			index = int(component.get("pat_down", 0))
		elif action == hovered_id:
			index = int(component.get("pat_focus", 0))
	var art_height := int(art.get_height() / blocks)
	var draw_size := Vector2i(mini(rect.size.x, art.get_width()), mini(rect.size.y, art_height))
	var src := Rect2i(Vector2i(0, clampi(index, 0, blocks - 1) * art_height), draw_size)
	_blit_title_alpha(art.image, src, rect.position)


func _blit_title_alpha(art: Image, src: Rect2i, pos: Vector2i) -> void:
	# THyRGBPanel.Draw -> HyAlphaMask -> RGBAlphaOutChannel32 (004C5554).
	# The scalar path rounds alpha up to seven bits, then arithmetic-shifts
	# a signed product. Use it for Hy panels, not the shared surface.
	var target := framebuffer.surface.image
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


func _title_root_layout() -> Dictionary:
	if not _dfm_title_root.is_empty():
		return _dfm_title_root
	if _legacy_title_root.is_empty():
		var buttons: Array[Dictionary] = []
		for old in HyOriginalLayout.TITLE_BUTTONS:
			buttons.append({
				"id": old["id"], "res": old["res"],
				"rect": Rect2i(int(old["x"]), int(old["y"]), 0, 0),
				"blocks": old["blocks"], "pat_focus": 1, "pat_down": 1 + int(old["pat_focus"]),
			})
		_legacy_title_root = {
			"background": {"res": HyOriginalLayout.TITLE_BG, "rect": Rect2i()},
			"buttons": buttons,
		}
	return _legacy_title_root


func _visible_title_buttons(layout: Dictionary) -> Array[Dictionary]:
	var buttons: Array[Dictionary] = []
	if not bool(layout["background"].get("visible", true)):
		return buttons
	for button in layout["buttons"]:
		# Native title entry assigns Music visibility after loading the form.
		var visible := title_music_visible if button["id"] == "music" else bool(button.get("visible", true))
		if visible:
			buttons.append(button)
	return buttons


func get_title_action_ids() -> PackedStringArray:
	var actions := PackedStringArray()
	for button in _visible_title_buttons(_title_root_layout()):
		if bool(button.get("interactive", true)):
			actions.append(String(button["id"]))
	return actions


# The game saves the covered pixels before drawing the cursor, then restores
# them before reusing the backbuffer. Keep the presented frame capturable.
func move_title_cursor(pos: Vector2i) -> bool:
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
	_blit_title_alpha(art.image, Rect2i(Vector2i.ZERO, size), _title_cursor_pos)


func render_title_screen(hovered_id: String = "", pressed_id: String = "", modal: String = "") -> bool:
	if framebuffer == null or framebuffer.surface == null:
		return false
	var root_layout := _title_root_layout()
	var background: Dictionary = root_layout["background"]
	clear()
	if bool(background.get("visible", true)):
		var title_bg := load_surface(String(background["res"]))
		if title_bg == null:
			return false
		var rect := _title_component_rect(background, title_bg)
		var size := Vector2i(mini(rect.size.x, title_bg.get_width()), mini(rect.size.y, title_bg.get_height()))
		framebuffer.surface.blit_rect(title_bg, Rect2i(Vector2i.ZERO, size), rect.position)

	for button in _visible_title_buttons(root_layout):
		_draw_title_component(button, hovered_id if modal.is_empty() else "", pressed_id if modal.is_empty() else "")

	if modal in ["side", "exit"]:
		var layout := _title_modal_layout(modal)
		var frame: Dictionary = layout["frame"]
		if bool(frame.get("visible", true)):
			_draw_title_component(frame, "", "")
			for item in layout["buttons"]:
				if bool(item.get("visible", true)):
					_draw_title_component(item, hovered_id, pressed_id)

	_draw_title_cursor()
	framebuffer.present()
	return true


func hit_test_title(logical_pos: Vector2i, modal: String = "") -> String:
	if logical_pos.x < 0 or logical_pos.y < 0:
		return ""
	if modal in ["side", "exit"]:
		var layout := _title_modal_layout(modal)
		if not bool(layout["frame"].get("visible", true)):
			return ""
		var buttons: Array[Dictionary] = layout["buttons"]
		# Hit the topmost component if authored buttons overlap.
		for i in range(buttons.size() - 1, -1, -1):
			var item := buttons[i]
			if not bool(item.get("visible", true)) or not bool(item.get("interactive", true)):
				continue
			var art := load_surface(String(item["res"]))
			if art != null and art.is_valid() and _title_component_rect(item, art).has_point(logical_pos):
				return String(item["id"])
		return ""

	var buttons := _visible_title_buttons(_title_root_layout())
	for i in range(buttons.size() - 1, -1, -1):
		var button := buttons[i]
		if not bool(button.get("interactive", true)):
			continue
		var art := load_surface(String(button["res"]))
		if art != null and art.is_valid() and _title_component_rect(button, art).has_point(logical_pos):
			return String(button["id"])
	return ""


# =============================================================================
# 2. TStageUnit Transitions & Live Sreffect Rain Overlay (Slice E)
# =============================================================================

func snapshot_stage_for_transition(prev_state: Dictionary, transition_id: int) -> void:
	if _prev_stage_surface == null:
		_prev_stage_surface = UrgalSurface.new(WIDTH, HEIGHT, Color(0, 0, 0, 1))
	_render_stage_to(_prev_stage_surface, prev_state)
	_transition_id = transition_id
	_transition_progress = 0.0


func set_transition_progress(progress: float) -> void:
	_transition_progress = clampf(progress, 0.0, 1.0)
	if _transition_progress >= 1.0:
		_transition_id = -1


func is_transition_active() -> bool:
	return _prev_stage_surface != null and _transition_progress < 1.0


func _render_stage_to(target: UrgalSurface, state: Dictionary) -> void:
	if target == null or not target.is_valid():
		return
	var bg_id: int = int(state.get("bg_id", -2))
	var bg_entry: String = String(state.get("bg_entry", ""))
	if bg_entry != "":
		var bg := load_surface("EvBG/" + bg_entry)
		if bg != null:
			target.blit_rect(bg, Rect2i(0, 0, mini(WIDTH, bg.get_width()), mini(HEIGHT, bg.get_height())), Vector2i.ZERO)
			_last_bg_surface = bg
		else:
			target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(0, 0, 0, 1))
	elif bg_id == -3:
		target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(1, 1, 1, 1))
	elif bg_id >= 0:
		var bg := _resolve_bg_surface(bg_id)
		if bg != null:
			target.blit_rect(bg, Rect2i(0, 0, mini(WIDTH, bg.get_width()), mini(HEIGHT, bg.get_height())), Vector2i.ZERO)
			_last_bg_surface = bg
		else:
			target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(0, 0, 0, 1))
	else:
		target.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), Color(0, 0, 0, 1))

	# Background Rain Layer (exact script_engine.c FUN_0042d9d8 case 1: behind characters; skipped in Simple effect_mode=1)
	if bool(state.get("rain_active", false)) and int(state.get("effect_mode", 0)) == 0:
		var rt := float(state.get("rain_time", 0.0))
		if _last_rain_time >= 0.0 and rt > _last_rain_time:
			rain_effect.step(rt - _last_rain_time)
		_last_rain_time = rt
		rain_effect.render_layer(target, int(state.get("rain_level", 1)), false)

	# 3-Slot Character Layer (Right, Left, Center matching TStageUnit paint order)
	var chars: Array = state.get("chars", [-1, -1, -1])
	if chars.size() == 3:
		for slot_idx in [2, 0, 1]:
			var cid: int = int(chars[slot_idx])
			if cid >= 0:
				var csurf := _resolve_char_surface(cid)
				if csurf != null:
					var dx := 0
					if slot_idx == 1: # Center
						dx = int((WIDTH - csurf.get_width()) / 2)
					elif slot_idx == 0: # Left
						dx = clampi(int(WIDTH / 4 - csurf.get_width() / 2), 0, WIDTH - csurf.get_width())
					else: # Right
						dx = clampi(int(WIDTH * 3 / 4 - csurf.get_width() / 2), 0, WIDTH - csurf.get_width())
					var dy := HEIGHT - csurf.get_height()
					target.blit_alpha(csurf, Rect2i(0, 0, csurf.get_width(), csurf.get_height()), Vector2i(dx, dy))


func _render_rain_overlay(target: UrgalSurface, rain_level: int, rain_time: float, _effect_mode: int) -> void:
	## Exact SR.exe Sreffect Foreground Rain Layer (script_engine.c FUN_0042e0a0 case 1: indices 64..64+count-1).
	if target == null or not target.is_valid():
		return
	if _last_rain_time >= 0.0 and rain_time > _last_rain_time:
		rain_effect.step(rain_time - _last_rain_time)
	_last_rain_time = rain_time
	rain_effect.render_layer(target, rain_level, true)


# =============================================================================
# 3. TStageUnit + TSubWinUnit (Exact 640x480 AVG Compositing + Hit-Testing)
# =============================================================================

func render_avg_frame(state: Dictionary) -> bool:
	if framebuffer == null or framebuffer.surface == null:
		return false

	# 1-2. Stage Layer (BG + 3-Slot Chars) with optional live FadeMask00..16 rule-wipe / crossfade
	if is_transition_active():
		if _next_stage_surface == null:
			_next_stage_surface = UrgalSurface.new(WIDTH, HEIGHT, Color(0, 0, 0, 1))
		_render_stage_to(_next_stage_surface, state)
		framebuffer.surface.blit_rect(_prev_stage_surface, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO)
		var prog_byte := clampi(int(_transition_progress * 255.0), 0, 255)
		var mask_path := HyOriginalLayout.get_fade_mask_path(_transition_id)
		var mask := load_surface(mask_path) if not mask_path.is_empty() else null
		if mask != null:
			framebuffer.surface.blit_mask_wipe(_next_stage_surface, mask, prog_byte)
		else:
			framebuffer.surface.blit_alpha(_next_stage_surface, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO, prog_byte)
	else:
		_render_stage_to(framebuffer.surface, state)

	# 2.5. Live Sreffect Rain Overlay (0x69 RAIN_LEVEL / 0x6A RAIN_ON)
	if bool(state.get("rain_active", false)):
		_render_rain_overlay(
			framebuffer.surface,
			int(state.get("rain_level", 1)),
			float(state.get("rain_time", 0.0)),
			int(state.get("effect_mode", 0))
		)

	# 3. DateWin & TimeWin (original CalDateNum / CalTimeNum bitmaps)
	var month: int = int(state.get("date_month", 0))
	var day: int = int(state.get("date_day", 0))
	if month > 0 and day > 0:
		_render_date_win(month, day, int(state.get("weekday", 0)))
	var hour: int = int(state.get("time_hour", -1))
	var minute: int = int(state.get("time_minute", -1))
	if hour >= 0 and minute >= 0:
		_render_time_win(hour, minute)

	var place_tick := int(state.get("place_tick", -1))
	if place_tick >= 0 and place_tick < PLACE_HIDE_TICK:
		_render_place_label(int(state.get("place_label_id", 0)), place_tick)

	# 4. TSubWinUnit: NovelWin OR MesWin
	var novel_mode: bool = bool(state.get("novel_mode", false))
	var mes_visible: bool = bool(state.get("mes_visible", true))
	var mes_text: String = String(state.get("message", ""))
	var visible_chars: int = int(state.get("visible_chars", -1))
	var waiting_click: bool = bool(state.get("waiting_click", false))
	var anim_tick: int = int(state.get("anim_tick", 0))
	var mes_alpha: int = clampi(int(state.get("mes_alpha", 215)), 40, 255)

	if mes_visible:
		if novel_mode:
			var film := UrgalSurface.new(WIDTH, HEIGHT, Color(0.0, 0.0, 0.05, 0.55))
			framebuffer.surface.blit_alpha(film, Rect2i(0, 0, WIDTH, HEIGHT), Vector2i.ZERO, 140)
			if not mes_text.is_empty():
				font.draw_text_wrapped(framebuffer.surface, mes_text, HyOriginalLayout.NOVEL_TEXT_RECT, Color.WHITE, Color(0, 0, 0, 0.85), HyOriginalLayout.MES_LINE_HEIGHT, visible_chars)
			if waiting_click:
				var mw := load_surface(HyOriginalLayout.MES_WAIT_SPR["res"])
				if mw != null:
					var f := int(anim_tick / 3) % int(HyOriginalLayout.MES_WAIT_SPR["blocks"])
					blit_sprite_block(mw, f, int(HyOriginalLayout.MES_WAIT_SPR["blocks"]), HyOriginalLayout.NOVEL_WAIT_POS)
		else:
			var mes_back := load_surface(HyOriginalLayout.MES_BACK_RES)
			if mes_back != null:
				framebuffer.surface.blit_alpha(mes_back, Rect2i(0, 0, mes_back.get_width(), mes_back.get_height()), HyOriginalLayout.MES_WIN_POS, mes_alpha)
			var mes_frame := load_surface(HyOriginalLayout.MES_FRAME_RES)
			if mes_frame != null:
				framebuffer.surface.blit_alpha(mes_frame, Rect2i(0, 0, mes_frame.get_width(), mes_frame.get_height()), HyOriginalLayout.MES_WIN_POS)
			var mes_rain := load_surface(HyOriginalLayout.MES_RAIN_RES)
			if mes_rain != null:
				framebuffer.surface.blit_rect(mes_rain, Rect2i(0, 0, mes_rain.get_width(), mes_rain.get_height()), HyOriginalLayout.MES_RAIN_POS)

			var hovered_btn := String(state.get("hovered_btn", ""))
			var auto_on := bool(state.get("auto_mode", false))
			var skip_on := bool(state.get("skip_mode", false))
			_draw_mes_btn(HyOriginalLayout.MES_LOOK_BTN, 1 if hovered_btn == "hide" else 0)
			var auto_f := _mes_frame(auto_on, hovered_btn == "auto", int(state.get("auto_anim_tick", 0)))
			_draw_mes_btn(HyOriginalLayout.MES_AUTO_BTN, auto_f)
			var skip_f := _mes_frame(skip_on, hovered_btn == "skip", int(state.get("skip_anim_tick", 0)))
			_draw_mes_btn(HyOriginalLayout.MES_SKIP_BTN, skip_f, anim_tick)

			if not mes_text.is_empty():
				font.draw_text_wrapped(framebuffer.surface, mes_text, HyOriginalLayout.MES_TEXT_RECT, Color.WHITE, Color(0, 0, 0, 0.85), HyOriginalLayout.MES_LINE_HEIGHT, visible_chars)

			if waiting_click:
				var mw := load_surface(HyOriginalLayout.MES_WAIT_SPR["res"])
				if mw != null:
					var f := int(anim_tick / 3) % int(HyOriginalLayout.MES_WAIT_SPR["blocks"])
					blit_sprite_block(mw, f, int(HyOriginalLayout.MES_WAIT_SPR["blocks"]), Vector2i(int(HyOriginalLayout.MES_WAIT_SPR["x"]), int(HyOriginalLayout.MES_WAIT_SPR["y"])))

	# 5. SelWin (Choice Modal at (50, 180))
	var choices: PackedStringArray = state.get("choices", PackedStringArray())
	if not choices.is_empty():
		var sel_win := load_surface(HyOriginalLayout.SEL_WIN_RES)
		if sel_win != null:
			framebuffer.surface.blit_alpha(sel_win, Rect2i(0, 0, sel_win.get_width(), sel_win.get_height()), HyOriginalLayout.SEL_WIN_POS)
		var sel_idx: int = clampi(int(state.get("selected_choice", 0)), 0, choices.size() - 1)
		var sel_cur := load_surface(HyOriginalLayout.SEL_CUR_RES)
		if sel_cur != null:
			var cy := HyOriginalLayout.SEL_TEXT_RECT.position.y + sel_idx * HyOriginalLayout.SEL_ROW_HEIGHT
			framebuffer.surface.blit_alpha(sel_cur, Rect2i(0, 0, sel_cur.get_width(), sel_cur.get_height()), Vector2i(HyOriginalLayout.SEL_TEXT_RECT.position.x, cy))
		for i in range(choices.size()):
			if not SR01ScriptVM.choice_enabled(choices, i):
				continue
			var row_rect := Rect2i(
				HyOriginalLayout.SEL_TEXT_RECT.position.x,
				HyOriginalLayout.SEL_TEXT_RECT.position.y + i * HyOriginalLayout.SEL_ROW_HEIGHT,
				HyOriginalLayout.SEL_TEXT_RECT.size.x,
				HyOriginalLayout.SEL_ROW_INK_HEIGHT
			)
			font.draw_text_wrapped(framebuffer.surface, choices[i], row_rect, Color.WHITE, Color(0, 0, 0, 0.85), HyOriginalLayout.SEL_ROW_HEIGHT)

	framebuffer.present()
	return true


func hit_test_avg(logical_pos: Vector2i, state: Dictionary) -> Dictionary:
	if logical_pos.x < 0 or logical_pos.y < 0:
		return {"type": "none"}
	var choices: PackedStringArray = state.get("choices", PackedStringArray())
	if not choices.is_empty():
		for i in range(choices.size()):
			if not SR01ScriptVM.choice_enabled(choices, i):
				continue
			var row_rect := Rect2i(
				HyOriginalLayout.SEL_TEXT_RECT.position.x,
				HyOriginalLayout.SEL_TEXT_RECT.position.y + i * HyOriginalLayout.SEL_ROW_HEIGHT,
				HyOriginalLayout.SEL_TEXT_RECT.size.x,
				HyOriginalLayout.SEL_ROW_INK_HEIGHT
			)
			if row_rect.has_point(logical_pos):
				return {"type": "choice", "index": i}
		return {"type": "none"}

	if bool(state.get("mes_visible", true)) and not bool(state.get("novel_mode", false)):
		for btn in [HyOriginalLayout.MES_LOOK_BTN, HyOriginalLayout.MES_AUTO_BTN, HyOriginalLayout.MES_SKIP_BTN]:
			var r := Rect2i(int(btn["x"]), int(btn["y"]), int(btn["w"]), int(btn["h"]))
			if r.has_point(logical_pos):
				return {"type": "button", "id": String(btn["id"])}
	return {"type": "advance"}


static func _mes_frame(selected: bool, hover: bool, tick: int) -> int:
	# 4DC2C4/4DC184: one normal, one focus, three selected frames.
	# TSubWinUnit AnimeWait=3, batRoundtrip. Use existing AVG ticks.
	if selected:
		return [2, 3, 4, 3][int(tick / 3) % 4]
	return 1 if hover else 0


func _draw_mes_btn(btn: Dictionary, frame: int, anim_tick: int = 0) -> void:
	# PanelCreate (430D58) uses the full DFM Text. MesHide and MesSkip
	# also have earlier same-stem BMP entries with different geometry.
	var stem := String(btn.res)
	var art := load_surface(stem + ".png")
	var blocks := int(btn.blocks)
	var width := int(btn.w)
	if art == null:
		art = load_surface(stem) # Legacy provider or loose, extensionless art.
		if art != null and art.is_valid() and btn.id in ["hide", "skip"] and art.image.get_size() == Vector2i(16, 68):
			width = 16
			blocks = 4
			if btn.id == "skip" and frame >= 2:
				frame = 2 + int(anim_tick / 3) % 2
	if art != null and art.is_valid() and art.image.get_size() == Vector2i(width, blocks * int(btn.h)):
		blit_sprite_block(art, frame, blocks, Vector2i(btn.x, btn.y))


static func place_path(label_id: int) -> String:
	# 00433720: AvgPlace%02d.png. HyPack exposes the extensionless stem.
	return "SR/AvgPlace%02d" % label_id


func _render_place_label(label_id: int, tick: int) -> void:
	var art := load_surface(place_path(label_id))
	if art == null:
		return
	var distance := maxi(8 - tick, maxi(0, tick - 70))
	var x := 65 - (((art.get_width() + 65) * distance) >> 3)
	framebuffer.surface.blit_alpha(art, Rect2i(0, 0, art.get_width(), art.get_height()), Vector2i(x, 65))


func _render_date_win(month: int, day: int, weekday: int) -> void:
	var nums := load_surface("SR/CalDateNum")
	var slash := load_surface("SR/CalSlash")
	var week := load_surface("SR/CalWeek")
	if nums != null:
		if month >= 10:
			blit_sprite_block(nums, int(month / 10) % 10, 10, HyOriginalLayout.DATE_MONTH1_POS)
		blit_sprite_block(nums, month % 10, 10, HyOriginalLayout.DATE_MONTH2_POS)
		if day >= 10:
			blit_sprite_block(nums, int(day / 10) % 10, 10, HyOriginalLayout.DATE_DAY1_POS)
		blit_sprite_block(nums, day % 10, 10, HyOriginalLayout.DATE_DAY2_POS)
	if slash != null:
		framebuffer.surface.blit_alpha(slash, Rect2i(0, 0, slash.get_width(), slash.get_height()), HyOriginalLayout.DATE_SLASH_POS)
	if week != null:
		blit_sprite_block(week, weekday % 7, 7, HyOriginalLayout.DATE_WEEK_POS)


func _render_time_win(hour: int, minute: int) -> void:
	var nums := load_surface("SR/CalTimeNum")
	var colon := load_surface("SR/CalColon")
	if nums != null:
		blit_sprite_block(nums, int(hour / 10) % 10, 10, HyOriginalLayout.TIME_HOUR1_POS)
		blit_sprite_block(nums, hour % 10, 10, HyOriginalLayout.TIME_HOUR2_POS)
		blit_sprite_block(nums, int(minute / 10) % 10, 10, HyOriginalLayout.TIME_MIN1_POS)
		blit_sprite_block(nums, minute % 10, 10, HyOriginalLayout.TIME_MIN2_POS)
	if colon != null:
		framebuffer.surface.blit_alpha(colon, Rect2i(0, 0, colon.get_width(), colon.get_height()), HyOriginalLayout.TIME_COLON_POS)


func _resolve_bg_surface(bg_id: int) -> UrgalSurface:
	for pat in ["EvBG/srbg%03d", "EvBG/srbg%04d", "EvCG/srbg%03d"]:
		var s := load_surface(pat % bg_id)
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
