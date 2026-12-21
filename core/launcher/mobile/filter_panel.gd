extends VBoxContainer

## Per-game GPU post-processing filter & super-resolution configuration panel.
## Supports 5 one-click presets and full custom chain editing (add, remove,
## reorder, per-node toggle, parameter sliders, light/medium/heavy badges).

signal closed
signal filter_changed(uri: String)

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const Catalog := preload("res://addons/urgal_core/render/filters/filter_catalog.gd")

var store: Store
var active_uri := ""

var _heading := Label.new()
var _subtitle := Label.new()
var _status_label := Label.new()
var _preset_section_title := Label.new()
var _preset_list := VBoxContainer.new()
var _chain_section_title := Label.new()
var _chain_empty_label := Label.new()
var _chain_list := VBoxContainer.new()
var _add_section_title := Label.new()
var _cat_row := HBoxContainer.new()
var _catalog_list := VBoxContainer.new()
var _hint_label := Label.new()
var _back_btn := Button.new()

var _selected_category := Catalog.CAT_SR
var _preset_buttons: Dictionary = {} # preset_id -> Button
var _cat_buttons: Dictionary = {} # cat_id -> Button
var _large := false
var _palette: Dictionary = ThemeUtil.LIGHT


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	_add_label(_heading, "画面滤镜与超分", 26, false)
	_add_label(_subtitle, "", 14, true)
	_add_label(_status_label, "", 14, false)
	_status_label.set_meta("status", true)
	_status_label.hide()

	# --- One-click presets ---
	_add_label(_preset_section_title, "一键预设", 19, false)
	_preset_list.add_theme_constant_override("separation", 8)
	add_child(_preset_list)
	for p: Dictionary in Catalog.all_presets():
		var pid := String(p["id"])
		var btn := Button.new()
		var label := "%s [%s] · %s" % [
			String(p["name"]),
			Catalog.perf_label(String(p["perf"])),
			String(p["desc"]),
		]
		_setup_button(btn, label, _apply_preset.bind(pid), _preset_list)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.custom_minimum_size.y = 48
		btn.set_meta("pixels", 14)
		_preset_buttons[pid] = btn

	# --- Active custom filter chain ---
	_add_label(_chain_section_title, "当前滤镜链（按顺序执行）", 19, false)
	_add_label(_chain_empty_label, "当前为原版直通模式（零额外 GPU 缓冲开销）。可选择上方预设或从下方添加滤镜节点。", 14, true)
	_chain_list.add_theme_constant_override("separation", 10)
	add_child(_chain_list)

	# --- Built-in catalog node picker ---
	_add_label(_add_section_title, "添加内置滤镜节点（23 个离线可用）", 19, false)
	_cat_row.add_theme_constant_override("separation", 6)
	add_child(_cat_row)
	for cat_id: String in [Catalog.CAT_SR, Catalog.CAT_CNN, Catalog.CAT_AUX, Catalog.CAT_SCALE]:
		var btn := Button.new()
		_setup_button(btn, _short_cat_label(cat_id), _select_category.bind(cat_id), _cat_row)
		btn.custom_minimum_size.y = 40
		btn.set_meta("pixels", 12)
		_cat_buttons[cat_id] = btn

	_catalog_list.add_theme_constant_override("separation", 8)
	add_child(_catalog_list)

	_add_label(_hint_label, "滤镜挂接在宿主最终画面输出层，不改动游戏原生 UI；单节点编译或运行异常会自动跳过降级，防止黑屏。", 13, true)
	_setup_button(_back_btn, "返回游戏管理", cancel, self)
	_refresh_styles()


func open_game(uri: String) -> void:
	active_uri = uri
	_clear_status()
	show()
	refresh()


func cancel() -> void:
	hide()
	closed.emit()


func apply_appearance(pal: Dictionary, large: bool) -> void:
	_palette = pal
	_large = large
	_refresh_styles()
	if visible and not active_uri.is_empty():
		_rebuild_chain_list()
		_rebuild_catalog_list()


func refresh() -> void:
	var entry := store.get_game(active_uri) if store != null else {}
	var title := String(entry.get("title", "未命名游戏"))
	if title.is_empty():
		title = "未命名游戏"
	var fcfg := store.get_filter_config(active_uri) if store != null else {"preset": Catalog.PRESET_PASSTHROUGH, "chain": []}
	var preset_id := String(fcfg.get("preset", Catalog.PRESET_PASSTHROUGH))
	var chain: Array = fcfg.get("chain", [])
	_subtitle.text = "%s · %s" % [title, summarize_config(fcfg)]

	for pid: String in _preset_buttons.keys():
		var btn: Button = _preset_buttons[pid]
		btn.set_meta("accent", pid == preset_id)
	for cid: String in _cat_buttons.keys():
		var btn: Button = _cat_buttons[cid]
		btn.set_meta("accent", cid == _selected_category)

	_chain_empty_label.visible = chain.is_empty()
	_rebuild_chain_list()
	_rebuild_catalog_list()
	_refresh_styles()


