extends SceneTree

var halt_reason := ""
func bank(values: PackedInt32Array) -> String:
	var cells := PackedStringArray()
	for i in values.size():
		if values[i] != 0:
			cells.append("%d:%d" % [i, values[i]])
	return ",".join(cells)

func profile(vm: SR01ScriptVM) -> String:
	var cells := PackedStringArray()
	for i in 64:
		if vm.system_data.has_global_flag(i):
			cells.append(str(i))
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
	print("SYSTEM\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%d\t%s\t%s\t%s\t%s\t%d" % [id,label,vm.executed_insns,vm.pc,",".join(values),";".join(frames),vm.ret_reg,int(vm.has_named_call()),halt_reason,bank(vm.flags),bank(vm.vars),profile(vm),int(vm.system_data.dirty)])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var id := 0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var vm := SR01ScriptVM.new()
		if not vm.load_script(line.hex_decode()):
			quit(1)
			return
		halt_reason = ""
		vm.system_data.set_global_flag(0,true)
		vm.system_data.set_global_flag(63,true)
		vm.system_data.dirty = (id % 2 == 1)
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
	print("HY_SYSTEM_ORACLE=",id)
	quit(0)
