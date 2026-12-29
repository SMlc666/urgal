extends RefCounted
## SR's AVG presentation policy. MenuWin and backlog have separate lifetimes;
## neither receives events nor paints during an AVG frame.
const Components := preload("../hy_component_tree.gd")
const Layout := preload("sr_original_layout.gd")
const ACTIONS := {"MesLookClick": "hide", "MesAutoClick": "auto", "MesSkipClick": "skip"}
const DATE := ["Month1", "Month2", "Day1", "Day2", "DateSep", "Week"]
const TIME := ["Hour1", "Hour2", "Min1", "Min2", "TimeSep"]
var tree := Components.new()
var authored := false
var buttons := {}
var _assets := {}
var _painted_buttons := {}
var _load: Callable
var _wait_ticks: Array[float] = [0.0, 0.0]
var _calendar_slides := {}
var _calendar_fraction := 0.0
var _separator_phase := 0
var _separator_fraction := 0.0
var _calendar_entry_delivery := false
var _calendar_mode_delivery := false
var _tone_codec: Object
var _tone_input := PackedByteArray()
var _tone_result: Image
var _tone_generation := 0
var _cached_tone := -1
# One retained text result shared by MesWin and NovelWin. No inferred alpha ink.
# Novel live promotion remains monotonic within an existing exact tone/font key.
const NOVEL_LIVE_PREFIX_STRIDE := 4
var _mes_text_key := []
var _mes_text_font: HyBitmapFont
var _mes_text_base := PackedByteArray()
var _mes_text_result: Image
# Both the incoming RGBA and the immutable-looking panel art are checked
# byte-for-byte. No assumed equivalence to a different alpha compositor.
var _mes_frame_rect := Rect2i()
var _mes_frame_source := PackedByteArray()
var _mes_frame_base := PackedByteArray()
var _mes_frame_back_key := []
var _mes_frame_result: Image
# One small, pure CP932 layout for an ordinary completed Novel wait. This
# never retains pixels, font state, component geometry or animation phase.
const NOVEL_WAIT_LAYOUT_LIMIT := 1024
var _novel_wait_source := ""
var _novel_wait_layout := {}


func bind(form: Dictionary, load_surface: Callable, codec: Object = null) -> void:
	_painted_buttons.clear()
	_clear_mes_text_cache()
	clear_novel_wait_layout()
	_mes_frame_source = PackedByteArray()
	_mes_frame_base = PackedByteArray()
	_mes_frame_back_key.clear()
	_mes_frame_result = null
	_tone_codec = codec
	_load = load_surface
	authored = form.get("class") == "TSubWinUnit" and _build(form)
	if not authored:
		_build(_fallback())
	# Several components share a strip supplied by PanelCreate, not Text.
	for id in ["Month2", "Day1", "Day2"]:
		_share_strip(id, "Month1")
	for id in ["Hour2", "Min1", "Min2"]:
		_share_strip(id, "Hour1")
	# CalWeek is actually 80x140/7, not the authored 80x14.
	for id in DATE + TIME:
		tree.fit_atlas(id, _load)
	for id in buttons:
		tree.set_state(id, {"visible": true})
		_assets[id] = tree.node(id).state.asset
	tree.set_state("MenuWin", {"visible": false})
	for id in ["BacklogBar", "BacklogUp", "BacklogDown"]:
		tree.set_state(id, {"visible": false})


func _build(form: Dictionary) -> bool:
	buttons.clear()
	_assets.clear()
	if not tree.build(form, "", "SR/"):
		return false
	for id in DATE + TIME + ["DateWin", "TimeWin", "PlaceWin", "MesWin", "MesFrame", "MesBack",
			"MesText", "MesRain", "MesWait", "NovelWin", "NovelText", "NovelWait", "SelWin", "SelCur", "SelText"]:
		if not tree.rect(id).has_area():
			return false
	for id in tree.order:
		var action: String = ACTIONS.get(tree.event_name(id, "OnClick"), "")
		if action.is_empty():
			continue
		var n := tree.node(id)
		if n["class"] != "THyRGBBtn" or n.parent != "MesFrame" or buttons.values().has(action) \
				or n.state.asset.is_empty() or n.state.blocks < 1:
			return false
		buttons[id] = action
	return buttons.size() == ACTIONS.size()


func _share_strip(id: String, first: String) -> void:
	if tree.node(id).state.asset.is_empty():
		tree.set_state(id, {"asset": tree.node(first).state.asset})


func _activate(state: Dictionary) -> void:
	var novel := bool(state.get("novel_mode", false))
	var visible := bool(state.get("mes_visible", true))
	var switching := int(state.get("mode_switch_step", -1)) >= 0
	tree.set_state("MesWin", {"visible": visible and (switching or not novel)})
	tree.set_state("NovelWin", {"visible": visible and (switching or novel)})
	tree.set_state("SelWin", {"visible": not state.get("choices", PackedStringArray()).is_empty()})
	if tree.visible("SelWin"):
		tree.cancel_press() # SelText now owns input, even outside its rows.


func hit(pos: Vector2i, state: Dictionary, press: bool = false) -> Dictionary:
	if state.get("mode_switch_input", false):
		tree.cancel_press()
		return {"type": "none"}
	_activate(state)
	# SelTextMouseDown and background advance are immediate. Only the
	# controls bound through OnClick may remain armed until MouseUp.
	var id := tree.press(pos) if press else tree.hit_test(pos)
	if press and (tree.visible("SelWin") or not buttons.has(id)):
		tree.cancel_press()
	if tree.visible("SelWin"):
		var choices: PackedStringArray = state.choices
		if id == "SelText" and tree.event_name(id, "OnMouseDown") == "SelTextMouseDown":
			for i in range(choices.size()):
				if SR01ScriptVM.choice_enabled(choices, i) and _row(i).has_point(pos):
					return {"type": "choice", "index": i}
		return {"type": "none"}
	if buttons.has(id):
		return {"type": "button", "id": buttons[id]}
	return {"type": "advance"}