static func summarize_config(fcfg: Dictionary) -> String:
	var preset_id := String(fcfg.get("preset", Catalog.PRESET_PASSTHROUGH))
	var chain: Array = fcfg.get("chain", [])
	var enabled_count := 0
	for item: Variant in chain:
		if item is Dictionary and bool((item as Dictionary).get("enabled", true)):
			enabled_count += 1
	if enabled_count == 0:
		return "原版直通（零开销）"
	if preset_id != Catalog.PRESET_CUSTOM:
		var p := Catalog.get_preset(preset_id)
		return "%s · %d 个节点" % [String(p.get("name", preset_id)), enabled_count]
	return "自定义滤镜链 · %d 个启用节点" % enabled_count


func _apply_preset(preset_id: String) -> void:
	if store == null or active_uri.is_empty():
		return
	if not store.set_game_filter_preset(active_uri, preset_id):
		_show_status("保存滤镜预设失败，已保留原配置。", true)
		return
	var p := Catalog.get_preset(preset_id)
	_show_status("已切换预设：%s" % String(p.get("name", preset_id)), false)
	filter_changed.emit(active_uri)
	refresh()


func _select_category(cat_id: String) -> void:
	_selected_category = cat_id
	refresh()


func _add_node(node_id: String) -> void:
	if store == null or active_uri.is_empty():
		return
	var fcfg := store.get_filter_config(active_uri)
	var chain: Array = (fcfg.get("chain", []) as Array).duplicate(true)
	chain.append({
		"id": node_id,
		"enabled": true,
		"params": Catalog.default_params_for(node_id),
	})
	if not store.set_game_filter_chain(active_uri, chain, Catalog.PRESET_CUSTOM):
		_show_status("添加滤镜节点失败，已保留原配置。", true)
		return
	var meta := Catalog.get_node(node_id)
	_show_status("已添加节点：%s" % String(meta.get("name", node_id)), false)
	filter_changed.emit(active_uri)
	refresh()


func _toggle_node(index: int) -> void:
	if store == null or active_uri.is_empty():
		return
	var fcfg := store.get_filter_config(active_uri)
	var chain: Array = (fcfg.get("chain", []) as Array).duplicate(true)
	if index < 0 or index >= chain.size():
		return
	var item: Dictionary = chain[index]
	item["enabled"] = not bool(item.get("enabled", true))
	chain[index] = item
	if not store.set_game_filter_chain(active_uri, chain, Catalog.PRESET_CUSTOM):
		_show_status("更新节点开关失败，已保留原配置。", true)
		return
	filter_changed.emit(active_uri)
	refresh()


func _move_node(index: int, delta: int) -> void:
	if store == null or active_uri.is_empty():
		return
	var fcfg := store.get_filter_config(active_uri)
	var chain: Array = (fcfg.get("chain", []) as Array).duplicate(true)
	var target := index + delta
	if index < 0 or index >= chain.size() or target < 0 or target >= chain.size():
		return
	var tmp: Variant = chain[target]
	chain[target] = chain[index]
	chain[index] = tmp
	if not store.set_game_filter_chain(active_uri, chain, Catalog.PRESET_CUSTOM):
		_show_status("调整节点顺序失败，已保留原配置。", true)
		return
	filter_changed.emit(active_uri)
	refresh()


func _remove_node(index: int) -> void:
	if store == null or active_uri.is_empty():
		return
	var fcfg := store.get_filter_config(active_uri)
	var chain: Array = (fcfg.get("chain", []) as Array).duplicate(true)
	if index < 0 or index >= chain.size():
		return
	chain.remove_at(index)
	var next_preset := Catalog.PRESET_PASSTHROUGH if chain.is_empty() else Catalog.PRESET_CUSTOM
	if not store.set_game_filter_chain(active_uri, chain, next_preset):
		_show_status("移除节点失败，已保留原配置。", true)
		return
	filter_changed.emit(active_uri)
	refresh()


