extends RefCounted
class_name GodotPortTestSupport

const SAVE_ROOT := "user://test_saves"
static var _issued_save_dirs: Dictionary[String, bool] = {}
static var _save_run_serial := 0


static func new_save_dir(suite_name: String) -> String:
	# Only allocate a direct child of the test root. Never adopt a directory
	# left by a different process, even when its name looks test-generated.
	var suite := suite_name.validate_filename()
	while true:
		_save_run_serial += 1
		var run_id := "%s_%d_%d_%d" % [suite, OS.get_process_id(), Time.get_ticks_usec(), _save_run_serial]
		var path := SAVE_ROOT.path_join(run_id)
		var absolute_path := ProjectSettings.globalize_path(path)
		if not _issued_save_dirs.has(path) and not FileAccess.file_exists(absolute_path) and not DirAccess.dir_exists_absolute(absolute_path):
			_issued_save_dirs[path] = true
			return path
	return ""


static func configure_player_saves(player: Variant, suite_name: String) -> String:
	var test_dir := new_save_dir(suite_name)
	player.save_dir_override = test_dir
	return test_dir


static func resolve_game_dir(args: PackedStringArray) -> String:
	var game_dir := ""
	for argument in args:
		if not argument.begins_with("--"):
			game_dir = argument
			break
	if game_dir.is_empty():
		game_dir = OS.get_environment("YOSUGA_GAME_DIR")
	if game_dir.is_empty():
		game_dir = ProjectSettings.globalize_path("res://assets")
	if game_dir.ends_with(".csx"):
		game_dir = game_dir.get_base_dir()
		if game_dir.get_file() == "system":
			game_dir = game_dir.get_base_dir()
	return game_dir.simplify_path() if _has_game_files(game_dir) else ""


static func _has_game_files(game_dir: String) -> bool:
	return (
		not game_dir.is_empty()
		and FileAccess.file_exists(game_dir.path_join("system/yosuga.csx"))
		and FileAccess.file_exists(game_dir.path_join("data1.noa"))
	)


static func uses_isolated_saves(host: Variant, test_dir: String) -> bool:
	return host != null and host.save_dir == test_dir and test_dir.begins_with(SAVE_ROOT + "/")


static func can_remove_test_saves(test_dir: String) -> bool:
	# Validate the original string before any path resolution. In particular,
	# globalize_path("") can resolve to the current project's root.
	if not test_dir.begins_with(SAVE_ROOT + "/") or not _issued_save_dirs.has(test_dir):
		return false
	var leaf := test_dir.trim_prefix(SAVE_ROOT + "/")
	return not leaf.is_empty() and leaf not in [".", ".."] and leaf.is_valid_filename()


static func remove_test_saves(test_dir: String) -> bool:
	if not can_remove_test_saves(test_dir):
		return false
	var root_path := ProjectSettings.globalize_path(SAVE_ROOT)
	var user_dir := DirAccess.open(root_path.get_base_dir())
	if user_dir == null or user_dir.is_link(root_path):
		return false
	var save_root := DirAccess.open(root_path)
	var leaf := test_dir.get_file()
	var absolute_path := root_path.path_join(leaf)
	if save_root == null:
		if DirAccess.dir_exists_absolute(root_path) or FileAccess.file_exists(root_path):
			return false
		_issued_save_dirs.erase(test_dir)
		return true
	if save_root.is_link(absolute_path) or FileAccess.file_exists(absolute_path):
		return false
	if not DirAccess.dir_exists_absolute(absolute_path):
		_issued_save_dirs.erase(test_dir)
		return true
	if not _remove_owned_subtree(save_root, leaf):
		return false
	_issued_save_dirs.erase(test_dir)
	return true


# Walk only real subdirectories reached from an already checked parent.
# Symlinks are never followed; retaining an unexpected link is safer than
# trying to clean the rest of that run.
static func _remove_owned_subtree(parent: DirAccess, leaf: String) -> bool:
	if leaf.is_empty() or leaf in [".", ".."] or not leaf.is_valid_filename():
		return false
	var path := parent.get_current_dir().path_join(leaf)
	if parent.is_link(path):
		return false
	var directory := DirAccess.open(path)
	if directory == null:
		return false
	directory.include_hidden = true
	for child_dir in directory.get_directories():
		if not _remove_owned_subtree(directory, child_dir):
			return false
	for file_name in directory.get_files():
		var file_path := path.path_join(file_name)
		if directory.is_link(file_path) or directory.remove(file_path) != OK:
			return false
	return not parent.is_link(path) and parent.remove(path) == OK