func release(pos: Vector2i, state: Dictionary) -> String:
	if state.get("mode_switch_input", false):
		tree.cancel_press()
		return ""
	_activate(state)
	return buttons.get(tree.release(pos), "")


func _row(i: int) -> Rect2i:
	# 433224 advances by 24 pixels; 43359C excludes the four-pixel gap.
	var bounds := tree.rect("SelText")
	bounds.position.y += i * Layout.SEL_ROW_HEIGHT
	bounds.size.y = Layout.SEL_ROW_INK_HEIGHT
	return bounds


func _paint(id: String, dst: UrgalSurface, frame := 0) -> void:
	tree.set_state(id, {"frame": frame})
	tree.paint_node(id, dst, _load)


func reset_calendar() -> void:
	_calendar_slides.clear()
	_calendar_entry_delivery = false
	_calendar_mode_delivery = false


func seed_entry_calendar(state: Dictionary) -> void:
	reset_calendar()
	if not _calendar_allowed(state):
		return
	if state.get("date_enabled", false):
		request_calendar("SCREEN_FX1", true, false, state)
	if state.get("time_enabled", false):
		request_calendar("SCREEN_FX2", true, false, state)
	_calendar_entry_delivery = not _calendar_slides.is_empty()


static func _calendar_allowed(state: Dictionary) -> bool:
	# Solid transition backgrounds are stored as negative sentinels.
	var bg := int(state.get("bg_id", -2))
	return not bool(state.get("novel_mode", false)) and bg >= 0 and bg % 1000 < 500


func retarget_mode_calendar(state: Dictionary, immediate := false) -> void:
	var bg := int(state.get("bg_id", -2))
	# 4364FB–436508 passes the entry-time cut to both calendar targets.
	if immediate or bg < 0 or bg % 1000 >= 500:
		reset_calendar()
		return
	if _calendar_slides.is_empty():
		_calendar_fraction = 0.0
	var to_novel := bool(state.get("novel_mode", false))
	var valid := [int(state.get("date_month", 0)) > 0 and int(state.get("date_day", 0)) > 0,
		int(state.get("time_hour", -1)) >= 0 and int(state.get("time_minute", -1)) >= 0]
	var flags := [bool(state.get("date_enabled", false)), bool(state.get("time_enabled", false))]
	for i in 2:
		var id: String = ["DateWin", "TimeWin"][i]
		if not valid[i]:
			_calendar_slides.erase(id)
			continue
		var previous := 4 if to_novel and flags[i] else 0
		var start := int(_calendar_slides[id].level) if _calendar_slides.has(id) else previous
		var target := 4 if not to_novel and flags[i] else 0
		if start == target:
			_calendar_slides.erase(id)
		else:
			_calendar_slides[id] = {"level": start, "step": 1 if target > start else -1}
	_calendar_mode_delivery = not _calendar_slides.is_empty()


func request_calendar(cmd: String, enabled: bool, immediate: bool, state: Dictionary) -> void:
	var id := "DateWin" if cmd == "SCREEN_FX1" else "TimeWin"
	# Reversing changes direction,
	# not position. Only transient motion lives here; the VM owns the flags.
	if immediate or not _calendar_allowed(state):
		_calendar_slides.erase(id)
		return
	if _calendar_slides.is_empty():
		_calendar_fraction = 0.0
	var level := 0 if enabled else 4
	if _calendar_slides.has(id):
		level = _calendar_slides[id].level
	_calendar_slides[id] = {"level": level, "step": 1 if enabled else -1}


func tick_calendar(delta: float, skip: bool) -> bool:
	if _calendar_slides.is_empty():
		return false
	# Cold entry and mode retargets spend one quarter per delivery.
	# The independent separator is elapsed-tick-counted (432BE4).
	var delivery_counted := _calendar_entry_delivery or _calendar_mode_delivery
	if skip and not delivery_counted:
		reset_calendar()
		return true
	_calendar_fraction += delta * 30.0
	var ticks := floori(_calendar_fraction + 0.000001)
	if ticks <= 0:
		return false
	_calendar_fraction -= ticks
	if skip:
		reset_calendar() # Native applies the skip only on a positive delivery.
		return true
	var steps := 1 if delivery_counted else ticks
	for id in _calendar_slides.keys():
		var slide: Dictionary = _calendar_slides[id]
		slide.level += slide.step * steps
		if slide.level <= 0 or slide.level >= 4:
			_calendar_slides.erase(id)
	if _calendar_slides.is_empty():
		_calendar_entry_delivery = false
		_calendar_mode_delivery = false
	return true


func tick_time_separator(delta: float, delivery: Variant = null) -> bool:
	# 4195A0 derives 30 AVG ticks/sec; 435A86 passes that positive delta
	# to 4329B0. 432BE4..432C23 toggles TimeSep alone at ticks 15 and 30.
	# This phase is neither narrative time nor the calendar slide lifetime.
	var was_visible := time_separator_visible()
	_separator_fraction += maxf(0.0, delta) * 30.0
	var ticks := floori(_separator_fraction + 0.000001)
	if ticks == 0:
		return false
	_separator_fraction -= ticks
	if delivery != null and delivery.has("clock"):
		delivery.clock = ticks
	_separator_phase = (_separator_phase + ticks) % 30
	return was_visible != time_separator_visible() and tree.visible("TimeWin")


