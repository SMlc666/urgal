extends RefCounted
## Exact, generated source profiles. Nothing read from a reference stream
## can choose a script image, local opcode site, option list or destination.
const IMAGE := ["c73bdfb38bb6e8b533de3e3f2a91e768d1358066106c0293dc444991924da805",
	"0da4246254b4b1ee5f577ef836c6d6ad508df2f5c797a2f033b8ae9a97f74860"]


const RELOCATED_IMAGE := "bd1acf7190a0975e1af4f63071888dcf46e179079e0e8876730c23c70d2af96f"
const RELOCATION := 14


static func script_image(mutation: int, relocated := false) -> PackedByteArray:
	# PRINT/WAIT, duplicate captions at slots 0 and 2, then JZ to the shelter.
	var body := "01000300000040004900010001000000010000000000010002000000010000000000780004003e000000".hex_decode()
	if mutation == 1:
		body[36] = 5 # Generated wrong branch: JNZ instead of JZ.
	# Nondefault: branch marker 202, a second choice with one possible answer,
	# then the bridge. Default: branch marker 101, then the shelter.
	# Both story successors render exactly the same text.
	body.append_array(("0100010000000100ca00000024000100050000000100000000000100000000000100000000007800"
		+ "02004200010004000000400049000f0001000100000001006500000024004200010004000000400049000f00").hex_decode())
	if relocated:
		var padding := PackedByteArray()
		padding.resize(RELOCATION) # Generated no-ops, not a new route.
		padding.append_array(body)
		body = padding
	return _script_image(body, ["Same caption", "Same caption", "Before choice", "Same visible successor", "Continue"])


static func local_image() -> PackedByteArray:
	# This image and site layout are not in IMAGE or any runtime site table.
	# Both option labels of the first menu stay equal even as their operand list changes.
	var body := "01000300000040004900".hex_decode() # PRINT/WAIT
	body.resize(body.size() + 14) # Offset the previously known choice sites.
	var loop := body.size()
	body.append_array(("010001000000010000000000010002000000010001000000"
		+ "270016000100000000007800").hex_decode()) # SEL [1, 0, 2 + var1, 0]
	var shelter := body.size()
	body.append_array("0400000000000100050000000100000000000100000000000100020000007800".hex_decode())
	# Second menu: slot 0 loops unchanged, slot 3 replaces one authored
	# operand while keeping its caption and bit mask unchanged.
	var same := body.size()
	body.append_array("0400000000000100010000000100020000002400".hex_decode())
	body.encode_s32(same + 2, loop - same)
	var changed := body.size()
	body.append_array("030000000000".hex_decode())
	body.encode_s32(changed + 2, loop - changed)
	body.encode_s32(shelter + 2, body.size() - shelter)
	body.append_array("4200010006000000400049000f00".hex_decode())
	return _script_image(body, ["Same choice", "Same choice", "Before choice", "Same choice", "Loop", "After choice"])


static func _script_image(body: PackedByteArray, words: Array[String]) -> PackedByteArray:
	var name := "main".to_ascii_buffer()
	name.append(0)
	var code_size := 12 + name.size() + body.size()
	var data := "SR01".to_ascii_buffer()
	data.resize(64)
	data.encode_u32(8, 1)
	data.encode_u32(12, 0x586aad09)
	data.encode_u32(28, 52)
	data.encode_u32(32, code_size)
	data.encode_u32(36, 1)
	data.encode_u32(40, 52 + code_size)
	data.encode_u32(52, code_size)
	data.encode_u16(56, name.size())
	data.encode_u32(60, body.size())
	data.append_array(name)
	data.append_array(body)
	var table := data.size()
	for text in words:
		var row: PackedByteArray = text.to_ascii_buffer()
		row.append(0)
		var offset := data.size()
		data.resize(offset + 2)
		data.encode_u16(offset, row.size() + 2)
		data.append_array(row)
	data.encode_u32(44, data.size() - table)
	data.encode_u32(48, words.size())
	return data


static func projection(vm: SR01ScriptVM, offer: Dictionary, mutation: int, relocated := false) -> Dictionary:
	var delta := RELOCATION if relocated else 0
	var image: String = RELOCATED_IMAGE if relocated else IMAGE[mutation]
	if vm.authored_image_sha.hex_encode() != image or vm.script_id != 1 or not vm.call_stack.is_empty():
		return {}
	if not offer.is_empty():
		if offer.site == 51 + delta and offer.operands == PackedInt64Array([1, 0, 2, 0]) and offer.enabled_mask == 5:
			return {"site": "fork"}
		if offer.site == 97 + delta and offer.operands == PackedInt64Array([5, 0, 0, 0]) and offer.enabled_mask == 1 and vm.vars[1] == 202:
			return {"site": "crossing"}
		return {}
	if vm.pc == 27 + delta and vm.vars[1] == 0:
		return {"site": "approach", "advance": true}
	if vm.pc == 113 + delta and vm.vars[1] == 202:
		return {"site": "bridge"}
	if vm.pc == 141 + delta and vm.vars[1] == 101:
		return {"site": "shelter"}
	return {}
