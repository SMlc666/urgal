extends SceneTree
## Two independent authored form controls can expose the same leaf ID.
## Tracking batches retain the newest position per live sender, not per name.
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

static func _show(name: String, x: int, position: int) -> PackedByteArray:
	return P._csx_create_form(name, name) + D._exec(name,"SetVisible",D._int(1),1) \
		+ D._exec(name,"SetPosition",D._int(x)+D._int(32),2) \
		+ D._exec(name,"SetHorzScrollRange",D._int(100)+F.string_bytes("ID_BAR"),2) \
		+ D._exec(name,"SetHorzScrollPos",D._int(position)+F.string_bytes("ID_BAR"),2) \
		+ D._exec("panel","AddSprite",D._int(1)+D._data(name),2)

static func _poll(field: String, receiver: String) -> PackedByteArray:
	return F.receipt("window","GetCommand",D._data(receiver)+D._int(0),2,field,"state")

static func _sample() -> PackedByteArray:
	return F.receipt("left","GetHorzScrollPos",F.string_bytes("ID_BAR"),1,"lp","state") \
		+ F.receipt("right","GetHorzScrollPos",F.string_bytes("ID_BAR"),1,"rp","state")

static func _wait(stage: int) -> PackedByteArray:
	return _sample()+P._story_field("state","x",D._int(stage))+F.authored_wait()

static func _fixture(game: String) -> bool:
	var xml := '<forms><image id="pixel" src="tile.eri"/>'
	xml += '<style id="h"><arrange type="horz"/><normal bar="pixel"/></style>'
	xml += '<page id="panel" width="640" height="200"/>'
	for page in ["left","right"]:
		xml += '<page id="%s" width="240" height="100"><scroll_bar id="ID_BAR" style="h" x="16" y="16" width="180" height="24"/></page>' % page
	xml += '</forms>'
	if not D.write(game) or not P._write_fixture_bytes(game.path_join("system/scroll.noa"), F.pack_noa({"system.inf":xml.to_utf8_buffer(),"tile.eri":F.gray8_eri([80])})):
		return false
	# The ordinary hosted Window occupies the ABI data slot 4.
	var objects := {"panel":"Sprite","left":"Sprite","right":"Sprite","skin":"ResourceManager","window":"Window","first":"WndSpriteCmd","second":"WndSpriteCmd","third":"WndSpriteCmd","state":"Point"}
	var code := D._enter("main")+D._exec("skin","LoadResource",F.string_bytes("scroll.noa"),1)+D._call("ScenarioLoop",0)+PackedByteArray([9,1])
	var entries := {"main":0,"ScenarioLoop":code.size()}
	code += D._enter("ScenarioLoop")+D._call("ConfigDialog",0)+PackedByteArray([9,1])
	entries["ConfigDialog"]=code.size()
	code += D._enter("ConfigDialog")+P._csx_create_form("panel","panel")+D._exec("panel","SetVisible",D._int(1),1)
	code += _show("left",32,20)+_show("right",320,60)+P._csx_attach_root("panel",1)
	code += _poll("initial","first")+_wait(0)
	code += _poll("one","first")+_poll("two","second")+_poll("three","third")+_wait(1)
	# Retire only the left subtree before the next actual typed GetCommand.
	code += D._exec("panel","DetachSprite",D._data("left"),1)+_poll("after_detach","first")+_poll("stale","second")+_wait(2)
	code += P._csx_attach_root("panel",1)+D._exec("panel","AddSprite",D._int(1)+D._data("left"),2)+_wait(3)
	code += _poll("fresh","first")+_poll("tail","second")+_wait(4)+F.authored_wait()+PackedByteArray([9,1])
	return F.write_program(game,code,entries,objects)

static func _slider(player: Variant, sprite: HOST.HostSprite) -> Slider:
	var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control if sprite != null else null
	return wrapper.get_node_or_null("NativeScroll") as Slider if wrapper != null else null

func _key(view: Viewport, slider: Slider) -> void:
	if slider == null:
		_check(false,"Missing projected slider")
		return
	slider.grab_focus()
	_check(view.gui_get_focus_owner() == slider and slider.editable and slider.is_visible_in_tree(),"Actual distinct authored slider owns keyboard focus")
	for down: bool in [true,false]:
		var e := InputEventKey.new()
		e.keycode=KEY_RIGHT
		e.physical_keycode=KEY_RIGHT
		e.pressed=down
		view.push_input(e,true)

static func _commands(host: HOST) -> Array:
	var result: Array = []
	for event: Dictionary in host.pending_commands_snapshot():
		result.append([event.get("source_sprite_id"),event.get("id"),event.get("notification"),event.get("parameter")])
	return result