func time_separator_visible() -> bool:
	return _separator_phase < 15


func _position_calendar(id: String, enabled: bool) -> void:
	# Four diagonal steps, mirrored at the right edge.
	var level := int(_calendar_slides[id].level) if _calendar_slides.has(id) else (4 if enabled else 0)
	var size := tree.rect(id).size
	var x := -int(size.x * (4 - level) / 4) if id == "DateWin" else 640 - int(size.x * level / 4)
	tree.set_rect(id, Rect2i(Vector2i(x, -int(size.y * (4 - level) / 4)), size))
	tree.set_state(id, {"visible": level > 0})


func draw_calendar(dst: UrgalSurface, state: Dictionary, clock_paint: Callable = Callable()) -> void:
	var allow := _calendar_allowed(state)
	if not allow and not _calendar_mode_delivery:
		reset_calendar()
	var month := int(state.get("date_month", 0))
	var day := int(state.get("date_day", 0))
	var hour := int(state.get("time_hour", -1))
	var minute := int(state.get("time_minute", -1))
	_position_calendar("DateWin", allow and month > 0 and day > 0 and bool(state.get("date_enabled", true)))
	_position_calendar("TimeWin", allow and hour >= 0 and minute >= 0 and bool(state.get("time_enabled", true)))
	if tree.visible("DateWin"):
		if month >= 10:
			_paint("Month1", dst, int(month / 10) % 10)
		_paint("Month2", dst, month % 10)
		if day >= 10:
			_paint("Day1", dst, int(day / 10) % 10)
		_paint("Day2", dst, day % 10)
		_paint("DateSep", dst)
		_paint("Week", dst, int(state.get("weekday", 0)) % 7)
	if tree.visible("TimeWin"):
		_paint("Hour1", dst, int(hour / 10) % 10)
		_paint("Hour2", dst, hour % 10)
		_paint("Min1", dst, int(minute / 10) % 10)
		_paint("Min2", dst, minute % 10)
		if clock_paint.is_valid():
			clock_paint.call("before", self, dst, state)
		if bool(state.get("time_separator_visible", true)):
			_paint("TimeSep", dst)
		if clock_paint.is_valid():
			clock_paint.call("after", self, dst, state)


func draw_place(dst: UrgalSurface, asset: String, tick: int) -> void:
	var art: UrgalSurface = _load.call(asset)
	if art == null:
		return
	# 433840 replaces the designer position and size while sliding.
	var distance := maxi(8 - tick, maxi(0, tick - 70))
	var x := 65 - (((art.get_width() + 65) * distance) >> 3)
	tree.set_rect("PlaceWin", Rect2i(Vector2i(x, 65), art.image.get_size()))
	tree.set_state("PlaceWin", {"visible": true, "asset": asset})
	_paint("PlaceWin", dst)


static func _tone_lut(bits: int, tone: int) -> PackedByteArray:
	var lut := PackedByteArray()
	lut.resize(256)
	for i in 256:
		var reduced := (i * tone) >> (15 - bits)
		lut[i] = (reduced << (8 - bits)) | (reduced >> (2 * bits - 8))
	return lut


# 432318 NovelWinDraw, steady 0x404040: (RGB565 & 0xf7de) >> 1.
# Compare bytes, not the mutable image identity, when only the text changes.
func _draw_novel_tone(dst: UrgalSurface, area: Rect2i, step := 5) -> void:
	# 432318: each component goes from neutral 128 to half light 64.
	if step == 0:
		return
	var tone := 128 - int(step * 64 / 5)
	var src := dst.image if area == Rect2i(Vector2i.ZERO, dst.image.get_size()) else dst.image.get_region(area)
	var raw := src.get_data()
	if _cached_tone != tone or _tone_result == null or _tone_result.get_size() != area.size or _tone_input != raw:
		_cached_tone = tone
		_tone_input = raw
		var shaded := PackedByteArray()
		if tone != 64 and _tone_codec != null and _tone_codec.has_method("tone_rgb565_rgba"):
			shaded = _tone_codec.call("tone_rgb565_rgba", raw, area.size.x, area.size.y, tone)
		elif tone == 64 and _tone_codec != null and _tone_codec.has_method("half_rgb565_rgba"):
			shaded = _tone_codec.call("half_rgb565_rgba", raw, area.size.x, area.size.y)
		if shaded.size() != raw.size():
			var _half5 := _tone_lut(5, tone)
			var _half6 := _tone_lut(6, tone)
			shaded = raw.duplicate()
			for at in range(0, shaded.size(), 4):
				shaded[at] = _half5[raw[at]]
				shaded[at + 1] = _half6[raw[at + 1]]
				shaded[at + 2] = _half5[raw[at + 2]]
		_tone_result = Image.create_from_data(area.size.x, area.size.y, false, Image.FORMAT_RGBA8, shaded)
		_tone_generation += 1
	dst.image.blit_rect(_tone_result, Rect2i(Vector2i.ZERO, area.size), area.position)


# 4DC184 counts visible AVG ticks only (436944, 30 Hz). NovelWait and
# MesWait are separate objects; drawing a snapshot never advances either.
func wait_tick(novel: bool) -> int:
	return floori(_wait_ticks[int(novel)] + 0.000001)


