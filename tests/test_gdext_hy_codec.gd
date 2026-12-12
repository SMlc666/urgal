extends SceneTree

func _initialize() -> void:
	print("=== Urgal GDExtension Live Test (Godot 4.7) ===")
	assert(ClassDB.class_exists("UrgalHyCodec"), "UrgalHyCodec GDExtension class not registered!")
	var codec = ClassDB.instantiate("UrgalHyCodec")
	assert(codec != null, "Failed to instantiate UrgalHyCodec!")

	# 1. CRC-16 + NotCoding + Mariel + RangeCoder round-trip
	var raw := "Symphonic Rain / Urgal GDExtension C++20 Test! ".repeat(20).to_utf8_buffer()
	var crc: int = codec.call("crc16", raw)
	assert(crc > 0 and crc <= 0xFFFF, "Invalid CRC-16: %d" % crc)

	var nc: PackedByteArray = codec.call("not_coding", raw)
	assert(codec.call("not_coding", nc) == raw, "NotCoding round-trip failed!")

	var m_enc: PackedByteArray = codec.call("mariel_encode", raw)
	var m_dec: PackedByteArray = codec.call("mariel_decode", m_enc, raw.size())
	assert(m_dec == raw, "Mariel round-trip failed!")

	var r_enc: PackedByteArray = codec.call("range_encode", raw)
	var r_dec: PackedByteArray = codec.call("range_decode", r_enc, raw.size())
	assert(r_dec == raw, "RangeCoder round-trip failed!")
	print("[PASS] GDExtension synthetic codecs (CRC16=0x%04X, Mariel %d->%dB, Range %d->%dB)" % [crc, raw.size(), m_enc.size(), raw.size(), r_enc.size()])

	# 2. Live HyPack archive test if game dir passed via env var URGAL_SR_DIR
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	if sr_dir != "":
		var pak_path := sr_dir.rstrip("/") + "/Script.pak"
		var manifest: String = codec.call("hypack_list_tsv", pak_path)
		var lines := manifest.strip_edges().split("\n")
		assert(lines.size() == 186, "Expected 186 entries in Script.pak, got %d" % lines.size())
		var scr1: PackedByteArray = codec.call("hypack_read_entry", pak_path, "scr0001")
		assert(scr1.size() == 12048, "Expected scr0001=12048B, got %d" % scr1.size())
		assert(scr1.slice(0, 4).get_string_from_ascii() == "SR01", "Invalid SR01 magic!")
		print("[PASS] GDExtension live Script.pak: 186 entries listed, scr0001=%dB (magic SR01)" % scr1.size())

		var adp_path := sr_dir.rstrip("/") + "/Song/SR01/song.adp"
		var adp_raw := FileAccess.get_file_as_bytes(adp_path).slice(0, 16 + 4410)
		var pcm: PackedByteArray = codec.call("decode_adp1_pcm", adp_raw)
		assert(pcm.size() == 4410 * 4, "Expected 17640 PCM bytes, got %d" % pcm.size())
		print("[PASS] GDExtension live song.adp: decoded 0.1s -> %d PCM bytes" % pcm.size())


	# 3. Verify UrgalEntisCodec co-registered in liburgal_native.so
	assert(ClassDB.class_exists("UrgalEntisCodec"), "UrgalEntisCodec not registered!")
	var ecodec = ClassDB.instantiate("UrgalEntisCodec")
	assert(ecodec != null, "Failed to instantiate UrgalEntisCodec")
	var entis_hdr := PackedByteArray([0x45, 0x6E, 0x74, 0x69, 0x73, 0x1A, 0x00, 0x00])
	assert(int(ecodec.call("is_entis_magic", entis_hdr)) == 1, "Entis magic check failed")
	print("[PASS] GDExtension UrgalEntisCodec co-registered & magic verified")

	print("[ALL PASS] Urgal GDExtension Live Test!")
	quit(0)
