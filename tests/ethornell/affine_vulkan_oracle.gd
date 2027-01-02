extends SceneTree
const NativePerspectiveProfile := preload("res://tests/ethornell/native_perspective_profile.gd")

## Independent generated actual WGPU pixels -> same native typed-plan packet
## -> real Godot hardware raster -> resident readback and presented canvas.
## No installed game, mocked GPU, captured source media or guessed equality.
const Session := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const Renderer := preload("res://addons/urgal_core/render/urgal_affine_rd_renderer.gd")
const Executor := preload("res://addons/urgal_core/render/urgal_rd_affine_executor.gd")
const Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const Targets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")

class OwnerNegative extends RefCounted:
	var _mutex := Mutex.new()
	var _status: Variant

	func _record() -> bool:
		var device := RenderingServer.get_rendering_device()
		var batch := Batch.new(device,true)
		var foreign := Batch.new(device,true)
		var bindings := Bindings.new()
		var cache := Cache.new(bindings)
		var targets := Targets.new()
		var executor := Executor.new()
		var other := Executor.new()
		var size := Vector2i(8,8)
		var draws: Array[Dictionary] = []
		var ok: bool = cache.initialize(device,batch) and targets.initialize(device,false,batch).ok
		var target := targets.allocate(size,true) if ok else RID()
		var framebuffer := targets.framebuffer(target,size,1)
		ok = ok and framebuffer.is_valid() and not other.initialize(device,cache,foreign).ok \
			and executor.initialize(device,cache,batch).ok
		# Valid attachment but no active owned batch must leave its generation unchanged.
		ok = ok and not executor.record(framebuffer,Color.BLACK,draws,bindings.render_entries()).ok \
			and not targets.mark_drawn(target,size,1,batch)
		# Prefix effects cannot sample a foreign owner, wrong size or
		# generation. None may begin a clear, copy or dispatch.
		var gradient:Array[Dictionary]=[{"blend":"native_rgbx_prefix_gradient",
			"constants":PackedInt32Array([8,8,7,1]).to_byte_array()}]
		var other_targets:=Targets.new()
		ok=ok and other_targets.initialize(device,false,batch).ok
		var foreign_target:=other_targets.allocate(size,true)
		ok=ok and foreign_target.is_valid() and batch.begin(true) \
			and not executor.record(framebuffer,Color.BLACK,gradient,bindings.render_entries(),target,targets,Vector2i(7,8),1).ok \
			and not executor.record(framebuffer,Color.BLACK,gradient,bindings.render_entries(),target,targets,size,0).ok \
			and not executor.record(framebuffer,Color.BLACK,gradient,bindings.render_entries(),target,other_targets,size,1).ok \
			and not executor.record(framebuffer,Color.BLACK,gradient,bindings.render_entries(),foreign_target,other_targets,size,1).ok
		var refused:Dictionary=batch.snapshot()
		ok=ok and refused.draw_lists==0 and refused.dispatches==0 and refused.copies==0 and targets.accepts(target,size,1)
		batch.finish()
		other_targets.dispose()
		# Reopening the same wrapper/cache/batch on the same device still expires the exact borrow.
		cache.dispose()
		ok = ok and cache.initialize(device,batch) and batch.begin(true) \
			and not executor.record(framebuffer,Color.BLACK,draws,bindings.render_entries()).ok \
			and batch.snapshot().draw_lists == 0 and not targets.mark_drawn(target,size,1,batch)
		batch.finish()
		executor.dispose()
		other.dispose()
		cache.dispose()
		targets.dispose()
		return ok

	func run() -> void:
		var ok := _record()
		_mutex.lock()
		_status = ok
		_mutex.unlock()

	func result() -> Variant:
		_mutex.lock()
		var status: Variant = _status
		_mutex.unlock()
		return status

class FixtureHost extends RefCounted:
	var rows: Array[Dictionary] = []
	var generation := 0
	func is_instance_active() -> bool: return true
	func get_frame_index() -> int: return generation
	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(index: int) -> String: return rows[index].key
	func get_render_ir_texture_hash(index: int) -> String: return rows[index].key.substr(4)
	func get_render_ir_texture_width(index: int) -> int: return rows[index].width
	func get_render_ir_texture_height(index: int) -> int: return rows[index].height
	func get_render_ir_texture_rgba8(index: int) -> PackedByteArray: return rows[index].rgba


func _initialize() -> void:
	call_deferred("_run")


class FeedbackRefusingDisplay extends Framebuffer:
	var refuse_next:=false
	var refusals:=0
	func present_resident(resident:Texture2DRD,size:Vector2i)->bool:
		if refuse_next:
			refuse_next=false
			refusals+=1
			return false
		return super.present_resident(resident,size)


func _surface(size: Vector2i,refuse:=false) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var display:Framebuffer=FeedbackRefusingDisplay.new() if refuse else Framebuffer.new()
	viewport.add_child(display)
	display.size = Vector2(size)
	return {"viewport":viewport,"display":display}


func _wait(session: Session, mode: String, generation := 0) -> Dictionary:
	var deadline := Time.get_ticks_msec()+12000
	while Time.get_ticks_msec() < deadline:
		var result: Dictionary
		match mode:
			"render": result = session.poll()
			"capture": result = session.take_capture(generation)
			"close": result = session.poll_close()
		if not result.is_empty(): return result
		await process_frame
	return {"ok":false,"error":"Affine resident "+mode+" timeout"}


func _compare(actual: PackedByteArray, expected: PackedByteArray) -> Dictionary:
	if actual.size() != expected.size(): return {"ok":false,"unequal":-1,"max_delta":-1}
	var unequal := 0
	var maximum := 0
	for i in actual.size():
		var difference := absi(int(actual[i])-int(expected[i]))
		if difference > 0: unequal += 1
		maximum = maxi(maximum,difference)
	return {"ok":unequal == 0,"unequal":unequal,"max_delta":maximum}


func _safe_file(directory: String, value: Variant) -> PackedByteArray:
	if not value is String or value.is_empty() or value.get_file() != value or value.contains(".."):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(directory.path_join(value))


func _exercise(directory: String, frames: Array, session: Session, capture: Capture,
		fixture: FixtureHost, actual: Dictionary, reference: Dictionary, expected_cases: int) -> bool:
	var all_ok := true
	var generation := 0
	var names := {}
	for case_value in frames:
		if not case_value is Dictionary: return false
		var frame: Dictionary = case_value
		if not frame.get("name") is String or names.has(frame.name) or int(frame.width) != 64 or int(frame.height) != 64:
			return false
		names[frame.name] = true
		generation += 1
		fixture.generation = generation
		fixture.rows.clear()
		for texture in frame.textures:
			var rgba := _safe_file(directory,texture.file)
			var width := int(texture.width)
			var height := int(texture.height)
			if width <= 0 or height <= 0 or rgba.size() != width*height*4: return false
			fixture.rows.append({"key":String(texture.key),"width":width,"height":height,"rgba":rgba})
		var expected := _safe_file(directory,frame.expected)
		if expected.size() != 64*64*4: return false
		var captured := capture.capture(fixture,{},generation)
		if not captured.ok: push_error(captured.error); return false
		var plan := {"schema":"urgal.render.affine.v1","frame_index":generation,
			"logical_width":64,"logical_height":64,"logical_size":[64,64],
			"sequence":frame.sequence,"stream":frame.stream,"commands":frame.commands}
		if not session.submit_owned(plan,captured.packet,generation,true):
			push_error("Actual affine plan was not queued: "+frame.name); return false
		var rendered := await _wait(session,"render",generation)
		if not rendered.ok or rendered.get("generation") != generation or rendered.get("capture_status") != "pending":
			push_error("Actual affine draw refused: "+str(rendered)); return false
		var stats: Dictionary = rendered.get("submission_stats",{})
		var required: Dictionary = frame.get("submission",{"draw_lists":1,"draw_calls":frame.commands.size()-1,"dispatches":0})
		for metric: String in ["draw_lists","draw_calls","dispatches"]:
			if stats.get(metric,-1) != required.get(metric,-2):
				push_error("Actual hardware draw count unavailable or incorrect: "+str(stats)); return false
		for key: String in ["copies","submits","syncs","readbacks"]:
			if stats.get(key,-1) != 0:
				push_error("Ordinary affine list unexpectedly copied/fenced: "+key); return false
		var read := await _wait(session,"capture",generation)
		if not read.ok: push_error(str(read)); return false
		if actual.display.surface != null or not actual.display.texture is Texture2DRD:
			push_error("Affine renderer fabricated a CPU submission"); return false
		var stage2 := _compare(read.bytes,expected)
		if not reference.display.present_rgba8(Vector2i(64,64),expected): return false
		for i in 3: await process_frame
		await RenderingServer.frame_post_draw
		var a: Image = actual.viewport.get_texture().get_image()
		var b: Image = reference.viewport.get_texture().get_image()
		var stage3 := _compare(a.get_data() if a != null else PackedByteArray(),
			b.get_data() if b != null else PackedByteArray())
		print("AFFINE_GPU_CASE ",frame.name," STAGE2_UNEQUAL=",stage2.unequal," MAX_DELTA=",stage2.max_delta,
			" STAGE3_UNEQUAL=",stage3.unequal)
		all_ok = all_ok and stage2.ok and stage3.ok
	# A changed native selector must fail, not draw the previous plan again.
	var last: Dictionary = frames.back()
	generation += 1
	fixture.generation = generation
	var negative := capture.capture(fixture,{},generation)
	var bad_commands: Array = last.commands.duplicate(true)
	bad_commands[1].blend = "unknown_native_selector"
	var refused := {"schema":"urgal.render.affine.v1","frame_index":generation,
		"logical_width":64,"logical_height":64,"logical_size":[64,64],
		"sequence":str(generation),"stream":last.stream,"commands":bad_commands}
	if not negative.ok or not session.submit_owned(refused,negative.packet,generation,true):
		return false
	var refusal := await _wait(session,"render",generation)
	if refusal.ok or session.take_capture(generation).get("ok",false): return false
	return all_ok and names.size() == expected_cases


## Independent generated bytes for the target's documented format-2 ->
## RGBX native bitmap kernels (sub_40B1B0/sub_40B6F0). The oracle computes
## floor division directly on host integers, independently of GPU shader/RD
## packing. Pair/tail decisions are relative to each clipped destination row.
func _legacy_draw(key: String, id: int, rect: Array, clip: Variant, coverage: int, replace := false,
		format := 2, selector := 1) -> Dictionary:
	return {"op":"texture","texture":key,"texture_id":id,"revision":"1","rect":rect,
		"src":[0,0,1,1],"quad":null,"rotation_degrees":0,"clip":clip,"opacity":coverage/256.0,
		"ignore_source_alpha":replace or format==1,"sampling":"nearest","native_blend":128 if replace else selector,
		"native_bitmap_format":1 if replace else format,"native_bitmap_parameter":256-coverage,
		"rasterized_text":false,"blend":"replace" if replace else "legacy_rgb_alpha7"}


func _legacy_direct(primary: String, secondary: String, rect: Array, coverage: int, mix: int, crop := false) -> Dictionary:
	var draw := _legacy_draw(primary,1,rect,null,coverage)
	draw.blend = "legacy_rgbx_transition"
	draw["native_rgbx_secondary"] = {"texture":secondary,"texture_id":2,"revision":"1","src":[0,0,1,1],"mix":mix}
	if crop:
		draw.src = [0,0,6.0/7.0,2.0/3.0]
		draw.native_rgbx_secondary.src = [1.0/7.0,1.0/3.0,6.0/7.0,2.0/3.0]
	return draw


func _horizontal_draw(key:String,id:int,rect:Array,clip:Variant,level:int,edge:bool)->Dictionary:
	var draw:=_legacy_draw(key,id,rect,clip,256,false,1,128)
	draw.blend="legacy_rgbx_copy_interpolation"
	draw["native_rgbx_horizontal_filter"]={"kind":"horizontal_q16","level":level,"clamp_edges":edge}
	return draw


func _mosaic_draw(key:String,id:int,rect:Array,clip:Variant,level:int,average:bool,transparency:int)->Dictionary:
	var draw:=_legacy_draw(key,id,rect,clip,256,false,1,128)
	draw.blend="legacy_rgbx_copy_interpolation"
	draw["native_rgbx_mosaic"]={"kind":"mosaic","level":level,"average":average,"transparency":transparency}
	return draw


func _background_affine_draw(key:String,id:int,linear:bool,start:Array,step_x:Array,step_y:Array)->Dictionary:
	var draw:=_legacy_draw(key,id,[0,0,64,64],null,256,false,1,128)
	draw.blend="legacy_rgbx_copy_interpolation"
	draw["native_rgbx_fixed16_sample"]={"kind":"background_fixed16","destination":[0,0,64,64],
		"start":start,"step_x":step_x,"step_y":step_y,"filter":"bilinear_q4" if linear else "nearest","source_format":1,"direct_alpha":false}
	return draw


func _background_affine_tap(source:PackedByteArray,x:int,y:int,c:int)->int:
	if x<0 or y<0 or x>=7 or y>=3:return 0
	return source[(y*7+x)*4+c]


func _background_affine_value(source:PackedByteArray,axis:Dictionary,x:int,y:int,c:int)->int:
	var q:=Vector2i(int(axis.start[0])+x*int(axis.step_x[0])+y*int(axis.step_y[0]),
		int(axis.start[1])+x*int(axis.step_x[1])+y*int(axis.step_y[1]))
	if axis.filter=="nearest":return _background_affine_tap(source,floori(float(q.x+32768)/65536.0),floori(float(q.y+32768)/65536.0),c)
	var xx:=floori(float(q.x)/65536.0)
	var yy:=floori(float(q.y)/65536.0)
	var fx: int=(q.x>>12)&15
	var fy: int=(q.y>>12)&15
	var a:=_background_affine_tap(source,xx,yy,c)
	var b:=_background_affine_tap(source,xx+1,yy,c)
	var d:=_background_affine_tap(source,xx,yy+1,c)
	var e:=_background_affine_tap(source,xx+1,yy+1,c)
	var top:=a+floori(float((b-a)*fx)/16.0)
	var bottom:=d+floori(float((e-d)*fx)/16.0)
	return top+floori(float((bottom-top)*fy)/16.0)


func _displacement_draw(key:String,id:int,rect:Array,clip:Variant,level:int,linear:bool,first:String,second:Variant=null)->Dictionary:
	var draw:=_legacy_draw(key,id,rect,clip,256,false,1,128)
	draw.blend="legacy_rgbx_copy_interpolation"
	draw["native_rgbx_displacement"]={"kind":"displacement","level":level,"bilinear":linear,
		"map":{"texture":first,"texture_id":4,"revision":"1","format":4},
		"second":null if second==null else {"texture":second,"texture_id":5,"revision":"1","format":4}}
	return draw


func _displacement_tap(source:PackedByteArray,actual:Rect2i,origin:Vector2i,col:int,row:int,c:int)->int:
	if col<0 or row<0 or col>=actual.size.x or row>=actual.size.y:return 0
	return source[((actual.position.y-origin.y+row)*7+actual.position.x-origin.x+col)*4+c]


