extends SceneTree
## Asset-free real hosted Entis SaveObject/LoadObject, and the existing native
## Cotomi redo path. Windows runner owns file leases; all bytes are generated.
const Launcher := preload("res://scenes/urgal_main.tscn")
const Fixture := preload("res://tests/test_entis_hosted_player.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const NativeReader := preload("res://engines/entis_gls/generated/scripts/native_save_context.gd")
const NativeWriter := preload("res://engines/entis_gls/generated/scripts/native_game_save_format.gd")

const JSON_NAME := "fixture.json"
const NATIVE_NAME := "config.dat"
const MARKER := ".urgal-generated-save-test"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _finish(mode: String) -> void:
	if failures == 0:
		print("PASS entis_shared_save_commit: ", mode)
	quit(0 if failures == 0 else 1)


func _write(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var stored := file.store_buffer(bytes)
	file.flush()
	var ok := stored and file.get_error() == OK
	file.close()
	return ok and FileAccess.get_file_as_bytes(path) == bytes


func _object(version: int, native: bool) -> VM.CsxInstance:
	var obj := VM.CsxInstance.new("ConfigDataBase" if native else "SharedSaveFixture")
	if native:
		for field: String in ["volBgm", "volSe", "volSysSe", "volVoice"]:
			obj.set_field(field, float(version) / 10.0)
	else:
		obj.set_field("version", version)
	return obj


func _save(host: Host, vm: VM, name: String, version: int) -> bool:
	var native := name == NATIVE_NAME
	host.use_cotomi_game_saves = native
	var result: Dictionary = host.call_host_function("SaveObject", [name, _object(version, native)], vm)
	return result.get("handled", false) and result.get("result", -1) == 0


func _load(host: Host, vm: VM, name: String, version: int) -> bool:
	var native := name == NATIVE_NAME
	host.use_cotomi_game_saves = native
	var target := _object(0, native)
	var result: Dictionary = host.call_host_function("LoadObject", [name, target], vm)
	if not result.get("handled", false) or result.get("result", -1) != 0:
		return false
	if not native:
		return target.get_field("version") == version
	var decoded := NativeReader.read(host.get_save_path(name))
	return is_equal_approx(float(target.get_field("volBgm")), float(version) / 10.0) \
		and decoded.get("ok", false) and is_equal_approx(float(decoded["payload"]["fields"]["volBgm"]), float(version) / 10.0)


func _pair(host: Host, name: String) -> Array[PackedByteArray]:
	var path := host.get_save_path(name)
	return [FileAccess.get_file_as_bytes(path), FileAccess.get_file_as_bytes(path + ".bak")]


func _no_single_file_stage(host: Host) -> bool:
	for name: String in [JSON_NAME + ".tmp", JSON_NAME + ".bak.tmp", NATIVE_NAME + ".pending", NATIVE_NAME + ".bak.pending"]:
		if FileAccess.file_exists(host.get_save_path(name)):
			return false
	return true


func _integer(value: int) -> Dictionary:
	return {"__type__": "Integer", "value": str(value)}


func _graph(kind: String, fields: Dictionary) -> Dictionary:
	return {"__type__": "CsxInstance", "class_name": kind, "fields": fields}


func _redo_pair(version: int) -> Dictionary:
	var bookmarks := []
	var date := {}
	for field: String in ["nYear", "nMonth", "nDay", "nHour", "nMinute", "nSecond", "nWeek"]:
		date[field] = _integer(0)
	for i in 60:
		bookmarks.append(_graph("Bookmark", {"fSave": _integer(0), "comment": "", "time": _graph("Time", date)}))
	var story := _graph("ScenarioObject", {"scenarioCall": "00_FIXTURE", "hitretCount": _integer(version)})
	var system := _graph("SystemObject", {"bookmark": {"__type__": "Array", "items": bookmarks},
		"newBookmarkIndex": _integer(0), "fQSave": _integer(-1), "gameClear": _integer(version)})
	var slot := NativeWriter.encode("QSave.dat", story)
	var index := NativeWriter.encode("system.dat", system)
	return {"QSave.dat": slot["data"], "system.dat": index["data"]} if slot.get("ok", false) and index.get("ok", false) else {}


func _verify_two_file_redo(base: String) -> void:
	var directory := base.path_join("generated-redo-order")
	var first := _redo_pair(1)
	var second := _redo_pair(2)
	var commit := Host.NativeFileCommit
	_check(not first.is_empty() and not second.is_empty() and commit.publish(directory, first).get("ok", false), "generated slot and index initial native transaction")
	if first.is_empty() or second.is_empty():
		return
	var slot := directory.path_join("QSave.dat")
	var index := directory.path_join("system.dat")
	_check(not commit.publish(directory, second, 1).get("ok", false) \
		and FileAccess.get_file_as_bytes(slot) == second["QSave.dat"] \
		and FileAccess.get_file_as_bytes(index) == first["system.dat"], "actual slot publication precedes index; redo survives interruption")
	_check(commit.recover(directory).get("ok", false) and commit.recover(directory).get("ok", false) \
		and FileAccess.get_file_as_bytes(slot) == second["QSave.dat"] and FileAccess.get_file_as_bytes(index) == second["system.dat"] \
		and FileAccess.get_file_as_bytes(slot + ".bak") == first["QSave.dat"] and FileAccess.get_file_as_bytes(index + ".bak") == first["system.dat"], \
		"native restart preserves exact slot and index predecessor in established order")


func _low_level(mode: String, base: String) -> void:
	# Runner only generates these two files and locks the source without
	# Delete sharing. The legacy probe is a control, not a product path.
	var source := base.path_join("prepared.tmp")
	var target := base.path_join("current.sav")
	var prior := FileAccess.get_file_as_bytes(target)
	var replacement := FileAccess.get_file_as_bytes(source)
	_check(not prior.is_empty() and not replacement.is_empty() and prior != replacement, "generated lock fixture")
	if mode == "legacy_locked_source":
		var err := DirAccess.rename_absolute(source, target)
		_check(err != OK and FileAccess.get_file_as_bytes(source) == replacement, "legacy prepared source actually locked")
		# The pinned Godot 4.7 Windows distinct-name branch deletes the
		# unlocked destination before MoveFileW can refuse the locked source.
		_check(not FileAccess.file_exists(target), "pinned legacy remove-before-move red control")
		print("ENTIS_LEGACY_REPLACE=", "DESTINATION_LOST" if not FileAccess.file_exists(target) else "DESTINATION_PRESERVED")
	elif mode == "shared_locked_source":
		_check(UrgalSaveSandbox.replace_prepared_file(source, target) != OK, "shared prepared source actually locked")
		_check(FileAccess.get_file_as_bytes(target) == prior and FileAccess.get_file_as_bytes(source) == replacement,
			"failed atomic move preserves old destination and staged source")
	else:
		_check(UrgalSaveSandbox.replace_prepared_file(source, target) == OK \
			and FileAccess.get_file_as_bytes(target) == replacement and not FileAccess.file_exists(source),
			"released source publishes in one move")
	_finish(mode)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[1].is_absolute_path():
		quit(2)
		return
	var mode := args[0]
	var base := args[1]
	if mode in ["legacy_locked_source", "shared_locked_source", "shared_released_source"]:
		_low_level(mode, base)
		return
	var game := base.path_join("game")
	if mode == "seed":
		if DirAccess.dir_exists_absolute(base) or DirAccess.make_dir_recursive_absolute(game.path_join("system")) != OK \
				or not _write(base.path_join(MARKER), MARKER.to_ascii_buffer()):
			quit(2)
			return
		Fixture._write_fixture(game.path_join("system/yosuga.csx"))
	elif FileAccess.get_file_as_bytes(base.path_join(MARKER)) != MARKER.to_ascii_buffer():
		quit(2)
		return
	var launcher := Launcher.instantiate() as UrgalLauncher
	launcher.save_root = base.path_join("saves")
	root.add_child(launcher)
	await process_frame
	var launched := launcher.boot_game_dir(game)
	if not launched.get("ok", false) or launcher.active_engine.get_engine_id() != "entis_gls" \
			or not ClassDB.class_exists("YzkCodec"):
		_check(false, "ordinary generated Entis and real native context codec must launch")
		launcher.stop_game()
		_finish(mode)
		return
	var player: Variant = launcher.active_player
	var host: Host = player.host
	var vm: VM = player.vm
	_check(host.save_dir == launcher.save_sandbox.get_game_dir(), "ordinary hosted installation save directory")
	var redo := host.save_dir.path_join(Host.NativeFileCommit.REDO)
	if mode == "seed":
		for name: String in [JSON_NAME, NATIVE_NAME]:
			_check(_save(host, vm, name, 1), "first ordinary save " + name)
			var first := _pair(host, name)[0]
			_check(_save(host, vm, name, 2), "second ordinary save " + name)
			var second := _pair(host, name)
			_check(not first.is_empty() and second[0] != first and second[1] == first and _load(host, vm, name, 2),
				"fresh current and verified predecessor " + name)
	elif mode in ["backup_locked", "primary_locked"]:
		var previous := 2 if mode == "backup_locked" else 3
		for name: String in [JSON_NAME, NATIVE_NAME]:
			_check(_load(host, vm, name, previous), "cold same installation restore " + name)
			var before := _pair(host, name)
			_check(not before[0].is_empty() and not before[1].is_empty() and before[0] != before[1], "distinct old backup " + name)
			_check(not _save(host, vm, name, previous + 1), "locked ordinary commit must fail " + name)
			var after := _pair(host, name)
			_check(after[0] == before[0] and after[1] == (before[1] if mode == "backup_locked" else before[0]),
				"failed replacement retains primary and established backup order " + name)
		_check(DirAccess.dir_exists_absolute(redo), "native redo remains authoritative after failed file publication")
	elif mode in ["recover_backup", "recover_primary", "advance"]:
		var previous := 3 if mode == "recover_primary" else 2
		var prior_json := _pair(host, JSON_NAME)[0]
		var prior_native := _pair(host, NATIVE_NAME)[0]
		_check(_load(host, vm, JSON_NAME, previous) and _load(host, vm, NATIVE_NAME, previous), "fresh ordinary process restores old version")
		if mode == "advance":
			# Reuse the real native transaction's existing interruption control,
			# then recover it below. This is generated, not a game profile.
			var payload := {"__type__": "CsxInstance", "class_name": "ConfigDataBase", "fields": {
				"volBgm": float(previous + 1) / 10.0, "volSe": float(previous + 1) / 10.0,
				"volSysSe": float(previous + 1) / 10.0, "volVoice": float(previous + 1) / 10.0}}
			var encoded := NativeWriter.encode(NATIVE_NAME, payload)
			_check(encoded.get("ok", false), "generated next native graph")
			if encoded.get("ok", false):
				_check(not Host.NativeFileCommit.publish(host.save_dir, {NATIVE_NAME: encoded["data"]}, 0).get("ok", false),
					"actual interrupted native redo journal")
		_check(DirAccess.dir_exists_absolute(redo) and Host.NativeFileCommit.recover(host.save_dir).get("ok", false), "recover native redo through production path")
		_check(_save(host, vm, JSON_NAME, previous + 1), "released ordinary JSON commit")
		_check(_load(host, vm, JSON_NAME, previous + 1) and _load(host, vm, NATIVE_NAME, previous + 1), "ordinary load of both published successors")
		_check(_pair(host, JSON_NAME)[1] == prior_json and _pair(host, NATIVE_NAME)[1] == prior_native, "exact verified predecessor retained after retry")
		_check(Host.NativeFileCommit.recover(host.save_dir).get("ok", false) and not DirAccess.dir_exists_absolute(redo), "idempotent native recovery")
		if mode in ["advance", "recover_primary"]:
			_verify_two_file_redo(base)
	else:
		_check(false, "unknown test mode")
	_check(_no_single_file_stage(host), "no incomplete single-file staging after operation")
	launcher.stop_game()
	_finish(mode)
