class_name HySystemUiRenderer
extends RefCounted

## 100% Original-Faithful 640x480 Pixel Renderer & Hit-Tester for Slice C System Screens:
##   1. TSubWinUnit.MenuWin (Menu01..09 in-game right-click menu)
##   2. TSaveMenu (SaveSaveScreen / SaveLoadScreen + 10-row slot list + scroll + buttons)
##   3. TConfigMenu (CfgBack + CfgParts 552x224 atlas + CfgMesBox opacity preview)
##   4. TSubWinUnit.NovelWin Backlog (BacklogBar/Up/Down/Pos + HyBitmapFont dialogue log)
## ZERO Godot Control widgets inside the game viewport.

var surface_renderer: HySurfaceRenderer = null
var _menu_dim_overlay: UrgalSurface = null
var _backlog_dim_overlay: UrgalSurface = null


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr


# ==============================================================================
# 1. TSubWinUnit.MenuWin (Menu01..09)
# ==============================================================================

func render_menu_win(hovered_id: String = "", anim_tick: int = 0) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	# Subtle translucent backdrop over the frozen AVG frame
	if _menu_dim_overlay == null:
		_menu_dim_overlay = UrgalSurface.new(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H, Color(0.0, 0.0, 0.0, 0.35))
	dst.blit_alpha(_menu_dim_overlay, Rect2i(0, 0, HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H), Vector2i.ZERO)
	for i in range(HyOriginalLayout.MENU_WIN_ITEMS.size()):
		var item_id := HyOriginalLayout.MENU_WIN_ITEMS[i]
		var surf := surface_renderer.load_surface("SR/Menu%02d" % (i + 1))
		if surf == null or not surf.is_valid():
			continue
		var blk := 0
		if item_id == hovered_id:
			blk = 1 + ((anim_tick / 4) % 3) # PatFocus=3 animation blocks (1..3)
		var pos := Vector2i(HyOriginalLayout.MENU_WIN_X, HyOriginalLayout.MENU_WIN_Y0 + i * HyOriginalLayout.MENU_WIN_ITEM_STEP_Y)
		surface_renderer.blit_sprite_block(surf, blk, 5, pos)
	surface_renderer.framebuffer.present()
	return true


func hit_test_menu_win(logical_pos: Vector2i) -> String:
	for i in range(HyOriginalLayout.MENU_WIN_ITEMS.size()):
		var r := Rect2i(
			HyOriginalLayout.MENU_WIN_X,
			HyOriginalLayout.MENU_WIN_Y0 + i * HyOriginalLayout.MENU_WIN_ITEM_STEP_Y,
			HyOriginalLayout.MENU_WIN_ITEM_W,
			HyOriginalLayout.MENU_WIN_ITEM_H
		)
		if r.has_point(logical_pos):
			return HyOriginalLayout.MENU_WIN_ITEMS[i]
	return ""


# ==============================================================================
# 2. TSaveMenu (Save / Load 640x480)
# ==============================================================================

func render_save_load(is_save_mode: bool, slots_meta: Array[Dictionary], scroll_top: int, selected_slot: int, hovered_id: String = "") -> bool:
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
		var ry := HyOriginalLayout.SAVE_LIST_Y0 + row * HyOriginalLayout.SAVE_ROW_H
		if slot_idx == selected_slot and sel_surf != null and sel_surf.is_valid():
			dst.blit_alpha(sel_surf, Rect2i(0, 0, sel_surf.get_width(), sel_surf.get_height()), Vector2i(HyOriginalLayout.SAVE_LIST_X, ry + 1))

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
			font.draw_text_wrapped(dst, left_txt, Rect2i(HyOriginalLayout.SAVE_LIST_X + 4, ry + 1, HyOriginalLayout.SAVE_INFO_W + 24, 20), col, Color(1, 1, 1, 0.0), 16)
			if not right_txt.is_empty():
				font.draw_text_wrapped(dst, right_txt, Rect2i(HyOriginalLayout.SAVE_LIST_X + HyOriginalLayout.SAVE_FILE_INFO_OFFSET_X + 10, ry + 4, 118, 16), col, Color(1, 1, 1, 0.0), 12)

	# Scrollbar Up / Bar / Down
	var up_surf := surface_renderer.load_surface("SR/SaveScrollUp")
	if up_surf != null:
		surface_renderer.blit_sprite_block(up_surf, 1 if hovered_id == "scroll_up" else 0, 4, HyOriginalLayout.SAVE_UP_RECT.position)
	var dn_surf := surface_renderer.load_surface("SR/SaveScrollDown")
	if dn_surf != null:
		surface_renderer.blit_sprite_block(dn_surf, 1 if hovered_id == "scroll_down" else 0, 4, HyOriginalLayout.SAVE_DOWN_RECT.position)
	var bar_surf := surface_renderer.load_surface("SR/SaveScrollBar")
	if bar_surf != null:
		var max_scroll := maxi(1, HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS)
		var travel := HyOriginalLayout.SAVE_SCROLL_BACK_RECT.size.y - HyOriginalLayout.SAVE_SCROLL_BAR_H
		var thumb_y := HyOriginalLayout.SAVE_SCROLL_BACK_RECT.position.y + int(round(float(scroll_top) * float(travel) / float(max_scroll)))
		surface_renderer.blit_sprite_block(bar_surf, 0, 2, Vector2i(HyOriginalLayout.SAVE_SCROLL_BACK_RECT.position.x, thumb_y))

	# Action button (SaveSaveBtn or SaveLoadBtn) + CloseButton
	var act_surf := surface_renderer.load_surface("SR/SaveSaveBtn" if is_save_mode else "SR/SaveLoadBtn")
	if act_surf != null:
		var can_act := is_save_mode or (selected_slot >= 0 and selected_slot < slots_meta.size() and bool(slots_meta[selected_slot].get("exists", false)))
		var act_blk := 3 if not can_act else (1 if hovered_id == "action" else 0)
		surface_renderer.blit_sprite_block(act_surf, act_blk, 4, HyOriginalLayout.SAVE_ACTION_BTN_RECT.position)

	var cls_surf := surface_renderer.load_surface("SR/SaveCloseBtn")
	if cls_surf != null:
		surface_renderer.blit_sprite_block(cls_surf, 1 if hovered_id == "close" else 0, 4, HyOriginalLayout.SAVE_CLOSE_BTN_RECT.position)

	surface_renderer.framebuffer.present()
	return true


