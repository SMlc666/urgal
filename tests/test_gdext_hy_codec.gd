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

	var audio := HyAudioManager.new()
	var mono_ok := _check_ms_mono(codec, audio)
	audio.free()
	if not mono_ok:
		push_error("Mono MS ADPCM native/software mismatch")
		quit(1)
		return
	print("[PASS] Mono MS ADPCM signed predictors, partial blocks and software fallback")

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

	if not _check_manifests(codec, ecodec):
		push_error("Generated HyPack/NOA manifest mismatch")
		quit(1)
		return
	print("[PASS] GDExtension synthetic archive manifests")
	if not _qualified_names(codec, sr_dir):
		push_error("HyPack qualified lookup mismatch")
		quit(1)
		return
	print("[PASS] HyPack qualified aliases preserve bare-name precedence")
	print("[ALL PASS] Urgal GDExtension Live Test!")
	quit(0)


func _check_manifests(hy: Object, entis: Object) -> bool:
	# Use the actual extension API and independent archive headers. Listing is
	# enough to exercise locale lookup; no original game content is required.
	var base := OS.get_cache_dir().path_join("urgal-manifest-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var pak := FileAccess.open(base + ".pak", FileAccess.WRITE)
	if pak == null:
		return false
	pak.store_string("HyPack")
	pak.store_16(3)
	pak.store_32(3)
	pak.store_32(1)
	pak.store_string("abc")
	var record := "entry".to_ascii_buffer()
	record.resize(48)
	record.encode_u32(28, 3)
	record.encode_u32(32, 3)
	record[36] = 3
	record[37] = 1
	record.encode_u16(38, 65535)
	pak.store_buffer(record)
	pak.store_16(0)
	pak.close()
	var actual_hy: String = hy.call("hypack_list_tsv", base + ".pak")
	DirAccess.remove_absolute(base + ".pak")
	if actual_hy != "entry\t16\t3\t3\t3\t1\t65535\n":
		return false

	var noa := FileAccess.open(base + ".noa", FileAccess.WRITE)
	if noa == null:
		return false
	var header := "456e7469731a0000".hex_decode()
	header.resize(64)
	noa.store_buffer(header)
	noa.store_string("DirEntry")
	var entries := PackedByteArray()
	entries.resize(52)
	entries.encode_u32(0, 1)
	entries.encode_u64(4, 0x100000001)
	entries.encode_u32(12, 0xffffffff)
	entries.encode_u32(16, 5)
	entries.encode_u64(20, 0x200000002)
	entries.encode_u32(44, 4)
	entries.encode_u32(48, 0x00636261) # "abc" + NUL
	noa.store_64(entries.size())
	noa.store_buffer(entries)
	noa.close()
	var actual_noa: String = entis.call("noa_list_tsv", base + ".noa")
	DirAccess.remove_absolute(base + ".noa")
	return actual_noa == "abc\t8589934594\t4294967297\t4294967295\t5\n"

func _qualified_names(codec: Object, sr_dir: String) -> bool:
	var temp := DirAccess.create_temp("hy-qualified")
	var path := temp.get_current_dir().path_join("test.pak")
	var pak := FileAccess.open(path, FileAccess.WRITE)
	if pak == null:
		return false
	var full := "123456789012345678901"
	var names := [["Btn", "bmp"], ["Btn", "png"], ["btn", "png"], [full, "PNG"],
		["Bare", ""], ["X", "a"], ["Other", "png"], ["Other.png", ""]]
	pak.store_string("HyPack")
	pak.store_16(0x0300)
	pak.store_32(names.size())
	pak.store_32(names.size())
	for i in range(names.size()):
		pak.store_8(i + 1)
	for i in range(names.size()):
		var record := String(names[i][0]).to_ascii_buffer()
		record.resize(21)
		record.append_array(String(names[i][1]).to_ascii_buffer())
		record.resize(48)
		record.encode_u32(24, i)
		record.encode_u32(28, 1)
		record.encode_u32(32, 1)
		pak.store_buffer(record)
	pak.store_16(0)
	pak.close()
	var provider := HyPackVFSProvider.new()
	if not provider.open(path, codec) or provider.list_entries().size() != names.size():
		return false
	var expected := {"Btn": 1, "BTN": 1, "btn": 3, "Btn.bmp": 1, "Btn.png": 2,
		"btn.png": 3, "BTN.PnG": 2, "Bare": 5, "X.a": 6, "Other.png": 8}
	expected[full + ".png"] = 4
	for key in expected:
		if not provider.has_entry(key) or provider.read_entry(key) != PackedByteArray([expected[key]]):
			return false
	for missing in ["Btn.jpg", "Bare.", "Bare.png", "X.ab", full + ".PNGx"]:
		if provider.has_entry(missing) or not provider.read_entry(missing).is_empty():
			return false
	if sr_dir.is_empty():
		return true
	if not provider.open(sr_dir.path_join("SR.pak"), codec):
		return false
	for stem in ["MesSkip", "MesHide"]:
		var bmp := provider.read_entry(stem + ".bmp")
		var png := provider.read_entry(stem + ".png")
		if bmp != provider.read_entry(stem) or bmp.slice(0, 2) != "BM".to_ascii_buffer() \
				or png.slice(0, 4) != "89504e47".hex_decode():
			return false
	return true


class MonoProbe extends RefCounted:
	var calls := 0
	func decode_ms_adpcm_mono(_data: PackedByteArray, _align: int) -> PackedByteArray:
		calls += 1
		return PackedByteArray() # Native refusal must leave the old result intact.


func _check_ms_mono(codec: Object, audio: HyAudioManager) -> bool:
	if not codec.has_method("decode_ms_adpcm_mono"):
		return false
	var c1 := PackedInt32Array([256, 512, 0, 192, 240, 460, 392])
	var c2 := PackedInt32Array([0, -256, 0, 64, 0, -208, -232])
	# Two signed seeds in reverse order, high nibble first. The first
	# negative prediction exercises sign extension and saturation.
	var block := PackedByteArray([0, 0, 32, 255, 127, 0, 128, 0x78, 0x8f, 0x01])
	var known: PackedByteArray = codec.call("decode_ms_adpcm_mono", block, 10)
	if known.size() != 16 or known.decode_s16(0) != -32768 or known.decode_s16(2) != 32767 \
			or known.decode_s16(4) != 32767 or known.decode_s16(6) != -32768:
		return false
	for align in [-1, 0, 6, 65536]:
		if not codec.call("decode_ms_adpcm_mono", block, align).is_empty():
			return false
	var stream := PackedByteArray()
	for predictor in [0, 1, 2, 3, 4, 5, 6, 255]:
		block[0] = predictor
		block.encode_s16(1, -100 if predictor == 2 else 97)
		for byte in [0x01, 0x45, 0x89, 0xcd]:
			block[7] = byte
			block[8] = byte + 0x22
			stream.append_array(block)
	# Every prefix ends at a different point in a header, payload or
	# second block. Software is deliberately called with no extension.
	for size in range(stream.size() + 1):
		var prefix := stream.slice(0, size)
		var expected := audio._decode_ms_adpcm_mono(prefix, 10, c1, c2)
		if codec.call("decode_ms_adpcm_mono", prefix, 10) != expected:
			return false
	var probe := MonoProbe.new()
	audio.codec = probe
	if audio._decode_ms_adpcm_mono(stream, 10, c1, c2) != codec.call("decode_ms_adpcm_mono", stream, 10):
		return false
	# An odd sized RIFF payload excludes its alignment pad. Stereo
	# and unsupported channel counts must never enter the mono method.
	var riff := "RIFF".to_ascii_buffer()
	riff.resize(8)
	riff.append_array("WAVEfmt ".to_ascii_buffer())
	riff.resize(36)
	riff.encode_u32(16, 16)
	riff.encode_u16(20, 2)
	riff.encode_u16(22, 1)
	riff.encode_u32(24, 22050)
	riff.encode_u16(32, 10)
	riff.encode_u16(34, 4)
	riff.append_array("data".to_ascii_buffer())
	riff.resize(44)
	riff.append_array(stream.slice(0, 16))
	riff.encode_u32(4, riff.size() - 8)
	riff.encode_u32(40, 9)
	var wav := audio.decode_riff_wav(riff)
	if wav == null or wav.data != codec.call("decode_ms_adpcm_mono", stream.slice(0, 9), 10):
		return false
	riff.encode_u32(40, 16)
	riff.encode_u16(32, 16)
	for channels in [0, 2, 3]:
		riff.encode_u16(22, channels)
		audio.decode_riff_wav(riff)
	var custom := c1.duplicate()
	custom[0] = -127
	var got := audio._decode_ms_adpcm_mono(stream, 10, custom, c2)
	audio.codec = RefCounted.new() # A legacy extension without the new method.
	return probe.calls == 2 and got == audio._decode_ms_adpcm_mono(stream, 10, custom, c2) \
		and audio._decode_ms_adpcm_mono(block, 10, c1, c2) == codec.call("decode_ms_adpcm_mono", block, 10)
