extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const TestSupport = preload("res://tests/test_support.gd")
var _save_dir := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_save_dir = TestSupport.new_save_dir("thumbnail_bounds")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_save_dir))
	var host = Host.new("")
	host.save_dir = _save_dir
	var png := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	png.fill(Color(0.2, 0.4, 0.8, 1.0))
	var valid_png := png.save_png_to_buffer()
	var manifest_path: String = host.get_save_path("QSave.dat")
	var manifest := {
		"__yzk_save_document__": true,
		"thumbnail_file": "legacy_preview.png"
	}
	if not _write_bytes(_save_dir.path_join("legacy_preview.png"), valid_png):
		_fail("Could not write valid PNG fixture")
		return
	if not _write_text(manifest_path, JSON.stringify(manifest)):
		_fail("Could not write legacy save manifest")
		return
	if not host.is_thumbnail_current("QSave.dat"):
		_fail("Legacy thumbnail without a hash must still pass bounded PNG validation")
		return
	var loaded: Dictionary = host.load_thumbnail_image("QSave.dat")
	if not loaded.get("ok", false) or (loaded.get("image") as Image).get_size() != Vector2i(2, 2):
		_fail("Valid legacy PNG must decode after header and file-size checks")
		return

	var idat_offset := _find_chunk(valid_png, "IDAT")
	if idat_offset < 0:
		_fail("Valid Godot PNG did not contain IDAT")
		return
	var bad_crc := valid_png.duplicate()
	var idat_crc := idat_offset + 8 + _read_u32_be(valid_png, idat_offset)
	bad_crc[idat_crc] ^= 1
	var bad_length := valid_png.duplicate()
	for index in range(idat_offset, idat_offset + 4):
		bad_length[index] = 255
	var no_idat := valid_png.slice(0, idat_offset)
	no_idat.append_array(valid_png.slice(valid_png.size() - 12))
	var trailing_bytes := valid_png.duplicate()
	trailing_bytes.append(0)
	var cases := {
		"truncated signature": valid_png.slice(0, 7),
		"incomplete IHDR": valid_png.slice(0, 24),
		"truncated IEND": valid_png.slice(0, valid_png.size() - 1),
		"missing IEND": valid_png.slice(0, valid_png.size() - 12),
		"data after IEND": trailing_bytes,
		"missing IDAT": no_idat,
		"out-of-file chunk length": bad_length,
		"corrupt IDAT CRC": bad_crc,
	}
	var invalid_path := _save_dir.path_join("invalid_preview.png")
	for label in cases:
		manifest["thumbnail_file"] = "invalid_preview.png"
		manifest.erase("thumbnail_sha256")
		if not _write_bytes(invalid_path, cases[label]) or not _write_text(manifest_path, JSON.stringify(manifest)):
			_fail("Could not write malformed PNG fixture: %s" % label)
			return
		if host.is_thumbnail_current("QSave.dat") or host.load_thumbnail_image("QSave.dat").get("ok", false):
			_fail("Malformed legacy thumbnail was accepted: %s" % label)
			return
		manifest["thumbnail_sha256"] = FileAccess.get_sha256(invalid_path)
		if not _write_text(manifest_path, JSON.stringify(manifest)):
			_fail("Could not write matching digest for malformed PNG")
			return
		if host.is_thumbnail_current("QSave.dat") or host.load_thumbnail_image("QSave.dat").get("ok", false):
			_fail("Matching digest was mistaken for PNG validity: %s" % label)
			return

	manifest["thumbnail_file"] = "legacy_preview.png"
	manifest["thumbnail_sha256"] = FileAccess.get_sha256(_save_dir.path_join("legacy_preview.png"))
	if not _write_text(manifest_path, JSON.stringify(manifest)) or not host.is_thumbnail_current("QSave.dat"):
		_fail("Valid PNG with a matching manifest hash must be accepted")
		return
	loaded = host.load_thumbnail_image("QSave.dat")
	if not loaded.get("ok", false) or not (loaded["image"] as Image).get_pixel(0, 0).is_equal_approx(png.get_pixel(0, 0)):
		_fail("Valid PNG must preserve its decoded pixel")
		return
	manifest["thumbnail_sha256"] = "not-the-hash"
	if not _write_text(manifest_path, JSON.stringify(manifest)) or host.is_thumbnail_current("QSave.dat") or host.load_thumbnail_image("QSave.dat").get("ok", false):
		_fail("A structurally valid PNG with a mismatched digest must be rejected")
		return
	manifest.erase("thumbnail_sha256")

	# Exercise the inclusive pixel cap with a legitimate compact PNG.
	var boundary_size := Vector2i(Host.MAX_THUMBNAIL_DIMENSION, 1024)
	var boundary_png := Image.create(boundary_size.x, boundary_size.y, false, Image.FORMAT_RGBA8)
	boundary_png.fill(Color(0.125, 0.25, 0.5, 1.0))
	var boundary_bytes := boundary_png.save_png_to_buffer()
	boundary_png = null
	manifest["thumbnail_file"] = "pixel_boundary.png"
	if not _write_bytes(_save_dir.path_join("pixel_boundary.png"), boundary_bytes) or not _write_text(manifest_path, JSON.stringify(manifest)):
		_fail("Could not write the valid maximum-pixel fixture")
		return
	loaded = host.load_thumbnail_image("QSave.dat")
	if not loaded.get("ok", false) or (loaded["image"] as Image).get_size() != boundary_size:
		_fail("Valid PNG at the inclusive pixel cap must load")
		return
	loaded.clear()

	manifest["thumbnail_file"] = "bomb.png"
	if not _write_bytes(_save_dir.path_join("bomb.png"), _png_header(100000, 100000)):
		_fail("Could not write PNG bomb header fixture")
		return
	if not _write_text(manifest_path, JSON.stringify(manifest)):
		_fail("Could not update legacy save manifest")
		return
	if host.is_thumbnail_current("QSave.dat"):
		_fail("A PNG declaring dimensions above the cap must not be accepted as current")
		return
	if host.load_thumbnail_image("QSave.dat").get("ok", false):
		_fail("A PNG bomb header must be rejected before image decoding")
		return

	manifest["thumbnail_sha256"] = "not-the-hash"
	if not _write_text(manifest_path, JSON.stringify(manifest)):
		_fail("Could not update hashed save manifest")
		return
	if host.is_thumbnail_current("QSave.dat") or host.load_thumbnail_image("QSave.dat").get("ok", false):
		_fail("A hashed thumbnail must still satisfy bounded PNG and digest checks")
		return

	TestSupport.remove_test_saves(_save_dir)
	host.shutdown_runtime()
	print("PASS thumbnail framing, decode integrity, pixel budget and manifest checks")
	quit(0)


