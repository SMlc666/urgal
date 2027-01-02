extends SceneTree

func _display(tag: String, args: Array, vm: SR01ScriptVM) -> void:
	if tag != "DATE_SET" and tag != "TIME_SET":
		return
	print("DISPLAY\t%s\t%d,%d\t%d,%d,%d,%d,%d" % [tag,args[0],args[1],vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms])

func _initialize() -> void:
	var path: String = OS.get_cmdline_user_args()[0]
	var count := 0
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var v: PackedStringArray = line.split("\t")
		var vm := SR01ScriptVM.new()
		if not vm.load_script(v[0].hex_decode()):
			quit(1)
			return
		vm.date_month = v[1].to_int()
		vm.date_day = v[2].to_int()
		vm.time_hour = v[3].to_int()
		vm.time_minute = v[4].to_int()
		vm.calendar_remainder_ms = v[5].to_int()
		vm.calendar_limit = Vector4i(v[6].to_int(),v[7].to_int(),v[8].to_int(),v[9].to_int())
		if OS.get_cmdline_user_args().has("--display"):
			vm.stage_command.connect(_display.bind(vm))
		while not vm.halted:
			if not vm.step():
				quit(1)
				return
			var values := PackedStringArray()
			for x in vm.stack:
				values.append(str(x))
			print("CALENDAR\t%d\t%d\t%d\t%d,%d,%d,%d,%d\t%s\t%d" % [count,vm.executed_insns,vm.pc,vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,",".join(values),int(vm.halted)])
			if vm.executed_insns > 513:
				quit(1)
				return
		vm.reset_execution(0)
		print("RESET\t%d\t%d,%d,%d,%d,%d" % [count,vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms])
		count += 1
	print("HY_CALENDAR_ORACLE=",count)
	quit(0)
