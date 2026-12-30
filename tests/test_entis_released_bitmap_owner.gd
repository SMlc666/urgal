extends SceneTree
## Ordinary Sprite.Release and saved source ownership regression. Generated fixtures only.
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
		"window": "Window", "file": "File", "skin": "ResourceManager"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("demo_forms.noa"), 1)
	code += D._exec("skin", "LoadResource", _string("source.noa"), 1)
	for field: String in ["release", "release_again", "save", "load", "reload"]:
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
	if mode == "hidden-control":
		code += D._exec("a", "SetVisible", D._int(0), 1)
	else:
		code += _receipt("a", "Release", PackedByteArray(), 0, "release")
		code += _receipt("a", "Release", PackedByteArray(), 0, "release_again")
	code += D._exec("file", "Open", _string("released.json") + D._int(5), 2)
	code += _receipt("file", "SaveObject", D._data("a"), 1, "save") + D._exec("file", "Close") + _sleep()
	code += D._exec("file", "Open", _string("released.json") + D._int(0), 2)
	code += _receipt("file", "LoadObject", D._data("restored"), 1, "load") + D._exec("file", "Close")
	code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2) + _sleep()
	code += D._exec("a", "SetVisible", D._int(1), 1)
	code += D._exec("restored", "SetVisible", D._int(1), 1) + _sleep()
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

static func _retired(sprite: HOST.HostSprite, host: HOST) -> bool:
	return sprite.filename.is_empty() and sprite.archive_hint.is_empty() and sprite.attached_resource == null \
		and sprite.animation_frames.is_empty() and sprite.animation_frame_sizes.is_empty() \
		and sprite.animation_sequence.is_empty() and sprite.animation_total_time_ms == 0 \
		and sprite.animation_loop_count == 0 and sprite.animation_elapsed_ms == 0.0 and sprite.animation_duration_ms == 0.0 \
		and sprite.animation_begin_sequence == 0 and sprite.animation_start_sequence == 0 \
		and sprite.animation_turn_sequence == -1 and sprite.animation_rewind_sequence == 0 and sprite.animation_view_frame == -1 \
		and not host.active_animated_sprites.has(sprite.get_instance_id())

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-released-bitmap")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generate actual released bitmap fixture: " + mode)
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
			"Actual source reached frame1 before Release: " + mode)
	var prior_resource := a.attached_resource
	var prior_image := a.image
	var prior_position := a.position
	var reader_image := b.image
	var hidden := mode == "hidden-control"
	_check(await _advance(player, vm), "Actual authored save after release/hide: " + mode)
	_check(int(receipt.get_field("save")) == 0 and FileAccess.file_exists(player.host.get_save_path("released.json")), "Save succeeded: " + mode)
	if hidden:
		_check(a.image == prior_image and not a.is_visible and not a.filename.is_empty(), "Hide retains live image")
	else:
		_check(int(receipt.get_field("release")) == 0 and int(receipt.get_field("release_again")) == 0, "Actual Release is idempotent")
		_check(_retired(a, player.host) and a.image == null and a.texture == null and not a.is_visible and a.position == prior_position, "Release retires source descriptor with bitmap: " + mode)
		await _tick(player, vm, 0.1)
		_check(a.image == null and a.texture == null and not player.host.active_animated_sprites.has(a.get_instance_id()), "No released animation after tick: " + mode)
	_check(b.image == reader_image and _gray(b.image) == 0 and _gray(b.animation_frames[1]) == 32, "Independent decoded reader remains intact")
	if prior_resource != null:
		_check(prior_resource.image != null and _gray(prior_resource.image_frames[1]) == 32, "Former attached Resource stays intact")
	_check(await _advance(player, vm), "Actual authored restore: " + mode)
	print("Generated released bitmap %s load=%s source=%s frame=%d visible=%s" % [mode, receipt.get_field("load"), restored.filename, _gray(restored.image), restored.is_visible])
	if hidden:
		_check(int(receipt.get_field("load")) == 0 and restored.filename == "old.eri" and restored.image != null and not restored.is_visible, "Hide without Release retains source across restore")
	else:
		_check(int(receipt.get_field("load")) == 0 and _retired(restored, player.host) and restored.image == null and restored.texture == null and not restored.is_visible, "Restore cannot recreate released bitmap: " + mode)
	_check(await _advance(player, vm), "Actual SetVisible after restore: " + mode)
	if hidden:
		_check(a.is_visible and restored.is_visible and restored.image != null and _projected(player, restored) == restored.texture, "Show reveals a still-live hidden bitmap")
	else:
		_check(a.is_visible and restored.is_visible and a.image == null and restored.image == null and _projected(player, a) == null and _projected(player, restored) == null, "Show cannot resurrect released source: " + mode)
		_check(await _advance(player, vm), "Actual later new image load: " + mode)
		_check(int(receipt.get_field("reload")) == 0 and a.filename == "tile.eri" and a.attached_resource == null and a.animation_frames.size() == 1 and _gray(a.image) == 0, "New archive load succeeds after Release: " + mode)
	_check(vm.last_error.is_empty(), "No generated VM errors: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual generated Release regression requires YzkCodec")
		quit(2)
		return
	for mode: String in ["fresh", "active-direct", "active-attached", "hidden-control"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_released_bitmap_owner: actual Release, save/restore, hidden control and new resource load")
	quit(1 if failures else 0)
