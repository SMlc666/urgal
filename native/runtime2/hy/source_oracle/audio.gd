extends SceneTree

var halt_reason:=""
var event:=""
func pair(p:Vector2i)->String:
	return "%d,%d"%[p.x,p.y]
func state(vm:SR01ScriptVM)->String:
	return "%d,%d,%d,%d,%d,%d,%d:%s:%s:%s:%s"%[vm.pending_voice_id,vm.voice_volume_pct,vm.bgm_volume_pct,vm.se_volume_pct,vm.env_volume_pct,vm.looping_bgm_id,vm.active_env_id,pair(vm.active_env_pair),pair(vm.pending_voice_pair),pair(vm.pending_se_pair),pair(vm.pending_env_pair)]
func observe(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	assert(event.is_empty())
	var values:=PackedStringArray()
	for value in args:
		if value is Vector2i:
			values.append(pair(value))
		else:
			values.append(str(int(value)))
	event="%d/%s/%s/%s"%[vm.script_id,cmd,";".join(values),state(vm)]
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
	print("AUDIO\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%s\t%s\t%s"%[id,label,vm.executed_insns,vm.pc,",".join(stack),";".join(frames),vm.ret_reg,halt_reason,state(vm),event])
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
		vm.audio_command.connect(observer)
		while true:
			event=""
			var ok:=vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			assert(vm.executed_insns<=400)
		vm.reset_execution(0)
		halt_reason=""
		event=""
		receipt(vm,id,"reset")
		vm.audio_command.disconnect(observer)
		id+=1
	print("HY_AUDIO_ORACLE=",id)
	quit(0)
