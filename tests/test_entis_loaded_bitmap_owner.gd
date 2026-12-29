extends SceneTree
## Ordinary generated file-backed ERI/NOA input, independent Sprite.LoadImage
## callers, authored FillRect / DrawImage and actual logical bitmap readback.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const RED := Color(1, 0, 0, 1)
const GREEN := Color(0, 1, 0, 1)
const BLUE := Color(0, 0, 1, 1)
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

static func _load_sprite(name: String, x: int, filename := "tile.eri") -> PackedByteArray:
	return D._exec(name, "LoadImage", _string(filename), 1) \
		+ D._exec(name, "MovePosition", D._int(x) + D._int(16), 2) \
		+ D._exec("window", "AddSprite", D._int(1) + D._data(name), 2)

static func _fill(name: String, color: int) -> PackedByteArray:
	return D._exec(name, "FillRect", D._data("rect") + D._int(color) + D._int(0) + D._int(0), 4)

static func _create(name: String) -> PackedByteArray:
	return D._exec(name, "CreateSprite", D._int(0x04000001) + D._int(2) + D._int(2), 3)

static func _mutation(mode: String) -> PackedByteArray:
	if mode.begins_with("fill"):
		return _fill("a", 0xff0000)
	var args := D._data("paint")
	if mode == "draw-affine":
		args += D._data("parameter")
		return D._exec("a", "DrawImage", args, 2)
	return D._exec("a", "DrawImage", args, 1)

static func _fixture(game: String, mode: String) -> bool:
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/demo_forms.noa"),
		PROGRAM._pack_staged_forms('<forms><page id="fixture" width="16" height="16"/></forms>', true)):
		return false
	var objects := {"a": "Sprite", "b": "Sprite", "c": "Sprite", "copy": "Sprite", "window": "Window",
		"rect": "Rect", "paint": "Sprite", "skin": "ResourceManager", "resource": "Resource", "attached": "Sprite",
		"parameter": "SpriteParam", "point": "Point", "blend_rect": "Rect"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("demo_forms.noa"), 1)
	code += _load_sprite("a", 16) + _load_sprite("b", 32)
	code += D._exec("resource", "LoadImage", _string("tile.eri"), 1)
	code += D._exec("attached", "AttachImage", D._data("resource"), 1)
	code += D._exec("attached", "SetVisible", D._int(1), 1)
	code += D._exec("attached", "MovePosition", D._int(80) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("attached"), 2)
	code += _create("paint") + _fill("paint", 0xff0000)
	if mode == "draw-blend":
		for field: String in ["left", "right", "bottom"]:
			code += PROGRAM._story_field("blend_rect", field, D._int(1 if field == "left" else 2))
		code += D._exec("paint", "FillRect", D._data("blend_rect") + D._int(0xff0000) + D._int(128) + D._int(0), 4)
	code += _create("copy") + _sleep()
	# A fully transparent authored draw is a successful no-op, without
	# mutating either decoded CPU image or its already published texture.
	code += PROGRAM._story_field("parameter", "nTransparency", D._int(256))
	code += D._exec("a", "DrawImage", D._data("paint") + D._data("parameter"), 2) + _sleep()
	code += PROGRAM._story_field("parameter", "nTransparency", D._int(0))
	if mode == "draw-affine":
		code += PROGRAM._story_field("point", "x", D._int(2))
		code += PROGRAM._story_field("parameter", "ptDstPos", D._data("point"))
		code += PROGRAM._story_field("parameter", "rRevAngle", D._int(90))
	code += _mutation(mode) + _load_sprite("c", 48)
	code += D._exec("copy", "DrawImage", D._data("b"), 1) + D._exec("copy", "MovePosition", D._int(64) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("copy"), 2) + _sleep()
	code += _fill("a", 0x00ff00) + _fill("attached", 0x0000ff) + _sleep()
	# Ordinary reload returns to the same original source, not the mutated copy.
	code += D._exec("a", "LoadImage", _string("tile.eri"), 1) + _sleep()
	code += _mutation(mode) + _sleep() + PackedByteArray([9, 1])
	return _write_program(game, code, entries, objects)

static func _write_program(game: String, code: PackedByteArray, entries: Dictionary, objects: Dictionary) -> bool:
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

