extends SceneTree
const VM = preload("res://scripts/csx_vm.gd")
const Host = preload("res://scripts/csx_host.gd")
var scene_windows: Dictionary = {}
var scene_sprites: Dictionary = {}
const Index = preload("res://scripts/csx_index.gd")
func receipt(value: Variant) -> Array:
	if value is VM.CsxInstance:
		var fields: Array = []
		for name in value.field_names:
			fields.append([name, receipt(value.fields[name])])
		return ["object", value.type_name, fields]
	match typeof(value):
		TYPE_NIL: return ["null"]
		TYPE_INT: return ["int", value]
		TYPE_FLOAT:
			var bytes := PackedByteArray()
			bytes.resize(8)
			bytes.encode_double(0, value)
			return ["real", bytes.hex_encode()]
		TYPE_STRING:
			# Preserve raw control/line-separator strings without depending on
			# Godot JSON printer escapes or the line-oriented receipt framing.
			for i in range(value.length()):
				var cp: int=value.unicode_at(i)
				if cp<32 or cp in [0x85,0x2028,0x2029]:
					return ["str_hex",value.to_utf8_buffer().hex_encode()]
			return ["str", value]
		TYPE_ARRAY:
			var entries: Array = []
			for item in value:
				entries.append(receipt(item))
			return ["array", entries]
		TYPE_DICTIONARY:
			return ["dict", named_lookup(value)]
	assert(false, "unexpected host/runtime value")
	return []
func named_lookup(value: Dictionary) -> Array:
	var entries: Array = []
	for name in value:
		entries.append([name, receipt(value[name])])
	return entries
func named_slots(value: Array) -> Array:
	var entries: Array = []
	for slot in value:
		entries.append([slot["name"], receipt(slot["value"])])
	return entries

# Host receipt identities are integers, never strong RefCounted roots.
func scene_register(vm) -> void:
	for id in vm.host.runtime_windows:
		if not scene_windows.has(id): scene_windows[id]=scene_windows.size()+1
	for id in vm.host.runtime_sprites:
		if not scene_sprites.has(id): scene_sprites[id]=scene_sprites.size()+1

func geometry_snapshot(vm, seen:Dictionary)->Array:
	var windows:Array=[]
	var sprites:Array=[]
	var frames:Array=[]
	for id in vm.host.runtime_windows:
		var win=vm.host.runtime_windows[id].get_ref()
		if win==null: continue
		var wid:int=scene_windows[id]
		windows.append([wid,[win.viewport_size.x,win.viewport_size.y]])
		if win.redraw_revision>0 and seen.get(wid,0)!=win.redraw_revision:
			seen[wid]=win.redraw_revision
			var rb=win.readback_bitmap()
			var payload:String=rb.image.get_data().hex_encode() if rb.image!=null else ""
			frames.append([wid,win.redraw_revision,rb.status,rb.omitted_features,payload])
	for id in vm.host.runtime_sprites:
		var spr=vm.host.runtime_sprites[id].get_ref()
		if spr==null: continue
		sprites.append([scene_sprites[id],[spr.position.x,spr.position.y],[spr.size.x,spr.size.y],spr.image!=null and not spr.image.is_empty(),spr.back_color,bool(spr.fields.get("back_color_override",false)),spr.fill_back_color])
	return [windows,sprites,frames]

func scene_snapshot(vm) -> Array:
	var windows:Array=[]
	var sprites:Array=[]
	for id in vm.host.runtime_windows:
		var win=vm.host.runtime_windows[id].get_ref()
		if win==null: continue
		var roots:Array=[]
		for root in win.peek_root_sprites():
			roots.append(scene_sprites[root.get_instance_id()])
		windows.append([scene_windows[id],win.redraw_revision,roots])
	for id in vm.host.runtime_sprites:
		var spr=vm.host.runtime_sprites[id].get_ref()
		if spr==null: continue
		var children:Array=[]
		for child in spr.children: children.append(scene_sprites[child.get_instance_id()])
		var parent=scene_sprites[spr.parent_sprite.get_instance_id()] if spr.parent_sprite!=null else null
		var window=scene_windows[spr.root_window.get_instance_id()] if spr.root_window!=null else null
		sprites.append([scene_sprites[id],spr.z_order,spr.is_visible,spr.transparency,parent,window,spr.window_attachment_generation,children])
	return [vm.host.runtime_redraw_revision,windows,sprites]

