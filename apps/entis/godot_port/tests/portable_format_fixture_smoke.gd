extends SceneTree

const NoaArchiveReader = preload("res://scripts/noa_archive.gd")
const CsxBytecodeReader = preload("res://scripts/csx_bytecode.gd")
const CgThumbnailCache = preload("res://scripts/cg_thumbnail_cache.gd")

const NOA_BENCH_READS := 60000
const NOA_BENCH_MAX_ENTRY := 16 * 1024

var fixture_dir := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	fixture_dir = "user://test_fixtures/portable_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var absolute_dir := ProjectSettings.globalize_path(fixture_dir)
	var mkdir_error := DirAccess.make_dir_recursive_absolute(absolute_dir)
	if mkdir_error != OK:
		_fail("Unable to create isolated fixture directory: %s" % error_string(mkdir_error))
		return

	for arg in OS.get_cmdline_user_args():
		if arg == "--noa-benchmark" or arg.begins_with("--noa-benchmark="):
			_run_noa_benchmark(absolute_dir, "" if arg == "--noa-benchmark" else arg.trim_prefix("--noa-benchmark="))
			return

	if not _check_empty_noa_fixture(absolute_dir):
		return
	if not _check_cp932_noa_names():
		return
	if not _check_noa_rejections(absolute_dir):
		return
	if not _check_noa_payload_reads(absolute_dir):
		return
	if not _check_bytecode_bounds():
		return
	if not _check_thumbnail_cache_budget():
		return

	_remove_fixture_dir()
	print("PASS Portable NOA and CSX bytecode fixture smoke test")
	quit(0)


func _check_empty_noa_fixture(absolute_dir: String) -> bool:
	var path := absolute_dir.path_join("empty.noa")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_fail("Unable to create NOA fixture")
		return false
	file.store_buffer(PackedByteArray([0x45, 0x6e, 0x74, 0x69, 0x73, 0x1a, 0x00, 0x00]))
	file.store_32(0x02000400)
	file.store_32(0)
	file.store_buffer("ERISA-Archive file".to_ascii_buffer())
	file.resize(0x40)
	file.close()

	var reader = NoaArchiveReader.new()
	var result: Dictionary = reader.inspect(path)
	if not result.get("ok", false) or result.get("entry_count", -1) != 0:
		_fail("Generated empty NOA header should parse: %s" % result.get("error", "unexpected result"))
		return false
	print("  Generated 64-byte empty NOA header accepted")
	return true


func _check_noa_rejections(absolute_dir: String) -> bool:
	var short_path := absolute_dir.path_join("short.noa")
	var short_file := FileAccess.open(short_path, FileAccess.WRITE)
	short_file.store_buffer(PackedByteArray([0x45, 0x6e, 0x74, 0x69]))
	short_file.close()
	var reader = NoaArchiveReader.new()
	var short_result: Dictionary = reader.inspect(short_path)
	if short_result.get("ok", true) or str(short_result.get("error", "")).is_empty():
		_fail("A truncated NOA header must be rejected with an error")
		return false

	var bad_path := absolute_dir.path_join("bad_header.noa")
	var bad_file := FileAccess.open(bad_path, FileAccess.WRITE)
	bad_file.store_buffer(PackedByteArray())
	bad_file.resize(0x40)
	bad_file.close()
	var bad_result: Dictionary = reader.inspect(bad_path)
	if bad_result.get("ok", true) or str(bad_result.get("error", "")).is_empty():
		_fail("A wrong NOA marker must be rejected with an error")
		return false
	print("  Truncated and invalid NOA headers rejected")
	return true


func _check_cp932_noa_names() -> bool:
	var reader = NoaArchiveReader.new()
	var japanese_name := reader._decode_entry_name(PackedByteArray([0x93, 0xFA, 0x96, 0x7B, 0x8C, 0xEA]))
	if japanese_name != "日本語":
		_fail("NOA entry names must decode valid CP932 bytes (got '%s')" % japanese_name)
		return false
	var invalid_name := reader._decode_entry_name(PackedByteArray([0x81]))
	if not invalid_name.begins_with("[Invalid CP932:"):
		_fail("NOA entry names must retain a diagnostic placeholder for malformed CP932")
		return false
	print("  Japanese NOA names decode from CP932; malformed names remain diagnosable")
	return true