func _update_param(value: float, index: int, param_id: String, val_label: Label) -> void:
	if is_instance_valid(val_label):
		val_label.text = "%.2f" % value
	if store == null or active_uri.is_empty():
		return
	var fcfg := store.get_filter_config(active_uri)
	var chain: Array = (fcfg.get("chain", []) as Array).duplicate(true)
	if index < 0 or index >= chain.size():
		return
	var item: Dictionary = chain[index]
	var params: Dictionary = (item.get("params", {}) as Dictionary).duplicate(true)
	params[param_id] = value
	item["params"] = params
	chain[index] = item
	if store.set_game_filter_chain(active_uri, chain, Catalog.PRESET_CUSTOM):
		filter_changed.emit(active_uri)


func _rebuild_chain_list() -> void:
	for child in _chain_list.get_children():
		_chain_list.remove_child(child)
		child.queue_free()
	if store == null or active_uri.is_empty():
		return
	var fcfg := store.get_filter_config(active_uri)
	var chain: Array = fcfg.get("chain", [])
	var scale_px := 1.15 if _large else 1.0

	for idx in chain.size():
		var item: Dictionary = chain[idx]
		var nid := String(item.get("id", ""))
		var enabled := bool(item.get("enabled", true))
		var params: Dictionary = item.get("params", {}) if item.get("params") is Dictionary else {}
		var meta := Catalog.get_node(nid)
		if meta.is_empty():
			continue

		var card := PanelContainer.new()
		var card_box := StyleBoxFlat.new()
		card_box.bg_color = _palette["card"]
		card_box.border_color = _palette["card_border"]
		card_box.set_border_width_all(1)
		card_box.set_corner_radius_all(12)
		card_box.content_margin_left = 12
		card_box.content_margin_right = 12
		card_box.content_margin_top = 10
		card_box.content_margin_bottom = 10
		card.add_theme_stylebox_override("panel", card_box)
		_chain_list.add_child(card)

		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 6)
		card.add_child(vb)

		var title_lbl := Label.new()
		var scale_tag := " · 2X" if float(meta.get("scale", 1.0)) > 1.01 else ""
		title_lbl.text = "%d. %s [%s]%s" % [
			idx + 1,
			String(meta.get("name", nid)),
			Catalog.perf_label(String(meta.get("perf", "light"))),
			scale_tag,
		]
		title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		title_lbl.add_theme_font_size_override("font_size", int(round(15.0 * scale_px)))
		title_lbl.add_theme_color_override("font_color", _palette["ink"] if enabled else _palette["soft"])
		vb.add_child(title_lbl)

		var btn_row := HBoxContainer.new()
		btn_row.add_theme_constant_override("separation", 6)
		vb.add_child(btn_row)

		var toggle_btn := Button.new()
		_setup_button(toggle_btn, "已启用" if enabled else "已停用", _toggle_node.bind(idx), btn_row)
		toggle_btn.custom_minimum_size = Vector2(72, 36)
		toggle_btn.set_meta("accent", enabled)
		ThemeUtil.style_button(toggle_btn, enabled, _palette, 14)

		var up_btn := Button.new()
		_setup_button(up_btn, "↑", _move_node.bind(idx, -1), btn_row)
		up_btn.disabled = idx == 0
		up_btn.size_flags_horizontal = SIZE_SHRINK_END
		up_btn.custom_minimum_size = Vector2(40, 36)
		ThemeUtil.style_button(up_btn, false, _palette, 14)

		var down_btn := Button.new()
		_setup_button(down_btn, "↓", _move_node.bind(idx, 1), btn_row)
		down_btn.disabled = idx == chain.size() - 1
		down_btn.size_flags_horizontal = SIZE_SHRINK_END
		down_btn.custom_minimum_size = Vector2(40, 36)
		ThemeUtil.style_button(down_btn, false, _palette, 14)

		var rm_btn := Button.new()
		_setup_button(rm_btn, "移除", _remove_node.bind(idx), btn_row)
		rm_btn.size_flags_horizontal = SIZE_SHRINK_END
		rm_btn.custom_minimum_size = Vector2(56, 36)
		ThemeUtil.style_button(rm_btn, false, _palette, 14)

		var param_defs: Variant = meta.get("params", [])
		if param_defs is Array and not (param_defs as Array).is_empty():
			for pdef_var: Variant in param_defs:
				if not (pdef_var is Dictionary):
					continue
				var pdef: Dictionary = pdef_var
				var pid := String(pdef.get("id", ""))
				var cur_val := float(params.get(pid, pdef.get("default", 0.0)))

				var prow := HBoxContainer.new()
				prow.add_theme_constant_override("separation", 8)
				vb.add_child(prow)

				var plbl := Label.new()
				plbl.text = String(pdef.get("label", pid))
				plbl.custom_minimum_size.x = 76
				plbl.add_theme_font_size_override("font_size", int(round(13.0 * scale_px)))
				plbl.add_theme_color_override("font_color", _palette["soft"])
				prow.add_child(plbl)

				var slider := HSlider.new()
				slider.min_value = float(pdef.get("min", 0.0))
				slider.max_value = float(pdef.get("max", 1.0))
				slider.step = float(pdef.get("step", 0.05))
				slider.value = cur_val
				slider.size_flags_horizontal = SIZE_EXPAND_FILL
				slider.custom_minimum_size.y = 28
				prow.add_child(slider)

				var vlbl := Label.new()
				vlbl.text = "%.2f" % cur_val
				vlbl.custom_minimum_size.x = 40
				vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
				vlbl.add_theme_font_size_override("font_size", int(round(13.0 * scale_px)))
				vlbl.add_theme_color_override("font_color", _palette["ink"])
				prow.add_child(vlbl)

				slider.value_changed.connect(_update_param.bind(idx, pid, vlbl))


