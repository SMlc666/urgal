extends SceneTree
const VM = preload("res://scripts/csx_vm.gd")
const Index = preload("res://scripts/csx_index.gd")
func receipt(value: Variant) -> Array:
	if value is VM.CsxInstance:
		var fields: Array = []
		for name in value.field_names:
			fields.append([name, receipt(value.fields[name])])
		return ["object", value.type_name, fields]
	match typeof(value):
		TYPE_NIL: return ["null"]
		TYPE_INT: return ["int", value]
		TYPE_FLOAT:
			var bytes := PackedByteArray()
			bytes.resize(8)
			bytes.encode_double(0, value)
			return ["real", bytes.hex_encode()]
		TYPE_STRING: return ["str", value]
		TYPE_ARRAY:
			var entries: Array = []
			for item in value:
				entries.append(receipt(item))
			return ["array", entries]
		TYPE_DICTIONARY:
			return ["dict", named_lookup(value)]
	assert(false, "unexpected host/runtime value")
	return []
func named_lookup(value: Dictionary) -> Array:
	var entries: Array = []
	for name in value:
		entries.append([name, receipt(value[name])])
	return entries
func named_slots(value: Array) -> Array:
	var entries: Array = []
	for slot in value:
		entries.append([slot["name"], receipt(slot["value"])])
	return entries

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var input = FileAccess.open(args[0], FileAccess.READ)
	var storage_mode := args.has("--storage")
	var i := 0
	while not input.eof_reached():
		var line := input.get_line()
		if input.eof_reached() and line.is_empty():
			break
		var temporary = FileAccess.open("user://container-oracle.csx", FileAccess.WRITE)
		temporary.store_buffer(line.hex_decode())
		temporary.close()
		var vm = VM.new()
		var result = vm.load_csx("user://container-oracle.csx")
		if storage_mode:
			if result.get("ok",false):
				print("STORAGECASE\t%d\t%s" % [i, JSON.stringify([named_slots(vm.global_vars),
					named_slots(vm.data_vars), named_lookup(vm.globals_by_name), named_lookup(vm.data_by_name)])])
			else:
				print("STORAGECASE\t%d\t%s" % [i,result["error"]])
			i += 1
			continue
		if result.get("ok",false):
			var idx = Index.new()
			assert(idx.inspect("user://container-oracle.csx").get("ok",false))
			var sections: Array = []
			for s in idx.sections:
				sections.append([s["name"],s["offset"],s["size"]])
			var functions: Array = []
			for f in idx.functions:
				functions.append([f["name"],f["address"]])
			print("CONTAINERCASE\t%d\t%s" % [i, JSON.stringify([
				sections,functions,idx.prologue_addresses,idx.epilogue_addresses,
				vm.const_strings,Array(vm.instruction_starts)])])
		else:
			print("CONTAINERCASE\t%d\t%s" % [i,result["error"]])
		i += 1
	quit()
