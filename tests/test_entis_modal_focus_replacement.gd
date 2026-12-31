extends SceneTree
## Ordinary authored CSX siblings can replace one another within the same
## published frame. Returning to a surviving scope must restore its own
## focus, not borrow the just-retired sibling's bookmark.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const F := preload("res://tests/entis_bitmap_fixture.gd")
const P := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _focus(id: String) -> PackedByteArray:
	return D._exec("window","SetFocus",F.string_bytes(id),1)

static func _poll() -> PackedByteArray:
	return D._exec("window","GetCommand",D._data("receipt")+D._int(0),2)

static func _wait(stage: int, poll := true) -> PackedByteArray:
	return (_poll() if poll else PackedByteArray())+P._story_field("state","x",D._int(stage))+F.authored_wait()

static func _show(scope: String, z: int, id: String) -> PackedByteArray:
	return P._csx_create_form(scope,scope)+D._exec(scope,"SetVisible",D._int(1),1)+P._csx_attach_root(scope,z)+_focus(id)

static func _siblings(sequential: bool, mode: String, parent: String, id: String) -> PackedByteArray:
	var code := D._call("FirstDialog",0)+PackedByteArray([1])
	if sequential: code += _wait(3)
	code += D._call("SecondDialog",0)+PackedByteArray([1])
	if mode.ends_with("override"):
		code += _focus(id+"_ALT")
	elif mode.ends_with("disabled"):
		code += D._exec(parent,"Enable",D._int(0)+F.string_bytes(id),2)
	elif mode.ends_with("detached"):
		code += D._exec(parent,"DetachAllSprite")
	return code+_wait(5)+_wait(6)

static func _fixture(game: String, mode: String) -> bool:
	var xml := '<forms><image id="pixel" src="tile.eri"/><style id="button"><normal image="pixel"/></style>'
	for pair: Array in [["base","ID_BASE"],["parent","ID_PARENT"],["first","ID_FIRST"],["second","ID_SECOND"]]:
		xml += '<page id="%s" width="320" height="100"><button id="%s" style="button" x="30" y="20"/>' % pair
		xml += '<button id="%s_ALT" style="button" x="120" y="20"/></page>' % pair[1]
	xml += '</forms>'
	if not D.write(game) or not P._write_fixture_bytes(game.path_join("system/focus.noa"),F.pack_noa({"system.inf":xml.to_utf8_buffer(),"tile.eri":F.gray8_eri([90])})):
		return false
	var objects := {"base":"Sprite","parent":"Sprite","first":"Sprite","second":"Sprite","window":"Window","skin":"ResourceManager","receipt":"WndSpriteCmd","state":"Point"}
	var nested := mode.begins_with("nested")
	var sequential := mode.ends_with("sequential")
	var collapse := mode=="nested-collapse-sibling"
	var code := D._enter("main")+D._exec("skin","LoadResource",F.string_bytes("focus.noa"),1)
	code += _show("base",3,"ID_BASE")+D._call("ScenarioLoop",0)+PackedByteArray([9,1])
	var entries := {"main":0,"ScenarioLoop":code.size()}
	code += D._enter("ScenarioLoop")+_wait(0)
	if nested:
		code += D._call("ParentDialog",0)+PackedByteArray([1])
		code += D._call("SecondDialog",0)+PackedByteArray([1])+_wait(5)+_wait(6) if collapse else _wait(7)+_wait(8)
	else:
		code += _siblings(sequential,mode,"base","ID_BASE")
	code += F.authored_wait()+PackedByteArray([9,1])
	if nested:
		entries["ParentDialog"]=code.size()
		code += D._enter("ParentDialog")+_show("parent",2,"ID_PARENT")+_wait(1)
		code += D._call("FirstDialog",0)+PackedByteArray([1]) if collapse else _siblings(sequential,mode,"parent","ID_PARENT")
		code += P._csx_detach_root("parent")+PackedByteArray([9,1])
	for pair: Array in [["FirstDialog","first","ID_FIRST",2],["SecondDialog","second","ID_SECOND",4]]:
		entries[pair[0]]=code.size()
		code += D._enter(pair[0])+_show(pair[1],0,pair[2])+_wait(pair[3])+P._csx_detach_root(pair[1])+PackedByteArray([9,1])
	return F.write_program(game,code,entries,objects)

static func _stage(vm: VM) -> int:
	var state := vm.data_by_name.get("state") as VM.CsxInstance
	return int(state.get_field("x")) if state != null else -1

static func _frames(vm: VM) -> Array[String]:
	var names: Array[String] = []
	for frame: VM.StackFrame in vm.native_modal_frames(false):
		names.append(frame.name)
	return names

static func _button(player: Variant, vm: VM, scope: String, id: String) -> TextureButton:
	var form := vm.data_by_name.get(scope) as HOST.HostSprite
	var item := form.find_sprite_item(id) if form != null else null
	var wrapper := player.host_sprite_controls.get(item.get_instance_id()) as Control if item != null else null
	return wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null

func _expect_focus(player: Variant, vm: VM, scope: String, id: String, label: String) -> void:
	var button := _button(player,vm,scope,id)
	var form := vm.data_by_name.get(scope) as HOST.HostSprite
	var item := form.find_sprite_item(id) if form != null else null
	var actual := vm.native_ui_host_window().focused_sprite
	_check(item!=null and actual==item and button!=null and button.has_focus() and not button.disabled and button.is_visible_in_tree(),
		"Actual projected/authored focus %s: %s (got %s)" % [id,label,actual.btn_id if actual!=null else "<none>"])

