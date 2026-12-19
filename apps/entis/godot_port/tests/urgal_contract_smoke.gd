extends SceneTree

## The registry and shared save sandbox are covered by the root hosted tests.
## Standalone must load from its own resource paths without a copied engine.
const Player := preload("res://scripts/adv_player.gd")
const Decoder := preload("res://scripts/cp932_decoder.gd")
const Scene := preload("res://scenes/adv_player.tscn")
const ARCHIVE_HEADER := "456e7469731a0000"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(condition: bool, message: String) -> void:
	if not condition:
		printerr("FAIL ", message)
		failures += 1


static func _u32(value: int) -> PackedByteArray:
	var bytes := PackedByteArray([0, 0, 0, 0])
	bytes.encode_u32(0, value)
	return bytes


static func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


static func _section(id: String, data: PackedByteArray) -> PackedByteArray:
	var name := id.to_ascii_buffer()
	name.resize(8)
	return name + _u32(data.size()) + _u32(0) + data


static func _write_fixture(game: String) -> bool:
	var push := PackedByteArray([2, 0, 4])
	var code := PackedByteArray([4]) + _name("main") + _u32(0) + push + _u32(73)
	code += push + _u32(60000) + PackedByteArray([8, 5]) + _u32(1) + _name("Sleep") + PackedByteArray([9, 1])
	# This independent two-op prologue and main are loaded from disk.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(1) + _u32(0) + _name("main")
	var sections := _section("image", code + push + _u32(7) + PackedByteArray([9, 0])) + _section("function", functions)
	var csx := ARCHIVE_HEADER.hex_decode() + _u32(0xffffffff) + _u32(0) + "Cotopha Image file".to_ascii_buffer()
	csx.resize(56)
	var noa := ARCHIVE_HEADER.hex_decode() + _u32(0x02000400) + _u32(0) + "ERISA-Archive file".to_ascii_buffer()
	noa.resize(64)
	if DirAccess.make_dir_recursive_absolute(game.path_join("system")) != OK:
		return false
	for item: Array in [["system/yosuga.csx", csx + _u32(sections.size()) + _u32(0) + sections],
		["data1.noa", noa], ["system/frame.noa", noa]]:
		var f := FileAccess.open(game.path_join(item[0]), FileAccess.WRITE)
		if f == null or not f.store_buffer(item[1]):
			return false
		f.close()
	return true


func _run() -> void:
	var temp := DirAccess.create_temp("entis-standalone-contract")
	var game := temp.get_current_dir().path_join("game") if temp != null else ""
	if game.is_empty() or not _write_fixture(game):
		_expect(false, "could not create independent standalone fixture")
		quit(1)
		return
	_expect(ClassDB.class_has_method(&"YzkCodec", &"decode_eri"), "real native codec not registered")
	var profile := temp.get_current_dir().path_join("profile")
	var player := Scene.instantiate() as Player
	player.game_dir = game.path_join("system")
	player.save_dir_override = profile
	player.start_in_title = true
	root.add_child(player)
	for _frame in range(8):
		await process_frame
		if player.vm != null and player.vm.cooperative_yield_requested:
			break
	_expect(player.is_initialized and player.is_running and player.runtime_error.is_empty()
		and player.csx_script_path == game.path_join("system/yosuga.csx"), "standalone scene did not open real selected CSX")
	if player.host != null and player.vm != null:
		_expect(player.host == player.vm.host and player.vm.executed_instructions == 6
			and player.vm.eval_stack == [73, 0] and player.vm.cooperative_yield_requested,
			"native file prologue and main did not execute and sleep")
		_expect(player.host.archives.has(game.path_join("data1.noa"))
			and player.host.archives.has(game.path_join("system/frame.noa")), "real VFS did not mount root and system archives")
		var command: Variant = player.vm.create_object("Command")
		command.set_field("strID", "STANDALONE_SAVE")
		var restored: Variant = player.vm.create_object("Command")
		var slot := "fixture.json"
		_expect(player.host.save_dir == profile and player.host.save_object_file(slot, command, {"ok": true, "has_image": false})
			and FileAccess.file_exists(profile.path_join(slot)) and not FileAccess.file_exists(game.path_join(slot))
			and player.host.load_object_file(slot, restored, player.vm) and restored.get_field("strID") == "STANDALONE_SAVE",
			"real standalone save/restore escaped the test profile or lost a CSX field")
	else:
		_expect(false, "standalone scene did not create a host and VM")
	var name := Decoder.decode_to_utf8(PackedByteArray([0x83, 0x88, 0x83, 0x58, 0x83, 0x4b]))
	_expect(name.get("ok", false) and name.get("text", "") == "ヨスガ"
		and not Decoder.decode_to_utf8(PackedByteArray([0x81])).get("ok", true), "canonical CP932 table or error handling missing")
	player.free()
	if failures == 0:
		print("PASS urgal_contract: standalone CSX boot, root/system NOA mounts, CP932 and profile save")
	quit(1 if failures else 0)
