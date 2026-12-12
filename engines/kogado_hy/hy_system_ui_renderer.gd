class_name HySystemUiRenderer
extends RefCounted

## 100% Original-Faithful 640x480 Pixel Renderer & Hit-Tester for Slice C System Screens:
##   1. TSubWinUnit.MenuWin (Menu01..09 in-game right-click menu)
##   2. TSaveMenu (SaveSaveScreen / SaveLoadScreen + 10-row slot list + scroll + buttons)
##   3. TConfigMenu (CfgBack + CfgParts 552x224 atlas + CfgMesBox opacity preview)
##   4. TSubWinUnit.NovelWin Backlog (BacklogBar/Up/Down/Pos + HyBitmapFont dialogue log)
## ZERO Godot Control widgets inside the game viewport.

const MenuWin := preload("res://engines/kogado_hy/hy_menu_win.gd")
var menu_win := MenuWin.new()
const SaveLayout := preload("res://engines/kogado_hy/hy_save_menu_layout.gd")
var save_layout := SaveLayout.new()
var surface_renderer: HySurfaceRenderer = null
var _menu_dim_overlay: UrgalSurface = null
var _backlog_dim_overlay: UrgalSurface = null


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr


# ==============================================================================
# 1. TSubWinUnit.MenuWin (Menu01..09)
# ==============================================================================

func render_menu_win() -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	# Retain the port's existing backdrop; native dimming has not been verified.
	if _menu_dim_overlay == null:
		_menu_dim_overlay = UrgalSurface.new(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H, Color(0.0, 0.0, 0.0, 0.35))
	dst.blit_alpha(_menu_dim_overlay, Rect2i(0, 0, HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H), Vector2i.ZERO)
	for row in menu_win.get_paint_rows():
		var art := surface_renderer.load_surface(String(row["asset"]))
		if art == null or not art.is_valid():
			continue
		var rect: Rect2i = row["rect"]
		var frame_h := int(art.get_height() / int(row["blocks"]))
		var size := Vector2i(mini(rect.size.x, art.get_width()), mini(rect.size.y, frame_h))
		if size.x > 0 and size.y > 0:
			dst.blit_alpha(art, Rect2i(Vector2i(0, frame_h * int(row["frame"])), size), rect.position)
	surface_renderer.framebuffer.present()
	return true


func hit_test_menu_win(logical_pos: Vector2i) -> String:
	return menu_win.hit_test(logical_pos)


# ==============================================================================
# 2. TSaveMenu (Save / Load 640x480)
# ==============================================================================

func set_save_form(form: Dictionary) -> void:
	if surface_renderer != null:
		save_layout.set_form(form, surface_renderer.load_surface)