func exec_value(value, arrays: Array) -> Array:
	if value is Host.HostWindow: return ["host_window",scene_windows[value.get_instance_id()]]
	if value is Host.HostSprite: return ["host_sprite",scene_sprites[value.get_instance_id()]]
	if value is Array or value is Dictionary or value is VM.CsxInstance:
		var id := 0
		for idx in range(arrays.size()):
			if is_same(arrays[idx],value):
				id=idx+1
				break
		if id==0:
			arrays.append(value)
			id=arrays.size()
		var values: Array=[]
		if value is VM.CsxInstance:
			for key in value.fields:
				values.append([key,exec_value(value.fields[key],arrays)])
			return ["object_live",id,value.type_name,value.field_names.duplicate(),values]
		if value is Dictionary:
			for key in value:
				values.append([receipt(key),exec_value(value[key],arrays)])
			return ["hash_live",id,values]
		for item in value:
			values.append(exec_value(item,arrays))
		return ["array_live",id,values]
	return receipt(value)
func exec_names(value: Dictionary, arrays:Array) -> Array:
	var entries: Array=[]
	for n in value:
		entries.append([n,exec_value(value[n],arrays)])
	return entries

func exec_slots(slots: Array, arrays: Array) -> Array:
	var result: Array=[]
	for slot in slots:
		result.append([slot["name"],exec_value(slot["value"],arrays)])
	return result

func item_receipt(vm, item, scopes: Array, arrays:Array) -> Array:
	if item is VM.CsxRef:
		if item.container == null:
			return ["nullref",receipt(item.key),exec_value(vm.resolve_value(item),arrays)]
		if item.container is VM.CsxInstance:
			return ["objectref",exec_value(item.container,arrays),receipt(item.key),exec_value(vm.resolve_value(item),arrays)]
		if item.container is Array:
			var raw_key:Variant=item.key if item.key is int else receipt(item.key)
			return ["arrayref",exec_value(item.container,arrays),raw_key,exec_value(vm.resolve_value(item),arrays)]
		var lane := "global" if is_same(item.container, vm.globals_by_name) else ("data" if is_same(item.container, vm.data_by_name) else "")
		if lane.is_empty():
			for idx in range(scopes.size()):
				if is_same(item.container, scopes[idx]):
					return ["localref", idx+1, str(item.key), exec_value(vm.resolve_value(item),arrays)]
			if item.container is Dictionary:
				return ["hashref",exec_value(item.container,arrays),receipt(item.key),exec_value(vm.resolve_value(item),arrays)]
			assert(false, "unknown local dictionary")
		return ["ref", lane, str(item.key), exec_value(vm.resolve_value(item),arrays)]
	return exec_value(item,arrays)

# Source lifecycle receipts use the actual loaded VM, never synthesized
# host interactions. These generated cases exercise only pure scripts.
func startup_state(vm, scopes:Array, arrays:Array)->Array:
	var frames:Array=[]
	for frame in vm.call_stack:
		var id:=0
		for idx in range(scopes.size()):
			if is_same(frame.locals,scopes[idx]):
				id=idx+1
				break
		if id==0:
			scopes.append(frame.locals)
			id=scopes.size()
		var names:Array=frame.locals.keys()
		names.sort()
		var locals:Array=[]
		for key in names:
			locals.append([key,item_receipt(vm,frame.locals[key],scopes,arrays)])
		frames.append([id,frame.name,frame.return_ip,frame.local_order.duplicate(),locals])
	var stack:Array=[]
	for item in vm.eval_stack:
		stack.append(item_receipt(vm,item,scopes,arrays))
	var pending:Array=[]
	for item in vm.pending_call_args:
		pending.append(item_receipt(vm,item,scopes,arrays))
	return [vm.ip,vm.executed_instructions,stack,exec_value(vm.last_return_value,arrays) if vm.last_return_value!=null else null,vm.completed_entry_name,frames,pending,vm.pending_return_ip,exec_names(vm.globals_by_name,arrays),exec_names(vm.data_by_name,arrays)]

