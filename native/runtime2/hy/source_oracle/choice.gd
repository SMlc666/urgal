extends SceneTree

var halt_reason := ""
var consumed := ""
func receipt(vm: SR01ScriptVM, id: int, label: String) -> void:
	var stack := PackedStringArray()
	for value in vm.stack:
		stack.append(str(value))
	var frames := PackedStringArray()
	for frame in vm.call_frames:
		var words := PackedStringArray()
		for word in frame:
			words.append(str(word))
		frames.append(",".join(words))
	var wait := vm.authored_choice_wait()
	var choice := ""
	if not wait.is_empty():
		var operands := PackedStringArray()
		var labels := PackedStringArray()
		var navigation := PackedStringArray()
		for operand in wait.operands:
			operands.append(str(operand))
		for text in vm.active_choices:
			labels.append(text.to_utf8_buffer().hex_encode())
		for current in [-2,-1,0,1,2,3,4,5]:
			for direction in [-1,0,1]:
				navigation.append(str(vm.next_choice(current,direction)))
		choice = "%d:%d:%d:%d:%s:%s:%s" % [wait.epoch,wait.script_id,wait.site,wait.enabled_mask,",".join(operands),",".join(labels),",".join(navigation)]
	print("CHOICE\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%s\t%s\t%s" % [id,label,vm.executed_insns,vm.pc,",".join(stack),";".join(frames),vm.ret_reg,halt_reason,choice,consumed])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var id := 0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var vm := SR01ScriptVM.new()
		if not vm.load_script(line.hex_decode()):
			quit(1)
			return
		halt_reason = ""
		consumed = ""
		vm.vm_halted.connect(func(reason: String): halt_reason = reason)
		vm.choice_wait_consumed.connect(func(epoch: int, index: int): consumed = "%d:%d" % [epoch,index])
		while true:
			var ok := vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:
				break
			if vm.waiting_choice:
				assert(not vm.step())
				receipt(vm,id,"blocked")
				var wait := vm.authored_choice_wait()
				# Invalid indices and every disabled slot cannot consume the wait.
				for candidate in [-1,4,1,2,3]:
					if not SR01ScriptVM.choice_enabled(vm.active_choices,candidate):
						vm.submit_choice(candidate)
						assert(vm.waiting_choice)
						receipt(vm,id,"invalid")
				var selected := 0
				for offset in range(4):
					var candidate := (id+offset)%4
					if SR01ScriptVM.choice_enabled(vm.active_choices,candidate):
						selected = candidate
						break
				vm.submit_choice(selected)
				assert(not vm.waiting_choice and consumed == "%d:%d" % [wait.epoch,selected])
				receipt(vm,id,"consume")
				vm.submit_choice(selected)
				receipt(vm,id,"duplicate")
			if vm.executed_insns > 300:
				quit(1)
				return
		vm.reset_execution(0)
		halt_reason = ""
		receipt(vm,id,"reset")
		id += 1
	print("HY_CHOICE_ORACLE=",id)
	quit(0)
