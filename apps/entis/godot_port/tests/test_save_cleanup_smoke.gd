extends SceneTree

const TestSupport = preload("res://tests/test_support.gd")
var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var owned := TestSupport.new_save_dir("cleanup_guard")
	var other := TestSupport.new_save_dir("cleanup_outside_target")
	var other_file := other.path_join("keep.bin")
	var save_root := TestSupport.SAVE_ROOT
	_write(other_file)
	var owned_file := owned.path_join("nested/.keep_until_cleanup")
	_write(owned_file)
	var unclaimed := save_root.path_join("unclaimed_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var unclaimed_file := unclaimed.path_join("keep.bin")
	_write(unclaimed_file)
	var rejected := [
		"", " ", "res://", ProjectSettings.globalize_path("res://"), "user://", save_root, save_root + "/",
		save_root + "/../", owned + "/../" + other.get_file(), owned + "/", owned.path_join("nested"),
		ProjectSettings.globalize_path(owned), unclaimed,
	]
	for path: String in rejected:
		if TestSupport.can_remove_test_saves(path):
			_check(false, "The guard authorized a forbidden path")
			continue
		_check(not TestSupport.remove_test_saves(path), "Unowned or aliased cleanup must refuse")
	_check(FileAccess.file_exists(owned_file) and FileAccess.file_exists(other_file) and FileAccess.file_exists(unclaimed_file), "Refusals must preserve every sentinel")
	if OS.get_name() == "Linux":
		var directory := DirAccess.open(ProjectSettings.globalize_path(owned))
		var linked := owned.path_join("linked-neighbor")
		var save_directory := DirAccess.open(ProjectSettings.globalize_path(save_root))
		var alias_dir := TestSupport.new_save_dir("cleanup_root_link")
		_check(save_directory.create_link(ProjectSettings.globalize_path(other), ProjectSettings.globalize_path(alias_dir)) == OK,
			"Create top-level linked fixture")
		_check(not TestSupport.remove_test_saves(alias_dir) and FileAccess.file_exists(other_file), "Refuse a symlink in place of the allocated root")
		_check(save_directory.remove(ProjectSettings.globalize_path(alias_dir)) == OK, "Unlink top-level fixture without touching target")
		_check(directory.create_link(ProjectSettings.globalize_path(other), ProjectSettings.globalize_path(linked)) == OK,
			"Create nested link fixture")
		_check(not TestSupport.remove_test_saves(owned) and FileAccess.file_exists(other_file),
			"Nested linked target must survive the cleanup attempt")
		_check(directory.remove(ProjectSettings.globalize_path(linked)) == OK, "Unlink nested fixture without touching target")
		_check(TestSupport.remove_test_saves(alias_dir), "Missing allocated directory is harmless")
	_check(TestSupport.remove_test_saves(owned) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(owned)), "Remove allocated files and nested directories")
	_check(not TestSupport.remove_test_saves(owned), "A consumed cleanup grant cannot be reused")
	_check(FileAccess.file_exists(other_file) and FileAccess.file_exists(unclaimed_file), "Authorized cleanup must not touch adjacent directories")
	_check(TestSupport.remove_test_saves(other), "Control fixture cleanup succeeds")
	# Unclaimed fixture is for this test only; remove its known single file
	# without giving the shared helper a new deletion grant.
	var unclaimed_dir := DirAccess.open(ProjectSettings.globalize_path(unclaimed))
	if unclaimed_dir != null:
		unclaimed_dir.remove(ProjectSettings.globalize_path(unclaimed_file))
		DirAccess.open(ProjectSettings.globalize_path(save_root)).remove(ProjectSettings.globalize_path(unclaimed))
	for failure in failures:
		printerr("FAIL ", failure)
	if failures.is_empty():
		print("PASS test save cleanup refuses unissued, empty, aliased and linked paths")
	quit(0 if failures.is_empty() else 1)


func _write(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	_check(file != null, "Write isolated sentinel")
	if file != null:
		file.store_8(42)
		file.close()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
