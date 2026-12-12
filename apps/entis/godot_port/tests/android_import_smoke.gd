extends "res://tests/smoke_test_base.gd"

const Selection = preload("res://scripts/android_game_import.gd")
const SourcePath = preload("res://scripts/game_resource_path.gd")
const ImportScreen = preload("res://scripts/android_import_screen.gd")
const ArchiveVfs = preload("res://scripts/archive_vfs.gd")
const Support = preload("res://tests/test_support.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var scratch := Support.new_save_dir("android_direct_source")
	expect(DirAccess.make_dir_recursive_absolute(scratch) == OK, "Create isolated configuration directory")
	var source := scratch.path_join("original")
	var state := scratch.path_join("source.cfg")
	var tree := "content://com.android.externalstorage.documents/tree/primary%3AGames%2FEntis"
	var other := "content://com.android.externalstorage.documents/tree/primary%3AGames%2FAnother"
	expect(SourcePath.is_tree(tree) and not SourcePath.is_tree("content://p/document/17")
		and not SourcePath.is_tree(tree + "#folder/file") and not SourcePath.is_tree(tree + "?other"),
		"Only an entire SAF tree URI may be saved as the game root")
	expect(SourcePath.child(tree, "system/yosuga.csx") == tree + "#system/yosuga.csx" and SourcePath.canonical(tree) == tree,
		"URI path delimiters and provider ID spelling stay intact")
	expect(SourcePath.child(tree, "folder\\%中文#?.noa") == tree + "#folder/%25%E4%B8%AD%E6%96%87%23%3F.noa",
		"Relative member names use fragment escaping without altering the directory URI")
	for invalid: String in ["../private", "system/../escape", "/other", "user://saves", "system//frame.noa", ""]:
		expect(SourcePath.child(tree, invalid).is_empty(), "SAF path must be relative and within the selected folder")
	expect(SourcePath.child(source, "system/yosuga.csx") == source.path_join("system/yosuga.csx"),
		"Desktop path syntax stays unchanged")
	var archive := ArchiveVfs.new()
	expect(archive._archive_matches_hint(tree + "#data1.noa", "DATA1.NOA")
		and archive._archive_matches_hint(tree + "#system/frame.noa", "system/frame.noa")
		and not archive._archive_matches_hint(tree + "#data1.noa", other + "#data1.noa")
		and not archive._archive_matches_hint(tree + "#data1.noa", "voice.noa"),
		"Archive lookup compares a SAF member basename without aliasing physical URI identities")

	expect(Selection.selected_root(state).is_empty(), "No stored configuration means ask for a source")
	expect(Selection.store_root(tree, state) and Selection.selected_root(state) == tree,
		"Remember only the complete URI and read it back")
	expect(not Selection.store_root(tree + "#file", state) and Selection.selected_root(state) == tree,
		"Invalid replacement cannot overwrite the remembered directory")
	expect(Selection.store_root(other, state) and Selection.selected_root(state) == other,
		"Changing directory replaces only the preference")

	for relative: String in Selection.REQUIRED:
		expect(_fixture(source.path_join(relative), relative.get_extension() == "csx"), "Generated local fixture")
	var witness := source.path_join("data1.noa")
	var before := FileAccess.get_sha256(witness)
	expect(Selection.is_usable_root(source), "Validation opens original fixture headers in place")
	expect(FileAccess.get_sha256(witness) == before and not DirAccess.dir_exists_absolute(scratch.path_join("entis-import")),
		"Validation neither rewrites individual files nor creates a private archive copy")
	# The picker must not accept root headers while the runtime will open a
	# different, malformed system/ archive before its root counterpart.
	for name: String in ["data1.noa", "data2.noa", "sound.noa", "voice.noa"]:
		var shadow := source.path_join("system/" + name)
		expect(_fixture(shadow, true), "Place a non-archive header over a required archive")
		expect(archive.mount(source, name) == null and archive.last_error.contains("system/" + name),
			"Runtime chooses the system archive before the root")
		expect(Selection.validate_root(source).contains("system/" + name),
			"Reject malformed preferred archive before accepting the directory: " + name)
		expect(_fixture(shadow, false) and Selection.is_usable_root(source),
			"A valid preferred archive remains usable")
		var mounted := archive.mount(source, name)
		expect(mounted != null and mounted.archive_path == shadow, "Mount the validated archive")
		archive.clear()
		expect(DirAccess.remove_absolute(shadow) == OK, "Remove only the generated shadow")
	var frame := source.path_join("system/frame.noa")
	var flat_frame := source.path_join("frame.noa")
	expect(DirAccess.rename_absolute(frame, flat_frame) == OK and Selection.is_usable_root(source),
		"Missing system archive still permits the supported root fallback")
	expect(_fixture(source.path_join("system/data2.noa"), false), "Generate valid secondary data2 archive")
	expect(DirAccess.remove_absolute(source.path_join("data2.noa")) == OK
		and Selection.validate_root(source).contains("data2.noa"), "A partial directory is not launched")

	var screen := ImportScreen.new()
	root.add_child(screen)
	screen._directory_selected(false, PackedStringArray(), 0)
	expect(screen._choose.visible and screen._status.text.is_empty(), "Picker cancellation leaves the setup usable")
	screen._directory_selected(true, PackedStringArray(["content://provider/document/not-a-folder"]), 0)
	expect(not screen._status.text.is_empty(), "An individual document is not treated as a game directory")
	screen.queue_free()
	expect(Support.remove_test_saves(scratch), "Safe test cleanup under dedicated test save root")
	finish_success("PASS android_import: SAF path containment, metadata replacement, read-only validation and retry")


func _fixture(path: String, csx: bool) -> bool:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var header := PackedByteArray()
	file.store_buffer(Selection.ENTIS_SIGNATURE.hex_decode())
	file.store_32(0xffffffff if csx else 0x02000400)
	file.store_32(0)
	file.store_buffer(("Cotopha Image file" if csx else "ERISA-Archive file").to_ascii_buffer())
	header.resize(64 - file.get_position()) # Empty NOA: no partial section after its header.
	file.store_buffer(header)
	file.close()
	return true