func _check_noa_payload_reads(absolute_dir: String) -> bool:
	var path := absolute_dir.path_join("payload.noa")
	var payload := "PAYLOADpadding".to_ascii_buffer()
	var expected := "PAYLOAD".to_ascii_buffer()
	if not _write_payload_noa(path, payload, 7, payload.size()):
		_fail("Unable to create NOA payload fixture")
		return false
	var reader := NoaArchiveReader.new()
	if not reader.inspect(path).get("ok", false):
		_fail("NOA payload fixture index should parse")
		return false
	var header: Dictionary = reader.read_payload_header(0)
	if not header.get("ok", false) or not header.get("matches_filedata", false) or header.get("stored_size", -1) != payload.size():
		_fail("NOA payload header should expose the on-disk size and marker")
		return false
	if reader.read_entry(0, expected.size()).get("data", PackedByteArray()) != expected:
		_fail("Uncompressed NOA read must return declared bytes, not stored padding")
		return false
	var stored := reader.read_stored_entry(0, expected.size(), payload.size())
	if not stored.get("ok", false) or stored.get("data") != expected or stored.get("encoding") != 0 or stored.get("unpacked_size") != 7:
		_fail("Worker-facing stored payload must retain bounds and exclude uncompressed padding")
		return false
	if not _read_error_contains(reader.read_stored_entry(0, expected.size(), payload.size() - 1), "存储大小超出读取上限"):
		return false
	if not _read_error_contains(reader.read_entry(0, expected.size() - 1), "超出读取上限"):
		return false
	if not _read_error_contains(reader.read_entry(1), "索引超出范围"):
		return false

	# Reads do not hold an archive open between calls. Replacing a same-sized
	# archive with matching index layout must read from the new file.
	var replacement := absolute_dir.path_join("replacement.noa")
	if not _write_payload_noa(replacement, "REPLACEpadding".to_ascii_buffer(), 7, payload.size()) or DirAccess.rename_absolute(replacement, path) != OK:
		_fail("Unable to atomically replace NOA payload fixture")
		return false
	if reader.read_entry(0).get("data", PackedByteArray()) != "REPLACE".to_ascii_buffer():
		_fail("NOA read must see the replacement, not a cached file handle")
		return false

	if not _write_payload_noa(path, payload, 7, payload.size(), "badmagic"):
		_fail("Unable to write NOA marker mismatch fixture")
		return false
	header = reader.read_payload_header(0)
	if not header.get("ok", false) or header.get("matches_filedata", true):
		_fail("Header inspection must still report an unrecognized marker")
		return false
	if not _read_error_contains(reader.read_entry(0), "缺少 filedata"):
		return false

	if not _write_payload_noa(path, payload, 7, payload.size() + 1):
		_fail("Unable to write overlong NOA payload fixture")
		return false
	if not _read_error_contains(reader.read_entry(0), "长度超出归档范围"):
		return false
	if not _read_error_contains(reader.read_payload_header(0), "长度超出归档范围"):
		return false

	if not _write_payload_noa(path, payload, 7, 6):
		_fail("Unable to write undersized NOA payload fixture")
		return false
	if not _read_error_contains(reader.read_entry(0), "声明的长度短"):
		return false

	if not _write_payload_noa(path, payload.slice(0, payload.size() - 1), 7, payload.size() - 1):
		_fail("Unable to write resized NOA archive fixture")
		return false
	if not _read_error_contains(reader.read_entry(0), "归档大小已变化"):
		return false
	if DirAccess.remove_absolute(path) != OK:
		_fail("Unable to remove NOA payload fixture")
		return false
	if not _read_error_contains(reader.read_entry(0), "无法重新打开"):
		return false
	print("  NOA reads preserve header, payload, bounds, and file lifetime contracts")
	return true


func _read_error_contains(result: Dictionary, expected: String) -> bool:
	if result.get("ok", true) or not str(result.get("error", "")).contains(expected):
		_fail("Expected NOA error containing '%s', got %s" % [expected, result])
		return false
	return true


func _write_payload_noa(path: String, payload: PackedByteArray, unpacked_size: int, stored_size: int, magic: String = "filedata") -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(PackedByteArray([0x45, 0x6e, 0x74, 0x69, 0x73, 0x1a, 0x00, 0x00]))
	file.store_32(0x02000400)
	file.store_32(0)
	file.store_buffer("ERISA-Archive file".to_ascii_buffer())
	if file.resize(0x40) != OK:
		return false
	file.seek(0x40)
	var entry_name := "entry.bin".to_ascii_buffer()
	var directory_size := 4 + 40 + entry_name.size()
	file.store_buffer("DirEntry".to_ascii_buffer())
	file.store_64(directory_size)
	file.store_32(1)
	file.store_64(unpacked_size)
	file.store_32(0) # Regular file
	file.store_32(0) # Uncompressed
	file.store_64(16 + directory_size) # Offset from the DirEntry section
	file.store_64(0) # Timestamp/reserved
	file.store_32(0) # Extra field size
	file.store_32(entry_name.size())
	file.store_buffer(entry_name)
	file.store_buffer(magic.to_ascii_buffer())
	file.store_64(stored_size)
	file.store_buffer(payload)
	var result := file.get_error() == OK
	file.close()
	return result