# Two distinct independently decoded black frames; their identity and
# authored position suffice to detect cross-sprite frame mutation.
static func _animation_eri() -> PackedByteArray:
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += D._u32(value)
	var header := PackedByteArray()
	for value: int in [0x00020100, 1, 0, 2, 200]:
		header += D._u32(value)
	var frame := D._section("ImageFrm", PackedByteArray([8, 0, 0, 8, 0x28]))
	return tile + D._section("Header  ", D._section("FileHdr ", header) + D._section("ImageInf", info)) + D._section("Stream  ", frame + frame)

static func _pack_noa(members: Dictionary) -> PackedByteArray:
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

static func _animation_fixture(game: String) -> bool:
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/animation.noa"), _pack_noa({"anim.eri": _animation_eri()})):
		return false
	var objects := {"a": "Sprite", "b": "Sprite", "restored": "Sprite", "skin": "ResourceManager",
		"window": "Window", "file": "File", "rect": "Rect"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("animation.noa"), 1)
	code += _load_sprite("a", 16, "anim.eri") + _load_sprite("b", 32, "anim.eri")
	for name: String in ["a", "b"]:
		code += D._exec(name, "BeginAnimation", D._int(-1) + D._int(0) + D._int(200), 3)
	code += _sleep()
	code += D._exec("file", "Open", _string("animation-owner.json") + D._int(5), 2)
	code += D._exec("file", "SaveObject", D._data("a"), 1) + D._exec("file", "Close")
	code += D._exec("file", "Open", _string("animation-owner.json") + D._int(0), 2)
	code += D._exec("file", "LoadObject", D._data("restored"), 1) + D._exec("file", "Close")
	code += D._exec("restored", "MovePosition", D._int(48) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2) + _sleep()
	code += _fill("restored", 0xff0000) + _sleep()
	# Restore the original saved resource descriptor again after the edited
	# private frame has cycled through the real renderer.
	code += D._exec("file", "Open", _string("animation-owner.json") + D._int(0), 2)
	code += D._exec("file", "LoadObject", D._data("restored"), 1) + D._exec("file", "Close") + _sleep()
	code += _fill("restored", 0x00ff00) + _sleep() + PackedByteArray([9, 1])
	return _write_program(game, code, entries, objects)

static func _batched_form_fixture(game: String) -> bool:
	# This named settings page legitimately activates the existing parallel
	# form decoder: two different archive entries, with first reused twice.
	var xml := '<forms><page id="ID_PAGE_CONFIG" width="2" height="2" bg="first">'
	xml += '<image id="SAME" rsrc="first" x="0" y="0"/><image id="OTHER" rsrc="second" x="16" y="0"/></page></forms>'
	var archive := _pack_noa({"system.inf": xml.to_utf8_buffer(), "first.eri": _animation_eri(), "second.eri": _animation_eri()})
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/batch.noa"), archive):
		return false
	var objects := {"a": "Sprite", "skin": "ResourceManager", "rect": "Rect", "unused": "Sprite", "window": "Window"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("batch.noa"), 1) + _sleep()
	code += D._exec("skin", "CreateFormPage", D._data("a") + _string("ID_PAGE_CONFIG"), 2)
	code += D._exec("a", "SetVisible", D._int(1), 1) + D._exec("window", "AddSprite", D._int(1) + D._data("a"), 2) + _sleep()
	code += _fill("a", 0xff0000) + _sleep() + _fill("a", 0x00ff00) + _sleep() + PackedByteArray([9, 1])
	return _write_program(game, code, entries, objects)

func _advance(player: Variant, vm: VM) -> void:
	var now := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1
	for i in range(2):
		player.run_runtime_frame(0.0, now + i)
	await process_frame

static func _projection_texture(player: Variant, sprite: HOST.HostSprite) -> Texture2D:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return surface.texture if surface != null else null

static func _pixels(sprite: HOST.HostSprite) -> PackedByteArray:
	return sprite.image.get_data() if sprite != null and sprite.image != null else PackedByteArray()

