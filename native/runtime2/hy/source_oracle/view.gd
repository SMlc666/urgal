extends SceneTree
var retained:={}
func observe(vm:SR01ScriptVM,cmd:String,args:Array)->void:
	if cmd=="STAGE_DRAW":
		retained={"bg":int(args[0]),"chars":args[1].duplicate()}
		retained.merge(HySurfaceRenderer.stage_variant(args[0],vm.time_hour,vm.place_id))
		vm.waiting_stage=true
	elif cmd=="ACTOR_BANK_DRAW":
		retained["chars"]=args[0].duplicate()
		vm.waiting_stage=true
	elif cmd=="CHARA_COMMIT" or cmd=="CHARA_SHIFT":
		retained["chars"]=args[1].duplicate()

func ints(values:Array)->String:
	var a:=PackedStringArray()
	for v in values:a.append(str(v))
	return ",".join(a)

func receipt(vm:SR01ScriptVM,p:KogadoHyMainPlayer,id:int,tag:String)->void:
	var state:="halt" if vm.halted else "stage" if vm.waiting_stage else "reveal" if vm.revealing_text else "click" if vm.waiting_click else "ready"
	var variant:="-"
	if retained.get("bg",-2)==vm.active_bg and retained.has("stage_asset"):
		variant="%d,%d,%d"%[retained.stage_asset,int(retained.perspective_rain),int(retained.masked_window_rain)]
	var count:=int(p.avg_visible_chars) if vm.revealing_text else vm.message_buffer.length()
	print("VIEW\t%d\t%s\t%s\t%d\t%d\t%s\t%s\t%d,%d,%d,%d\t%d\t%s\t%d\t%d"%[id,tag,state,vm.pc,vm.active_bg,ints(vm.active_chars),variant,vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.get_weekday(),vm.message_buffer.to_utf8_buffer().hex_encode(),count,int(vm.waiting_click)])

func _initialize()->void:
	var id:=0
	for line in FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]).split("\n",false):
		var f:=line.split("\t")
		var vm:=SR01ScriptVM.new()
		assert(vm.load_script(f[0].hex_decode()))
		assert(vm.authored_image_sha.hex_encode()==f[1])
		vm.date_month=11
		vm.date_day=28
		vm.time_hour=f[2].to_int()
		vm.time_minute=59
		vm.calendar_remainder_ms=59999
		var p:=KogadoHyMainPlayer.new()
		p.engine.vm=vm
		p.app_state=p.AppState.AVG
		p.config_state.text_speed=f[3].to_int()
		retained={}
		var callback:=func(cmd:String,args:Array):observe(vm,cmd,args)
		vm.stage_command.connect(callback)
		vm.dialogue_emitted.connect(p._on_vm_dialogue)
		vm.run_steps(64,false,false,true)
		receipt(vm,p,id,"pump")
		while not vm.halted:
			if vm.waiting_stage:
				vm.waiting_stage=false
				vm.run_steps(64,false,false,true)
				receipt(vm,p,id,"stage")
			elif vm.revealing_text:
				var interval:=p._typewriter_interval()
				for delta:float in [0.0,0.001,1.0/30.0,0.1,1.0]:
					p.avg_visible_chars=float(vm.message_buffer.length()) if interval==0 else minf(float(vm.message_buffer.length()),HyConfigState.step_typewriter_reveal(p.avg_visible_chars,delta,interval))
					receipt(vm,p,id,"reveal")
				# Neutral generated presenter supplies completed paint, not a GPU frame.
				p.avg_visible_chars=float(vm.message_buffer.length())
				receipt(vm,p,id,"filled")
				vm.complete_authored_text()
				vm.resume_click()
				vm.run_steps(64,false,false,true)
				receipt(vm,p,id,"painted")
			elif vm.waiting_click:
				vm.resume_click()
				vm.run_steps(64,false,false,true)
				receipt(vm,p,id,"click")
			else:
				assert(false,"unexpected unblocked source")
		vm.stage_command.disconnect(callback)
		vm.dialogue_emitted.disconnect(p._on_vm_dialogue)
		p.audio_mgr.free()
		p.free()
		id+=1
	print("HY_VIEW_ORACLE=",id)
	quit(0)
