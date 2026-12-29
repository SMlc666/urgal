extends SceneTree

## Physical path checks and one-operation save replacement through the actual
## Godot native class. All files get generated under a disposable user:// root.

var failures := 0


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1


func _write(path: String, value: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(value)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok


func _stage_dirs(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	for name: String in DirAccess.get_directories_at(folder):
		if name.begins_with(".urgal-save-"):
			out.append(name)
	out.sort()
	return out


func _test_save_archive(scope: String) -> void:
	var src := UrgalSaveSandbox.new()
	var dst := UrgalSaveSandbox.new()
	_check(src.configure("source", scope) == OK and dst.configure("restored", scope) == OK, "archive fixture profiles")
	_check(src.write_bytes_atomic("a_slot.sav", "source slot".to_utf8_buffer()) == OK,
		"archive source slot")
	var nested := src.get_game_dir().path_join("sub/settings.dat")
	_check(DirAccess.make_dir_recursive_absolute(nested.get_base_dir()) == OK and _write(nested, "source options"),
		"archive source nested entry")

	# The Windows native save gate also exercises the ordinary repeated
	# in-sandbox export using the same exclusive atomic replacement path.
	var inside := src.get_game_dir().path_join("sub/current.zip")
	var first := UrgalSaveArchive.export_sandbox(src, inside, {}, {"max_files": 2})
	var second := UrgalSaveArchive.export_sandbox(src, inside, {}, {"max_files": 2})
	_check(first.ok and second.ok and second.get("file_count", 0) == 2,
		"repeat selected nested ZIP without archiving the previous output")
	var repeat_reader := ZIPReader.new()
	if repeat_reader.open(inside) == OK:
		_check(repeat_reader.file_exists("sub/settings.dat") and not repeat_reader.file_exists("sub/current.zip"),
			"repeated ZIP retains real nested save, not current destination")
		repeat_reader.close()
	else:
		_check(false, "read repeated nested ZIP")
	_check(DirAccess.remove_absolute(inside) == OK, "retire only generated repeated archive")

	# Also exercise the ordinary importer on the actual Windows save gate:
	# two raw archive names must not silently target the same local file.
	var duplicate_dst := UrgalSaveSandbox.new()
	_check(duplicate_dst.configure("duplicate-restored", scope) == OK, "duplicate import fixture")
	var prior_nested := duplicate_dst.get_game_dir().path_join("sub/slot.sav")
	_check(UrgalSaveSandbox.write_local_bytes_atomic(prior_nested, "prior nested".to_utf8_buffer()) == OK,
		"seed independent prior nested save")
	var duplicate_zip := scope.path_join("duplicate.zip")
	var packer := ZIPPacker.new()
	_check(packer.open(duplicate_zip) == OK, "create generated ambiguous ZIP")
	for row: Array in [["sub/slot.sav","FIRST"], ["sub\\slot.sav","SECOND"], ["new.sav","NEW"]]:
		_check(packer.start_file(String(row[0])) == OK and packer.write_file(String(row[1]).to_utf8_buffer()) == OK
			and packer.close_file() == OK, "write generated ambiguous ZIP member")
	_check(packer.close() == OK, "close generated ambiguous ZIP")
	var ambiguous := UrgalSaveArchive.import_to_sandbox(duplicate_dst, duplicate_zip)
	_check(not ambiguous.ok and FileAccess.get_file_as_string(prior_nested) == "prior nested"
		and not FileAccess.file_exists(duplicate_dst.get_file_path("new.sav")),
		"ambiguous normalized ZIP fails before changing any previous or new saves")

	var target := scope.path_join("backup.zip")
	var export_sibling := target + ".new"
	var external_stage := scope.path_join(".urgal-save-existing/payload.tmp")
	_check(_write(target, "old archive") and _write(export_sibling, "independent draft")
		and DirAccess.make_dir_recursive_absolute(external_stage.get_base_dir()) == OK
		and _write(external_stage, "existing stage"), "seed prior files outside this export")
	var before_stages := _stage_dirs(scope)
	var result := UrgalSaveArchive.export_sandbox(src, target)
	_check(result.ok and result.file_count == 2, "replace existing local ZIP with ordinary export")
	_check(FileAccess.get_file_as_string(export_sibling) == "independent draft"
		and FileAccess.get_file_as_string(external_stage) == "existing stage"
		and _stage_dirs(scope) == before_stages, "export preserves unrelated sibling and stage files")

	var blocked := scope.path_join("blocked.zip")
	var blocked_sibling := blocked + ".new"
	_check(DirAccess.make_dir_absolute(blocked) == OK and _write(blocked.path_join("keep"), "directory content")
		and _write(blocked_sibling, "independent draft"), "seed actual blocked export destination")
	result = UrgalSaveArchive.export_sandbox(src, blocked)
	_check(not result.ok and FileAccess.get_file_as_string(blocked.path_join("keep")) == "directory content"
		and FileAccess.get_file_as_string(blocked_sibling) == "independent draft"
		and _stage_dirs(scope) == before_stages, "failed export retains destination, sibling and other stage")

	nested = dst.get_game_dir().path_join("sub/settings.dat")
	var restore_sibling := nested + ".urgal-restore.tmp"
	_check(DirAccess.make_dir_recursive_absolute(nested.get_base_dir()) == OK
		and _write(nested, "old options") and _write(restore_sibling, "independent recovery work"),
		"seed existing nested save and unrelated sibling")
	result = UrgalSaveArchive.import_to_sandbox(dst, target)
	_check(result.ok and result.file_count == 2 and dst.read_bytes("a_slot.sav").get_string_from_utf8() == "source slot"
		and FileAccess.get_file_as_string(nested) == "source options", "ordinary restore replaces root and nested saves")
	_check(FileAccess.get_file_as_string(restore_sibling) == "independent recovery work"
		and _stage_dirs(nested.get_base_dir()).is_empty(), "nested restore preserves unrelated sibling and cleans owned stage")

	# Real rename refusal after a prior slot has been replaced; exercise the
	# existing rollback through the same shared commit, not a stub writer.
	_check(dst.write_bytes_atomic("a_slot.sav", "prior slot".to_utf8_buffer()) == OK
		and DirAccess.remove_absolute(nested) == OK and DirAccess.make_dir_absolute(nested) == OK
		and _write(nested.path_join("keep"), "directory content"), "block second restore entry")
	result = UrgalSaveArchive.import_to_sandbox(dst, target)
	_check(not result.ok and result.get("rolled_back", false)
		and dst.read_bytes("a_slot.sav").get_string_from_utf8() == "prior slot"
		and FileAccess.get_file_as_string(nested.path_join("keep")) == "directory content"
		and FileAccess.get_file_as_string(restore_sibling) == "independent recovery work"
		and _stage_dirs(dst.get_game_dir()).is_empty() and _stage_dirs(nested.get_base_dir()).is_empty(),
		"failed nested restore rolls back real earlier slot without clobbering sibling or directory")
	UrgalSaveArchive._remove_tree(scope)


## Windows runner withholds Delete sharing on the actual old backup before
## entering the first mode; the same file must be replaceable after release.
func _test_locked_archive(mode: String, target: String) -> void:
	var src := UrgalSaveSandbox.new()
	_check(src.configure("archive", "user://locked-archive-%d" % OS.get_process_id()) == OK
		and src.write_bytes_atomic("slot.sav", "actual new archive".to_utf8_buffer()) == OK,
		"seed ordinary archive source")
	var before := FileAccess.get_file_as_bytes(target)
	var stages := _stage_dirs(target.get_base_dir())
	var result := UrgalSaveArchive.export_sandbox(src, target)
	if mode == "locked-archive":
		_check(not before.is_empty() and not result.ok and FileAccess.get_file_as_bytes(target) == before,
			"locked existing backup remains byte-identical after refused export")
	else:
		var reader := ZIPReader.new()
		_check(result.ok and reader.open(target) == OK and reader.read_file("slot.sav").get_string_from_utf8() == "actual new archive",
			"same destination exports ordinary ZIP after releasing the file lease")
		reader.close()
	_check(_stage_dirs(target.get_base_dir()) == stages, "archive releases only its own stage")
	UrgalSaveArchive._remove_tree(src.root_dir)
	if failures == 0:
		print("PASS urgal_archive_", mode)
	quit(1 if failures else 0)


func _initialize() -> void:
	var has_methods := ClassDB.class_exists("UrgalCoreHost") 		and ClassDB.class_has_method("UrgalCoreHost", "validate_local_child") 		and ClassDB.class_has_method("UrgalCoreHost", "replace_file_same_fs")
	_check(has_methods, "native filesystem methods are missing")
	if not has_methods:
		quit(1)
		return

	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] in ["locked-archive", "unlocked-archive"]:
		_test_locked_archive(args[0], args[1].replace("\\", "/") if OS.get_name() == "Windows" else args[1])
		return
	var sandbox := ProjectSettings.globalize_path("user://local-vfs-%d" % OS.get_process_id())
	var scope := sandbox.path_join("root")
	_check(DirAccess.make_dir_recursive_absolute(scope) == OK, "create disposable root")
	var staged := scope.path_join("保存.stage")
	var target := scope.path_join("保存.sav")
	var linked := scope.path_join("contained-alias.sav")

	_check(_write(staged, "new fixture"), "write staged file")
	_check(_write(target, "old fixture"), "write old destination")
	_check(bool(ClassDB.class_call_static("UrgalCoreHost", "validate_local_child", scope, "")),
		"existing physical root")
	_check(bool(ClassDB.class_call_static("UrgalCoreHost", "validate_local_child", scope, target.get_file())),
		"existing UTF-8 child")
	_check(bool(ClassDB.class_call_static("UrgalCoreHost", "validate_local_child", scope, "later.sav")),
		"safe path to a missing child")
	_check(not bool(ClassDB.class_call_static("UrgalCoreHost", "validate_local_child", staged, "")),
		"file is not a directory root")
	if OS.get_name() == "Linux":
		var access := DirAccess.open(scope)
		var linked_ok := access != null and access.create_link(target, linked) == OK
		_check(linked_ok, "create contained link fixture")
		if linked_ok:
			_check(not bool(ClassDB.class_call_static("UrgalCoreHost", "validate_local_child", scope, linked.get_file())),
				"even a link to an ordinary in-root file is not a physical child")
			DirAccess.remove_absolute(linked)

	_check(int(ClassDB.class_call_static("UrgalCoreHost", "replace_file_same_fs",
		scope.path_join("missing.stage"), target)) != OK, "replacement declines a missing source")
	_check(FileAccess.get_file_as_string(target) == "old fixture", "failed replace preserves old bytes")
	_check(int(ClassDB.class_call_static("UrgalCoreHost", "replace_file_same_fs", staged, target)) == OK,
		"same-directory file replacement")
	_check(FileAccess.get_file_as_string(target) == "new fixture" and not FileAccess.file_exists(staged),
		"replacement publishes the staged bytes and removes the staging name")

	# Exercise the exact parent/child relationship used by SaveSandbox,
	# not just the simple sibling operation used by the native writer.
	var stage_folder := scope.path_join(".urgal-save-12-34-56-0")
	var stage_payload := stage_folder.path_join("payload.tmp")
	var sibling_folder := scope.path_join("other-profile")
	var sibling_payload := sibling_folder.path_join("payload.tmp")
	_check(DirAccess.make_dir_absolute(stage_folder) == OK and _write(stage_payload, "staged profile save"),
		"exclusive direct save stage")
	_check(DirAccess.make_dir_absolute(sibling_folder) == OK and _write(sibling_payload, "other profile"),
		"unrelated directory control")
	_check(int(ClassDB.class_call_static("UrgalCoreHost", "replace_file_same_fs", sibling_payload, target))
		== ERR_INVALID_PARAMETER and FileAccess.get_file_as_string(target) == "new fixture"
		and FileAccess.get_file_as_string(sibling_payload) == "other profile",
		"unrelated directory cannot replace the destination")
	_check(int(ClassDB.class_call_static("UrgalCoreHost", "replace_file_same_fs", stage_payload, target))
		== OK and FileAccess.get_file_as_string(target) == "staged profile save"
		and not FileAccess.file_exists(stage_payload), "actual SaveSandbox stage layout replaces an existing file")
	_check(_write(stage_payload, "new numbered slot"), "new staging payload")
	var untouched := scope.path_join("first.sav")
	_check(int(ClassDB.class_call_static("UrgalCoreHost", "replace_file_same_fs", stage_payload, untouched))
		== OK and FileAccess.get_file_as_string(untouched) == "new numbered slot",
		"actual SaveSandbox stage layout can publish a first save")
	_test_save_archive(sandbox.path_join("archive_contract"))
	DirAccess.remove_absolute(stage_payload)
	DirAccess.remove_absolute(stage_folder)
	DirAccess.remove_absolute(sibling_payload)
	DirAccess.remove_absolute(sibling_folder)
	DirAccess.remove_absolute(untouched)
	DirAccess.remove_absolute(staged)
	DirAccess.remove_absolute(target)
	DirAccess.remove_absolute(scope)
	DirAccess.remove_absolute(sandbox)
	if failures == 0:
		print("PASS urgal_native_local_files: physical scope, no links, real save staging and one-operation replacement")
	quit(1 if failures else 0)
