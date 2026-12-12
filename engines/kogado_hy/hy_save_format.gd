class_name HySaveFormat
extends RefCounted

## Bit-exact Symphonic Rain Save Codec (SRSys.sav & SR%02d.sav) using native UrgalHyCodec.
## - Magic: "SR10"
## - SRSys.sav: [4B "SR10"][u32 raw_size][TRangeEncode(0x3470 sys_buf + ReadIntervalTable)]
## - SR%02d.sav: [4B "SR10"][TRangeEncode(0xE888 SnapshotA + 0xE888 SnapshotB = 0x1D110 B)]

const SAVE_MAGIC := "SR10"
const SYS_STRUCT_SIZE := 0x3470
const SNAPSHOT_SIZE := 0xE888
const SLOT_RAW_SIZE := 0x1D110


static func build_srsys(
	codec: Object,
	cg_ids: Array[int],
	clear_flags: Array[int],
	read_intervals: Dictionary = {},
	unlocked_bgm: Array[int] = [],
	high_scores: Dictionary = {}
) -> PackedByteArray:
	var sys_buf := PackedByteArray()
	sys_buf.resize(SYS_STRUCT_SIZE)
	sys_buf.fill(0)

	for cf in clear_flags:
		if cf >= 0 and cf < 8:
			sys_buf[cf] = 1
	for cg in cg_ids:
		if cg >= 0 and cg < 128:
			sys_buf[8 + (cg >> 3)] = sys_buf[8 + (cg >> 3)] | (1 << (cg & 7))
	# Exact SR.exe 0x00403c80 / 0x004043d4: song code table @ +0x18 (4B each), scores @ +0x418 + rank*0x1000 + slot*16
	var song_keys := high_scores.keys()
	song_keys.sort()
	var slot := 0
	for sk in song_keys:
		if slot >= 256:
			break
		var code_str := String(sk)
		var ascii := code_str.to_ascii_buffer()
		for ci in range(mini(4, ascii.size())):
			sys_buf[0x18 + slot * 4 + ci] = ascii[ci]
		var arr: Array = high_scores[sk]
		for r in range(mini(3, arr.size())):
			sys_buf.encode_u32(0x418 + r * 0x1000 + slot * 16, maxi(0, int(arr[r])))
		slot += 1
	# Exact SR.exe 0x004270b0: sys_buf[0x3458 + track_id] = 1 for track_id in 1..20
	sys_buf[0x3459] = 1
	for tid in unlocked_bgm:
		if tid >= 1 and tid <= 20:
			sys_buf[0x3458 + tid] = 1

	var rt := _serialize_read_intervals(read_intervals)
	var raw := PackedByteArray()
	raw.append_array(sys_buf)
	raw.append_array(rt)

	var comp: PackedByteArray = codec.call("range_encode", raw)
	var out := PackedByteArray()
	out.append_array(SAVE_MAGIC.to_ascii_buffer())
	var sz_hdr := PackedByteArray()
	sz_hdr.resize(4)
	sz_hdr.encode_u32(0, raw.size())
	out.append_array(sz_hdr)
	out.append_array(comp)
	return out


static func parse_srsys(codec: Object, blob: PackedByteArray) -> Dictionary:
	if blob.size() < 8 or blob.slice(0, 4).get_string_from_ascii() != SAVE_MAGIC:
		return {"ok": false}
	var raw_size := blob.decode_u32(4)
	var raw: PackedByteArray = codec.call("range_decode", blob.slice(8), raw_size)
	if raw.size() != raw_size:
		return {"ok": false}

	var clear_flags: Array[int] = []
	for i in range(8):
		if raw[i] != 0:
			clear_flags.append(i)
	var cg_ids: Array[int] = []
	for i in range(128):
		if (raw[8 + (i >> 3)] & (1 << (i & 7))) != 0:
			cg_ids.append(i)
	var high_scores: Dictionary = {}
	for slot in range(256):
		if raw[0x18 + slot * 4] == 0:
			break
		var code_bytes := raw.slice(0x18 + slot * 4, 0x18 + slot * 4 + 4)
		var nul := code_bytes.find(0)
		if nul >= 0:
			code_bytes = code_bytes.slice(0, nul)
		var code_str := code_bytes.get_string_from_ascii()
		if not code_str.is_empty():
			var scores := [
				raw.decode_u32(0x418 + 0 * 0x1000 + slot * 16),
				raw.decode_u32(0x418 + 1 * 0x1000 + slot * 16),
				raw.decode_u32(0x418 + 2 * 0x1000 + slot * 16),
			]
			high_scores[code_str] = scores
	var unlocked_bgm: Array[int] = []
	for tid in range(1, 21):
		if 0x3458 + tid < raw.size() and raw[0x3458 + tid] != 0:
			unlocked_bgm.append(tid)
	var rt := _parse_read_intervals(raw.slice(SYS_STRUCT_SIZE))
	return {
		"ok": true,
		"raw_size": raw_size,
		"compressed_size": blob.size() - 8,
		"clear_flags": clear_flags,
		"cg_ids": cg_ids,
		"unlocked_bgm": unlocked_bgm,
		"high_scores": high_scores,
		"read_intervals": rt,
	}


