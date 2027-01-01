extends SceneTree

var halt_reason:=""
var events:=PackedStringArray()
var hold:=false
func ints(values:Array)->String:
	var parts:=PackedStringArray()
	for value in values:
		parts.append(str(int(value)))
	return ",".join(parts)
func state(vm:SR01ScriptVM)->String:
	return "%d,%d,%d:%s:%s"%[vm.pending_bg,vm.active_bg,vm._char_shift_mode,ints(vm.pending_chars),ints(vm.active_chars)]
func observe(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	var values:=PackedStringArray()
	for value in args:
		values.append(ints(value) if value is Array else str(int(value)))
	events.append("%d/%s/%s/%s"%[vm.script_id,cmd,";".join(values),state(vm)])
	# Neutral generated host's explicit presentation ownership. No rendering.
	if (hold and cmd=="STAGE_DRAW") or cmd=="ACTOR_BANK_DRAW":
		vm.waiting_stage=true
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
	print("STAGE\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%s\t%s\t%d\t%s"%[id,label,vm.executed_insns,vm.pc,",".join(stack),";".join(frames),vm.ret_reg,halt_reason,state(vm),int(vm.waiting_stage),"|".join(events)])
func _initialize()->void:
	var path:=OS.get_cmdline_user_args()[0]
	var id:=0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var vm:=SR01ScriptVM.new()
		if not vm.load_script(line.hex_decode()):
			quit(1)
			return
		hold=(id%2)==1
		halt_reason=""
		vm.vm_halted.connect(func(reason:String):halt_reason=reason)
		var observer:=func(cmd:String,args:Array):observe(vm,cmd,args)
		var no_rain:=func(_cmd:String,_args:Array):assert(false,"default place cannot emit rain audio")
		vm.stage_command.connect(observer)
		vm.audio_command.connect(no_rain)
		while true:
			events.clear()
			var ok:=vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			if vm.waiting_stage:
				events.clear()
				assert(not vm.step())
				receipt(vm,id,"blocked")
				# Explicit test host completion, not a rendered frame.
				vm.waiting_stage=false
				receipt(vm,id,"released")
			assert(vm.executed_insns<=500)
		vm.reset_execution(0)
		halt_reason=""
		events.clear()
		receipt(vm,id,"reset")
		vm.stage_command.disconnect(observer)
		vm.audio_command.disconnect(no_rain)
		id+=1
	print("HY_STAGE_ORACLE=",id)
	quit(0)
