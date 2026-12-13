extends RefCounted

## Read only Delphi form resources in a PE32 image. No whole-file scan,
## executable loading, or searches for an unscoped TPF0 string.
const MAX_IMAGE := 64 * 1024 * 1024
const MAX_FORM := 512 * 1024
const MAX_READ := 4 * 1024 * 1024
const DIR := 0x80000000
const RCDATA := 10

var _file: FileAccess
var _remaining := MAX_READ
var _base := 0
var _limit := 0
var _resource_rva := 0


func _read(offset: int, length: int) -> PackedByteArray:
	if offset < 0 or length < 1 or length > _remaining or offset + length > _limit:
		return PackedByteArray()
	_remaining -= length
	_file.seek(_base + offset)
	if _file.get_position() != _base + offset:
		return PackedByteArray()
	var result := _file.get_buffer(length)
	return result if result.size() == length else PackedByteArray()


func _locate() -> bool:
	_limit = _file.get_length()
	if _limit < 64 or _limit > MAX_IMAGE:
		return false
	var dos := _read(0, 64)
	if dos.is_empty() or dos.decode_u16(0) != 0x5a4d:
		return false
	var pe := dos.decode_u32(60)
	var coff := _read(pe, 24)
	if pe < 64 or coff.is_empty() or coff.decode_u32(0) != 0x4550 or coff.decode_u16(4) != 0x14c:
		return false
	var count := coff.decode_u16(6)
	var length := coff.decode_u16(20)
	if count < 1 or count > 96 or length < 120 or length > 4096 or (coff.decode_u16(22) & 0x2002) != 2:
		return false
	var optional := _read(pe + 24, 120)
	if optional.is_empty() or optional.decode_u16(0) != 0x10b or optional.decode_u32(92) < 3:
		return false
	_resource_rva = optional.decode_u32(112)
	var span := optional.decode_u32(116)
	var table := _read(pe + 24 + length, count * 40)
	if _resource_rva == 0 or span < 16 or table.is_empty():
		return false
	for i in count:
		var row := i * 40
		var offset := _resource_rva - table.decode_u32(row + 12)
		var raw := table.decode_u32(row + 20)
		if offset >= 0 and raw >= pe + 24 + length + count * 40 and offset + span <= table.decode_u32(row + 16) \
				and raw + offset + span <= _limit:
			_base = raw + offset
			_limit = span
			return true
	return false


func _entries(offset: int) -> PackedByteArray:
	var header := _read(offset, 16)
	if header.is_empty():
		return PackedByteArray()
	var count := header.decode_u16(12) + header.decode_u16(14)
	return _read(offset + 16, count * 8) if count <= 512 else PackedByteArray()


func _forms() -> Dictionary:
	if not _locate():
		return {}
	var root := _entries(0)
	var forms := {}
	for i in range(0, root.size(), 8):
		if root.decode_u32(i) != RCDATA:
			continue
		var types := root.decode_u32(i + 4)
		if types < DIR:
			return {}
		var names := _entries(types - DIR)
		for j in range(0, names.size(), 8):
			var node := names.decode_u32(j + 4)
			if node < DIR:
				return {}
			var languages := _entries(node - DIR)
			if languages.size() > 32 * 8:
				return {}
			for k in range(0, languages.size(), 8):
				var descriptor := _read(languages.decode_u32(k + 4), 16)
				if descriptor.is_empty():
					return {}
				var offset := descriptor.decode_u32(0) - _resource_rva
				var size := descriptor.decode_u32(4)
				if size < 8 or size > MAX_FORM or _read(offset, 4) != "TPF0".to_ascii_buffer():
					continue
				var data := _read(offset, size)
				if data.is_empty():
					return {}
				var form := HyDfmLoader.parse_tpf0_bytes(data)
				if form.is_empty() or int(form.stream_size) > size:
					return {}
				forms[form["class"]] = form
				break
	return forms


static func read_forms(path: String) -> Dictionary:
	var reader := new()
	reader._file = FileAccess.open(path, FileAccess.READ)
	if reader._file == null:
		return {}
	var result := reader._forms()
	reader._file.close()
	return result
