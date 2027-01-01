extends SceneTree

class Resolver extends RefCounted:
	var images := {}
	func has_entry(path: String) -> bool:
		return images.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return images.get(path, PackedByteArray())

var halt_reason := ""
func variables(vm: SR01ScriptVM) -> String:
	var keys := vm.str_vars.keys()
	keys.sort()
	var cells := PackedStringArray()
	for key in keys:
		cells.append("%d:%s" % [key,String(vm.str_vars[key]).to_utf8_buffer().hex_encode()])
	return ",".join(cells)

func receipt(vm: SR01ScriptVM, id: int, label: String) -> void:
	var values := PackedStringArray()
	for value in vm.stack:
		values.append(str(value))
	var frames := PackedStringArray()
	for frame in vm.call_frames:
		var words := PackedStringArray()
		for word in frame:
			words.append(str(word))
		frames.append(",".join(words))
	print("CROSS\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%d\t%s\t%s\t%d\t%d\t%s" % [id,label,vm.executed_insns,vm.pc,",".join(values),";".join(frames),vm.ret_reg,int(vm.has_named_call()),halt_reason,variables(vm),vm.script_id,vm.script_checksum,vm._get_str(1).to_utf8_buffer().hex_encode()])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var id := 0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var parts := line.split("\t", false)
		var provider := Resolver.new()
		for i in range(1,parts.size()):
			var pair := parts[i].split(":",true,1)
			provider.images["Script/scr%04d" % int(pair[0])] = pair[1].hex_decode()
		var vfs := UrgalVFS.new()
		vfs.mount_provider("",provider)
		var vm := SR01ScriptVM.new()
		vm.script_source = vfs
		if not vm.load_script(parts[0].hex_decode()):
			quit(1)
			return
		halt_reason = ""
		vm.vm_halted.connect(func(reason: String): halt_reason = reason)
		while true:
			var ok := vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			if vm.executed_insns > 300:
				quit(1)
				return
		vm.reset_execution(0)
		halt_reason = ""
		receipt(vm,id,"reset")
		id += 1
	print("HY_CROSS_ORACLE=",id)
	quit(0)
