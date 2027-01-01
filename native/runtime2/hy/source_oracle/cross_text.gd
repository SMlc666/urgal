extends SceneTree

class Resolver extends RefCounted:
	var images := {}
	func has_entry(path: String) -> bool:
		return images.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return images.get(path, PackedByteArray())

var case_id := 0
var hosted_case := false
func receipt(vm: SR01ScriptVM, label: String, keys: PackedStringArray) -> void:
	var marks := PackedStringArray()
	for key in keys:
		marks.append(str(int(vm.system_data.authored_reads.has_key(key))))
	var digest := vm.authored_image_sha.hex_encode() if hosted_case else ""
	var stack := PackedStringArray()
	for value in vm.stack:
		stack.append(str(value))
	var phase := "panel" if vm.pending_novel_text != null else ("reveal" if vm.revealing_text else ("click" if vm.waiting_click else "ready"))
	print("CROSS_TEXT\t%d\t%s\t%d\t%d\t%s\t%d,%d,%d,%d,%d\t%s\t%d,%d,%d,%d,%d\t%s\t%d\t%d\t%d\t%s\t%s" % [case_id,label,vm.executed_insns,vm.pc,",".join(stack),vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,phase,int(vm.message_visible),int(vm.authored_text_was_read),vm.text_speed,int(vm.dispatch_override),vm.click_wait_epoch,vm.message_buffer.to_utf8_buffer().hex_encode(),int(vm.halted),vm.script_id,vm.script_checksum,digest,",".join(marks)])

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var v := line.split("\t")
		var provider := Resolver.new()
		var image_ids := [1000]
		var image_digests := [v[1].hex_decode()]
		for i in range(6,v.size()):
			var pair := v[i].split(":",true,2)
			var raw := pair[2].hex_decode()
			# Independently compute the exact digest via unchanged old image parser.
			var parsed := SR01ScriptVM.parse_script_image(raw)
			assert(parsed.authored_image_sha.hex_encode() == pair[1])
			image_ids.append(parsed.id)
			image_digests.append(parsed.authored_image_sha)
			provider.images["Script/scr%04d" % int(pair[0])] = raw
		var vfs := UrgalVFS.new()
		vfs.mount_provider("",provider)
		var vm := SR01ScriptVM.new()
		vm.script_source = vfs
		if not vm.load_script(v[0].hex_decode()) or vm.authored_image_sha.hex_encode() != v[1]:
			quit(1)
			return
		vm.date_month=11
		vm.date_day=1
		vm.time_hour=23
		vm.time_minute=59
		vm.calendar_remainder_ms=59999
		var hosted := v[2] == "1"
		hosted_case = hosted
		vm.novel_mode = v[3] == "1"
		vm.message_visible = v[4] == "1"
		var keys := PackedStringArray()
		for j in image_ids.size():
			for index in [1,2]:
				keys.append(vm.system_data.authored_reads.key_for(image_digests[j],image_ids[j],index))
		for j in keys.size():
			if (int(v[5]) & (1 << j)) != 0:
				vm.system_data.authored_reads.mark_key(keys[j])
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
			if vm.executed_insns > 100:
				quit(1)
				return
		vm.reset_execution(0)
		receipt(vm,"reset",keys)
		case_id += 1
	print("HY_CROSS_TEXT_ORACLE=",case_id)
	quit(0)
