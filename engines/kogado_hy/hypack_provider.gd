class_name HyPackVFSProvider
extends RefCounted

## UrgalVFS archive provider backed by native C++20 UrgalHyCodec (HyPack v3).
## Preserves exact case-sensitive lookup (e.g. Song vs song in Song.pak) with
## case-insensitive fallback.

var pak_path: String = ""
var _codec: Object = null
var _entries: Array[Dictionary] = []
var _exact_map: Dictionary = {}
var _lower_map: Dictionary = {}


func open(p_pak_path: String, codec_instance: Object = null) -> bool:
	pak_path = p_pak_path
	_codec = codec_instance if codec_instance != null else ClassDB.instantiate("UrgalHyCodec")
	_entries.clear()
	_exact_map.clear()
	_lower_map.clear()
	if _codec == null or not FileAccess.file_exists(pak_path):
		return false
	var tsv: String = _codec.call("hypack_list_tsv", pak_path)
	if tsv.is_empty():
		return false
	for line in tsv.strip_edges().split("\n"):
		if line.is_empty():
			continue
		var cols := line.split("\t")
		if cols.size() < 7:
			continue
		var rec := {
			"name": cols[0],
			"offset": int(cols[1]),
			"usize": int(cols[2]),
			"psize": int(cols[3]),
			"comp_type": int(cols[4]),
			"crc_flag": int(cols[5]),
			"crc16": int(cols[6]),
		}
		_entries.append(rec)
		if not _exact_map.has(rec["name"]):
			_exact_map[rec["name"]] = rec
		var low := String(rec["name"]).to_lower()
		if not _lower_map.has(low):
			_lower_map[low] = rec
	return not _entries.is_empty()


func has_entry(rel_path: String) -> bool:
	return _exact_map.has(rel_path) or _lower_map.has(rel_path.to_lower())


func read_entry(rel_path: String) -> PackedByteArray:
	if _codec == null:
		return PackedByteArray()
	return _codec.call("hypack_read_entry", pak_path, rel_path)


func list_entries() -> PackedStringArray:
	var out := PackedStringArray()
	for e in _entries:
		out.append(String(e["name"]))
	return out


func get_entry_count() -> int:
	return _entries.size()
