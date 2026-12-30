extends SceneTree
## Independently generated colored ERI frames and actual ordinary CSX
## LoadImage/AttachImage/BeginAnimation/File.SaveObject/LoadObject.
## Compare only live and saved frame identities, not stock timing policy.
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

static func _eri(grays: Array[int]) -> PackedByteArray:
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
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
		"old.eri": _eri([0, 32]), "new.eri": _eri([64, 96]), "single.eri": _eri([80])}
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
	var objects := {"a": "Sprite", "restored": "Sprite", "resource": "Resource", "receipt": "Point",
		"window": "Window", "file": "File", "skin": "ResourceManager"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("animation-source.noa"), 1)
	for field: String in ["replace", "save", "load", "begin"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	code += D._exec("a", "LoadImage", _string("old.eri"), 1)
	if mode != "fresh":
		code += D._exec("a", "BeginAnimation", D._int(-1) + D._int(0) + D._int(200), 3)
	code += D._exec("a", "MovePosition", D._int(16) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("a"), 2) + _sleep()
	var filename := "single.eri" if mode.contains("single") else ("old.eri" if mode == "reload-same" else "new.eri")
	if mode == "stopped":
		code += D._exec("a", "EndAnimation")
	if mode.begins_with("attach"):
		code += D._exec("resource", "LoadImage", _string(filename), 1)
		code += _receipt("a", "AttachImage", D._data("resource"), 1, "replace")
	elif mode == "failed":
		code += _receipt("a", "LoadImage", _string("missing.eri"), 1, "replace")
	else:
		code += _receipt("a", "LoadImage", _string(filename), 1, "replace")
	if mode == "resume-single":
		# The retained sequence index from the previous two-frame animation
		# is not necessarily in range for this new single-frame source.
		code += _receipt("a", "BeginAnimation", D._int(-1) + D._int(-1) + D._int(200), 3, "begin")
	if mode == "failed":
		# Failed filename descriptors are a separate already-tested contract.
		# Here retain only the actual previous animation and real tick.
		code += _sleep()
	else:
		# Save in the exact same authored slice as source replacement, before
		# any later animation tick could conceal an inconsistent live index.
		code += D._exec("file", "Open", _string("animation.json") + D._int(5), 2)
		code += _receipt("file", "SaveObject", D._data("a"), 1, "save") + D._exec("file", "Close") + _sleep()
		code += D._exec("file", "Open", _string("animation.json") + D._int(0), 2)
		code += _receipt("file", "LoadObject", D._data("restored"), 1, "load") + D._exec("file", "Close")
		code += D._exec("restored", "MovePosition", D._int(32) + D._int(16), 2)
		code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2) + _sleep()
		# A fresh explicitly authored start must still select real new pixels.
		code += _receipt("a", "BeginAnimation", D._int(1) + D._int(0) + D._int(200), 3, "begin") + _sleep()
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

static func _coherent(sprite: HOST.HostSprite) -> bool:
	if sprite == null or sprite.image == null or sprite.animation_frames.is_empty():
		return false
	var current := sprite.animation_view_frame
	return current >= -1 and current < sprite.animation_frames.size() \
		and sprite.image.get_data() == sprite.animation_frames[maxi(0, current)].get_data()