func _displacement_value(source:PackedByteArray,rows:Dictionary,draw:Dictionary,actual:Rect2i,origin:Vector2i,x:int,y:int,c:int)->int:
	var filter:Dictionary=draw.native_rgbx_displacement
	var first:PackedByteArray=rows[filter.map.texture]
	var second:PackedByteArray=rows[filter.second.texture] if filter.second!=null else PackedByteArray()
	var at:=((y-origin.y)*7+x-origin.x)*4
	var delta:=Vector2i.ZERO
	for axis in 2:
		var a:=first.decode_s16(at+axis*2)
		var level:=int(filter.level)
		if not second.is_empty():
			var diff:=posmod(second.decode_s16(at+axis*2)-a+32768,65536)-32768
			var q:=posmod(floori(a/2.0)+floori(float(diff*level*128)/65536.0)+32768,65536)-32768
			delta[axis]=2*q if filter.bilinear else floori(float(posmod(q+4+32768,65536)-32768)/8.0)
		elif filter.bilinear:delta[axis]=a if level==256 else 2*floori(float(a*level)/512.0)
		else:delta[axis]=floori(float(a*level+8)/4096.0)
	var col:=x-actual.position.x
	var row:=y-actual.position.y
	if not filter.bilinear:return _displacement_tap(source,actual,origin,col+delta.x,row+delta.y,c)
	col+=floori(delta.x/16.0)
	row+=floori(delta.y/16.0)
	var fx:=posmod(delta.x,16)
	var fy:=posmod(delta.y,16)
	var a:=_displacement_tap(source,actual,origin,col,row,c)
	var b:=_displacement_tap(source,actual,origin,col+1,row,c)
	var d:=_displacement_tap(source,actual,origin,col,row+1,c)
	var e:=_displacement_tap(source,actual,origin,col+1,row+1,c)
	var top:=a+floori(float((b-a)*fx)/16.0)
	var bottom:=d+floori(float((e-d)*fx)/16.0)
	return top+floori(float((bottom-top)*fy)/16.0)


# Independent scalar block reference, sampled per output pixel on the
# tiny seven-by-three generated source (not the shared block executor).
func _mosaic_source_value(source:PackedByteArray,draw:Dictionary,actual:Rect2i,x:int,y:int,c:int)->int:
	var filter:Dictionary=draw.native_rgbx_mosaic
	var step:=int(filter.level)+1
	var left:=floori(float(x-actual.position.x)/step)*step
	var top:=floori(float(y-actual.position.y)/step)*step
	var right:=mini(actual.size.x,left+step)
	var bottom:=mini(actual.size.y,top+step)
	var sx:=roundi(float(draw.src[0])*7.0)
	var sy:=roundi(float(draw.src[1])*3.0)
	if not filter.average or step==1:return int(source[((sy+top)*7+sx+left)*4+c])
	var vertical:=0
	var horizontal_coefficient:=mini(65535,floori(65536.0/(right-left))+1)
	var vertical_coefficient:=mini(65535,floori(65536.0/(bottom-top))+1)
	for row in range(top,bottom):
		var sum:=0
		for col in range(left,right):sum+=int(source[((sy+row)*7+sx+col)*4+c])
		vertical+=floori(float(((sum&65535)+1)*horizontal_coefficient+1)/65536.0)
	return floori(float((mini(vertical,32767)+1)*vertical_coefficient+1)/65536.0)


func _legacy_expected(base: PackedByteArray, commands: Array, rows: Dictionary) -> PackedByteArray:
	var result := base.duplicate()
	for draw: Dictionary in commands.slice(1):
		var source: PackedByteArray = rows[draw.texture]
		var width := int(draw.rect[2])
		var height := int(draw.rect[3])
		var origin := Vector2i(int(draw.rect[0]), int(draw.rect[1]))
		var actual := Rect2i(origin,Vector2i(width,height)).intersection(Rect2i(0,0,64,64))
		if draw.clip != null:
			actual = actual.intersection(Rect2i(draw.clip[0],draw.clip[1],draw.clip[2],draw.clip[3]))
		var coverage := 256 if draw.native_blend==0 else roundi(float(draw.opacity)*256.0)
		for y in range(actual.position.y,actual.end.y):
			for x in range(actual.position.x,actual.end.x):
				# The fixed generated source bitmaps are all 7x3; use the
				# independent source crops, not the clipped destination width.
				var sx := x-origin.x+roundi(float(draw.src[0])*7.0)
				var sy := y-origin.y+roundi(float(draw.src[1])*3.0)
				var src := (sy*7+sx)*4
				var dst := (y*64+x)*4
				if draw.get("native_rgbx_fixed16_sample") is Dictionary and draw.native_rgbx_fixed16_sample.kind=="background_fixed16":
					for c in 3:result[dst+c]=_background_affine_value(source,draw.native_rgbx_fixed16_sample,x,y,c)
					continue
				if draw.get("native_rgbx_displacement") is Dictionary:
					for c in 3:result[dst+c]=_displacement_value(source,rows,draw,actual,origin,x,y,c)
					continue
				if draw.get("native_rgbx_mosaic") is Dictionary:
					var filter:Dictionary=draw.native_rgbx_mosaic
					var weight:=int(filter.transparency)>>1 if int(filter.level)==0 else int(filter.transparency)
					var denominator:=128.0 if int(filter.level)==0 else 256.0
					for c in range(3):
						var sampled:=_mosaic_source_value(source,draw,actual,x,y,c)
						result[dst+c]=clampi(sampled+floori(float((int(result[dst+c])-sampled)*weight)/denominator),0,255)
					continue
				if draw.get("native_rgbx_horizontal_filter") is Dictionary:
					var filter: Dictionary=draw.native_rgbx_horizontal_filter
					var radius:=mini(int(filter.level),255)
					@warning_ignore("integer_division")
					var reciprocal:=((131072/(2*radius+1))+2)&65535
					for c in 3:
						var sum:=0
						# Direct independent per-tap sum, not the shader's
						# 64-pixel sliding-window implementation.
						for dx in range(-radius,radius+1):
							var xx:=x+dx
							if bool(filter.clamp_edges):xx=clampi(xx,actual.position.x,actual.end.x-1)
							elif xx<actual.position.x or xx>=actual.end.x:continue
							var from_at: int=(sy*7+sx+xx-x)*4+c
							sum+=int(source[from_at])>>1
						result[dst+c]=mini(255,((sum&65535)*reciprocal)>>16)
					continue
				if draw.blend == "replace":
					for c in 4: result[dst+c]=source[src+c]
					continue
				if draw.blend=="legacy_rgbx_transition":
					var second: Dictionary=draw.native_rgbx_secondary
					var second_data: PackedByteArray=rows[second.texture]
					var bx := x-origin.x+roundi(float(second.src[0])*7.0)
					var by := y-origin.y+roundi(float(second.src[1])*3.0)
					var other := (by*7+bx)*4
					var aw := floori(float(int(source[src+3])*coverage)/256.0)
					var bw := floori(float(int(second_data[other+3])*coverage)/256.0)
					var mixed := aw+floori(float((bw-aw)*int(second.mix))/256.0)
					if mixed!=0:
						for c in 3:
							var ap := floori(float(int(source[src+c])*aw)/256.0)
							var bp := floori(float(int(second_data[other+c])*bw)/256.0)
							result[dst+c]=floori(float(int(result[dst+c])*(256-mixed))/256.0)+ap+floori(float((bp-ap)*int(second.mix))/256.0)
					continue
				if draw.native_bitmap_format==1:
					if coverage==0: continue
					var remaining := floori(float(256-coverage)/2.0)
					for c in 3:
						result[dst+c]=int(source[src+c])+floori(float((int(result[dst+c])-int(source[src+c]))*remaining)/128.0)
					continue
				var alpha := int(source[src+3])
				if alpha<2 or coverage==0: continue
				# Two neighbouring fully-covered pixels, or a single odd tail,
				# copy RGB with no quantized interpolation at parameter zero.
				var col := x-actual.position.x
				var peer := col+1 if col%2==0 else col-1
				var copy_rgb := coverage==256 and alpha>=254 and (peer>=actual.size.x or source[src+(peer-col)*4+3]>=254)
				var k := floori(float(alpha)/2.0)
				var w := floori(float(k*coverage)/256.0)
				for c in 3:
					result[dst+c]=source[src+c] if copy_rgb else int(result[dst+c])+floori(float((int(source[src+c])-int(result[dst+c]))*w)/128.0)
	return result