func _wait_interval(novel: bool) -> int:
	var wait := tree.node("NovelWait" if novel else "MesWait")
	return maxi(1, int(wait.props.get("AnimeWait", 1)))


func same_novel_wait_interval(before: int, after: int) -> bool:
	if before < 0 or after < before or tree.node("NovelWait").is_empty():
		return false
	var interval := _wait_interval(true)
	return int(before / interval) == int(after / interval)


func advance_wait(novel: bool, delta: float) -> bool:
	var interval := _wait_interval(novel)
	var before := wait_tick(novel)
	_wait_ticks[int(novel)] += delta * 30.0
	var after := wait_tick(novel)
	if int(before / interval) == int(after / interval):
		return false
	return _wait_bitmap_changes("NovelWait" if novel else "MesWait", before, after)


func _wait_bitmap_changes(id: String, before: int, after: int) -> bool:
	if not tree.visible(id):
		return false
	var wait := tree.node(id)
	var settings: Dictionary = wait.state
	# Only analyze the ordinary bitmap path. Other draw owners conservatively
	# retain their old scheduling behavior.
	if wait["class"] not in ["THyRGBPanel", "THyRGBBtn"] or settings.has("blit"):
		return true
	var old_tile := tree.frame(id, false, {"ticks": before})
	var new_tile := tree.frame(id, false, {"ticks": after})
	if old_tile == new_tile:
		return false # Whole cycles change the clock, not the visible tile.
	var blocks := int(settings.blocks)
	var asset := String(settings.asset)
	if asset.is_empty() or (old_tile < 0 or old_tile >= blocks) and (new_tile < 0 or new_tile >= blocks):
		return false
	var bounds := tree.rect(id)
	bounds.position += Vector2i(settings.get("offset", Vector2i.ZERO))
	var canvas := Rect2i(0, 0, Layout.SCREEN_W, Layout.SCREEN_H)
	if not bounds.has_area() or not bounds.intersects(canvas):
		return false
	# Check the same live source and geometry as paint_node. No negative
	# cache: a source that becomes available can paint on a later delivery.
	var tile := Components.sprite_tile(_load.call(asset), settings)
	return tile.has_area() and Rect2i(bounds.position, tile.size.min(bounds.size)).intersects(canvas)


# SR.exe 430F98 + 430DF0: ordinary NovelText cells are double-byte
# CP932. The final cell is reserved for these trailing characters.
const NOVEL_CELL := Vector2i(20, 24)
const NOVEL_TRAILING := "。、」』）】｝！？っゃゅょぁぃぅぇぉ"


static func novel_cell_layout(message: String, visible_chars: int = -1) -> Dictionary:
	# The VM stores decoded text. Use the CP932 table, not general East Asian
	# width or Unicode length, to identify representable two-byte glyphs.
	var rows := message.split("\n")
	var authored := PackedStringArray()
	var visible := PackedStringArray()
	var source_index := 0
	var cursor := Vector2i(0, rows.size() - 1)
	for row_index in rows.size():
		var row := rows[row_index]
		var cells := ""
		var shown := ""
		if row_index < 16:
			for index in row.length():
				var ch := row[index]
				if not UrgalCp932Decoder.has_double_byte_glyph(row.unicode_at(index)):
					continue
				if cells.length() >= 26 or (cells.length() == 25 and not NOVEL_TRAILING.contains(ch)):
					break
				cells += ch
				if visible_chars < 0 or source_index + index < visible_chars:
					shown += ch
		source_index += row.length() + 1
		authored.append(cells)
		visible.append(shown)
		if row_index == rows.size() - 1:
			cursor.x = cells.length()
	return {"visible": "\n".join(visible), "cursor": cursor, "rows": authored}


func clear_novel_wait_layout() -> void:
	_novel_wait_source = ""
	_novel_wait_layout = {}


func _novel_layout_for_draw(message: String, visible_chars: int, settled: bool) -> Dictionary:
	if not settled or visible_chars < message.length() or message.length() > NOVEL_WAIT_LAYOUT_LIMIT:
		return novel_cell_layout(message, visible_chars)
	if _novel_wait_source == message and not _novel_wait_layout.is_empty():
		return _novel_wait_layout
	var layout := novel_cell_layout(message, visible_chars)
	clear_novel_wait_layout()
	# No negative cache if the CP932 table wasn't available (or there are
	# no representable cells). A subsequent draw still uses the decoder.
	if not String(layout.visible).strip_edges().is_empty():
		_novel_wait_source = message
		_novel_wait_layout = layout
	return layout


func _manual_strip(dst: UrgalSurface, id: String, source_y: int, y: int, height: int,
		alpha: int) -> void:
	if height <= 0 or alpha <= 0:
		return
	var node := tree.node(id)
	var art: UrgalSurface = _load.call(node.state.asset)
	if art == null or not art.is_valid():
		return
	var bounds := tree.rect(id)
	var width := mini(art.get_width(), bounds.size.x)
	dst.blit_alpha(art, Rect2i(0, source_y, width, height), bounds.position + Vector2i(0, y), alpha)


func _draw_mes_envelope(dst: UrgalSurface, concealed: int, alpha: int) -> void:
	# 4317CC keeps the center crop of the background art in place.
	# 43198C moves the top and bottom outside frame edges inward instead.
	var bg_height := tree.rect("MesBack").size.y
	var cut := int((bg_height >> 1) * clampi(concealed, 0, 5) / 5)
	if concealed >= 5:
		return
	_manual_strip(dst, "MesBack", cut, cut, bg_height - 2 * cut, alpha)
	var height := tree.rect("MesFrame").size.y
	var middle := height >> 1
	_manual_strip(dst, "MesFrame", 0, cut, middle - cut, 255)
	_manual_strip(dst, "MesFrame", middle + cut, middle, height - middle - cut, 255)


