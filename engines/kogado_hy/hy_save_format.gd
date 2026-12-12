class_name HySaveFormat
extends RefCounted

## Bit-exact Symphonic Rain Save Codec (SRSys.sav & SR%02d.sav) using native UrgalHyCodec.
## - Magic: "SR10"
## - SRSys.sav: [4B "SR10"][u32 raw_size][TRangeEncode(0x3470 sys_buf + ReadIntervalTable)]
##   - Bytes 0x00..0x07: 64-bit global flag bitfield (FUN_00403bec(&DAT_005dcb84, bit), e.g., bit 0x3C = Al Fine unlock)
## - SR%02d.sav: [4B "SR10"][TRangeEncode(0xE888 SnapshotA + 0xE888 SnapshotB = 0x1D110 B)]
##   - Snapshot initialization follows SR.exe FUN_00404d4c + FUN_00404de8
##   - Script reload verification follows script_engine.c FUN_00424498 / FUN_0042432c (+0xDA4 script_id, +0xDA8 header+12 checksum, +0xDAC pc, +0xDB0 halted=0)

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
	high_scores: Dictionary = {},
	sys_global_flags: Dictionary = {}
) -> PackedByteArray:
	var sys_buf := PackedByteArray()
	sys_buf.resize(SYS_STRUCT_SIZE)
	sys_buf.fill(0)

	for cf in clear_flags:
		if cf >= 0 and cf < 8:
			sys_buf[cf] = sys_buf[cf] | 1
	# Exact SR.exe FUN_00403bec(&DAT_005dcb84, bit): 64-bit bitfield in bytes 0..7
	for bit_k in sys_global_flags.keys():
		var bit := int(bit_k)
		if bit >= 0 and bit < 64 and bool(sys_global_flags[bit_k]):
			sys_buf[bit >> 3] = sys_buf[bit >> 3] | (1 << (bit & 7))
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
	var sys_global_flags: Dictionary = {}
	for bit in range(64):
		if (raw[bit >> 3] & (1 << (bit & 7))) != 0:
			sys_global_flags[bit] = true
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
		"sys_global_flags": sys_global_flags,
		"cg_ids": cg_ids,
		"unlocked_bgm": unlocked_bgm,
		"high_scores": high_scores,
		"read_intervals": rt,
	}


static func _build_default_snapshot() -> PackedByteArray:
	## Exact SR.exe srdata.c FUN_00404c00 + FUN_00404d4c + FUN_00404de8 default 0xE888 template.
	var snap := PackedByteArray()
	snap.resize(SNAPSHOT_SIZE)
	snap.fill(0)

	snap[0x948] = 11 # default month 11
	snap[0x949] = 1  # default day 1
	snap[0x94A] = 10 # default hour 10
	snap[0x94B] = 0
	snap.encode_s32(0x958, 100) # default rain intensity
	snap[0xDB0] = 1             # halted=1 in unused/default SnapshotB

	# FUN_00404d4c + FUN_00404de8 stage & audio defaults
	snap.encode_s32(0x13B8, 0)
	snap.encode_s32(0x13BC, 999)
	snap.encode_s32(0x13C0, 999)
	for i in range(6):
		snap.encode_s32(0x13C4 + i * 4, -1)
	snap[0x13E0] = 0
	snap[0x13E1] = 0
	snap[0x13E2] = 1
	snap[0x13E3] = 1
	snap[0x13E4] = 1
	snap.encode_s32(0x14EC, -1)
	snap.encode_s32(0x1848, 100)

	snap.encode_s32(0xE830, -1)  # bgm_id
	snap.encode_s32(0xE834, 100) # bgm_vol
	snap.encode_s32(0xE838, 100)
	snap.encode_s32(0xE844, 100)
	snap.encode_s32(0xE850, -1)  # se_id
	snap.encode_s32(0xE854, 100)
	snap.encode_s32(0xE868, -1)  # env_id
	snap.encode_s32(0xE86C, 100)
	snap.encode_s32(0xE880, -1)
	return snap


