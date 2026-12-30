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
	var stereo_ok := _check_ms_stereo(codec, audio)
	audio.free()
	if not mono_ok:
		push_error("Mono MS ADPCM native/software mismatch")
		quit(1)
		return
	print("[PASS] Mono MS ADPCM signed predictors, partial blocks and software fallback")
	if not stereo_ok:
		push_error("Stereo MS ADPCM native/software or legacy dispatch mismatch")
		quit(1)
		return
	print("[PASS] Shared MS ADPCM predictors, interleaved stereo, all prefixes and native/legacy/custom dispatch")

	if not _check_novel_tone(codec):
		push_error("NovelWin RGB565 tone or cache mismatch")
		quit(1)
		return
	print("[PASS] RGB565 half tone, retained alpha and cache lifetime")

	if not _check_opaque_full_surface(codec):
		push_error("Exact RGBA8 opaque source proof or blit fallback mismatch")
		quit(1)
		return
	print("[PASS] Exact opaque full-surface copy, mutable near-alpha and fallback")

	if not _check_partial_alpha(codec) or not _check_partial_scene(codec):
		push_error("Partial opacity native/software mismatch")
		quit(1)
		return
	print("[PASS] RGBA8 partial opacity, all opacities, clipped and invalid fallback")

	if not _check_q7_masked_rgba(codec):
		push_error("GDExtension masked Q7 RGBA method absent or disagrees with the scalar blend")
		quit(1)
		return
	print("[PASS] Masked Q7 RGBA, signed-floor equivalence and source ownership")
	if not _check_water_warp(codec):
		push_error("Water native warp, scalar fallback or extent mismatch")
		quit(1)
		return
	print("[PASS] Water warp all phases, signed clamps, packed alpha and malformed extents")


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


func _check_q7_masked_rgba(codec: Object) -> bool:
	if not codec.has_method("masked_crossfade_q7_rgba"):
		return false
	var rng := RandomNumberGenerator.new()
	rng.seed = 501348
	var source := PackedByteArray()
	var target := PackedByteArray()
	var mask := PackedByteArray()
	var weights := PackedByteArray()
	source.resize(4096 * 4)
	target.resize(4096 * 4)
	mask.resize(4096)
	weights.resize(256)
	var limits := [0, 1, 127, 128, 254, 255]
	for i in source.size():
		source[i] = limits[i % limits.size()] if i < 256 else rng.randi_range(0, 255)
		target[i] = limits[(255 - i) % limits.size()] if i < 256 else rng.randi_range(0, 255)
	for i in mask.size():
		mask[i] = i & 255
	for i in weights.size():
		weights[i] = (i + 1) >> 1
	var old_bytes := source.duplicate()
	var target_bytes := target.duplicate()
	var reference := source.duplicate()
	for i in mask.size():
		var weight := weights[mask[i]]
		for c in 4:
			var offset := i * 4 + c
			reference[offset] = source[offset] + (((target[offset] - source[offset]) * weight) >> 7)
	if (codec.call("masked_crossfade_q7_rgba", source, target, mask, weights) != reference
			or source != old_bytes or target != target_bytes):
		return false
	for invalid: Array in [
		[source.slice(0, 7), target, mask, weights],
		[source, target.slice(0, 4), mask, weights],
		[source, target, mask.slice(0, 7), weights],
		[source, target, mask, weights.slice(0, 255)],
	]:
		var result: PackedByteArray = codec.callv("masked_crossfade_q7_rgba", invalid)
		if not result.is_empty():
			return false
	weights[255] = 129
	return codec.call("masked_crossfade_q7_rgba", source, target, mask, weights).is_empty()


class WaterWarpProbe extends RefCounted:
	var codec: Object
	var calls := 0
	var refuse := false

	func water_warp_rgba(src: PackedByteArray, radius: PackedByteArray, offsets: PackedByteArray) -> PackedByteArray:
		calls += 1
		return PackedByteArray() if refuse else codec.call("water_warp_rgba", src, radius, offsets)