func draw(dst: UrgalSurface, font: HyBitmapFont, state: Dictionary) -> void:
	_painted_buttons.clear()
	_activate(state)
	var manual := int(state.get("manual_mes_cut", -1))
	if manual >= 0:
		_draw_mes_envelope(dst, manual, clampi(int(state.get("mes_alpha", 191)), 0, 255))
		return
	var mode_switch := int(state.get("mode_switch_step", -1))
	if mode_switch >= 0:
		tree.set_state("MesWait", {"visible": false})
		tree.set_state("NovelWait", {"visible": false})
		if tree.visible("MesWin") and tree.visible("NovelWin"):
			var cut := mode_switch if state.get("novel_mode", false) else SR01ScriptVM.MODE_SWITCH_STEPS - mode_switch
			# The centered Mes crop and moving strips sit beneath the
			# Novel gain, as do the independently drawn calendar panels.
			_draw_mes_envelope(dst, cut, clampi(int(state.get("mes_alpha", 191)), 0, 255))
			var area := tree.rect("NovelWin").intersection(Rect2i(Vector2i.ZERO, dst.image.get_size()))
			if area.has_area():
				_draw_novel_tone(dst, area, cut)
		return
	var novel := tree.visible("NovelWin")
	var steady_tone := Rect2i()
	if novel:
		var area := tree.rect("NovelWin").intersection(Rect2i(Vector2i.ZERO, dst.image.get_size()))
		var step := int(state.get("novel_step", 5))
		if area.has_area():
			_draw_novel_tone(dst, area, step)
			if step == 5:
				steady_tone = area
		if state.get("novel_panel_busy", false):
			return
	elif tree.visible("MesWin"):
		tree.set_state("MesBack", {"alpha": clampi(int(state.get("mes_alpha", 191)), 0, 255)})
		_draw_mes_frame(dst, bool(state.get("waiting_click", false)))
		tree.set_state("MesRain", {"blit": dst.image.blit_rect})
		_paint("MesRain", dst)
		for id in buttons:
			var action: String = buttons[id]
			tree.set_state(id, {"hovered": state.get("hovered_btn") == action,
				"selected": state.get(action + "_mode", false), "ticks": state.get(action + "_anim_tick", 0)})
			draw_button(dst, action, -1, int(state.get("anim_tick", 0)))
	var text_id := "NovelText" if novel else "MesText"
	var message := String(state.get("message", ""))
	var visible_chars := int(state.get("visible_chars", -1))
	if novel:
		var layout := _novel_layout_for_draw(message, visible_chars, bool(state.get("waiting_click", false)))
		var bounds := tree.rect(text_id)
		if tree.visible(text_id):
			_draw_novel_text(dst, font, layout.visible, bounds, steady_tone, bool(state.get("waiting_click", false)))
		# 4320B0: the authored NovelWait offset is only a designer default.
		# The runtime cursor follows the text origin, in its parent's space.
		var wait := tree.node("NovelWait")
		var local: Rect2i = wait.local
		local.position = bounds.position - tree.rect(wait.parent).position + Vector2i(layout.cursor) * NOVEL_CELL
		tree.set_rect("NovelWait", local)
	elif tree.visible(text_id) and not message.is_empty():
		_draw_mes_text(dst, font, message, tree.rect(text_id), visible_chars,
			bool(state.get("waiting_click", false)))
	var wait_id := "NovelWait" if novel else "MesWait"
	var waiting := bool(state.get("waiting_click", false)) and (novel or tree.visible("MesWin"))
	tree.set_state("MesWait", {"visible": waiting and not novel})
	tree.set_state("NovelWait", {"visible": waiting and novel})
	if waiting:
		tree.set_state(wait_id, {"ticks": state.get("wait_tick", state.get("anim_tick", 0))})
		tree.paint_node(wait_id, dst, _load)
	if tree.visible("SelWin"):
		_draw_choices(dst, font, state)


