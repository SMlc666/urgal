extends RefCounted
## Inert PE32 resource fixture. No instructions, game data or executable code.
const Title := preload("res://tests/kogado_hy/fixture_title_dfm.gd")


static func write(path: String, machine := 0x14c, complete := true, bad_rva := false, start_props := {}, side := {}) -> void:
	var form := Title.form_bytes(complete, start_props, side)
	var bytes := PackedByteArray()
	bytes.resize(0x280)
	bytes.encode_u16(0, 0x5a4d)
	bytes.encode_u32(0x3c, 0x80)
	bytes.encode_u32(0x80, 0x4550)
	bytes.encode_u16(0x84, machine)
	bytes.encode_u16(0x86, 1)
	bytes.encode_u16(0x94, 224)
	bytes.encode_u16(0x96, 0x102)
	bytes.encode_u16(0x98, 0x10b)
	bytes.encode_u32(0x98 + 92, 16)
	bytes.encode_u32(0x98 + 112, 0x1000)
	var length := 0x80 + form.size()
	bytes.encode_u32(0x98 + 116, length)
	var section := 0x98 + 224
	for i in 5:
		bytes[section + i] = ".rsrc".unicode_at(i)
	bytes.encode_u32(section + 8, length)
	bytes.encode_u32(section + 12, 0x1000)
	bytes.encode_u32(section + 16, length)
	bytes.encode_u32(section + 20, 0x200)
	for i in 3:
		var directory := 0x200 + i * 24
		bytes.encode_u16(directory + 14, 1)
		bytes.encode_u32(directory + 16, [10, 1, 0x409][i])
		bytes.encode_u32(directory + 20, 0x80000000 + (i + 1) * 24 if i < 2 else 72)
	bytes.encode_u32(0x200 + 72, 0xfffffffc if bad_rva else 0x1080)
	bytes.encode_u32(0x200 + 76, form.size())
	bytes.append_array(form)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
