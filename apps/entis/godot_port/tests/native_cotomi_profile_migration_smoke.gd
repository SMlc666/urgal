extends "res://tests/native_save_slot_layout_smoke.gd"

const Migration = preload("res://tools/migrate_cotomi_profile.gd")
const NativeContext = preload("res://scripts/native_save_context.gd")
const Commit = preload("res://scripts/native_save_file_commit.gd")
const Format = preload("res://scripts/native_game_save_format.gd")

func _exercise(game: String) -> String:
	var failure := await super._exercise(game)
	if not failure.is_empty():
		return failure
	var source := ProjectSettings.globalize_path(save_dir)
	var recovered := source + "-cotomi"
	var interrupted := source + "-interrupt"
	var rejected := source + "-missing"
	var frozen := Migration._inventory(source)
	if not frozen.get("ok", false):
		return str(frozen.get("error"))
	var crashed := Migration.migrate(source, interrupted, 2)
	if crashed.get("ok", false) or DirAccess.dir_exists_absolute(interrupted):
		return "partial profile was visible after interrupted write"
	var migrated := Migration.migrate(source, interrupted)
	if not migrated.get("ok", false):
		return "retry after interruption failed: " + str(migrated.get("error"))
	migrated = Migration.migrate(source, recovered)
	if not migrated.get("ok", false):
		return str(migrated.get("error"))
	if Migration.migrate(source, recovered).get("ok", false):
		return "overwrote existing profile"
	for name: String in ["system.dat", "config.dat", "Save001.dat", "QSave.dat"]:
		if not NativeContext.read(recovered.path_join(name)).get("ok", false):
			return "published unreadable native save " + name
	if not NativeContext.read_thumbnail(recovered.path_join("Save001.dat")).get("ok", false):
		return "published numbered slot lacks BMP"
	var untouched := Migration._inventory(source)
	if untouched.get("names") != frozen["names"]:
		return "source profile changed during migration"
	var missing := source.path_join("Save001.dat")
	var moved := source.path_join("reserved-for-test")
	if DirAccess.rename_absolute(missing, moved) != OK:
		return "test could not isolate an indexed slot"
	var refused := Migration.migrate(source, rejected)
	var restored := DirAccess.rename_absolute(moved, missing)
	if restored != OK or refused.get("ok", false) or DirAccess.dir_exists_absolute(rejected):
		return "index advertised a missing slot and migration did not fail closed"
	var redo := _exercise_interrupted_native_write(interrupted)
	if not redo.is_empty():
		return redo
	# Preserve the new test output for a separate process. The XDG root is
	# disposable; production data and assets are never under this test root.
	print("COTOMI_PROFILE=", recovered)
	return ""


func _exercise_interrupted_native_write(directory: String) -> String:
	var quick := directory.path_join("QSave.dat")
	var system := directory.path_join("system.dat")
	var old_quick := FileAccess.get_file_as_bytes(quick)
	var old_system := FileAccess.get_file_as_bytes(system)
	var quick_graph: Dictionary = NativeContext.decode(old_quick)["payload"]
	var index_graph: Dictionary = NativeContext.decode(old_system)["payload"]
	var cursor: Dictionary = quick_graph["fields"]["hitretCount"]
	cursor["value"] = str(int(cursor["value"]) + 1)
	var clear: Dictionary = index_graph["fields"]["gameClear"]
	clear["value"] = "-1" if clear["value"] == "0" else "0"
	var next_quick := Format.encode("QSave.dat", quick_graph)
	var next_system := Format.encode("system.dat", index_graph)
	if not next_quick.get("ok", false) or not next_system.get("ok", false):
		return "could not prepare the interrupted native transaction"
	var second := {"QSave.dat": next_quick["data"], "system.dat": next_system["data"]}
	var stopped := Commit.publish(directory, second, 1)
	if stopped.get("ok", false) or FileAccess.get_file_as_bytes(quick) != next_quick["data"] or FileAccess.get_file_as_bytes(system) != old_system:
		return "native test did not simulate a stop between the slot and index publications"
	var replayed := Commit.recover(directory)
	if not replayed.get("ok", false) or FileAccess.get_file_as_bytes(system) != next_system["data"] or FileAccess.get_file_as_bytes(quick + ".bak") != old_quick or FileAccess.get_file_as_bytes(system + ".bak") != old_system:
		return "native restart replay did not reunite the slot, index, and prior backups"
	if not Commit.recover(directory).get("ok", false) or DirAccess.dir_exists_absolute(directory.path_join(Commit.REDO)):
		return "native redo did not finish idempotently"
	print("PASS interruption after native slot write: index replayed, previous slot/index retained")
	return ""
