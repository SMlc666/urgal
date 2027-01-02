extends Control

## Standalone app main scene ONLY for the separately named debug SAF export.
## Do not add this control to the ordinary shelf, performance APK or launcher.
const AndroidDocuments = preload("android_documents.gd")
const Provider = preload("read_provider.gd")
const Witness = preload("witness.gd")
const MAX_MANIFEST := 16384
const ETH_MARKER := "urgal-saf-ethornell-v1.txt"
const ETH_MARKER_BYTES := "urgal-saf-ethornell-v1\n"
const ETH_ARC_SHA := "033cb94994a1878b261ee0f3591b35863e0e8afd5446019344c90b34c4ba8d39"
const ETH_RED_SHA := "f9f6ef5aafa5cfcc488a4440a268cf2c1cdaf28f9e34655c7e4a5f53e854cfe8"
const ETH_GREEN_SHA := "54c0734db71cb7acccfa6a5f64305d8ea1644610df51e7eb05cd0a411ff3e49f"
const ETH_SIZE := Vector2i(800, 600)

var _panel: MarginContainer
var _eth_launcher: UrgalLauncher
var _eth_engine: UrgalEthornellEngine
var _eth_retirement: WeakRef
var _eth_prompt: Label
var _eth_scratch := ""
var _touch_armed := false
var _touch_index := -1
var _touch_down := false
var _touch_up := false
var _witness_grants := UrgalAndroidTreeGrant.new()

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
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var margin := MarginContainer.new()
	_panel = margin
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
	help.text = "请先解压 urgal-saf-witness.zip，再选择 urgal-saf-witness（Siglus）或 urgal-saf-ethornell（BGI）文件夹。不要选择实际游戏。BGI 测试请按提示按住画面再松开。\n仅释放本次诊断主动保留的读取授权；已有授权不动。不修改游戏文件或正式版存档。"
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
	# The same permission transaction as the ordinary mobile library.
	# This device witness never commits selection metadata, and rolls back
	# only the exact permission it acquired after a complete prior query.
	var stage := _witness_grants.stage_tree(tree)
	if not stage.ok:
		_finish({"status":"not_run", "grant":"stage_failed"})
		return
	var grant_token := int(stage.token)
	var took_grant := _witness_grants._stage_acquired
	var backend := AndroidDocuments.new()
	var grant: String = backend.setup(tree)
	if not grant.is_empty():
		var cleanup := _witness_grants.rollback_staged_tree(grant_token)
		_finish({"status":"not_run", "grant":grant, "grant_cleanup":"pass" if cleanup.is_empty() else "fail"})
		return
	var provider := Provider.new(backend)
	var result: Dictionary
	if manifest is Dictionary and manifest.get("schema") == 1 and manifest.has("ethornell_files") and \
			Witness._read(provider, ETH_MARKER, ETH_MARKER_BYTES.length()) == ETH_MARKER_BYTES.to_utf8_buffer():
		result = await _run_ethornell(provider, tree, manifest["ethornell_files"])
	else:
		var witness := Witness.new()
		var siglus_manifest: Variant = {"schema": manifest.get("schema"), "files": manifest.get("files")} if manifest is Dictionary else null
		result = witness.run(provider, tree, siglus_manifest, "liburgal_siglus_core.so")
		result["engine"] = "siglus"
		if result.get("native_provider_cpu") == "pass" and not witness.last_frame.is_empty():
			var image := Image.create_from_data(Witness.SIZE.x, Witness.SIZE.y, false, Image.FORMAT_RGBA8, witness.last_frame)
			_preview.texture = ImageTexture.create_from_image(image)
	result["grant"] = "pass"
	result["android_api"] = backend.api_level
	result["provider"] = "android_external_storage" if tree.begins_with("content://com.android.externalstorage.documents/tree/") else "other_documents_provider"
	result["system_revocation_after_restart"] = "not_run"
	var released := _witness_grants.rollback_staged_tree(grant_token)
	result["grant_cleanup"] = "pass" if released.is_empty() else "fail"
	result["persisted_grant_guard"] = "fail"
	if released.is_empty():
		if took_grant and provider.vfs_stat("") == "EACCES" and not _witness_grants.has_read_grant(tree):
			result["persisted_grant_guard"] = "pass"
		elif not took_grant and _witness_grants.has_read_grant(tree):
			result["persisted_grant_guard"] = "preexisting_preserved"
	if result["persisted_grant_guard"] == "fail":
		result["status"] = "incomplete"
	_finish(result)