static func _projected(player: Variant, sprite: HOST.HostSprite) -> Texture2D:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return surface.texture if surface != null else null

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-animation-source")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generate actual authored animation source fixture: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated animation-source boot: " + mode)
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
		_check(false, "Actual VM animation source reached its authored wait: " + mode)
		launcher.stop_game()
		view.free()
		return
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var restored := vm.data_by_name.get("restored") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	if a == null or restored == null or receipt == null or a.animation_frames.size() != 2:
		_check(false, "Actual generated old two-frame source exists: " + mode)
		launcher.stop_game()
		view.free()
		return
	_check(_all_gray(a.animation_frames[0], 0) and _all_gray(a.animation_frames[1], 32),
		"Independent old Gray8 frame pixel oracle: " + mode)
	if mode != "fresh":
		await _tick(player, vm, 0.1)
		_check(a.animation_view_frame == 1 and _gray(a.image) == 32 and _coherent(a),
			"Actual old animation reaches distinct frame1 before replacement: " + mode)
	var old_image := a.image
	var old_texture := a.texture
	var old_elapsed := a.animation_elapsed_ms
	var old_duration := a.animation_duration_ms
	var old_turn := a.animation_turn_sequence
	var old_frames := a.animation_frames.duplicate()
	_check(await _advance(player, vm), "Actual authored source replacement reaches its wait: " + mode)
	print("Generated animation source %s result=%s visible=%d current=%d frames=%d loops=%d" % [
		mode, receipt.get_field("replace"), _gray(a.image), a.animation_view_frame, a.animation_frames.size(), a.animation_loop_count])
	if mode == "failed":
		_check(int(receipt.get_field("replace")) == 1 and a.image == old_image and a.texture == old_texture
			and a.animation_frames == old_frames and a.animation_view_frame == 1
			and a.animation_elapsed_ms == old_elapsed and a.animation_loop_count == -1 and _coherent(a),
			"Rejected decode cannot retire or change the previously live animation identity")
		await _tick(player, vm, 0.1)
		_check(_coherent(a) and _gray(a.image) == 0 and a.animation_view_frame == 0,
			"Previous actual animation continues to its own next frame after failure")
		launcher.stop_game()
		view.free()
		return
	var new_grays: Array = [80] if mode.contains("single") else ([0, 32] if mode == "reload-same" else [64, 96])
	_check(int(receipt.get_field("replace")) == 0 and a.animation_frames.size() == new_grays.size(),
		"Actual source replacement commits expected frame inventory: " + mode)
	for index in mini(a.animation_frames.size(), new_grays.size()):
		_check(_all_gray(a.animation_frames[index], new_grays[index]), "Independent new Gray8 frame pixel oracle: " + mode)
	_check(_coherent(a) and _projected(player, a) == a.texture, "Visible source and retained current frame must refer to the same actual pixels: " + mode)
	if mode not in ["fresh", "stopped", "resume-single"]:
		_check(a.animation_loop_count == -1 and a.animation_elapsed_ms == old_elapsed
			and a.animation_duration_ms == old_duration and a.animation_turn_sequence == old_turn
			and player.host.active_animated_sprites.has(a.get_instance_id()),
			"Successful replacement invalidates the displayed identity, not the existing active-loop clock: " + mode)
	if mode == "resume-single":
		_check(int(receipt.get_field("begin")) == 0 and vm.last_error.is_empty(), "Retained sequence resume is valid for the new one-frame source")
	var saved_gray := _gray(a.image)
	var saved_frame := a.animation_view_frame
	_check(int(receipt.get_field("save")) == 0 and FileAccess.file_exists(player.host.get_save_path("animation.json")),
		"Actual same-slice source state can be saved: " + mode)
	_check(await _advance(player, vm), "Actual saved source restore reaches its wait: " + mode)
	print("Generated animation source restore %s result=%s savedGray=%d restoredGray=%d savedFrame=%d restoredFrame=%d" % [
		mode, receipt.get_field("load"), saved_gray, _gray(restored.image), saved_frame, restored.animation_view_frame])
	_check(int(receipt.get_field("load")) == 0 and _coherent(restored)
		and _gray(restored.image) == saved_gray and restored.animation_view_frame == saved_frame
		and _projected(player, restored) == restored.texture,
		"Actual restore must reconstruct precisely the same visible frame and current identity saved before next tick: " + mode)
	await _tick(player, vm, 0.05)
	_check(_coherent(a) and _coherent(restored), "Later real animation tick cannot refer to the previous source's current frame: " + mode)
	_check(await _advance(player, vm), "Actual newly authored BeginAnimation reaches its wait: " + mode)
	_check(int(receipt.get_field("begin")) == 0 and _coherent(a) and _gray(a.image) == new_grays[0]
		and a.animation_view_frame == 0, "Explicit fresh animation starts actual replacement's frame0: " + mode)
	_check(vm.last_error.is_empty(), "No actual generated animation source VM errors: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual animation source identity requires registered YzkCodec")
		quit(2)
		return
	for mode: String in ["fresh", "load-double", "load-single", "attach-double", "attach-single",
			"reload-same", "stopped", "resume-single", "failed"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_animation_source_identity: actual distinct colored frames, source replacement, same-slice save/restore and re-entry")
	quit(1 if failures else 0)
