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


func _initialize() -> void:
	var has_methods := ClassDB.class_exists("UrgalCoreHost") 		and ClassDB.class_has_method("UrgalCoreHost", "validate_local_child") 		and ClassDB.class_has_method("UrgalCoreHost", "replace_file_same_fs")
	_check(has_methods, "native filesystem methods are missing")
	if not has_methods:
		quit(1)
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