# This observer never fabricates touch input. Normal Godot emulates a mouse
# from the actual handset touch; its viewport routes that event to Urgal.
func _input(event: InputEvent) -> void:
	if not _touch_armed or _eth_engine == null or not event is InputEventScreenTouch:
		return
	var touch := event as InputEventScreenTouch
	if touch.pressed and _touch_index == -1 and _eth_engine.framebuffer.screen_to_logical(touch.position).x >= 0:
		_touch_index = touch.index
		_touch_down = true
	elif not touch.pressed and touch.index == _touch_index:
		_touch_up = true


static func _eth_metadata(provider: RefCounted, files: Variant) -> bool:
	if not files is Dictionary or files.size() != 3:
		return false
	var sizes := {ETH_MARKER: ETH_MARKER_BYTES.length(), "system.arc":4990, "slot.txt":6}
	# Marker first, then exact qualified inventory; never inspect a real game.
	if Witness._read(provider, ETH_MARKER, sizes[ETH_MARKER]) != ETH_MARKER_BYTES.to_utf8_buffer():
		return false
	if not Witness._listing(provider, "", {ETH_MARKER:1, "system.arc":1, "slot.txt":1}):
		return false
	for name: String in sizes:
		var expected: Variant = files.get(name)
		if not expected is Dictionary or expected.size() != 2 or expected.get("size") != sizes[name] or not expected.get("sha256") is String:
			return false
		var data: Variant = Witness._read(provider, name, sizes[name])
		if not data is PackedByteArray or Witness._digest(data) != expected["sha256"]:
			return false
		if name == "system.arc" and expected["sha256"] != ETH_ARC_SHA:
			return false
		if name == "slot.txt" and data != "SOURCE".to_utf8_buffer():
			return false
	return true


func _eth_frame() -> PackedByteArray:
	if _eth_engine == null or _eth_launcher.active_engine != _eth_engine:
		return PackedByteArray()
	var hardware: bool = _eth_engine.get_runtime_status().presentation_mode == "render_ir"
	if hardware and not _eth_engine.request_native_frame_capture():
		return PackedByteArray()
	# Deliberate exact fixture steps use the normal host callback, not a
	# second VM or render path. This does not claim handset frame pacing.
	_eth_launcher._process(0.016)
	if _eth_launcher.active_engine != _eth_engine:
		return PackedByteArray()
	if not hardware:
		var surface := _eth_engine.framebuffer.surface
		return surface.image.get_data() if surface != null and surface.image.get_size() == ETH_SIZE else PackedByteArray()
	var generation := int(_eth_engine.core_host.call("get_frame_index"))
	var deadline := Time.get_ticks_msec() + 4000
	while int(_eth_engine.get_runtime_status().resident_generation) != generation:
		if Time.get_ticks_msec() >= deadline:
			return PackedByteArray()
		await get_tree().process_frame
		if _eth_launcher.active_engine != _eth_engine:
			return PackedByteArray()
		_eth_launcher._process(0.0)
	while Time.get_ticks_msec() < deadline:
		if _eth_launcher.active_engine != _eth_engine:
			return PackedByteArray()
		var captured := _eth_engine.take_native_frame_capture(generation)
		if not captured.is_empty():
			return captured.bytes if captured.ok else PackedByteArray()
		await get_tree().process_frame
	return PackedByteArray()