func _check_water_warp(codec: Object) -> bool:
	if not codec.has_method("water_warp_rgba"):
		return false
	var dist := PackedByteArray()
	dist.resize(HyStageWater.DIST_BYTES)
	for i in dist.size() / 2:
		dist.encode_u16(i * 2, (i * 131 + (i / 320) * 17) & 65535)
	var sine := PackedByteArray()
	sine.resize(HyStageWater.SIN_BYTES)
	for i in sine.size():
		sine[i] = (i * 73) % 255
	var amp := PackedByteArray()
	amp.resize(HyStageWater.MULTI_BYTES)
	for i in amp.size():
		amp[i] = (i * 73 + (i / 255) * 53) & 255

	# Each packed source byte varies, including alpha. A wrong copy order or
	# in-place gather can no longer be hidden by a flat opaque test image.
	var outgoing := PackedByteArray()
	outgoing.resize(HyStageWater.FRAME_BYTES)
	var incoming := outgoing.duplicate()
	for i in outgoing.size() / 4:
		var x := i % HyStageWater.WIDTH
		var y := i / HyStageWater.WIDTH
		outgoing.encode_u32(i * 4, (x & 255) | ((y & 255) << 8) | (((x ^ y) & 255) << 16) | (((x + y) & 255) << 24))
		incoming.encode_u32(i * 4, 0xffffffff ^ outgoing.decode_u32(i * 4))
	var old_copy := outgoing.duplicate()
	var new_copy := incoming.duplicate()

	var scalar := HyStageWater.new()
	var probe := WaterWarpProbe.new()
	probe.codec = codec
	var accelerated := HyStageWater.new(probe)
	if not scalar.configure(dist, sine, amp) or not accelerated.configure(dist, sine, amp):
		return false
	scalar.begin(outgoing)
	accelerated.begin(outgoing)
	var blend := Callable(codec, "crossfade_rgba")
	for phase in range(HyStageWater.TERMINAL + 1):
		var expected := scalar.draw(incoming, phase, blend)
		if accelerated.draw(incoming, phase, blend) != expected:
			return false
		if phase == 32 and accelerated.draw(incoming, phase, blend) != expected:
			return false
	if probe.calls != HyStageWater.TERMINAL - 1 or outgoing != old_copy or incoming != new_copy:
		return false

	# Identity and invalid input through the real GDExtension entry, not
	# through the script fallback that could hide a binding refusal.
	var identity := PackedByteArray()
	identity.resize(HyStageWater.SIN_BYTES)
	identity.fill(127)
	if codec.call("water_warp_rgba", outgoing, scalar._radius, identity) != outgoing:
		return false
	for bias: int in [0, 255]:
		identity.fill(bias)
		var shifted: PackedByteArray = codec.call("water_warp_rgba", outgoing, scalar._radius, identity)
		if shifted.size() != outgoing.size():
			return false
		for pt: Vector2i in [Vector2i(0, 0), Vector2i(639, 0), Vector2i(0, 479),
				Vector2i(639, 479), Vector2i(319, 239), Vector2i(320, 240)]:
			var sx := clampi(pt.x + bias - 127, 0, 639)
			var sy := clampi(pt.y + bias - 127, 0, 479)
			if shifted.decode_u32(4 * (pt.y * 640 + pt.x)) != outgoing.decode_u32(4 * (sy * 640 + sx)):
				return false
	var over := outgoing.duplicate()
	over.append(0)
	for invalid: Array in [
		[outgoing.slice(0, 639 * 480 * 4), scalar._radius, identity],
		[over, scalar._radius, identity],
		[outgoing, scalar._radius.slice(1), identity],
		[outgoing, scalar._radius, identity.slice(1)],
	]:
		if not codec.callv("water_warp_rgba", invalid).is_empty():
			return false
	probe.refuse = true
	return accelerated.warp_rgba(outgoing, 31, 31) == scalar.warp_rgba(outgoing, 31, 31)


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
	header.resize(16)
	header.encode_u32(8, 0x02000400)
	header.append_array("ERISA-Archive file".to_ascii_buffer())
	header.resize(64)
	noa.store_buffer(header)
	noa.store_string("DirEntry")
	var entries := PackedByteArray()
	entries.resize(48)
	entries.encode_u32(0, 1)
	entries.encode_u64(4, 3)
	entries.encode_u64(20, 16 + entries.size()) # Relative to the DirEntry header.
	entries.encode_u32(40, 4)
	entries.encode_u32(44, 0x00636261) # "abc" + NUL
	noa.store_64(entries.size())
	noa.store_buffer(entries)
	noa.store_string("filedata")
	noa.store_64(3)
	noa.store_buffer("abc".to_ascii_buffer())
	noa.close()
	var actual_noa: String = entis.call("noa_list_tsv", base + ".noa")
	DirAccess.remove_absolute(base + ".noa")
	return actual_noa == "abc\t128\t3\t0\t0\n"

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