func render_save_load(is_save_mode: bool, slots_meta: Array[Dictionary], scroll_top: int, selected_slot: int, hovered_id: String = "", pressed_id: String = "") -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	var bg_path := "SR/SaveSaveScreen" if is_save_mode else "SR/SaveLoadScreen"
	var bg := surface_renderer.load_surface(bg_path)
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.92, 0.94, 0.96, 1.0))

	# Highlight selected row with SaveSelect.png (282x20)
	var sel_surf := surface_renderer.load_surface("SR/SaveSelect")
	var font := surface_renderer.font
	for row in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var slot_idx := scroll_top + row
		if slot_idx < 0 or slot_idx >= HyOriginalLayout.SAVE_TOTAL_SLOTS:
			continue
		var descriptor := save_layout.rows[row]
		if not bool(descriptor["visible"]):
			continue
		var rect: Rect2i = descriptor["rect"]
		var rx := rect.position.x
		var ry := rect.position.y
		if slot_idx == selected_slot and sel_surf != null and sel_surf.is_valid():
			dst.blit_alpha(sel_surf, Rect2i(0, 0, sel_surf.get_width(), sel_surf.get_height()), Vector2i(rx, ry + 1))

		var meta: Dictionary = slots_meta[slot_idx] if slot_idx < slots_meta.size() else {}
		var has_data := bool(meta.get("exists", false))
		# Match real SR.exe TSaveMenu format: right-aligned ' 1'..'10', blank empty rows, full 'MM/DD HH:MM'
		var left_txt := "%2d" % (slot_idx + 1)
		var right_txt := ""
		if has_data:
			left_txt = "%2d %02d/%02d %02d:%02d" % [
				slot_idx + 1,
				int(meta.get("month", 0)),
				int(meta.get("day", 0)),
				int(meta.get("hour", 0)),
				int(meta.get("minute", 0)),
			]
			right_txt = String(meta.get("mtime_str", "SCR%04d" % int(meta.get("script_id", 1))))
		if font != null:
			var col := Color(0.05, 0.05, 0.08, 1.0)
			font.draw_text_wrapped(dst, left_txt, Rect2i(rx + 4, ry + 1, HyOriginalLayout.SAVE_INFO_W + 24, 20), col, Color(1, 1, 1, 0.0), 16)
			if not right_txt.is_empty():
				font.draw_text_wrapped(dst, right_txt, Rect2i(rx + HyOriginalLayout.SAVE_FILE_INFO_OFFSET_X + 10, ry + 4, 118, 16), col, Color(1, 1, 1, 0.0), 12)

	# Scrollbar Up / Bar / Down
	var up_surf := surface_renderer.load_surface("SR/SaveScrollUp")
	if up_surf != null:
		surface_renderer.blit_sprite_block(up_surf, 2 if pressed_id == "scroll_up" else (1 if hovered_id == "scroll_up" else 0), 4, HyOriginalLayout.SAVE_UP_RECT.position)
	var dn_surf := surface_renderer.load_surface("SR/SaveScrollDown")
	if dn_surf != null:
		surface_renderer.blit_sprite_block(dn_surf, 2 if pressed_id == "scroll_down" else (1 if hovered_id == "scroll_down" else 0), 4, HyOriginalLayout.SAVE_DOWN_RECT.position)
	var bar_surf := save_layout.rail_atlas(surface_renderer.load_surface)
	if bar_surf != null:
		var thumb := save_layout.thumb_rect(scroll_top)
		surface_renderer.blit_sprite_block(bar_surf, 1 if hovered_id == "scroll_thumb" else 0, 2, thumb.position)

	# Draw and hit-test the same mode-selected DFM buttons.
	var can_act := selected_slot >= 0 and selected_slot < slots_meta.size() and (is_save_mode or bool(slots_meta[selected_slot].get("exists", false)))
	for action in ["action", "close"]:
		var button := save_layout.button(action, is_save_mode)
		if not bool(button["visible"]):
			continue
		var rect: Rect2i = button["rect"]
		var enabled: bool = bool(button["enabled"]) and (action != "action" or can_act)
		var block := 3 if not enabled else (2 if pressed_id == action else (1 if hovered_id == action else 0))
		surface_renderer.blit_sprite_block(surface_renderer.load_surface(String(button["asset"])), block, int(button["blocks"]), rect.position)

	surface_renderer.framebuffer.present()
	return true


func hit_test_save_load(logical_pos: Vector2i, scroll_top: int, is_save_mode: bool = true) -> Dictionary:
	for action in ["action", "close"]:
		var button := save_layout.button(action, is_save_mode)
		var rect: Rect2i = button["rect"]
		if bool(button["visible"]) and bool(button["interactive"]) and rect.has_point(logical_pos):
			return {"type": action}
	if surface_renderer != null and save_layout.rail_atlas(surface_renderer.load_surface) != null:
		var rail_hit := save_layout.scroll_hit(logical_pos, scroll_top)
		if not rail_hit.is_empty():
			return {"type": rail_hit}
	if HyOriginalLayout.SAVE_UP_RECT.has_point(logical_pos):
		return {"type": "scroll_up"}
	if HyOriginalLayout.SAVE_DOWN_RECT.has_point(logical_pos):
		return {"type": "scroll_down"}
	for row in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var descriptor := save_layout.rows[row]
		var rect: Rect2i = descriptor["rect"]
		if bool(descriptor["visible"]) and bool(descriptor["interactive"]) and rect.has_point(logical_pos):
			return {"type": "slot", "slot": scroll_top + row}
	return {"type": "none"}


# ==============================================================================
# 3. TConfigMenu (CfgBack + CfgParts + CfgMesBox)
# ==============================================================================