func _eth_wait_touch(pressed: bool, before: int) -> bool:
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline and _eth_launcher.active_engine == _eth_engine:
		if pressed and _touch_up:
			return false # Require an actual held press, not a synthetic replay.
		if (_touch_down if pressed else _touch_up):
			await get_tree().process_frame
			if _eth_launcher.active_engine != _eth_engine:
				return false
			var accepted: bool = _eth_engine._input._buttons.has(MOUSE_BUTTON_LEFT) == pressed
			if accepted and _eth_engine._input.get_dispatched_count() > before:
				return true
		await get_tree().process_frame
	return false


func _eth_body(provider: RefCounted, tree: String, files: Variant, result: Dictionary) -> void:
	if not _eth_metadata(provider, files):
		result["metadata"] = "fail"
		return
	result["metadata"] = "pass"
	var lease: Variant = provider.vfs_open_owned("system.arc")
	if not lease is RefCounted:
		result["java_owned_descriptor"] = "fail"
		return
	var descriptor_ok: bool = lease.urgal_owned_fd() >= 0 and lease.urgal_owned_size() == 4990
	var descriptor_closed: bool = lease.urgal_owned_close() and lease.urgal_owned_fd() == -1
	lease = null
	if not descriptor_ok or not descriptor_closed:
		result["java_owned_descriptor"] = "fail"
		return
	result["java_owned_descriptor"] = "pass"
	_eth_scratch = "user://urgal-saf-ethornell-%d" % Time.get_ticks_usec()
	if DirAccess.dir_exists_absolute(_eth_scratch) or DirAccess.make_dir_absolute(_eth_scratch) != OK:
		_eth_scratch = ""
		return
	_panel.hide()
	_eth_launcher = load("res://scenes/urgal_main.tscn").instantiate() as UrgalLauncher
	_eth_launcher.save_root = _eth_scratch
	add_child(_eth_launcher)
	_eth_launcher.set_process(false)
	# Bypass only the deliberately closed mobile shelf admission, not
	# native creation, VFS, registry, input, presentation or save ownership.
	var boot := _eth_launcher.boot_game_dir(tree, tree)
	if not boot.ok:
		result["launcher_boot"] = "fail"
		return
	_eth_engine = _eth_launcher.active_engine as UrgalEthornellEngine
	if _eth_engine == null or _eth_engine.get_runtime_status().core_name != "urgal_ethornell_core":
		result["launcher_boot"] = "fail"
		return
	result["launcher_boot"] = "pass"
	if _eth_engine._resident != null:
		_eth_retirement = weakref(_eth_engine._resident)
	if _eth_launcher.mobile != null:
		_eth_launcher.mobile.library.hide()
		_eth_launcher.mobile._orientation(true)
		_eth_launcher.mobile._fit_game()
	_eth_prompt = Label.new()
	_eth_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_eth_prompt.position = Vector2(16, 16)
	_eth_prompt.z_index = 100
	_eth_prompt.add_theme_color_override("font_color", Color.WHITE)
	_eth_prompt.add_theme_color_override("font_shadow_color", Color.BLACK)
	_eth_prompt.add_theme_constant_override("shadow_offset_x", 2)
	_eth_prompt.add_theme_constant_override("shadow_offset_y", 2)
	_eth_prompt.text = "请稍候，正在核验原生画面"
	add_child(_eth_prompt)
	await get_tree().process_frame
	var save_file := _eth_launcher.save_sandbox.get_game_dir().path_join("BGI.gdb")
	var initial := await _eth_frame()
	result["presentation_mode"] = _eth_engine.get_runtime_status().presentation_mode if _eth_launcher.active_engine == _eth_engine else "not_run"
	if initial.size() != ETH_SIZE.x * ETH_SIZE.y * 4 or Witness._digest(initial) != ETH_RED_SHA:
		result["red_frame"] = "fail"
		return
	result["red_frame"] = "pass"
	var status := _eth_engine.get_runtime_status()
	if status.software_audio_frames <= 0 or status.software_audio_peak <= 0.001:
		result["audio_host"] = "fail"
		return
	result["audio_host"] = "pass"
	if FileAccess.file_exists(save_file):
		result["private_save"] = "fail"
		return
	_touch_armed = true
	_touch_index = -1
	_touch_down = false
	_touch_up = false
	var before := _eth_engine._input.get_dispatched_count()
	_eth_prompt.text = "请按住红色画面中央，直到提示松开"
	if not await _eth_wait_touch(true, before):
		result["touch_press"] = "fail"
		return
	result["touch_press"] = "pass"
	var green := await _eth_frame()
	if green.size() != ETH_SIZE.x * ETH_SIZE.y * 4 or Witness._digest(green) != ETH_GREEN_SHA:
		result["green_frame"] = "fail"
		return
	result["green_frame"] = "pass"
	if not FileAccess.file_exists(save_file) or provider.vfs_stat("BGI.gdb") != "ENOENT" or \
			Witness._read(provider, "slot.txt", 6) != "SOURCE".to_utf8_buffer():
		result["private_save"] = "fail"
		return
	result["private_save"] = "pass"
	if _touch_up:
		result["touch_release"] = "fail"
		return
	before = _eth_engine._input.get_dispatched_count()
	_eth_prompt.text = "绿色画面通过，请松开手指"
	if not await _eth_wait_touch(false, before):
		result["touch_release"] = "fail"
		return
	result["touch_release"] = "pass"
	_eth_launcher._process(0.016)
	if _eth_launcher.active_engine != null:
		result["quit"] = "fail"
		return
	result["quit"] = "pass"
	var image := Image.create_from_data(ETH_SIZE.x, ETH_SIZE.y, false, Image.FORMAT_RGBA8, green)
	_preview.texture = ImageTexture.create_from_image(image)