class StereoProbe extends RefCounted:
	var calls: Array[int] = []
	var result := PackedByteArray()
	func decode_ms_adpcm(_data: PackedByteArray, _align: int, channels: int) -> PackedByteArray:
		calls.append(channels)
		return result


func _check_ms_stereo(codec: Object, audio: HyAudioManager) -> bool:
	if not codec.has_method("decode_ms_adpcm"):
		return false
	audio.codec = null
	var c1 := PackedInt32Array([256, 512, 0, 192, 240, 460, 392])
	var c2 := PackedInt32Array([0, -256, 0, 64, 0, -208, -232])
	var block := PackedByteArray([0, 2, 16, 0, 32, 0, 100, 0, 56, 255, 24, 252, 232, 3, 0x78, 0x1f])
	var expected := PackedByteArray([24, 252, 232, 3, 100, 0, 56, 255, 212, 0, 0, 255, 250, 0, 160, 255])
	if codec.call("decode_ms_adpcm", block, 16, 2) != expected \
			or audio._decode_ms_adpcm_stereo(block, 16, c1, c2) != expected:
		return false
	var stream := PackedByteArray()
	for left in [0, 1, 2, 3, 4, 5, 6, 255]:
		for right in [0, 1, 2, 3, 4, 5, 6, 255]:
			block[0] = left
			block[1] = right
			block.encode_s16(2, -32768 if left % 2 else 32767)
			block.encode_s16(4, 32767 if right % 2 else -32768)
			block.encode_s16(6, -32768 if left % 2 else 32767)
			block.encode_s16(8, 32767 if right % 2 else -32768)
			for byte in [0x01, 0x45, 0x89, 0xcd]:
				block[14] = byte
				block[15] = byte + 0x22
				stream.append_array(block)
				# Exercise every byte boundary on every independent pair.
				for length in range(block.size() + 1):
					var prefix := block.slice(0, length)
					if codec.call("decode_ms_adpcm", prefix, 16, 2) != audio._decode_ms_adpcm_stereo(prefix, 16, c1, c2):
						return false
	# Also test the complete multiblock stream and every final block tail,
	# without repeatedly decoding all previous blocks for each prefix.
	for tail in range(block.size() + 1):
		var prefix := stream.slice(0, stream.size() - tail)
		if codec.call("decode_ms_adpcm", prefix, 16, 2) != audio._decode_ms_adpcm_stereo(prefix, 16, c1, c2):
			return false
	for channels in [-1, 0, 3, 32767]:
		if not codec.call("decode_ms_adpcm", stream, 16, channels).is_empty():
			return false
	for align in [-1, 0, 13, 65536]:
		if not codec.call("decode_ms_adpcm", stream, align, 2).is_empty():
			return false
	for byte in [0x80, 0x08]:
		var runaway := block.slice(0, 14)
		runaway.encode_s16(2, 32767)
		runaway.encode_s16(4, 32767)
		runaway.resize(64)
		for i in range(14, 64):
			runaway[i] = byte
		if not codec.call("decode_ms_adpcm", runaway, 64, 2).is_empty() \
				or not audio._decode_ms_adpcm_stereo(runaway, 64, c1, c2).is_empty():
			return false
	var software := audio._decode_ms_adpcm_stereo(stream, 16, c1, c2)
	var custom := c1.duplicate()
	custom[0] = -127
	var custom_pcm := audio._decode_ms_adpcm_stereo(stream, 16, custom, c2)
	if software == custom_pcm or software.is_empty() or custom_pcm.is_empty():
		return false
	var legacy := MonoProbe.new()
	audio.codec = legacy
	if audio._decode_ms_adpcm_stereo(stream, 16, c1, c2) != software or legacy.calls != 0:
		return false
	var probe := StereoProbe.new()
	audio.codec = probe
	if audio._decode_ms_adpcm_stereo(stream, 16, c1, c2) != software or probe.calls != [2]:
		return false
	if audio._decode_ms_adpcm_stereo(stream, 16, custom, c2) != custom_pcm or probe.calls != [2]:
		return false
	probe.result = PackedByteArray([1])
	if not audio._decode_ms_adpcm_stereo(stream, 16, c1, c2).is_empty() or probe.calls != [2, 2]:
		return false
	probe.result = software
	if audio._decode_ms_adpcm_stereo(stream, 16, c1, c2) != software or probe.calls != [2, 2, 2]:
		return false
	var mono := PackedByteArray([0, 0, 32, 255, 127, 0, 128, 0x78, 0x8f, 0x01])
	for length in range(mono.size() + 1):
		var prefix := mono.slice(0, length)
		if codec.call("decode_ms_adpcm", prefix, 10, 1) != codec.call("decode_ms_adpcm_mono", prefix, 10):
			return false
	# Real RIFF entry: exact PCM and stereo loop metadata, with and without
	# native. The odd data chunk's alignment byte is not a sample.
	var riff := "RIFF".to_ascii_buffer()
	riff.resize(8)
	riff.append_array("WAVEfmt ".to_ascii_buffer())
	riff.resize(36)
	riff.encode_u32(16, 16)
	riff.encode_u16(20, 2)
	riff.encode_u16(22, 2)
	riff.encode_u32(24, 22050)
	riff.encode_u16(32, 16)
	riff.encode_u16(34, 4)
	riff.append_array("data".to_ascii_buffer())
	riff.resize(44)
	riff.append_array(stream)
	riff.encode_u32(4, riff.size() - 8)
	riff.encode_u32(40, stream.size() - 1)
	audio.codec = null
	var old := audio.decode_riff_wav(riff, true)
	audio.codec = codec
	var new := audio.decode_riff_wav(riff, true)
	audio.codec = null
	return old != null and new != null and old.data == new.data and new.stereo \
		and new.mix_rate == 22050 and new.format == AudioStreamWAV.FORMAT_16_BITS \
		and new.loop_mode == AudioStreamWAV.LOOP_FORWARD and new.loop_end == old.loop_end


