extends SceneTree
## Real generated CSX loads authored InputFilter XML and consumes ordinary
## viewport key/mouse events through GetJoyButtonPushed and IsJoyButtonPushing.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const F := preload("res://tests/entis_bitmap_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const QUERY := 4 # authored button:0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _case(device: String, source: String, key: int, known := true, impulse := false) -> Dictionary:
	return {"device":device,"source":source,"key":key,"known":known,"impulse":impulse}

static func _cases() -> Array[Dictionary]:
	var cases: Array[Dictionary] = []
	for i in 10:
		cases.append(_case("keyboard","code:%02XH" % (0x60+i),KEY_KP_0+i))
	for pair: Array in [[0x6A,KEY_KP_MULTIPLY],[0x6B,KEY_KP_ADD],[0x6D,KEY_KP_SUBTRACT],[0x6E,KEY_KP_PERIOD],[0x6F,KEY_KP_DIVIDE]]:
		cases.append(_case("keyboard","code:%d" % pair[0],pair[1]))
	for i in 12:
		cases.append(_case("keyboard","code:%02xh" % (0x7c+i),KEY_F13+i))
	for pair: Array in [[0x0c,KEY_CLEAR],[0x12,KEY_ALT],[0x13,KEY_PAUSE],[0x14,KEY_CAPSLOCK],[0x2c,KEY_PRINT],
			[0x2f,KEY_HELP],[0x5d,KEY_MENU],[0x90,KEY_NUMLOCK],[0x91,KEY_SCROLLLOCK],
			[0x41,KEY_A],[0x7b,KEY_F12],[0x2d,KEY_INSERT],[0x1b,KEY_ESCAPE]]:
		cases.append(_case("keyboard","code:%02XH" % pair[0],pair[1]))
	# These inputs must remain unbound. A plausible physical event is only a
	# negative control, not a claimed equivalence for an ambiguous VK.
	for pair: Array in [["6CH",KEY_KP_PERIOD],["A0H",KEY_SHIFT],["BAH",KEY_SEMICOLON],["100H",KEY_A],["-1",KEY_A],["ggH",KEY_A]]:
		cases.append(_case("keyboard","code:"+pair[0],pair[1],false))
	for pair: Array in [["code:1",MOUSE_BUTTON_LEFT],["code:2",MOUSE_BUTTON_RIGHT],["code:4",MOUSE_BUTTON_MIDDLE],
			["code:26H",MOUSE_BUTTON_WHEEL_DOWN],["code:28H",MOUSE_BUTTON_WHEEL_UP],
			["up",MOUSE_BUTTON_WHEEL_DOWN],["down",MOUSE_BUTTON_WHEEL_UP]]:
		var wheel: bool = pair[1] in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]
		cases.append(_case("mouse",pair[0],pair[1],true,wheel))
	return cases

static func _filter_xml(c: Dictionary) -> PackedByteArray:
	# Keep the actual filter active even when the tested VK is unsupported.
	var xml := '<filter><key_assign><input device="%s" key="%s"/><output device="joystick" key="button:0"/></key_assign>' % [c.device,c.source]
	xml += '<key_assign><input device="keyboard" key="ascii:Q"/><output device="joystick" key="button:1"/></key_assign></filter>'
	return xml.to_utf8_buffer()

static func _open(name: String) -> PackedByteArray:
	return D._exec("filter","LoadInputFilter",F.string_bytes(name),1)+D._exec("filter","OpenFilter",D._int(0)+D._data("window"),2)+F.authored_wait()

static func _sample() -> PackedByteArray:
	return F.receipt("filter","IsJoyButtonPushing",D._int(QUERY),1,"held")+F.receipt("filter","GetJoyButtonPushed",D._int(QUERY),1,"edge")+D._exec("filter","FlushJoyButtonPushed")

const ENTER_STEPS := [
	[KEY_ENTER,true,-1,1], [KEY_KP_ENTER,true,-1,0],
	[KEY_ENTER,false,-1,0], [KEY_KP_ENTER,false,0,0],
	[KEY_KP_ENTER,true,-1,1], [KEY_KP_ENTER,false,0,0],
	[KEY_ENTER,true,-1,1], [KEY_ENTER,false,0,0],
]

