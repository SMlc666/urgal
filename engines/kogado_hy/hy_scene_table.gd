class_name HySceneTable
extends RefCounted

## Generic Kogado Hy Engine Binary Scene Index Parser (Script.pak/Scene).
## Evidenced directly from Script.pak/Scene binary layout:
##   Header (8 B): [u32 data_size][u32 entry_count]
##   Entry (32 B): [u16 entry_size=32][u16 name_len][u32 script_id][u32 start_pc]
##                 [u16 start_mmdd][u16 start_hhmm][u16 limit_mmdd][u16 limit_hhmm][char name[12]]

var entries_by_name: Dictionary = {} # lowercase alias -> Dictionary
var entries_ordered: Array[Dictionary] = []


func clear() -> void:
	entries_by_name.clear()
	entries_ordered.clear()


func parse_bytes(raw: PackedByteArray) -> bool:
	clear()
	if raw.size() < 8:
		return false
	var data_size := raw.decode_u32(0)
	var count := raw.decode_u32(4)
	if 8 + int(data_size) > raw.size():
		return false

	var off := 8
	for _i in range(count):
		if off + 32 > raw.size():
			break
		var entry_sz := raw.decode_u16(off)
		if entry_sz < 24 or off + entry_sz > raw.size():
			break
		var script_id := raw.decode_u32(off + 4)
		var start_pc := raw.decode_u32(off + 8)
		var mmdd := raw.decode_u16(off + 12)
		var hhmm := raw.decode_u16(off + 14)
		var limit_md := raw.decode_u16(off + 16)
		var limit_hm := raw.decode_u16(off + 18)
		var limit := Vector4i(int(limit_md / 100),limit_md % 100,int(limit_hm / 100),limit_hm % 100)
		var name_slice := raw.slice(off + 20, off + entry_sz)
		var nul := name_slice.find(0)
		if nul >= 0:
			name_slice = name_slice.slice(0, nul)
		var alias := name_slice.get_string_from_ascii().strip_edges()
		if not alias.is_empty():
			var rec := {
				"alias": alias,
				"script_id": script_id,
				"script_file": "scr%04d" % script_id,
				"start_pc": start_pc,
				"month": int(mmdd / 100),
				"day": mmdd % 100,
				"hour": int(hhmm / 100),
				"minute": hhmm % 100,
				"calendar_limit": limit if HyScriptCalendar.valid_limit(limit) else Vector4i.ZERO,
			}
			entries_by_name[alias.to_lower()] = rec
			entries_ordered.append(rec)
		off += entry_sz
	return not entries_ordered.is_empty()


func resolve(alias: String) -> Dictionary:
	var key := alias.strip_edges().to_lower()
	if entries_by_name.has(key):
		return entries_by_name[key]
	return {}


func size() -> int:
	return entries_ordered.size()
