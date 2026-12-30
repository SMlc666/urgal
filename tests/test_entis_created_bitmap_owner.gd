extends SceneTree
## Actual CreateSprite must own the newly created bitmap, not the previous
## loaded/attached animated source. All image bytes are generated fixtures.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const RED := Color(1, 0, 0, 1)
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

static func _receipt(object: String, method: String, args: PackedByteArray, argc: int, field: String) -> PackedByteArray:
	return PROGRAM._story_field("receipt", field, D._data(object) + args + D._call(method, argc + 1, true))

static func _old_archive() -> PackedByteArray:
	# Two independent 2x2 Gray8 frames, constant values zero and 32.
	# The second generated gamma block encodes one +32 residual and three zeros.
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += D._u32(value)
	var header := PackedByteArray()
	for value: int in [0x00020100, 1, 0, 2, 200]:
		header += D._u32(value)
	var bytes := tile + D._section("Header  ", D._section("FileHdr ", header) + D._section("ImageInf", info))
	bytes += D._section("Stream  ", D._section("ImageFrm", "0800000828".hex_decode()) + D._section("ImageFrm", "080000084aa980".hex_decode()))
	var filename := "old.eri"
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
		or not PROGRAM._write_fixture_bytes(game.path_join("system/source.noa"), _old_archive()):
		return false
	var objects := {"a": "Sprite", "b": "Sprite", "restored": "Sprite", "receipt": "Point",
		"window": "Window", "file": "File", "skin": "ResourceManager", "rect": "Rect"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("demo_forms.noa"), 1)
	code += D._exec("skin", "LoadResource", _string("source.noa"), 1)
	for field: String in ["create", "save", "load", "reload"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	code += D._exec("b", "LoadImage", _string("old.eri"), 1)
	code += D._exec("b", "MovePosition", D._int(48) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("b"), 2)
	if mode.contains("attached"):
		var resource := D._data("skin") + PackedByteArray([10, 6]) + D._name("ID_old")
		code += D._exec("a", "AttachImage", resource, 1)
	elif mode != "fresh":
		code += D._exec("a", "LoadImage", _string("old.eri"), 1)
	if mode != "fresh":
		code += D._exec("a", "BeginAnimation", D._int(-1) + D._int(0) + D._int(200), 3)
	code += D._exec("a", "SetVisible", D._int(1), 1)
	code += D._exec("a", "MovePosition", D._int(16) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("a"), 2) + _sleep()
	if mode == "stopped":
		code += D._exec("a", "EndAnimation")
	elif mode == "released":
		code += D._exec("a", "Release")
	var failed := mode.begins_with("failed")
	# The official Godot Image limit is an explicit invalid-size boundary;
	# do not ask the codec to allocate a stress-test bitmap.
	var width := Image.MAX_WIDTH + 1 if failed else (0 if mode == "clamped" else 3)
	var height := 1 if failed else (0 if mode == "clamped" else 2)
	code += _receipt("a", "CreateSprite", D._int(0x04000001) + D._int(width) + D._int(height), 3, "create")
	if failed:
		code += _sleep()
	else:
		code += _sleep()
		code += D._exec("a", "FillRect", D._data("rect") + D._int(0xff0000) + D._int(0) + D._int(0), 4)
		code += D._exec("a", "SetVisible", D._int(1), 1)
		# Generated mutable pixel serialization is not required; its save
		# descriptor must simply not resurrect the replaced loaded source.
		code += D._exec("file", "Open", _string("created.json") + D._int(5), 2)
		code += _receipt("file", "SaveObject", D._data("a"), 1, "save") + D._exec("file", "Close") + _sleep()
		code += D._exec("file", "Open", _string("created.json") + D._int(0), 2)
		code += _receipt("file", "LoadObject", D._data("restored"), 1, "load") + D._exec("file", "Close") + _sleep()
		# This resource belongs to another mounted archive. A stale previous
		# attachment hint must not constrain the new procedural owner.
		code += _receipt("a", "LoadImage", _string("tile.eri"), 1, "reload") + _sleep()
	code += PackedByteArray([9, 1])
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

func _tick(player: Variant, vm: VM, delta: float) -> void:
	player.run_runtime_frame(delta, vm.cooperative_sleep_deadline_usec - 1)
	await process_frame

static func _projected(player: Variant, sprite: HOST.HostSprite) -> Texture2D:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return surface.texture if surface != null else null

static func _gray(image: Image) -> int:
	return roundi(image.get_pixel(0, 0).r * 255.0) if image != null and not image.is_empty() else -1

static func _red_bitmap(image: Image, extent: Vector2i) -> bool:
	if image == null or image.is_empty() or image.get_size() != extent:
		return false
	for y in extent.y:
		for x in extent.x:
			if image.get_pixel(x, y) != RED:
				return false
	return true

static func _retired(sprite: HOST.HostSprite, host: HOST) -> bool:
	return sprite.filename.is_empty() and sprite.archive_hint.is_empty() and sprite.attached_resource == null \
		and sprite.animation_frames.is_empty() and sprite.animation_frame_sizes.is_empty() \
		and sprite.animation_sequence.is_empty() and sprite.animation_total_time_ms == 0 \
		and sprite.animation_loop_count == 0 and sprite.animation_elapsed_ms == 0.0 and sprite.animation_duration_ms == 0.0 \
		and sprite.animation_begin_sequence == 0 and sprite.animation_start_sequence == 0 \
		and sprite.animation_turn_sequence == -1 and sprite.animation_rewind_sequence == 0 and sprite.animation_view_frame == -1 \
		and not host.active_animated_sprites.has(sprite.get_instance_id())

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-created-bitmap")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generate actual created bitmap fixture: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated bitmap creation boot: " + mode)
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
		_check(false, "Actual ordinary bitmap fixture reaches authored wait: " + mode)
		launcher.stop_game()
		view.free()
		return
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var b := vm.data_by_name.get("b") as HOST.HostSprite
	var restored := vm.data_by_name.get("restored") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	if a == null or b == null or restored == null or receipt == null or b.animation_frames.size() != 2:
		_check(false, "Actual mounted generated old source exists: " + mode)
		launcher.stop_game()
		view.free()
		return
	_check(_gray(b.animation_frames[0]) == 0 and _gray(b.animation_frames[1]) == 32,
		"Independent old two-frame source pixel oracle: " + mode)
	if mode != "fresh":
		await _tick(player, vm, 0.1)
		_check(a.animation_view_frame == 1 and _gray(a.image) == 32 and a.animation_loop_count == -1,
			"Actual source reached frame1 before CreateSprite: " + mode)
	var before_attachment := a.attached_resource
	var before_archive := a.archive_hint
	var before_file := a.filename
	var before_image := a.image
	var before_texture := a.texture
	var before_size := a.size
	var before_frames := a.animation_frames.duplicate()
	var before_elapsed := a.animation_elapsed_ms
	var before_position := a.position
	var reader_image := b.image
	_check(await _advance(player, vm), "Actual authored CreateSprite returns: " + mode)
	print("Generated created bitmap %s code=%s size=%s gray=%d frames=%d loop=%d" % [
		mode, receipt.get_field("create"), a.size, _gray(a.image), a.animation_frames.size(), a.animation_loop_count])
	if mode.begins_with("failed"):
		_check(int(receipt.get_field("create")) == 1 and a.filename == before_file and a.archive_hint == before_archive
			and a.attached_resource == before_attachment and a.image == before_image and a.texture == before_texture
			and a.size == before_size and a.animation_frames == before_frames and a.animation_elapsed_ms == before_elapsed
			and a.animation_loop_count == -1 and a.animation_view_frame == 1,
			"Rejected creation leaves existing image/source/animation owner unchanged: " + mode)
		await _tick(player, vm, 0.1)
		_check(a.animation_view_frame == 0 and _gray(a.image) == 0 and a.size == before_size,
			"Old actual animation continues after failed create: " + mode)
		launcher.stop_game()
		view.free()
		return
	var extent := Vector2i.ONE if mode == "clamped" else Vector2i(3, 2)
	var clear_pixels := PackedByteArray()
	clear_pixels.resize(extent.x * extent.y * 4)
	_check(int(receipt.get_field("create")) == 0 and a.image != null and a.image.get_size() == extent
		and a.image.get_data() == clear_pixels,
		"New CreateSprite clears all four pixel channels, including hidden transparent RGB: " + mode)
	_check(await _advance(player, vm), "Actual authored FillRect and SaveObject follow creation: " + mode)
	_check(int(receipt.get_field("create")) == 0 and _red_bitmap(a.image, extent)
		and a.size == extent and a.position == before_position and _projected(player, a) == a.texture,
		"Successful actual CreateSprite and FillRect publish the fresh authored surface: " + mode)
	_check(_retired(a, player.host), "Only new procedural bitmap owns the sprite, not old decoded/scheduled source: " + mode)
	_check(b.image == reader_image and _gray(b.image) == 0 and _gray(b.animation_frames[1]) == 32,
		"Independent ordinary old decoded reader remains pristine: " + mode)
	if before_attachment != null:
		_check(before_attachment.image != null and before_attachment.image_frames.size() == 2
			and _gray(before_attachment.image) == 0 and _gray(before_attachment.image_frames[1]) == 32,
			"Former explicitly attached Resource remains independent and intact: " + mode)
	var created_image := a.image
	var created_texture := a.texture
	_check(int(receipt.get_field("save")) == 0 and FileAccess.file_exists(player.host.get_save_path("created.json")),
		"Actual authored generated-source descriptor saves: " + mode)
	await _tick(player, vm, 0.1)
	print("Generated created bitmap next tick %s gray=%d extent=%s" % [mode, _gray(a.image), a.image.get_size() if a.image != null else Vector2i.ZERO])
	_check(a.image == created_image and a.texture == created_texture and _red_bitmap(a.image, extent)
		and _retired(a, player.host), "Old actual animation can never overwrite the newly created authored bitmap: " + mode)
	_check(await _advance(player, vm), "Actual authored created-source descriptor restores: " + mode)
	_check(int(receipt.get_field("load")) == 0 and _retired(restored, player.host)
		and restored.image == null and restored.texture == null,
		"Restore of procedural descriptor must not manufacture old loaded bitmap; dynamic pixels are not serialized: " + mode)
	_check(await _advance(player, vm), "Actual later load from independent mounted archive completes: " + mode)
	_check(int(receipt.get_field("reload")) == 0 and a.filename == "tile.eri" and a.attached_resource == null
		and a.animation_frames.size() == 1 and _gray(a.image) == 0 and a.size == Vector2i(2, 2),
		"Later ordinary image load is not constrained by a stale prior attachment hint: " + mode)
	_check(vm.last_error.is_empty(), "No generated created bitmap VM errors: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual generated created bitmap ownership requires YzkCodec")
		quit(2)
		return
	for mode: String in ["fresh", "active-direct", "active-attached", "stopped", "released", "clamped",
			"failed-direct", "failed-attached"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_created_bitmap_owner: actual procedural creation retires old source, animation, restore descriptor and failed-create control")
	quit(1 if failures else 0)
