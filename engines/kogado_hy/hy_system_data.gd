class_name HySystemData
extends RefCounted

## Persistent Symphonic Rain Global System Data (SRSys.sav).
## Preserves native SR10 persistence when intervals fit, and uses URS1 for wider PCs:
## - 64-bit global flags bitfield (bytes 0..7, FUN_00403bec, e.g. bit 0x3C = Music visibility and one Good End)
## - CG Album unlock bitmask (0..127)
## - Album ending counts are projections of those global flags, not another field.
## - Per-script Read-Text Intervals (for Skip-Read & completion tracking)

const SRSYS_FILENAME := "SRSys.sav"

var unlocked_cgs: Array[int] = []
var sys_global_flags: Dictionary = {} # bit_index (0..63) -> bool
# 403B51..403B6B: a fresh system has only SR01. A loaded file owns all 20 bytes.
var unlocked_bgm: Array[int] = [1]
var high_scores: Dictionary = {} # song_code -> [easy, normal, hard], raw u32
# Per-rank 8 opaque native bytes and 4 initials bytes, same API ordering.
var rank_metadata: Dictionary = {}
# Untagged native-shaped intervals are preserved, not used as authored IDs.
var read_intervals: Dictionary = {} # script_id (int) -> Array of [start_line, end_line]
var authored_reads := preload("res://engines/kogado_hy/hy_authored_read_ledger.gd").new()
var dirty: bool = false


func reset() -> void:
	unlocked_cgs.clear()
	sys_global_flags.clear()
	unlocked_bgm.assign([1])
	high_scores.clear()
	rank_metadata.clear()
	read_intervals.clear()
	authored_reads.load_from(null)
	dirty = false


func load_from_sandbox(codec: Object, saves: UrgalSaveSandbox) -> bool:
	reset()
	authored_reads.load_from(saves)
	if codec == null or saves == null or not saves.has_file(SRSYS_FILENAME):
		return false
	var raw := saves.read_bytes(SRSYS_FILENAME, HySaveFormat.MAX_SYSTEM_FILE_SIZE)
	var parsed := HySaveFormat.parse_srsys(codec, raw)
	if not bool(parsed.get("ok", false)):
		return false
	for cg in parsed.get("cg_ids", []):
		var id := int(cg)
		if id >= 0 and id < 128 and not unlocked_cgs.has(id):
			unlocked_cgs.append(id)
	var gf: Dictionary = parsed.get("sys_global_flags", {})
	for bit_k in gf.keys():
		if bool(gf[bit_k]):
			sys_global_flags[int(bit_k)] = true
	unlocked_bgm.clear()
	for bid in parsed.get("unlocked_bgm", []):
		var id := int(bid)
		if id >= 1 and id <= 20 and not unlocked_bgm.has(id):
			unlocked_bgm.append(id)
	var hs: Dictionary = parsed.get("high_scores", {})
	for k in hs.keys():
		high_scores[String(k)] = hs[k]
	rank_metadata = parsed.rank_metadata
	var rt: Dictionary = parsed.get("read_intervals", {})
	for k in rt.keys():
		read_intervals[int(k)] = rt[k]
	dirty = false
	return true


func save_to_sandbox(codec: Object, saves: UrgalSaveSandbox) -> Error:
	if codec == null or saves == null:
		return ERR_INVALID_PARAMETER
	var packed := HySaveFormat.build_srsys(codec, unlocked_cgs, sys_global_flags, read_intervals, unlocked_bgm, high_scores, rank_metadata)
	if packed.is_empty():
		return ERR_INVALID_DATA
	var err := saves.write_bytes_atomic(SRSYS_FILENAME, packed)
	if err == OK:
		dirty = false
	return err


func has_global_flag(bit_idx: int) -> bool:
	return bool(sys_global_flags.get(bit_idx, false))


func set_global_flag(bit_idx: int, enabled: bool = true) -> void:
	if bit_idx < 0 or bit_idx >= 64:
		return
	if bool(sys_global_flags.get(bit_idx, false)) != enabled:
		if enabled:
			sys_global_flags[bit_idx] = true
		else:
			sys_global_flags.erase(bit_idx)
		dirty = true


