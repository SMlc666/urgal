extends SceneTree

var halt_reason := ""
func receipt(vm: SR01ScriptVM, id: int, label: String, resumed := false) -> void:
	var stack := PackedStringArray()
	for value in vm.stack:
		stack.append(str(value))
	var phase := -1 if vm.visibility_yield else vm.pause_phase
	var ticks := vm.pause_ticks if phase in [vm.Pause.NOVEL_IN,vm.Pause.NOVEL_OUT,vm.Pause.MODE_SWITCH] else 0
	print("PRESENT\t%d\t%s\t%d\t%d\t%s\t%d,%d,%d,%d,%d\t%d,%d,%d,%d,%d,%d,%d,%d\t%s\t%d\t%s" % [id,label,vm.executed_insns,vm.pc,",".join(stack),vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,phase,ticks,int(vm.mode_switch_advance),int(vm.novel_mode),int(vm.message_visible),int(vm.dispatch_override),int(vm.revealing_text),int(vm.authored_text_was_read),vm.message_buffer.to_utf8_buffer().hex_encode(),int(resumed),halt_reason])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var id := 0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var parts := line.split("\t")
		var hosted := parts[2] == "1"
		var skip := parts[5] == "1"
		var confirm := parts[6] == "1"
		var vm := SR01ScriptVM.new()
		if not vm.load_script(parts[0].hex_decode()) or vm.authored_image_sha.hex_encode()!=parts[1]:
			quit(1)
			return
		vm.date_month=11
		vm.date_day=1
		vm.time_hour=23
		vm.time_minute=59
		vm.calendar_remainder_ms=59999
		vm.novel_mode=parts[3]=="1"
		vm.message_visible=parts[4]=="1"
		var p := KogadoHyMainPlayer.new()
		p.engine.vm=vm
		p.app_state=p.AppState.AVG
		halt_reason=""
		vm.vm_halted.connect(func(reason:String): halt_reason=reason)
		while true:
			var ok := vm.step(hosted)
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			if vm.pause_phase != vm.Pause.NONE:
				# Generated programs explicitly show before TEXT; these pauses
				# are visibility/mode opcodes, not pending dialogue.
				assert(vm.pending_novel_text == null)
				if confirm and vm.pause_phase==vm.Pause.MODE_SWITCH:
					p._confirm_avg(true)
					assert(vm.mode_switch_advance)
					receipt(vm,id,"confirm")
				p._pause_elapsed=0.0
				var i:=0
				var deltas:=[0.0,0.001,1.0/120.0,1.0/60.0,0.999,0.001,1.0/30.0,1.0/30.0,0.5,1.0]
				while vm.pause_phase!=vm.Pause.NONE:
					assert(not vm.step(hosted))
					receipt(vm,id,"blocked")
					var resumed:=p._advance_script_pause(deltas[i%deltas.size()],skip)
					receipt(vm,id,"advance",resumed)
					i+=1
					assert(i<100)
			if vm.revealing_text:
				assert(not vm.step(hosted))
				receipt(vm,id,"blocked")
				if hosted:
					vm.complete_authored_text()
				vm.resume_click()
				receipt(vm,id,"reveal")
			assert(vm.executed_insns<200)
		vm.reset_execution(0)
		halt_reason=""
		receipt(vm,id,"reset")
		p.audio_mgr.free()
		p.free()
		id+=1
	print("HY_PRESENT_ORACLE=",id)
	quit(0)
