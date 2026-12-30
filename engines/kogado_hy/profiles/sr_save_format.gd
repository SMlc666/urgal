class_name HySaveFormat
extends RefCounted

## Bit-exact Symphonic Rain Save Codec (SRSys.sav & SR%02d.sav) using native UrgalHyCodec.
## - Magic: "SR10"
## - SRSys.sav: [4B "SR10"][u32 raw_size][TRangeEncode(0x3470 sys_buf + ReadIntervalTable)]
##   - Bytes 0x00..0x07: 64-bit global flag bitfield (FUN_00403bec(&DAT_005dcb84, bit), e.g., bit 0x3C = Music visibility and one Good End)
## - Native SR%02d.sav: [4B "SR10"][TRangeEncode(0xE888 SnapshotA + 0xE888 SnapshotB = 0x1D110 B)]
##   - Snapshot initialization follows SR.exe FUN_00404d4c + FUN_00404de8
##   - Script reload verification follows script_engine.c FUN_00424498 / FUN_0042432c (+0xDA4 script_id, +0xDA8 header+12 checksum, +0xDAC pc, +0xDB0 halted=0)
## - Urgal SR%02d.sav: URHY envelope containing the native slot and VM resume state.

const SAVE_MAGIC := "SR10"
# Same system state, but a distinct/versioned port envelope for wide PCs.
# Stock SR10 readers only understand four-byte (u16, u16) interval pairs.
const WIDE_SYSTEM_MAGIC := "URS1"
const MAX_SYSTEM_RAW_SIZE := 8 * 1024 * 1024
const MAX_RANGE_BYTES := 0xffffff
const MAX_SYSTEM_FILE_SIZE := 8 + MAX_RANGE_BYTES
const MAX_NATIVE_SLOT_SIZE := 4 + MAX_RANGE_BYTES
const MAX_READ_SCRIPTS := 65536
const MAX_READ_INTERVALS := 262144
const SYS_STRUCT_SIZE := 0x3470
# Native local ranking callbacks: Normal=0, Hard=1, Easy=2 (4504FD,
# 450579, 4505F1). The engine/config API is Easy, Normal, Hard.
const NATIVE_RANK_BANK := [2, 0, 1]
const MAX_RANK_SONGS := 256
const RANK_RECORD_SIZE := 16
const RANK_METADATA_SIZE := 12


static func default_rank_metadata() -> PackedByteArray:
	# 403CE5..403D23: zero auxiliary fields and four ASCII spaces.
	return PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 32, 32, 32, 32])


static func _rank_record_offset(slot: int, rank: int) -> int:
	return 0x418 + NATIVE_RANK_BANK[rank] * 0x1000 + slot * RANK_RECORD_SIZE
const SNAPSHOT_SIZE := 0xE888
const SLOT_RAW_SIZE := 0x1D110
const STACK_LIMIT := 256
const FRAME_LIMIT := 64
const FRAME_STRIDE := 24

# 404F20/404F24 and 435684: snapshot byte zero selects a dispatcher state.
enum ResumeKind { CLICK = 1, CHOICE = 2, MAP = 3, RHYTHM_RETURN = 4 }