func _rebuild_catalog_list() -> void:
	for child in _catalog_list.get_children():
		_catalog_list.remove_child(child)
		child.queue_free()
	var scale_px := 1.15 if _large else 1.0
	for n: Dictionary in Catalog.all_nodes():
		if String(n.get("category", "")) != _selected_category:
			continue
		var nid := String(n["id"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_catalog_list.add_child(row)

		var info := Label.new()
		info.text = "%s [%s]\n%s" % [
			String(n["name"]),
			Catalog.perf_label(String(n["perf"])),
			String(n["desc"]),
		]
		info.size_flags_horizontal = SIZE_EXPAND_FILL
		info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info.add_theme_font_size_override("font_size", int(round(13.0 * scale_px)))
		info.add_theme_color_override("font_color", _palette["ink"])
		row.add_child(info)

		var add_btn := Button.new()
		_setup_button(add_btn, "+ 添加", _add_node.bind(nid), row)
		add_btn.size_flags_horizontal = SIZE_SHRINK_END
		add_btn.custom_minimum_size = Vector2(68, 40)
		ThemeUtil.style_button(add_btn, false, _palette, 14)


static func _short_cat_label(cat_id: String) -> String:
	match cat_id:
		Catalog.CAT_SR:
			return "2X超分"
		Catalog.CAT_CNN:
			return "CNN重建"
		Catalog.CAT_AUX:
			return "辅助增强"
		Catalog.CAT_SCALE:
			return "锐化/护眼"
	return cat_id


func _show_status(msg: String, is_err: bool) -> void:
	_status_label.text = msg
	_status_label.set_meta("error", is_err)
	_status_label.show()
	_refresh_styles()


func _clear_status() -> void:
	_status_label.text = ""
	_status_label.hide()


func _add_label(lbl: Label, text: String, pixels: int, soft: bool) -> void:
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.set_meta("pixels", pixels)
	lbl.set_meta("soft", soft)
	add_child(lbl)


func _setup_button(btn: Button, text: String, action: Callable, parent: Node) -> void:
	btn.text = text
	btn.custom_minimum_size.y = 48
	btn.size_flags_horizontal = SIZE_EXPAND_FILL
	btn.pressed.connect(action)
	parent.add_child(btn)


func _refresh_styles() -> void:
	var scale_px := 1.15 if _large else 1.0
	for child in get_children():
		if child is Label:
			var lbl: Label = child
			var px := int(round(float(lbl.get_meta("pixels", 15)) * scale_px))
			lbl.add_theme_font_size_override("font_size", px)
			if bool(lbl.get_meta("status", false)):
				var col: Color = _palette["invalid"] if bool(lbl.get_meta("error", false)) else _palette["ink"]
				lbl.add_theme_color_override("font_color", col)
			else:
				var col: Color = _palette["soft"] if bool(lbl.get_meta("soft", false)) else _palette["ink"]
				lbl.add_theme_color_override("font_color", col)
	for pid: String in _preset_buttons.keys():
		var btn: Button = _preset_buttons[pid]
		ThemeUtil.style_button(btn, bool(btn.get_meta("accent", false)), _palette, 14)
	for cid: String in _cat_buttons.keys():
		var btn: Button = _cat_buttons[cid]
		ThemeUtil.style_button(btn, bool(btn.get_meta("accent", false)), _palette, 14)
	ThemeUtil.style_button(_back_btn, false, _palette, 16)