func _check_bytecode_bounds() -> bool:
	var decoder = CsxBytecodeReader.new()
	var truncated: Dictionary = decoder.decode(PackedByteArray([9]), 0, 1)
	if truncated.get("ok", true) or str(truncated.get("error", "")).is_empty():
		_fail("A return opcode truncated before its operand must fail structurally")
		return false
	var valid: Dictionary = decoder.decode(PackedByteArray([9, 0]), 0, 1)
	if not valid.get("ok", false) or valid.get("instructions", []).size() != 1:
		_fail("A minimal valid return instruction should decode")
		return false
	print("  Truncated opcode rejected and minimal return instruction decoded")
	return true


func _check_thumbnail_cache_budget() -> bool:
	var cache = CgThumbnailCache.new()
	var source := Image.create(1200, 600, false, Image.FORMAT_RGBA8)
	source.fill(Color(0.25, 0.5, 0.75, 1.0))
	var texture: Texture2D = cache.cache_image("oldest", source)
	if texture == null or texture.get_width() > CgThumbnailCache.MAX_DIMENSION or texture.get_height() > CgThumbnailCache.MAX_DIMENSION:
		_fail("Large CG source must be resized to the thumbnail dimension limit")
		return false
	for index in range(50):
		cache.cache_image("image_%d" % index, source)
	if cache.cached_bytes() > CgThumbnailCache.MAX_BYTES:
		_fail("Thumbnail cache must remain within its byte budget")
		return false
	if cache.get_texture("oldest") != null:
		_fail("Thumbnail cache must evict least-recently-used entries over budget")
		return false
	cache.clear()
	if cache.cached_bytes() != 0:
		_fail("Clearing thumbnail cache must release its accounting budget")
		return false
	print("  Large CG thumbnail resized; LRU cache stayed within budget")
	return true


# Optional I/O benchmark; excluded from default CI. Use the same Godot binary
# and archive against the baseline and candidate. Timings exclude inspection.
# godot --headless --path godot_port --script res://tests/portable_format_fixture_smoke.gd -- --noa-benchmark[=/path/to/readonly.noa]
func _run_noa_benchmark(absolute_dir: String, archive_path: String) -> void:
	var profile := "read-only archive"
	if archive_path.is_empty():
		profile = "synthetic 512-byte entry"
		archive_path = absolute_dir.path_join("benchmark.noa")
		var payload := PackedByteArray()
		payload.resize(512)
		payload.fill(0x37)
		if not _write_payload_noa(archive_path, payload, payload.size(), payload.size()):
			_fail("Unable to write synthetic NOA benchmark fixture")
			return
	var reader := NoaArchiveReader.new()
	var inspected: Dictionary = reader.inspect(archive_path)
	if not inspected.get("ok", false):
		_fail("Unable to inspect NOA benchmark archive: %s" % inspected.get("error", "unknown"))
		return

	# Exclude decompression and large payloads: isolate warm small-entry I/O.
	var indices: Array[int] = []
	var lengths: Array[int] = []
	for entry_index in range(reader.entries.size()):
		var entry: Dictionary = reader.entries[entry_index]
		var size := int(entry.get("unpacked_size", -1))
		if entry.get("kind") == "file" and entry.get("encoding_flags", -1) == 0 and size > 0 and size <= NOA_BENCH_MAX_ENTRY:
			indices.append(entry_index)
			lengths.append(size)
			if indices.size() == 32:
				break
	if indices.is_empty():
		_fail("Expected an uncompressed file entry not exceeding %d bytes" % NOA_BENCH_MAX_ENTRY)
		return
	var expected := PackedByteArray()
	for slot in range(indices.size()):
		var data: PackedByteArray = reader.read_entry(indices[slot]).get("data", PackedByteArray())
		if data.size() != lengths[slot]:
			_fail("NOA benchmark warm-up read failed")
			return
		expected.append(data[0])

	var bytes_read := 0
	var start_usec := Time.get_ticks_usec()
	for index in range(NOA_BENCH_READS):
		var slot := index % indices.size()
		var result: Dictionary = reader.read_entry(indices[slot])
		var data: PackedByteArray = result.get("data", PackedByteArray())
		if not result.get("ok", false) or data.size() != lengths[slot] or data[0] != expected[slot]:
			_fail("NOA benchmark read failed")
			return
		bytes_read += data.size()
	var elapsed_usec := Time.get_ticks_usec() - start_usec
	print("PASS NOA benchmark [%s] entries=%d reads=%d bytes=%d elapsed_us=%d" % [profile, indices.size(), NOA_BENCH_READS, bytes_read, elapsed_usec])
	_remove_fixture_dir()
	quit(0)


func _remove_fixture_dir() -> void:
	var absolute_dir := ProjectSettings.globalize_path(fixture_dir)
	var directory := DirAccess.open(absolute_dir)
	if directory != null:
		for file_name in directory.get_files():
			DirAccess.remove_absolute(absolute_dir.path_join(file_name))
	DirAccess.remove_absolute(absolute_dir)


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	_remove_fixture_dir()
	quit(1)
