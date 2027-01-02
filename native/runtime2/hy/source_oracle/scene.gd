extends SceneTree

class Resolver extends RefCounted:
	var images := {}
	func has_entry(path: String) -> bool:
		return images.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return images.get(path, PackedByteArray())

var entered := ""
func receipt(vm:SR01ScriptVM, id:int, tag:String)->void:
	assert(vm.current_scene_alias == entered)
	var stack := PackedStringArray()
	for v in vm.stack:stack.append(str(v))
	var c:=vm.calendar_limit
	print("SCENE\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d,%d,%d,%d,%d\t%d,%d,%d,%d\t%s" %[id,tag,vm.script_id,vm.pc,vm.executed_insns,int(vm.halted),",".join(stack),vm.vars[3],vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,c.x,c.y,c.z,c.w,entered])

func _initialize()->void:
	var id:=0
	for line in FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]).split("\n",false):
		var parts:=line.split("\t")
		var engine:=UrgalKogadoHyEngine.new()
		var vm:=SR01ScriptVM.new()
		var provider:=Resolver.new()
		provider.images["Script/scr1002"]=parts[1].hex_decode()
		provider.images["Script/Direct"]=parts[1].hex_decode()
		var vfs:=UrgalVFS.new()
		vfs.mount_provider("",provider)
		engine.vfs=vfs
		engine.vm=vm
		assert(engine.scene_table.parse_bytes(parts[2].hex_decode()))
		assert(vm.load_script(parts[0].hex_decode()))
		vm.date_month=11
		vm.date_day=27
		vm.time_hour=8
		vm.time_minute=37
		vm.calendar_remainder_ms=321
		vm.calendar_limit=Vector4i(12,31,23,59)
		entered=""
		var handler:=func(name:String):
			var rec:=engine.load_scene(name)
			entered=String(rec.get("alias",""))
		vm.scene_requested.connect(handler)
		while true:
			var ok:=vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:break
		# Source GOTO returns false even when the same VM now owns a new script.
		while not vm.halted:
			assert(vm.step())
			receipt(vm,id,"next")
		vm.scene_requested.disconnect(handler)
		id+=1
	print("HY_SCENE_ORACLE=",id)
	quit(0)