static func _fixture(game: String, cases: Array[Dictionary]) -> bool:
	if not D.write(game): return false
	var objects := {"text":"MessageSprite","filter":"InputFilter","receipt":"Point","unused":"Sprite","window":"Window"}
	var code := D._enter("main") + D._call("ScenarioLoop",0) + PackedByteArray([9,1])
	var entries := {"main":0,"ScenarioLoop":code.size()}
	code += D._enter("ScenarioLoop")+D._exec("text","CreateMessage",D._int(640)+D._int(400),2)
	code += D._exec("text","SetVisible",D._int(1),1)+D._exec("window","AddSprite",D._int(1)+D._data("text"),2)
	for i in cases.size():
		var name := "standard_%d.xml" % i
		if not PROGRAM._write_fixture_bytes(game.path_join("system/"+name),_filter_xml(cases[i])): return false
		code += _open(name)+_sample()+F.authored_wait()+_sample()
	if not PROGRAM._write_fixture_bytes(game.path_join("system/return.xml"),_filter_xml(_case("keyboard","code:0DH",KEY_ENTER))):
		return false
	code += _open("return.xml")
	for step: Array in ENTER_STEPS:
		code += _sample()+F.authored_wait()
	code += PackedByteArray([9,1])
	return F.write_program(game,code,entries,objects)

static func _send(view: Viewport, device: String, key: int, pressed: bool) -> void:
	if device=="keyboard":
		var e := InputEventKey.new()
		e.keycode=key
		e.physical_keycode=key
		e.pressed=pressed
		view.push_input(e,true)
	else:
		var e := InputEventMouseButton.new()
		e.position=Vector2(320,180)
		e.global_position=e.position
		e.button_index=key
		e.pressed=pressed
		view.push_input(e,true)

func _advance(player: Variant, vm: VM) -> bool:
	var now := maxi(Time.get_ticks_usec(),vm.cooperative_sleep_deadline_usec)+1
	var deadline := Time.get_ticks_msec()+3000
	while Time.get_ticks_msec()<deadline:
		player.run_runtime_frame(0.0,now)
		await process_frame
		if vm.cooperative_sleep_deadline_usec>now:
			return true
	return false

func _run() -> void:
	var cases := _cases()
	var temp := DirAccess.create_temp("urgal-entis-standard-vk")
	if temp==null or not _fixture(temp.get_current_dir().path_join("game"),cases):
		quit(2)
		return
	var view := SubViewport.new()
	view.size=Vector2i(800,600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root=temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		view.free()
		quit(2)
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec()+2000
	while Time.get_ticks_msec()<deadline:
		await process_frame
		if vm==null: vm=player.vm as VM
		if vm!=null and vm.cooperative_sleep_deadline_usec>0: break
	player.set_process(false)
	if vm==null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Actual authored standard-key first wait")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	var filter := vm.data_by_name.get("filter") as HOST.HostInputFilter
	if receipt==null or filter==null:
		_check(false,"Actual authored InputFilter and result object")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	var expected_known := 0
	var delivered := 0
	for c: Dictionary in cases:
		var label := "%s/%s" % [c.device,c.source]
		_check(player.host.platform_input_filter()==filter,"Actual authored filter owns input: "+label)
		_send(view,c.device,c.key,true)
		_check(await _advance(player,vm),"Actual press sample reached next authored wait: "+label)
		var edge := int(receipt.get_field("edge"))
		var held := int(receipt.get_field("held"))
		var good := edge==(1 if c.known else 0) and held==(-1 if c.known and not c.impulse else 0)
		if c.known:
			expected_known+=1
			if good: delivered+=1
		print("Standard input %s edge=%d held=%d expected=%s" % [label,edge,held,c.known])
		_check(good,"Actual authored key edge/held: "+label)
		if not c.impulse: _send(view,c.device,c.key,false)
		_check(await _advance(player,vm),"Actual released sample reached next authored wait: "+label)
		_check(int(receipt.get_field("edge"))==0 and int(receipt.get_field("held"))==0,"Actual physical release/impulse retired: "+label)
	for step: Array in ENTER_STEPS:
		_send(view,"keyboard",step[0],step[1])
		_check(await _advance(player,vm),"Actual shared VK_RETURN sample reached next wait")
		var edge := int(receipt.get_field("edge"))
		var held := int(receipt.get_field("held"))
		print("VK_RETURN physical=%d down=%s edge=%d held=%d" % [step[0],step[1],edge,held])
		_check(edge==step[3] and held==step[2],"VK_RETURN logical edge and independent physical owner: %s" % [step])
	_check(vm.last_error.is_empty(),"Ordinary authored key mappings completed without script fault")
	print("Ordinary standard mappings delivered %d/%d" % [delivered,expected_known])
	launcher.stop_game()
	view.free()
	if failures==0:
		print("PASS entis_standard_virtual_keys: authored keyboard/mouse mapping, ordinary counts and independent Return sources")
	quit(1 if failures else 0)
