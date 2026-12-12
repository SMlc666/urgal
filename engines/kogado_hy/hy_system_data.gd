class_name HySystemData
extends RefCounted

## Persistent Symphonic Rain Global System Data (SRSys.sav).
## Wraps HySaveFormat.build_srsys / parse_srsys for bit-exact SR10 persistence:
## - 64-bit global flags bitfield (bytes 0..7, FUN_00403bec, e.g. bit 0x3C = Al Fine unlock)
## - CG Album unlock bitmask (0..127)
## - Route Clear / Ending flags (0..7: 0..5 Good Ends, 6..7 Bad Ends)
## - Per-script Read-Text Intervals (for Skip-Read & completion tracking)

const SRSYS_FILENAME := "SRSys.sav"

var unlocked_cgs: Array[int] = []
var clear_flags: Array[int] = []
var sys_global_flags: Dictionary = {} # bit_index (0..63) -> bool
var unlocked_bgm: Array[int] = []
var high_scores: Dictionary = {} # song_code -> [easy, normal, hard]
var read_intervals: Dictionary = {} # script_id (int) -> Array of [start_line, end_line]
var dirty: bool = false


func reset() -> void:
	unlocked_cgs.clear()
	clear_flags.clear()
	sys_global_flags.clear()
	unlocked_bgm.clear()
	high_scores.clear()
	read_intervals.clear()
	dirty = false


func load_from_sandbox(codec: Object, saves: UrgalSaveSandbox) -> bool:
	reset()
	if codec == null or saves == null or not saves.has_file(SRSYS_FILENAME):
		return false
	var raw := saves.read_bytes(SRSYS_FILENAME)
	var parsed := HySaveFormat.parse_srsys(codec, raw)
	if not bool(parsed.get("ok", false)):
		return false
	for cg in parsed.get("cg_ids", []):
		var id := int(cg)
		if id >= 0 and id < 128 and not unlocked_cgs.has(id):
			unlocked_cgs.append(id)
	for cf in parsed.get("clear_flags", []):
		var id := int(cf)
		if id >= 0 and id < 8 and not clear_flags.has(id):
			clear_flags.append(id)
	var gf: Dictionary = parsed.get("sys_global_flags", {})
	for bit_k in gf.keys():
		if bool(gf[bit_k]):
			sys_global_flags[int(bit_k)] = true
	for bid in parsed.get("unlocked_bgm", []):
		var id := int(bid)
		if id >= 1 and id <= 20 and not unlocked_bgm.has(id):
			unlocked_bgm.append(id)
	var hs: Dictionary = parsed.get("high_scores", {})
	for k in hs.keys():
		high_scores[String(k)] = hs[k]
	var rt: Dictionary = parsed.get("read_intervals", {})
	for k in rt.keys():
		read_intervals[int(k)] = rt[k]
	dirty = false
	return true


func save_to_sandbox(codec: Object, saves: UrgalSaveSandbox) -> Error:
	if codec == null or saves == null:
		return ERR_INVALID_PARAMETER
	var packed := HySaveFormat.build_srsys(codec, unlocked_cgs, clear_flags, read_intervals, unlocked_bgm, high_scores, sys_global_flags)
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


func unlock_ending(ending_id: int) -> bool:
	if ending_id < 0 or ending_id >= 8:
		return false
	if clear_flags.has(ending_id):
		return false
	clear_flags.append(ending_id)
	clear_flags.sort()
	dirty = true
	return true


func get_good_end_count() -> int:
	var n := 0
	for cf in clear_flags:
		if cf >= 0 and cf <= 5:
			n += 1
	return n


func get_bad_end_count() -> int:
	var n := 0
	for cf in clear_flags:
		if cf >= 6 and cf <= 7:
			n += 1
	return n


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
	if song_code.is_empty() or rank < 0 or rank > 2 or score_val <= 0:
		return false
	var arr: Array = high_scores.get(song_code, [0, 0, 0])
	while arr.size() < 3:
		arr.append(0)
	if score_val > int(arr[rank]):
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
		return int(arr[rank])
	return 0
