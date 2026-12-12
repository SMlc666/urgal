extends SceneTree

func _initialize() -> void:
	var vm := SR01ScriptVM.new()
	vm.code = PackedByteArray([0x67, 0, 0x68, 0])
	vm.pending_bg = 21
	vm.active_bg = 10
	vm.pending_chars = [22, -1, 33]
	vm.active_chars = [-1, 12, -1]
	vm.stack = [19]
	var events: Array = []
	vm.stage_command.connect(func(cmd: String, args: Array): events.append([cmd, args]))
	var errors := 0
	if not vm.step() or vm.active_chars != [22, -1, 33] or vm.active_bg != 10 or vm.pending_bg != 21 or vm.stack != [19] or events.size() != 1:
		printerr("0x67 must commit only the pending characters")
		errors += 1
	vm.pending_chars[0] = 44
	if vm.active_chars[0] != 22:
		printerr("0x67 must not alias the active and pending arrays")
		errors += 1
	if not vm.step() or vm.active_chars != [-1, -1, -1] or vm.pending_chars != [-1, -1, -1] or vm.active_bg != 10 or vm.pending_bg != 21 or vm.stack != [19] or events.size() != 2:
		printerr("0x68 must clear both character banks, leaving background and operands alone")
		errors += 1
	print("Character-only stage opcodes: failures=", errors)
	quit(errors)