static func build_srsys(
	codec: Object,
	cg_ids: Array[int],
	sys_global_flags: Dictionary,
	read_intervals: Dictionary = {},
	unlocked_bgm: Array[int] = [1],
	high_scores: Dictionary = {},
	rank_metadata: Dictionary = {}
) -> PackedByteArray:
	# The native table has no space for a 257th record. Never silently
	# discard a loaded score to make an oversized dictionary fit.
	if high_scores.size() > MAX_RANK_SONGS:
		return PackedByteArray()
	var sys_buf := PackedByteArray()
	sys_buf.resize(SYS_STRUCT_SIZE)
	sys_buf.fill(0)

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
		var code_str := String(sk)
		var ascii := code_str.to_ascii_buffer()
		for ci in range(mini(4, ascii.size())):
			sys_buf[0x18 + slot * 4 + ci] = ascii[ci]
		var scores: Array = high_scores[sk]
		var metadata: Array = rank_metadata.get(sk, [])
		for r in range(3):
			var at := _rank_record_offset(slot, r)
			var value := int(scores[r]) if r < scores.size() else 0
			# Preserve raw native words, including nonpositive signed records;
			# eligibility is distinct from wire representation.
			sys_buf.encode_u32(at, clampi(value, 0, 0xffffffff))
			var tail: PackedByteArray = metadata[r] if r < metadata.size() else default_rank_metadata()
			if tail.size() != RANK_METADATA_SIZE:
				return PackedByteArray()
			for i in range(RANK_METADATA_SIZE):
				sys_buf[at + 4 + i] = tail[i]
		slot += 1
	# Exact SR.exe 0x004270b0: sys_buf[0x3458 + track_id] = 1 for track_id in 1..20
	for tid in unlocked_bgm:
		if tid >= 1 and tid <= 20:
			sys_buf[0x3458 + tid] = 1

	var rt := _serialize_read_intervals(read_intervals)
	if rt.is_empty():
		return PackedByteArray()
	var raw := PackedByteArray()
	raw.append_array(sys_buf)
	raw.append_array(rt.bytes)

	var comp: PackedByteArray = codec.call("range_encode", raw)
	if not _valid_range_payload(comp, 0):
		return PackedByteArray()
	var out := PackedByteArray()
	out.append_array((WIDE_SYSTEM_MAGIC if rt.wide else SAVE_MAGIC).to_ascii_buffer())
	var sz_hdr := PackedByteArray()
	sz_hdr.resize(4)
	sz_hdr.encode_u32(0, raw.size())
	out.append_array(sz_hdr)
	out.append_array(comp)
	return out


