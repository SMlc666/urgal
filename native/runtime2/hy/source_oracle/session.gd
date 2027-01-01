extends SceneTree

func receipt(vm:SR01ScriptVM,id:int,tag:String,ran:int,budget_pending:bool)->void:
	var state := "halt" if vm.halted else "visibility" if vm.visibility_yield else "reveal" if vm.revealing_text else "click" if vm.waiting_click else "timer" if vm.pause_phase == vm.Pause.TIMER else "released" if vm.pause_phase == vm.Pause.RELEASED else "budget" if budget_pending else "ready"
	print("SESSION\t%d\t%s\t%d\t%s\t%d\t%d\t%d\t%d,%d,%d,%d,%d\t%d\t%d\t%s" %[id,tag,ran,state,vm.pc,vm.executed_insns,vm.ret_reg,vm.date_month,vm.date_day,vm.time_hour,vm.time_minute,vm.calendar_remainder_ms,int(vm.authored_text_was_read),vm.wait_timer_ms,vm.message_buffer])

func _initialize()->void:
	var id:=0
	for line in FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]).split("\n",false):
		var fields:=line.split("\t")
		var vm:=SR01ScriptVM.new()
		assert(vm.load_script(fields[0].hex_decode()))
		assert(vm.authored_image_sha.hex_encode()==fields[1])
		vm.date_month=11
		vm.date_day=28
		vm.time_hour=9
		vm.time_minute=0
		vm.calendar_remainder_ms=321
		var p:=KogadoHyMainPlayer.new()
		p.engine.vm=vm
		p.app_state=p.AppState.AVG
		var budget:=fields[2].to_int()
		var skipping:=fields[3]=="1"
		var deltas:=[0.,0.001,1./120.,1./60.,0.999,0.001,1./30.,1./30.,0.5,1.0]
		var delivery:=0
		var ran:=vm.run_steps(budget,false,false,true)
		var pending:=ran==budget and p._runnable(vm)
		receipt(vm,id,"pump",ran,pending)
		while not vm.halted:
			if vm.revealing_text:
				vm.complete_authored_text()
				vm.resume_click()
				p._pause_elapsed=0
				ran=vm.run_steps(budget,false,false,true)
				pending=ran==budget and p._runnable(vm)
				receipt(vm,id,"reveal",ran,pending)
			elif vm.waiting_click:
				vm.resume_click()
				p._pause_elapsed=0
				ran=vm.run_steps(budget,false,false,true)
				pending=ran==budget and p._runnable(vm)
				receipt(vm,id,"click",ran,pending)
			else:
				var resume:=vm.visibility_yield or pending
				if vm.pause_phase!=vm.Pause.NONE:
					resume=p._advance_script_pause(deltas[delivery%deltas.size()],skipping)
				delivery+=1
				ran=0
				if resume:
					p._pause_elapsed=0
					ran=vm.run_steps(budget,false,false,true)
					pending=ran==budget and p._runnable(vm)
				receipt(vm,id,"tick",ran,pending)
			assert(delivery<400 and vm.executed_insns<200)
		p.audio_mgr.free()
		p.free()
		id+=1
	print("HY_SESSION_ORACLE=",id)
	quit(0)
