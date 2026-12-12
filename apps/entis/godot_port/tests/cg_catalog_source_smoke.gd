extends SceneTree

# Archive identity must remain stable for the native CSX CG resource path.
const Host = preload("res://scripts/csx_host.gd")

var fixture_dir := ""
var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	fixture_dir = "user://test_fixtures/cg_sources_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var absolute_dir := ProjectSettings.globalize_path(fixture_dir)
	var expected_data1_archive := absolute_dir.path_join("data1.noa").simplify_path()
	var expected_data2_archive := absolute_dir.path_join("data2.noa").simplify_path()
	var mkdir_error := DirAccess.make_dir_recursive_absolute(absolute_dir)
	if mkdir_error != OK:
		_fail("Unable to create isolated CG source fixtures: %s" % error_string(mkdir_error))
		return

	if not _write_archive(absolute_dir.path_join("data1.noa"), ["EA01.eri"]):
		_fail("Unable to create data1.noa fixture")
		return
	if not _write_archive(absolute_dir.path_join("data2.noa"), ["EA01.eri"]):
		_fail("Unable to create data2.noa fixture")
		return

	var host := Host.new(absolute_dir)
	var data1 = host.get_or_open_archive("data1.noa")
	var data2 = host.get_or_open_archive("data2.noa")
	_check(data1 != null and data1.entries.size() == 1, "data1 fixture should expose one indexed CG entry")
	_check(data2 != null and data2.entries.size() == 1, "data2 fixture should expose one indexed CG entry")
	var first := host.find_vfs_entry("EA01.eri", "data1.noa")
	var second := host.find_vfs_entry("EA01.eri", "data2.noa")
	_check(str(first.get("archive", "")) == expected_data1_archive, "data1 hint must resolve its own CG")
	_check(str(second.get("archive", "")) == expected_data2_archive, "data2 hint must resolve its own CG")
	_check(int(first.get("index", -1)) == 0 and int(second.get("index", -1)) == 0, "Both sources should expose their real archive entry indices")

	_finish()


func _write_archive(path: String, entry_names: Array[String]) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(PackedByteArray([0x45, 0x6e, 0x74, 0x69, 0x73, 0x1a, 0x00, 0x00]))
	file.store_32(0x02000400)
	file.store_32(0)
	var marker := "ERISA-Archive file".to_ascii_buffer()
	file.store_buffer(marker)
	for _index in range(40 - marker.size()):
		file.store_8(0)
	for _padding in range(8):
		file.store_8(0)
	file.store_buffer("DirEntry".to_ascii_buffer())
	var section_size := 4
	for entry_name in entry_names:
		section_size += 40 + entry_name.to_utf8_buffer().size()
	file.store_64(section_size)
	file.store_32(entry_names.size())
	for entry_name in entry_names:
		var name_bytes := entry_name.to_utf8_buffer()
		file.store_64(0)
		file.store_32(0)
		file.store_32(0)
		file.store_64(0)
		for _reserved in range(8):
			file.store_8(0)
		file.store_32(0)
		file.store_32(name_bytes.size())
		file.store_buffer(name_bytes)
	var ok := file.get_error() == OK
	file.close()
	return ok


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func _fail(message: String) -> void:
	failures.append(message)
	_finish()


func _finish() -> void:
	_remove_fixture_dir()
	if failures.is_empty():
		print("PASS authored CG resource lookup preserves duplicate-name archive identity")
		quit(0)
	else:
		for failure in failures:
			printerr("FAIL ", failure)
		quit(1)


func _remove_fixture_dir() -> void:
	if fixture_dir.is_empty():
		return
	var absolute_dir := ProjectSettings.globalize_path(fixture_dir)
	var directory := DirAccess.open(absolute_dir)
	if directory != null:
		for file_name in directory.get_files():
			DirAccess.remove_absolute(absolute_dir.path_join(file_name))
	DirAccess.remove_absolute(absolute_dir)
