extends SceneTree
func _initialize():
	var path: String = OS.get_cmdline_user_args()[0]
	var lines: PackedStringArray = FileAccess.get_file_as_string(path).split("\n", false)
	var count: int = 0
	for line in lines:
		var v: PackedStringArray = line.split("\t")
		var vm := SR01ScriptVM.new()
		if not vm.load_script(v[0].hex_decode()):
			printerr("Admission failed ", count)
			quit(1)
			return
		for i in [1,4,7]:
			var target: int = v[i].to_int()
			while vm.executed_insns < target:
				if not vm.step():
					printerr("Step failed ", count, " ", target)
					quit(1)
					return
			var words := PackedStringArray()
			for x in vm.stack: words.append(str(x))
			if vm.pc != v[i+1].to_int() or ",".join(words) != v[i+2] or vm.executed_insns != target:
				printerr("Mismatch ",count," ",i," ",vm.pc," ",vm.executed_insns," ",words," expected ",v[i+2])
				quit(1)
				return
		if not vm.halted or vm.ret_reg != v[10].to_int() or vm.step():
			printerr("Stop mismatch ", count)
			quit(1)
			return
		count += 1
	print("HY_LEGACY_ARITH_CASES=",count)
	quit()
