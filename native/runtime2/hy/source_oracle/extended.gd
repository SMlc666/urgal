extends SceneTree

var halt_reason:=""
var events:=PackedStringArray()
func ints(values:Array)->String:
	var parts:=PackedStringArray()
	for value in values:
		parts.append(str(int(value)))
	return ",".join(parts)
func state(vm:SR01ScriptVM)->String:
	return "%d,%d,%d:%s:%s:%d,%d"%[vm.pending_bg,vm.active_bg,vm._char_shift_mode,ints(vm.pending_chars),ints(vm.active_chars),int(vm.screen_fx1),int(vm.screen_fx2)]
func observe(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	var values:=PackedStringArray()
	for value in args:
		values.append(ints(value) if value is Array else str(int(value)))
	events.append("S/%d/%s/%s/%s"%[vm.script_id,cmd,";".join(values),state(vm)])
func pair(p:Vector2i)->String:
	return "%d,%d"%[p.x,p.y]
func audio_state(vm:SR01ScriptVM)->String:
	return "%d,%d:%s:%s"%[vm.looping_bgm_id,vm.active_env_id,pair(vm.active_env_pair),pair(vm.pending_env_pair)]
func observe_audio(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	var values:=PackedStringArray()
	for value in args:
		values.append(pair(value) if value is Vector2i else str(int(value)))
	events.append("A/%d/%s/%s/%s"%[vm.script_id,cmd,";".join(values),audio_state(vm)])
func observe_unlock(vm:SR01ScriptVM,track:int)->void:
	events.append("U/%d/%d"%[vm.script_id,track])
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
	print("EXTENDED\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%s\t%s\t%s\t%s"%[id,label,vm.executed_insns,vm.pc,",".join(stack),";".join(frames),vm.ret_reg,halt_reason,state(vm),audio_state(vm),"|".join(events)])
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
		var observer:=func(cmd:String,args:Array):observe(vm,cmd,args)
		var audio_observer:=func(cmd:String,args:Array):observe_audio(vm,cmd,args)
		var unlock_observer:=func(track:int):observe_unlock(vm,track)
		vm.stage_command.connect(observer)
		vm.audio_command.connect(audio_observer)
		vm.bgm_unlocked.connect(unlock_observer)
		while true:
			events.clear()
			var ok:=vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			assert(vm.executed_insns<=500)
		vm.reset_execution(0)
		halt_reason=""
		events.clear()
		receipt(vm,id,"reset")
		vm.stage_command.disconnect(observer)
		vm.audio_command.disconnect(audio_observer)
		vm.bgm_unlocked.disconnect(unlock_observer)
		id+=1
	print("HY_EXTENDED_ORACLE=",id)
	quit(0)