func render_config(cfg: HyConfigState, hovered_id: String = "") -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null or cfg == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	var bg := surface_renderer.load_surface("SR/CfgBack")
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.95, 0.95, 0.96, 1.0))

	var parts := surface_renderer.load_surface("SR/CfgParts")
	if parts != null and parts.is_valid():
		# Render all 9 sliders (L-arrow, R-arrow, knob, 3-digit readout)
		for sl in HyOriginalLayout.CFG_SLIDERS:
			var sid := String(sl["id"])
			var x0 := int(sl["x0"])
			var x1 := int(sl["x1"])
			var cy := int(sl["y"])
			var vmin := int(sl["min"])
			var vmax := int(sl["max"])
			var val := cfg.get_slider_value(sid)
			var t := float(val - vmin) / float(maxi(1, vmax - vmin))

			# Left & right arrow buttons
			var l_state := 2 if hovered_id == sid + "_l" else 0
			var r_state := 2 if hovered_id == sid + "_r" else 0
			dst.blit_alpha(parts, Rect2i(HyOriginalLayout.CFG_ARROW_L_X, HyOriginalLayout.CFG_ARROW_Y0 + l_state * HyOriginalLayout.CFG_ARROW_H, HyOriginalLayout.CFG_ARROW_W, HyOriginalLayout.CFG_ARROW_H), Vector2i(x0 - 15, cy - 6))
			dst.blit_alpha(parts, Rect2i(HyOriginalLayout.CFG_ARROW_R_X, HyOriginalLayout.CFG_ARROW_Y0 + r_state * HyOriginalLayout.CFG_ARROW_H, HyOriginalLayout.CFG_ARROW_W, HyOriginalLayout.CFG_ARROW_H), Vector2i(x1 + 4, cy - 6))

			# Slider knob
			var kx := x0 + int(round(t * float(x1 - x0))) - int(HyOriginalLayout.CFG_KNOB_W / 2)
			var k_state := 1 if hovered_id == sid else 0
			dst.blit_alpha(parts, Rect2i(HyOriginalLayout.CFG_KNOB_X, HyOriginalLayout.CFG_KNOB_Y0 + k_state * HyOriginalLayout.CFG_KNOB_H, HyOriginalLayout.CFG_KNOB_W, HyOriginalLayout.CFG_KNOB_H), Vector2i(kx, cy - 7))

			# Numeric value readout right of R-arrow (SR.exe omits readout on text_speed where '速' is drawn)
			if sid != "text_speed":
				var num_x := x1 + 20
				var s_val := ("%4d" % val) if sid == "auto_delay" else ("%3d" % val)
				for di in range(s_val.length()):
					var ch := s_val[di]
					if ch >= "0" and ch <= "9":
						var d := int(ch)
						dst.blit_alpha(parts, Rect2i(HyOriginalLayout.CFG_DIGIT_X, HyOriginalLayout.CFG_DIGIT_Y0 + d * HyOriginalLayout.CFG_DIGIT_H, HyOriginalLayout.CFG_DIGIT_W, HyOriginalLayout.CFG_DIGIT_H), Vector2i(num_x + di * 8, cy - 5))

		# Render all pill toggle & action buttons
		for b in HyOriginalLayout.CFG_BUTTONS:
			var bid := String(b["id"])
			var bx := int(b["x"])
			var by := int(b["y"])
			var col := int(b["col"])
			var half := int(b["half"])
			var grp := String(b["group"])
			var st := 0
			if grp != "action" and cfg.get_group_value(grp) == int(b["val"]):
				st = 2 # Gold selected state
			elif bid == hovered_id:
				st = 1 # Light blue hover state
			var src_y := (half * 4 + st) * HyOriginalLayout.CFG_PART_BTN_H
			dst.blit_alpha(parts, Rect2i(col * HyOriginalLayout.CFG_PART_BTN_W, src_y, HyOriginalLayout.CFG_PART_BTN_W, HyOriginalLayout.CFG_PART_BTN_H), Vector2i(bx, by))

	# Live CfgMesBox opacity preview
	var mbox := surface_renderer.load_surface("SR/CfgMesBox")
	if mbox != null and mbox.is_valid():
		dst.blit_alpha(mbox, Rect2i(0, 0, mbox.get_width(), mbox.get_height()), HyOriginalLayout.CFG_MES_BOX_SAMPLE_POS, clampi(int(round(float(cfg.mes_alpha) * 2.55)), 0, 255))

	surface_renderer.framebuffer.present()
	return true


func hit_test_config(logical_pos: Vector2i) -> Dictionary:
	# Check pill buttons first
	for b in HyOriginalLayout.CFG_BUTTONS:
		var r := Rect2i(int(b["x"]), int(b["y"]), HyOriginalLayout.CFG_PART_BTN_W, HyOriginalLayout.CFG_PART_BTN_H)
		if r.has_point(logical_pos):
			return {"type": "button", "id": String(b["id"]), "group": String(b["group"]), "val": b["val"]}
	# Check sliders & left/right arrows
	for sl in HyOriginalLayout.CFG_SLIDERS:
		var sid := String(sl["id"])
		var x0 := int(sl["x0"])
		var x1 := int(sl["x1"])
		var cy := int(sl["y"])
		# 447724/447748 and the other volume/opacity callbacks adjust
		# one percentage point. Speed and AutoSkipWait have distinct units.
		var step := 1 if sid.ends_with("_vol") or sid == "mes_alpha" else 5
		if Rect2i(x0 - 15, cy - 7, 13, 14).has_point(logical_pos):
			return {"type": "slider_step", "id": sid, "delta": -step}
		if Rect2i(x1 + 3, cy - 7, 13, 14).has_point(logical_pos):
			return {"type": "slider_step", "id": sid, "delta": step}
		if Rect2i(x0, cy - 7, x1 - x0 + 1, 14).has_point(logical_pos):
			return {"type": "slider_set", "id": sid, "value": _config_value_at(sl, logical_pos.x)}
	return {"type": "none"}