func _draw_mes_frame(dst: UrgalSurface, settled: bool) -> void:
	# The existing exact MesFrame cache can include the immediately
	# preceding MesBack blend when both use the same bounded input ROI.
	var id := "MesFrame"
	var panel := tree.node(id)
	var settings: Dictionary = panel.state
	var image := dst.image
	if not settled or panel["class"] != "THyRGBPanel" or not tree.visible(id) \
			or int(settings.blocks) != 1 or String(settings.asset).is_empty() \
			or settings.has("tile") or settings.has("blit") or settings.get("offset", Vector2i.ZERO) != Vector2i.ZERO \
			or int(settings.get("alpha", 255)) != 255 or image.get_format() != Image.FORMAT_RGBA8 or image.has_mipmaps():
		_paint("MesBack", dst)
		_paint(id, dst)
		return
	var bounds := tree.rect(id)
	var art: UrgalSurface = _load.call(settings.asset)
	if art == null or not art.is_valid() or art.image == image or art.image.get_format() != Image.FORMAT_RGBA8 \
			or art.get_width() > 640 or art.get_height() > 120 or art.image.has_mipmaps():
		_paint("MesBack", dst)
		_paint(id, dst)
		return
	bounds.size = bounds.size.min(art.image.get_size())
	if not bounds.has_area() or not Rect2i(Vector2i.ZERO, image.get_size()).encloses(bounds):
		_paint("MesBack", dst)
		_paint(id, dst)
		return
	var back := tree.node("MesBack")
	var back_settings: Dictionary = back.get("state", {})
	var back_area := tree.rect("MesBack")
	var back_alpha := int(back_settings.get("alpha", 255))
	var codec := dst.partial_alpha_codec
	var back_art: UrgalSurface
	var back_key := []
	if back.get("class", "") == "THyRGBPanel" and tree.visible("MesBack") and back_area.has_area() \
			and bounds.encloses(back_area) and back_alpha > 0 and back_alpha < 255 \
			and int(back_settings.blocks) == 1 and not String(back_settings.asset).is_empty() \
			and not back_settings.has("tile") and not back_settings.has("blit") \
			and back_settings.get("offset", Vector2i.ZERO) == Vector2i.ZERO \
			and (codec == null or codec.get_class() == "UrgalHyCodec"):
		back_art = _load.call(back_settings.asset)
		if back_art != null and back_art.is_valid() and back_art.image != image \
				and back_art.image.get_format() == Image.FORMAT_RGBA8 and not back_art.image.has_mipmaps() \
				and back_art.image.get_size() == back_area.size:
			# Whole source only: no second region capture. Include the
			# blender and bytes so in-place art and style changes miss.
			back_key = [back_area, back_alpha, codec, back_art.image.get_data()]
	var combined := not back_key.is_empty()
	if not combined:
		_paint("MesBack", dst)
	else:
		tree.set_state("MesBack", {"frame": 0})
	var source_rect := Rect2i(Vector2i.ZERO, bounds.size)
	var source := art.image.get_data() if bounds.size == art.image.get_size() else art.image.get_region(source_rect).get_data()
	var before := image.get_region(bounds).get_data()
	var repeats := _mes_frame_rect == bounds and _mes_frame_source == source and _mes_frame_base == before \
		and _mes_frame_back_key == back_key
	if repeats and _mes_frame_result != null:
		tree.set_state(id, {"frame": 0})
		image.blit_rect(_mes_frame_result, source_rect, bounds.position)
		return
	if combined:
		# A visible simple frame-0 THyRGBPanel with one exact-size tile.
		# This is the same call and composition order as paint_node.
		dst.blit_alpha(back_art, Rect2i(Vector2i.ZERO, back_area.size), back_area.position, back_alpha)
	_paint(id, dst)
	_mes_frame_rect = bounds
	_mes_frame_source = source
	_mes_frame_base = before
	_mes_frame_back_key = back_key
	# Animated art or motion under the frame frequently misses. Promote
	# only after the identical input repeats; do not capture every miss.
	_mes_frame_result = image.get_region(bounds) if repeats else null


func _clear_mes_text_cache() -> void:
	_mes_text_key.clear()
	_mes_text_font = null
	_mes_text_base = PackedByteArray()
	_mes_text_result = null


func _draw_novel_text(dst: UrgalSurface, font: HyBitmapFont, visible: String, bounds: Rect2i,
		steady_tone: Rect2i, waiting: bool) -> void:
	if visible.is_empty():
		if _mes_text_key.size() == 5:
			_clear_mes_text_cache()
		return
	var limit := Layout.NOVEL_TEXT_RECT.size
	if visible.length() < 16 or not bounds.has_area() or not steady_tone.encloses(bounds) \
			or bounds.size.x > limit.x or bounds.size.y > limit.y \
			or dst.image.get_format() != Image.FORMAT_RGBA8 or dst.image.has_mipmaps():
		font.draw_text_cells(dst, visible, bounds, NOVEL_CELL)
		return
	var revision := font.glyph_revision()
	# The tone canvas was just restored before ink. Its generation changes
	# on any input byte/tone change; an exact enclosing rect fixes placement.
	var identity := [bounds, revision, _tone_generation, steady_tone]
	var kept := ""
	if _mes_text_result != null and _mes_text_font == font and _mes_text_key.size() == 5 \
			and _mes_text_key.slice(1) == identity:
		var prior := String(_mes_text_key[0])
		if visible.begins_with(prior):
			kept = prior
	if kept.is_empty():
		font.draw_text_cells(dst, visible, bounds, NOVEL_CELL)
	else:
		dst.image.blit_rect(_mes_text_result, Rect2i(Vector2i.ZERO, bounds.size), bounds.position)
		if kept.length() < visible.length():
			# Prefix pixels are already blended. Continue ink/shadow in the
			# exact same order, inside the original full clipping rectangle.
			var cell := Vector2i(kept.length() - kept.rfind("\n") - 1, kept.count("\n"))
			font.draw_text_cells(dst, visible.substr(kept.length()), bounds, NOVEL_CELL,
				Color.WHITE, Color(0, 0, 0, 0.85), cell)
	if kept == visible:
		return
	# A positive exact settled prefix can grow during the same reveal. Repaint
	# at most one short suffix between checkpoints, instead of repeatedly
	# painting the entire appended paragraph. Copy only the existing bounded
	# text ROI, and amortize that copy across several newly authored cells.
	# A cold/changed-tone entry must still wait for its ordinary settled proof.
	var checkpoint := visible
	if not waiting:
		# Layout keeps row separators even for not-yet-revealed later cells.
		# Trailing newlines paint no pixels; retaining them in the ink key
		# would make the next filled row look like a non-prefix replacement.
		checkpoint = visible.rstrip("\n")
		if kept.is_empty() or not checkpoint.begins_with(kept) \
				or checkpoint.length() - kept.length() < NOVEL_LIVE_PREFIX_STRIDE:
			return
	if font.glyph_revision() == revision and font.has_stable_glyphs(checkpoint):
		_mes_text_font = font
		_mes_text_key = [checkpoint] + identity
		_mes_text_base = PackedByteArray()
		_mes_text_result = dst.image.get_region(bounds)
	elif waiting:
		_clear_mes_text_cache()


