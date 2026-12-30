extends SceneTree
## Ordinary file-backed CSX image source transitions and save descriptor
## consistency. Generated inputs only, through the real codec and launcher.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")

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

static func _receipt(object: String, method: String, args: PackedByteArray, argc: int, field: String, target := "receipt") -> PackedByteArray:
	return PROGRAM._story_field(target, field, D._data(object) + args + D._call(method, argc + 1, true))

static func _eri(frame_count: int) -> PackedByteArray:
	# The literal 2x2 Gray8 zero residuals are generated; separate frame
	# counts independently distinguish resource descriptors on restore.
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += D._u32(value)
	var header := PackedByteArray()
	for value: int in [0x00020100, 1, 0, frame_count, frame_count * 100]:
		header += D._u32(value)
	var frame := D._section("ImageFrm", PackedByteArray([8, 0, 0, 8, 0x28]))
	var stream := PackedByteArray()
	for index in frame_count:
		stream += frame
	return tile + D._section("Header  ", D._section("FileHdr ", header) + D._section("ImageInf", info)) + D._section("Stream  ", stream)

static func _archive() -> PackedByteArray:
	var members := {"system.inf": '<forms><page id="fixture" width="16" height="16"/></forms>'.to_utf8_buffer(),
		"single.eri": _eri(1), "double.eri": _eri(2), "corrupt.eri": PackedByteArray([0, 1, 2])}
	var offset := 16 + 4 + 40 * members.size()
	for filename: String in members:
		offset += filename.length()
	var directory := D._u32(members.size())
	var payload := PackedByteArray()
	for filename: String in members:
		var bytes: PackedByteArray = members[filename]
		directory += D._u32(bytes.size()) + D._u32(0) + D._u32(0) + D._u32(0)
		directory += D._u32(offset + payload.size()) + D._u32(0) + D._u32(0) + D._u32(0) + D._u32(0)
		directory += D._u32(filename.length()) + filename.to_ascii_buffer()
		payload += D._section("filedata", bytes)
	var archive := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x02000400) + D._u32(0)
	archive.append_array("ERISA-Archive file".to_ascii_buffer())
	archive.resize(64)
	return archive + D._section("DirEntry", directory) + payload