func _boot_fixture(temp: DirAccess, description: String) -> Dictionary:
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated fixture must boot: " + description)
		view.free()
		return {}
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
		_check(false, "Actual generated fixture must reach its authored wait: " + description)
		launcher.stop_game()
		view.free()
		return {}
	return {"view": view, "launcher": launcher, "player": player, "vm": vm}

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-loaded-bitmap")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), mode):
		_check(false, "Generated ERI/NOA/CSX fixture requires real files: " + mode)
		return
	var boot := await _boot_fixture(temp, mode)
	if boot.is_empty():
		return
	var view: SubViewport = boot.view
	var launcher: UrgalLauncher = boot.launcher
	var player: Variant = boot.player
	var vm: VM = boot.vm
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var b := vm.data_by_name.get("b") as HOST.HostSprite
	var c := vm.data_by_name.get("c") as HOST.HostSprite
	var copy := vm.data_by_name.get("copy") as HOST.HostSprite
	var resource := vm.data_by_name.get("resource") as HOST.HostResource
	var attached := vm.data_by_name.get("attached") as HOST.HostSprite
	if a == null or b == null or c == null or copy == null or a.image == null or b.image == null or a.texture == null or b.texture == null \
			or resource == null or resource.image == null or attached == null or attached.image == null:
		_check(false, "Actual ordinary initial sprites and native decode must exist: %s / vm=%s host=%s" % [mode, vm.last_error, player.host.last_error])
		launcher.stop_game()
		view.free()
		return
	var original := _pixels(b)
	var shared := b.image
	var initial_texture := b.texture
	_check(original.size() == 16 and a.image == shared and a.texture == initial_texture
		and _projection_texture(player, a) == initial_texture and _projection_texture(player, b) == initial_texture,
		"Original read-only direct callers should share decoded image and immutable texture: " + mode)
	_check(shared.get_pixel(0, 0) != RED and shared.get_pixel(0, 0) != GREEN and shared.get_pixel(0, 0) != BLUE, "Fixture original differs from mutations")
	_check(resource.image != shared and attached.image == resource.image and _pixels(attached) == original,
		"Explicit Resource.LoadImage already owns a private image; AttachImage uses that resource: " + mode)
	await _advance(player, vm)
	_check(a.image == shared and a.texture == initial_texture and b.image == shared and _pixels(a) == original,
		"Successful transparent draw leaves shared decode and texture unchanged: " + mode)
	var evicted := mode.ends_with("-evicted")
	if evicted:
		# Apply the existing real decode cache budget, not an injected sprite
		# state. Live direct readers still own references after eviction.
		_check(player.host.image_cache_bytes > 0, "Original entry is actually cached")
		player.host.image_cache_budget_bytes = 0
		player.host._trim_image_cache()
		_check(player.host.image_cache.is_empty() and a.image == shared and b.image == shared, "Live readers survive actual cache trim")
	await _advance(player, vm)
	print("Generated bitmap %s: changed A=%s untouched B=%s reload C=%s readback=%s shared=%s" % [
		mode, a.image.get_pixel(0, 0), b.image.get_pixel(0, 0), c.image.get_pixel(0, 0),
		copy.image.get_pixel(0, 0), a.image == b.image])
	_check(a.image.get_pixel(0, 0) == RED, "Actual authored mutation updates destination: " + mode)
	if mode == "draw-blend":
		var blended := a.image.get_pixel(1, 0)
		_check(blended.r > 0.4 and blended.r < 0.6 and blended.g == 0.0 and blended.b == 0.0 and blended.a == 1.0,
			"Actual translucent source exercises the blend path, not only opaque blit")
	_check(a.image != b.image and b.image == shared and _pixels(b) == original,
		"Another direct consumer of the same cache must not receive the mutable paint: " + mode)
	_check(_pixels(c) == original and (evicted or c.image == shared), "Fresh third ordinary load must retain original decoded content: " + mode)
	_check(_pixels(copy) == original, "Actual DrawImage readback from untouched B must retain original content: " + mode)
	_check(b.texture == initial_texture and (evicted or c.texture == initial_texture) and a.texture != initial_texture
		and _projection_texture(player, b) == initial_texture and _projection_texture(player, a) == a.texture,
		"Projection still uses independent image textures after authored mutation: " + mode)
	var owned := a.image
	await _advance(player, vm)
	_check(a.image == owned and a.image.get_pixel(0, 0) == GREEN and _pixels(b) == original and _pixels(c) == original,
		"Further authored writes reuse only the destination's mutable bitmap: " + mode)
	_check(attached.image == resource.image and resource.image.get_pixel(0, 0) == BLUE and _pixels(b) == original,
		"Explicitly attached private resource retains prior sharing semantics without changing the cache: " + mode)
	await _advance(player, vm)
	_check(_pixels(a) == original and (evicted or (a.image == shared and a.texture == initial_texture)),
		"Reload must return destination to pristine decoded image ownership: " + mode)
	await _advance(player, vm)
	_check(a.image != shared and a.image.get_pixel(0, 0) == RED and _pixels(b) == original and _pixels(c) == original,
		"Writing the reloaded sprite detaches again without contaminating either reader: " + mode)
	_check(vm.last_error.is_empty(), "Actual generated Title bytecode must stay valid")
	launcher.stop_game()
	view.free()