static func build_slot(
	codec: Object,
	month: int,
	day: int,
	hour: int,
	minute: int,
	rain: int,
	script_id: int,
	pc: int,
	flags_dict: Dictionary = {},
	extra: Dictionary = {}
) -> PackedByteArray:
	var snap_a := _build_default_snapshot()
	var snap_b := _build_default_snapshot()

	# Active save slot marker (FUN_00404f20)
	snap_a[0x0000] = 1

	for k in flags_dict.keys():
		var idx := int(k)
		if idx >= 0 and idx < 64:
			snap_a.encode_s32(0x44 + idx * 4, int(flags_dict[k]))

	snap_a[0x948] = month & 0xFF
	snap_a[0x949] = day & 0xFF
	snap_a[0x94A] = hour & 0xFF
	snap_a[0x94B] = minute & 0xFF
	snap_a.encode_s32(0x958, rain)

	var scene_alias := String(extra.get("scene_alias", ""))
	if not scene_alias.is_empty():
		var ab := scene_alias.to_ascii_buffer()
		for i in range(mini(15, ab.size())):
			snap_a[0x95C + i] = ab[i]

	snap_a.encode_s32(0xDA4, script_id)
	snap_a.encode_u32(0xDA8, int(extra.get("script_checksum", 0)))
	snap_a.encode_s32(0xDAC, pc)
	snap_a[0xDB0] = 0 # MUST be 0 (not halted) for SR.exe FUN_00424580 to resume!

	var bg_id := int(extra.get("bg_id", -1))
	if bg_id >= 0:
		snap_a.encode_s32(0x13B8, 2)
		snap_a.encode_s32(0x13BC, bg_id)
		snap_a.encode_s32(0x13C0, bg_id)
		snap_a[0x13E0] = 1
		snap_a[0x13E1] = 1
	var chars: Array = extra.get("chars", [-1, -1, -1])
	for ci in range(mini(3, chars.size())):
		var cid := int(chars[ci])
		snap_a.encode_s32(0x13C4 + ci * 4, cid)
		snap_a.encode_s32(0x13D0 + ci * 4, cid)

	if extra.has("line_idx"):
		snap_a.encode_s32(0x14EC, int(extra.get("line_idx", -1)))
	if extra.has("bgm_volume_pct"):
		snap_a.encode_s32(0x1848, clampi(int(extra.get("bgm_volume_pct", 100)), 0, 100))
	if extra.has("bgm_id"):
		snap_a.encode_s32(0xE830, int(extra.get("bgm_id", -1)))
	if extra.has("se_id"):
		snap_a.encode_s32(0xE850, int(extra.get("se_id", -1)))
	if extra.has("env_id"):
		snap_a.encode_s32(0xE868, int(extra.get("env_id", -1)))

	var raw := PackedByteArray()
	raw.append_array(snap_a)
	raw.append_array(snap_b)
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
	var alias_slice := raw.slice(0x95C, 0x95C + 16)
	var nul := alias_slice.find(0)
	if nul >= 0:
		alias_slice = alias_slice.slice(0, nul)
	var scene_alias := alias_slice.get_string_from_ascii().strip_edges()
	return {
		"ok": true,
		"raw_size": raw.size(),
		"compressed_size": blob.size() - 4,
		"month": raw[0x948],
		"day": raw[0x949],
		"hour": raw[0x94A],
		"minute": raw[0x94B],
		"rain": raw.decode_s32(0x958),
		"scene_alias": scene_alias,
		"script_id": raw.decode_s32(0xDA4),
		"script_checksum": raw.decode_u32(0xDA8),
		"pc": raw.decode_s32(0xDAC),
		"halted": raw[0xDB0] != 0,
		"bg_id": raw.decode_s32(0x13BC),
		"chars": [raw.decode_s32(0x13C4), raw.decode_s32(0x13C8), raw.decode_s32(0x13CC)],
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
