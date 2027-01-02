extends SceneTree
var halt_reason:=""
var event:=""
func state(vm:SR01ScriptVM)->String:
	return "%d,%d,%d"%[vm.waiting_media,int(vm.waiting_rhythm),vm.pending_song_id]
func observe(vm:SR01ScriptVM,tag:String,arg:String)->void:
	assert(event.is_empty())
	event="%d/%s/%s/%s/%d"%[vm.script_id,tag,arg,state(vm),int(vm.halted)]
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
	print("FLOW\t%d\t%s\t%d\t%d\t%s\t%s\t%d\t%s\t%s\t%s"%[id,label,vm.executed_insns,vm.pc,",".join(stack),";".join(frames),vm.ret_reg,halt_reason.to_utf8_buffer().hex_encode(),state(vm),event])
func _initialize()->void:
	var path:=OS.get_cmdline_user_args()[0]
	var id:=0
	for line in FileAccess.get_file_as_string(path).split("\n",false):
		var vm:=SR01ScriptVM.new()
		if not vm.load_script(line.hex_decode()):quit(1);return
		halt_reason=""
		event=""
		vm.vm_halted.connect(func(reason:String):halt_reason=reason)
		var scene:=func(name:String):observe(vm,"SCENE",name.to_utf8_buffer().hex_encode())
		var opening:=func(n:int):observe(vm,"OPENING",str(n))
		var ending:=func(n:int):observe(vm,"ENDING",str(n))
		var title:=func():observe(vm,"TITLE","")
		var rhythm:=func(n:int):observe(vm,"RHYTHM",str(n))
		vm.scene_requested.connect(scene)
		vm.movie_triggered.connect(opening)
		vm.ending_triggered.connect(ending)
		vm.title_return_requested.connect(title)
		vm.rhythm_triggered.connect(rhythm)
		var requests:=0
		while true:
			event=""
			var ok:=vm.step()
			receipt(vm,id,"step" if ok else "false")
			if not ok:break
			if vm.waiting_media!=vm.Media.NONE or vm.waiting_rhythm:
				event=""
				assert(not vm.step())
				receipt(vm,id,"blocked")
				if vm.waiting_media!=vm.Media.NONE:
					# Neutral logical completion; no movie or media is loaded.
					vm.waiting_media=vm.Media.NONE
					receipt(vm,id,"media")
				else:
					var gauges:=[-99,0,17,59,60,999]
					vm.submit_rhythm_result(gauges[(id+requests)%gauges.size()])
					receipt(vm,id,"rhythm")
					vm.submit_rhythm_result(59)
					receipt(vm,id,"duplicate")
				requests+=1
			assert(vm.executed_insns<=400)
		vm.reset_execution(0)
		halt_reason=""
		event=""
		receipt(vm,id,"reset")
		vm.scene_requested.disconnect(scene)
		vm.movie_triggered.disconnect(opening)
		vm.ending_triggered.disconnect(ending)
		vm.title_return_requested.disconnect(title)
		vm.rhythm_triggered.disconnect(rhythm)
		id+=1
	print("HY_FLOW_ORACLE=",id)
	quit(0)