func _draw_mes_text(dst: UrgalSurface, font: HyBitmapFont, message: String, bounds: Rect2i,
		visible_chars: int, waiting: bool) -> void:
	var partial := visible_chars >= 0 and visible_chars < message.length()
	var image := dst.image
	if not waiting or partial or image.get_format() != Image.FORMAT_RGBA8 or image.has_mipmaps() \
			or not bounds.has_area() or bounds.size.x > 640 or bounds.size.y > 120 \
			or not Rect2i(Vector2i.ZERO, image.get_size()).encloses(bounds):
		font.draw_text_wrapped(dst, message, bounds, Color.WHITE, Color(0, 0, 0, 0.85),
			Layout.MES_LINE_HEIGHT, visible_chars)
		return
	var revision := font.glyph_revision()
	var key := [message, bounds, revision]
	var base := image.get_region(bounds).get_data()
	if _mes_text_result != null and _mes_text_font == font and _mes_text_key == key and _mes_text_base == base:
		image.blit_rect(_mes_text_result, Rect2i(Vector2i.ZERO, bounds.size), bounds.position)
		return
	# Use the same rounded RGBA8 composition for both paths, including alpha
	# and overlapping ink/shadows. Only the pre-ink ROI, not BG/actor state,
	# establishes equivalence: rain, transparency or sprites may change it.
	font.draw_text_wrapped(dst, message, bounds, Color.WHITE, Color(0, 0, 0, 0.85),
		Layout.MES_LINE_HEIGHT, visible_chars)
	if font.glyph_revision() == revision and font.has_stable_glyphs(message):
		_mes_text_font = font
		_mes_text_key = key
		_mes_text_base = base
		_mes_text_result = image.get_region(bounds)
	else:
		_clear_mes_text_cache()


func _draw_choices(dst: UrgalSurface, font: HyBitmapFont, state: Dictionary) -> void:
	var choices: PackedStringArray = state.choices
	var selected := clampi(int(state.get("selected_choice", 0)), 0, choices.size() - 1)
	_paint("SelWin", dst)
	tree.set_state("SelCur", {"offset": Vector2i(0, selected * Layout.SEL_ROW_HEIGHT)})
	_paint("SelCur", dst)
	if tree.visible("SelText"):
		for i in range(choices.size()):
			if SR01ScriptVM.choice_enabled(choices, i):
				font.draw_text_wrapped(dst, choices[i], _row(i), Color.WHITE, Color(0, 0, 0, 0.85), Layout.SEL_ROW_HEIGHT)


func has_painted_auto_animation() -> bool:
	if not _painted_buttons.has("auto"):
		return false
	var prior: Dictionary = _painted_buttons["auto"]
	var id: String = prior.id
	var node := tree.node(id)
	return int(prior.tile) >= 0 and tree.visible(id) and tree.enabled(id) \
		and bool(node.state.get("selected", false)) and int(node.props.get("PatSelected", 0)) > 1


# Both scheduling and painting use the same selected-tile rules. Use
# only a previously resolved, visible atlas here; do not read assets or
# update component state merely to find out whether a frame is needed.
func button_animation_changes(action: String, selected_tick: int, avg_tick: int) -> bool:
	if not _painted_buttons.has(action):
		return false
	var prior: Dictionary = _painted_buttons[action]
	var tile := tree.frame(prior.id, false, {"selected": true, "ticks": selected_tick})
	tile = _presentable_button_tile(tile, prior.blocks, prior.legacy and action == "skip", avg_tick)
	return tile != int(prior.tile)


func button_release_changes(action: String, avg_tick: int) -> bool:
	var prior: Dictionary = _painted_buttons.get(action, {})
	return not prior.is_empty() and int(prior.tile) >= 0 and tree.visible(prior.id) \
		and _presentable_button_tile(tree.frame(prior.id), prior.blocks,
			prior.legacy and action == "skip", avg_tick) != prior.tile


static func _presentable_button_tile(tile: int, blocks: int, legacy_skip: bool, avg_tick: int) -> int:
	if legacy_skip and tile >= 2:
		tile = 2 + int(avg_tick / 3) % 2
	return tile if tile >= 0 and tile < blocks else -1


func draw_button(dst: UrgalSurface, action: String, frame: int, anim_tick: int) -> void:
	var id: String = buttons.find_key(action)
	var stem: String = _assets[id]
	# PanelCreate (430D58) requests the full filename. MesHide/MesSkip
	# also have same-stem BMP entries with different geometry.
	var path := stem + ".png"
	var art: UrgalSurface = _load.call(path)
	if art == null:
		path = stem
		art = _load.call(path)
	if art == null or not art.is_valid() or not tree.visible(id):
		return
	var node := tree.node(id)
	var bounds := tree.rect(id)
	var blocks := int(node.state.blocks)
	var legacy := path == stem and action in ["hide", "skip"] and art.image.get_size() == Vector2i(16, 68)
	var forced := frame >= 0
	if legacy:
		blocks = 4
	if not bounds.has_area() or blocks <= 0:
		return
	var tile := _presentable_button_tile(frame if forced else tree.frame(id), blocks,
		legacy and action == "skip", anim_tick)
	if legacy or forced:
		# Explicit atlas probes and old loose files use a direct tile, never
		# overriding persistent tree animation state.
		var size := Vector2i(art.get_width(), int(art.get_height() / blocks))
		if tile >= 0:
			dst.blit_alpha(art, Rect2i(Vector2i(0, tile * size.y), bounds.size.min(size)), bounds.position)
	elif art.image.get_size() == Vector2i(bounds.size.x, bounds.size.y * blocks):
		tree.set_state(id, {"asset": path})
		tree.paint_node(id, dst, _load)
	else:
		return
	var painted_bounds := bounds
	if not legacy:
		painted_bounds.position += Vector2i(node.state.get("offset", Vector2i.ZERO))
	if not forced and painted_bounds.intersects(Rect2i(Vector2i.ZERO, dst.image.get_size())):
		_painted_buttons[action] = {"id": id, "tile": tile, "blocks": blocks, "legacy": legacy}


