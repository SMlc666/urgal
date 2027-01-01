extends SceneTree

func receipt(p:KogadoHyMainPlayer,id:int,index:int,result:bool)->void:
	var vm:=p.engine.vm
	print("AVG\t%d\t%d\t%d\t%d\t%d,%d,%d,%d,%d,%d,%d\t%.9f,%.9f\t%d,%d,%d" %[id,index,int(result),vm.pc,int(p.avg_auto_mode),int(p.avg_skip_mode),int(p._forms.ctrl_skip_held()),int(p.avg_menu_open),int(p.avg_mes_visible),p._manual_mes.phase,p._manual_mes.concealed,p.avg_auto_accum,p.avg_skip_accum,p.avg_anim_tick,p._auto_button_tick(),p.avg_anim_tick-p._skip_selected_at])

func _initialize()->void:
	var id:=0
	for line in FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]).split("\n",false):
		var fields:=line.split("\t")
		var vm:=SR01ScriptVM.new()
		assert(vm.load_script(fields[0].hex_decode()))
		vm.message_visible=true
		var p:=KogadoHyMainPlayer.new()
		p.engine.vm=vm
		p.app_state=p.AppState.AVG
		p.config_state.auto_delay=fields[1].to_int()
		p._step_vm_until_pause(64)
		var index:=0
		for action in fields.slice(2):
			var a:=action.split(":")
			var result:=false
			match a[0]:
				"A":p.avg_auto_mode=a[1]=="1"
				"S":p.avg_skip_mode=a[1]=="1"
				"M":p.avg_menu_open=a[1]=="1"
				"F":
					# Real input ownership clear, no synthetic device events.
					p._forms._focused=a[1]=="1"
					if not p._forms._focused:p._forms.clear_ctrl_skip()
				"K":
					var e:=InputEventKey.new()
					e.keycode=KEY_CTRL
					e.location=[KEY_LOCATION_UNSPECIFIED,KEY_LOCATION_LEFT,KEY_LOCATION_RIGHT][a[1].to_int()]
					e.pressed=a[2]=="1"
					e.echo=a[3]=="1"
					assert(p._forms._route_ctrl_skip(e))
				"H":
					# Exact request_manual_mes logical admission and crop owner,
					# excluding its actual renderer call (neutral test has no art).
					if not p.avg_menu_open:
						if a[1]=="1":
							result=p._manual_mes.begin_show(vm.get_instance_id())
						elif not p.manual_mes_owns_input() and p.avg_mes_visible and not vm.novel_mode and vm.message_visible and (vm.waiting_click or vm.waiting_choice):
							p._manual_mes.begin_hide(vm.get_instance_id())
							p._forms.clear_ctrl_skip()
							result=true
						if result:p.avg_mes_visible=a[1]=="1"
				"X":
					if not p.avg_menu_open and not p.manual_mes_owns_input() and vm.waiting_click:
						p._clear_avg_advance_modes()
						vm.resume_click()
						p._step_vm_until_pause(64)
						result=true
				"T":
					var delta:=a[1].to_float()
					if not p.avg_menu_open:
						var manual:=p.manual_mes_owns_input()
						if manual:
							result=p._manual_mes.step(delta)
						else:
							p._advance_avg_button_animation(delta)
							var skipping:=p._skip_unprotected()
							if not skipping:p.avg_skip_accum=0.0
							if vm.waiting_click:
								if skipping:
									p.avg_skip_accum+=delta
									if p.avg_skip_accum>=p.SKIP_ADVANCE_DELAY:
										p.avg_skip_accum=0.0
										result=true
								elif p.avg_auto_mode and a[3]=="1" and a[2]=="0" and p._auto_clock.click_wait.advance(delta,p.config_state.get_auto_advance_ticks()):
									p.avg_auto_accum=0.0
									result=true
								if result:
									vm.resume_click()
									p._step_vm_until_pause(64)
			receipt(p,id,index,result)
			index+=1
		p.audio_mgr.free()
		p.free()
		id+=1
	print("HY_AVG_ORACLE=",id)
	quit(0)