static func _fixture(game: String, mode: String) -> bool:
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/source.noa"), _archive()):
		return false
	# The native application Window is the fifth typed data item.
	var objects := {"a": "Sprite", "resource": "Resource", "restored": "Sprite", "receipt": "Point",
		"window": "Window", "file": "File", "skin": "ResourceManager", "save_receipt": "Point"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("source.noa"), 1)
	code += PROGRAM._story_field("receipt", "x", D._int(-99))
	code += PROGRAM._story_field("receipt", "y", D._int(-99))
	code += PROGRAM._story_field("save_receipt", "x", D._int(-99))
	var begins_attached := mode in ["attached-control", "replace-attached", "failed-attached", "failed-resource"]
	if begins_attached:
		code += D._exec("resource", "LoadImage", _string("single.eri"), 1)
		code += D._exec("a", "AttachImage", D._data("resource"), 1)
	elif mode != "failed-first":
		code += D._exec("a", "LoadImage", _string("single.eri"), 1)
	code += D._exec("a", "SetVisible", D._int(1), 1)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("a"), 2) + _sleep()
	if mode in ["replace-attached", "replace-direct"]:
		code += _receipt("a", "LoadImage", _string("double.eri"), 1, "x")
	elif mode in ["failed-lazy-attach", "lazy-attach"]:
		var field := "ID_corrupt" if mode == "failed-lazy-attach" else "ID_double"
		var source := D._data("skin") + PackedByteArray([10, 6]) + D._name(field)
		code += _receipt("a", "AttachImage", source, 1, "x")
	elif mode == "failed-resource":
		code += _receipt("resource", "LoadImage", _string("corrupt.eri"), 1, "x")
	elif mode in ["failed-missing", "failed-attached", "failed-first"]:
		code += _receipt("a", "LoadImage", _string("missing.eri"), 1, "x")
	elif mode == "failed-corrupt":
		code += _receipt("a", "LoadImage", _string("corrupt.eri"), 1, "x")
	code += _sleep()
	code += D._exec("file", "Open", _string("source.json") + D._int(5), 2)
	code += _receipt("file", "SaveObject", D._data("a"), 1, "x", "save_receipt") + D._exec("file", "Close") + _sleep()
	code += D._exec("file", "Open", _string("source.json") + D._int(0), 2)
	code += _receipt("file", "LoadObject", D._data("restored"), 1, "y") + D._exec("file", "Close")
	code += D._exec("restored", "MovePosition", D._int(16) + D._int(0), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2) + _sleep()
	# A later direct success remains possible after the failed attempt.
	code += _receipt("a", "LoadImage", _string("double.eri"), 1, "x") + _sleep() + PackedByteArray([9, 1])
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

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-bitmap-source")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generate actual source transition files: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated Title boot: " + mode)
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
		_check(false, "Generated actual VM reached authored wait: " + mode)
		launcher.stop_game()
		view.free()
		return
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var resource := vm.data_by_name.get("resource") as HOST.HostResource
	var restored := vm.data_by_name.get("restored") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	var save_receipt := vm.data_by_name.get("save_receipt") as VM.CsxInstance
	var skin := vm.data_by_name.get("skin") as HOST.HostResourceManager
	var begins_attached := mode in ["attached-control", "replace-attached", "failed-attached", "failed-resource"]
	var initially_empty := mode == "failed-first"
	_check(a != null and resource != null and restored != null and receipt != null and save_receipt != null,
		"Actual generated objects present: " + mode)
	if a == null or resource == null or restored == null or receipt == null or save_receipt == null:
		launcher.stop_game()
		view.free()
		return
	var before_archive := a.archive_hint
	var before_image := a.image
	var before_texture := a.texture
	var before_frames := a.animation_frames.duplicate()
	var before_pixels := before_image.get_data() if before_image != null else PackedByteArray()
	_check(a.filename == ("" if initially_empty else "single.eri")
		and a.animation_frames.size() == (0 if initially_empty else 1)
		and a.attached_resource == (resource if begins_attached else null)
		and _projected(player, a) == before_texture,
		"Initial actual bitmap source and projection coherent: " + mode)
	_check(await _advance(player, vm), "Actual authored requested source transition ends: " + mode)
	var replaced := mode in ["replace-attached", "replace-direct", "lazy-attach"]
	var failed := mode.begins_with("failed")
	var expected_file := "double.eri" if replaced else ("" if initially_empty else "single.eri")
	var expected_frames := 2 if replaced else (0 if initially_empty else 1)
	var expected_attachment: HOST.HostResource = resource if begins_attached and not replaced else null
	if mode == "lazy-attach":
		expected_attachment = skin.get_resource("ID_double") as HOST.HostResource
	var expected_archive := "source.noa" if mode == "lazy-attach" else before_archive
	if mode == "failed-lazy-attach":
		var corrupt := skin.get_resource("ID_corrupt") as HOST.HostResource
		_check(corrupt != null and corrupt.image == null and not player.host.last_error.is_empty(),
			"Actual lazy resource attachment attempted and rejected malformed ERI")
	print("Generated source transition %s code=%s file=%s frames=%d attached=%s physical_same=%s" % [
		mode, receipt.get_field("x"), a.filename, a.animation_frames.size(),
		a.attached_resource.name if a.attached_resource != null else "-", before_image == a.image])
	_check(int(receipt.get_field("x")) == (1 if failed and mode != "failed-lazy-attach" else (0 if replaced or mode == "failed-lazy-attach" else -99)),
		"Actual CSX LoadImage return code: " + mode)
	_check(a.filename == expected_file and a.archive_hint == expected_archive and a.attached_resource == expected_attachment
		and a.animation_frames.size() == expected_frames, "Only a committed source owns the live save descriptor: " + mode)
	if failed or mode == "attached-control":
		_check(a.image == before_image and a.texture == before_texture and a.animation_frames == before_frames
			and (initially_empty or a.image.get_data() == before_pixels) and _projected(player, a) == before_texture,
			"Rejected decode cannot replace the previous live pixels/texture/animation or projection: " + mode)
	else:
		_check(a.image != before_image and a.texture != before_texture and _projected(player, a) == a.texture,
			"Successful direct load publishes new bitmap and texture: " + mode)
	if begins_attached:
		_check(resource.name == "single.eri" and resource.image == before_image,
			"Independent original Resource remains valid after a direct replacement or failed decode: " + mode)
	_check(await _advance(player, vm), "Actual File.SaveObject authored return: " + mode)
	_check(int(save_receipt.get_field("x")) == 0 and FileAccess.file_exists(player.host.get_save_path("source.json")),
		"Actual save document committed: " + mode)
	_check(await _advance(player, vm), "Actual File.LoadObject authored return: " + mode)
	print("Generated source restore %s code=%s file=%s frames=%d attached=%s" % [
		mode, receipt.get_field("y"), restored.filename, restored.animation_frames.size(),
		restored.attached_resource.name if restored.attached_resource != null else "-"])
	_check(int(receipt.get_field("y")) == 0 and restored.filename == expected_file and restored.archive_hint == expected_archive
		and restored.animation_frames.size() == expected_frames and _projected(player, restored) == restored.texture,
		"Strict authored restore must reconstruct the committed source: " + mode)
	_check((restored.attached_resource != null) == (expected_attachment != null)
		and (restored.attached_resource == null or (restored.attached_resource.name == expected_file
			and restored.image == restored.attached_resource.image)),
		"Restored attachment identity corresponds to the committed source: " + mode)
	_check(await _advance(player, vm), "Actual later successful replacement return: " + mode)
	_check(int(receipt.get_field("x")) == 0 and a.filename == "double.eri" and a.attached_resource == null
		and a.animation_frames.size() == 2 and a.image != null,
		"Successful later direct load remains possible after rejection/control: " + mode)
	_check(vm.last_error.is_empty(), "No authored VM errors: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual bitmap source replacement needs the real codec")
		quit(2)
		return
	for mode: String in ["attached-control", "replace-attached", "replace-direct", "failed-missing",
			"failed-corrupt", "failed-attached", "failed-resource", "failed-first", "lazy-attach", "failed-lazy-attach"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_bitmap_source_replace: actual source transition, rejected decode, save and reload")
	quit(1 if failures else 0)
