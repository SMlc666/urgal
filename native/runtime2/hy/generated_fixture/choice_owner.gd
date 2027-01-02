extends SceneTree

# Actual unchanged predecessor VM executes the same authored neutral choice
# bytes with explicit analysis delivery, without display or game media.
func _initialize() -> void:
	var raw := FileAccess.get_file_as_bytes(OS.get_cmdline_user_args()[0])
	for selected in [0, 2]:
		var vm := SR01ScriptVM.new()
		if not vm.load_script(raw):
			quit(1)
			return
		vm.run_steps(64, true, false)
		if not vm.waiting_choice or vm.active_choices != PackedStringArray(["HELLO", "", "NEXT", ""]):
			quit(1)
			return
		if vm.next_choice(0, -1) != 0 or vm.next_choice(0, 1) != 2 or vm.next_choice(2, -1) != 0 or vm.next_choice(2, 1) != 2:
			quit(1)
			return
		vm.submit_choice(1)
		if not vm.waiting_choice:
			quit(1)
			return
		vm.submit_choice(selected)
		vm.run_steps(64, true, false)
		if not vm.halted or vm.waiting_choice:
			quit(1)
			return
		print("HY_GENERATED_BRANCH selected=%d asset=%d text=%s actor=%d" % [selected, vm.active_bg, vm.message_buffer, int(vm.active_chars[1] == 21)])
	quit(0)
