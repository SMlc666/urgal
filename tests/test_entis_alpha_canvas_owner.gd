extends SceneTree
## Ordinary generated alpha-mask canvas replacement ownership.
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

static func _gamma(value: int) -> String:
	if value == 1:
		return "0"
	var leading := 1
	while (leading << 1) <= value:
		leading <<= 1
	var bits := "1"
	var mask := leading >> 1
	while mask != 0:
		bits += ("1" if value & mask else "0") + ("0" if mask == 1 else "1")
		mask >>= 1
	return bits

static func _frame(gray: int) -> PackedByteArray:
	# One 2x2 Gray8 predictor block: first residual is the requested gray,
	# all remaining residuals are zero. The independent expected pixels
	# are four copies of [gray,gray,gray,255].
	var bits := "00" + _gamma(4) if gray == 0 else "01" + _gamma(1) + "0" + _gamma(gray) + _gamma(3)
	var payload := PackedByteArray()
	payload.resize((bits.length() + 7) >> 3)
	for index in bits.length():
		if bits.unicode_at(index) == 49:
			payload[index >> 3] |= 0x80 >> (index & 7)
	return PackedByteArray([8, 0, 0, 8]) + payload

static func _eri(grays: Array[int], height: int = 2) -> PackedByteArray:
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, height, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += D._u32(value)
	var header := PackedByteArray()
	for value: int in [0x00020100, 1, 0, grays.size(), grays.size() * 100]:
		header += D._u32(value)
	var stream := PackedByteArray()
	for gray: int in grays:
		stream += D._section("ImageFrm", _frame(gray))
	return tile + D._section("Header  ", D._section("FileHdr ", header) + D._section("ImageInf", info)) + D._section("Stream  ", stream)

