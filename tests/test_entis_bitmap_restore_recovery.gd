extends SceneTree
## An ordinary generated File.SaveObject document refers to actual mounted
## images. Missing/invalid nested media must reject without script exceptions
## or mutating the existing visible target, while valid backup recovery works.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")

const RED := Color(1, 0, 0, 1)
const BLACK := Color(0, 0, 0, 1)
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _string(s: String) -> PackedByteArray:
	return PackedByteArray([2, 0, 6]) + D._name(s)

static func _sleep() -> PackedByteArray:
	return D._int(60_000) + D._call("Sleep", 1) + PackedByteArray([1])

static func _receipt(method: String, field: String, args: PackedByteArray) -> PackedByteArray:
	return PROGRAM._story_field("receipt", field, D._data("file") + args + D._call(method, 2, true))

static func _save(filename: String, field: String) -> PackedByteArray:
	return D._exec("file", "Open", _string(filename) + D._int(5), 2) \
		+ _receipt("SaveObject", field, D._data("source")) + D._exec("file", "Close")

static func _load(filename: String, field: String) -> PackedByteArray:
	return D._exec("file", "Open", _string(filename) + D._int(0), 2) \
		+ _receipt("LoadObject", field, D._data("target")) + D._exec("file", "Close")

static func _malformed_archive() -> PackedByteArray:
	var filename := "corrupt.eri"
	var bytes := PackedByteArray([0, 1, 2])
	var offset := 16 + 4 + 40 + filename.length()
	var directory := D._u32(1) + D._u32(bytes.size()) + D._u32(0) + D._u32(0) + D._u32(0)
	directory += D._u32(offset) + D._u32(0) + D._u32(0) + D._u32(0) + D._u32(0)
	directory += D._u32(filename.length()) + filename.to_ascii_buffer()
	var archive := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x02000400) + D._u32(0)
	archive.append_array("ERISA-Archive file".to_ascii_buffer())
	archive.resize(64)
	return archive + D._section("DirEntry", directory) + D._section("filedata", bytes)

