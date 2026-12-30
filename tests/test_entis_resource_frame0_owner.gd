extends SceneTree
## Real generated Resource.LoadImage/SetPixelRect/GetPixelRect and ordinary
## DrawImage/AttachImage animation paths must agree on mutable frame zero.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const FIRST := [0xffff0000, 0xff00ff00, 0xff0000ff, 0xffffffff]
const SECOND := [0xff00ffff, 0xffffff00, 0xffff00ff, 0xff804020]
const THIRD := [0xff303060, 0xff606030, 0xff307030, 0xff701010]
const PAINT := [0xffaa5500, 0xffaa5500, 0xffaa5500, 0xffaa5500]
# 90-degree clockwise source rotation: C,A / D,B.
const ROTATED := [THIRD[2], THIRD[0], THIRD[3], THIRD[1]]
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

static func _archive(multi: bool) -> PackedByteArray:
	var tile := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x03000100) + D._u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += D._u32(value)
	var header := PackedByteArray()
	for value: int in [0x00020100, 1, 0, 2 if multi else 1, 200 if multi else 100]:
		header += D._u32(value)
	var stream := D._section("ImageFrm", "0800000828".hex_decode())
	if multi:
		stream += D._section("ImageFrm", "080000084aa980".hex_decode())
	var bytes := tile + D._section("Header  ", D._section("FileHdr ", header) + D._section("ImageInf", info)) + D._section("Stream  ", stream)
	var filename := "tile.eri"
	var offset := 16 + 4 + 40 + filename.length()
	var directory := D._u32(1) + D._u32(bytes.size()) + D._u32(0) + D._u32(0) + D._u32(0)
	directory += D._u32(offset) + D._u32(0) + D._u32(0) + D._u32(0) + D._u32(0)
	directory += D._u32(filename.length()) + filename.to_ascii_buffer()
	var archive := D.ARCHIVE_HEADER.hex_decode() + D._u32(0x02000400) + D._u32(0)
	archive.append_array("ERISA-Archive file".to_ascii_buffer())
	archive.resize(64)
	return archive + D._section("DirEntry", directory) + D._section("filedata", bytes)

static func _array_desc(values: Array) -> PackedByteArray:
	var bytes := D._u32(2) + D._u32(values.size())
	for value: int in values:
		bytes += D._u32(4) + D._u32(value)
	return bytes

