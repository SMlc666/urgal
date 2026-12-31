extends SceneTree
## Real generated authored Config edits both native scrollbar ranges while
## the existing Godot controls survive. Projection must not synthesize the
## same tracking commands reserved for a physical slider interaction.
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

static func _edit(axis: String, field: String, value: int) -> PackedByteArray:
	return D._exec("form","Set"+axis+"Scroll"+field,D._int(value)+F.string_bytes("ID_H" if axis=="Horz" else "ID_V"),2)

static func _range(maximum: int) -> PackedByteArray:
	return _edit("Horz","Range",maximum)+_edit("Vert","Range",maximum)

static func _position(h: int,v: int) -> PackedByteArray:
	return _edit("Horz","Pos",h)+_edit("Vert","Pos",v)

static func _poll(field: String) -> PackedByteArray:
	return F.receipt("window","GetCommand",D._data("receipt")+D._int(0),2,field,"state")

static func _sample() -> PackedByteArray:
	return F.receipt("form","GetHorzScrollPos",F.string_bytes("ID_H"),1,"hp","state")+F.receipt("form","GetVertScrollPos",F.string_bytes("ID_V"),1,"vp","state")

static func _wait(stage: int) -> PackedByteArray:
	return P._story_field("state","x",D._int(stage))+F.authored_wait()

static func _focus(id: String) -> PackedByteArray:
	return D._exec("window","SetFocus",F.string_bytes(id),1)

static func _fixture(game: String) -> bool:
	var xml := '<forms><image id="pixel" src="tile.eri"/>'
	xml += '<style id="h"><arrange type="horz"/><normal bar="pixel"/></style>'
	xml += '<style id="v"><arrange type="vert"/><normal bar="pixel"/></style>'
	xml += '<page id="range" width="400" height="240"><scroll_bar id="ID_H" style="h" x="32" y="32" width="180" height="24"/>'
	xml += '<scroll_bar id="ID_V" style="v" x="276" y="32" width="24" height="180"/></page></forms>'
	if not D.write(game) or not P._write_fixture_bytes(game.path_join("system/range.noa"), F.pack_noa({"system.inf":xml.to_utf8_buffer(),"tile.eri":F.gray8_eri([80])})):
		return false
	var objects := {"form":"Sprite","skin":"ResourceManager","receipt":"WndSpriteCmd","state":"Point","window":"Window"}
	var code := D._enter("main")+D._exec("skin","LoadResource",F.string_bytes("range.noa"),1)+D._call("ScenarioLoop",0)+PackedByteArray([9,1])
	var entries := {"main":0,"ScenarioLoop":code.size()}
	code += D._enter("ScenarioLoop")+D._call("ConfigDialog",0)+PackedByteArray([9,1])
	entries["ConfigDialog"]=code.size()
	code += D._enter("ConfigDialog")+P._csx_create_form("form","range")+D._exec("form","SetVisible",D._int(1),1)+P._csx_attach_root("form",1)
	code += _range(100)+_position(80,20)+_poll("initial")+_sample()+_wait(0)
	# SetRange clamps the existing logical model; SetPos then explicitly
	# selects very different values before that same normal publication.
	code += _range(40)+_position(30,10)+_sample()+_wait(1)
	code += _poll("shrink_a")+_poll("shrink_b")+_sample()+_wait(2)
	code += _range(120)+_position(60,40)+_sample()+_wait(3)
	code += _range(120)+_position(60,40)+_sample()+_wait(4)
	code += _range(0)+_sample()+_wait(5)
	code += _poll("zero_a")+_poll("zero_b")+_range(100)+_position(40,40)+_focus("ID_H")+_sample()+_wait(6)
	code += _poll("real_h")+_focus("ID_V")+_sample()+_wait(7)
	code += _poll("real_v")+_sample()+_wait(8)+F.authored_wait()+PackedByteArray([9,1])
	return F.write_program(game,code,entries,objects)

static func _stage(state: VM.CsxInstance) -> int:
	return int(state.get_field("x"))

func _advance(player: Variant, vm: VM, state: VM.CsxInstance, stage: int) -> bool:
	var now := maxi(Time.get_ticks_usec(),vm.cooperative_sleep_deadline_usec)+1
	player.run_runtime_frame(0.0,now)
	await process_frame
	var ok := vm.cooperative_sleep_deadline_usec>now and _stage(state)==stage and vm.last_error.is_empty()
	_check(ok,"Actual Config range continuation reaches wait %d" % stage)
	return ok

static func _projection(player: Variant, sprite: HOST.HostSprite) -> Dictionary:
	var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control if sprite!=null else null
	return {"slider":wrapper.get_node_or_null("NativeScroll"),"art":wrapper.get_node_or_null("NativeScrollArt")} if wrapper!=null else {}

func _check_thumb(projection: Dictionary, value: int, maximum: int, vertical: bool, label: String) -> void:
	var slider := projection.get("slider") as Slider
	var art: Variant = projection.get("art")
	if slider==null or art==null:
		_check(false,"Actual authored scroll projection unavailable: "+label)
		return
	var ratio := float(value)/float(maximum) if maximum>0 else 0.0
	var rail: Rect2 = art.track_rect
	var knob: Rect2 = art.knob_rect
	var expected := rail.get_center()
	if vertical:
		expected.y = rail.position.y+knob.size.y*0.5+maxf(0.0,rail.size.y-knob.size.y)*ratio
	else:
		expected.x = rail.position.x+knob.size.x*0.5+maxf(0.0,rail.size.x-knob.size.x)*ratio
	_check(slider.max_value==maximum and slider.value==(maximum-value if vertical else value) and slider.editable and slider.is_visible_in_tree(),
		"Native range/value from authored model: "+label)
	_check(art.knob_texture!=null and knob.size==Vector2(2,2) and knob.get_center().distance_to(expected)<=0.75,
		"Projected authored thumb geometry from range/position: %s (texture=%s knob=%s expected=%s)" % [label,art.knob_texture,knob,expected])