# Minimal no-EXE model. Legacy constants are absolute, so derive local
# offsets once here and run through the identical Parent graph.
static func _fallback() -> Dictionary:
	var children := []
	var origins := {}
	var panel := func(id: String, parent: String, pos: Vector2i, size: Vector2i, asset := "", blocks := 1, extra := {}) -> void:
		origins[id] = pos
		var local: Vector2i = pos - origins.get(parent, Vector2i.ZERO)
		var p := {"Parent": parent, "OffsetX": local.x, "OffsetY": local.y,
			"SizeX": size.x, "SizeY": size.y, "NumBlock": blocks}
		if not asset.is_empty():
			p.Text = asset.get_file() + ".png"
		p.merge(extra, true)
		children.append({"name": id, "class": "THyRGBBtn" if p.has("OnClick") else "THyRGBPanel", "props": p})
	panel.call("MesWin", "", Layout.MES_WIN_POS, Vector2i(545, 124))
	panel.call("MesBack", "MesWin", Layout.MES_WIN_POS, Vector2i(540, 120), Layout.MES_BACK_RES)
	panel.call("MesFrame", "MesWin", Layout.MES_WIN_POS, Vector2i(545, 120), Layout.MES_FRAME_RES)
	panel.call("MesRain", "MesWin", Layout.MES_RAIN_POS, Vector2i(540, 4), Layout.MES_RAIN_RES)
	panel.call("MesText", "MesBack", Layout.MES_TEXT_RECT.position, Layout.MES_TEXT_RECT.size)
	for btn in [Layout.MES_LOOK_BTN, Layout.MES_AUTO_BTN, Layout.MES_SKIP_BTN]:
		var event: String = ACTIONS.find_key(btn.id)
		panel.call(event.trim_suffix("Click"), "MesFrame", Vector2i(btn.x, btn.y), Vector2i(btn.w, btn.h),
			btn.res, btn.blocks, {"OnClick": event, "PatFocus": 1, "PatSelected": 0 if btn.id == "hide" else 3,
				"AnimeWait": 3, "AnimeType": "batRoundtrip"})
	panel.call("NovelWin", "", Vector2i.ZERO, Vector2i(Layout.SCREEN_W, Layout.SCREEN_H))
	panel.call("NovelText", "NovelWin", Layout.NOVEL_TEXT_RECT.position, Layout.NOVEL_TEXT_RECT.size)
	var wait := Layout.MES_WAIT_SPR
	var animation := {"PatNormal": wait.blocks, "AnimeWait": wait.anime_wait}
	panel.call("MesWait", "", Vector2i(wait.x, wait.y), Vector2i(wait.w, wait.h), wait.res, wait.blocks, animation)
	panel.call("NovelWait", "NovelWin", Layout.NOVEL_WAIT_POS, Vector2i(wait.w, wait.h), wait.res, wait.blocks, animation)
	panel.call("SelWin", "", Layout.SEL_WIN_POS, Vector2i(540, 120), Layout.SEL_WIN_RES)
	panel.call("SelCur", "SelWin", Layout.SEL_TEXT_RECT.position, Vector2i(520, 20), Layout.SEL_CUR_RES)
	panel.call("SelText", "SelWin", Layout.SEL_TEXT_RECT.position, Layout.SEL_TEXT_RECT.size,
		"", 1, {"OnMouseDown": "SelTextMouseDown"})
	panel.call("DateWin", "", Vector2i.ZERO, Vector2i(83, 40))
	var date := [Layout.DATE_MONTH1_POS, Layout.DATE_MONTH2_POS, Layout.DATE_DAY1_POS, Layout.DATE_DAY2_POS]
	var time := [Layout.TIME_HOUR1_POS, Layout.TIME_HOUR2_POS, Layout.TIME_MIN1_POS, Layout.TIME_MIN2_POS]
	panel.call("TimeWin", "", Layout.TIME_HOUR1_POS, Vector2i(81, 26))
	for i in range(4):
		panel.call(DATE[i], "DateWin", date[i], Vector2i(26, 24), "CalDateNum", 10)
		panel.call(TIME[i], "TimeWin", time[i], Vector2i(22, 26), "CalTimeNum", 10)
	panel.call("DateSep", "DateWin", Layout.DATE_SLASH_POS, Vector2i(19, 26), "CalSlash")
	panel.call("Week", "DateWin", Layout.DATE_WEEK_POS, Vector2i(80, 20), "CalWeek", 7)
	panel.call("TimeSep", "TimeWin", Layout.TIME_COLON_POS, Vector2i(11, 21), "CalColon")
	panel.call("PlaceWin", "", Vector2i.ZERO, Vector2i(120, 32))
	return {"children": children}