func _animation_tick(player: Variant, vm: VM) -> void:
	player.run_runtime_frame(0.1, vm.cooperative_sleep_deadline_usec - 1)
	await process_frame

func _exercise_animation() -> void:
	var temp := DirAccess.create_temp("urgal-entis-animation-owner")
	if temp == null or not _animation_fixture(temp.get_current_dir().path_join("game")):
		_check(false, "Generated animation ownership fixture files")
		return
	var boot := await _boot_fixture(temp, "restored animation")
	if boot.is_empty():
		return
	var view: SubViewport = boot.view
	var launcher: UrgalLauncher = boot.launcher
	var player: Variant = boot.player
	var vm: VM = boot.vm
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var b := vm.data_by_name.get("b") as HOST.HostSprite
	var restored := vm.data_by_name.get("restored") as HOST.HostSprite
	if a == null or b == null or restored == null or a.animation_frames.size() != 2 or b.animation_frames.size() != 2:
		_check(false, "Actual loaded two-frame ERI or animation sprite unavailable: %s" % player.host.last_error)
		launcher.stop_game()
		view.free()
		return
	var frame0: Image = a.animation_frames[0]
	var frame1: Image = a.animation_frames[1]
	var original0 := frame0.get_data()
	var original1 := frame1.get_data()
	_check(a.animation_view_frame == 0 and b.animation_view_frame == 0 and frame0 != frame1 and b.animation_frames[0] == frame0 and b.animation_frames[1] == frame1,
		"Both original read-only animation streams own shared decoded frames")
	await _animation_tick(player, vm)
	_check(a.animation_view_frame == 1 and b.animation_view_frame == 1 and a.image == frame1 and b.image == frame1
		and _projection_texture(player, a) == a.texture, "Actual animation advances to frame1 and projects its texture")
	await _advance(player, vm)
	if restored.animation_frames.size() != 2 or restored.image == null:
		_check(false, "Actual File.SaveObject/LoadObject must restore animation descriptor: %s" % player.host.last_error)
		launcher.stop_game()
		view.free()
		return
	_check(FileAccess.file_exists(player.host.get_save_path("animation-owner.json")) and restored.animation_view_frame == 1
		and restored.animation_loop_count == -1 and restored.image == frame1 and restored.animation_frames[0] == frame0,
		"Actual authored save/load restores frame identity, looping and decoded source")
	await _advance(player, vm)
	print("Generated restored animation mutation: restored=%s originalA=%s originalB=%s shared_frame=%s" % [
		restored.image.get_pixel(0, 0), a.image.get_pixel(0, 0), b.image.get_pixel(0, 0), restored.image == frame1])
	var edited: Image = restored.image
	_check(edited != frame1 and edited.get_pixel(0, 0) == RED and restored.animation_frames[1] == edited
		and a.animation_frames[1] == frame1 and b.animation_frames[1] == frame1 and frame1.get_data() == original1,
		"Only restored sprite's edited animation frame detaches from decoded readers")
	_check(restored.animation_frames[0] == frame0 and frame0.get_data() == original0
		and _projection_texture(player, restored) == restored.texture, "Untouched frame remains shared and edited projection publishes")
	await _animation_tick(player, vm)
	_check(restored.animation_view_frame == 0 and restored.image == frame0 and _pixels(restored) == original0,
		"Real animation cycles to the untouched shared frame")
	await _animation_tick(player, vm)
	_check(restored.animation_view_frame == 1 and restored.image == edited and restored.image.get_pixel(0, 0) == RED
		and _pixels(a) == original1 and _pixels(b) == original1, "Edited private frame persists on next real cycle only for its owner")
	await _advance(player, vm)
	_check(restored.animation_view_frame == 1 and restored.image == frame1 and _pixels(restored) == original1
		and restored.animation_frames[1] == frame1, "Re-loading saved resource state returns to pristine frame and discards old mutable copy")
	await _advance(player, vm)
	_check(restored.image != frame1 and restored.image.get_pixel(0, 0) == GREEN and restored.animation_frames[1] == restored.image
		and frame1.get_data() == original1 and _pixels(a) == original1 and _pixels(b) == original1,
		"Writing a newly restored frame detaches again, preserving both original readers")
	_check(vm.last_error.is_empty(), "No actual animation/save VM fault")
	launcher.stop_game()
	view.free()