static func _fixture(game: String, mode: String) -> bool:
	if not D.write(game) \
		or not PROGRAM._write_fixture_bytes(game.path_join("system/demo_forms.noa"),
			PROGRAM._pack_staged_forms('<forms><page id="fixture" width="16" height="16"/></forms>', true)) \
		or not PROGRAM._write_fixture_bytes(game.path_join("system/corrupt.noa"), _malformed_archive()):
		return false
	var objects := {"source": "Sprite", "target": "Sprite", "resource": "Resource", "receipt": "Point",
		"window": "Window", "file": "File", "skin": "ResourceManager", "rect": "Rect"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("demo_forms.noa"), 1)
	code += D._exec("skin", "LoadResource", _string("corrupt.noa"), 1)
	code += D._exec("resource", "LoadImage", _string("tile.eri"), 1)
	if mode in ["missing-direct", "missing-alpha"]:
		code += D._exec("source", "LoadImage", _string("tile.eri"), 1)
		if mode == "missing-alpha":
			code += D._exec("source", "SetAlphaImage", D._data("resource") + D._int(256), 2)
	else:
		code += D._exec("source", "AttachImage", D._data("resource"), 1)
	code += D._exec("source", "MovePosition", D._int(4) + D._int(8), 2)
	code += D._exec("source", "SetVisible", D._int(1), 1)
	code += D._exec("target", "CreateSprite", D._int(0x04000001) + D._int(2) + D._int(2), 3)
	code += D._exec("target", "FillRect", D._data("rect") + D._int(0xff0000) + D._int(0) + D._int(0), 4)
	code += D._exec("target", "MovePosition", D._int(32) + D._int(12), 2)
	code += D._exec("target", "SetVisible", D._int(1), 1) + D._exec("window", "AddSprite", D._int(1) + D._data("target"), 2)
	for field: String in ["save1", "save2", "valid", "first_load", "later_load"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	code += _save("recovery.json", "save1")
	if mode.begins_with("backup"):
		# The second save retains the first one as the ordinary .bak.
		code += D._exec("source", "MovePosition", D._int(12) + D._int(8), 2) + _save("recovery.json", "save2")
	code += _save("valid.json", "valid") + _sleep()
	code += _load("recovery.json", "first_load") + _sleep()
	# Ordinary later input/operation still works after a refused restore.
	code += D._exec("target", "SetTransparency", D._int(64), 1) + _sleep()
	code += _load("valid.json", "later_load") + _sleep() + PackedByteArray([9, 1])
	var functions := D._u32(1) + D._u32(code.size()) + D._u32(0) + D._u32(entries.size())
	for name: String in entries:
		functions += D._u32(entries[name]) + D._name(name)
	var data := D._u32(objects.size())
	for name: String in objects:
		data += D._name(name) + D._u32(0x80000000) + D._u32(0) + D._name(objects[name])
	var sections := D._section("image", code + D._int(7) + PackedByteArray([9, 0])) + D._section("function", functions) + D._section("data", data)
	var header := D.ARCHIVE_HEADER.hex_decode() + D._u32(0xffffffff) + D._u32(0) + "Cotopha Image file".to_ascii_buffer()
	header.resize(56)
	return PROGRAM._write_fixture_bytes(game.path_join("system/yosuga.csx"), header + D._u32(sections.size()) + D._u32(0) + sections)

func _advance(player: Variant, vm: VM) -> bool:
	var now := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		player.run_runtime_frame(0.0, now)
		await process_frame
		if vm.cooperative_sleep_deadline_usec > now:
			return true
	return false

static func _projected(player: Variant, sprite: HOST.HostSprite) -> Texture2D:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return surface.texture if surface != null else null

static func _vary_only_generated_source(path: String, mode: String) -> bool:
	var document: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not document is Dictionary or not document.get("payload") is Dictionary:
		return false
	var payload: Dictionary = document.payload
	if payload.get("__type__") != "HostSprite":
		return false
	if mode == "missing-direct":
		if payload.get("filename") != "tile.eri":
			return false
		payload["filename"] = "missing.eri"
	else:
		var field := "alpha_resource" if mode == "missing-alpha" else "attached_resource"
		var nested: Variant = payload.get(field)
		if not nested is Dictionary or nested.get("__type__") != "HostResource" or nested.get("name") != "tile.eri":
			return false
		nested["name"] = "corrupt.eri" if "corrupt" in mode else "missing.eri"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(document))
	file.close()
	return true

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-restore-recovery")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generate actual authored restore fixture: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated restore boot: " + mode)
		view.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if vm == null:
			vm = player.vm as VM
		if vm != null and vm.cooperative_sleep_deadline_usec > 0:
			break
	player.set_process(false)
	if vm == null or vm.cooperative_sleep_deadline_usec <= 0:
		_check(false, "VM reached authored post-save wait: " + mode)
		launcher.stop_game()
		view.free()
		return
	var source := vm.data_by_name.get("source") as HOST.HostSprite
	var target := vm.data_by_name.get("target") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	if source == null or target == null or receipt == null or source.image == null or target.image == null:
		_check(false, "Actual mounted source and target surfaces loaded: " + mode)
		launcher.stop_game()
		view.free()
		return
	var backup := mode.begins_with("backup")
	var restores := mode == "valid" or backup
	var path: String = player.host.get_save_path("recovery.json")
	var valid_path: String = player.host.get_save_path("valid.json")
	_check(int(receipt.get_field("save1")) == 0 and int(receipt.get_field("valid")) == 0
		and FileAccess.file_exists(path) and FileAccess.file_exists(valid_path)
		and (not backup or (int(receipt.get_field("save2")) == 0 and FileAccess.file_exists(path + ".bak"))),
		"Actual File.SaveObject committed generated primary/valid controls and any backup: " + mode)
	var before_image := target.image
	var before_texture := target.texture
	var before_position := target.position
	var before_pixels := before_image.get_data()
	var before_fields := target.fields.duplicate(true)
	_check(before_image.get_pixel(0, 0) == RED and source.image.get_pixel(0, 0) == BLACK
		and _projected(player, target) == before_texture, "Target is an independent actual visible bitmap: " + mode)
	if mode != "valid" and not _vary_only_generated_source(path, mode):
		_check(false, "Could not vary only the generated saved media descriptor: " + mode)
		launcher.stop_game()
		view.free()
		return
	_check(await _advance(player, vm), "Actual strict File.LoadObject returns: " + mode)
	print("Generated image recovery %s code=%s target=%s position=%s attached=%s" % [
		mode, receipt.get_field("first_load"), target.image.get_pixel(0, 0), target.position, target.attached_resource != null])
	if restores:
		_check(int(receipt.get_field("first_load")) == 0 and target.image.get_pixel(0, 0) == BLACK
			and target.position == Vector2i(4, 8) and target.attached_resource != null
			and target.image == target.attached_resource.image and _projected(player, target) == target.texture,
			"Valid primary or untouched backup commits its actual authored image graph: " + mode)
	else:
		_check(int(receipt.get_field("first_load")) == 1 and target.image == before_image and target.texture == before_texture
			and target.position == before_position and target.image.get_data() == before_pixels
			and target.fields == before_fields and target.filename.is_empty() and target.attached_resource == null
			and _projected(player, target) == before_texture and not player.host.last_error.is_empty(),
			"Failed strict source hydration leaves original live target and texture untouched: " + mode)
	_check(await _advance(player, vm) and target.transparency == 64 and vm.last_error.is_empty(),
		"Ordinary subsequent authored operation still works after strict restore: " + mode)
	_check(await _advance(player, vm), "Actual later valid File.LoadObject returns: " + mode)
	_check(int(receipt.get_field("later_load")) == 0 and target.image.get_pixel(0, 0) == BLACK
		and target.position == (Vector2i(12, 8) if backup else Vector2i(4, 8)) and target.transparency == 0
		and target.filename == "tile.eri" and target.animation_frames.size() == 1,
		"Independent valid saved graph can always restore after previous rejection/recovery: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual restore recovery requires registered YzkCodec")
		quit(2)
		return
	for mode: String in ["valid", "missing-attached", "corrupt-attached", "missing-direct", "missing-alpha",
			"backup-missing", "backup-corrupt"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_bitmap_restore_recovery: actual file save, strict rejection, untouched live target, backup and later valid restore")
	quit(1 if failures else 0)