class ToneProbe extends RefCounted:
	var calls := 0
	func half_rgb565_rgba(data: PackedByteArray, _width: int, _height: int) -> PackedByteArray:
		calls += 1
		return data.slice(0, data.size() - 1) # Trigger the compatibility LUT.


func _check_novel_tone(codec: Object) -> bool:
	if not codec.has_method("half_rgb565_rgba"):
		return false
	var raw := PackedByteArray()
	var expected := PackedByteArray()
	for i in 256:
		var g := (i * 17) & 255
		var b := 255 - i
		var alpha := (i * 23) & 255
		raw.append_array(PackedByteArray([i, g, b, alpha]))
		var word := ((((i >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)) & 0xf7de) >> 1
		var r5 := word >> 11
		var g6 := (word >> 5) & 63
		var b5 := word & 31
		expected.append_array(PackedByteArray([(r5 << 3) | (r5 >> 2), (g6 << 2) | (g6 >> 4),
			(b5 << 3) | (b5 >> 2), alpha]))
	var snapshot := raw.duplicate()
	if codec.call("half_rgb565_rgba", raw, 16, 16) != expected or raw != snapshot:
		return false
	for dims in [[0, 1], [16, -16], [17, 15], [1 << 60, 16]]:
		if not codec.call("half_rgb565_rgba", raw, dims[0], dims[1]).is_empty():
			return false
	if not codec.call("half_rgb565_rgba", raw.slice(1), 16, 16).is_empty():
		return false
	var renderer := HySurfaceRenderer.new()
	# 432318, using the same source on successive draws catches stale cache hits.
	var ramp := UrgalSurface.new(16, 16, Color.BLACK)
	var full := Rect2i(0, 0, 16, 16)
	var tones := [128, 116, 103, 90, 77, 64]
	for backend in [null, codec]:
		var panel := HySurfaceRenderer.new()._avg_panels()
		panel._tone_codec = backend
		for step in range(6):
			ramp.image.set_data(16, 16, false, Image.FORMAT_RGBA8, raw)
			panel._draw_novel_tone(ramp, full, step)
			var actual := ramp.image.get_data()
			for i in raw.size():
				var value := raw[i]
				if step > 0 and i % 4 != 3:
					var shift := 2 if i % 4 == 1 else 3
					var field := (value * int(tones[step]) >> 7) >> shift
					value = (field << shift) | (field >> (8 - 2 * shift))
				if actual[i] != value:
					return false
	var probe := ToneProbe.new()
	renderer.blend_codec = probe
	var ui := renderer._avg_panels()
	var surface := UrgalSurface.new(21, 35, Color.RED)
	var area := Rect2i(2, 1, 16, 16)
	var src := Image.create_from_data(16, 16, false, Image.FORMAT_RGBA8, raw)
	for _repeat in 2:
		surface.image.blit_rect(src, Rect2i(0, 0, 16, 16), area.position)
		ui._draw_novel_tone(surface, area)
		if surface.image.get_region(area).get_data() != expected or surface.image.get_pixel(0, 0) != Color.RED:
			return false
	if probe.calls != 1:
		return false
	area.size = Vector2i(8, 32)
	src = Image.create_from_data(8, 32, false, Image.FORMAT_RGBA8, raw)
	surface.image.blit_rect(src, Rect2i(0, 0, 8, 32), area.position)
	ui._draw_novel_tone(surface, area)
	if probe.calls != 2 or surface.image.get_region(area).get_data() != expected:
		return false
	surface.image.blit_rect(src, Rect2i(0, 0, 8, 32), area.position)
	surface.image.set_pixelv(area.position, Color.WHITE)
	ui._draw_novel_tone(surface, area)
	return probe.calls == 3 and surface.image.get_pixelv(area.position) == Color8(123, 125, 123)


class OpaqueProofProbe extends RefCounted:
	var codec: Object
	var calls := 0
	var invalid := false

	func rgba8_is_fully_opaque(raw: PackedByteArray) -> Variant:
		calls += 1
		return 1 if invalid else codec.call("rgba8_is_fully_opaque", raw)


func _check_opaque_full_surface(codec: Object) -> bool:
	if not codec.has_method("rgba8_is_fully_opaque"):
		return false
	var pixel := PackedByteArray([15, 93, 201, 255])
	if codec.call("rgba8_is_fully_opaque", pixel) != true:
		return false
	for alpha in 255:
		pixel[3] = alpha
		if codec.call("rgba8_is_fully_opaque", pixel) != false:
			return false
	for malformed in [PackedByteArray(), pixel.slice(1), pixel + PackedByteArray([255])]:
		if codec.call("rgba8_is_fully_opaque", malformed) != false:
			return false
	var panel := UrgalSurface.new(256, 192)
	var backdrop := UrgalSurface.new(320, 240)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5721
	for surface: UrgalSurface in [panel, backdrop]:
		var data := surface.image.get_data()
		for i in range(0, data.size(), 4):
			data.encode_u32(i, rng.randi())
			if surface == panel:
				data[i + 3] = 255
		surface.image.set_data(surface.get_width(), surface.get_height(), false, Image.FORMAT_RGBA8, data)
	var probe := OpaqueProofProbe.new()
	probe.codec = codec
	var full := Rect2i(Vector2i.ZERO, panel.image.get_size())
	# Use the exact same mutable source object across these proofs. The
	# near-opaque byte is a negative even if Image.detect_alpha misses it.
	for variant in ["opaque", "near", "mixed", "restore", "invalid", "clipped", "atlas", "missing", "older"]:
		var color := panel.image.get_pixel(15, 19)
		color.a = (254.0 if variant in ["near", "invalid"] else (0.0 if variant == "mixed" else 255.0)) / 255.0
		panel.image.set_pixel(15, 19, color)
		probe.invalid = variant == "invalid"
		var area := Rect2i(2, 3, 128, 128) if variant == "atlas" else full
		var pos := Vector2i(-1, 5) if variant == "clipped" else Vector2i(4, 7)
		var expected := backdrop.image.duplicate()
		expected.blend_rect(panel.image, area, pos)
		var actual := UrgalSurface.from_image(backdrop.image)
		if variant == "older":
			actual.partial_alpha_codec = RefCounted.new()
		elif variant != "missing":
			actual.partial_alpha_codec = probe
		var before := probe.calls
		actual.blit_alpha(panel, area, pos, 255)
		var scanned: bool = variant not in ["clipped", "atlas", "missing", "older"]
		if actual.image.get_data() != expected.get_data() or probe.calls != before + int(scanned):
			printerr("full opacity mismatch: ", variant)
			return false
	var self_expected := panel.image.duplicate()
	self_expected.blend_rect(self_expected, full, Vector2i.ZERO)
	var self_actual := UrgalSurface.from_image(panel.image)
	self_actual.partial_alpha_codec = probe
	var before := probe.calls
	self_actual.blit_alpha(self_actual, full, Vector2i.ZERO, 255)
	if self_actual.image.get_data() != self_expected.get_data() or probe.calls != before:
		return false
	var tiny := UrgalSurface.new(8, 8, Color.BLUE)
	var expected := backdrop.image.duplicate()
	var tiny_rect := Rect2i(Vector2i.ZERO, tiny.image.get_size())
	expected.blend_rect(tiny.image, tiny_rect, Vector2i(3, 4))
	var actual := UrgalSurface.from_image(backdrop.image)
	actual.partial_alpha_codec = probe
	actual.blit_alpha(tiny, tiny_rect, Vector2i(3, 4), 255)
	return actual.image.get_data() == expected.get_data() and probe.calls == before


class PartialProbe extends RefCounted:
	var codec: Object
	var calls := 0
	var broken := false

	func partial_alpha_rgba(dst: PackedByteArray, src: PackedByteArray, alpha: int) -> PackedByteArray:
		calls += 1
		if broken:
			return PackedByteArray([0])
		return codec.call("partial_alpha_rgba", dst, src, alpha)


func _check_partial_alpha(codec: Object) -> bool:
	if not codec.has_method("partial_alpha_rgba"):
		return false
	var single := PackedByteArray([11, 22, 33, 44])
	for bad in [[single, single, 255], [single, single, 0], [single, single.slice(1), 191],
			[single.slice(1), single.slice(1), 191]]:
		if not codec.callv("partial_alpha_rgba", bad).is_empty():
			return false
	var probe := PartialProbe.new()
	probe.codec = codec
	var rng := RandomNumberGenerator.new()
	rng.seed = 5720
	var panel := UrgalSurface.new(68, 72)
	var backdrop := UrgalSurface.new(78, 78)
	for surface: UrgalSurface in [panel, backdrop]:
		var data := surface.image.get_data()
		for i in range(0, data.size(), 4):
			data.encode_u32(i, rng.randi())
			data[i + 3] = (i >> 2) & 255
		surface.image.set_data(surface.get_width(), surface.get_height(), false, Image.FORMAT_RGBA8, data)
	var before := panel.image.get_data()
	var tile := Rect2i(2, 3, 64, 64)
	for opacity in 256:
		var a := UrgalSurface.from_image(backdrop.image)
		var b := UrgalSurface.from_image(backdrop.image)
		b.partial_alpha_codec = probe
		var pos := Vector2i(4, 5)
		a.blit_alpha(panel, tile, pos, opacity)
		b.blit_alpha(panel, tile, pos, opacity)
		if a.image.get_data() != b.image.get_data():
			printerr("partial alpha mismatch: ", opacity)
			return false
	if probe.calls != 254 or panel.image.get_data() != before:
		return false
	probe.broken = true
	for pos in [Vector2i(-8, -2), Vector2i(34, 33), Vector2i.ZERO]:
		var a := UrgalSurface.from_image(backdrop.image)
		var b := UrgalSurface.from_image(backdrop.image)
		b.partial_alpha_codec = probe
		a.blit_alpha(panel, tile, pos, 191)
		b.blit_alpha(panel, tile, pos, 191)
		if a.image.get_data() != b.image.get_data():
			return false
	return probe.calls == 255


func _check_partial_scene(codec: Object) -> bool:
	# Exercise the same frame publication and VM path, including rain,
	# before/after binding the accelerator. No files or host font required.
	var traces := []
	for fast in [false, true]:
		var p := KogadoHyMainPlayer.new()
		p.framebuffer = UrgalFramebuffer.new()
		p.surface_renderer.configure(p.vfs, p.framebuffer)
		p.surface_renderer.blend_codec = codec if fast else null
		p.surface_renderer._surface_cache[HyOriginalLayout.MES_BACK_RES] = UrgalSurface.new(
			540, 120, Color8(33, 98, 171, 210))
		p.engine.vm = SR01ScriptVM.new()
		var vm := p.engine.vm
		p.app_state = p.AppState.AVG
		vm.message_visible = true
		vm.rain_active = true
		vm.rain_level = 4
		vm.waiting_click = true
		p.config_state.mes_alpha = 25
		var trace := []
		for tick in 8:
			p._process(1.0 / 60)
			var image := p.framebuffer.surface.image
			if image.get_pixel(321, 368).b < 0.3 or (fast and p.framebuffer.surface.partial_alpha_codec != codec):
				p.framebuffer.free()
				p.audio_mgr.free()
				p.free()
				return false
			var hash := HashingContext.new()
			hash.start(HashingContext.HASH_SHA256)
			hash.update(image.get_data())
			trace.append([hash.finish(), vm.pc, vm.waiting_click, p.avg_rain_time, p.avg_visible_chars])
		p.framebuffer.free()
		p.audio_mgr.free()
		p.free()
		traces.append(trace)
	return traces[0] == traces[1] and traces[0][0][0] != traces[0][-1][0]
