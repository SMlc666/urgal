extends SceneTree

var case_id := 0
func receipt(vm: SR01ScriptVM, label: String, keys: PackedStringArray) -> void:
	var stack := PackedStringArray()
	for value in vm.stack:
		stack.append(str(value))
	var phase := "panel" if vm.pending_novel_text != null else ("reveal" if vm.revealing_text else ("click" if vm.waiting_click else "ready"))
	print("TEXT\t%d\t%s\t%d\t%d\t%s\t%d,%d,%d,%d,%d\t%s\t%d,%d,%d,%d,%d,%d,%d\t%s\t%d" % [case_id,label,vm.executed_insns,vm.pc,",".join(stack),vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,phase,int(vm.message_visible),int(vm.authored_text_was_read),vm.text_speed,int(vm.dispatch_override),vm.click_wait_epoch,int(vm.system_data.authored_reads.has_key(keys[0])),int(vm.system_data.authored_reads.has_key(keys[1])),vm.message_buffer.to_utf8_buffer().hex_encode(),int(vm.halted)])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var v := line.split("\t")
		var vm := SR01ScriptVM.new()
		if not vm.load_script(v[0].hex_decode()) or vm.authored_image_sha.hex_encode() != v[1]:
			quit(1)
			return
		vm.date_month=11
		vm.date_day=1
		vm.time_hour=23
		vm.time_minute=59
		vm.calendar_remainder_ms=59999
		var hosted := v[2] == "1"
		vm.novel_mode = v[3] == "1"
		vm.message_visible = v[4] == "1"
		var keys := PackedStringArray([vm.system_data.authored_reads.key_for(vm.authored_image_sha,vm.script_id,1), vm.system_data.authored_reads.key_for(vm.authored_image_sha,vm.script_id,2)])
		if v[5] == "1":
			vm.system_data.authored_reads.mark_key(keys[0])
		while not vm.halted:
			if not vm.step(hosted):
				quit(1)
				return
			receipt(vm,"step",keys)
			if vm.pending_novel_text != null:
				assert(not vm.step(hosted))
				receipt(vm,"blocked",keys)
				# main_player's positive released delivery commits the pending text.
				vm.pause_phase = SR01ScriptVM.Pause.NONE
				vm.commit_pending_novel_text()
				receipt(vm,"panel",keys)
			if vm.revealing_text:
				assert(not vm.step(hosted))
				receipt(vm,"blocked",keys)
				if hosted:
					vm.complete_authored_text()
				vm.resume_click()
				receipt(vm,"reveal",keys)
			if vm.waiting_click:
				assert(not vm.step(hosted))
				receipt(vm,"blocked",keys)
				vm.resume_click()
				receipt(vm,"click",keys)
			if vm.executed_insns > 16:
				quit(1)
				return
		vm.reset_execution(0)
		receipt(vm,"reset",keys)
		case_id += 1
	print("HY_TEXT_ORACLE=",case_id)
	quit(0)
