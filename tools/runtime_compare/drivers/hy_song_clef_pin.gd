extends SceneTree
## Fingerprint the one authored reference in the existing protected port smoke.
## Keep the bitmap in memory. Output the digest only, never paths or bytes.
const ENTRY := "SongGclef.bmp"
const LIMIT := 65536
const PREFIX := "HY_CLEF_BMP_SHA256="


func _initialize() -> void:
	var digest := _fingerprint()
	if digest.is_empty():
		quit(2)
		return
	print(PREFIX + digest)
	quit()


func _fingerprint() -> String:
	var root := OS.get_environment("URGAL_SR_DIR")
	if root.is_empty() or not ClassDB.class_exists("UrgalHyCodec"):
		return ""
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	if codec == null or not codec.has_method("hypack_read_entry_bounded"):
		return ""
	var bytes: PackedByteArray = codec.call("hypack_read_entry_bounded", root.path_join("SR.pak"), ENTRY, LIMIT)
	if bytes.size() < 54 or bytes.size() > LIMIT or bytes[0] != 0x42 or bytes[1] != 0x4d:
		return ""
	var image := Image.new()
	if image.load_bmp_from_buffer(bytes) != OK or image.get_size() != Vector2i(64, 160):
		return ""
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK or hash.update(bytes) != OK:
		return ""
	return hash.finish().hex_encode()
