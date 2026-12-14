extends VBoxContainer
## Android / mobile patch manager panel.
## Picks a .urgalpatch archive via the system file picker, validates it against
## the active game directory before enabling, persists it in private storage,
## and supports disable and one-step rollback without touching original assets.

signal closed

const INK := Color("#133d39")
const SOFT := Color("#496760")
const INVALID := Color("#9a3921")
const BG := Color("#f7f5ed")

var store: UrgalPatchStore = UrgalPatchStore.new()
var game_dir: String = ""
var engine_id: String = "kogado_hy"
var game_id: String = "symphonic_rain"

var _status := Label.new()
var _detail := Label.new()
var _error := Label.new()
var _import_btn := Button.new()
var _disable_btn := Button.new()
var _rollback_btn := Button.new()
var _back_btn := Button.new()
var _picker := false
var _reader := Thread.new()
var _reading := false


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	_label(Label.new(), "补丁管理", 24, INK)
	_label(_status, "", 16, INK)
	_label(_detail, "", 14, SOFT)
	_label(_error, "", 14, INVALID)
	_error.hide()
	_button(_import_btn, "导入补丁包 (.urgalpatch)", _choose, true)
	_button(_disable_btn, "停用当前补丁", _disable, false)
	_button(_rollback_btn, "回退上一个补丁", _rollback, false)
	_button(_back_btn, "返回", cancel, false)
	refresh()


func _exit_tree() -> void:
	if _reader.is_started():
		_reader.wait_to_finish()


func open(p_game_dir: String, p_engine_id: String = "kogado_hy", p_game_id: String = "symphonic_rain") -> void:
	game_dir = p_game_dir
	engine_id = p_engine_id
	game_id = p_game_id
	show()
	refresh()


func cancel() -> void:
	if _reading or _picker:
		return
	hide()
	closed.emit()


func refresh() -> void:
	var st := store.get_status(engine_id, game_id)
	if bool(st.get("enabled", false)):
		var act: Dictionary = st.active
		_status.text = "当前补丁：%s (%s)" % [String(act.get("patch_id", "")), String(act.get("patch_version", ""))]
		_detail.text = "%s · 文本 %d 条 · 资源 %d 项" % [
			String(act.get("title", "")),
			int(act.get("text_entry_count", 0)),
			int(act.get("asset_entry_count", 0)),
		]
		_disable_btn.disabled = false
	else:
		_status.text = "当前未启用补丁（使用原版游戏资源）"
		_detail.text = "导入前将校验目标游戏版本指纹与 SHA-256，不会修改原版游戏目录。"
		_disable_btn.disabled = true
	_rollback_btn.disabled = not bool(st.get("can_rollback", false))
	var err_msg := String(st.get("last_error", ""))
	if err_msg.is_empty():
		_error.hide()
	else:
		_error.text = "上次失败原因：%s" % err_msg
		_error.show()


func _choose() -> void:
	if _reading or _picker:
		return
	if game_dir.is_empty():
		_show_error("请先选择并识别游戏文件夹，再导入补丁。")
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_show_error("无法打开系统文件选择器。")
		return
	_picker = true
	_set_busy(true)
	if DisplayServer.file_dialog_show("选择补丁包", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(["*.urgalpatch", "*.zip"]), _picked) != OK:
		_picker = false
		_set_busy(false)
		_show_error("无法打开系统文件选择器，请重试。")


func _picked(accepted: bool, paths: PackedStringArray, _filter: int) -> void:
	_picker = false
	if not accepted or paths.is_empty():
		_set_busy(false)
		return
	import_from_path(paths[0])


func import_from_path(path: String) -> void:
	if _reading:
		return
	if game_dir.is_empty():
		_show_error("请先选择游戏文件夹。")
		return
	_reading = true
	_set_busy(true)
	_detail.text = "正在读取并校验补丁…"
	_reader = Thread.new()
	if _reader.start(_read_bytes_worker.bind(path)) != OK:
		_reading = false
		_set_busy(false)
		_show_error("无法启动补丁读取线程。")


static func _read_bytes_worker(path: String) -> PackedByteArray:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var size := f.get_length()
	if size <= 0 or size > UrgalPatchPackage.MAX_TOTAL_BYTES:
		f.close()
		return PackedByteArray()
	var bytes := f.get_buffer(size)
	f.close()
	return bytes


func _process(_delta: float) -> void:
	if not _reading or _reader.is_alive():
		return
	var bytes: PackedByteArray = _reader.wait_to_finish()
	_reading = false
	_set_busy(false)
	var res := store.import_and_enable_bytes(bytes, game_dir, engine_id, game_id)
	refresh()
	if not bool(res.get("ok", false)):
		_show_error(String(res.get("message", "补丁导入失败。")))


func _disable() -> void:
	if _reading or _picker:
		return
	store.disable(engine_id, game_id)
	refresh()


func _rollback() -> void:
	if _reading or _picker:
		return
	if game_dir.is_empty():
		_show_error("请先选择游戏文件夹。")
		return
	var res := store.rollback(engine_id, game_id, game_dir)
	refresh()
	if not bool(res.get("ok", false)):
		_show_error(String(res.get("message", "无法回退补丁。")))


func _set_busy(busy: bool) -> void:
	_import_btn.disabled = busy
	_back_btn.disabled = busy
	if busy:
		_disable_btn.disabled = true
		_rollback_btn.disabled = true


func _show_error(msg: String) -> void:
	_error.text = msg
	_error.show()


func _label(item: Label, words: String, px: int, color: Color) -> void:
	item.text = words
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item.add_theme_font_size_override("font_size", px)
	item.add_theme_color_override("font_color", color)
	add_child(item)


func _button(btn: Button, words: String, cb: Callable, primary: bool) -> void:
	btn.text = words
	btn.custom_minimum_size = Vector2(0, 48)
	btn.add_theme_font_size_override("font_size", 16)
	var fill := StyleBoxFlat.new()
	fill.bg_color = INK if primary else Color.TRANSPARENT
	fill.border_color = INK
	fill.set_border_width_all(2)
	fill.set_corner_radius_all(8)
	btn.add_theme_stylebox_override("normal", fill)
	btn.add_theme_stylebox_override("hover", fill)
	btn.add_theme_stylebox_override("pressed", fill)
	for key in ["font_color", "font_focus_color", "font_pressed_color", "font_hover_color"]:
		btn.add_theme_color_override(key, BG if primary else INK)
	btn.pressed.connect(cb)
	add_child(btn)