func _read_u32_be(bytes: PackedByteArray, offset: int) -> int:
	return (int(bytes[offset]) << 24) | (int(bytes[offset + 1]) << 16) | (int(bytes[offset + 2]) << 8) | int(bytes[offset + 3])


func _find_chunk(bytes: PackedByteArray, chunk_type: String) -> int:
	var offset := 8
	while offset <= bytes.size() - 12:
		if bytes.slice(offset + 4, offset + 8).get_string_from_ascii() == chunk_type:
			return offset
		offset += 12 + _read_u32_be(bytes, offset)
	return -1


func _png_header(width: int, height: int) -> PackedByteArray:
	var bytes := PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
	_append_u32_be(bytes, 13)
	bytes.append_array("IHDR".to_ascii_buffer())
	_append_u32_be(bytes, width)
	_append_u32_be(bytes, height)
	bytes.append_array(PackedByteArray([8, 6, 0, 0, 0]))
	_append_u32_be(bytes, 0) # CRC is irrelevant: dimensions must be rejected before decode.
	return bytes


func _append_u32_be(bytes: PackedByteArray, value: int) -> void:
	bytes.append((value >> 24) & 0xff)
	bytes.append((value >> 16) & 0xff)
	bytes.append((value >> 8) & 0xff)
	bytes.append(value & 0xff)


func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	return true


func _write_text(path: String, value: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(value)
	file.close()
	return true


func _fail(message: String) -> void:
	if not _save_dir.is_empty():
		TestSupport.remove_test_saves(_save_dir)
	printerr("FAIL ", message)
	quit(1)
