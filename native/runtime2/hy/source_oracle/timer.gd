extends SceneTree

var halt_reason := ""
func receipt(vm: SR01ScriptVM, id: int, label: String, resumed := false) -> void:
	var stack := PackedStringArray()
	for value in vm.stack:
		stack.append(str(value))
	print("TIMER\t%d\t%s\t%d\t%d\t%s\t%d,%d,%d,%d,%d\t%d,%d,%d\t%d\t%s" % [id,label,vm.executed_insns,vm.pc,",".join(stack),vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,vm.pause_phase,vm.pause_ticks,vm.wait_timer_ms,int(resumed),halt_reason])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var id := 0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var parts := line.split("\t")
		var hosted := parts[1] == "1"
		var skip := parts[2] == "1"
		var vm := SR01ScriptVM.new()
		if not vm.load_script(parts[0].hex_decode()):
			quit(1)
			return
		vm.date_month=11
		vm.date_day=1
		vm.time_hour=23
		vm.time_minute=59
		vm.calendar_remainder_ms=59999
		if parts[3] == "1":
			vm.calendar_limit=Vector4i(11,2,0,1)
		var p := KogadoHyMainPlayer.new()
		p.engine.vm = vm
		halt_reason = ""
		vm.vm_halted.connect(func(reason:String): halt_reason=reason)
		while true:
			var ok := vm.step(hosted)
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			if vm.pause_phase == vm.Pause.TIMER:
				p._pause_elapsed=0.0
				var i := 0
				var deltas := [0.0,0.001,1.0/120.0,1.0/60.0,0.999,0.001,1.0/30.0,1.0/30.0,0.5,1.0]
				while vm.pause_phase != vm.Pause.NONE:
					assert(not vm.step(hosted))
					receipt(vm,id,"blocked")
					var resumed := p._advance_script_pause(deltas[i%deltas.size()],skip)
					receipt(vm,id,"advance",resumed)
					i += 1
					assert(i<300)
			elif vm.wait_timer_ms>0:
				for delta in [-5,0,1]:
					if vm.wait_timer_ms>0:
						assert(not vm.step(hosted))
						receipt(vm,id,"blocked")
						vm.tick_wait(delta)
						receipt(vm,id,"tick")
				if vm.wait_timer_ms>0:
					assert(not vm.step(hosted))
					receipt(vm,id,"blocked")
					vm.tick_wait(vm.wait_timer_ms)
					receipt(vm,id,"tick")
			assert(vm.executed_insns<100)
		vm.reset_execution(0)
		halt_reason=""
		receipt(vm,id,"reset")
		p.audio_mgr.free() # Unattached generated player never ran _ready().
		p.free()
		id+=1
	print("HY_TIMER_ORACLE=",id)
	quit(0)
