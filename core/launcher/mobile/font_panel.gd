extends VBoxContainer
## A temporary preview. Saving is the only operation that changes the profile.
signal closed
const Fonts := preload("res://addons/urgal_core/text/game_fonts.gd")
const INK := Color("#133d39")
const SOFT := Color("#496760")
const LICENSE := "res://assets/fonts/NotoSansCJKjp-OFL.txt"
var _name := Label.new()
var _sample := Label.new()
var _info := Label.new()
var _notice := Label.new()
var _pick := Button.new()
var _save := Button.new()
var _reset := Button.new()
var _back := Button.new()
var _candidate: FontFile
var _picking := false
var _reader := Thread.new()


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	_label(Label.new(), "游戏字体", 28)
	_label(_name, "", 16)
	_sample.custom_minimum_size = Vector2(0, 68)
	_sample.text = Fonts.SAMPLE
	_sample.accessibility_name = Fonts.SAMPLE
	_sample.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sample.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sample.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sample.add_theme_color_override("font_color", INK)
	_sample.add_theme_font_size_override("font_size", 21)
	add_child(_sample)
	_label(Label.new(), "适用于对话、选项和记录。图片中的文字不变。其他引擎沿用自己的字体设置。", 15)
	_label(_info, "", 15)
	_button(_pick, "选择字体文件", _choose)
	_label(Label.new(), "支持含日文的 TTF / OTF，最大 32 MiB。保存时会复制到本机，之后无需访问原文件。", 14)
	_button(_reset, "预览默认字体", func() -> void: _preview(null))
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	add_child(actions)
	_button(_back, "返回", cancel, actions)
	_button(_save, "保存", _commit, actions, true)
	var license_button := Button.new()
	_button(license_button, "字体许可 · SIL OFL 1.1", _toggle_notice)
	_label(_notice, "", 14)
	_notice.hide()


func _label(item: Label, words: String, size_px: int) -> void:
	item.text = words
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item.add_theme_font_size_override("font_size", size_px)
	item.add_theme_color_override("font_color", INK)
	add_child(item)


func _button(button: Button, words: String, callback: Callable, parent: Control = self, primary := false) -> void:
	button.text = words
	button.accessibility_name = words
	button.custom_minimum_size.y = 48
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 16)
	for state in ["normal", "pressed", "hover", "disabled"]:
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(16)
		box.bg_color = INK if primary else Color("#e3ece4")
		if state == "disabled":
			box.bg_color = Color("#d9dfd9")
		elif state != "normal":
			box.bg_color = Color("#285a53") if primary else Color("#c6ddce")
		var key := "font_color" if state == "normal" else "font_%s_color" % state
		button.add_theme_color_override(key, Color.WHITE if primary and state != "disabled" else INK)
		button.add_theme_stylebox_override(state, box)
	button.pressed.connect(callback)
	parent.add_child(button)


func _toggle_notice() -> void:
	_notice.text = FileAccess.get_file_as_string(LICENSE)
	_notice.visible = not _notice.visible


func open() -> void:
	show()
	_notice.hide()
	_preview(Fonts.selected())
	if not Fonts.warning.is_empty():
		_info.text = Fonts.warning


func cancel() -> void:
	if _picking or _reader.is_started():
		return
	_candidate = null
	hide()
	closed.emit()


func _preview(face: FontFile) -> void:
	_candidate = face
	var faces := Fonts.stack(face)
	var family := "无可用字体" if faces.is_empty() else faces[0].get_font_name().left(50)
	_name.text = ("默认 · " if face == null else "自选 · ") + family
	_sample.remove_theme_font_override("font")
	if not faces.is_empty():
		var preview := FontVariation.new()
		preview.base_font = faces[0]
		var other: Array[Font] = faces.slice(1)
		preview.fallbacks = other
		_sample.add_theme_font_override("font", preview)
	var missing := false
	for ch in Fonts.SAMPLE:
		var scalar := ch.unicode_at(0)
		if not faces.any(func(item: Font) -> bool: return item.has_char(scalar)):
			missing = true
			break
	_info.text = "预览中有缺字，请换一个含日文的字体。" if missing else "缺少的字会由默认字体补齐。"
	_save.disabled = missing or (face == Fonts.selected() and Fonts.warning.is_empty())
	_reset.disabled = face == null or Fonts.bundled() == null


func _choose() -> void:
	if _picking or _reader.is_started():
		return
	_picking = true
	_pick.disabled = true
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE) and DisplayServer.file_dialog_show(
			"选择字体文件", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(), _picked) == OK:
		return
	_picked(false, [], 0)
	_info.text = "无法打开系统文件选择器，请重试。"


func _picked(accepted: bool, paths: PackedStringArray, _filter: int) -> void:
	if not _picking:
		return
	_picking = false
	_pick.disabled = false
	if not accepted:
		return
	if paths.size() != 1 or not UrgalAndroidTreeGrant.is_document_uri(paths[0]):
		_info.text = "请选择单个本机字体文件。"
		return
	if _reader.start(Fonts.read_bytes.bind(paths[0])) != OK:
		_info.text = "暂时无法读取，请重试。"
		return
	_info.text = "正在读取字体…"
	_pick.disabled = true
	_save.disabled = true
	_reset.disabled = true


func _process(_delta: float) -> void:
	if not _reader.is_started() or _reader.is_alive():
		return
	_import(_reader.wait_to_finish())


func _import(bytes: PackedByteArray) -> void:
	_pick.disabled = false
	var face := Fonts.decode(bytes)
	if face == null:
		_preview(_candidate)
		_info.text = "无法使用该字体。请选择含日文的 TTF 或 OTF（不超过 32 MiB）。"
		return
	_preview(face)


func _commit() -> void:
	if _picking or _reader.is_started() or _save.disabled:
		return
	if not Fonts.commit(_candidate):
		_info.text = "保存失败，原字体未改变。请检查可用空间。"
		return
	cancel()


func _exit_tree() -> void:
	if _reader.is_started():
		_reader.wait_to_finish()