static func _fixture(game: String, multi: bool) -> bool:
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/resource-frame.noa"), _archive(multi)):
		return false
	var objects := {"resource": "Resource", "other": "Resource", "attached": "Sprite", "receipt": "Point",
		"window": "Window", "reader": "Sprite", "copy0": "Sprite", "copy1": "Sprite", "param": "SpriteParam", "skin": "ResourceManager",
		"graph": "Point", "restored_graph": "Point", "file": "File", "copy_restored": "Sprite",
		"attached_reader": "Sprite", "rect": "Rect", "anchor": "Point"}
	var arrays := {"first_pixels": FIRST, "second_pixels": SECOND, "third_pixels": THIRD, "read_pixels": [], "invalid_pixels": []}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", _string("resource-frame.noa"), 1)
	for field: String in ["write", "get", "read", "draw0", "draw1", "begin", "invalid", "reload", "save_graph", "load_graph", "restored_write", "restored_draw"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	for name: String in ["resource", "other", "reader"]:
		code += D._exec(name, "LoadImage", _string("tile.eri"), 1)
	code += D._exec("attached", "AttachImage", D._data("resource"), 1)
	code += D._exec("attached", "SetVisible", D._int(1), 1)
	code += D._exec("attached_reader", "AttachImage", D._data("resource"), 1)
	code += D._exec("attached_reader", "SetVisible", D._int(1), 1)
	for name: String in ["copy0", "copy1", "copy_restored"]:
		code += D._exec(name, "CreateSprite", D._int(0x04000001) + D._int(2) + D._int(2), 3)
		code += D._exec(name, "SetVisible", D._int(1), 1)
	var x := 16
	for name: String in ["attached", "reader", "copy0", "copy1", "copy_restored", "attached_reader"]:
		code += D._exec(name, "MovePosition", D._int(x) + D._int(16), 2)
		code += D._exec("window", "AddSprite", D._int(1) + D._data(name), 2)
		x += 16
	code += _sleep()
	var bounds := D._int(0) + D._int(0) + D._int(2) + D._int(2)
	code += _receipt("resource", "SetPixelRect", D._data("first_pixels") + bounds, 5, "write")
	code += _receipt("resource", "GetPixel", D._int(0) + D._int(0), 2, "get")
	code += _receipt("resource", "GetPixelRect", D._data("read_pixels") + bounds, 5, "read")
	# Default and explicit frame0 read the same authoritative mutable image.
	code += _receipt("copy0", "DrawImage", D._data("resource"), 1, "draw0")
	code += _receipt("copy1", "DrawImage", D._data("resource") + D._data("param") + D._int(1), 3, "draw1")
	code += _sleep()
	code += _receipt("attached", "BeginAnimation", D._int(-1) + D._int(0) + D._int(200), 3, "begin")
	# Save the real shared Resource/Sprite graph in its current frame0.
	# Resource pixel edits are deliberately not asserted to survive storage.
	code += PROGRAM._story_field("graph", "resource", D._data("resource"))
	code += PROGRAM._story_field("graph", "sprite", D._data("attached"))
	code += D._exec("file", "Open", _string("frame0-graph.json") + D._int(5), 2)
	code += _receipt("file", "SaveObject", D._data("graph"), 1, "save_graph") + D._exec("file", "Close")
	code += D._exec("file", "Open", _string("frame0-graph.json") + D._int(0), 2)
	code += _receipt("file", "LoadObject", D._data("restored_graph"), 1, "load_graph") + D._exec("file", "Close")
	var restored_sprite := D._data("restored_graph") + PackedByteArray([10, 6]) + D._name("sprite")
	var restored_resource := D._data("restored_graph") + PackedByteArray([10, 6]) + D._name("resource")
	code += restored_sprite + D._int(112) + D._int(16) + D._call("MovePosition", 3, true) + PackedByteArray([1])
	code += D._exec("window", "AddSprite", D._int(1) + restored_sprite, 2) + _sleep()
	# Second Resource mutation while the attached animation displays frame0.
	code += _receipt("resource", "SetPixelRect", D._data("second_pixels") + bounds, 5, "write")
	code += _receipt("resource", "GetPixelRect", D._data("read_pixels") + bounds, 5, "read")
	code += _receipt("resource", "GetPixel", D._int(0) + D._int(0), 2, "get")
	code += _receipt("copy0", "DrawImage", D._data("resource") + D._data("param") + D._int(0), 3, "draw0")
	code += _receipt("resource", "SetPixelRect", D._data("invalid_pixels") + bounds, 5, "invalid")
	var write_restored := restored_resource + D._data("third_pixels") + bounds + D._call("SetPixelRect", 6, true)
	code += PROGRAM._story_field("receipt", "restored_write", write_restored)
	code += _receipt("copy_restored", "DrawImage", restored_resource + D._data("param") + D._int(0), 3, "restored_draw") + _sleep()
	# Sprite-local authored painting of the same explicit private Resource
	# base must publish to its existing attached owners, not only its CPU image.
	code += D._exec("attached", "FillRect", D._data("rect") + D._int(0xaa5500) + D._int(0) + D._int(0), 4)
	code += _receipt("copy0", "DrawImage", D._data("resource"), 1, "draw0") + _sleep()
	code += D._exec("attached", "DrawImage", D._data("copy_restored"), 1)
	code += _receipt("copy0", "DrawImage", D._data("resource"), 1, "draw0") + _sleep()
	# The affine branch must publish to the same owner as the ordinary blit.
	code += PROGRAM._story_field("anchor", "x", D._int(2))
	code += PROGRAM._story_field("param", "ptDstPos", D._data("anchor"))
	code += PROGRAM._story_field("param", "rRevAngle", D._int(90))
	code += D._exec("attached", "DrawImage", D._data("copy_restored") + D._data("param"), 2)
	code += _receipt("copy0", "DrawImage", D._data("resource"), 1, "draw0") + _sleep()
	# A later independently loaded Resource still sees the original decode.
	code += _receipt("other", "LoadImage", _string("tile.eri"), 1, "reload") + _sleep() + PackedByteArray([9, 1])
	var functions := D._u32(1) + D._u32(code.size()) + D._u32(0) + D._u32(entries.size())
	for name: String in entries:
		functions += D._u32(entries[name]) + D._name(name)
	var data := D._u32(objects.size() + arrays.size())
	for name: String in objects:
		data += D._name(name) + D._u32(0x80000000) + D._u32(0) + D._name(objects[name])
	for name: String in arrays:
		data += D._name(name) + D._u32(0x80000000) + _array_desc(arrays[name])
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

static func _rgba(colors: Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	for color: int in colors:
		bytes += PackedByteArray([(color >> 16) & 0xff, (color >> 8) & 0xff, color & 0xff, (color >> 24) & 0xff])
	return bytes

static func _pixels(image: Image) -> PackedByteArray:
	return image.get_data() if image != null else PackedByteArray()

static func _packed_matches(actual: Variant, expected: Array) -> bool:
	if not actual is Array or actual.size() != expected.size():
		return false
	for index in expected.size():
		if (int(actual[index]) & 0xffffffff) != int(expected[index]):
			return false
	return true

func _exercise(multi: bool) -> void:
	var label := "multi" if multi else "single"
	var temp := DirAccess.create_temp("urgal-entis-resource-frame0")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"), multi):
		_check(false, "Generate actual Resource.SetPixelRect fixture: " + label)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated resource frame boot: " + label)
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
		_check(false, "Actual generated frame0 fixture reached authored wait: " + label)
		launcher.stop_game()
		view.free()
		return
	var resource := vm.data_by_name.get("resource") as HOST.HostResource
	var other := vm.data_by_name.get("other") as HOST.HostResource
	var attached := vm.data_by_name.get("attached") as HOST.HostSprite
	var attached_reader := vm.data_by_name.get("attached_reader") as HOST.HostSprite
	var reader := vm.data_by_name.get("reader") as HOST.HostSprite
	var copy0 := vm.data_by_name.get("copy0") as HOST.HostSprite
	var copy1 := vm.data_by_name.get("copy1") as HOST.HostSprite
	var copy_restored := vm.data_by_name.get("copy_restored") as HOST.HostSprite
	var restored_graph := vm.data_by_name.get("restored_graph") as VM.CsxInstance
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	if resource == null or other == null or attached == null or reader == null or copy0 == null or copy1 == null \
			or attached_reader == null or copy_restored == null or restored_graph == null or receipt == null or resource.image == null or resource.image_frames.size() != (2 if multi else 1):
		_check(false, "Actual loaded resource and direct/attached sprites exist: " + label)
		launcher.stop_game()
		view.free()
		return
	var black := _rgba([0xff000000, 0xff000000, 0xff000000, 0xff000000])
	var gray := _rgba([0xff202020, 0xff202020, 0xff202020, 0xff202020])
	_check(_pixels(resource.image) == black and resource.image != other.image and resource.image != reader.image
		and _pixels(other.image) == black and _pixels(reader.image) == black,
		"Independent Resource owners and direct decode cache initially pristine: " + label)
	_check(resource.image == resource.image_frames[0] and other.image == other.image_frames[0],
		"Private Resource base and frame0 have one authoritative mutable Image identity: " + label)
	_check(attached.image == resource.image and attached.texture == resource.texture and _projected(player, attached) == resource.texture,
		"Ordinary attached initial sprite uses Resource base image and texture: " + label)
	_check(await _advance(player, vm), "Actual SetPixelRect/GetPixelRect/DrawImage returns: " + label)
	print("Generated Resource %s write=%s GetPixel=%x base=%s frame0=%s draw0=%s" % [
		label, receipt.get_field("write"), int(receipt.get_field("get")) & 0xffffffff, _pixels(resource.image).hex_encode(),
		_pixels(resource.image_frames[0]).hex_encode(), _pixels(copy0.image).hex_encode()])
	_check(int(receipt.get_field("write")) == 0 and int(receipt.get_field("read")) == 0
		and (int(receipt.get_field("get")) & 0xffffffff) == FIRST[0] and _packed_matches(vm.data_by_name.get("read_pixels"), FIRST),
		"Actual authored packed-array SetPixelRect and GetPixel/GetPixelRect agree: " + label)
	_check(_pixels(resource.image) == _rgba(FIRST) and _pixels(resource.image_frames[0]) == _rgba(FIRST)
		and int(receipt.get_field("draw0")) == 0 and _pixels(copy0.image) == _rgba(FIRST)
		and _pixels(copy0.texture.get_image()) == _rgba(FIRST) and _projected(player, copy0) == copy0.texture,
		"Actual default DrawImage and newly published texture read the same mutated frame0: " + label)
	_check(_pixels(other.image) == black and _pixels(other.image_frames[0]) == black and _pixels(reader.image) == black,
		"Resource mutation never changes other private owner or cached direct reader: " + label)
	if multi:
		_check(int(receipt.get_field("draw1")) == 0 and _pixels(copy1.image) == gray and _pixels(resource.image_frames[1]) == gray,
			"Explicit DrawImage frame1 remains the genuine independent second frame")
	else:
		_check(int(receipt.get_field("draw1")) == 1 and _pixels(copy1.image) == _rgba([0, 0, 0, 0]),
			"Nonexistent explicit single-source frame is rejected without painting")
	_check(await _advance(player, vm), "Actual attached BeginAnimation reaches its wait: " + label)
	_check(int(receipt.get_field("begin")) == 0 and attached.animation_view_frame == 0
		and attached.image == resource.image and _pixels(attached.image) == _rgba(FIRST)
		and attached.texture == resource.texture and _projected(player, attached) == resource.texture,
		"Actual attached frame0 animates from the authoritative mutable Resource image and texture: " + label)
	var rr := restored_graph.get_field("resource") as HOST.HostResource
	var rs := restored_graph.get_field("sprite") as HOST.HostSprite
	if rr == null or rs == null or rr.image == null or rr.image_frames.is_empty():
		_check(false, "Actual shared Resource/Sprite File.SaveObject/LoadObject graph restored: " + label)
		launcher.stop_game()
		view.free()
		return
	_check(int(receipt.get_field("save_graph")) == 0 and int(receipt.get_field("load_graph")) == 0
		and rr != resource and rs.attached_resource == rr and rs.animation_view_frame == 0
		and _pixels(rr.image) == black and _pixels(rr.image_frames[0]) == black,
		"Actual strict restored graph retains independent attached identity and resource descriptor: " + label)
	_check(rr.image == rr.image_frames[0] and rs.image == rr.image
		and rs.texture == rr.texture and _projected(player, rs) == rr.texture,
		"Restored frame0 also uses its own authoritative Resource base and existing texture: " + label)
	_check(await _advance(player, vm), "Actual second SetPixelRect during attached frame0 returns: " + label)
	print("Generated animated Resource %s base=%s frame0=%s attached=%s texture_shared=%s draw0=%s" % [
		label, _pixels(resource.image).hex_encode(), _pixels(resource.image_frames[0]).hex_encode(),
		_pixels(attached.image).hex_encode(), attached.texture == resource.texture, _pixels(copy0.image).hex_encode()])
	_check(int(receipt.get_field("write")) == 0 and int(receipt.get_field("read")) == 0
		and int(receipt.get_field("invalid")) == 1 and (int(receipt.get_field("get")) & 0xffffffff) == SECOND[0]
		and _packed_matches(vm.data_by_name.get("read_pixels"), SECOND),
		"Second actual pixel write and invalid array negative preserve the intended packed colors: " + label)
	_check(resource.image == resource.image_frames[0] and _pixels(resource.image) == _rgba(SECOND)
		and _pixels(copy0.image) == _rgba(SECOND) and _pixels(copy0.texture.get_image()) == _rgba(SECOND)
		and attached.image == resource.image and _pixels(attached.image) == _rgba(SECOND)
		and attached.texture == resource.texture and _projected(player, attached) == resource.texture,
		"Active attached frame0 and explicit DrawImage see second mutation through the same private owner and texture: " + label)
	_check(int(receipt.get_field("restored_write")) == 0 and int(receipt.get_field("restored_draw")) == 0
		and rr.image == rr.image_frames[0] and _pixels(rr.image) == _rgba(THIRD)
		and rs.image == rr.image and _pixels(rs.image) == _rgba(THIRD)
		and rs.texture == rr.texture and _projected(player, rs) == rr.texture
		and _pixels(copy_restored.image) == _rgba(THIRD) and _pixels(copy_restored.texture.get_image()) == _rgba(THIRD)
		and _pixels(resource.image) == _rgba(SECOND),
		"Actual restored Resource mutation and explicit DrawImage retain independent shared-frame texture and color: " + label)
	await _tick(player, vm, 0.1)
	if multi:
		_check(attached.animation_view_frame == 1 and _pixels(attached.image) == gray and attached.texture != resource.texture
			and _pixels(resource.image_frames[1]) == gray and rs.animation_view_frame == 1 and _pixels(rs.image) == gray
			and rs.texture != rr.texture, "Actual next animation frame remains independent of frame0 edits")
	else:
		_check(attached.animation_view_frame == 0 and _pixels(attached.image) == _rgba(SECOND)
			and attached.texture == resource.texture and rs.animation_view_frame == 0
			and _pixels(rs.image) == _rgba(THIRD) and rs.texture == rr.texture, "Single-frame animation retains authoritative mutable base")
	await _tick(player, vm, 0.1)
	_check(attached.animation_view_frame == 0 and attached.image == resource.image and _pixels(attached.image) == _rgba(SECOND)
		and attached.texture == resource.texture and _projected(player, attached) == resource.texture
		and rs.animation_view_frame == 0 and rs.image == rr.image and _pixels(rs.image) == _rgba(THIRD)
		and rs.texture == rr.texture and _projected(player, rs) == rr.texture,
		"Actual animation returns to the mutated base and its owner texture: " + label)
	_check(await _advance(player, vm), "Actual attached sprite FillRect returns: " + label)
	print("Generated attached sprite paint %s base=%s reader=%s painterTextureShared=%s readerTextureShared=%s" % [
		label, _pixels(resource.image).hex_encode(), _pixels(attached_reader.image).hex_encode(),
		attached.texture == resource.texture, attached_reader.texture == resource.texture])
	_check(_pixels(resource.image) == _rgba(PAINT) and _pixels(resource.image_frames[0]) == _rgba(PAINT)
		and _pixels(attached_reader.image) == _rgba(PAINT) and _pixels(copy0.image) == _rgba(PAINT)
		and attached.texture == resource.texture and attached_reader.texture == resource.texture
		and _projected(player, attached) == resource.texture and _projected(player, attached_reader) == resource.texture,
		"Actual FillRect on explicit shared private Resource frame0 publishes to both attached texture owners: " + label)
	_check(await _advance(player, vm), "Actual attached sprite DrawImage returns: " + label)
	_check(_pixels(resource.image) == _rgba(THIRD) and _pixels(resource.image_frames[0]) == _rgba(THIRD)
		and _pixels(attached_reader.image) == _rgba(THIRD) and _pixels(copy0.image) == _rgba(THIRD)
		and attached.texture == resource.texture and attached_reader.texture == resource.texture
		and _projected(player, attached) == resource.texture and _projected(player, attached_reader) == resource.texture,
		"Actual DrawImage on explicit shared private Resource frame0 publishes to both attached texture owners: " + label)
	_check(await _advance(player, vm), "Actual affine attached sprite DrawImage returns: " + label)
	_check(_pixels(resource.image) == _rgba(ROTATED) and _pixels(resource.image_frames[0]) == _rgba(ROTATED)
		and _pixels(attached_reader.image) == _rgba(ROTATED) and _pixels(copy0.image) == _rgba(ROTATED)
		and attached.texture == resource.texture and attached_reader.texture == resource.texture
		and _projected(player, attached) == resource.texture and _projected(player, attached_reader) == resource.texture,
		"Actual rotated DrawImage publishes independently expected pixels to the same explicit Resource texture owner: " + label)
	await _tick(player, vm, 0.1)
	await _tick(player, vm, 0.1)
	_check(attached.animation_view_frame == 0 and attached.texture == resource.texture and _pixels(attached.image) == _rgba(ROTATED),
		"Actual animation returns to the shared base published by sprite paint: " + label)
	_check(await _advance(player, vm), "Actual independent Resource reload reaches authored wait: " + label)
	_check(int(receipt.get_field("reload")) == 0 and _pixels(other.image) == black and _pixels(other.image_frames[0]) == black
		and _pixels(reader.image) == black and _pixels(resource.image) == _rgba(ROTATED),
		"Later independent loaded Resource remains pristine without changing the edited owner: " + label)
	_check(vm.last_error.is_empty(), "No actual resource frame0 VM errors: " + label)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual frame0 ownership requires registered YzkCodec")
		quit(2)
		return
	await _exercise(false)
	await _exercise(true)
	if failures == 0:
		print("PASS entis_resource_frame0_owner: actual mutable Resource pixels, default/explicit DrawImage, attached animation and independent decode owners")
	quit(1 if failures else 0)