static func _archive() -> PackedByteArray:
	var members := {
		"system.inf": '<forms><page id="fixture" width="16" height="16"/></forms>'.to_utf8_buffer(),
		"old.eri": _eri([0, 32]), "mask-small.eri": _eri([80], 1), "mask-same.eri": _eri([80])}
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
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/animation-source.noa"), _archive()):
		return false
	var objects := {"a": "Sprite", "restored": "Sprite", "mask": "Resource", "source": "Resource",
		"window": "Window", "receipt": "Point", "rect": "Rect", "file": "File", "skin": "ResourceManager"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("animation-source.noa"), 1)
	for field: String in ["mask_load", "mask", "save", "load", "clear"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	if mode == "attached":
		code += D._exec("source", "LoadImage", _string("old.eri"), 1)
		code += D._exec("a", "AttachImage", D._data("source"), 1)
	elif mode != "fresh":
		code += D._exec("a", "LoadImage", _string("old.eri"), 1)
	if mode != "fresh":
		code += D._exec("a", "BeginAnimation", D._int(-1) + D._int(0) + D._int(200), 3)
	code += D._exec("a", "SetVisible", D._int(1), 1)
	code += D._exec("a", "MovePosition", D._int(16) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("a"), 2) + _sleep()
	var filename := "missing.eri" if mode == "failed" else ("mask-same.eri" if mode == "same" else "mask-small.eri")
	var alpha_range := 300 if mode == "bypass" else 128
	code += _receipt("mask", "LoadImage", _string(filename), 1, "mask_load")
	code += _receipt("a", "SetAlphaImage", D._data("mask") + D._int(alpha_range), 2, "mask")
	if mode in ["direct", "attached", "fresh"]:
		code += D._exec("a", "FillRect", D._data("rect") + D._int(0xff0000) + D._int(0) + D._int(0), 4)
	code += D._exec("file", "Open", _string("masked.json") + D._int(5), 2)
	code += _receipt("file", "SaveObject", D._data("a"), 1, "save") + D._exec("file", "Close") + _sleep()
	code += D._exec("file", "Open", _string("masked.json") + D._int(0), 2)
	code += _receipt("file", "LoadObject", D._data("restored"), 1, "load") + D._exec("file", "Close")
	code += D._exec("restored", "MovePosition", D._int(32) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2) + _sleep()
	code += _receipt("a", "SetAlphaImage", D._int(0) + D._int(256), 2, "clear") + _sleep()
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

static func _gray(image: Image) -> int:
	return roundi(image.get_pixel(0, 0).r * 255.0) if image != null else -1

static func _all_gray(image: Image, gray: int) -> bool:
	if image == null:
		return false
	var pixel := PackedByteArray([gray, gray, gray, 255])
	return image.get_data() == pixel + pixel + pixel + pixel

static func _retired(sprite: HOST.HostSprite, host: HOST) -> bool:
	return sprite.filename.is_empty() and sprite.archive_hint.is_empty() and sprite.attached_resource == null \
		and sprite.animation_frames.is_empty() and sprite.animation_frame_sizes.is_empty() \
		and sprite.animation_sequence.is_empty() and sprite.animation_loop_count == 0 \
		and sprite.animation_view_frame == -1 and not host.active_animated_sprites.has(sprite.get_instance_id())

static func _solid(image: Image, extent: Vector2i, color: Color) -> bool:
	if image == null or image.get_size() != extent:
		return false
	for y in extent.y:
		for x in extent.x:
			if image.get_pixel(x, y) != color:
				return false
	return true

static func _projected_mask(player: Variant, sprite: HOST.HostSprite) -> bool:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	var material := surface.material as ShaderMaterial if surface != null else null
	return surface != null and surface.texture == sprite.texture and material != null \
		and bool(material.get_shader_parameter("alpha_mask_ready")) \
		and material.get_shader_parameter("alpha_mask_texture") == sprite.alpha_texture

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-alpha-canvas")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generate actual authored mask fixture: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated mask boot: " + mode)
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
		_check(false, "Actual VM mask fixture reached its authored wait: " + mode)
		launcher.stop_game()
		view.free()
		return
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var restored := vm.data_by_name.get("restored") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	var mask := vm.data_by_name.get("mask") as HOST.HostResource
	var source := vm.data_by_name.get("source") as HOST.HostResource
	if a == null or restored == null or receipt == null or mask == null or source == null:
		_check(false, "Actual generated sprite and resources exist: " + mode)
		launcher.stop_game()
		view.free()
		return
	if mode != "fresh":
		_check(a.animation_frames.size() == 2 and _all_gray(a.animation_frames[0], 0)
			and _all_gray(a.animation_frames[1], 32), "Independent old two-frame bitmap exists: " + mode)
		await _tick(player, vm, 0.1)
		_check(a.animation_view_frame == 1 and _gray(a.image) == 32 and a.animation_loop_count == -1,
			"Actual old animated frame1 before mask: " + mode)
	var old_image := a.image
	var old_texture := a.texture
	var old_frames := a.animation_frames.duplicate()
	var replaces := mode in ["direct", "attached", "fresh"]
	var extent := Vector2i(2, 2) if mode == "same" else Vector2i(2, 1)
	var red := Color(1, 0, 0, 1)
	_check(await _advance(player, vm), "Actual authored mask, optional paint and save complete: " + mode)
	if mode == "failed":
		_check(int(receipt.get_field("mask_load")) == 1 and mask.image == null
			and int(receipt.get_field("mask")) == 0 and a.alpha_resource == null
			and a.alpha_image == null and a.alpha_texture == null,
			"Rejected mask decode preserves the legacy absent-mask result")
	else:
		_check(int(receipt.get_field("mask_load")) == 0 and mask.image != null
			and mask.image.get_size() == extent and _gray(mask.image) == 80,
			"Actual generated mask pixels/extent: " + mode)
		_check(int(receipt.get_field("mask")) == 0 and a.alpha_resource == mask and a.alpha_image == mask.image
			and a.alpha_range == (300 if mode == "bypass" else 128), "Actual mask resource/range installed: " + mode)
		if mode == "bypass":
			_check(a.alpha_texture == null, "Bypassed mask does not allocate texture")
		else:
			_check(a.alpha_texture != null and Vector2i(a.alpha_texture.get_size()) == extent,
				"Actual mask texture bound: " + mode)
	if replaces:
		await _tick(player, vm, 0.0)
		_check(_solid(a.image, extent, red) and a.size == extent and _projected_mask(player, a),
			"Actual replacement mask canvas is authored red at new extent: " + mode)
		_check(_retired(a, player.host), "Replacement mask canvas retires old animation/source: " + mode)
	else:
		_check(a.image == old_image and a.texture == old_texture and a.animation_frames == old_frames
			and a.animation_view_frame == 1 and a.animation_loop_count == -1,
			"Same-size, bypass or failed mask retains previous live frame and animation: " + mode)
	_check(int(receipt.get_field("save")) == 0, "Actual authored mask descriptor saved: " + mode)
	if replaces:
		await _tick(player, vm, 0.1)
		print("Generated alpha replacement %s extent=%s gray=%d loops=%d" % [mode, a.image.get_size(), _gray(a.image), a.animation_loop_count])
		_check(_solid(a.image, extent, red) and a.size == extent and _retired(a, player.host),
			"Old animation cannot overwrite newly authored mask canvas: " + mode)
	_check(await _advance(player, vm), "Actual authored saved mask restore: " + mode)
	if replaces:
		print("Restored mask %s bitmap=%s color=%s descriptor=%s retired=%s" % [mode, restored.image.get_size() if restored.image != null else null, restored.image.get_pixel(0,0) if restored.image != null else null, restored.filename, _retired(restored, player.host)])
		# Dynamic paint is not serialized; restore reconstructs only the
		# new mask canvas descriptor and must not revive the old file.
		_check(int(receipt.get_field("load")) == 0 and restored.alpha_resource != null
			and restored.alpha_image.get_size() == extent and restored.alpha_texture != null
			and _solid(restored.image, extent, Color(0,0,0,0)) and _retired(restored, player.host),
			"Actual restored new masked canvas cannot revive old source: " + mode)
	else:
		_check(int(receipt.get_field("load")) == 0 and restored.filename == "old.eri"
			and _gray(restored.image) == 32 and restored.animation_loop_count == -1,
			"Same/bypass/failed mask restores actual previous displayed frame: " + mode)
		await _tick(player, vm, 0.1)
		_check(_gray(a.image) == 0 and _gray(restored.image) == 0 and a.animation_view_frame == 0,
			"Same/bypass/failed retained old animation proceeds to next real frame: " + mode)
	if mode == "attached":
		_check(source.image != null and _all_gray(source.image_frames[0], 0)
			and _all_gray(source.image_frames[1], 32), "Former attached Resource independently pristine")
	_check(await _advance(player, vm), "Actual authored clear mask: " + mode)
	_check(int(receipt.get_field("clear")) == 0 and a.alpha_resource == null and a.alpha_image == null
		and a.alpha_texture == null and a.alpha_range == 256, "Clear retires only mask, not ordinary base ownership: " + mode)
	_check(_solid(a.image, extent, red) if replaces else a.animation_loop_count == -1,
		"Clear preserves owned or still-animated base: " + mode)
	_check(vm.last_error.is_empty(), "No generated mask VM errors: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual generated mask owner requires YzkCodec")
		quit(2)
		return
	for mode: String in ["fresh", "direct", "attached", "same", "bypass", "failed"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_alpha_canvas_owner: actual mask replacement, authored paint, animation, saved canvas and retained-base controls")
	quit(1 if failures else 0)