func _check_pair(player: Variant, form: HOST.HostSprite, state: VM.CsxInstance, projections: Array[Dictionary],
		h: int, v: int, maximum: int, label: String) -> void:
	_check(form.get_scroll_range("ID_H","horz")==maximum and form.get_scroll_range("ID_V","vert")==maximum and
		form.get_scroll_position("ID_H","horz")==h and form.get_scroll_position("ID_V","vert")==v,
		"Authored model survives view range application: %s got %d/%d" % [label,form.get_scroll_position("ID_H","horz"),form.get_scroll_position("ID_V","vert")])
	_check(int(state.get_field("hp"))==h and int(state.get_field("vp"))==v,"Actual CSX range position readback: "+label)
	_check(player.host.pending_command_count()==0,"Authored range projection emits no tracking commands: "+label)
	_check_thumb(projections[0],h,maximum,false,label+" horizontal")
	_check_thumb(projections[1],v,maximum,true,label+" vertical")

static func _key(view: Viewport, key: Key) -> void:
	for down: bool in [true,false]:
		var e := InputEventKey.new()
		e.keycode=key
		e.physical_keycode=key
		e.pressed=down
		view.push_input(e,true)

func _check_command(receipt: HOST.HostWndSpriteCmd,id: String,value: int,label: String) -> void:
	_check(receipt!=null and receipt.fields.get("strID")==id and int(receipt.fields.get("nNotification",-1))==4 and int(receipt.fields.get("nParameter",-1))==value,
		"Physical key produces its actual typed tracking receipt: "+label)

func _run() -> void:
	var temp := DirAccess.create_temp("urgal-entis-scroll-range")
	if temp==null or not _fixture(temp.get_current_dir().path_join("game")):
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
		if vm==null: vm=player.vm as VM
		if vm!=null and vm.cooperative_sleep_deadline_usec>0: break
	player.set_process(false)
	var form := vm.data_by_name.get("form") as HOST.HostSprite if vm!=null else null
	var state := vm.data_by_name.get("state") as VM.CsxInstance if vm!=null else null
	var receipt := vm.data_by_name.get("receipt") as HOST.HostWndSpriteCmd if vm!=null else null
	if vm==null or form==null or state==null or receipt==null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Actual Config form and first range wait")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	var scroll_h := form.find_sprite_item("ID_H")
	var scroll_v := form.find_sprite_item("ID_V")
	var projections: Array[Dictionary] = [_projection(player,scroll_h),_projection(player,scroll_v)]
	if scroll_h==null or scroll_v==null or projections[0].is_empty() or projections[1].is_empty():
		_check(false,"Actual native horizontal and vertical scroll controls")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	_check(_stage(state)==0 and vm.front_native_modal_frame(false)!=null and vm.front_native_modal_frame(false).name=="ConfigDialog","Actual authored Config modal owns input")
	_check_pair(player,form,state,projections,80,20,100,"initial")
	await _advance(player,vm,state,1)
	_check_pair(player,form,state,projections,30,10,40,"shrink + authored positions")
	await _advance(player,vm,state,2)
	_check(int(state.get_field("shrink_a"))==0 and int(state.get_field("shrink_b"))==0,"Actual CSX polls find no synthetic shrink tracking")
	_check_pair(player,form,state,projections,30,10,40,"settled after shrink")
	await _advance(player,vm,state,3)
	_check_pair(player,form,state,projections,60,40,120,"expand")
	await _advance(player,vm,state,4)
	_check_pair(player,form,state,projections,60,40,120,"unchanged range/position")
	await _advance(player,vm,state,5)
	_check_pair(player,form,state,projections,0,0,0,"clamp to zero")
	await _advance(player,vm,state,6)
	_check(int(state.get_field("zero_a"))==0 and int(state.get_field("zero_b"))==0,"Actual CSX polls find no synthetic zero-range tracking")
	_check_pair(player,form,state,projections,40,40,100,"restore range")
	_check(view.gui_get_focus_owner()==projections[0].slider,"Actual authored horizontal focus")
	_key(view,KEY_RIGHT)
	_check(player.host.pending_command_count()==1 and form.get_scroll_position("ID_H","horz")==41,"Real horizontal key queues one tracking change")
	await _advance(player,vm,state,7)
	_check(int(state.get_field("real_h"))==1,"Actual CSX consumed horizontal physical tracking once")
	_check_command(receipt,"ID_H",41,"horizontal")
	_check_pair(player,form,state,projections,41,40,100,"horizontal tracking")
	_check(view.gui_get_focus_owner()==projections[1].slider,"Actual authored vertical focus")
	_key(view,KEY_DOWN)
	_check(player.host.pending_command_count()==1 and form.get_scroll_position("ID_V","vert")==41,"Real vertical key queues one tracking change")
	await _advance(player,vm,state,8)
	_check(int(state.get_field("real_v"))==1,"Actual CSX consumed vertical physical tracking once")
	_check_command(receipt,"ID_V",41,"vertical")
	_check_pair(player,form,state,projections,41,41,100,"vertical tracking")
	_check(_projection(player,scroll_h).slider==projections[0].slider and _projection(player,scroll_v).slider==projections[1].slider,"Authored range changes retain both actual native controls")
	_check(vm.last_error.is_empty(),"Ordinary Config completed without CSX failure")
	launcher.stop_game()
	view.free()
	if failures==0:
		print("PASS entis_scroll_range_projection: authored range edits, model/readback/thumb identity and real tracking receipts")
	quit(0 if failures==0 else 1)