func config_slider_value_at(id: String, logical_x: int) -> int:
	for slider in HyOriginalLayout.CFG_SLIDERS:
		if slider["id"] == id:
			return _config_value_at(slider, logical_x)
	return -1


func _config_value_at(slider: Dictionary, logical_x: int) -> int:
	var x0 := int(slider["x0"])
	var x1 := int(slider["x1"])
	var normalized := clampf(float(logical_x - x0) / float(maxi(1, x1 - x0)), 0.0, 1.0)
	return int(round(lerpf(float(slider["min"]), float(slider["max"]), normalized)))


# ==============================================================================
# 4. TSubWinUnit.NovelWin Backlog (BacklogBar/Up/Down/Pos)
# ==============================================================================

func render_backlog(dialogue_log: Array[Dictionary], scroll_offset: int, visible_lines: int = 8,
		native_history: PackedStringArray = PackedStringArray()) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	# Dark translucent full-screen NovelWin backdrop
	if _backlog_dim_overlay == null:
		_backlog_dim_overlay = UrgalSurface.new(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H, Color(0.02, 0.04, 0.08, 0.78))
	dst.blit_alpha(_backlog_dim_overlay, Rect2i(0, 0, HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H), Vector2i.ZERO)

	# Render visible dialogue entries inside NovelText (60, 48, 520x380)
	var total := native_history.size() + dialogue_log.size()
	var max_scroll := maxi(0, total - visible_lines)
	var start_idx := clampi(scroll_offset, 0, max_scroll)
	var end_idx := mini(total, start_idx + visible_lines)
	var font := surface_renderer.font
	if font != null:
		var y := HyOriginalLayout.BACKLOG_TEXT_RECT.position.y + 4
		for i in range(start_idx, end_idx):
			var line: String
			if i < native_history.size():
				line = native_history[i]
			else:
				var entry: Dictionary = dialogue_log[i - native_history.size()]
				var spk := String(entry.get("speaker", ""))
				var txt := String(entry.get("text", "")).replace("\n", " ")
				line = ("【%s】%s" % [spk, txt]) if not spk.is_empty() else txt
			font.draw_text_wrapped(dst, line, Rect2i(HyOriginalLayout.BACKLOG_TEXT_RECT.position.x, y, HyOriginalLayout.BACKLOG_TEXT_RECT.size.x, 42), Color.WHITE, Color(0, 0, 0, 0.85), 17)
			y += 46

	# Original BacklogUp / BacklogBar / BacklogPos / BacklogDown sprites
	var up := surface_renderer.load_surface("SR/BacklogUp")
	if up != null:
		dst.blit_alpha(up, Rect2i(0, 0, up.get_width(), up.get_height()), HyOriginalLayout.BACKLOG_UP_RECT.position)
	var bar := surface_renderer.load_surface("SR/BacklogBar")
	if bar != null:
		dst.blit_alpha(bar, Rect2i(0, 0, bar.get_width(), bar.get_height()), HyOriginalLayout.BACKLOG_BAR_RECT.position)
	var dn := surface_renderer.load_surface("SR/BacklogDown")
	if dn != null:
		dst.blit_alpha(dn, Rect2i(0, 0, dn.get_width(), dn.get_height()), HyOriginalLayout.BACKLOG_DOWN_RECT.position)
	var thumb := surface_renderer.load_surface("SR/BacklogPos")
	if thumb != null:
		var travel := HyOriginalLayout.BACKLOG_BAR_RECT.size.y - HyOriginalLayout.BACKLOG_POS_H
		var ratio := float(start_idx) / float(maxi(1, max_scroll)) if max_scroll > 0 else 1.0
		var ty := HyOriginalLayout.BACKLOG_BAR_RECT.position.y + int(round(ratio * float(travel)))
		dst.blit_alpha(thumb, Rect2i(0, 0, thumb.get_width(), thumb.get_height()), Vector2i(HyOriginalLayout.BACKLOG_BAR_RECT.position.x + 1, ty))

	surface_renderer.framebuffer.present()
	return true


func hit_test_backlog(logical_pos: Vector2i) -> String:
	if HyOriginalLayout.BACKLOG_UP_RECT.has_point(logical_pos):
		return "up"
	if HyOriginalLayout.BACKLOG_DOWN_RECT.has_point(logical_pos):
		return "down"
	if HyOriginalLayout.BACKLOG_BAR_RECT.has_point(logical_pos):
		return "bar"
	return "close"