func _advance(player: Variant, vm: VM, stage: int, label: String) -> bool:
	# Exactly one ordinary runtime frame crosses the authored sleep boundary.
	# An intervening projected parent frame would mask the sibling regression.
	var now := maxi(Time.get_ticks_usec(),vm.cooperative_sleep_deadline_usec)+1
	player.run_runtime_frame(0.0,now)
	await process_frame
	var ok := vm.cooperative_sleep_deadline_usec>now and _stage(vm)==stage and vm.last_error.is_empty()
	_check(ok,"Actual next authored wait %d in one runtime frame: %s (got %d %s)" % [stage,label,_stage(vm),vm.last_error])
	return ok

static func _press_return(view: Viewport) -> void:
	for down: bool in [true,false]:
		var event := InputEventKey.new()
		event.keycode=KEY_ENTER
		event.physical_keycode=KEY_ENTER
		event.pressed=down
		view.push_input(event,true)

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-modal-focus")
	if temp==null or not _fixture(temp.get_current_dir().path_join("game"),mode):
		_check(false,"Generate authored focus fixture: "+mode)
		return
	var view := SubViewport.new()
	view.size=Vector2i(1280,800)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root=temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false,"Ordinary generated modal focus boot: "+mode)
		view.free()
		return
	var player: Variant=launcher.active_player
	var vm := player.vm as VM
	var end := Time.get_ticks_msec()+2500
	while Time.get_ticks_msec()<end:
		await process_frame
		if vm==null: vm=player.vm as VM
		if vm!=null and vm.cooperative_sleep_deadline_usec>0: break
	player.set_process(false)
	if vm==null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Actual authored base focus first wait: "+mode)
		launcher.stop_game()
		view.free()
		return
	var nested := mode.begins_with("nested")
	var sequential := mode.ends_with("sequential")
	var collapse := mode=="nested-collapse-sibling"
	var parent := "parent" if nested else "base"
	var id := "ID_PARENT" if nested else "ID_BASE"
	var parent_frames: Array[String] = []
	if nested: parent_frames.append("ParentDialog")
	_check(_stage(vm)==0 and _frames(vm).is_empty(),"Actual base focus stage "+mode)
	_expect_focus(player,vm,"base","ID_BASE",mode)
	var retired_parent: TextureButton
	if nested:
		await _advance(player,vm,1,mode)
		_check(_frames(vm)==parent_frames,"Actual parent dialog frame: "+mode)
		_expect_focus(player,vm,parent,id,mode)
		retired_parent=_button(player,vm,parent,id)
	await _advance(player,vm,2,mode)
	_check(_frames(vm)==parent_frames+["FirstDialog"],"Actual first sibling owns modal frame: "+mode)
	_expect_focus(player,vm,"first","ID_FIRST",mode)
	var retired := _button(player,vm,"first","ID_FIRST")
	if sequential:
		await _advance(player,vm,3,mode)
		_check(_frames(vm)==parent_frames,"Actual separate parent publication: "+mode)
		_expect_focus(player,vm,parent,id,mode)
	await _advance(player,vm,4,mode)
	if collapse:
		_check(not is_instance_valid(retired_parent),"Both old modal owners retire in the one frame: "+mode)
		parent_frames.clear()
		parent="base"
		id="ID_BASE"
	_check(_frames(vm)==parent_frames+["SecondDialog"] and not is_instance_valid(retired),"Actual sibling replaces closing owner: "+mode)
	_expect_focus(player,vm,"second","ID_SECOND",mode)
	await _advance(player,vm,5,mode)
	_check(_frames(vm)==parent_frames,"Actual second dialog returns to surviving parent: "+mode)
	var negative := mode.ends_with("disabled") or mode.ends_with("detached")
	var expected := "" if negative else id+"_ALT" if mode.ends_with("override") else id
	if negative:
		var invalid := _button(player,vm,parent,id)
		_check((invalid==null or invalid.disabled) and view.gui_get_focus_owner()==null,"Invalid surviving parent's bookmark must not focus another control: "+mode)
	else:
		_expect_focus(player,vm,parent,expected,mode)
	_press_return(view)
	_check(player.host.pending_command_count()==(0 if negative else 1),"Ordinary focused control queues only its actual command: "+mode)
	await _advance(player,vm,6,mode)
	var receipt := vm.data_by_name.get("receipt") as HOST.HostWndSpriteCmd
	var actual_id := str(receipt.fields.get("strID","")) if receipt!=null else "<missing receipt>"
	_check(receipt!=null and actual_id==expected and player.host.pending_command_count()==0,"Ordinary physical Return reaches restored scope exactly once: "+mode+" actual="+actual_id)
	if nested and not collapse:
		await _advance(player,vm,7,mode)
		_check(_frames(vm).is_empty(),"Actual surviving parent returns to base: "+mode)
		_expect_focus(player,vm,"base","ID_BASE",mode)
		_press_return(view)
		await _advance(player,vm,8,mode)
		_check(receipt!=null and str(receipt.fields.get("strID",""))=="ID_BASE" and player.host.pending_command_count()==0,"Original base focus and ordinary command restored: "+mode)
	_check(vm.last_error.is_empty(),"No ordinary CSX error: "+mode)
	print("MODAL_FOCUS_REPLACEMENT mode=",mode," restored=",expected)
	launcher.stop_game()
	view.free()
	await process_frame

func _run() -> void:
	for mode: String in ["root-sequential","root-sibling","nested-sequential","nested-sibling","nested-sibling-override","nested-sibling-disabled","nested-sibling-detached","nested-collapse-sibling"]:
		await _exercise(mode)
	if failures==0:
		print("PASS entis_modal_focus_replacement: ordinary sibling/nested/root focus, explicit override and invalid bookmark controls")
	quit(0 if failures==0 else 1)