func startup_steps(vm, receipts:Array, scopes:Array, arrays:Array, limit:int)->void:
	for _step in range(limit):
		if vm.is_halted:
			break
		var ok:bool=vm.step()
		var status:="error" if not ok else ("halted" if vm.is_halted else "running")
		receipts.append(["step",status,vm.last_error,startup_state(vm,scopes,arrays)])
		if not ok:
			break

func startup_case(vm, result:Dictionary)->Array:
	assert(result.get("ok",false))
	var receipts:Array=[]
	var scopes:Array=[]
	var arrays:Array=[]
	receipts.append(["load",startup_state(vm,scopes,arrays)])
	var pro:Dictionary=vm.execute_prologues()
	receipts.append(["pro",pro.get("ok",false),pro.get("executed",-1),pro.get("error",""),startup_state(vm,scopes,arrays)])
	if not pro.get("ok",false):
		return receipts
	var ok:bool=vm.start_entry("MAIN",[4])
	receipts.append(["main",ok,vm.last_error,startup_state(vm,scopes,arrays)])
	if not ok:
		return receipts
	startup_steps(vm,receipts,scopes,arrays,2)
	ok=vm.start_entry("Missing",[])
	receipts.append(["missing",ok,vm.last_error,startup_state(vm,scopes,arrays)])
	var sync:Dictionary=vm.call_function_sync("Warm",[3],6)
	var value=exec_value(sync.get("result"),arrays) if sync.get("ok",false) else null
	receipts.append(["sync",sync.get("ok",false),value,sync.get("steps",-1),sync.get("side_effects_may_have_occurred",false),sync.get("error",""),sync.get("ip",-1),startup_state(vm,scopes,arrays)])
	startup_steps(vm,receipts,scopes,arrays,8)
	ok=vm.start_entry("MAIN",[4])
	receipts.append(["restart",ok,vm.last_error,startup_state(vm,scopes,arrays)])
	if not ok:
		return receipts
	startup_steps(vm,receipts,scopes,arrays,1)
	ok=vm.start_entry("Replay",[9])
	receipts.append(["replay",ok,vm.last_error,startup_state(vm,scopes,arrays)])
	if ok:
		startup_steps(vm,receipts,scopes,arrays,8)
	return receipts

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var input = FileAccess.open(args[0], FileAccess.READ)
	var storage_mode := args.has("--storage")
	var window_mode := args.has("--window-updates")
	var geometry_mode := args.has("--host-geometry")
	var scene_mode := args.has("--host-scene") or geometry_mode
	var execution_mode := args.has("--execution") or window_mode or scene_mode
	var runtime_storage_mode := args.has("--runtime-storage")
	var startup_mode := args.has("--startup")
	var i := 0
	while not input.eof_reached():
		var line := input.get_line()
		if input.eof_reached() and line.is_empty():
			break
		var temporary = FileAccess.open("user://container-oracle.csx", FileAccess.WRITE)
		temporary.store_buffer(line.hex_decode())
		temporary.close()
		scene_windows.clear()
		scene_sprites.clear()
		var vm = VM.new()
		var result = vm.load_csx("user://container-oracle.csx")
		if startup_mode:
			print("STARTUPCASE\t%d\t%s" % [i,JSON.stringify(startup_case(vm,result))])
			i+=1
			continue
		if runtime_storage_mode:
			var arrays: Array=[]
			print("RUNTIME_STORAGECASE\t%d\t%s" % [i,JSON.stringify([result.get("ok",false),result.get("error",""),vm.ip,vm.executed_instructions,exec_slots(vm.global_vars,arrays),exec_slots(vm.data_vars,arrays),exec_names(vm.globals_by_name,arrays),exec_names(vm.data_by_name,arrays)])])
			i+=1
			continue
		if execution_mode:
			assert(result.get("ok", false))
			vm.ip = 0
			vm.is_halted = false
			var steps: Array = []
			var scopes: Array = []
			var arrays: Array = []
			var geometry_seen:Dictionary={}
			for _step in range(128 if geometry_mode else (64 if scene_mode else 16)):
				if window_mode and ((i % 3 == 1 and _step == 0) or (i % 3 == 2 and _step == 2)):
					vm.host.shutdown_runtime()
				var ok: bool = vm.step()
				if scene_mode: scene_register(vm)
				var status := "error" if not ok else ("halted" if vm.is_halted else "running")
				var frames: Array = []
				for frame in vm.call_stack:
					var id := 0
					for idx in range(scopes.size()):
						if is_same(frame.locals, scopes[idx]):
							id = idx+1
							break
					if id == 0:
						scopes.append(frame.locals)
						id = scopes.size()
					var names: Array = frame.locals.keys()
					names.sort()
					var locals: Array = []
					for name in names:
						locals.append([name,item_receipt(vm,frame.locals[name],scopes,arrays)])
					var handlers: Array=[]
					for handler in frame.exception_handlers:
						handlers.append([handler["target"],handler["depth"],handler["locals"],handler["stack"]])
					var pending_catch = null
					if not frame.pending_catch.is_empty():
						pending_catch=[frame.pending_catch["code"],receipt(frame.pending_catch["message"])]
					var this_state=exec_value(frame.this_obj,arrays) if frame.this_obj != null else null
					frames.append([id,frame.name,frame.return_ip,frame.local_order.duplicate(),frame.block_locals.duplicate(),locals,frame.last_new_var_name,frame.last_new_stack_size,handlers,pending_catch,this_state])
				var stack: Array = []
				for item in vm.eval_stack:
					stack.append(item_receipt(vm,item,scopes,arrays))
				var pending: Array = []
				for item in vm.pending_call_args:
					pending.append(item_receipt(vm,item,scopes,arrays))
				steps.append([status, vm.ip, vm.executed_instructions, stack,
					exec_value(vm.last_return_value,arrays) if vm.is_halted else null, vm.last_error,
					exec_names(vm.globals_by_name,arrays), exec_names(vm.data_by_name,arrays),frames,vm.pending_return_ip,pending])
				if window_mode:
					steps.back().append([vm.host.runtime_redraw_revision,vm.host.runtime_shutdown])
				if scene_mode:
					steps.back().append(scene_snapshot(vm))
				if geometry_mode:
					steps.back().append(geometry_snapshot(vm,geometry_seen))
				if status != "running":
					break
			print(("%s\t%d\t%s") % ["GEOMETRYCASE" if geometry_mode else ("SCENECASE" if scene_mode else ("WINDOWCASE" if window_mode else "EXECUTIONCASE")),i, JSON.stringify(steps)])
			i += 1
			continue
		if storage_mode:
			if result.get("ok",false):
				print("STORAGECASE\t%d\t%s" % [i, JSON.stringify([named_slots(vm.global_vars),
					named_slots(vm.data_vars), named_lookup(vm.globals_by_name), named_lookup(vm.data_by_name)])])
			else:
				print("STORAGECASE\t%d\t%s" % [i,result["error"]])
			i += 1
			continue
		if result.get("ok",false):
			var idx = Index.new()
			assert(idx.inspect("user://container-oracle.csx").get("ok",false))
			var sections: Array = []
			for s in idx.sections:
				sections.append([s["name"],s["offset"],s["size"]])
			var functions: Array = []
			for f in idx.functions:
				functions.append([f["name"],f["address"]])
			print("CONTAINERCASE\t%d\t%s" % [i, JSON.stringify([
				sections,functions,idx.prologue_addresses,idx.epilogue_addresses,
				vm.const_strings,Array(vm.instruction_starts)])])
		else:
			print("CONTAINERCASE\t%d\t%s" % [i,result["error"]])
		i += 1
	quit()