static func _command(sprite: HOST.HostSprite, value: int) -> Array:
	return [sprite.get_instance_id(),"ID_BAR",4,value]

func _receipt(vm: VM, name: String, value: int, label: String) -> void:
	var cmd := vm.data_by_name.get(name) as HOST.HostWndSpriteCmd
	_check(cmd != null and cmd.fields.get("strID") == "ID_BAR" and int(cmd.fields.get("nNotification",-1)) == 4 and int(cmd.fields.get("nParameter",-1)) == value,"Actual authored GetCommand output: "+label)

func _advance(player: Variant, vm: VM, state: VM.CsxInstance, stage: int) -> bool:
	var now := maxi(Time.get_ticks_usec(),vm.cooperative_sleep_deadline_usec)+1
	player.run_runtime_frame(0.0,now)
	await process_frame
	var ok := vm.cooperative_sleep_deadline_usec > now and int(state.get_field("x")) == stage and vm.last_error.is_empty()
	_check(ok,"Actual Config continuation: %d" % stage)
	return ok

func _run() -> void:
	var temp := DirAccess.create_temp("urgal-entis-scroll-owner")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game")):
		quit(2)
		return
	var view := SubViewport.new()
	view.size=Vector2i(1280,800)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root=temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		view.free()
		quit(2)
		return
	var player: Variant=launcher.active_player
	var vm := player.vm as VM
	var limit := Time.get_ticks_msec()+2500
	while Time.get_ticks_msec()<limit:
		await process_frame
		if vm == null: vm=player.vm as VM
		if vm!=null and vm.cooperative_sleep_deadline_usec>0: break
	await process_frame
	player.set_process(false)
	var left := vm.data_by_name.get("left") as HOST.HostSprite if vm!=null else null
	var right := vm.data_by_name.get("right") as HOST.HostSprite if vm!=null else null
	var state := vm.data_by_name.get("state") as VM.CsxInstance if vm!=null else null
	var a := left.find_sprite_item("ID_BAR") if left!=null else null
	var b := right.find_sprite_item("ID_BAR") if right!=null else null
	var sa := _slider(player,a)
	var sb := _slider(player,b)
	if vm==null or state==null or a==null or b==null or sa==null or sb==null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Actual generated Config and two independently attached projected scrollbars")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	_check(a != b and a.parent_sprite != b.parent_sprite and a.get_root_window() == b.get_root_window() and int(state.get_field("initial"))==0,"Independent same-window authored scroll owners")
	_check(vm.front_native_modal_frame(false)!=null and vm.front_native_modal_frame(false).name=="ConfigDialog","Actual authored Config modal owns both controls")
	_key(view,sa)
	_key(view,sa)
	_check(_commands(player.host)==[_command(a,22)],"Same physical control coalesces to its own newest tracking position")
	_key(view,sb)
	_key(view,sb)
	_check(_commands(player.host)==[_command(a,22),_command(b,62)],"Same leaf ID must not coalesce a different live source")
	_key(view,sa)
	_check(_commands(player.host)==[_command(b,62),_command(a,23)],"Fresh tracking order preserves each live source's latest entry")
	await _advance(player,vm,state,1)
	_check(int(state.get_field("one"))==1 and int(state.get_field("two"))==1 and int(state.get_field("three"))==0,"Actual CSX consumes both independent updates once")
	_receipt(vm,"first",62,"right first")
	_receipt(vm,"second",23,"left second")
	_check(int(state.get_field("lp"))==23 and int(state.get_field("rp"))==62 and not player.host.has_pending_commands(),"Ordinary form readback remains independent")
	_key(view,sb)
	_key(view,sa)
	await _advance(player,vm,state,2)
	_check(int(state.get_field("after_detach"))==1 and int(state.get_field("stale"))==0 and not player.host.has_pending_commands(),"Retiring one subtree cannot discard the other source's tracking")
	_receipt(vm,"first",63,"surviving right owner")
	_check(a.get_root_window()==null and b.get_root_window()!=null,"Actual authored left subtree detached")
	await _advance(player,vm,state,3)
	sa=_slider(player,a)
	_key(view,sa)
	await _advance(player,vm,state,4)
	_check(int(state.get_field("fresh"))==1 and int(state.get_field("tail"))==0 and not player.host.has_pending_commands(),"Reattached owner receives only new genuine input")
	_receipt(vm,"first",25,"reattached left")
	_check(vm.last_error.is_empty(),"Ordinary Config completes without VM error")
	launcher.stop_game()
	view.free()
	if failures==0:
		print("PASS entis_scroll_command_owner: distinct same-ID tracking, actual ordered typed consumption, detach and reattach")
	quit(0 if failures==0 else 1)