func _exercise_legacy_rgbx() -> bool:
	var actual := _surface(Vector2i(64,64))
	var reference := _surface(Vector2i(64,64))
	var capture := Capture.new()
	var fixture := FixtureHost.new()
	var session := Session.new(actual.display,func(): return Renderer.new(),capture.source())
	var key_a := "img_000000000000a101"
	var key_b := "img_000000000000a102"
	var key_fill := "img_000000000000a103"
	var a := PackedByteArray()
	var b := PackedByteArray()
	# Mixed pairs, zero/one coverage, threshold 254/255, odd row tails.
	var alphas := [254,255,254,127,0,1,255,2,128,253,255,254,1,254,255,64]
	for i in 21:
		a.append_array(PackedByteArray([i*29%256,255-i*11%256,i*83%256,alphas[i%alphas.size()]]))
		b.append_array(PackedByteArray([255-i*7%256,i*63%256,220-i*5,alphas[(i+5)%alphas.size()]]))
	var fill := PackedByteArray()
	for i in 21: fill.append_array(PackedByteArray([201,17,119,255]))
	var key_map_a:="img_000000000000a104"
	var key_map_b:="img_000000000000a105"
	var map_a:=PackedByteArray()
	var map_b:=PackedByteArray()
	map_a.resize(84)
	map_b.resize(84)
	var offsets:=[-32768,32767,-33,-17,-15,-8,-1,0,1,7,15,16,17,25,31]
	for i in 21:
		map_a.encode_s16(i*4,offsets[i%offsets.size()])
		map_a.encode_s16(i*4+2,offsets[(i+3)%offsets.size()])
		map_b.encode_s16(i*4,offsets[(i+5)%offsets.size()])
		map_b.encode_s16(i*4+2,offsets[(i+8)%offsets.size()])
	var rows := {key_a:a,key_b:b,key_fill:fill,key_map_a:map_a,key_map_b:map_b}
	fixture.rows.assign([{"key":key_a,"width":7,"height":3,"rgba":a},
		{"key":key_b,"width":7,"height":3,"rgba":b},{"key":key_fill,"width":7,"height":3,"rgba":fill},
		{"key":key_map_a,"width":7,"height":3,"rgba":map_a},{"key":key_map_b,"width":7,"height":3,"rgba":map_b}])
	var clear := [235.0/255.0,73.0/255.0,49.0/255.0,1.0]
	var background := PackedByteArray()
	for i in 64*64: background.append_array(PackedByteArray([235,73,49,255]))
	var base := {"op":"clear","color":clear}
	var cases := [
		{"name":"actual27_clipped","commands":[base,_legacy_draw(key_a,1,[-2,4,7,3],[0,4,5,3],27)],"dispatches":1,"lists":1,"draws":0},
		{"name":"parameter0_pairs_tail","commands":[base,_legacy_draw(key_a,1,[4,3,7,3],null,256)],"dispatches":1,"lists":1,"draws":0},
		{"name":"extreme_weights","commands":[base,_legacy_draw(key_a,1,[0,0,7,3],null,255),_legacy_draw(key_b,2,[8,0,7,3],null,1),_legacy_draw(key_a,1,[0,4,7,3],null,0)],"dispatches":2,"lists":1,"draws":0},
		{"name":"rgb_and_argb_selector_aliases","commands":[base,_legacy_draw(key_a,1,[0,0,7,3],null,27,false,1,1),_legacy_draw(key_b,2,[8,0,7,3],null,12,false,1,0),_legacy_draw(key_a,1,[0,4,7,3],null,27,false,2,0x20),_legacy_draw(key_b,2,[8,4,7,3],null,12,false,2,0),_legacy_draw(key_a,1,[0,8,7,3],null,0,false,1,1)],"dispatches":4,"lists":1,"draws":0},
		{"name":"ordered_mixed_layers","commands":[base,_legacy_draw(key_fill,3,[4,4,7,3],null,256,true),_legacy_draw(key_a,1,[3,4,7,3],null,27),_legacy_draw(key_fill,3,[0,4,7,3],[7,4,1,3],256,true),_legacy_draw(key_b,2,[4,4,7,3],null,256),_legacy_draw(key_fill,3,[9,5,7,3],null,256,true)],"dispatches":2,"lists":2,"draws":2},
		{"name":"direct_two_argb_source_crop_mix","commands":[base,_legacy_direct(key_a,key_b,[-1,1,6,2],256,128,true),
			_legacy_direct(key_a,key_b,[8,0,7,3],27,0),_legacy_direct(key_a,key_b,[0,6,7,3],256,256),
			_legacy_direct(key_a,key_b,[8,6,7,3],0,64),_legacy_draw(key_fill,3,[3,1,7,3],[4,1,1,3],256,true)],
			"dispatches":3,"lists":2,"draws":1},
	]
	# Make the middle raster segment visible inside its genuine source extent.
	cases[4].commands[3].clip = [6,4,1,3]
	cases[4].lists = 3
	cases[4].draws = 3
	# Four new independent direct filter controls on odd clipped rows,
	# mixed hidden alpha, extreme native levels and both edge modes.
	cases.append_array([
		{"name":"horizontal_zero_pad_1_clipped","commands":[base,_horizontal_draw(key_a,1,[-2,4,7,3],[0,4,5,3],1,false)],"dispatches":1,"lists":1,"draws":0},
		{"name":"horizontal_clamp_255_odd","commands":[base,_horizontal_draw(key_b,2,[4,2,7,3],null,255,true)],"dispatches":1,"lists":1,"draws":0},
		{"name":"horizontal_zero_pad_256_tail","commands":[base,_horizontal_draw(key_a,1,[6,6,7,3],[7,6,5,3],256,false)],"dispatches":1,"lists":1,"draws":0},
		{"name":"horizontal_clamp_63_crop","commands":[base,_horizontal_draw(key_b,2,[2,1,7,3],[3,2,3,2],63,true)],"dispatches":1,"lists":1,"draws":0},
	])
	cases.append_array([
		{"name":"mosaic_top_left_clipped_descriptor","commands":[base,_mosaic_draw(key_a,1,[-2,4,7,3],[0,4,5,3],1,false,27)],"dispatches":1,"lists":1,"draws":0},
		{"name":"mosaic_average_q16_odd_tail","commands":[base,_mosaic_draw(key_b,2,[4,2,7,3],null,1,true,0)],"dispatches":1,"lists":1,"draws":0},
		{"name":"mosaic_average_max_clipped_q8","commands":[base,_mosaic_draw(key_a,1,[6,6,7,3],[7,6,5,2],256,true,128)],"dispatches":1,"lists":1,"draws":0},
		{"name":"mosaic_level_zero_q7","commands":[base,_mosaic_draw(key_b,2,[1,2,7,3],null,0,true,27)],"dispatches":1,"lists":1,"draws":0},
		{"name":"mosaic_ordered_two_roles_alias","commands":[base,_mosaic_draw(key_a,1,[0,1,7,3],null,255,true,0),_mosaic_draw(key_a,1,[0,1,7,3],null,1,false,255),_legacy_draw(key_fill,3,[3,3,7,3],null,256,true)],"dispatches":2,"lists":2,"draws":1},
	])
	cases.append_array([
		{"name":"displacement_weighted_nearest","commands":[base,_displacement_draw(key_a,1,[-2,4,7,3],[0,4,5,3],27,false,key_map_a)],"dispatches":1,"lists":1,"draws":0},
		{"name":"displacement_full_q4","commands":[base,_displacement_draw(key_b,2,[5,2,7,3],null,256,true,key_map_a)],"dispatches":1,"lists":1,"draws":0},
		{"name":"displacement_partial_q3","commands":[base,_displacement_draw(key_a,1,[5,2,7,3],[6,2,5,2],255,true,key_map_a)],"dispatches":1,"lists":1,"draws":0},
		{"name":"displacement_dual_wrap_nearest","commands":[base,_displacement_draw(key_b,2,[0,1,7,3],null,128,false,key_map_a,key_map_b)],"dispatches":1,"lists":1,"draws":0},
		{"name":"displacement_dual_q4_clip_order","commands":[base,_displacement_draw(key_a,1,[0,1,7,3],null,1,true,key_map_a,key_map_b),_displacement_draw(key_b,2,[2,2,7,3],[3,2,5,3],255,true,key_map_a,key_map_b)],"dispatches":2,"lists":1,"draws":0},
	])
	cases.append_array([
		{"name":"background_affine_q4_unscaled_source_extent","commands":[base,_background_affine_draw(key_a,1,true,[-32768,16384],[8192,0],[0,4096])],"dispatches":1,"lists":1,"draws":0},
		{"name":"background_affine_nearest_rotating","commands":[base,_background_affine_draw(key_b,2,false,[32768,-65536],[6144,4096],[-4096,6144])],"dispatches":1,"lists":1,"draws":0},
	])
	var good := true
	for i in cases.size():
		var case: Dictionary = cases[i]
		var generation := i+1
		fixture.generation = generation
		var captured := capture.capture(fixture,{},generation)
		var plan := {"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":64,
			"logical_height":64,"logical_size":[64,64],"sequence":str(generation),"stream":"41","commands":case.commands}
		if not captured.ok:
			push_error("Exact RGBX fixture capture refused: " + case.name + ": " + str(captured.error)); good=false; break
		if not session.submit_owned(plan,captured.packet,generation,true):
			push_error("Exact RGBX fixture handoff refused: " + case.name); good=false; break
		var rendered := await _wait(session,"render",generation)
		var stats: Dictionary = rendered.get("submission_stats",{})
		if not rendered.ok or stats.get("draw_lists")!=case.lists or stats.get("draw_calls")!=case.draws or stats.get("dispatches")!=case.dispatches:
			push_error("Mixed actual RGBX batch mismatch: "+str(rendered)); good=false; break
		for metric: String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0: good=false
		var read := await _wait(session,"capture",generation)
		var expected := _legacy_expected(background,case.commands,rows)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:
			good=false; break
		var stage2 := _compare(read.bytes,expected)
		if not reference.display.present_rgba8(Vector2i(64,64),expected): good=false; break
		for j in 3: await process_frame
		await RenderingServer.frame_post_draw
		var stage3 := _compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("LEGACY_RGBX_GPU_CASE ",case.name," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal," DISPATCHES=",stats.dispatches," DRAW_LISTS=",stats.draw_lists)
		good = good and stage2.ok and stage3.ok
	var closed := session.begin_close()
	var receipt := await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free()
	reference.viewport.queue_free()
	if good and receipt.ok:
		print("ETHORNELL_LEGACY_RGBX_GPU=PASS CASES=6 INTEGER_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME ORDERED_MIXED")
		print("ETHORNELL_NATIVE_HORIZONTAL_GPU=PASS CASES=4 UNSIGNED_Q16_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME CLIPPED_EDGES")
		print("ETHORNELL_NATIVE_MOSAIC_GPU=PASS CASES=5 Q16_Q7_Q8_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME ALIAS_ORDERED")
		print("ETHORNELL_NATIVE_DISPLACEMENT_GPU=PASS CASES=5 SIGNED_Q4_Q3_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME CLIPPED_DUAL")
		print("ETHORNELL_NATIVE_BACKGROUND_AFFINE_GPU=PASS CASES=2 DIRECT_RGB1_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME Q4_NEAREST")
	return good and receipt.ok


## The genuine odd destination tail is observable only in a target
## with an odd width, not merely an odd source rectangle on the old 64² matrix.
## Same main-device session/executor, no additional renderer.
## Independent AMD SSE coefficient control: global first-span step
## differs from each row's negative-left rebase step. Exercise both
## source formats, two opposite clipping edges, and ordered overlap
## using the same main-device transient image and presentation owner.
func _exercise_native_mode6() -> bool:
	var size:=Vector2i(7,5)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var key:="img_000000000000c001"
	var row_key:="img_000000000000c002"
	var ref_key:="img_000000000000c003"
	var table:=NativePerspectiveProfile.load_texture()
	if table.size()!=16384:return false
	fixture.rows.assign([
		{"key":key,"width":3,"height":2,"rgba":Marshalls.base64_to_raw("BdIR/5YW3n8tQ8kA5xEI/gzebh9cBrSA")},
		{"key":row_key,"width":8,"height":4,"rgba":Marshalls.base64_to_raw("AAAAPgAAgD4AAAA+AAAAAAAAAAAAAAAAAAAAAAAAAAD/////BQAAAAAAoD8AAMA+AACAPgAAAD4AAIA+AAAAPgEAAAAEAAAAAABgPwAAgD4AACA/AAAAvgAAAD4AAIA+////fwAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")},
		{"key":ref_key,"width":4096,"height":1,"rgba":table}])
	var cases:Array=[
		[[1,-1,1,256]],
		[[2,4,2,229]],
		[[1,0,1,256],[2,2,1,128]],
		[[2,-1,1,256]],
		[[1,4,2,229]],
		[[1,-1,1,229,27]],
		[[1,4,2,229,128]],
		[[2,-1,1,256]],
		[[1,4,2,229,128]],
		[[1,0,1,256],[2,2,1,128]],
		[[1,-1,1,256]],
		[[1,3,2,229,128]],
		[[1,1,1,256]],
		[[2,1,1,256]],
		[[2,-1,1,229]],
		[[1,-2,-1,127]],
		[[2,-2,-1,256]],
		[[2,4,2,229,128]],
		[[2,3,2,229,128]],
	]
	# Full exact original hardware-profile goldens, not shader readback.
	var goldens:Array[String]=[
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/11vcf9fbX//XG+L/1hzlP/rSTH/60kx/+tJMf+FYi//ZGMx/wskEf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/i2dN/5teVf+mWlf/60kx/+tJMf/rSTH/60kx/+tJMf+kWi//s1Mx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/1Z4Xv9db3H/W3Bz/1xvgv9ZcY7/yVFG/81RRf/rSTH/hWIv/2RjMf86Oxz/y04x/+RHMP/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/6NJJv+fTyf/nFUq/5paLP/rSTH/60kx/+tJMf+qPCL/rUkr/9lFLv/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/NjkQ/zlKFv86WBv/60kx/+tJMf/rSTH/60kx/+tJMf9zMhf/cUom/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/2ZubP9oanj/Z2uD/2Nuiv/rSTH/60kx/+tJMf+HXjb/blk2/yMkFf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/NDUZ/zhAH/89SST/60kx/+tJMf/rSTH/60kx/+tJMf9WMTT/XDpB/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/5KMef+lfmr/t3Bb/8ZlT//rSTH/60kx/+tJMf9vp5b/mIh1/7luWf/TW0T/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/F2Fv/xdhb/8XYW//60kx/+tJMf/rSTH/60kx/xdhb/8XYW//F2Fv/+tJMf/rSTH/60kx/+tJMf8XYW//F2Fv/xdhb/8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/wAAAP8AAAD/ABgA/woAAP8LAAD/li4g/58xIf8AAAD/AAAA/wAAAP8AABb/AAAX/5hOH/+nUCL/AAAA/wAAAP8AAAD/AAAA/wAAAP/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/zzOwP88zsD/PM7A/zzOwP/rSTH/60kx/+tJMf88zsD/PM7A/zzOwP88zsD/60kx/+tJMf/rSTH/PM7A/zzOwP88zsD/PM7A/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf+RiEv/ULZe/1BEXv9Qtl7/60kx/+tJMf/rSTH/ULZe/xvcbv8b3G7/G9xu/+tJMf/rSTH/60kx/5GIS/9Qtl7/ULZe/1C2Xv8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8CaAj/RhBp/xogZf/RQSz/60kx/+tJMf/rSTH/cwgD/wxpNP8tCVf/0UEs/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf9Lw7T/qnpm/+tJMf/rSTH/60kx/+tJMf/rSTH/S8Or/+tJMf+3cFv/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/4Q1V//rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/gjlL/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"qFUx/3s2If/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"uW5Z/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/xEMq/79DKv+6RCv/60kx/+tJMf/rSTH/60kx/+tJMf++Oiv/vjgv/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/3kYu/75ILv/CRjT/60kx/+tJMf/rSTH/1kIs/75AK/+jUzv/skxA/+tJMf/rSTH/60kx/9ZCLP/IPSz/wDwu/8g/K/8=",
	]
	var filter_rows:Array[String]=[
		"AAEAAQE47wABAoAAzvETAAIDfwDScDAAAwT/AH/AGQAEBYEAGQTwgA==",
		"AAEAABfvpQABAhERGO+lAAIDIiIZ76UAAwQzMxrvpQAEBUREG++lAAUBVVUc76UABgJmZh3vpQAHA3d3AAAAAAgEiIgf76UACQWZmSDvpQAKAaqqIe+lAAsCu7si76UADAPMzCPvpQANBN3dJO+lAA4F7u4l76UADwH//ybvpQA=",
		"AAEAgBOu8AADAv//u6gRAAgEAQCZCBEADwMAAQAAAAA=",
		"AAEAAQE47wABAoAAzvETAAIDfwDScDAAAwT/AH/AGQAEBYEAGQTwgA==",
		"AAEAABfvpQABAhERGO+lAAIDIiIZ76UAAwQzMxrvpQAEBUREG++lAAUBVVUc76UABgJmZh3vpQAHA3d3AAAAAAgEiIgf76UACQWZmSDvpQAKAaqqIe+lAAsCu7si76UADAPMzCPvpQANBN3dJO+lAA4F7u4l76UADwH//ybvpQA=",
		"AAN/AAAAAAA=",
		"AAEAAQE47wABAoAAzvETAAIDfwDScDAAAwT/AH/AGQAEBYEAGQTwgA==",
		"AAEAAQE47wABA38AAAAAAAIFgQAZBPCA",
	]
	# Independent current raw callback (source1/2 normalized RGBX, both original temporary paths).
	var current_raw_cases:Array=[
		[1,2,128,-1,1,false],
		[2,2,256,1,1,true],
		[1,193,128,4,2,true],
		[2,193,128,-1,1,false],
		[1,8,128,1,1,false],
		[2,255,3,4,2,true],
		[1,255,4,-1,1,false],
		[2,240,127,1,1,false],
	]
	var current_raw_goldens:Array[String]=[
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx//+Aaf//f3D//4B2//+Ce//rSTH/60kx/+tJMf//ekj//4RW//+NX///lmb/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rYU//62lU/+tlVv/rY1b/7VxU/+tJMf/rSTH/60kx/+tsO//rZUb/7H5I/+ttRf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/f46R/3+Ulf9/k5n/60kx/+tJMf/rSTH/60kx/3+Mf/9/lYX/f5KM/+tJMf/rSTH/60kx/+tJMf9/jH//f4x//3+Mf/8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/oRir/6UQu/+lDMP/pRDP/6EU0/+tJMf/rSTH/4SQY/+xAIf/qRib/6Esq/+dQLP/rSTH/60kx/+EkGP/hJBj/4SQY/+EkGP/hJBj/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/q6ur/5ycnP+Li4v/60kx/+tJMf/rSTH/60kx/wAAAP+ysrL/l5eX/+tJMf/rSTH/60kx/+tJMf8AAAD/AAAA/wAAAP8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/11vcf9fbX//XG+L/1hzlP/rSTH/60kx/+tJMf+FYi//bnZK/1iJXP9Em2v/60kx/+tJMf/rSTH/AAAA/wAAAP8AAAD/AAAA/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
		"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf+fYEf/olxR/6NbWP+iXF7/oF5j/+tJMf/rSTH/cyMY/7dVL/+rXz3/oGlG/5ZyTv/rSTH/60kx/3MjGP9zIxj/cyMY/3MjGP9zIxj/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8=",
	]
	var prior_phases:=cases.size()
	for i:int in current_raw_cases.size():
		var raw_case:Array=current_raw_cases[i]
		cases.append([[raw_case[0],raw_case[3],raw_case[4],256-int(raw_case[2])]])
		goldens.append(current_raw_goldens[i])
	var good:=true
	for phase in cases.size():
		var generation:=phase+1
		fixture.generation=generation
		var deformed:=phase in [3,4,6,8,11,17,18]
		var dual:=phase in [5,6,8,11,17,18]
		var argb_dual:=phase in [17,18]
		var current_raw:=phase>=prior_phases
		var raw_case:Array=current_raw_cases[phase-prior_phases] if current_raw else []
		var mode:=int(raw_case[1]) if current_raw else 1
		var filtered:=(phase>=7 and phase<=14) or phase==16 or (current_raw and bool(raw_case[5]))
		var fixed16:=(phase>=10 and phase<=14) or phase==18
		var filter_key:=""
		var filter_count:=0
		if phase==3:
			fixture.rows.append({"key":"img_000000000000c004","width":1,"height":2,
				"rgba":Marshalls.base64_to_raw("AID+/wDA//8=")})
		if phase==5:
			fixture.rows.append({"key":"img_000000000000c005","width":3,"height":2,
				"rgba":Marshalls.base64_to_raw("RsgKDQPH/PX6BxkAKVGsRngWWsjSYw3/")})
		if phase==prior_phases:
			fixture.rows.append({"key":"img_000000000000c020","width":2,"height":3,"rgba":Marshalls.base64_to_raw("AAEAAQE47wABA38AAAAAAAIFgQAZBPCA")})
		if current_raw and filtered:
			filter_key="img_000000000000c020"
			filter_count=3
		elif filtered:
			filter_key="img_%016x"%(0xc006+phase-7)
			var coefficient:=Marshalls.base64_to_raw(filter_rows[0 if phase==16 else phase-7])
			filter_count=coefficient.size()>>3
			fixture.rows.append({"key":filter_key,"width":2,"height":filter_count,"rgba":coefficient})
		var commands:Array=[{"op":"clear","color":[235.0/255.0,73.0/255.0,49.0/255.0,1.0]}]
		for spec:Array in cases[phase]:
			var draw:=_legacy_draw(key,1,[int(spec[1]),int(spec[2]),3,2] if phase==14 else [int(spec[1]),int(spec[2]),5,3],null,int(spec[3]),false,2,mode)
			if current_raw:
				if mode in [2,8]:draw.blend="legacy_rgbx_arithmetic"
				elif mode==0xc1:draw.blend="legacy_rgbx_fade"
				elif mode==0xf0:draw.blend="legacy_rgbx_copy_interpolation"
				elif mode==0xff:draw.blend="legacy_rgbx_mask_channel"
			var sampler:Dictionary
			if fixed16:
				sampler={"kind":"affine_fixed16","destination":[1,1,5,3] if phase in [12,13] else ([3,2,4,3] if phase in [11,18] else [0,1,4,3]),
					"start":[-4096,0] if phase in [12,13] else ([-32768,-32768] if phase in [11,18] else [32768,0]),
					"step_x":[65536,0] if phase in [11,12,13,18] else [32768,0],
					"step_y":[0,65536] if phase in [11,12,13,18] else [0,32768],"filter":"bilinear_q4",
					"source_format":int(spec[0]),"direct_alpha":phase==18}
				if phase==14:
					sampler={"kind":"affine_color_filter_plain","destination":[0,1,2,2],"start":[65536,0],
						"step_x":[65536,0],"step_y":[0,65536],"filter":"nearest","source_format":2,"direct_alpha":false}
				draw["native_rgbx_fixed16_sample"]=sampler
			else:
				sampler={"kind":"perspective_bgi16562_amd_q12","extent":[5,3],"source_format":int(spec[0]),"direct":not filtered and not current_raw,"span_rows":[0,3],
					"rows":{"texture":row_key,"texture_id":2,"revision":"1"},"reciprocal":{"texture":ref_key,"texture_id":3,"revision":"1"}}
				draw["native_rgbx_perspective"]=sampler
			if deformed:
				sampler["row_deform"]={"texture":"img_000000000000c004","texture_id":4,"revision":"1","virtual_extent":[5,2]}
			if dual:
				sampler["source_mix"]={"texture":"img_000000000000c005","texture_id":5,"revision":"1","mix":int(spec[4])}
				if argb_dual:
					sampler.source_mix["profile"]="argb_q7_bgi16562_amd_q12"
					sampler.source_mix["reciprocal"]={"texture":ref_key,"texture_id":3,"revision":"1"}
			if filtered:
				sampler["color_filters"]={"texture":filter_key,"texture_id":fixture.rows.size() if current_raw else phase-1,"revision":"1","count":filter_count}
			commands.append(draw)
		var expected:=Marshalls.base64_to_raw(goldens[phase])
		var packet:=capture.capture(fixture,{},generation)
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,
			"logical_height":size.y,"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"43","commands":commands}
		if not packet.ok or not session.submit_owned(plan,packet.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		var stats:Dictionary=rendered.get("submission_stats",{})
		var expected_dispatches:=0 if current_raw and int(raw_case[0])==2 and mode==0xc1 else (1 if fixed16 else 2)*(commands.size()-1)
		if not rendered.ok or stats.get("dispatches",-1)!=expected_dispatches or stats.get("draw_lists",-1)!=1:good=false;break
		for metric:String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0:good=false
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for j in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		var label:String
		var index:int
		if current_raw:label="MODE6_CURRENT_RAW_GPU_CASE ";index=phase-prior_phases
		elif argb_dual:label="NATIVE_ARGB_DUAL_GPU_CASE ";index=phase-17
		elif phase>=15:label="MODE6_NATIVE_CLIP_GPU_CASE ";index=phase-15
		elif phase==14:label="PLAIN_ARGB_FILTER_GPU_CASE ";index=0
		elif phase==13:label="FIXED16_ARGB_FILTER_GPU_CASE ";index=0
		elif fixed16:label="FIXED16_FILTER_GPU_CASE ";index=phase-10
		elif filtered:label="MODE6_FILTER_GPU_CASE ";index=phase-7
		elif dual:label="MODE6_DUAL_GPU_CASE ";index=phase-5
		elif deformed:label="MODE6_DEFORM_GPU_CASE ";index=phase-3
		else:label="MODE6_NATIVE_GPU_CASE ";index=phase
		print(label,index," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free()
	reference.viewport.queue_free()
	if good and receipt.ok:
		print("ETHORNELL_NATIVE_MODE6_GPU=PASS CASES=3 AMD_Q12_ROWS_CLIPPED_ORDERED_EXACT_STAGE2_EXACT_STAGE3_NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_MODE6_DEFORM_GPU=PASS CASES=2 SHARED_Q16_Q4_THEN_AMD_Q15 EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_MODE6_DUAL_GPU=PASS CASES=2 LIVE_RGB1_Q8_ROW_Q4_AMD_Q15 EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_MODE6_FILTER_GPU=PASS CASES=3 FIVE_INTEGER_KINDS_SIXTEEN_SLOTS_DUAL_DEFORM_ORDERED_CLIP EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_FIXED16_FILTER_GPU=PASS CASES=3 RGB1_Q4_RETAINED_DUAL_ROW_POSTFILTER_FILTERED_PEER_ALPHA EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_FIXED16_ARGB_FILTER_GPU=PASS CASES=1 RAW_ALPHA_Q4_FIVE_INTEGER_FILTERS EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_PLAIN_ARGB_FILTER_GPU=PASS CASES=1 EXACT_CLIP_FIRST_SLOT_SEPARATE_THEN_IN_PLACE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_MODE6_CLIP_GPU=PASS CASES=2 DIRECT_ROW_LOCAL_TEMP_FIRST_VISIBLE_RAW_Q15_Q7_EXACT_STAGE2_EXACT_STAGE3_NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_ARGB_DUAL_GPU=PASS CASES=2 RAW_AMD_Q12_CACHE_Q7_FIXED16_DIRECT_Q15_EXACT_STAGE2_EXACT_STAGE3_NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_MODE6_CURRENT_RAW_GPU=PASS CASES=8 BOTH_FORMATS_TEMP_RAW_CURRENT_EXACT_STAGE2_EXACT_STAGE3_NO_CPU_FRAME")
	return good and receipt.ok


func _exercise_native_backml_odd() -> bool:
	var size:=Vector2i(9,3)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var key:="img_000000000000b001"
	var source:=PackedByteArray()
	for i in 21:source.append_array(PackedByteArray([i*9+20,240-i*7,11+i*5,13+i]))
	var key_full:="img_000000000000b002"
	var key_scaled:="img_000000000000b003"
	var full_source:=PackedByteArray()
	var full_alpha:=[255,254,127,255,254,128,0,255,254]
	for y in 3:
		for x in 9:full_source.append_array(PackedByteArray([x*9+20,240-x*7,11+x*5,full_alpha[x]]))
	var scaled_source:=source.duplicate()
	var scaled_alpha:=[254,255,128,0,1,127,253]
	for i in 21:scaled_source[i*4+3]=scaled_alpha[i%7]
	fixture.rows.assign([{"key":key,"width":7,"height":3,"rgba":source},
		{"key":key_full,"width":9,"height":3,"rgba":full_source},{"key":key_scaled,"width":7,"height":3,"rgba":scaled_source}])
	var base:=[235,73,49]
	var good:=true
	# Independent original callback goldens of the synthetic source bytes
	# above (BGR converted to opaque RGBX). They cover the different
	# 1.656.2 temporary bitmap domain, not the old display selector.
	var version_cases: Array=[
		[0,8,255,-65536,0,"1wAA/9uHBP/cgwb/3n8I/997Cf/hdwv/4nMN/+RvD//XAAD/1wAA/+VrEf/nZxP/6GMV/+pfF//rWxn/61cb/+1THf/XAAD/1wAA/+5PH//wSyD/8Uki//NFJP/0QSb/9j0o//c5Kv/XAAD/"],
		[0,9,128,-32768,1,"fkYZ/4uXGv+Tkhv/nI0c/6SIHf+sgx7/tH4f/5dAHP91JBj/mz8c/8V0If/NbyL/1Woj/95lJP/mYCX/7Fsm/7M5H/91JBj/uDgg/+1RKP/uTCn/70cq//BFK//wQyz/8UEt/9EyI/91JBj/"],
		[2,8,255,-65536,0,"60kx/9uHBP/cgwb/5GQc/+tJMf/qSTD/5l4f/+RvD//rSTH/60kx/+VrEf/nZxP/6VYj/+tJMf/rSTD/61Am/+1THf/rSTH/60kx/+5PH//wSyD/7kkp/+tJMf/rSDD/8EMs//c5Kv/rSTH/"],
		[2,9,128,-32768,1,"tUcl/4yWGv+pfyD/11or/+tJMf/bVyz/wnAk/8FEJv/rSTH/w0Qm/8VzIf/UZSb/5VEt/+tJMf/pTi7/61Yo/89BKP/rSTH/0UAo/+1QKP/tSyv/7Egv/+tJMf/sRy//70Mu/949Kv/rSTH/"],
		[2,6,256,-32768,1,"7HQz/+3xO//twzz/7HE2/+tJMf/tbzj/8LRI/+1sOf/rSTH/7Ws6//POWP/xqVH/7mg9/+tJMf/uZT//85pd/+5jQP/rSTH/7mNB//irdP/1j2b/72BE/+tJMf/vXUb/94By//BbR//rSTH/"],
		[1,255,4,0,0,"FPAL/x3pEP/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf9cuDP/FPAL/x3pEP/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf9cuDP/FPAL/x3pEP/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf9cuDP/"],
		[2,255,4,-65536,0,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/"],
		[0,255,4,-32768,1,"CngF/xjsDf8h5RL/Kt4X/zPXHP880CH/Rckm/yVjFP8AAAD/KV8X/1e7MP9gtDX/aa06/3KmP/97n0T/hJhJ/0RKJv8AAAD/SUco/5aKU/+fg1j/qHxd/7F1Yv+6bmf/w2ds/2QyN/8AAAD/"],
		[2,128,17,-65536,0,"AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/"],
		[2,240,0,-32768,1,"AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/AAAA/wAAAP8AAAD/"],
		[2,240,128,-32768,1,"emAb/4GaH/+GlyH/ipMk/4+QJv+TjCn/mIkr/4hWIv91JBj/ilQk/6GCMP+lfjP/qns1/653OP+zdDr/t3A9/5dJK/91JBj/mkgs/8BpQv/FZkT/yWJH/85fSf/SW0z/11hO/6c9NP91JBj/"],
		[2,2,256,-65536,0,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/"],
		[2,192,128,-65536,0,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/"],
	]
	for phase in (8+version_cases.size()):
		var generation:=phase+1
		var specifications: Array=[[true,false,128,-65536]] if phase==0 else ([[true,true,128,-32768]] if phase==1 else (
			[[false,true,27,-32768],[true,false,128,-65536]] if phase==2 else [[true,false,256,-65536]]))
		if phase>=4:specifications=[]
		var commands: Array=[{"op":"clear","color":[235.0/255.0,73.0/255.0,49.0/255.0,1.0]}]
		var expected:=PackedByteArray()
		for y in size.y:
			for x in size.x:expected.append_array(PackedByteArray([base[0],base[1],base[2],255]))
		for spec: Array in specifications:
			var p:=int(spec[2])
			var direct:=bool(spec[0])
			var linear:=bool(spec[1])
			var draw:=_legacy_draw(key,1,[0,0,size.x,size.y],null,256-p,false,1,1 if direct else 2)
			if not direct:draw.blend="legacy_rgbx_arithmetic"
			var axis: Dictionary={"kind":"backml_direct_fixed16" if direct else "backml_fixed16",
				"destination":[0,0,size.x,size.y],"start":[int(spec[3]),0],"step_x":[65536,0],"step_y":[0,65536],
				"filter":"bilinear_q4" if linear else "nearest","source_format":1,"direct_alpha":false}
			draw["native_rgbx_fixed16_sample"]=axis
			commands.append(draw)
			if direct and p==256:continue
			for y in size.y:
				for x in size.x:
					var q:=int(spec[3])+x*65536
					var nearest:=floori(float(q+32768)/65536.0)
					var at:=(y*size.x+x)*4
					for c in 3:
						var v:=_background_affine_value(source,axis,x,y,c)
						var d:=int(expected[at+c])
						if direct:
							expected[at+c]=0 if (not linear and x==size.x-1 and (nearest<0 or nearest>=7) and p>0) else v+floori(float((d-v)*(p>>1))/128.0)
						else:expected[at+c]=mini(255,d+floori(float(v*p)/256.0))
		if phase>=4 and phase<8:
			var full:=phase<6
			var linear:=phase==7
			var parameter:=0 if phase in [4,6] else (27 if full else 128)
			var start:=0 if full else (-32768 if linear else -65536)
			var argb_draw:=_legacy_draw(key_full if full else key_scaled,2 if full else 3,[0,0,size.x,size.y],null,256-parameter,false,2,1)
			var argb_axis: Dictionary={"kind":"backml_argb_full_fixed16" if full else "backml_argb_scaled_fixed16",
				"destination":[0,0,size.x,size.y],"start":[start,0],"step_x":[65536,0],"step_y":[0,65536],
				"filter":"bilinear_q4" if linear else "nearest","source_format":2,"direct_alpha":not full}
			argb_draw["native_rgbx_fixed16_sample"]=argb_axis
			commands.append(argb_draw)
			for y in size.y:
				for x in size.x:
					var at:=(y*size.x+x)*4
					var alpha:=int(full_source[at+3]) if full else _background_affine_value(scaled_source,argb_axis,x,y,3)
					var peer:=x^1
					var copy:=full and parameter==0 and alpha>=254 and (peer>=size.x or int(full_source[(y*size.x+peer)*4+3])>=254)
					var weight:=0 if full and parameter==0 else (((128 if not full and alpha>=254 else alpha>>1)*(256-parameter))>>8)
					for c in 3:
						var value:=int(full_source[at+c]) if full else _background_affine_value(scaled_source,argb_axis,x,y,c)
						var d:=int(expected[at+c])
						expected[at+c]=value if copy else d+floori(float((value-d)*weight)/128.0)
		if phase>=8:
			var spec: Array=version_cases[phase-8]
			var role:=int(spec[0])
			var format:=1 if role==0 else 2
			var p:=int(spec[2])
			var raw:=int(spec[1])
			var draw:=_legacy_draw([key,key_full,key_scaled][role],role+1,[0,0,size.x,size.y],null,256-p,false,format,raw)
			draw.blend="legacy_rgbx_mask_channel" if raw==0xff else ("legacy_rgbx_copy_interpolation" if raw in [0x80,0xf0] else ("legacy_rgbx_fade" if raw==0xc0 else "legacy_rgbx_arithmetic"))
			draw["native_rgbx_fixed16_sample"]={"kind":"backml_bgi16562_fixed16","destination":[0,0,size.x,size.y],
				"start":[int(spec[3]),0],"step_x":[65536,0],"step_y":[0,65536],"filter":"bilinear_q4" if int(spec[4])==1 else "nearest",
				"source_format":format,"direct_alpha":false}
			commands.append(draw)
			expected=Marshalls.base64_to_raw(String(spec[5]))
			if expected.size()!=size.x*size.y*4: good=false;break
		fixture.generation=generation
		var packet:=capture.capture(fixture,{},generation)
		var plan: Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,
			"logical_height":size.y,"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"42","commands":commands}
		if not packet.ok or not session.submit_owned(plan,packet.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		var stats:Dictionary=rendered.get("submission_stats",{})
		var count:=0 if phase==3 else (2 if phase==2 else 1)
		if not rendered.ok or stats.get("dispatches",-1)!=count or stats.get("draw_lists",-1)!=1:good=false;break
		for metric: String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0:good=false
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for j in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("BACKML_VERSION_GPU_CASE " if phase>=8 else "BACKML_ODD_GPU_CASE ",phase-8 if phase>=8 else phase," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free()
	reference.viewport.queue_free()
	if good and receipt.ok:
		print("ETHORNELL_NATIVE_BACKML_GPU=PASS CASES=4 DIRECT_ODD_NEAREST_Q4_ORDERED_VIRTUAL_TEMP EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_BACKML_ARGB_GPU=PASS CASES=4 FULL_PAIR_ODD_TAIL_P0_SCALED_LUT EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_BACKML_VERSION_GPU=PASS CASES=13 DISTINCT_BGI16562_TEMPORARY_ROUTER_EXACT_STAGE2_EXACT_STAGE3_NO_CPU_FRAME")
	return good and receipt.ok


## Independently generated full native raw-pixel references. The source
## fixture contains authored synthetic bytes only, no original assets.
## Reuse exactly the same main-device resident renderer and compare both
## readback and presented canvas; no CPU submission or second backend.
## Independent direct sum, intentionally unlike the GPU sliding window.
## The current native byte/2 accumulation and reciprocal rounding are exact.
func _current_gradient_reference(input:PackedByteArray,size:Vector2i,radius:int,clamped:bool)->PackedByteArray:
	var output:=PackedByteArray()
	var r:=mini(radius,255)
	var count:=2*r+1
	@warning_ignore("integer_division")
	var reciprocal: int=(131072+2*count)/count
	for y in size.y:
		for x in size.x:
			for channel in 3:
				var total:=0
				for k in range(x-r,x+r+1):
					if not clamped and (k<0 or k>=size.x):continue
					var q:=clampi(k,0,size.x-1)
					total+=int(input[(y*size.x+q)*4+channel])>>1
				output.append(mini((total*reciprocal)>>16,255))
			output.append(255)
	return output


func _current_gradient_op(radius:int,clamped:bool)->Dictionary:
	return {"op":"native_rgbx_prefix_gradient","profile":"bgi16562_rgbx_horizontal","radius":radius,"clamp_edges":clamped}


func _current_affine_op(start:Array,step_x:Array,step_y:Array,filter:String)->Dictionary:
	return {"op":"native_rgbx_prefix_affine","profile":"bgi16562_rgbx_partition_invariant_fixed16",
		"start":start,"step_x":step_x,"step_y":step_y,"filter":filter}


func _current_affine_tap(input:PackedByteArray,size:Vector2i,x:int,y:int,c:int)->int:
	return int(input[(y*size.x+x)*4+c]) if x>=0 and x<size.x and y>=0 and y<size.y else 0


func _current_displacement_op(level:int,bilinear:bool,dual:bool)->Dictionary:
	return {"op":"native_rgbx_prefix_displacement","profile":"bgi16562_rgbx_displacement","level":level,
		"bilinear":bilinear,"map":0,"second":1 if dual else null}


func _signed_word(value:int)->int:
	return ((value+32768)&65535)-32768


func _current_displacement_reference(input:PackedByteArray,size:Vector2i,op:Dictionary,maps:Dictionary)->PackedByteArray:
	var first:Dictionary=maps[String(op.map.texture)]
	var second:Dictionary={} if op.second==null else maps[String(op.second.texture)]
	var result:=PackedByteArray()
	var level:=int(op.level)
	for y in size.y:
		for x in size.x:
			var delta:=Vector2i.ZERO
			for lane in 2:
				var a:int=first.rgba.decode_s16((y*int(first.width)+x)*4+lane*2)
				if not second.is_empty():
					var b:int=second.rgba.decode_s16((y*int(second.width)+x)*4+lane*2)
					var q:=_signed_word((a>>1)+((_signed_word(b-a)*(level<<7))>>16))
					delta[lane]=q<<1 if op.bilinear else _signed_word(q+4)>>3
				elif op.bilinear:delta[lane]=a if level==256 else ((a*level)>>9)<<1
				else:delta[lane]=(a*level+8)>>12
			for c in 3:
				if not op.bilinear:
					result.append(_current_affine_tap(input,size,x+delta.x,y+delta.y,c));continue
				var px:=x+(delta.x>>4);var py:=y+(delta.y>>4);var rx:=delta.x&15;var ry:=delta.y&15
				var a:=_current_affine_tap(input,size,px,py,c);var b:=_current_affine_tap(input,size,px+1,py,c)
				var d:=_current_affine_tap(input,size,px,py+1,c);var e:=_current_affine_tap(input,size,px+1,py+1,c)
				var top:=a+((b-a)*rx>>4);var bottom:=d+((e-d)*rx>>4)
				result.append(top+((bottom-top)*ry>>4))
			result.append(255)
	return result


func _current_ripple_op(linear:bool,clip:bool)->Dictionary:
	return {"op":"native_rgbx_prefix_ripple","profile":"bgi16562_rgbx_ripple","wave_count":32,"clip_xy":clip,
		"filter":"bilinear_q4" if linear else "nearest","map":0,"waves":1}


func _current_ripple_tap(input:PackedByteArray,size:Vector2i,x:int,y:int,c:int,clip:bool)->int:
	if clip and (x<0 or x>=size.x or y<0 or y>=size.y):return 0
	var flat:=y*size.x+x
	return int(input[flat*4+c]) if flat>=0 and flat<size.x*size.y else 0


func _current_ripple_reference(input:PackedByteArray,size:Vector2i,op:Dictionary,maps:Dictionary)->PackedByteArray:
	var map:PackedByteArray=maps[String(op.map.texture)].rgba
	var waves:PackedByteArray=maps[String(op.waves.texture)].rgba
	var result:=PackedByteArray()
	var clip:=bool(op.clip_xy)
	for y in size.y:
		for x in size.x:
			var at:=(y*size.x+x)*8
			var wave:=waves.decode_s16(map.decode_u16(at+4)*4)
			var vx:=map.decode_s16(at)*wave;var vy:=map.decode_s16(at+2)*wave
			var px:=x+(vx>>16);var py:=y+(vy>>16)
			var rx:=(vx>>12)&15;var ry:=(vy>>12)&15
			for c in 3:
				if op.filter=="nearest":
					result.append(_current_ripple_tap(input,size,px+((vx>>15)&1),py+((vy>>15)&1),c,clip));continue
				var a:=_current_ripple_tap(input,size,px,py,c,clip);var b:=_current_ripple_tap(input,size,px+1,py,c,clip)
				var d:=_current_ripple_tap(input,size,px,py+1,c,clip);var e:=_current_ripple_tap(input,size,px+1,py+1,c,clip)
				var top:=a+((b-a)*rx>>4);var bottom:=d+((e-d)*rx>>4)
				result.append(top+((bottom-top)*ry>>4))
			result.append(255)
	return result


## Independent scalar direct nearest/Q4 reference on the generated prefix.
func _current_prefix_reference(input:PackedByteArray,size:Vector2i,op:Dictionary,maps:Dictionary)->PackedByteArray:
	if op.op=="native_rgbx_prefix_ripple":
		return _current_ripple_reference(input,size,op,maps)
	if op.op=="native_rgbx_prefix_displacement":
		return _current_displacement_reference(input,size,op,maps)
	if op.op=="native_rgbx_prefix_gradient":
		return _current_gradient_reference(input,size,int(op.radius),bool(op.clamp_edges))
	var result:=PackedByteArray()
	for y in size.y:
		for x in size.x:
			var fx:int=int(op.start[0])+int(op.step_x[0])*x+int(op.step_y[0])*y
			var fy:int=int(op.start[1])+int(op.step_x[1])*x+int(op.step_y[1])*y
			for c in 3:
				if op.filter=="nearest":
					result.append(_current_affine_tap(input,size,(fx+32768)>>16,(fy+32768)>>16,c));continue
				var px:=fx>>16;var py:=fy>>16;var rx:=(fx>>12)&15;var ry:=(fy>>12)&15
				var a:=_current_affine_tap(input,size,px,py,c);var b:=_current_affine_tap(input,size,px+1,py,c)
				var d:=_current_affine_tap(input,size,px,py+1,c);var e:=_current_affine_tap(input,size,px+1,py+1,c)
				var top:=a+((b-a)*rx>>4);var bottom:=d+((e-d)*rx>>4)
				result.append(top+((bottom-top)*ry>>4))
			result.append(255)
	return result


func _current_gradient_overlay(input:PackedByteArray,overlay:PackedByteArray,size:Vector2i,origin:Vector2i)->PackedByteArray:
	var output:=input.duplicate()
	for y in 3:
		for x in 4:
			for lane in 4:
				output[((origin.y+y)*size.x+origin.x+x)*4+lane]=overlay[(y*4+x)*4+lane]
	return output


## Test the actual ordinary retained renderer: snapshot of prior raster
## output, current effect dispatch, subsequent raster, same scratch reuse.
## No CPU submission, new device, or downloaded original assets.
func _exercise_native_prefix_gradient()->bool:
	var size:=Vector2i(12,9)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var cases:Array=[]
	for edge in [false,true]:
		for radius in [1,7,255,256]:cases.append({"ops":[_current_gradient_op(radius,edge)],"leading":false})
	cases.append({"ops":[_current_gradient_op(3,false),_current_gradient_op(1,true)],"leading":false})
	cases.append({"ops":[_current_gradient_op(7,true),_current_gradient_op(1,false)],"leading":true})
	# Current source-derived Q16 words for ordinary 12x9 full target.
	var translated:=_current_affine_op([-65536,0],[65536,0],[0,65536],"nearest")
	var stretched:=_current_affine_op([196608,0],[32768,0],[0,65536],"bilinear_q4")
	var rotated:=_current_affine_op([300534,-201265],[46340,46340],[-46340,46340],"bilinear_q4")
	var vertical:=_current_affine_op([0,131072],[65536,0],[0,32768],"bilinear_q4")
	var fractional:=_current_affine_op([32768,-16384],[65536,0],[0,65536],"nearest")
	cases.append({"ops":[translated],"leading":false})
	cases.append({"ops":[stretched],"leading":false})
	cases.append({"ops":[rotated],"leading":false})
	cases.append({"ops":[fractional],"leading":true})
	cases.append({"ops":[_current_gradient_op(7,true),vertical],"leading":false})
	cases.append({"ops":[translated,_current_gradient_op(1,false)],"leading":false})
	# Actual same-owner shared prefix map operation, larger than the target.
	# Exercise endpoint and intermediate raw words plus both ordering directions.
	cases.append({"ops":[_current_displacement_op(128,false,false)],"leading":false})
	cases.append({"ops":[_current_displacement_op(256,true,false)],"leading":false})
	cases.append({"ops":[_current_displacement_op(17,false,true)],"leading":false})
	cases.append({"ops":[_current_displacement_op(255,true,true)],"leading":false})
	cases.append({"ops":[_current_displacement_op(1,false,false)],"leading":true})
	cases.append({"ops":[_current_gradient_op(7,true),_current_displacement_op(128,true,true)],"leading":false})
	cases.append({"ops":[_current_displacement_op(256,false,false),translated],"leading":false})
	cases.append({"ops":[_current_displacement_op(128,true,true),_current_displacement_op(256,true,false)],"leading":false})
	# Same-device current vector/owned-wave operation, separate native
	# flat and XY flags and both interpolation kernels; interleave with
	# existing gradient and signed-map target-prefix operations.
	for clip in [false,true]:
		for linear in [false,true]:cases.append({"ops":[_current_ripple_op(linear,clip)],"leading":false})
	cases.append({"ops":[_current_ripple_op(true,false)],"leading":true})
	cases.append({"ops":[_current_gradient_op(7,true),_current_ripple_op(false,true)],"leading":false})
	cases.append({"ops":[_current_ripple_op(true,true),_current_displacement_op(128,false,true)],"leading":false})
	cases.append({"ops":[_current_ripple_op(false,false),_current_ripple_op(true,true)],"leading":false})
	var generation:=0
	var good:=true
	for row:Dictionary in cases:
		generation+=1;fixture.generation=generation
		var key_base:="img_%016x"%(0xa70000+generation*2)
		var key_overlay:="img_%016x"%(0xa70001+generation*2)
		var base:=PackedByteArray()
		var overlay:=PackedByteArray()
		for i in 108:
			base.append_array(PackedByteArray([(i*53+generation*7+3)%256,(i*17+95)%256,(i*31+57)%256,255]))
		for i in 12:
			overlay.append_array(PackedByteArray([(i*9+79)%256,(i*63+7)%256,(i*83+19)%256,255]))
		var commands:Array=[{"op":"clear","color":[31.0/255.0,95.0/255.0,173.0/255.0,1.0]}]
		var leading:bool=row.leading
		var expected:=base.duplicate()
		var calls:=0
		if leading:
			expected.clear()
			for i in 108:expected.append_array(PackedByteArray([31,95,173,255]))
			fixture.rows.assign([{"key":key_overlay,"width":4,"height":3,"rgba":overlay}])
		else:
			commands.append(_legacy_draw(key_base,1,[0,0,12,9],null,256,true))
			fixture.rows.assign([{"key":key_base,"width":12,"height":9,"rgba":base},{"key":key_overlay,"width":4,"height":3,"rgba":overlay}])
			calls+=1
		var overlay_id:=1 if leading else 2
		var prefix_count:int=row.ops.size()
		var maps:Dictionary={}
		var map_keys:Array[String]=[]
		var map_ids:Array[int]=[]
		if row.ops.any(func(op:Dictionary):return op.op=="native_rgbx_prefix_displacement"):
			for j in 2:
				var key_map:="img_%016x"%(0xa80000+generation*2+j)
				var raw:=PackedByteArray();raw.resize(15*11*4)
				for k in 15*11:
					raw.encode_s16(k*4,32767 if k%19==0 else ((k*23+generation*17+j*41)%143)-71)
					raw.encode_s16(k*4+2,-32768 if k%31==0 else ((k*37+generation*7+j*53)%155)-77)
				var map_row:Dictionary={"key":key_map,"width":15,"height":11,"rgba":raw}
				map_keys.append(key_map);map_ids.append(fixture.rows.size()+1)
				fixture.rows.append(map_row);maps[key_map]=map_row
		var vector_key:="";var wave_key:="";var vector_id:=0;var wave_id:=0
		if row.ops.any(func(op:Dictionary):return op.op=="native_rgbx_prefix_ripple"):
			vector_key="img_%016x"%(0xa90000+generation*2)
			wave_key="img_%016x"%(0xa90001+generation*2)
			var vector:=PackedByteArray();vector.resize(size.x*size.y*8)
			for k in size.x*size.y:
				vector.encode_s16(k*8,32767 if k%19==0 else ((k*729+generation*987)%65536)-32768)
				vector.encode_s16(k*8+2,-32768 if k%31==0 else ((k*861+generation*53)%65536)-32768)
				vector.encode_u16(k*8+4,(k*11+generation)%32)
			var wave:=PackedByteArray();wave.resize(32*4)
			for k in 32:wave.encode_s16(k*4,-32768 if k==0 else ((k*23+generation*7)%41)-20)
			var vector_row:Dictionary={"key":vector_key,"width":size.x*size.y*2,"height":1,"rgba":vector}
			var wave_row:Dictionary={"key":wave_key,"width":32,"height":1,"rgba":wave}
			vector_id=fixture.rows.size()+1;fixture.rows.append(vector_row);maps[vector_key]=vector_row
			wave_id=fixture.rows.size()+1;fixture.rows.append(wave_row);maps[wave_key]=wave_row
		for i in prefix_count:
			var op:Dictionary=row.ops[i].duplicate(true)
			if op.op=="native_rgbx_prefix_displacement":
				var a:=int(op.map);var b:Variant=op.second
				op["map"]={"texture":map_keys[a],"texture_id":map_ids[a],"revision":"1","format":4}
				if b!=null:op["second"]={"texture":map_keys[int(b)],"texture_id":map_ids[int(b)],"revision":"1","format":4}
			elif op.op=="native_rgbx_prefix_ripple":
				op["map"]={"texture":vector_key,"texture_id":vector_id,"revision":"1"}
				op["waves"]={"texture":wave_key,"texture_id":wave_id,"revision":"1"}
			commands.append(op)
			expected=_current_prefix_reference(expected,size,op,maps)
			var origin:=Vector2i(2,1) if i==0 else Vector2i(6,4)
			commands.append(_legacy_draw(key_overlay,overlay_id,[origin.x,origin.y,4,3],null,256,true));calls+=1
			expected=_current_gradient_overlay(expected,overlay,size,origin)
		var captured:=capture.capture(fixture,{},generation)
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,"logical_height":size.y,
			"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"81","commands":commands}
		if not captured.ok or not Session._json_tree(plan,false) or not session.submit_owned(plan,captured.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		if not rendered.ok or rendered.get("capture_status")!="pending":push_error(str(rendered));good=false;break
		var stats:Dictionary=rendered.get("submission_stats",{})
		if stats.get("copies",-1)!=prefix_count or stats.get("image_copies",-1)!=prefix_count \
				or stats.get("dispatches",-1)!=prefix_count or stats.get("draw_calls",-1)!=calls:
			push_error("Prefix gradient not actual ordered draw/copy/dispatch "+str(stats));good=false;break
		for key:String in ["submits","syncs","readbacks"]:
			if stats.get(key,-1)!=0:good=false
		if not good:break
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for i in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("NATIVE_PREFIX_GPU_CASE ",row.ops," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
		if not good:break
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok and generation==cases.size():
		print("ETHORNELL_NATIVE_PREFIX_GRADIENT_GPU=PASS CASES=10 OWNED_ORDERED_SNAPSHOT EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_PREFIX_AFFINE_GPU=PASS CASES=6 SHARED_FIXED16_ORDERED_SNAPSHOT EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_PREFIX_DISPLACEMENT_GPU=PASS CASES=8 SHARED_RAW_MAPS_ORDERED_SNAPSHOT EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
		print("ETHORNELL_NATIVE_PREFIX_RIPPLE_GPU=PASS CASES=8 SHARED_VECTOR_WAVE_ORDERED_SNAPSHOT EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
	return good and receipt.ok and generation==cases.size()


## Actual main-device private feedback history through the ordinary
## presentation session, including a real scene refusal after GPU completion.
## The independently authored CPU bytes below are a test reference only.
func _exercise_native_prefix_feedback()->bool:
	var size:=Vector2i(12,9)
	var actual:=_surface(size,true)
	var reference:=_surface(size)
	var display:FeedbackRefusingDisplay=actual.display
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(display,func():return Renderer.new(),capture.source())
	var a:int=-1862270976
	var b:int=a+1
	var cases:Array=[
		{"owners":[[a,"1"]],"draws":[[a,"1",128]],"change":[1,0,0,1]},
		{"owners":[[a,"1"]],"draws":[[a,"1",0]],"change":[1,0,1,1]},
		{"owners":[[a,"1"]],"draws":[],"change":[0,1,0,1]},
		{"owners":[[a,"1"]],"draws":[[a,"1",256]],"change":[1,0,1,1]},
		{"force":true,"change":[0,1,0,1]},
		{"force":true,"wrong_retained":true},
		{"owners":[[a,"1"],[b,"2"]],"draws":[[a,"1",27],[b,"2",64]],"change":[2,0,1,2]},
		{"owners":[[a,"1"],[b,"2"]],"draws":[[a,"1",0],[b,"2",0]],"refuse":true},
		{"owners":[[a,"1"],[b,"2"]],"draws":[[a,"1",255],[b,"2",256]],"change":[2,0,2,2]},
		{"owners":[[a,"3"],[b,"2"]],"draws":[[a,"3",256],[b,"2",1]],"change":[2,0,2,2]},
		{"owners":[[b,"2"]],"draws":[[b,"2",128]],"change":[1,0,2,1]},
		{"owners":[[a,"3"],[b,"2"]],"draws":[],"stale":true},
		{"owners":[[a,"4"],[b,"2"]],"draws":[[a,"4",256],[b,"2",27]],"change":[2,0,1,2]},
		{"owners":[[a,"5"],[b,"6"]],"draws":[[a,"5",256],[b,"6",128]],"resize":true,"change":[2,0,2,2]},
		{"owners":[],"draws":[],"change":[0,0,2,0]},
		{"force":true,"change":[0,0,0,0]},
	]
	var generation:=0
	var history:Dictionary={}
	var prior_plan:Dictionary={}
	var prior_rows:Array[Dictionary]=[]
	var expected_scene:=PackedByteArray()
	var good:=true
	var accepted:=0
	for row:Dictionary in cases:
		generation+=1;fixture.generation=generation
		var plan:Dictionary={}
		var next:Dictionary={}
		var expected:=PackedByteArray()
		var force:bool=row.get("force",false)
		var refusal:bool=row.get("refuse",false)
		var stale:bool=row.get("stale",false)
		var wrong_retained:bool=row.get("wrong_retained",false)
		if force:
			plan=prior_plan.duplicate(true)
			plan["frame_index"]=generation;plan["sequence"]=str(generation)
			plan["retained_scene"]=true;plan["forced"]=true
			if wrong_retained:plan.commands[0]["color"]=[1,0,0,1]
			fixture.rows.assign(prior_rows)
			next=history.duplicate(true)
			expected=expected_scene
		else:
			if row.get("resize",false):
				size=Vector2i(13,10)
				actual.viewport.size=size;reference.viewport.size=size
				display.size=Vector2(size);reference.display.size=Vector2(size)
			var roster:Array=[]
			for entry:Array in row.owners:
				roster.append({"owner":entry[0],"epoch":entry[1]})
				var old:Dictionary=history.get(entry[0],{})
				if old.get("epoch")==entry[1] and old.get("bytes",PackedByteArray()).size()==size.x*size.y*4:next[entry[0]]=old.duplicate(true)
			var base:=PackedByteArray()
			var overlay:=PackedByteArray()
			for i in size.x*size.y:
				base.append_array(PackedByteArray([(i*53+generation*17+3)%256,(i*17+generation*91)%256,(i*31+generation*57)%256,255]))
			for i in 12:
				overlay.append_array(PackedByteArray([(i*9+generation*79)%256,(i*63+generation*7)%256,(i*83+generation*19)%256,255]))
			var key_base:="img_%016x"%(0xba0000+generation*2)
			var key_overlay:="img_%016x"%(0xba0001+generation*2)
			fixture.rows.assign([{"key":key_base,"width":size.x,"height":size.y,"rgba":base}])
			if not row.draws.is_empty():fixture.rows.append({"key":key_overlay,"width":4,"height":3,"rgba":overlay})
			var commands:Array=[{"op":"clear","color":[0,0,0,1]},_legacy_draw(key_base,1,[0,0,size.x,size.y],null,256,true)]
			var prefix:=base.duplicate()
			for i in row.draws.size():
				var effect:Array=row.draws[i]
				commands.append({"op":"native_rgbx_prefix_feedback","profile":"bgi16562_rgbx_feedback","owner":effect[0],"epoch":effect[1],"alpha":effect[2]})
				var old:Dictionary=next.get(effect[0],{})
				var previous:PackedByteArray=old.get("bytes",PackedByteArray())
				if previous.is_empty():previous.resize(prefix.size())
				var p:int=(256-int(effect[2]))>>1
				for j in prefix.size():
					if j%4==3:prefix[j]=255
					else:prefix[j]=int(previous[j])+((int(prefix[j])-int(previous[j]))*p>>7)
				next[effect[0]]={"epoch":effect[1],"bytes":prefix.duplicate()}
				var origin:=Vector2i(2,1) if i==0 else Vector2i(6,4)
				commands.append(_legacy_draw(key_overlay,2,[origin.x,origin.y,4,3],null,256,true))
				prefix=_current_gradient_overlay(prefix,overlay,size,origin)
			expected=prefix
			plan={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,"logical_height":size.y,
				"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"82","commands":commands,
				"feedback_owners":roster,"retained_scene":false,"scene_sequence":str(generation),"forced":false}
		var captured:=capture.capture(fixture,{},generation)
		if not captured.ok or not Session._json_tree(plan,false):good=false;break
		var old_rid:=session.displayed_rid()
		var old_texture:Texture2D=display.texture
		if refusal:display.refuse_next=true
		if not session.submit_owned(plan,captured.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		if refusal or stale or wrong_retained:
			var error:String=rendered.get("error","")
			if rendered.ok or (refusal and ("binding could not be accepted" not in error or display.refusals!=1)) \
					or (stale and "Stale native feedback lifetime" not in error) or (wrong_retained and "Retained native feedback scene is not the accepted image" not in error) or session.displayed_rid()!=old_rid or display.texture!=old_texture \
					or session.take_capture(generation).get("ok",false) or rendered.has("scene_commit_stats"):
				push_error("Native retained history refusal changed prior scene "+str(rendered));good=false;break
			if refusal and rendered.get("submission_stats",{}).get("dispatches",-1)!=2:good=false;break
			continue
		if not rendered.ok or rendered.get("capture_status")!="pending":push_error(str(rendered));good=false;break
		var stats:Dictionary=rendered.get("submission_stats",{})
		var effects:int=0 if force else row.draws.size()
		if stats.get("image_copies",-1)!=(1 if force else effects) or stats.get("dispatches",-1)!=effects \
				or stats.get("draw_calls",-1)!=(0 if force else effects+1):
			push_error("Native feedback was not actual ordered history/copy "+str(stats));good=false;break
		for key:String in ["submits","syncs","readbacks"]:
			if stats.get(key,-1)!=0:good=false
		var change:Array=row.change
		var commit:Dictionary=rendered.get("scene_commit_stats",{})
		if commit!={"published_versions":change[0],"discarded_versions":0,"reused_versions":change[1],"retired_versions":change[2],"retained_versions":change[3]}:
			push_error("Native feedback history commit mismatch "+str(commit));good=false;break
		var read:=await _wait(session,"capture",generation)
		if not read.ok or display.surface!=null or not display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for i in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("NATIVE_PREFIX_FEEDBACK_GPU_CASE ",generation," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		if not (stage2.ok and stage3.ok):good=false;break
		history=next;expected_scene=expected;prior_plan=plan.duplicate(true)
		prior_rows.assign(fixture.rows)
		accepted+=1
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok and accepted==13 and display.refusals==1:
		print("ETHORNELL_NATIVE_PREFIX_FEEDBACK_GPU=PASS CASES=13 SCENE_REJECTION_AND_STALE_REFUSED OWNER_EPOCH_HIDDEN_RESIZE_FORCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
	return good and receipt.ok and accepted==13 and display.refusals==1


## Actual synchronous script bitmap work on the same ordinary main GPU
## owner. The explicit redraw changes only private history, then a retained
## copy observes the still-accepted prior display. A following forced
## present does not rerun either callback.
func _exercise_native_script_bitmap_work()->bool:
	var size:=Vector2i(12,9)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	const Work=preload("res://addons/urgal_core/render/urgal_native_bitmap_work.gd")
	var work:=Work.new(session,capture)
	var owner:int=-1862270976
	var excluded_owner:int=owner+1
	var key_base:="img_0000000000b90001"
	var key_overlay:="img_0000000000b90002"
	var key_work:="img_0000000000b90003"
	var base:=PackedByteArray()
	var overlay:=PackedByteArray()
	for i in size.x*size.y:
		base.append_array(PackedByteArray([(i*33+19)%256,(i*23+77)%256,(i*73+55)%256,255]))
	for i in 12:overlay.append_array(PackedByteArray([(i*31+7)%256,(i*17+239)%256,(i*13+151)%256,255]))
	var op:Dictionary={"op":"native_rgbx_prefix_feedback","profile":"bgi16562_rgbx_feedback","owner":owner,"epoch":"1","alpha":128}
	var op_excluded:Dictionary={"op":"native_rgbx_prefix_feedback","profile":"bgi16562_rgbx_feedback","owner":excluded_owner,"epoch":"2","alpha":128}
	var prior:=base.duplicate()
	for i in prior.size():
		if i%4!=3:prior[i]=prior[i]>>1
	var prior_excluded:=prior.duplicate()
	for i in prior_excluded.size():
		if i%4!=3:prior_excluded[i]=prior_excluded[i]>>1
	var prior_scene:=_current_gradient_overlay(prior_excluded,overlay,size,Vector2i(2,1))
	var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":1,"logical_width":size.x,"logical_height":size.y,
		"logical_size":[size.x,size.y],"sequence":"1","stream":"83","commands":[{"op":"clear","color":[0,0,0,1]},
			_legacy_draw(key_base,1,[0,0,size.x,size.y],null,256,true),op,op_excluded,_legacy_draw(key_overlay,2,[2,1,4,3],null,256,true)],
		"feedback_owners":[{"owner":owner,"epoch":"1"},{"owner":excluded_owner,"epoch":"2"}],"retained_scene":false,"scene_sequence":"1","forced":false}
	fixture.generation=1
	fixture.rows.assign([{"key":key_base,"width":size.x,"height":size.y,"rgba":base},{"key":key_overlay,"width":4,"height":3,"rgba":overlay}])
	var captured:=capture.capture(fixture,{},1)
	var good:bool=captured.ok and session.submit_owned(plan,captured.packet,1,true)
	var rendered:=await _wait(session,"render",1) if good else {"ok":false}
	var first:=await _wait(session,"capture",1) if rendered.ok else {"ok":false}
	good=good and first.ok and _compare(first.get("bytes",PackedByteArray()),prior_scene).ok
	var displayed:=session.displayed_rid()
	var wrapper:Texture2D=actual.display.texture
	var work_base:=base.duplicate()
	for i in work_base.size():
		if i%4!=3:work_base[i]=(int(work_base[i])+83)%256
	var next:=work_base.duplicate()
	for i in next.size():
		if i%4!=3:next[i]=int(prior[i])+((int(work_base[i])-int(prior[i]))>>1)
	var work_plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":2,"logical_width":size.x,"logical_height":size.y,
		"sequence":"1","stream":"83","commands":[{"op":"clear","color":[0,0,0,1]},
			_legacy_draw(key_work,1,[0,0,size.x,size.y],null,256,true),op.duplicate(true)],
		"feedback_owners":[{"owner":owner,"epoch":"1"},{"owner":excluded_owner,"epoch":"2"}],"retained_scene":false,"scene_sequence":"1","forced":false}
	var rows:Array=[{"key":key_work,"width":size.x,"height":size.y,"offset":0,"bytes":work_base.size()}]
	if good:
		var got:=work.execute_native_bitmap_work(2,1,2,size.x,size.y,JSON.stringify(work_plan),JSON.stringify(rows),work_base)
		good=_compare(got,next).ok and actual.display.texture==wrapper and session.displayed_rid()==displayed
	if good:
		# This reads the actual accepted prior image, including the later
		# overlay that did not enter private feedback.
		var retained:=work.execute_native_bitmap_work(1,2,2,size.x,size.y,"","[]",PackedByteArray())
		good=_compare(retained,prior_scene).ok and actual.display.texture==wrapper
	if good:
		var bad:=work_plan.duplicate(true)
		bad["feedback_owners"]=[{"owner":owner,"epoch":"3"},{"owner":excluded_owner,"epoch":"2"}] # command still claims old owner incarnation
		good=work.execute_native_bitmap_work(2,3,2,size.x,size.y,JSON.stringify(bad),JSON.stringify(rows),work_base).is_empty()
	if good:
		# Genuine forced ordinary present copies the old accepted scene.
		# Its roster must not rewind the newer explicitly updated history.
		var forced:=plan.duplicate(true)
		forced["frame_index"]=2;forced["sequence"]="2";forced["retained_scene"]=true;forced["forced"]=true
		fixture.generation=2
		captured=capture.capture(fixture,{},2)
		good=captured.ok and session.submit_owned(forced,captured.packet,2,true)
		rendered=await _wait(session,"render",2) if good else {"ok":false}
		var observed:=await _wait(session,"capture",2) if rendered.ok else {"ok":false}
		good=good and rendered.ok and rendered.get("submission_stats",{}).get("dispatches",-1)==0 and observed.ok and _compare(observed.get("bytes",PackedByteArray()),prior_scene).ok
	if good:
		# Next real normal redraw must consume the history produced by
		# explicit 90:05, not the old screen or rejected capture.
		var fresh:=work_plan.duplicate(true)
		fresh["frame_index"]=3;fresh["sequence"]="3";fresh["scene_sequence"]="3";fresh["logical_size"]=[size.x,size.y]
		fresh.commands.append(op_excluded.duplicate(true))
		fixture.generation=3;fixture.rows.assign([{"key":key_work,"width":size.x,"height":size.y,"rgba":work_base}])
		var expected:=work_base.duplicate()
		for i in expected.size():
			if i%4!=3:
				var updated:=int(next[i])+((int(work_base[i])-int(next[i]))>>1)
				# Priority-excluded owner's private bitmap has not changed
				# during the explicit work or retained scene copy.
				expected[i]=int(prior_excluded[i])+((updated-int(prior_excluded[i]))>>1)
		captured=capture.capture(fixture,{},3)
		good=captured.ok and session.submit_owned(fresh,captured.packet,3,true)
		rendered=await _wait(session,"render",3) if good else {"ok":false}
		var observed:=await _wait(session,"capture",3) if rendered.ok else {"ok":false}
		good=good and observed.ok and _compare(observed.get("bytes",PackedByteArray()),expected).ok and reference.display.present_rgba8(size,expected)
		if good:
			for i in 3:await process_frame
			await RenderingServer.frame_post_draw
			good=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data()).ok
			for stat:String in ["submits","syncs","readbacks"]:
				good=good and rendered.get("submission_stats",{}).get(stat,-1)==0
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok:
		print("ETHORNELL_NATIVE_SCRIPT_BITMAP_GPU=PASS EXPLICIT_REDRAW_HISTORY RETAINED_DISTINCT REJECTED_CAPTURE FORCE_PRESENT EXCLUDED_HISTORY_PRESERVED EXACT_NEXT_STAGE2_STAGE3 NO_CPU_DISPLAY")
	return good and receipt.ok


## Explicit current pure work has no feedback transaction or display
## binding. A retained read is possible only after an actual ordinary
## acceptance, and never recomposes from a newer source.
func _exercise_native_stateless_bitmap_work()->bool:
	var size:=Vector2i(12,9)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	const Work=preload("res://addons/urgal_core/render/urgal_native_bitmap_work.gd")
	var work:=Work.new(session,capture)
	var sources:Array[PackedByteArray]=[]
	for generation in [1,2]:
		var payload:=PackedByteArray()
		for i in size.x*size.y:
			payload.append_array(PackedByteArray([(i*33+19+generation*65)%256,(i*23+77+generation*37)%256,(i*73+55+generation*27)%256,255]))
		sources.append(payload)
	var first_pixels:=_current_gradient_reference(sources[0],size,3,true)
	var second_pixels:=_current_gradient_reference(sources[1],size,3,true)
	var good:=true
	# No accepted resident display yet: no retained image to fabricate.
	good=work.execute_native_bitmap_work(1,1,1,size.x,size.y,"","[]",PackedByteArray()).is_empty()
	for g in [1,2]:
		if not good:break
		var key:="img_%016x"%(0xbac000+g)
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":g,"logical_width":size.x,"logical_height":size.y,
			"sequence":str(g),"stream":"84","commands":[{"op":"clear","color":[0,0,0,1]},
				_legacy_draw(key,1,[0,0,size.x,size.y],null,256,true),_current_gradient_op(3,true)],
			"feedback_owners":[],"retained_scene":false,"scene_sequence":str(g),"forced":false}
		var old_rid:=session.displayed_rid()
		var old_wrapper:Texture2D=actual.display.texture
		var rows:Array=[{"key":key,"width":size.x,"height":size.y,"offset":0,"bytes":sources[g-1].size()}]
		var expected:=first_pixels if g==1 else second_pixels
		var explicit:=work.execute_native_bitmap_work(2,g*2,g,size.x,size.y,JSON.stringify(plan),JSON.stringify(rows),sources[g-1])
		good=_compare(explicit,expected).ok and session.displayed_rid()==old_rid and actual.display.texture==old_wrapper
		if g==2 and good:
			var old:=work.execute_native_bitmap_work(1,5,g,size.x,size.y,"","[]",PackedByteArray())
			good=_compare(old,first_pixels).ok and session.displayed_rid()==old_rid and actual.display.texture==old_wrapper
		if not good:break
		fixture.generation=g
		fixture.rows.assign([{"key":key,"width":size.x,"height":size.y,"rgba":sources[g-1]}])
		var captured:=capture.capture(fixture,{},g)
		plan["logical_size"]=[size.x,size.y]
		good=captured.ok and session.submit_owned(plan,captured.packet,g,true)
		var rendered:=await _wait(session,"render",g) if good else {"ok":false}
		var read:=await _wait(session,"capture",g) if rendered.ok else {"ok":false}
		good=good and rendered.ok and not rendered.has("scene_commit_stats") and read.ok \
			and _compare(read.get("bytes",PackedByteArray()),expected).ok and reference.display.present_rgba8(size,expected)
		if good:
			for stat:String in ["submits","syncs","readbacks"]:
				good=good and rendered.get("submission_stats",{}).get(stat,-1)==0
			for i in 3:await process_frame
			await RenderingServer.frame_post_draw
			good=good and _compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data()).ok
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok:
		print("ETHORNELL_NATIVE_STATELESS_BITMAP_GPU=PASS NO_PRIOR_REFUSED LIVE_DRAW RETAINED_PRIOR EXACT_STAGE2_STAGE3 NO_HISTORY_NO_CPU_DISPLAY")
	return good and receipt.ok


func _exercise_native_rain_current() -> bool:
	var value:Variant=JSON.parse_string(FileAccess.get_file_as_string("res://tests/ethornell/native_rain_source_fixture.json"))
	if not value is Dictionary or value.get("schema")!="urgal.ethornell.rain.generated-native.v1" or not value.get("cases") is Array:return false
	var cases:Array=value.cases
	if cases.size()!=62:return false
	var size:=Vector2i(12,9)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var key_a:="img_000000000000ae01"
	var key_mask:="img_000000000000ae02"
	var key_base:="img_000000000000ae03"
	var names:={}
	var generation:=0
	var good:=true
	for row:Dictionary in cases:
		if not row.get("name") is String or names.has(row.name):good=false;break
		names[row.name]=true
		var k:=int(row.index)
		# Different generated content has a different immutable source key.
		key_a="img_%016x"%(0xae0000+k*3+1)
		key_mask="img_%016x"%(0xae0000+k*3+2)
		key_base="img_%016x"%(0xae0000+k*3+3)
		var mode:=int(row.selector)
		var p:=int(row.parameter)
		var masked:bool=row.masked
		var source:=PackedByteArray()
		var base:=PackedByteArray()
		var gate:=PackedByteArray()
		for i in 45:
			source.append_array(PackedByteArray([(i*29+k*17+3)%256,(i*63+k*11+101)%256,(i*83+k*23+57)%256,[0,1,2,127,128,253,254,255][(i+k)%8]]))
		for i in 108:
			base.append_array(PackedByteArray([(i*13+k*37+17)%256,(i*57+k*3+91)%256,(i*89+k*19+43)%256,255]))
		for i in 104:gate.append_array(PackedByteArray([[0,1,255,128][(i+k)%4],0,0,255]))
		var expected:=Marshalls.base64_to_raw(String(row.expected))
		if expected.size()!=size.x*size.y*4:good=false;break
		fixture.rows.assign([{"key":key_a,"width":9,"height":5,"rgba":source},{"key":key_mask,"width":13,"height":8,"rgba":gate},
			{"key":key_base,"width":12,"height":9,"rgba":base}])
		generation+=1;fixture.generation=generation
		var captured:=capture.capture(fixture,{},generation)
		if not captured.ok:good=false;break
		var sx:=k%3
		var sy:=k%2
		var draw:=_legacy_draw(key_a,1,[1-sx,2-sy,9,5],[1,2,9-sx,5-sy],256-p,false,2,mode)
		var direct:bool=masked and mode in [0,1,0x20]
		if direct:draw.blend="legacy_rgbx_binary_argb_gate"
		elif mode in [2,3,4,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27]:draw.blend="legacy_rgbx_arithmetic"
		elif mode in [0x80,0xf0]:draw.blend="legacy_rgbx_copy_interpolation"
		elif mode in [5,0xc0,0xc1]:draw.blend="legacy_rgbx_fade"
		elif mode in [0x40,0x41,0xff]:draw.blend="legacy_rgbx_mask_channel"
		if not direct:draw["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
		if masked:
			draw["native_rgbx_mask"]={"kind":"binary_argb_gate","texture":key_mask,"texture_id":2,"revision":"1",
				"src":[2.0/13.0,1.0/8.0,9.0/13.0,5.0/8.0],"format":3,"direct":direct}
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,"logical_height":size.y,
			"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"81",
			"commands":[{"op":"clear","color":[0,0,0,1]},_legacy_draw(key_base,3,[0,0,size.x,size.y],null,256,true),draw]}
		if not session.submit_owned(plan,captured.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		if not rendered.ok or rendered.get("capture_status")!="pending":push_error(str(rendered));good=false;break
		var stats:Dictionary=rendered.get("submission_stats",{})
		for key:String in ["copies","submits","syncs","readbacks"]:
			if stats.get(key,-1)!=0:good=false
		if not good:break
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for i in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("NATIVE_RAIN_CURRENT_GPU_CASE ",row.name," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
		if not good:break
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok and names.size()==62:print("ETHORNELL_NATIVE_RAIN_CURRENT_GPU=PASS CASES=62 EXACT_SOURCE_NORMALIZED_RGBA EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
	return good and receipt.ok and names.size()==62


func _exercise_current_sprite_mask_filter() -> bool:
	var size:=Vector2i(7,5)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var source_key:="img_000000000000cd01"
	var mask_key:="img_000000000000cd02"
	var filter_key:="img_000000000000cd03"
	fixture.rows.assign([
		{"key":source_key,"width":3,"height":2,"rgba":Marshalls.base64_to_raw("3BlQyArcyP/IKPoBBVrIgDJaCv5kWjwA")},
		{"key":mask_key,"width":3,"height":2,"rgba":Marshalls.base64_to_raw("AQAA/xsAAP+AAAD//gAA/z8AAP//AAD/")},
		{"key":filter_key,"width":2,"height":3,"rgba":Marshalls.base64_to_raw("AAEAAQE47wABA38AAAAAAAIFgQAZBPCA")},
	])
	# Full current native callback reference, not GPU readback.
	var cases:Array=[
		[1,1,27,128,6,-1,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/1BjS/+CLGD/60kx/+tJMf/rSTH/60kx/+tJMf9QNxD/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,1,0,255,2,2,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/RyIn/zxmT//rSTH/60kx/+tJMf/rSTH/60kx/4lEVP88NQz/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[1,255,3,0,6,4,2,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/AAAA/wAAAP8AAAD/60kx/+tJMf/rSTH/60kx/wAAAP8AAAD/AAAA/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,0,128,255,2,5,3,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf9HIif/PGZP/+tJMf/rSTH/60kx/+tJMf/rSTH/iURU/zw1DP8="],
		[1,193,128,128,6,-1,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,2,256,128,6,2,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/61RK/+ucc//rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/razH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[1,128,0,128,2,4,2,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/AAoU/wBTQv8ABE3/60kx/+tJMf/rSTH/60kx/wAAAP8AIgD/AAAA/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,255,3,128,6,0,3,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/s7Oz/7+/v/8AAAD/60kx/+tJMf/rSTH/60kx/wAAAP+/v7//AAAA/+tJMf/rSTH/60kx/+tJMf8="],
	]
	var good:=true
	for i in cases.size():
		var row:Array=cases[i]
		var generation:=i+1
		fixture.generation=generation
		var mode:=int(row[1])
		var p:=int(row[2])
		var draw:=_legacy_draw(source_key,1,[int(row[5]),int(row[6]),3,2],null,256-p,false,2,mode)
		if mode==2:draw.blend="legacy_rgbx_arithmetic"
		elif mode==0xc1:draw.blend="legacy_rgbx_fade"
		elif mode==0x80:draw.blend="legacy_rgbx_copy_interpolation"
		elif mode==0xff:draw.blend="legacy_rgbx_mask_channel"
		draw["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
		draw["native_rgbx_mask"]={"kind":"sprite","texture":mask_key,"texture_id":2,"revision":"1","src":[0,0,1,1],
			"format":3,"source_format":int(row[0]),"threshold":int(row[3]),"shift":int(row[4]),"direct":false,
			"color_filters":{"texture":filter_key,"texture_id":3,"revision":"1","count":3}}
		var expected:=Marshalls.base64_to_raw(row[7])
		var packet:=capture.capture(fixture,{},generation)
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,
			"logical_height":size.y,"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"71",
			"commands":[{"op":"clear","color":[235.0/255.0,73.0/255.0,49.0/255.0,1.0]},draw]}
		if not packet.ok or not session.submit_owned(plan,packet.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		var stats:Dictionary=rendered.get("submission_stats",{})
		if not rendered.ok or stats.get("dispatches",-1)!=(0 if mode==0xc1 else 1) or stats.get("draw_lists",-1)!=1:good=false;break
		for metric:String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0:good=false
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for j in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("CURRENT_SPRITE_MASK_FILTER_GPU_CASE ",i," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok and cases.size()==8:print("ETHORNELL_NATIVE_MASK_CURRENT_FILTER_GPU=PASS CASES=8 EXACT_SOURCE_FORMAT2_TEMP_FILTER_RAW_STAGE2_STAGE3_NO_CPU_FRAME")
	return good and receipt.ok and cases.size()==8


func _exercise_current_sprite_vector() -> bool:
	var size:=Vector2i(7,5)
	var actual:=_surface(size)
	var reference:=_surface(size)
	var capture:=Capture.new()
	var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var source_key:="img_000000000000ce01"
	var map_key:="img_000000000000ce02"
	var waves_key:="img_000000000000ce03"
	fixture.rows.assign([
		{"key":source_key,"width":3,"height":2,"rgba":Marshalls.base64_to_raw("3BlQ/grcyADIKPr/BVrIATJaCn9kWjz+")},
		{"key":map_key,"width":12,"height":1,"rgba":Marshalls.base64_to_raw("/38AAAAAAAD/fwAAAAAAAACAAAABAAAAAAD/fwIAAAD/f/9/AwAAAAAAAIABAAAA")},
		{"key":waves_key,"width":4,"height":1,"rgba":Marshalls.base64_to_raw("AAAAAAEAAAD9/wAABwAAAA==")},
	])
	var cases:Array=[
		[1,0,true,-1,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/wrcyP9pguH/60kx/+tJMf/rSTH/60kx/+tJMf8AAAD/lkGb/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,0,true,1,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/cGVD/60kx/6tlh//rSTH/60kx/+tJMf/rSTH/rSos/+tJMf+WQZv/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,0,false,-1,1,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf+rZYf/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/lkGb/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[1,128,false,4,2,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/4zFA/3qSfP+qZYn/60kx/+tJMf/rSTH/60kx/6wqLP91JBj/wEVm/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,27,false,4,2,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/3R5M/+tJMf+yYX7/60kx/+tJMf/rSTH/60kx/7QuLf/rSTH/n0GO/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
		[2,255,true,5,3,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],
	]
	var good:=true
	for i in cases.size():
		var row:Array=cases[i]
		var generation:=i+1
		fixture.generation=generation
		var format:=int(row[0])
		var draw:=_legacy_draw(source_key,1,[int(row[3]),int(row[4]),3,2],null,256-int(row[1]),false,format,1)
		if format==2:draw["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
		draw["native_rgbx_vector_sample"]={"kind":"vector_q16_q4","clip_xy":bool(row[2]),"wave_count":4,
			"map":{"texture":map_key,"texture_id":2,"revision":"1"},"waves":{"texture":waves_key,"texture_id":3,"revision":"1"}}
		var expected:=Marshalls.base64_to_raw(row[5])
		var packet:=capture.capture(fixture,{},generation)
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,
			"logical_height":size.y,"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"72",
			"commands":[{"op":"clear","color":[235.0/255.0,73.0/255.0,49.0/255.0,1.0]},draw]}
		if not packet.ok or not session.submit_owned(plan,packet.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation)
		var stats:Dictionary=rendered.get("submission_stats",{})
		if not rendered.ok or stats.get("dispatches",-1)!=1 or stats.get("draw_lists",-1)!=1:good=false;break
		for metric:String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0:good=false
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for j in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("CURRENT_SPRITE_VECTOR_GPU_CASE ",i," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
	var closed:=session.begin_close()
	var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok and cases.size()==6:print("ETHORNELL_NATIVE_SPRITE_VECTOR_CURRENT_GPU=PASS CASES=6 EXACT_SAME_FORMAT_Q4_RAW1_CURRENT_ALPHA_STAGE2_STAGE3_NO_CPU_FRAME")
	return good and receipt.ok and cases.size()==6


func _exercise_current_plain_aux_mask() -> bool:
	var size:=Vector2i(7,5)
	var actual:=_surface(size);var reference:=_surface(size)
	var capture:=Capture.new();var fixture:=FixtureHost.new()
	var session:=Session.new(actual.display,func():return Renderer.new(),capture.source())
	var source_key:="img_000000000000cf01";var mask_key:="img_000000000000cf02";var filter_key:="img_000000000000cf03"
	fixture.rows.assign([
		{"key":source_key,"width":3,"height":2,"rgba":Marshalls.base64_to_raw("3BlQ/grcyADIKPr/BVrIATJaCn9kWjz+")},
		{"key":mask_key,"width":2,"height":2,"rgba":Marshalls.base64_to_raw("ABHm/38IYwH+TQmA/2MW/g==")},
		{"key":filter_key,"width":2,"height":3,"rgba":Marshalls.base64_to_raw("AAN/AAAAAAABAQABATjvAAIFgQAZBPCA")},
	])
	# Actual original current 40BD20/417310/42FA60/40B6B0 full generated reference.
	var cases:Array=[[1,3,1,0,0,0,2,2,false,"60kx/3yRe//IKPr/60kx/+tJMf/rSTH/60kx/whZxf8yWgr/ZFo8/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],[2,2,1,27,1,0,1,2,true,"60kx/+tJMf/rSTH/XDRc/+tJMf/rSTH/60kx/+tJMf/rSTH/qSkb/5MlHf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],[1,2,255,3,0,1,2,1,false,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/39/f//9/f3//////+tJMf/rSTH/60kx/+tJMf/////////////////rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],[2,3,0,0,1,1,1,1,true,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf9ZNyL/60kx/0kxYf/rSTH/60kx/+tJMf/rSTH/60kx/6EmGP+HIBr/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],[2,3,193,128,0,0,2,2,true,"60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="],[1,2,2,256,1,0,1,2,false,"60kx/+tJMf/0//f//3D//+tJMf/rSTH/60kx/+tJMf/vofX//6I6//+ibP/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf/rSTH/60kx/+tJMf8="]]
	var good:=true
	for i in cases.size():
		var row:Array=cases[i];var generation:=i+1;fixture.generation=generation
		var mode:=int(row[2]);var p:=int(row[3]);var x:=int(row[4]);var y:=int(row[5])
		var draw:=_legacy_draw(source_key,1,[x,y,3,2],null,256-p,false,2,mode)
		if mode==2:draw.blend="legacy_rgbx_arithmetic"
		elif mode==0xff:draw.blend="legacy_rgbx_mask_channel"
		elif mode==0xc1:draw.blend="legacy_rgbx_fade"
		draw["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
		draw["native_rgbx_mask"]={"kind":"plain_aux","texture":mask_key,"texture_id":2,"revision":"1",
			"src":[float(x)/2.0,float(y)/2.0,float(row[6])/2.0,float(row[7])/2.0],"format":int(row[1]),"source_format":int(row[0])}
		if row[8]:draw.native_rgbx_mask["color_filters"]={"texture":filter_key,"texture_id":3,"revision":"1","count":3}
		var expected:=Marshalls.base64_to_raw(row[9]);var packet:=capture.capture(fixture,{},generation)
		var plan:Dictionary={"schema":"urgal.render.affine.v1","frame_index":generation,"logical_width":size.x,"logical_height":size.y,
			"logical_size":[size.x,size.y],"sequence":str(generation),"stream":"73",
			"commands":[{"op":"clear","color":[235.0/255.0,73.0/255.0,49.0/255.0,1.0]},draw]}
		if not packet.ok or not session.submit_owned(plan,packet.packet,generation,true):good=false;break
		var rendered:=await _wait(session,"render",generation);var stats:Dictionary=rendered.get("submission_stats",{})
		if not rendered.ok or stats.get("dispatches",-1)!=(0 if mode==0xc1 else 1) or stats.get("draw_lists",-1)!=1:good=false;break
		for metric:String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0:good=false
		var read:=await _wait(session,"capture",generation)
		if not read.ok or actual.display.surface!=null or not actual.display.texture is Texture2DRD:good=false;break
		var stage2:=_compare(read.bytes,expected)
		if not reference.display.present_rgba8(size,expected):good=false;break
		for j in 3:await process_frame
		await RenderingServer.frame_post_draw
		var stage3:=_compare(actual.viewport.get_texture().get_image().get_data(),reference.viewport.get_texture().get_image().get_data())
		print("CURRENT_PLAIN_AUX_GPU_CASE ",i," STAGE2_UNEQUAL=",stage2.unequal," STAGE3_UNEQUAL=",stage3.unequal)
		good=good and stage2.ok and stage3.ok
	var closed:=session.begin_close();var receipt:=await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free();reference.viewport.queue_free()
	if good and receipt.ok and cases.size()==6:print("ETHORNELL_NATIVE_CURRENT_PLAIN_AUX_GPU=PASS CASES=6 EXACT_GRADED_MASK_PARTIAL_TAIL_FILTER_STAGE2_STAGE3_NO_CPU_FRAME")
	return good and receipt.ok and cases.size()==6


func _execute_matrix(directory: String, cases: Array, expected_cases: int) -> bool:
	var actual := _surface(Vector2i(64,64))
	var reference := _surface(Vector2i(64,64))
	var capture := Capture.new()
	var fixture := FixtureHost.new()
	var session := Session.new(actual.display,func(): return Renderer.new(),capture.source())
	var ok := await _exercise(directory,cases,session,capture,fixture,actual,reference,expected_cases)
	var closed := session.begin_close()
	var receipt := await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free()
	reference.viewport.queue_free()
	return ok and receipt.ok


## All native integer reference families use the same actual main-device
## comparison, but retain exact source-specific schemas, selector order and
## dispatch counts. A missing or substituted case is not valid evidence.
func _execute_native_family(directory: String, file: String, family: String, reference: String, selectors: Array[int], dispatches: Array[int]) -> bool:
	var matrix: Variant=JSON.parse_string(FileAccess.get_file_as_string(directory.path_join(file)))
	if not matrix is Dictionary or matrix.get("schema")!="ethornell.native-rgbx-"+family+"-oracle.v1" \
			or matrix.get("reference_backend")!=reference or not matrix.get("cases") is Array \
			or matrix.cases.size()!=selectors.size() or selectors.size()!=dispatches.size():
		push_error("Invalid independent native RGBX "+family+" matrix")
		return false
	for i in selectors.size():
		var case: Variant=matrix.cases[i]
		if not case is Dictionary or case.get("name")!="native-rgbx-"+family+"-%02x" % selectors[i]:
			push_error("Unexpected native RGBX "+family+" case/order")
			return false
		var counts: Variant=case.get("submission")
		if not counts is Dictionary or counts.size()!=3:
			push_error("Invalid "+family+" dispatch count reference")
			return false
		for metric: String in ["draw_lists","draw_calls","dispatches"]:
			var value: Variant=counts.get(metric)
			if not (value is int or value is float) or float(value)!=float(dispatches[i] if metric=="dispatches" else 1):
				push_error("Invalid exact "+family+" dispatch count")
				return false
	if not await _execute_matrix(directory,matrix.cases,selectors.size()):
		push_error("Actual native RGBX "+family+" exact GPU matrix failed")
		return false
	return true


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or RenderingServer.get_rendering_device() == null:
		push_error("Real Godot RenderingDevice and generated WGPU oracle required")
		quit(1); return
	var directory: String = args[0]
	var native_directory: String = args[1]
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("matrix.json")))
	if not manifest is Dictionary or manifest.get("schema") != "ethornell.host-render-plan-oracle.v1" \
			or manifest.get("reference_backend") not in ["Vulkan","Gl","Dx12","Metal","BrowserWebGpu"] \
			or not manifest.get("cases") is Array or manifest.cases.size() != 8:
		push_error("Invalid generated WGPU matrix")
		quit(1); return
	print("AFFINE_WGPU_REFERENCE_BACKEND=",manifest.reference_backend)
	var owner_check := OwnerNegative.new()
	RenderingServer.call_on_render_thread(owner_check.run)
	var deadline := Time.get_ticks_msec()+12000
	while owner_check.result() == null and Time.get_ticks_msec() < deadline:
		await process_frame
	if owner_check.result() != true:
		push_error("Affine raster borrowed a foreign or stale device/command owner")
		quit(1); return
	print("AFFINE_EXECUTOR_OWNER=PASS FOREIGN_BATCH_REFUSED INACTIVE_BATCH_REFUSED EXPIRED_CACHE_BORROW_REFUSED")
	if not await _execute_matrix(directory,manifest.cases,8):
		push_error("Independent actual affine GPU matrix failed"); quit(1); return
	print("ETHORNELL_AFFINE_WGPU_GODOT=PASS CASES=8 STAGE2_EXACT STAGE3_EXACT NO_CPU_FRAME UNKNOWN_REFUSED SINGLE_RASTER_LIST")
	if not await _exercise_legacy_rgbx(): quit(1); return
	if not await _exercise_native_backml_odd(): quit(1); return
	if not await _exercise_native_mode6(): quit(1); return
	if not await _exercise_native_rain_current(): quit(1); return
	if not await _exercise_current_sprite_mask_filter(): quit(1); return
	if not await _exercise_current_sprite_vector(): quit(1); return
	if not await _exercise_current_plain_aux_mask(): quit(1); return
	if not await _exercise_native_prefix_gradient(): quit(1); return
	if not await _exercise_native_prefix_feedback(): quit(1); return
	if not await _exercise_native_script_bitmap_work(): quit(1); return
	if not await _exercise_native_stateless_bitmap_work(): quit(1); return
	if not await _execute_native_family(native_directory,"arithmetic_matrix.json","arithmetic","native_bitmap_blend", \
		[2,3,4,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27],[13,13,13,13,13,13,13,13,13,13,13,13,13,13]):
		quit(1);return
	print("ETHORNELL_NATIVE_RGBX_ARITHMETIC_GPU=PASS CASES=14 NATIVE_INTEGER_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
	if not await _execute_native_family(native_directory,"copy_interpolation_matrix.json","copy-interpolation","native_bitmap_blend",[0x80,0xf0],[13,11]):
		quit(1);return
	print("ETHORNELL_NATIVE_RGBX_COPY_INTERPOLATION_GPU=PASS CASES=2 NATIVE_INTEGER_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
	if not await _execute_native_family(native_directory,"fade_matrix.json","fade","native_display_router_math",[5,0xc0,0xc1],[13,13,6]):
		quit(1);return
	print("ETHORNELL_NATIVE_RGBX_FADE_GPU=PASS CASES=3 NATIVE_DISPLAY_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")
	if not await _execute_native_family(native_directory,"mask_channel_matrix.json","mask-channel","native_bitmap_blend",[0x40,0x41,0xff],[13,13,18]):
		quit(1);return
	print("ETHORNELL_NATIVE_RGBX_MASK_CHANNEL_GPU=PASS CASES=3 NATIVE_INTEGER_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")

	if not await _execute_native_family(native_directory,"masked_matrix.json","masked","native_mask_display_math",[0,1,2,3],[2,2,2,2]):
		quit(1);return
	print("ETHORNELL_NATIVE_RGBX_MASKED_GPU=PASS CASES=4 NATIVE_Q7_Q8_Q12_REFERENCE EXACT_STAGE2 EXACT_STAGE3 NO_CPU_FRAME")

	quit(0)