func _run_ethornell(provider: RefCounted, tree: String, files: Variant) -> Dictionary:
	var result := {"schema":1, "engine":"ethornell", "fixed_steps":true, "metadata":"not_run",
		"java_owned_descriptor":"not_run", "launcher_boot":"not_run", "red_frame":"not_run",
		"audio_host":"not_run", "touch_press":"not_run", "green_frame":"not_run", "private_save":"not_run",
		"touch_release":"not_run", "quit":"not_run", "cleanup":"not_run", "renderer_retired":"not_run"}
	await _eth_body(provider, tree, files, result)
	_touch_armed = false
	_eth_engine = null
	if is_instance_valid(_eth_launcher):
		_eth_launcher.stop_game()
		_eth_launcher.queue_free()
		_eth_launcher = null
	if is_instance_valid(_eth_prompt):
		_eth_prompt.queue_free()
		_eth_prompt = null
	await get_tree().process_frame
	await get_tree().process_frame
	var deadline := Time.get_ticks_msec() + 4000
	while _eth_retirement != null and _eth_retirement.get_ref() != null and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	result["renderer_retired"] = "pass" if _eth_retirement == null or _eth_retirement.get_ref() == null else "fail"
	_eth_retirement = null
	result["cleanup"] = "pass" if _eth_scratch.is_empty() or Witness._remove_owned(_eth_scratch) else "fail"
	_eth_scratch = ""
	_panel.show()
	result["status"] = "pass"
	for key: String in ["metadata", "java_owned_descriptor", "launcher_boot", "red_frame", "audio_host",
		"touch_press", "green_frame", "private_save", "touch_release", "quit", "cleanup", "renderer_retired"]:
		if result[key] != "pass":
			result["status"] = "incomplete"
	return result


func _finish(result: Dictionary) -> void:
	_report = result
	_report["protocol"] = "urgal_saf_witness_v1"
	_report["godot_version"] = Engine.get_version_info().get("string", "unknown")
	_status.text = ("生成资源测试通过。点击复制结果。" if result.get("status") == "pass" else "检测未完成或有失败。点击复制结果。")
	_choose.disabled = false
	_copy.disabled = false