func _exercise_batched_form() -> void:
	var temp := DirAccess.create_temp("urgal-entis-batch-owner")
	if temp == null or not _batched_form_fixture(temp.get_current_dir().path_join("game")):
		_check(false, "Generated form batch fixture requires real archive files")
		return
	var boot := await _boot_fixture(temp, "uncached settings form")
	if boot.is_empty():
		return
	var view: SubViewport = boot.view
	var launcher: UrgalLauncher = boot.launcher
	var player: Variant = boot.player
	var vm: VM = boot.vm
	# Disable retention in the regular decode cache before ordinary CSX
	# CreateFormPage. Shared page-local decoded images still must be immutable.
	player.host.image_cache_budget_bytes = 0
	player.host._trim_image_cache()
	await _advance(player, vm)
	var a := vm.data_by_name.get("a") as HOST.HostSprite
	var same: HOST.HostSprite
	var other: HOST.HostSprite
	if a == null:
		_check(false, "Actual generated settings root missing")
		launcher.stop_game()
		view.free()
		return
	for child: HOST.HostSprite in a.children:
		match str(child.fields.get("form_item_id", "")):
			"SAME": same = child
			"OTHER": other = child
	if a.image == null or same == null or same.image == null or other == null or other.image == null:
		_check(false, "Actual generated settings form failed to load both art entries")
		launcher.stop_game()
		view.free()
		return
	var shared := same.image
	var original := shared.get_data()
	var texture := same.texture
	_check(player.host.image_cache.is_empty() and a.image == shared and other.image != shared
		and _pixels(other) == original, "Real settings form used repeated page-local decoded image without the regular cache")
	await _advance(player, vm)
	print("Generated uncached form batch: destination=%s untouched=%s retained_cache=%s" % [
		a.image.get_pixel(0, 0), same.image.get_pixel(0, 0), not player.host.image_cache.is_empty()])
	var owned := a.image
	print("Batch ownership controls: detached=%s originalSame=%s originalOther=%s stableTexture=%s sameProjection=%s ownerProjection=%s" % [
		a.image != shared, _pixels(same) == original, _pixels(other) == original, same.texture == texture,
		_projection_texture(player, same) == texture, _projection_texture(player, a) == a.texture])
	_check(a.image != shared and a.image.get_pixel(0, 0) == RED and same.image == shared
		and _pixels(same) == original and _pixels(other) == original and same.texture == texture
		and _projection_texture(player, same) == texture and _projection_texture(player, a) == a.texture,
		"Authored settings form paint must not contaminate its neighboring page-local decoded sprite")
	await _advance(player, vm)
	_check(a.image == owned and a.image.get_pixel(0, 0) == GREEN and _pixels(same) == original
		and player.host.image_cache.is_empty(), "Further paints reuse the private form bitmap without populating decode cache")
	_check(vm.last_error.is_empty(), "No actual generated batched form VM fault")
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual loaded bitmap ownership requires the registered YzkCodec")
		quit(2)
		return
	for mode: String in ["fill", "draw", "draw-blend", "draw-affine", "fill-evicted"]:
		await _exercise(mode)
	await _exercise_animation()
	await _exercise_batched_form()
	if failures == 0:
		print("PASS entis_loaded_bitmap_owner: actual loaded reread, FillRect, DrawImage, projection, restored animation and uncached form batch")
	quit(1 if failures else 0)