func hit_test_save_load(logical_pos: Vector2i, scroll_top: int) -> Dictionary:
	if HyOriginalLayout.SAVE_ACTION_BTN_RECT.has_point(logical_pos):
		return {"type": "action"}
	if HyOriginalLayout.SAVE_CLOSE_BTN_RECT.has_point(logical_pos):
		return {"type": "close"}
	if HyOriginalLayout.SAVE_UP_RECT.has_point(logical_pos):
		return {"type": "scroll_up"}
	if HyOriginalLayout.SAVE_DOWN_RECT.has_point(logical_pos):
		return {"type": "scroll_down"}
	for row in range(HyOriginalLayout.SAVE_VISIBLE_ROWS):
		var r := Rect2i(HyOriginalLayout.SAVE_LIST_X, HyOriginalLayout.SAVE_LIST_Y0 + row * HyOriginalLayout.SAVE_ROW_H, HyOriginalLayout.SAVE_ROW_W, HyOriginalLayout.SAVE_ROW_H)
		if r.has_point(logical_pos):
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
		if Rect2i(x0 - 15, cy - 7, 13, 14).has_point(logical_pos):
			return {"type": "slider_step", "id": sid, "delta": -5}
		if Rect2i(x1 + 3, cy - 7, 13, 14).has_point(logical_pos):
			return {"type": "slider_step", "id": sid, "delta": 5}
		if Rect2i(x0, cy - 7, x1 - x0 + 1, 14).has_point(logical_pos):
			var t := clampf(float(logical_pos.x - x0) / float(maxi(1, x1 - x0)), 0.0, 1.0)
			var val := int(round(lerpf(float(sl["min"]), float(sl["max"]), t)))
			return {"type": "slider_set", "id": sid, "value": val}
	return {"type": "none"}


# ==============================================================================
# 4. TSubWinUnit.NovelWin Backlog (BacklogBar/Up/Down/Pos)
# ==============================================================================

func render_backlog(dialogue_log: Array[Dictionary], scroll_offset: int, visible_lines: int = 8) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	# Dark translucent full-screen NovelWin backdrop
	if _backlog_dim_overlay == null:
		_backlog_dim_overlay = UrgalSurface.new(HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H, Color(0.02, 0.04, 0.08, 0.78))
	dst.blit_alpha(_backlog_dim_overlay, Rect2i(0, 0, HyOriginalLayout.SCREEN_W, HyOriginalLayout.SCREEN_H), Vector2i.ZERO)

	# Render visible dialogue entries inside NovelText (60, 48, 520x380)
	var total := dialogue_log.size()
	var max_scroll := maxi(0, total - visible_lines)
	var start_idx := clampi(scroll_offset, 0, max_scroll)
	var end_idx := mini(total, start_idx + visible_lines)
	var font := surface_renderer.font
	if font != null:
		var y := HyOriginalLayout.BACKLOG_TEXT_RECT.position.y + 4
		for i in range(start_idx, end_idx):
			var entry: Dictionary = dialogue_log[i]
			var spk := String(entry.get("speaker", ""))
			var txt := String(entry.get("text", "")).replace("\n", " ")
			var line := ("【%s】%s" % [spk, txt]) if not spk.is_empty() else txt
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
