extends Control

## Standalone app main scene ONLY for the separately named debug SAF export.
## Do not add this control to the ordinary shelf, performance APK or launcher.
const AndroidDocuments = preload("android_documents.gd")
const Provider = preload("read_provider.gd")
const Witness = preload("witness.gd")
const MAX_MANIFEST := 16384

var _choose: Button
var _copy: Button
var _status: Label
var _preview: TextureRect
var _report := {}

func _ready() -> void:
	if OS.has_feature("android"):
		# Reuse the audited bundled CJK face, not the user's optional font.
		var fonts = preload("res://addons/urgal_core/text/game_fonts.gd")
		var face: FontFile = fonts.decode(fonts.read_bytes(fonts.BUNDLED))
		if face != null:
			theme = Theme.new()
			theme.default_font = face
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 12)
	margin.add_child(list)
	var title := Label.new()
	title.text = "Urgal SAF 诊断 / 仅测试版"
	title.add_theme_font_size_override("font_size", 22)
	list.add_child(title)
	var help := Label.new()
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.text = "请先解压 urgal-saf-witness.zip，再选择其中的 urgal-saf-witness 文件夹。不要选择实际游戏。\n仅释放本次诊断主动保留的读取授权；已有授权不动。不修改游戏文件或正式版存档。"
	list.add_child(help)
	_choose = Button.new()
	_choose.text = "选择生成测试目录"
	_choose.custom_minimum_size.y = 52
	_choose.pressed.connect(_pick)
	list.add_child(_choose)
	_copy = Button.new()
	_copy.text = "复制诊断结果"
	_copy.custom_minimum_size.y = 52
	_copy.disabled = true
	_copy.pressed.connect(func() -> void: DisplayServer.clipboard_set(JSON.stringify(_report)))
	list.add_child(_copy)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.text = "等待选择文件夹（整个测试离线运行）。"
	list.add_child(_status)
	_preview = TextureRect.new()
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.add_child(_preview)
	if not OS.has_feature("android") or not OS.has_feature("debug") or not OS.has_feature("urgal_saf_probe"):
		_choose.disabled = true
		_status.text = "只允许独立 Android SAF 调试包。"

func _pick() -> void:
	_choose.disabled = true
	_copy.disabled = true
	_preview.texture = null
	_report.clear()
	var error := DisplayServer.file_dialog_show("选择生成测试目录", "", "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, PackedStringArray(), _selected)
	if error != OK:
		_finish({"status": "not_run", "reason": "picker_unavailable"})

func _selected(accepted: bool, paths: PackedStringArray, _filter: int) -> void:
	if not accepted or paths.size() != 1:
		_finish({"status": "not_run", "reason": "picker_cancelled"})
		return
	# Defer the work to the scene owner instead of operating from the picker callback.
	_run_selected.call_deferred(paths[0])

func _run_selected(tree: String) -> void:
	_status.text = "正在核验授权、目录、文件定位、原生 CPU 画面和释放句柄……"
	await get_tree().process_frame
	var manifest_path: String = get_script().resource_path.get_base_dir().path_join("fixture_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.READ)
	if manifest_file == null or manifest_file.get_length() > MAX_MANIFEST:
		if manifest_file != null:
			manifest_file.close()
		_finish({"status": "not_run", "reason": "missing_trusted_fixture_manifest"})
		return
	var manifest: Variant = JSON.parse_string(manifest_file.get_as_text())
	manifest_file.close()
	var backend := AndroidDocuments.new()
	var grant: String = backend.setup(tree)
	if not grant.is_empty():
		var cleanup: String = backend.release_acquired_grant()
		_finish({"status": "not_run", "grant": grant, "grant_cleanup": cleanup})
		return
	var provider := Provider.new(backend)
	var witness := Witness.new()
	var result: Dictionary = witness.run(provider, tree, manifest, "liburgal_siglus_core.so")
	result["grant"] = "pass"
	result["android_api"] = backend.api_level
	result["provider"] = "android_external_storage" if tree.begins_with("content://com.android.externalstorage.documents/tree/") else "other_documents_provider"
	result["system_revocation_after_restart"] = "not_run"
	var released: String = backend.release_acquired_grant()
	result["persisted_grant_guard"] = "not_run" if released == "NOT_RUN" else "fail"
	if released.is_empty() and provider.vfs_stat("") == "EACCES":
		result["persisted_grant_guard"] = "pass"
	if result["persisted_grant_guard"] == "fail":
		result["status"] = "incomplete"
	if result["native_provider_cpu"] == "pass" and not witness.last_frame.is_empty():
		var image := Image.create_from_data(Witness.SIZE.x, Witness.SIZE.y, false, Image.FORMAT_RGBA8, witness.last_frame)
		_preview.texture = ImageTexture.create_from_image(image)
	_finish(result)

func _finish(result: Dictionary) -> void:
	_report = result
	_report["protocol"] = "urgal_saf_witness_v1"
	_report["godot_version"] = Engine.get_version_info().get("string", "unknown")
	_status.text = ("生成资源测试通过。点击复制结果。" if result.get("status") == "pass" else "检测未完成或有失败。点击复制结果。")
	_choose.disabled = false
	_copy.disabled = false