static func build_slot(
	codec: Object,
	month: int,
	day: int,
	hour: int,
	minute: int,
	rain: int,
	script_id: int,
	pc: int,
	flags_dict: Dictionary = {}
) -> PackedByteArray:
	var snap := PackedByteArray()
	snap.resize(SNAPSHOT_SIZE)
	snap.fill(0)

	for k in flags_dict.keys():
		var idx := int(k)
		if idx >= 0 and idx < 64:
			snap.encode_s32(0x44 + idx * 4, int(flags_dict[k]))
	snap[0x948] = month & 0xFF
	snap[0x949] = day & 0xFF
	snap[0x94A] = hour & 0xFF
	snap[0x94B] = minute & 0xFF
	snap.encode_s32(0x958, rain)
	snap.encode_s32(0xDA4, script_id)
	snap.encode_s32(0xDAC, pc)
	snap[0xDB0] = 1

	var raw := PackedByteArray()
	raw.append_array(snap)
	raw.append_array(snap)
	var comp: PackedByteArray = codec.call("range_encode", raw)
	var out := PackedByteArray()
	out.append_array(SAVE_MAGIC.to_ascii_buffer())
	out.append_array(comp)
	return out


static func parse_slot(codec: Object, blob: PackedByteArray) -> Dictionary:
	if blob.size() < 4 or blob.slice(0, 4).get_string_from_ascii() != SAVE_MAGIC:
		return {"ok": false}
	var raw: PackedByteArray = codec.call("range_decode", blob.slice(4), SLOT_RAW_SIZE)
	if raw.size() != SLOT_RAW_SIZE:
		return {"ok": false}
	var nonzero_flags := {}
	for i in range(64):
		var v := raw.decode_s32(0x44 + i * 4)
		if v != 0:
			nonzero_flags[i] = v
	return {
		"ok": true,
		"raw_size": raw.size(),
		"compressed_size": blob.size() - 4,
		"month": raw[0x948],
		"day": raw[0x949],
		"hour": raw[0x94A],
		"minute": raw[0x94B],
		"rain": raw.decode_s32(0x958),
		"script_id": raw.decode_s32(0xDA4),
		"pc": raw.decode_s32(0xDAC),
		"nonzero_flags": nonzero_flags,
	}


static func _serialize_read_intervals(scripts_dict: Dictionary) -> PackedByteArray:
	var body := PackedByteArray()
	var keys := scripts_dict.keys()
	keys.sort()
	for sid in keys:
		var ivs: Array = scripts_dict[sid]
		var hdr := PackedByteArray()
		hdr.resize(12)
		hdr.encode_u32(0, ivs.size() * 4)
		hdr.encode_u32(4, int(sid))
		hdr.encode_u32(8, 0)
		body.append_array(hdr)
		for iv in ivs:
			var pair := PackedByteArray()
			pair.resize(4)
			pair.encode_u16(0, int(iv[0]))
			pair.encode_u16(2, int(iv[1]))
			body.append_array(pair)
	var out := PackedByteArray()
	out.resize(8)
	out.encode_u32(0, 8 + body.size())
	out.encode_u32(4, keys.size())
	out.append_array(body)
	return out


static func _parse_read_intervals(data: PackedByteArray) -> Dictionary:
	var out := {}
	if data.size() < 8:
		return out
	var script_cnt := data.decode_u32(4)
	var off := 8
	for _i in range(script_cnt):
		if off + 12 > data.size():
			break
		var ibytes := data.decode_u32(off)
		var sid := data.decode_u32(off + 4)
		off += 12
		var ivs: Array = []
		for _j in range(ibytes / 4):
			if off + 4 > data.size():
				break
			ivs.append([data.decode_u16(off), data.decode_u16(off + 2)])
			off += 4
		out[sid] = ivs
	return out