func unlock_cg(cg_idx: int) -> bool:
	if cg_idx < 0 or cg_idx >= 128:
		return false
	if unlocked_cgs.has(cg_idx):
		return false
	unlocked_cgs.append(cg_idx)
	unlocked_cgs.sort()
	dirty = true
	return true


func is_cg_unlocked(cg_idx: int) -> bool:
	return unlocked_cgs.has(cg_idx)


# SR.exe 45290E..4529DD calls 403BEC once per bit; GoodEndNum (+BC)
# and BadEndNum (+C4) count flagged routes even when several share a byte.
# 3C also enables Title Music. 3D selects SideWin but adds no ending.
const GOOD_END_BITS: Array[int] = [0x3C, 0x3B, 0x3A, 0x38, 0x36, 0x34]
const BAD_END_BITS: Array[int] = [0x39, 0x37, 0x35]


func _count_flags(bits: Array[int]) -> int:
	var count := 0
	for bit in bits:
		if has_global_flag(bit):
			count += 1
	return count


func get_good_end_count() -> int:
	return _count_flags(GOOD_END_BITS)


func get_bad_end_count() -> int:
	return _count_flags(BAD_END_BITS)


func mark_line_read(script_id: int, line_idx: int) -> void:
	if script_id <= 0 or line_idx < 0:
		return
	var ivs: Array = read_intervals.get(script_id, [])
	for i in range(ivs.size()):
		var a := int(ivs[i][0])
		var b := int(ivs[i][1])
		if line_idx >= a and line_idx <= b:
			return
		if line_idx == b + 1:
			ivs[i] = [a, line_idx]
			read_intervals[script_id] = ivs
			dirty = true
			return
		if line_idx == a - 1:
			ivs[i] = [line_idx, b]
			read_intervals[script_id] = ivs
			dirty = true
			return
	ivs.append([line_idx, line_idx])
	read_intervals[script_id] = ivs
	dirty = true


func is_line_read(script_id: int, line_idx: int) -> bool:
	var ivs: Array = read_intervals.get(script_id, [])
	for iv in ivs:
		if line_idx >= int(iv[0]) and line_idx <= int(iv[1]):
			return true
	return false


func unlock_bgm(track_id: int) -> bool:
	if track_id < 1 or track_id > 20:
		return false
	if unlocked_bgm.has(track_id):
		return false
	unlocked_bgm.append(track_id)
	unlocked_bgm.sort()
	dirty = true
	return true


func is_bgm_unlocked(track_id: int) -> bool:
	return unlocked_bgm.has(track_id)


func record_song_score(song_code: String, rank: int, score_val: int) -> bool:
	if song_code.is_empty() or rank < 0 or rank > 2 or score_val <= 0 or score_val > 0x7fffffff:
		return false
	# No recovered eviction policy for the full native table; an existing
	# identity can still improve, a new one cannot displace a saved record.
	if not high_scores.has(song_code) and high_scores.size() >= HySaveFormat.MAX_RANK_SONGS:
		return false
	var arr: Array = high_scores.get(song_code, [0, 0, 0])
	while arr.size() < 3:
		arr.append(0)
	if score_val > get_song_high_score(song_code, rank):
		arr[rank] = score_val
		high_scores[song_code] = arr
		dirty = true
		return true
	return false


func get_song_high_score(song_code: String, rank: int) -> int:
	if rank < 0 or rank > 2:
		return 0
	var arr: Array = high_scores.get(song_code, [])
	if rank < arr.size():
		var raw := int(arr[rank])
		# 404494 / 44F28A: the native record must be positive signed i32.
		return raw if raw > 0 and raw <= 0x7fffffff else 0
	return 0


func get_song_ranking_initials(song_code: String, rank: int) -> PackedByteArray:
	var records: Array = rank_metadata.get(song_code, [])
	if rank >= 0 and rank < records.size():
		var record: PackedByteArray = records[rank]
		if record.size() == HySaveFormat.RANK_METADATA_SIZE:
			return record.slice(8, 12)
	return HySaveFormat.default_rank_metadata().slice(8, 12)
