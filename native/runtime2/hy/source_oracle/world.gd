extends SceneTree
var halt_reason:=""
var events:=PackedStringArray()
func ints(values:Array)->String:
	var parts:=PackedStringArray()
	for value in values:
		parts.append(str(int(value)))
	return ",".join(parts)
func stage_state(vm:SR01ScriptVM)->String:
	return "%d,%d,%d:%s:%s:%d,%d,%d,%d,%d"%[vm.pending_bg,vm.active_bg,vm._char_shift_mode,ints(vm.pending_chars),ints(vm.active_chars),int(vm.rain_active),vm.rain_level,vm.rain_intensity,vm.place_id,vm.place_label_id]
func audio_state(vm:SR01ScriptVM)->String:
	return "%d,%d"%[vm.rain_audio_id,vm.rain_volume_pct]
func observe_stage(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	var values:=PackedStringArray()
	for value in args:
		values.append(ints(value) if value is Array else str(int(value)))
	events.append("S/%d/%s/%s/%s"%[vm.script_id,cmd,";".join(values),stage_state(vm)])
func observe_audio(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	assert(cmd=="RAIN_PAIR" or cmd=="RAIN_VOLUME")
	events.append("A/%d/%s/%s/%s"%[vm.script_id,cmd,ints(args),audio_state(vm)])
func observe_map(vm:SR01ScriptVM)->void:
	events.append("M/%d/%d/%d"%[vm.script_id,vm.pc-2,vm.effective_map_mask()])
func receipt(vm:SR01ScriptVM,id:int,label:String)->void:
	var stack:=PackedStringArray()
	for value in vm.stack:
		stack.append(str(value))
	var frames:=PackedStringArray()
	for frame in vm.call_frames:
		var words:=PackedStringArray()
		for word in frame:
			words.append(str(word))
		frames.append(",".join(words))
	print("WORLD\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%s\t%s\t%s\t%s\t%d\t%d\t%s"%[id,label,vm.executed_insns,vm.pc,",".join(stack),";".join(frames),vm.ret_reg,halt_reason,stage_state(vm),audio_state(vm),ints(vm.map_enabled),vm.effective_map_mask(),int(vm.waiting_map),"|".join(events)])
func _initialize()->void:
	var path:=OS.get_cmdline_user_args()[0]
	var id:=0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var vm:=SR01ScriptVM.new()
		if not vm.load_script(line.hex_decode()):
			quit(1)
			return
		halt_reason=""
		vm.vm_halted.connect(func(reason:String):halt_reason=reason)
		var stage_observer:=func(cmd:String,args:Array):observe_stage(vm,cmd,args)
		var audio_observer:=func(cmd:String,args:Array):observe_audio(vm,cmd,args)
		var map_observer:=func():observe_map(vm)
		vm.stage_command.connect(stage_observer)
		vm.audio_command.connect(audio_observer)
		vm.map_triggered.connect(map_observer)
		while true:
			events.clear()
			var ok:=vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			if vm.waiting_map:
				events.clear()
				# Source ordinary driver blocks map waits; direct low-level
				# step() omits this guard and is not the normal host path.
				assert(vm.run_steps(1,false,false)==0)
				receipt(vm,id,"blocked")
				for tag in range(-1,17):
					if tag<0 or tag>=10 or (vm.effective_map_mask()&(1<<tag))==0:
						assert(not vm.submit_map_choice(tag))
						receipt(vm,id,"invalid")
				var selected:=0
				for offset in range(10):
					var candidate:=(id+offset)%10
					if vm.effective_map_mask()&(1<<candidate):
						selected=candidate
						break
				assert(vm.submit_map_choice(selected))
				receipt(vm,id,"consume")
				assert(not vm.submit_map_choice(selected))
				receipt(vm,id,"duplicate")
			assert(vm.executed_insns<=600)
		vm.reset_execution(0)
		halt_reason=""
		events.clear()
		receipt(vm,id,"reset")
		vm.stage_command.disconnect(stage_observer)
		vm.audio_command.disconnect(audio_observer)
		vm.map_triggered.disconnect(map_observer)
		id+=1
	print("HY_WORLD_ORACLE=",id)
	quit(0)
