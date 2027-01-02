extends RefCounted
## Test-only ingestion of the generated Rust numeric calibration. Both
## independent test consumers require the exact canonical bytes; no
## tolerance, runtime fallback, or protected-resource exception.
const PATH := "res://third_party/ethornell-rs/crates/ethornell-vm/src/runtime/perspective_rcp_amd_q12.rs"
const SHA := "952d8fccecab68b989288fe863e00e6e4c481238bb851e6259148fd87b34dd3d"

static func parse_source(content: String) -> PackedByteArray:
	content = content.replace("\r\n","\n")
	if content.contains("\r"):
		return PackedByteArray()
	var first := content.find("\n[\n")
	var last := content.rfind("\n]")
	if first < 0 or last <= first or not content.substr(last+2).strip_edges().is_empty():
		return PackedByteArray()
	for line: String in content.substr(0,first).split("\n"):
		if not line.strip_edges().is_empty() and not line.begins_with("//"):
			return PackedByteArray()
	var tokens := content.substr(first+3,last-first-3).split(",",true)
	if tokens.size() != 4097 or not tokens[4096].strip_edges().is_empty():
		return PackedByteArray()
	var bytes := PackedByteArray()
	bytes.resize(8192)
	for i in 4096:
		var token := tokens[i].strip_edges()
		if token.length()!=5 or not token.begins_with("0x"):
			return PackedByteArray()
		for digit in range(2,5):
			if not "0123456789abcdef".contains(token.substr(digit,1)):
				return PackedByteArray()
		bytes.encode_u16(i*2,token.hex_to_int())
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256)!=OK or hash.update(bytes)!=OK or hash.finish().hex_encode()!=SHA:
		return PackedByteArray()
	return bytes

static func load_texture() -> PackedByteArray:
	var bytes := parse_source(FileAccess.get_file_as_string(PATH))
	if bytes.size()!=8192:
		return PackedByteArray()
	var table := PackedByteArray()
	table.resize(16384)
	for i in 4096:
		table.encode_u32(i*4,0x3f000000|(bytes.decode_u16(i*2)<<11))
	return table