static func parse_srsys(codec: Object, blob: PackedByteArray) -> Dictionary:
	if blob.size() < 8:
		return {"ok": false}
	var magic := blob.slice(0, 4).get_string_from_ascii()
	if magic not in [SAVE_MAGIC, WIDE_SYSTEM_MAGIC] or not _valid_range_payload(blob, 8):
		return {"ok": false}
	var raw_size := blob.decode_u32(4)
	if raw_size < SYS_STRUCT_SIZE or raw_size > MAX_SYSTEM_RAW_SIZE:
		return {"ok": false}
	var raw: PackedByteArray = codec.call("range_decode", blob.slice(8), raw_size)
	if raw.size() != raw_size:
		return {"ok": false}
	var rt := _parse_read_intervals(raw.slice(SYS_STRUCT_SIZE), magic == WIDE_SYSTEM_MAGIC)
	if not rt.ok:
		return {"ok": false}

	var sys_global_flags: Dictionary = {}
	for bit in range(64):
		if (raw[bit >> 3] & (1 << (bit & 7))) != 0:
			sys_global_flags[bit] = true
	var cg_ids: Array[int] = []
	for i in range(128):
		if (raw[8 + (i >> 3)] & (1 << (i & 7))) != 0:
			cg_ids.append(i)
	var high_scores: Dictionary = {}
	var rank_metadata: Dictionary = {}
	for slot in range(MAX_RANK_SONGS):
		if raw[0x18 + slot * 4] == 0:
			break
		var code_bytes := raw.slice(0x18 + slot * 4, 0x18 + slot * 4 + 4)
		var nul := code_bytes.find(0)
		if nul >= 0:
			code_bytes = code_bytes.slice(0, nul)
		var code_str := code_bytes.get_string_from_ascii()
		if not code_str.is_empty():
			var scores: Array = []
			var metadata: Array = []
			for r in range(3):
				var at := _rank_record_offset(slot, r)
				scores.append(raw.decode_u32(at))
				metadata.append(raw.slice(at + 4, at + RANK_RECORD_SIZE))
			high_scores[code_str] = scores
			rank_metadata[code_str] = metadata
	var unlocked_bgm: Array[int] = []
	for tid in range(1, 21):
		if 0x3458 + tid < raw.size() and raw[0x3458 + tid] != 0:
			unlocked_bgm.append(tid)
	return {
		"ok": true,
		"raw_size": raw_size,
		"compressed_size": blob.size() - 8,
		"sys_global_flags": sys_global_flags,
		"cg_ids": cg_ids,
		"unlocked_bgm": unlocked_bgm,
		"high_scores": high_scores,
		"rank_metadata": rank_metadata,
		"read_intervals": rt.intervals,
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
	snap.encode_s32(0xE850, -1)  # active_env_id
	snap.encode_s32(0xE854, 100)
	snap.encode_s32(0xE868, -1)  # rain id
	snap.encode_s32(0xE86C, 100)
	snap.encode_s32(0xE880, -1)
	return snap


# SR 004266fc / 00426708 (BG_BLACK / BG_WHITE) pass 998 / 999
# to 004276d0; 004278a8 commits that pending id unchanged.
static func _native_background(bg: int) -> int:
	if bg == -2:
		return 998
	if bg == -3 or bg == -1:
		return 999
	return bg


static func runtime_background(bg: int) -> int:
	return -2 if bg == 998 else -3 if bg == 999 else bg


# SR.exe state base 005DFFF4. 004263F1 persists only looping BGM;
# 0042660A copies the environment id and its pending pair into active state.
# E868 is the selected rain audio pair, not the overlay flag or level.
const CHANNEL_FIELDS := {
	"text_speed": 0x1848, "looping_bgm_id": 0xE830, "bgm_volume_pct": 0xE834,
	"voice_volume_pct": 0xE838, "se_volume_pct": 0xE844, "active_env_id": 0xE850,
	"env_volume_pct": 0xE854, "rain_audio_id": 0xE868, "rain_volume_pct": 0xE86C,
}
const CHANNEL_PAIRS := {
	"pending_voice_pair": 0xE83C, "pending_se_pair": 0xE848,
	"active_env_pair": 0xE858, "pending_env_pair": 0xE860,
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
	flags_dict: Dictionary = {},
	extra: Dictionary = {}
) -> PackedByteArray:
	var snap_a := _build_default_snapshot()
	var snap_b := _build_default_snapshot()

	# Existing Urgal saves use the click envelope and a digest-bound
	# resume state for non-native waits. Do not emit incomplete native choices.
	snap_a[0] = ResumeKind.CLICK

	# 00404f28/00404fa4: local flags are bits, not the signed variable bank.
	for k in flags_dict:
		var idx := int(k)
		if idx >= 0 and idx < 512 and int(flags_dict[k]) != 0:
			snap_a[1 + (idx >> 3)] |= 1 << (idx & 7)
	var values: PackedInt32Array = extra.get("vars", PackedInt32Array())
	for i in range(mini(64, values.size())):
		snap_a.encode_s32(0x44 + i * 4, values[i])
	snap_a.encode_s32(0x944, int(extra.get("ret_reg", 0)))

	# 00405ad8/00405b4c and 00405c5c: signed stack and six-dword call frames.
	var stack: Array = extra.get("stack", [])
	var frames: Array = extra.get("frames", [])
	if stack.size() > STACK_LIMIT or frames.size() > FRAME_LIMIT:
		return PackedByteArray()
	for i in range(stack.size()):
		snap_a.encode_s32(0x99C + i * 4, stack[i])
	# 00405b4c decrements SP without erasing the underlying fixed array.
	# RET can later raise SP back above its current value (00425ad8).
	var dormant: PackedInt32Array = extra.get("dormant", PackedInt32Array())
	if stack.size() + dormant.size() > STACK_LIMIT:
		return PackedByteArray()
	for i in range(dormant.size()):
		snap_a.encode_s32(0x99C + (stack.size() + i) * 4, dormant[i])
	snap_a.encode_s32(0xD9C, int(extra.get("stack_base", 0)))
	snap_a.encode_s32(0xDA0, stack.size())
	for i in range(frames.size()):
		var frame: PackedInt32Array = frames[i]
		if frame.size() != 6:
			return PackedByteArray()
		for j in range(6):
			snap_a.encode_s32(0xDB4 + i * FRAME_STRIDE + j * 4, frame[j])
	snap_a.encode_s32(0x13B4, frames.size())

	snap_a[0x948] = month & 0xFF
	snap_a[0x949] = day & 0xFF
	snap_a[0x94A] = hour & 0xFF
	snap_a[0x94B] = minute & 0xFF
	var remainder := int(extra.get("calendar_remainder_ms",0))
	if remainder < 0 or remainder >= HyScriptCalendar.MINUTE_MS:
		return PackedByteArray()
	snap_a.encode_s32(0x94C,remainder)
	var limit: Vector4i = extra.get("calendar_limit",Vector4i.ZERO)
	if HyScriptCalendar.valid_limit(limit):
		for i in range(4):
			snap_a[0x954 + i] = limit[i]
	snap_a.encode_s32(0x958, rain)

	var scene_alias := String(extra.get("scene_alias", ""))
	if not scene_alias.is_empty():
		var ab := scene_alias.to_ascii_buffer()
		for i in range(mini(15, ab.size())):
			snap_a[0x95C + i] = ab[i]

	snap_a.encode_s32(0xDA4, script_id)
	snap_a.encode_u32(0xDA8, int(extra.get("script_checksum", 0)))
	snap_a.encode_s32(0xDAC, pc)
	snap_a[0xDB0] = 1 if bool(extra.get("halted", false)) else 0

	var bg_id := int(extra.get("bg_id", -1))
	snap_a.encode_s32(0x13B8, int(extra.get("place_id", 2 if bg_id != -1 else 0)))
	if bg_id != -1:
		snap_a.encode_s32(0x13BC, _native_background(bg_id))
		snap_a.encode_s32(0x13C0, _native_background(bg_id))
	if extra.has("map_enabled"):
		# 426D2C: store sixteen raw bytes, not the ten-button projection.
		var mask: Array = extra.map_enabled
		var place := int(extra.get("place_id", -1))
		if mask.size() != 16 or place < 0 or place > 5 or stack.size() >= STACK_LIMIT:
			return PackedByteArray()
		snap_a[0] = ResumeKind.MAP
		snap_a[0xDB1] = 1
		# 405524: original stage time variant, independent of place.
		var period := 2 if hour < 6 or hour >= 19 else 3 if hour < 10 else 1 if hour >= 17 else 0
		snap_a.encode_s32(0x950, period)
		for i in range(16):
			if not mask[i] is bool:
				return PackedByteArray()
			snap_a[0xE870 + i] = int(mask[i])
	snap_a[0x13E0] = int(bool(extra.get("novel_mode", false)))
	snap_a[0x13E1] = int(bool(extra.get("message_visible", false)))
	snap_a[0x13E5] = int(bool(extra.get("dispatch_override", false)))
	snap_a.encode_s32(0x13E8, int(extra.get("place_label_id", 0)))
	if extra.has("pending_bg"):
		var pending := int(extra.pending_bg)
		snap_a.encode_s32(0x13C0, _native_background(pending))
	var chars: Array = extra.get("chars", [-1, -1, -1])
	var pending_chars: Array = extra.get("pending_chars", chars)
	for ci in range(mini(3, chars.size())):
		var cid := int(chars[ci])
		snap_a.encode_s32(0x13C4 + ci * 4, cid)
		snap_a.encode_s32(0x13D0 + ci * 4, int(pending_chars[ci]))
	snap_a.encode_s32(0x13DC, int(extra.get("char_shift", 0)))
	for key in ["screen_fx1", "screen_fx2", "rain_active"]:
		if extra.has(key):
			var offset := 0x13E2 + ["screen_fx1", "screen_fx2", "rain_active"].find(key)
			snap_a[offset] = int(bool(extra[key]))

	if extra.has("line_idx"):
		snap_a.encode_s32(0x14EC, int(extra.get("line_idx", -1)))
	for key in CHANNEL_FIELDS:
		if extra.has(key):
			snap_a.encode_s32(CHANNEL_FIELDS[key], int(extra[key]))
	for key in CHANNEL_PAIRS:
		if extra.has(key):
			var pair: Vector2i = extra[key]
			snap_a.encode_s32(CHANNEL_PAIRS[key], pair.x)
			snap_a.encode_s32(CHANNEL_PAIRS[key] + 4, pair.y)

	var raw := PackedByteArray()
	raw.append_array(snap_a)
	raw.append_array(snap_b)
	var comp: PackedByteArray = codec.call("range_encode", raw)
	var out := PackedByteArray()
	out.append_array(SAVE_MAGIC.to_ascii_buffer())
	out.append_array(comp)
	return out


const HISTORY_ROWS := 1000
const ROW_BYTES := 53


static func _decode_row(raw: PackedByteArray, offset: int) -> Dictionary:
	var row := raw.slice(offset, offset + ROW_BYTES)
	var end := row.find(0)
	if end < 0:
		return {"ok": false}
	return UrgalCp932Decoder.decode_to_utf8(row.slice(0, end))


static func _parse_native_text(raw: PackedByteArray) -> Dictionary:
	# 406088/406198, 43561A: active rows through the current row inclusive.
	# +13EC (pending reveal) and +14F0 (read marker) are not display bytes.
	var last := raw.decode_s32(0x1844)
	var head := raw.decode_s32(0xE754)
	var tail := raw.decode_s32(0xE758)
	if last < 0 or last >= 16 or head < 0 or head >= HISTORY_ROWS or tail < 0 or tail >= HISTORY_ROWS:
		return {}
	var active := PackedStringArray()
	for i in range(last + 1):
		var row := _decode_row(raw, 0x14F1 + i * ROW_BYTES)
		if not row.ok:
			return {}
		active.append(row.text)
	# 4064D0/4065FC: inclusive physical cursors. Ignore dormant cells.
	var history := PackedStringArray()
	for i in range(posmod(tail - head, HISTORY_ROWS) + 1):
		var row := _decode_row(raw, 0x184C + ((head + i) % HISTORY_ROWS) * ROW_BYTES)
		if not row.ok:
			return {}
		history.append(row.text)
	if history.size() == 1 and history[0].is_empty():
		history.clear() # initialized, no text yet
	return {"message": "\n".join(active), "history": history}


# URHY v1: magic, three LE u32s (version, SR10 length, state length), then
# the two payloads and SHA-256 of everything before the digest. A distinct
# prefix prevents a truncated checkpoint from becoming a bare native save.
const CHECKPOINT_MAGIC := "URHY"
const CHECKPOINT_VERSION := 1
const HEADER_SIZE := 16
const DIGEST_SIZE := 32
const MAX_STATE_SIZE := 16 * 1024 * 1024
const MAX_CHECKPOINT_SIZE := HEADER_SIZE + MAX_NATIVE_SLOT_SIZE + MAX_STATE_SIZE + DIGEST_SIZE


static func slot_digest(raw: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(raw)
	return ctx.finish()


static func _valid_payload_sizes(native_size: int, state_size: int) -> bool:
	# The native range stream ends with a 24-bit encoded byte count.
	return native_size >= 7 and native_size <= MAX_NATIVE_SLOT_SIZE and state_size > 0 and state_size <= MAX_STATE_SIZE


static func _valid_range_payload(blob: PackedByteArray, prefix_size: int) -> bool:
	# The encoder writes the total compressed byte count in its final three
	# bytes. Reject incomplete framing before copying its payload or allocating
	# a decoded buffer; the native decoder also verifies the EOS symbol.
	var n := blob.size()
	var count := n - prefix_size
	return count >= 3 and count <= MAX_RANGE_BYTES \
		and (blob[n - 3] << 16 | blob[n - 2] << 8 | blob[n - 1]) == count


static func _valid_native_payload(slot: PackedByteArray) -> bool:
	return slot.slice(0, 4) == SAVE_MAGIC.to_ascii_buffer() and _valid_range_payload(slot, 4)


static func pack_checkpoint(native_slot: PackedByteArray, state: PackedByteArray) -> PackedByteArray:
	if not _valid_payload_sizes(native_slot.size(), state.size()) or not _valid_native_payload(native_slot):
		return PackedByteArray()
	var blob := CHECKPOINT_MAGIC.to_ascii_buffer()
	blob.resize(HEADER_SIZE)
	blob.encode_u32(4, CHECKPOINT_VERSION)
	blob.encode_u32(8, native_slot.size())
	blob.encode_u32(12, state.size())
	blob.append_array(native_slot)
	blob.append_array(state)
	blob.append_array(slot_digest(blob))
	return blob


static func unpack_checkpoint(blob: PackedByteArray) -> Dictionary:
	if blob.size() < HEADER_SIZE + DIGEST_SIZE or blob.slice(0, 4) != CHECKPOINT_MAGIC.to_ascii_buffer() \
			or blob.decode_u32(4) != CHECKPOINT_VERSION:
		return {}
	var native_size := blob.decode_u32(8)
	var state_size := blob.decode_u32(12)
	var end := HEADER_SIZE + native_size + state_size
	if not _valid_payload_sizes(native_size, state_size) or end + DIGEST_SIZE != blob.size():
		return {}
	var native_slot := blob.slice(HEADER_SIZE, HEADER_SIZE + native_size)
	if not _valid_native_payload(native_slot) or slot_digest(blob.slice(0, end)) != blob.slice(end):
		return {}
	return {"native_slot": native_slot, "state": blob.slice(HEADER_SIZE + native_size, end)}


static func parse_slot(codec: Object, blob: PackedByteArray, with_text: bool = false) -> Dictionary:
	if blob.slice(0, 4) == CHECKPOINT_MAGIC.to_ascii_buffer():
		var checkpoint := unpack_checkpoint(blob)
		if checkpoint.is_empty():
			return {"ok": false}
		blob = checkpoint.native_slot
	if not _valid_native_payload(blob):
		return {"ok": false}
	var raw: PackedByteArray = codec.call("range_decode", blob.slice(4), SLOT_RAW_SIZE)
	if raw.size() != SLOT_RAW_SIZE:
		return {"ok": false}
	var depth := raw.decode_s32(0xDA0)
	var base := raw.decode_s32(0xD9C)
	var count := raw.decode_s32(0x13B4)
	if raw[0] < ResumeKind.CLICK or raw[0] > ResumeKind.RHYTHM_RETURN:
		return {"ok": false}
	if base < 0 or depth < base or depth > STACK_LIMIT or count < 0 or count > FRAME_LIMIT:
		return {"ok": false}
	var choices := PackedStringArray()
	var map_enabled: Array[bool] = []
	if raw[0xDB1] > 1:
		return {"ok": false}
	if raw[0] == ResumeKind.MAP:
		# 405904/405914: caller's 76/77 register, not the requested map tag.
		if raw.decode_s32(0x13B8) < 0 or raw.decode_s32(0x13B8) > 5:
			return {"ok": false}
		# 426CD4..426D28 write 16 independent booleans, even for the
		# six tags with no corresponding button. Keep the raw projection.
		for i in range(16):
			if raw[0xE870 + i] > 1:
				return {"ok": false}
			map_enabled.append(raw[0xE870 + i] != 0)
	elif raw[0] == ResumeKind.CHOICE:
		# 406940 / 435684: four independent, NUL-terminated CP932 rows.
		for i in range(4):
			var decoded := _decode_row(raw, 0xE75C + ROW_BYTES * i)
			if not decoded.ok:
				return {"ok": false}
			choices.append(decoded.text)
	var native_text := _parse_native_text(raw) if with_text else {}
	if with_text and native_text.is_empty():
		return {"ok": false}
	var nonzero_flags := {}
	for i in range(512):
		if raw[1 + (i >> 3)] & (1 << (i & 7)):
			nonzero_flags[i] = 1
	var values := PackedInt32Array()
	for i in range(64):
		values.append(raw.decode_s32(0x44 + i * 4))
	var stack: Array[int] = []
	for i in range(depth):
		stack.append(raw.decode_s32(0x99C + i * 4))
	var frames: Array[PackedInt32Array] = []
	var high_water := depth
	for i in range(count):
		var frame := PackedInt32Array()
		for j in range(6):
			frame.append(raw.decode_s32(0xDB4 + i * FRAME_STRIDE + j * 4))
		if frame[3] < 0 or frame[4] < frame[3] or frame[4] > STACK_LIMIT:
			return {"ok": false}
		frames.append(frame)
		high_water = maxi(high_water, frame[4])
	var dormant := PackedInt32Array()
	for i in range(depth, high_water):
		dormant.append(raw.decode_s32(0x99C + i * 4))
	var alias_slice := raw.slice(0x95C, 0x95C + 16)
	var nul := alias_slice.find(0)
	if nul >= 0:
		alias_slice = alias_slice.slice(0, nul)
	var scene_alias := alias_slice.get_string_from_ascii().strip_edges()
	var channels := {}
	for key in CHANNEL_FIELDS:
		channels[key] = raw.decode_s32(CHANNEL_FIELDS[key])
	for key in CHANNEL_PAIRS:
		var offset: int = CHANNEL_PAIRS[key]
		channels[key] = Vector2i(raw.decode_s32(offset), raw.decode_s32(offset + 4))
	return {
		"ok": true, "channels": channels, "native_text": native_text,
		"choices": choices, "map_enabled": map_enabled, "place_id": raw.decode_s32(0x13B8),
		"resume_kind": raw[0], "pending_result": raw[0xDB1] != 0,
		"raw_size": raw.size(),
		"compressed_size": blob.size() - 4,
		"month": raw[0x948],
		"day": raw[0x949],
		"hour": raw[0x94A],
		"minute": raw[0x94B],
		"calendar_remainder_ms": _calendar_remainder(raw),
		"calendar_limit": _calendar_limit(raw),
		"rain": raw.decode_s32(0x958),
		"scene_alias": scene_alias,
		"script_id": raw.decode_s32(0xDA4),
		"script_checksum": raw.decode_u32(0xDA8),
		"pc": raw.decode_s32(0xDAC),
		"halted": raw[0xDB0] != 0,
		"bg_id": raw.decode_s32(0x13BC),
		"chars": [raw.decode_s32(0x13C4), raw.decode_s32(0x13C8), raw.decode_s32(0x13CC)],
		"nonzero_flags": nonzero_flags,
		"vars": values, "stack": stack, "dormant": dormant, "stack_base": base, "frames": frames,
		"ret_reg": raw.decode_s32(0x944),
		"pending_bg": raw.decode_s32(0x13C0),
		"pending_chars": [raw.decode_s32(0x13D0), raw.decode_s32(0x13D4), raw.decode_s32(0x13D8)],
		"char_shift": raw.decode_s32(0x13DC),
		"dispatch_override": raw[0x13E5] != 0,
		"place_label_id": raw.decode_s32(0x13E8),
		"novel_mode": raw[0x13E0] != 0, "message_visible": raw[0x13E1] != 0,
		"screen_fx1": raw[0x13E2] != 0, "screen_fx2": raw[0x13E3] != 0,
		"rain_active": raw[0x13E4] != 0,
	}


static func _serialize_read_intervals(scripts_dict: Dictionary) -> Dictionary:
	if scripts_dict.size() > MAX_READ_SCRIPTS:
		return {}
	var wide := false
	var pairs := 0
	for sid in scripts_dict:
		if not sid is int or sid < 0 or sid > 0xffffffff or not scripts_dict[sid] is Array:
			return {}
		var ivs: Array = scripts_dict[sid]
		if ivs.size() > MAX_READ_INTERVALS - pairs:
			return {}
		pairs += ivs.size()
		for iv in ivs:
			if not iv is Array or iv.size() != 2 or not iv[0] is int or not iv[1] is int \
					or iv[0] < 0 or iv[1] < iv[0] or iv[1] > 0xffffffff:
				return {}
			wide = wide or iv[1] > 0xffff
	var stride := 8 if wide else 4
	var total := 8 + scripts_dict.size() * 12 + pairs * stride
	if total > MAX_SYSTEM_RAW_SIZE - SYS_STRUCT_SIZE:
		return {}
	var out := PackedByteArray()
	if out.resize(total) != OK:
		return {}
	out.encode_u32(0, total)
	out.encode_u32(4, scripts_dict.size())
	var off := 8
	var keys := scripts_dict.keys()
	keys.sort()
	for sid in keys:
		var ivs: Array = scripts_dict[sid]
		out.encode_u32(off, ivs.size() * stride)
		out.encode_u32(off + 4, sid)
		out.encode_u32(off + 8, 0)
		off += 12
		for iv in ivs:
			if wide:
				out.encode_u32(off, iv[0])
				out.encode_u32(off + 4, iv[1])
			else:
				out.encode_u16(off, iv[0])
				out.encode_u16(off + 2, iv[1])
			off += stride
	return {"bytes": out, "wide": wide}


static func _parse_read_intervals(data: PackedByteArray, wide: bool) -> Dictionary:
	var out := {}
	if data.is_empty() and not wide:
		return {"ok": true, "intervals": out}
	if data.size() < 8 or data.decode_u32(0) != data.size():
		return {"ok": false}
	var script_cnt := data.decode_u32(4)
	@warning_ignore("integer_division")
	if script_cnt > MAX_READ_SCRIPTS or script_cnt > (data.size() - 8) / 12:
		return {"ok": false}
	var stride := 8 if wide else 4
	var off := 8
	var pair_count := 0
	for _i in script_cnt:
		if off > data.size() - 12:
			return {"ok": false}
		var ibytes := data.decode_u32(off)
		var sid := data.decode_u32(off + 4)
		off += 12
		if ibytes % stride != 0 or ibytes > data.size() - off or out.has(sid):
			return {"ok": false}
		@warning_ignore("integer_division")
		var count := ibytes / stride
		if count > MAX_READ_INTERVALS - pair_count:
			return {"ok": false}
		pair_count += count
		var ivs: Array = []
		for _j in count:
			var first := data.decode_u32(off) if wide else data.decode_u16(off)
			var last := data.decode_u32(off + 4) if wide else data.decode_u16(off + 2)
			if last < first:
				return {"ok": false}
			ivs.append([first, last])
			off += stride
		out[sid] = ivs
	return {"ok": off == data.size(), "intervals": out}


static func _calendar_remainder(raw: PackedByteArray) -> int:
	var value := raw.decode_s32(0x94C)
	return value if value >= 0 and value < HyScriptCalendar.MINUTE_MS else 0


static func _calendar_limit(raw: PackedByteArray) -> Vector4i:
	var value := Vector4i(raw[0x954],raw[0x955],raw[0x956],raw[0x957])
	return value if HyScriptCalendar.valid_limit(value) else Vector4i.ZERO
