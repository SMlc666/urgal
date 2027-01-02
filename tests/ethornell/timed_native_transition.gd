extends SceneTree

## Real authored BGI Graph90 native fade/release, normal builtin launcher.
## No duplicate renderer or VM. CPU and resident comparisons use the same
## actual fixed-time script and independent analytic full-frame RGBA.
const Retirement := preload("res://tests/fixture_audio_retirement.gd")
const SIZE := Vector2i(800,600)
const DIRTY_TICKS := [1,3,4,5,6,7,8,9,10,12]
const FRAME_BYTES := 800*600*4

var _cpu_frames := 0
var _cpu_bytes := PackedByteArray()
var _reason := ""
var _first := 0


func _initialize() -> void:
	call_deferred("_run")


func _deadline() -> void:
	printerr("[FAIL] Timed native fixture exceeded its verification bound")
	quit(1)


func _submitted(_sequence: int,_timestamp: int,image: Image) -> void:
	_cpu_frames += 1
	_cpu_bytes = image.get_data() if image.get_size() == SIZE else PackedByteArray()


static func _expected(tick: int) -> PackedByteArray:
	var green := 25*(tick-2) if tick>=3 and tick<=10 else 0
	var image := Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(200-green,green,0))
	return image.get_data()


func _fail(tick: int,reason: String) -> bool:
	_first = tick
	_reason = reason
	return false


func _resident_bytes(launcher: UrgalLauncher,engine: UrgalEthornellEngine,generation: int) -> PackedByteArray:
	var deadline := Time.get_ticks_msec()+12000
	while Time.get_ticks_msec()<deadline:
		if launcher.active_engine!=engine:
			return PackedByteArray()
		if int(engine.get_runtime_status().resident_generation)==generation:
			# The exact accepted owner is displayed; explicit readback
			# may complete without another VM step or new submission.
			var captured := engine.take_native_frame_capture(generation)
			if not captured.is_empty():
				return captured.bytes if captured.ok and captured.generation==generation else PackedByteArray()
		else:
			launcher._process(0.0)
		await process_frame
	return PackedByteArray()


func _exercise(launcher: UrgalLauncher,engine: UrgalEthornellEngine,hardware: bool,reference_dir: String) -> bool:
	engine.framebuffer.canvas_submitted.connect(_submitted)
	var accepted := 0
	for tick in range(1,14):
		if launcher.active_engine!=engine:
			return _fail(tick,"ordinary native owner retired early")
		var dirty: bool = tick in DIRTY_TICKS
		var old_cpu := _cpu_frames
		if hardware and dirty and not engine.request_native_frame_capture():
			return _fail(tick,"exact resident capture request refused")
		launcher._process(0.016)
		if tick==13:
			if launcher.active_engine!=null or not (engine.last_step_flags & engine.QUIT_REQUESTED):
				return _fail(tick,"authored VM did not quit at the exact tick")
			continue
		if launcher.active_engine!=engine:
			return _fail(tick,"native host stopped: "+engine.last_error)
		if engine.virtual_clock_ms!=tick*16 or int(engine.core_host.call("get_frame_index"))!=tick:
			return _fail(tick,"extra or missing native VM step")
		if bool(engine.last_step_flags & (engine.IR_DIRTY if hardware else engine.FRAME_DIRTY)) != dirty:
			return _fail(tick,"dirty/quiet lifecycle differs")
		if hardware and (engine.last_step_flags & engine.FRAME_DIRTY):
			return _fail(tick,"hardware fell back to CPU frame")
		if not dirty:
			if _cpu_frames!=old_cpu or (hardware and int(engine.get_runtime_status().resident_generation)!=accepted):
				return _fail(tick,"quiet iteration produced an extra frame")
			continue
		var pixels: PackedByteArray
		if hardware:
			pixels=await _resident_bytes(launcher,engine,tick)
			if launcher.active_engine!=engine or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD:
				return _fail(tick,"real main-device texture not owned")
			if _cpu_frames!=0 or int(engine.core_host.call("get_frame_index"))!=tick or engine.virtual_clock_ms!=tick*16:
				return _fail(tick,"observer advanced VM or submitted CPU image")
			var stats: Dictionary=engine.get_runtime_status().resident_submission_stats
			if stats.get("draw_lists")!=1 or stats.get("draw_calls",0)<=0:
				return _fail(tick,"actual shared ordered raster list missing")
			if stats.get("dispatches")!=(1 if tick>=3 and tick<=10 else 0):
				return _fail(tick,"native F0 timed frame missing exact integer dispatch")
		else:
			if _cpu_frames!=old_cpu+1:
				return _fail(tick,"actual CPU canvas was not submitted exactly once")
			pixels=_cpu_bytes
		var expected := _expected(tick)
		if pixels.size()!=FRAME_BYTES or pixels!=expected:
			return _fail(tick,"actual full RGBA differs from the authored analytic frame")
		if not reference_dir.is_empty():
			var reference := FileAccess.get_file_as_bytes(reference_dir.path_join("frame-%d.rgba"%tick))
			if reference.size()!=FRAME_BYTES or reference!=pixels:
				return _fail(tick,"independent WGPU full RGBA differs")
		accepted=tick
	return true


## Independent authored RGBX startup fixture: red RGBX background, green
## clipped RGB Sprite; two ordinary ARGB bitmap blits at a native clock's
## exact 27..43/256 coverage, then a direct mode-1 128..200 two-source mix.
## Compare full resident RGBA, never the CPU compatibility renderer.
func _rgbx_plain(pixels: PackedByteArray, rect: Rect2i, coverage: int) -> void:
	var clip := rect.intersection(Rect2i(Vector2i.ZERO,SIZE))
	var weight := (100*coverage)>>8 # authored source alpha=200 -> alpha>>1
	for y in range(clip.position.y,clip.end.y):
		for x in range(clip.position.x,clip.end.x):
			var i := (y*SIZE.x+x)*4
			var blue := 200
			pixels[i] = int(pixels[i])+floori(-float(int(pixels[i])*weight)/128.0)
			pixels[i+1] = int(pixels[i+1])+floori(-float(int(pixels[i+1])*weight)/128.0)
			pixels[i+2] = int(pixels[i+2])+floori(float((blue-int(pixels[i+2]))*weight)/128.0)


func _rgbx_expected(tick: int) -> PackedByteArray:
	var image := Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(200,0,0))
	if tick>=2 and tick<=13: image.fill_rect(Rect2i(0,10,60,70),Color8(0,200,0))
	var pixels := image.get_data()
	if tick==2:
		# Actual plain native 0x80 is copy, not the former portable
		# source-over prefix. ARGB2->RGBX1 copies seven-bit premultiplied
		# blue=200*(200>>1)>>7=156 and leaves display alpha opaque.
		for y in range(40,100):
			for x in range(30,110):
				var i := (y*SIZE.x+x)*4
				pixels[i]=0
				pixels[i+1]=0
				pixels[i+2]=156
	elif tick>=3 and tick<=7:
		_rgbx_plain(pixels,Rect2i(760,550,80,60),27+4*(tick-3))
		_rgbx_plain(pixels,Rect2i(745,540,40,22),27)
	elif tick>=9 and tick<=13:
		# Authored A=[0,0,200,200], B=[200,200,0,128]; direct native
		# premultiply first, then signed floor mix, then RGBX background.
		var mix := 128+18*(tick-9)
		var alpha := 200+floori(float(-72*mix)/256.0)
		var red := floori(float(100*mix)/256.0)
		var blue := 156+floori(float(-156*mix)/256.0)
		for y in range(550,600):
			for x in range(760,800):
				var i := (y*SIZE.x+x)*4
				pixels[i]=floori(float(200*(256-alpha))/256.0)+red
				pixels[i+1]=red
				pixels[i+2]=blue
		_rgbx_plain(pixels,Rect2i(745,540,40,22),27)
	return pixels


## Independent analytic BackB fixture values; each phase fills the whole
## display from authored sources. These bytes are calculated from copy/Q7
## and fade router math, not sampled from the tested native plan or GPU.
static func _backb_expected(tick: int) -> PackedByteArray:
	# phase1 mixed 2->1 secondary premultiplies [20,110,40] by 64/128,
	# then raw F0 interpolates from [190,11,80] with floor(27/2)/128.
	# phase2 reverses formats; F0 must ignore source alpha. Black C0
	# first fades 200 by 229/256 then composites with 100/128; white
	# C1 uses one combined-sum floor; mismatched C1 is a true no-op.
	var colors: Array[Color] = [Color8(171,15,73),Color8(179,20,1),Color8(139,0,0),Color8(196,36,98),
		Color8(0,0,0),Color8(0,0,0),Color8(0,200,10),Color8(190,11,80)]
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(colors[(tick-1)>>1])
	return image.get_data()


## Direct BackF unmasked comes through the native clipped bitmap router.
## Compute independent uniform-region colors and explicit clip intersections;
## no portable compositor, native source snapshot pixels or GPU is an oracle.
static func _backf_color(id: int) -> Vector4i:
	match id:
		11: return Vector4i(190,11,80,0)
		12: return Vector4i(20,110,40,128)
		13: return Vector4i(200,0,0,200)
	return Vector4i(0,200,10,0)


static func _backf_copy(id: int) -> Vector3i:
	var source:=_backf_color(id)
	var rgb:=Vector3i(source.x,source.y,source.z)
	if id==12 or id==13:
		for lane in 3: rgb[lane]=(rgb[lane]*(source.w>>1))>>7
	return rgb


static func _backf_primary(id: int,destination: Vector3i,p: int) -> Vector3i:
	var source:=_backf_color(id)
	var result:=destination
	if id==11 or id==14:
		for lane in 3: result[lane]=source[lane]+(((destination[lane]-source[lane])*(p>>1))>>7)
	else:
		# Authored partial alpha values 128/200 are below the native
		# >=254 pair/odd-tail unparameterized copy threshold.
		var weight:=((source.w>>1)*(256-p))>>8
		for lane in 3: result[lane]=destination[lane]+(((source[lane]-destination[lane])*weight)>>7)
	return result


static func _backf_expected(tick: int) -> PackedByteArray:
	# primary, secondary, native p, primary origin x/y, secondary origin x/y
	var phases: Array[Array]=[[11,12,27,1,0,0,1],[13,14,27,0,1,1,0],
		[11,14,1,2,0,0,0],[13,12,0,0,0,0,0],
		[11,12,256,0,0,1,1],[13,14,256,0,0,0,0],
		[11,11,128,1,0,0,1],[13,13,128,0,1,1,0]]
	var phase: Array=phases[(tick-1)>>1]
	var bounds:=Rect2i(Vector2i.ZERO,SIZE)
	var primary:=Rect2i(Vector2i(-int(phase[3]),-int(phase[4])),SIZE).intersection(bounds)
	var secondary:=Rect2i(Vector2i(-int(phase[5]),-int(phase[6])),SIZE).intersection(bounds)
	var second:=_backf_copy(int(phase[1]))
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(0,0,0))
	image.fill_rect(secondary,Color8(second.x,second.y,second.z))
	if int(phase[2])<256:
		var uncovered:=_backf_primary(int(phase[0]),Vector3i.ZERO,int(phase[2]))
		var overlap:=_backf_primary(int(phase[0]),second,int(phase[2]))
		image.fill_rect(primary,Color8(uncovered.x,uncovered.y,uncovered.z))
		image.fill_rect(primary.intersection(secondary),Color8(overlap.x,overlap.y,overlap.z))
	return image.get_data()


## Exact unmasked sentinel: conditional solid only if the current
## primary does not cover the global screen, then the native color router.
static func _backf_sentinel_expected(tick: int) -> PackedByteArray:
	var phases: Array[Array]=[[11,0x7001,1,0,0],[13,0x7001,27,0,0],[13,0x7001,27,1,0],[13,0x7000,27,0,0],
		[11,0x7000,256,1,0],[11,0x7001,128,1,0],[13,-1,0,0,0],[11,0x7fff,128,0,1]]
	var phase: Array=phases[(tick-1)>>1]
	var id:=int(phase[0]);var sentinel:=int(phase[1]);var p:=int(phase[2])
	var offset:=Vector2i(int(phase[3]),int(phase[4]))
	var fill:=sentinel in [0x7000,0x7001] and offset!=Vector2i.ZERO
	var base:=Vector3i(255,255,255) if fill and sentinel==0x7001 else Vector3i.ZERO
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(base.x,base.y,base.z))
	var source:=_backf_color(id)
	var argb:=id==12 or id==13
	if sentinel==0x7001 and argb: return image.get_data() # true format mismatch no-op
	var result:=Vector3i(source.x,source.y,source.z)
	if sentinel==0x7001:
		for lane in 3: result[lane]=(source[lane]*(256-p)+255*p)>>8
	elif p==0:
		result=_backf_copy(id)
	else:
		for lane in 3:
			var faded: int=(source[lane]*(256-p))>>8
			result[lane]=base[lane]+(((faded-base[lane])*(source.w>>1))>>7) if argb else faded
	var primary:=Rect2i(-offset,SIZE).intersection(Rect2i(Vector2i.ZERO,SIZE))
	image.fill_rect(primary,Color8(result.x,result.y,result.z))
	return image.get_data()


# Independent native SSE display coefficients. No renderer-generated alpha
# image is used as an expected reference. The active LUT's Q12 factor is
# applied to RGB only; native format-3 is the red byte of decoded storage.
static func _masked_coefficient(m: int,q: int,p: int,c: int) -> int:
	if q<8:
		var value:=256-p*((1<<q)+1)+(m<<q)
		if value<=0: return 0
		var k:=mini(value,256)>>1
		return (k*(256-c))>>3 if c!=0 else k*32
	var value:=256-2*p+m
	if value<=0: return 0
	if value>=256 and c==0: return 4096
	var index:=float(mini(value,256))
	var lobes:=float(2*(q&7)+1)
	var scale:=lobes/256.0
	var interval:=256.0/lobes
	var lobe:=int(index*scale)
	var remainder:=index-float(lobe)*interval
	var triangle:=interval-remainder if lobe&1 else remainder
	return int(triangle*256.0*float(c)*scale)>>4 if c!=0 else int(triangle*256.0*scale)*16


static func _backf_masked_expected(tick: int) -> PackedByteArray:
	var phases := [[11,12,128,1,0,0,1,0,86,0], [11,14,128,-1,-1,0,0,9,86,0],
		[11,0x7001,128,0,0,0,0,9,86,128], [11,0x7000,27,-2,0,0,0,2,193,229],
		[13,14,128,0,0,0,0,15,144,0], [13,0x7001,0,0,0,0,0,0,255,0],
		[11,12,255,0,0,0,0,0,0,0], [11,0x7000,0,0,0,0,0,15,255,256]]
	var phase: Array=phases[(tick-1)>>1]
	var id:=int(phase[0]);var second:=int(phase[1]);var p:=int(phase[2])
	var primary_offset:=Vector2i(int(phase[3]),int(phase[4]))
	var secondary_offset:=Vector2i(int(phase[5]),int(phase[6]))
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	var fill:=Vector3i(255,255,255) if second==0x7001 else Vector3i.ZERO
	image.fill(Color8(fill.x,fill.y,fill.z))
	if second<0x7000:
		var value:=_backf_copy(second)
		image.fill_rect(Rect2i(-secondary_offset,SIZE).intersection(Rect2i(Vector2i.ZERO,SIZE)),Color8(value.x,value.y,value.z))
	if id==13: return image.get_data() # native format mismatch is no-op, not alpha blending
	var coefficient:=_masked_coefficient(int(phase[8]),int(phase[7]),p,int(phase[9]))
	var source:=_backf_color(id)
	var rect:=Rect2i(-primary_offset,SIZE).intersection(Rect2i(Vector2i.ZERO,Vector2i(5,3)))
	for y in range(rect.position.y,rect.end.y):
		for x in range(rect.position.x,rect.end.x):
			var d:=image.get_pixel(x,y)
			var value:=Vector3i(d.r8,d.g8,d.b8)
			for lane in 3: value[lane]+=((source[lane]-value[lane])*coefficient)>>12
			image.set_pixel(x,y,Color8(value.x,value.y,value.z))
	return image.get_data()


static func _backn_expected(phase: int,current: bool=false) -> PackedByteArray:
	# Literal raw128 copies RGBX, premultiplies ARGB by Q7, and does
	# not blend with the preceding green sprite. Stale/inactive clear
	# it, whereas format3 and draw-disabled correctly leave it visible.
	var colors := [Color8(200,0,0),Color8(0,0,100),Color8(0,200,0),Color8(0,0,0),
		Color8(50,0,0),Color8(0,0,0),Color8(0,200,0),Color8(200,0,0)]
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	if current and phase in [1,4]:
		# Original current raw80 uses the saturated global Q7 LUT; the
		# selected 5x3 bitmap only covers its own extent, not the green
		# neighboring lower-priority plane. Stale/rebind is tested separately.
		image.fill(Color8(0,200,0))
		var alpha:Array[int]=[254,127,255,1,0]
		for i in 15:
			var source:=Vector3i(17*i+1,200-7*i,3+11*i) if phase==1 else Vector3i(200,0,0)
			var a:int=alpha[i%5] if phase==1 else 254
			var weight:int=128 if a>=254 else a>>1
			image.set_pixel(i%5,floori(float(i)/5),Color8((source.x*weight)>>7,(source.y*weight)>>7,(source.z*weight)>>7))
	else:image.fill(colors[phase])
	return image.get_data()


# Independent exact oracle for the authored mode3 phases. Only the small
# generated Sprite rectangle is composed; untouched backdrop remains exact.
func _sprite_mask_expected(phase:int)->PackedByteArray:
	var phases: Array=[[0,27,1,27],[7,128,0,128],[31,0,0x20,0],[15,1,0x80,0],[31,0,0x80,0],[6,255,0x80,0],[0,256,0x80,0],[6,0,0xff,0],[31,1,0xff,0],[6,128,0xff,3],[6,128,2,256]]
	var q: Array=phases[phase%11]
	var sf:=1 if phase<11 else 2
	var source: Array=[[220,25,80,200],[10,220,200,255],[200,40,250,1],[5,90,200,128],[50,90,10,254],[100,90,60,0]]
	var mask: Array=[1,27,128,254,63,255]
	var bg: Array=[30,180,90]
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(30,180,90))
	for y in range(2):
		for x in range(2):
			var i:=y*3+x+1
			var rgb: Array[int]=[0,0,0]
			var pixel: Array=source[i]
			var threshold:=int(q[1])
			var shift:=int(q[0])
			if threshold>=256:
				for channel in range(3):
					rgb[channel]=int(pixel[channel]) if sf==1 else (int(pixel[channel])*(int(pixel[3])>>1))>>7
			elif int(q[2]) in [0,1,0x20]:
				# Explicit native signed DWORD wrap, not float opacity.
				var raw: int=(((threshold<<(shift&31))+threshold-(int(mask[i])<<(shift&31)))&0xffffffff)
				if raw>=0x80000000: raw-=0x100000000
				var cover:=clampi(raw,0,256)
				var k:=cover>>1 if sf==1 else (int(pixel[3])*cover)>>9
				var weight: int=(k*(256-int(q[3])))>>3
				for channel in range(3):
					rgb[channel]=int(bg[channel])+(((int(pixel[channel])-int(bg[channel]))*weight)>>12)
			else:
				shift=mini(shift,6)
				var cover:=clampi((threshold<<shift)+threshold-(int(mask[i])<<shift),0,255)
				var alpha:=cover if sf==1 else (int(pixel[3])*cover)>>8
				if int(q[2])==0xff:
					rgb.assign([0,0,0 if threshold==0 else int(pixel[2])] if int(q[3])==0 else [alpha,alpha,alpha])
				elif int(q[2])==2:
					for channel in range(3):
						rgb[channel]=mini(255,int(bg[channel])+((int(pixel[channel])*(alpha>>1))>>7))
				else:
					for channel in range(3):
						rgb[channel]=(int(pixel[channel])*(alpha>>1))>>7
			image.set_pixel(x,y,Color8(rgb[0],rgb[1],rgb[2]))
	return image.get_data()


# Independent full frame for the real mode4 vector program. The generated
# source is 5x3; the native descriptor begins one pixel left of the canvas.
func _sprite_vector_expected(phase:int)->PackedByteArray:
	var phases: Array=[[0,0,256,0],[0,1,128,1],[1,0,256,0],[2,1,128,1],[3,0,27,0],[3,1,256,1]]
	var q: Array=phases[phase%6]
	var sf:=1 if phase<6 else 2
	var source: Array=[]
	for i in range(15):source.append([17*i+1,200-7*i,3+11*i,20+13*i])
	var bg: Array=[30,180,90]
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(30,180,90))
	var sample_at:=func(x:int,y:int)->Array:
		if int(q[1])!=0 and (x<0 or x>=5 or y<0 or y>=3):return [0,0,0,0]
		var index:=y*5+x
		return source[index] if index>=0 and index<15 else [0,0,0,0]
	var lerp_q4:=func(a:int,b:int,f:int)->int:return a+(((b-a)*f)>>4)
	for y in range(3):
		for x in range(4):
			var vx:=x+1
			var axis_phase:=y if int(q[0]) in [0,3] else vx
			var wave:=int([0,6,0,-6][posmod(axis_phase-int(q[3]),4)])*int(q[2])>>8
			var shifted:=wave*32767
			var offset:=shifted>>16
			var fraction: int=(shifted>>12)&15
			var horizontal: bool=int(q[0]) in [0,2]
			var sx:=vx+offset if horizontal else vx
			var sy:=y if horizontal else y+offset
			var fx:=fraction if horizontal else 0
			var fy:=0 if horizontal else fraction
			var a: Array=sample_at.call(sx,sy)
			var b: Array=sample_at.call(sx+1,sy)
			var c: Array=sample_at.call(sx,sy+1)
			var d: Array=sample_at.call(sx+1,sy+1)
			var pixel: Array[int]=[0,0,0,0]
			for i in range(4):
				var top:int=lerp_q4.call(int(a[i]),int(b[i]),fx)
				var bottom:int=lerp_q4.call(int(c[i]),int(d[i]),fx)
				pixel[i]=lerp_q4.call(top,bottom,fy)
			var rgb: Array[int]=[0,0,0]
			for i in range(3):
				rgb[i]=pixel[i]+(((int(bg[i])-pixel[i])*64)>>7) if sf==1 else int(bg[i])+(((pixel[i]-int(bg[i]))*(pixel[3]>>2))>>7)
			image.set_pixel(x,y,Color8(rgb[0],rgb[1],rgb[2]))
	return image.get_data()


# Independent stripe-overlap integer sum for each row. It has no
# shader-style sliding segment and no dependence on captured pixels.
func _backgrd_expected(phase:int)->PackedByteArray:
	var colors: Array=[[1,200,255],[17,211,93],[90,3,241],[255,35,99],[7,150,64],[201,120,5],[111,111,199],[251,19,37]]
	var levels: Array[int]=[0,1,31,64,255,256]
	var level:=171 if phase==12 else (10 if phase==13 else levels[phase%6])
	var edge:=phase>=6
	var radius:=mini(level,255)
	@warning_ignore("integer_division")
	var reciprocal:=((131072/(2*radius+1))+2)&65535
	var row:=PackedByteArray()
	row.resize(SIZE.x*4)
	for x in SIZE.x:
		var lo:=x-radius
		var hi:=x+radius
		for channel in range(3):
			var value: int=0
			if level==0:
				value=int(colors[floori(float(x)/100.0)][channel])
			else:
				var sum:=0
				for stripe in range(colors.size()):
					var count:=maxi(0,mini(hi,(stripe+1)*100-1)-maxi(lo,stripe*100)+1)
					sum+=count*(int(colors[stripe][channel])>>1)
				if edge:
					sum+=maxi(-lo,0)*(int(colors[0][channel])>>1)
					sum+=maxi(hi-SIZE.x+1,0)*(int(colors.back()[channel])>>1)
				value=mini(255,((sum&65535)*reciprocal)>>16)
			row[x*4+channel]=value
		row[x*4+3]=255
	var expected:=PackedByteArray()
	for y in SIZE.y:expected.append_array(row)
	return expected


# Actual BackD table index chooses native RGBX copy; unselected
# replacement is quiet, stale selected/invalid/inactive clear, and
# disabled drawing preserves the previous lower ordinary Sprite.
static func _backd_expected(phase:int)->PackedByteArray:
	var colors: Array[Color]=[Color8(160,20,30),Color8(30,160,20),Color.BLACK,Color8(20,30,160),
		Color.BLACK,Color.BLACK,Color8(80,180,50),Color8(220,170,10)]
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(colors[phase])
	return image.get_data()


# Actual direct BackRPL is not the mode4 intermediate blend. The
# independently recovered source descriptor gets clipped twice, while
# the original allocation bounds each native nearest/Q4 tap.
func _backrpl_expected(phase:int)->PackedByteArray:
	var phases: Array=[[0,0,0,0,0,256,0],[0,1,1,2,1,128,1],[1,0,0,-2,1,256,0],[1,1,1,-2,-1,128,1],
		[2,0,1,7,0,27,0],[2,1,0,1,3,256,1],[3,0,0,1,-4,256,0],[3,1,1,2,1,0,1]]
	var q: Array=phases[phase]
	var source: Array=[]
	for i in range(24):source.append([(17*i+1)&255,(200-7*i)&255,(3+11*i)&255])
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color.BLACK)
	var logical:=Rect2i(0,0,6,4)
	var shifted:=logical.intersection(Rect2i(int(q[3]),int(q[4]),6,4))
	if shifted.has_area():logical=shifted
	# The second clip is the full target and preserves the smaller
	# clipped descriptor. The full 6x4 source still bounds each tap.
	var sample_at:=func(x:int,y:int)->Array:
		if int(q[1])!=0 and (x<0 or x>=6 or y<0 or y>=4):return [0,0,0]
		var index:=y*6+x
		return source[index] if index>=0 and index<24 else [0,0,0]
	var lerp_q4:=func(a:int,b:int,f:int)->int:return a+(((b-a)*f)>>4)
	# Every wave is at most +/-6; signed displacement/tap reaches
	# no farther than four pixels. Even FLAT addressing of 24
	# source pixels cannot reach outside this conservative rectangle.
	for y in range(16):
		for x in range(64):
			var axis_phase:=y if int(q[0]) in [0,3] else x
			var wave:=int([0,6,0,-6][posmod(axis_phase-int(q[6]),4)])*int(q[5])>>8
			var displacement:=wave*32767
			var horizontal: bool=int(q[0]) in [0,2]
			var qx:=displacement if horizontal else 0
			var qy:=0 if horizontal else displacement
			var sx:=logical.position.x+x+(qx>>16)
			var sy:=logical.position.y+y+(qy>>16)
			var pixel: Array[int]=[0,0,0]
			if int(q[2])==0:
				pixel.assign(sample_at.call(sx+((qx>>15)&1),sy+((qy>>15)&1)))
			else:
				var fx: int=(qx>>12)&15
				var fy: int=(qy>>12)&15
				var a: Array=sample_at.call(sx,sy)
				var b: Array=sample_at.call(sx+1,sy)
				var c: Array=sample_at.call(sx,sy+1)
				var d: Array=sample_at.call(sx+1,sy+1)
				for i in range(3):
					var t:int=lerp_q4.call(int(a[i]),int(b[i]),fx)
					var u:int=lerp_q4.call(int(c[i]),int(d[i]),fx)
					pixel[i]=lerp_q4.call(t,u,fy)
			image.set_pixel(x,y,Color8(pixel[0],pixel[1],pixel[2]))
	return image.get_data()


# The real BP has two independently owned mode1 Sprites, with the same
# primary bitmap on RGB1 phases but different secondary roles. Every
# phase compares the complete ordinary resident frame.
func _sprite_mode1_expected(phase:int)->PackedByteArray:
	var phases: Array=[[0,1,1,27,27],[0,1,0x80,0,128],[0,1,0,256,256],[0,1,0x80,27,0],[0,3,0x20,128,0],
		[0,1,0x80,128,0],[2,3,1,0,27],[0,1,0x80,255,0],[2,3,1,128,27],[0,1,0x80,256,0],
		[0,1,0xf0,27,128],[2,3,0,255,256],[2,3,0x20,256,0],[0,1,2,128,256],[0,1,0xc1,27,128],[0,1,0xff,128,0]]
	var q: Array=phases[phase]
	var raw:=int(q[2])
	var mix_value:=int(q[3])
	var p:=int(q[4])
	var direct: bool=raw in [0,1,0x20]
	var noop:=direct and (int(q[0])<2 or int(q[1])<2)
	var a: Array=[[220,25,80,200],[10,220,200,255],[200,40,250,1],[5,90,200,128],[50,90,10,254],[100,90,60,0]]
	var b: Array=[[20,200,150,0],[180,20,30,128],[90,60,10,255],[211,40,36,1],[200,10,210,200],[240,220,160,253]]
	var c: Array=[120,40,100]
	var bg: Array=[30,180,90]
	var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(30,180,90))
	for y in range(2):
		for x in range(2):
			if noop:continue
			var i:=y*3+x+1
			var rgb: Array[int]=[0,0,0]
			if not direct:
				for channel in range(3):
					var first:=int(a[i][channel])
					var cache:=first+(((int(b[i][channel])-first)*mix_value)>>8)
					match raw:
						0xf0: rgb[channel]=cache+(((int(bg[channel])-cache)*(p>>1))>>7)
						2: rgb[channel]=mini(255,int(bg[channel])+((cache*p)>>8))
						0xc1: rgb[channel]=(cache*(256-p)+255*p)>>8
						0xff: rgb[channel]=cache if channel==2 else 0
						_: rgb[channel]=cache
			else:
				var coverage:=256 if raw==0 else 256-p
				var aw: int=(int(a[i][3])*coverage)>>8
				var bw: int=(int(b[i][3])*coverage)>>8
				var alpha: int=aw+(((bw-aw)*mix_value)>>8)
				if alpha==0:continue
				for channel in range(3):
					var first: int=(int(a[i][channel])*aw)>>8
					var second: int=(int(b[i][channel])*bw)>>8
					var source: int=first+(((second-first)*mix_value)>>8)
					rgb[channel]=((int(bg[channel])*(256-alpha))>>8)+source
			image.set_pixel(x,y,Color8(rgb[0],rgb[1],rgb[2]))
		for x in range(3):
			var i:=y*3+x
			var rgb: Array[int]=[0,0,0]
			for channel in range(3):
				var first:=int(a[i][channel])
				rgb[channel]=first+(((int(c[channel])-first)*128)>>8)
			image.set_pixel(3+x,y,Color8(rgb[0],rgb[1],rgb[2]))
	return image.get_data()


func _backs_expected(phase:int)->PackedByteArray:
	var image:=Image.create_empty(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(80,180,50))
	if phase==9:return image.get_data()
	if phase in [6,8]:
		image.fill(Color.BLACK)
		return image.get_data()
	var seam:=Vector2i(321,211) if phase in [1,3,4] else (SIZE if phase in [2,7] else Vector2i.ZERO)
	var target:=Rect2i(Vector2i.ZERO,SIZE)
	for role in 4:
		var source:=0 if role==1 and phase in [3,4] else role
		var origin:=Vector2i((role%2)*SIZE.x,(role>>1)*SIZE.y)-seam
		for tile in 4:
			var rgb:=Color8((17+source*41+tile*11)&255,(211-source*29+tile*23)&255,(31+source*19+tile*37)&255)
			if source==0 and phase>=4:rgb=Color8(153,119,85)
			if source==3 and phase==7:rgb=Color8(94,23,190)
			var rect:=Rect2i(origin+Vector2i((tile%2)*400,(tile>>1)*300),Vector2i(400,300)).intersection(target)
			if rect.has_area():image.fill_rect(rect,rgb)
	return image.get_data()


# Independent source-derived two-color seven-tap gradient, followed by
# distinct initially blank private feedback at priorities 100 and 200.
# The actual explicit capture only selects <=100; retained 90:04 keeps 200.
static func _bitmap_priority_expected(tick:int,mode:int,stateless:=false)->PackedByteArray:
	var left:=[90,44,200] if stateless and tick==2 else [40,68,100]
	var right:=[18,20,125] if stateless and tick==2 else [220,15,106]
	var cycle:=[0,6,11,14,16,14,11,6,0,-6,-11,-14,-16,-14,-11,-6]
	@warning_ignore("integer_division")
	var reciprocal:int=(131072+14)/7
	var pixels:=PackedByteArray()
	var rows:Dictionary={}
	for y in SIZE.y:
		var row_class:=y if y in [0,599] else (1+y%4 if mode==2 else 1)
		if mode==1 or mode==3:row_class=0
		if rows.has(row_class):
			pixels.append_array(rows[row_class]);continue
		var row:=PackedByteArray()
		for x in SIZE.x:
			for c in 3:
				var v:=0
				if mode==1:
					var total:=0
					for q in range(x-3,x+4):
						total+=int(left[c] if q<400 else right[c])>>1
					v=mini((total*reciprocal)>>16,255)
				elif mode==0:
					var q:=x+1
					if y>0 and q<800:v=int(left[c] if q<400 else right[c])
				elif mode==2:
					var d:=32767*int(cycle[(y*4)%16])
					var q:=y*800+x+(d>>16)+((d>>15)&1)
					if q>=0 and q<800*600:v=int(left[c] if q%800<400 else right[c])
				elif x>0:
					v=int(left[c] if x-1<400 else right[c])
				var half:=v>>1
				row.append(v if stateless else (half+((v-half)>>1) if tick==2 else half>>1))
			row.append(255)
		rows[row_class]=row
		pixels.append_array(row)
	return pixels


static func _bitmap_background_expected(tick:int,family:int)->PackedByteArray:
	if family==2:return _bitmap_priority_expected(tick,1,true)
	if family==3:return _bitmap_priority_expected(tick,0,true)
	if family==4:return _bitmap_priority_expected(tick,2,true)
	var left:Array=[90,44,200] if tick==2 else [40,68,100]
	var right:Array=[18,20,125] if tick==2 else [220,15,106]
	if family==10:
		var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
		image.fill_rect(Rect2i(0,0,400,300),Color8(right[0],right[1],right[2]))
		image.fill_rect(Rect2i(400,0,400,300),Color8(64,129,240))
		image.fill_rect(Rect2i(0,300,400,300),Color8(160,128,32))
		image.fill_rect(Rect2i(400,300,400,300),Color8(29,128,66))
		return image.get_data()
	var row:=PackedByteArray()
	for x in SIZE.x:
		for c in 3:
			var value:=int(left[c] if x<400 else right[c])
			if family==5:
				# Exact independently derived native 0x10004 reciprocal
				# words; the authored source is constant across y.
				var q:=1599+65532*x
				var xx:=q>>16
				var fx:=(q>>12)&15
				var l:=int(left[c] if xx<400 else right[c])
				var r:=int(left[c] if xx+1<400 else right[c]) if xx+1<800 else 0
				value=l+(((r-l)*fx)>>4)
			elif family==6:
				var xx:=(200*65536+32768*x+32768)>>16
				value=int(left[c] if xx<400 else right[c])
			elif family==7:
				@warning_ignore("integer_division")
				var xx:int=(x/27)*27
				value=int(left[c] if xx<400 else right[c])
			elif family in [8,9]:
				var secondary:=[64,129,240]
				value+=((int(secondary[c])-value)*64)>>7
			elif family in [11,12]:
				value>>=1
			row.append(value)
		row.append(255)
	var pixels:=PackedByteArray()
	for y in SIZE.y:pixels.append_array(row)
	return pixels


func _exercise_rgbx(launcher: UrgalLauncher,engine: UrgalEthornellEngine,background: String="",reference_dir: String="") -> bool:
	engine.framebuffer.canvas_submitted.connect(_submitted)
	var background_mode:=not background.is_empty()
	var dirty_ticks := [1,2,4,6,8,10,12,14] if background in ["backn","backn-current"] else ([1,3,5,7,9,11,13,15] if background_mode else [1,2,3,4,5,6,7,9,10,11,12,13,15])
	var background_dispatches: Array[int]=[]
	background_dispatches.assign([1,2,1,1,2,1,1,1] if background in ["backn","backn-current"] else ([2,2,1,1,1,0,2,1] if background=="backf-masked" else (
		[1,0,0,1,1,1,1,1] if background=="backf-sentinel" else (
		[2,2,2,2,1,1,2,2] if background=="backf" else [2,2,1,1,0,1,1,2]))))
	var last_tick := 17 if background_mode and background not in ["backn","backn-current"] else 16
	if background=="sprite-mask":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26,28,30,32,34,36,38,40,42]
		background_dispatches.resize(22)
		background_dispatches.fill(1)
		last_tick=44
	if background=="sprite-vector":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22]
		background_dispatches.resize(12)
		background_dispatches.fill(1)
		last_tick=24
	if background=="backs":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18]
		background_dispatches.resize(10)
		background_dispatches.fill(1)
		last_tick=20
	if background in ["fixed16-filter","fixed16-argb-filter"]:
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,22,24]
		# One ordinary raster background, then one fixed16 compute.
		# Stale source retirement leaves just the raster background.
		background_dispatches.assign([1,1,1,1,1,1,1,1,1,1,1,0])
		last_tick=26
	if background=="plain-argb-filter":
		dirty_ticks=[1,2,4,6,8,12,14,16,18,20,22,24]
		background_dispatches.assign([1,1,1,1,1,1,1,1,1,0,1,1])
		last_tick=26
	if background=="particle-current":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,19,21,23,25]
		background_dispatches.assign([1,1,1,1,1,1,1,1,1,1,0,1,1])
		last_tick=27
	if background.begins_with("bitmap-background-"):
		dirty_ticks=[1,2]
		var family:=int(background.trim_prefix("bitmap-background-"))
		background_dispatches.assign([2 if family in [8,9] else (1 if family in [11,12] or (family>=2 and family<=7) else 0),0])
		last_tick=3
	if background=="bitmap-retained":
		dirty_ticks=[1,2]
		background_dispatches.assign([0,0])
		last_tick=3
	if background=="bitmap-work" or background.begins_with("bitmap-priority-") or background.begins_with("bitmap-stateless-"):
		dirty_ticks=[1,2,3]
		background_dispatches.assign([3 if background.begins_with("bitmap-priority-") else 1,0,0])
		last_tick=4
	if background=="rain-owned":
		dirty_ticks=[1,2,3,4,5,6,7,8]
		background_dispatches.assign([1,1,1,1,1,0,1,0])
		last_tick=9
	if background in ["plain-current-selectors","transformed-current-selectors"]:
		dirty_ticks=[1]
		for i in range(2,52,2):dirty_ticks.append(i)
		background_dispatches.resize(28);background_dispatches.fill(1)
		for phase in [22,25,26,27]:background_dispatches[phase]=0
		last_tick=56
	if background=="mode1-argb-cache":
		dirty_ticks=[1]
		for i in range(1,27):dirty_ticks.append(i*2)
		background_dispatches.resize(27);background_dispatches.fill(2)
		background_dispatches[19]=1 # Current raw C1 format2→RGBX is a true no-op.
		last_tick=54
	if background=="mode5-fractional-identity":
		dirty_ticks=[1,2,4,6,8,10]
		background_dispatches.assign([1,0,1,1,1,1])
		last_tick=12
	if background in ["mode1-filter","mode5-identity"]:
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26,30,32]
		background_dispatches.assign([2,2,2,2,2,2,2,2,2,2,1,2,2,2,2,1])
		last_tick=34
	if background=="mode5-dual-filter":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20]
		background_dispatches.assign([1,1,1,0,1,1,1,1,1,1,1]);last_tick=22
	if background in ["mode6-dual-filter","mode6-dual-mip-filter"]:
		last_tick=24 if background=="mode6-dual-filter" else 30
		dirty_ticks=[1]
		for i in range(2,last_tick,2):dirty_ticks.append(i)
		background_dispatches.resize(dirty_ticks.size());background_dispatches.fill(3);background_dispatches[-1]=1
	if background=="current-back-pair":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,19,21,23,25]
		background_dispatches.assign([2,2,1,0,2,1,2,2,2,2,0,1,1]);last_tick=27
	if background=="current-back-masked-pair":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,19,21,23]
		background_dispatches.assign([2,2,1,1,1,0,2,2,1,1,1,2]);last_tick=25
	if background=="current-plain-aux":
		dirty_ticks=[1]
		for i in range(2,116,2):dirty_ticks.append(i)
		# Replace the default eight background phases, never append to them.
		background_dispatches.clear()
		for tick:int in dirty_ticks:background_dispatches.append(0 if tick in [44,94,106,110] else 1)
		if background_dispatches.size()!=dirty_ticks.size():return _fail(0,"Current plain auxiliary dispatch oracle phase count differs")
		last_tick=116
	if background=="sprite-vector-current":
		dirty_ticks=[1,4,6,8,10,12,14,16,18,20,22,24,26,28]
		background_dispatches.resize(14);background_dispatches.fill(1)
		last_tick=32
	if background=="sprite-mask-current-filter":
		dirty_ticks=[1]
		for i in range(2,108,2):dirty_ticks.append(i)
		background_dispatches.resize(54);background_dispatches.fill(1)
		background_dispatches[22]=0;background_dispatches[47]=0 # format2 C1 exact no-op.
		last_tick=108
	if background=="mode6-current-selectors":
		dirty_ticks=[1]
		for i in range(2,100,2):dirty_ticks.append(i)
		background_dispatches.resize(50);background_dispatches.fill(3)
		background_dispatches[47]=1 # Current format2 C1 is a true raw no-op.
		last_tick=100
	if background=="mode6-filter":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,26,28,30]
		background_dispatches.assign([3,3,3,3,3,3,3,3,3,3,3,3,3,3,1])
		last_tick=32
	if background in ["mode6-dual-mip","mode6-argb-dual-mip"]:
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26,28]
		background_dispatches.assign([3,3,3,3,3,3,3,3,3,3,3,3,3,3,1])
		last_tick=30
	if background in ["mode6-dual","mode6-argb-dual"]:
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22]
		background_dispatches.assign([3,3,3,3,3,3,3,3,3,3,3,1])
		last_tick=24
	if background=="mode6-deform":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24]
		background_dispatches.assign([3,3,3,3,3,3,3,3,3,3,3,3,1])
		last_tick=26
	if background=="mode6-native":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26]
		background_dispatches.assign([3,3,3,3,3,3,3,3,3,3,3,3,3,1])
		last_tick=28
	if background=="backml-version":
		dirty_ticks=[1]
		for i in range(1,35):dirty_ticks.append(2*i)
		background_dispatches.clear()
		for i in 35:background_dispatches.append(2 if i in [1,5,22,27] else (1 if i>=30 else 3))
		last_tick=70
	if background=="backml-argb":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,19,21,23,25]
		background_dispatches.assign([2,2,2,2,2,1,2,2,2,2,2,2,1])
		last_tick=27
	if background=="backml":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,19,21,23,25,27,29]
		background_dispatches.assign([2,2,2,1,2,2,2,2,2,1,2,2,2,0,1])
		last_tick=31
	if background=="backaffine":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26,28,30]
		background_dispatches.assign([2,2,2,2,2,2,2,2,2,2,1,2,1,2,1,1])
		last_tick=32
	if background=="backdst":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,21,23,25,27,29,31,33,35]
		background_dispatches.assign([0,1,1,1,1,1,1,1,1,1,1,1,1,0,1,1,0])
		last_tick=37
	if background=="backmsc":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26,28,30,34,36,38,40]
		background_dispatches.assign([1,2,2,2,2,2,3,3,3,2,2,1,3,2,3,2,1,1,1,1])
		last_tick=42
	if background=="backgrd":
		dirty_ticks=[1,3,5,7,9,11,13,15,17,19,21,23,25,27]
		background_dispatches.assign([0,1,1,1,1,1,0,1,1,1,1,1,1,1])
		last_tick=29
	if background=="backd":
		dirty_ticks=[1,2,6,8,10,12,14,16]
		background_dispatches.resize(8)
		background_dispatches.fill(1)
		last_tick=18
	if background=="backrpl":
		dirty_ticks=[1,3,5,7,9,11,13,15]
		background_dispatches.resize(8)
		background_dispatches.fill(1)
		last_tick=17
	if background=="sprite-mode1":
		dirty_ticks=[1,2,4,6,8,10,12,14,16,18,20,22,24,26,28,30]
		background_dispatches.assign([1,2,1,2,1,2,2,2,2,2,2,2,2,2,2,2])
		last_tick=32
	var reference_cases: Array=[]
	var reference_phase_ticks: Array[int]=[]
	var prior_exact_pixels:=PackedByteArray()
	var native_reference:=background in ["window","window-current","mode2-nearest","mode5-raw","mode5-mip","mode5-deform","mode5-dual","mode5-argb-dual","backmsc","backdst","backaffine","backml","backml-argb","backml-version","mode6-native","mode6-deform","mode6-dual","mode6-dual-mip","mode6-filter","mode6-argb-dual","mode6-argb-dual-mip","rain-owned","particle-current","fixed16-filter","fixed16-argb-filter","plain-argb-filter","mode1-argb-cache","mode1-filter","mode5-identity","mode5-fractional-identity","mode5-dual-filter","mode6-dual-filter","mode6-dual-mip-filter","plain-current-selectors","transformed-current-selectors","mode6-current-selectors","sprite-mask-current-filter","sprite-vector-current","current-back-pair","current-back-masked-pair","current-plain-aux"]
	if background in ["backmsc","backdst","backaffine","backml","backml-argb","backml-version","mode6-native","mode6-deform","mode6-dual","mode6-dual-mip","mode6-filter","mode6-argb-dual","mode6-argb-dual-mip","rain-owned","particle-current","fixed16-filter","fixed16-argb-filter","plain-argb-filter","mode1-argb-cache","mode1-filter","mode5-identity","mode5-fractional-identity","mode5-dual-filter","mode6-dual-filter","mode6-dual-mip-filter","plain-current-selectors","transformed-current-selectors","mode6-current-selectors","sprite-mask-current-filter","sprite-vector-current","current-back-pair","current-back-masked-pair","current-plain-aux"]:
		if reference_dir.is_empty():return _fail(0,"Independent native background reference absent")
		var expected_reference_ticks:Array[int]=[]
		expected_reference_ticks.assign(dirty_ticks)
		if background in ["plain-current-selectors","transformed-current-selectors"]:expected_reference_ticks.append_array([52,54])
		if background=="sprite-vector-current":expected_reference_ticks.append_array([2,30])
		var manifest:Variant=JSON.parse_string(FileAccess.get_file_as_string(reference_dir.path_join("manifest.json")))
		if not manifest is Dictionary or manifest.get("schema")!=("ethornell.native-backmsc-tile-oracle.v1" if background=="backmsc" else "ethornell.native-"+background+"-oracle.v1") \
				or int(manifest.get("width",0))!=SIZE.x or int(manifest.get("height",0))!=SIZE.y \
				or not manifest.get("cases") is Array or manifest.cases.size()!=expected_reference_ticks.size():
			return _fail(0,"Independent native background reference manifest differs")
		reference_cases=manifest.cases
		for i in reference_cases.size():
			var row:Dictionary=reference_cases[i]
			if row.get("file")!="frame-%d.rgba"%(i+1) or int(row.get("tick",-1))!=expected_reference_ticks[i]:
				return _fail(0,"Native background reference phase differs")
			reference_phase_ticks.append(expected_reference_ticks[i])
	elif native_reference:
		if reference_dir.is_empty(): return _fail(0,"Independent native reference is missing")
		var manifest: Variant=JSON.parse_string(FileAccess.get_file_as_string(reference_dir.path_join("manifest.json")))
		var expected_schema: String=("ethornell.native-"+background+"-oracle.v1") if background in ["window","window-current"] else ("ethornell.native-mode5-raw-oracle.v1" if background=="mode5-raw" else ("ethornell.native-mode5-mip-oracle.v1" if background=="mode5-mip" else ("ethornell.native-mode5-deform-oracle.v1" if background=="mode5-deform" else ("ethornell.native-"+background+"-oracle.v1" if background in ["mode5-dual","mode5-argb-dual"] else "ethornell.native-mode2-axis-oracle.v1"))))
		var expected_cases:=85 if background in ["window","window-current"] else (15 if background=="mode5-raw" else (8 if background in ["mode5-mip","mode5-dual","mode5-argb-dual"] else (12 if background=="mode5-deform" else 91)))
		if not manifest is Dictionary or manifest.get("schema")!=expected_schema or not manifest.get("cases") is Array or manifest.cases.size()!=expected_cases:
			return _fail(0,"Independent native reference is malformed")
		reference_cases=manifest.cases
		dirty_ticks=[]
		background_dispatches.clear()
		for i in reference_cases.size():
			var row: Dictionary=reference_cases[i]
			if row.get("file")!="frame-%d.rgba"%(i+1):
				return _fail(0,"Independent reference filename disagrees with the authored phase")
			var phase_tick:=1 if i==0 else i*2
			reference_phase_ticks.append(phase_tick)
			if row.get("submission",true): dirty_ticks.append(phase_tick)
			var mode:=int(row.mode)
			var p:=int(row.effective)
			var dispatch: bool=row.visible and mode!=0xc1 and not (p==256 and mode in [1,0x20,0xf0])
			background_dispatches.append(int(dispatch))
		last_tick=reference_cases.size()*2
	var accepted := 0
	for tick in range(1,last_tick+1):
		if launcher.active_engine!=engine: return _fail(tick,"native RGBX owner retired early")
		var dirty: bool = tick in dirty_ticks
		if dirty and not engine.request_native_frame_capture(): return _fail(tick,"RGBX capture refused")
		launcher._process(0.016)
		if tick==last_tick:
			if launcher.active_engine!=null or not (engine.last_step_flags&engine.QUIT_REQUESTED):
				return _fail(tick,"authored RGBX owner did not quit")
			continue
		if launcher.active_engine!=engine or engine.virtual_clock_ms!=tick*16 \
				or int(engine.core_host.call("get_frame_index"))!=tick:
			return _fail(tick,"native RGBX VM clock or owner diverged")
		if bool(engine.last_step_flags&engine.IR_DIRTY)!=dirty or (engine.last_step_flags&engine.FRAME_DIRTY)!=0:
			return _fail(tick,"native RGBX dirty-frame lifecycle diverged")
		if not dirty:
			if int(engine.get_runtime_status().resident_generation)!=accepted: return _fail(tick,"quiet RGBX tick submitted")
			if native_reference and tick in reference_phase_ticks:
				var retained_phase:=reference_phase_ticks.find(tick)
				var retained_reference:=FileAccess.get_file_as_bytes(reference_dir.path_join(String(reference_cases[retained_phase].file)))
				if retained_reference.size()!=FRAME_BYTES or retained_reference!=prior_exact_pixels:
					return _fail(tick,"quiet native property changed the independently expected retained pixels")
			continue
		var actual:=await _resident_bytes(launcher,engine,tick)
		if actual.size()!=FRAME_BYTES or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD or _cpu_frames!=0:
			return _fail(tick,"RGBX hardware frame absent or CPU fallback")
		var stats: Dictionary=engine.get_runtime_status().resident_submission_stats
		var dispatches := background_dispatches[reference_phase_ticks.find(tick) if native_reference else dirty_ticks.find(tick)] if background_mode else (3 if (tick>=3 and tick<=7) or (tick>=9 and tick<=13) else (2 if tick==2 else 0))
		var expected_lists:=2 if ((background in ["backn","backn-current"] and dirty_ticks.find(tick) in [0,3,5,7]) or
			(background=="backd" and dirty_ticks.find(tick)!=6)) else 1
		if background=="backs":
			expected_lists=1 if dirty_ticks.find(tick)==9 else 2
		if background=="backaffine":
			expected_lists=2 if dirty_ticks.find(tick) in [12,14] else 1
		if background=="backml-version":
			expected_lists=2 if dirty_ticks.find(tick) in [30,32,34] else 1
		if background=="backmsc":
			expected_lists=2 if dirty_ticks.find(tick) in [0,9,10,11,16,18,19] else 1
		var bitmap_work_submission:=background in ["bitmap-work","bitmap-retained"] or background.begins_with("bitmap-priority-") or background.begins_with("bitmap-stateless-")
		if bitmap_work_submission:
			# The source1 BackN uses one opaque raster draw. Each prefix
			# compute owns exactly one GPU image snapshot (pure input or
			# feedback history); it is not another raster draw.
			if stats.get("dispatches")!=dispatches or stats.get("image_copies")!=dispatches or stats.get("draw_calls")!=1 or stats.get("draw_lists")!=1:
				return _fail(tick,"Native work-bitmap ordinary submission mismatch: dispatches/image_copies/draw_calls/draw_lists actual=%s expected=%s" % [str([stats.get("dispatches"),stats.get("image_copies"),stats.get("draw_calls"),stats.get("draw_lists")]),str([dispatches,dispatches,1,1])])
		elif stats.get("dispatches")!=dispatches or stats.get("draw_lists")!=expected_lists:
			return _fail(tick,"RGBX ordered resident dispatch count differs: dispatches/draw_lists actual=%s expected=%s" % [str([stats.get("dispatches"),stats.get("draw_lists")]),str([dispatches,expected_lists])])
		if background=="current-back-pair" and stats.get("draw_calls")!=(1 if tick in [21,23] else 0):
			return _fail(tick,"Current Back pair native sentinel raster count differs")
		if background=="current-back-masked-pair" and stats.get("draw_calls")!=(1 if tick in [5,7,11] else 0):
			return _fail(tick,"Current masked BackF sentinel raster count differs")
		if background=="current-plain-aux" and stats.get("draw_calls")!=1:
			return _fail(tick,"Current plain auxiliary Sprite backdrop raster count differs")
		if background in ["fixed16-filter","fixed16-argb-filter","plain-argb-filter","mode5-argb-dual","rain-owned","particle-current","plain-current-selectors","transformed-current-selectors","mode1-argb-cache","mode1-filter","mode5-identity","mode5-fractional-identity","mode5-dual-filter","sprite-mask-current-filter","sprite-vector-current","window-current"] and stats.get("draw_calls")!=1:
			return _fail(tick,"Native fixed16 filter raster background count differs")
		for metric: String in ["copies","submits","syncs","readbacks"]:
			# recorded_image_copy also increments the total copies counter.
			# Explicit work and observer readbacks are not ordinary batches.
			var expected_metric:=dispatches if metric=="copies" and bitmap_work_submission else 0
			if stats.get(metric,-1)!=expected_metric: return _fail(tick,"RGBX ordinary metric %s differs: actual=%s expected=%d" % [metric,str(stats.get(metric,-1)),expected_metric])
		var expected:=PackedByteArray()
		if not native_reference:
			var phase:=dirty_ticks.find(tick)
			match background:
				"bitmap-priority-0","bitmap-priority-1","bitmap-priority-2","bitmap-priority-3":
					expected=_bitmap_priority_expected(tick,int(background.right(1)))
				"bitmap-stateless-0","bitmap-stateless-1","bitmap-stateless-2","bitmap-stateless-3":
					expected=_bitmap_priority_expected(tick,int(background.right(1)),true)
				"bitmap-background-0","bitmap-background-1","bitmap-background-2","bitmap-background-3","bitmap-background-4","bitmap-background-5","bitmap-background-6","bitmap-background-7","bitmap-background-8","bitmap-background-9","bitmap-background-10","bitmap-background-11","bitmap-background-12":
					expected=_bitmap_background_expected(tick,int(background.trim_prefix("bitmap-background-")))
				"bitmap-retained":
					var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
					image.fill(Color8(40,68,100))
					expected=image.get_data()
				"bitmap-work":
					# Native mode4 initially blends the full authored RGBX against
					# blank history; a priority redraw mutates history, while
					# retained Graph90:04 reads the old displayed image.
					var image:=Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
					image.fill(Color8(30,51,75) if tick==2 else Color8(20,34,50))
					expected=image.get_data()
				"backs":expected=_backs_expected(phase)
				"backgrd":expected=_backgrd_expected(phase)
				"backd":expected=_backd_expected(phase)
				"backrpl":expected=_backrpl_expected(phase)
				"sprite-mode1":expected=_sprite_mode1_expected(phase)
				"sprite-vector":expected=_sprite_vector_expected(phase)
				"sprite-mask":expected=_sprite_mask_expected(phase)
				"backn":expected=_backn_expected(phase)
				"backn-current":expected=_backn_expected(phase,true)
				"backf-masked":expected=_backf_masked_expected(tick)
				"backf-sentinel":expected=_backf_sentinel_expected(tick)
				"backf":expected=_backf_expected(tick)
				"backb":expected=_backb_expected(tick)
				_:expected=_rgbx_expected(tick)
		if native_reference:
			var phase:=reference_phase_ticks.find(tick)
			expected=FileAccess.get_file_as_bytes(reference_dir.path_join(String(reference_cases[phase].file)))
		if expected.size()!=FRAME_BYTES: return _fail(tick,"Independent reference byte length differs")
		if actual!=expected:
			# Generated-only oracle failure: retain the first exact pixel so
			# a source texture error cannot be mistaken for GPU rounding.
			for at in actual.size():
				if actual[at]!=expected[at]:
					var pixel := at>>2
					var begin := pixel*4
					return _fail(tick,"full resident RGBA differs from independent native pixel oracle at (%d,%d): actual=%s expected=%s" % [pixel%SIZE.x,floori(float(pixel)/SIZE.x),str(Array(actual.slice(begin,begin+4))),str(Array(expected.slice(begin,begin+4)))])
		accepted=tick
		if native_reference: prior_exact_pixels=expected
	return true


# Actual ordinary native VM, the same authored BP as the C ABI
# source receipt, through the normal launcher and shared main device.
func _exercise_prefix_effect(launcher:UrgalLauncher,engine:UrgalEthornellEngine,reference:String)->bool:
	var expected:=FileAccess.get_file_as_bytes(reference)
	if expected.size()!=FRAME_BYTES:return _fail(0,"Missing independent full prefix reference")
	engine.framebuffer.canvas_submitted.connect(_submitted)
	if not engine.request_native_frame_capture():return _fail(1,"Native prefix capture request refused")
	launcher._process(0.016)
	if launcher.active_engine!=engine or engine.virtual_clock_ms!=16 \
		or int(engine.core_host.call("get_frame_index"))!=1 \
		or not bool(engine.last_step_flags&engine.IR_DIRTY) or bool(engine.last_step_flags&engine.FRAME_DIRTY):
		return _fail(1,"Native ordinary prefix VM or presentation receipt absent")
	var actual:=await _resident_bytes(launcher,engine,1)
	if actual.size()!=FRAME_BYTES:return _fail(1,"Native prefix exact resident capture absent or wrong size")
	if _cpu_frames!=0 or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD:
		return _fail(1,"Native prefix used CPU fallback or has no resident texture")
	if actual!=expected:
		for at in actual.size():
			if actual[at]!=expected[at]:
				var pixel:=at>>2
				var begin:=pixel*4
				return _fail(1,"Native prefix full resident RGBA differs at (%d,%d): actual=%s expected=%s" % [pixel%SIZE.x,floori(float(pixel)/SIZE.x),str(Array(actual.slice(begin,begin+4))),str(Array(expected.slice(begin,begin+4)))])
		return _fail(1,"Native prefix full resident RGBA differs")
	var stats:Dictionary=engine.get_runtime_status().resident_submission_stats
	if stats.get("dispatches")!=2:return _fail(1,"Native BackGrd plus prefix must execute exactly two real compute draws")
	# Termination is verified by the existing normal launcher lifecycle.
	# No extra present or input is manufactured after the measured draw.
	return true


# Unlike the fixed-step pixel comparison, each actual scene callback here
# supplies a nonzero delta, even while the main-device render owner is
# in flight and when its receipt is accepted. Quarter-ms increments avoid
# a wall-clock/FPS assumption while exercising fractional accumulation.
func _exercise_paced(launcher: UrgalLauncher,engine: UrgalEthornellEngine,hardware: bool) -> bool:
	engine.framebuffer.canvas_submitted.connect(_submitted)
	var elapsed_quarters := 0
	var steps := 0
	var pending_callbacks := 0
	var receipt_callbacks := 0
	var pending_owner := 0
	var submitted: Array[int] = []
	var accepted: Array[int] = []
	var last_generation := 0
	var deadline := Time.get_ticks_msec()+12000
	for callback in range(1,401):
		await process_frame
		if Time.get_ticks_msec()>=deadline or launcher.active_engine!=engine:
			return _fail(callback,"paced native owner retired early or exceeded bound")
		var before_clock := engine.virtual_clock_ms
		var before_index := int(engine.core_host.call("get_frame_index"))
		var was_pending := hardware and engine._resident.is_pending()
		var old_cpu := _cpu_frames
		var quarters := 63 if callback%2==1 else 65
		elapsed_quarters += quarters
		launcher._process(float(quarters)/4000.0)
		if launcher.active_engine==null:
			# This authored program quits on a quiet native step, not on a
			# pending receipt. Its shutdown leaves the last clock/flags.
			if was_pending or not (engine.last_step_flags & engine.QUIT_REQUESTED) or engine.virtual_clock_ms != (elapsed_quarters >> 2) or pending_owner!=0 or submitted!=accepted:
				return _fail(callback,"paced quit lost elapsed time or an accepted owner: "+engine.last_error)
			steps+=1
			if steps<6 or submitted.size()<4 or (hardware and (pending_callbacks==0 or receipt_callbacks!=submitted.size() or _cpu_frames!=0)):
				return _fail(callback,"paced fixture did not exercise real transition and receipts")
			print("ETHORNELL_PACING_NORMAL=PASS BACKEND=%s NONZERO_CALLBACKS=%d VM_STEPS=%d ELAPSED_QUARTERS=%d CLOCK_MS=%d PENDING_CALLBACKS=%d RECEIPTS=%d DIRTY_FRAMES=%d EXACT_OWNER_CLOCK CPU_SUBMISSIONS=%d" % ["vulkan" if hardware else "cpu",callback,steps,elapsed_quarters,engine.virtual_clock_ms,pending_callbacks,receipt_callbacks,submitted.size(),_cpu_frames])
			return true
		if launcher.active_engine!=engine:
			return _fail(callback,"paced native owner was replaced")
		var index := int(engine.core_host.call("get_frame_index"))
		var generation := int(engine.get_runtime_status().resident_generation)
		if before_index!=steps or generation<last_generation:
			return _fail(callback,"paced native index or receipt regressed")
		if index==before_index:
			if not was_pending or pending_owner==0 or engine.virtual_clock_ms!=before_clock or _cpu_frames!=old_cpu:
				return _fail(callback,"unexpected paused native step or CPU submission")
			pending_callbacks+=1
			if generation!=last_generation:
				if generation!=pending_owner or engine._resident.is_pending() or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD:
					return _fail(callback,"accepted receipt is not its exact displayed owner")
				accepted.append(generation)
				last_generation=generation
				pending_owner=0
				receipt_callbacks+=1
			elif not engine._resident.is_pending():
				return _fail(callback,"in-flight native generation was silently dropped")
			continue
		if was_pending or index!=before_index+1 or pending_owner!=0 or generation!=last_generation or engine.virtual_clock_ms!=(elapsed_quarters >> 2):
			return _fail(callback,"native step advanced behind pending owner or lost callback elapsed time")
		steps+=1
		if hardware:
			if _cpu_frames!=0 or engine.last_step_flags & engine.FRAME_DIRTY:
				return _fail(callback,"paced hardware fell back to a CPU frame")
			if engine.last_step_flags & engine.IR_DIRTY:
				if not engine._resident.is_pending():
					return _fail(callback,"dirty native generation was not submitted")
				pending_owner=index
				submitted.append(index)
			elif engine._resident.is_pending():
				return _fail(callback,"quiet generation has an unexpected pending owner")
		else:
			var dirty := bool(engine.last_step_flags & engine.FRAME_DIRTY)
			if _cpu_frames!=old_cpu+(1 if dirty else 0):
				return _fail(callback,"paced CPU frame lifecycle differs")
			if dirty:
				submitted.append(index)
				accepted.append(index)
	return _fail(400,"paced native program did not quit")


func _run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()<4 or args.size()>5 or args[3] not in ["cpu","vulkan","cpu-paced","vulkan-paced","rgbx-vulkan","backb-vulkan","backf-vulkan","backf-sentinel-vulkan","backf-masked-vulkan","backn-vulkan","backn-current-vulkan","window-vulkan","window-current-vulkan","mode2-nearest-vulkan","mode5-raw-vulkan","mode5-mip-vulkan","mode5-deform-vulkan","mode5-dual-vulkan","mode5-argb-dual-vulkan","sprite-mask-vulkan","sprite-vector-vulkan","sprite-mode1-vulkan","rain-owned-vulkan","particle-current-vulkan","backrpl-vulkan","backd-vulkan","backgrd-vulkan","backmsc-vulkan","backdst-vulkan","backaffine-vulkan","backs-vulkan","backml-vulkan","backml-argb-vulkan","backml-version-vulkan","mode6-native-vulkan","mode6-deform-vulkan","mode6-dual-vulkan","mode6-dual-mip-vulkan","mode6-filter-vulkan","mode6-argb-dual-vulkan","mode6-argb-dual-mip-vulkan","fixed16-filter-vulkan","fixed16-argb-filter-vulkan","plain-argb-filter-vulkan","mode1-argb-cache-vulkan","mode1-filter-vulkan","mode5-identity-vulkan","mode5-fractional-identity-vulkan","mode5-dual-filter-vulkan","mode6-dual-filter-vulkan","mode6-dual-mip-filter-vulkan","plain-current-selectors-vulkan","transformed-current-selectors-vulkan","mode6-current-selectors-vulkan","sprite-mask-current-filter-vulkan","sprite-vector-current-vulkan","current-back-pair-vulkan","current-back-masked-pair-vulkan","current-plain-aux-vulkan","prefix-effect-vulkan","bitmap-work-vulkan","bitmap-priority-0-vulkan","bitmap-priority-1-vulkan","bitmap-priority-2-vulkan","bitmap-priority-3-vulkan","bitmap-stateless-0-vulkan","bitmap-stateless-1-vulkan","bitmap-stateless-2-vulkan","bitmap-stateless-3-vulkan","bitmap-retained-vulkan","bitmap-background-0-vulkan","bitmap-background-1-vulkan","bitmap-background-2-vulkan","bitmap-background-3-vulkan","bitmap-background-4-vulkan","bitmap-background-5-vulkan","bitmap-background-6-vulkan","bitmap-background-7-vulkan","bitmap-background-8-vulkan","bitmap-background-9-vulkan","bitmap-background-10-vulkan","bitmap-background-11-vulkan","bitmap-background-12-vulkan"] or (args[3].ends_with("-paced") and args.size()!=4):
		printerr("usage: -- <generated BGI root> <fresh save root> <core search directory> cpu|vulkan|cpu-paced|vulkan-paced|rgbx-vulkan|backb-vulkan|backf-vulkan|backf-sentinel-vulkan|backf-masked-vulkan|backn-vulkan|backn-current-vulkan|window-vulkan|window-current-vulkan|mode2-nearest-vulkan|mode5-raw-vulkan|mode5-mip-vulkan|mode5-deform-vulkan|mode5-dual-vulkan|mode5-argb-dual-vulkan|sprite-mask-vulkan|sprite-vector-vulkan|sprite-mode1-vulkan|rain-owned-vulkan|particle-current-vulkan|backrpl-vulkan|backd-vulkan|backgrd-vulkan|backmsc-vulkan|backdst-vulkan|backaffine-vulkan|backs-vulkan|backml-vulkan|backml-argb-vulkan|backml-version-vulkan|mode6-native-vulkan|mode6-deform-vulkan|mode6-dual-vulkan|mode6-dual-mip-vulkan|mode6-filter-vulkan|mode6-argb-dual-vulkan|mode6-argb-dual-mip-vulkan|fixed16-filter-vulkan|fixed16-argb-filter-vulkan|plain-argb-filter-vulkan|mode1-argb-cache-vulkan|mode1-filter-vulkan|mode5-identity-vulkan|mode5-fractional-identity-vulkan|mode5-dual-filter-vulkan|mode6-dual-filter-vulkan|mode6-dual-mip-filter-vulkan|plain-current-selectors-vulkan|transformed-current-selectors-vulkan|mode6-current-selectors-vulkan|sprite-mask-current-filter-vulkan|sprite-vector-current-vulkan|current-back-pair-vulkan|current-back-masked-pair-vulkan|current-plain-aux-vulkan [independent reference directory]")
		quit(2)
		return
	create_timer(230.0 if args[3] in ["window-vulkan","window-current-vulkan"] else 100.0).timeout.connect(_deadline)
	var background: String="backn" if args[3]=="backn-vulkan" else ("backf-masked" if args[3]=="backf-masked-vulkan" else ("backf-sentinel" if args[3]=="backf-sentinel-vulkan" else ("backb" if args[3]=="backb-vulkan" else ("backf" if args[3]=="backf-vulkan" else ""))))
	if args[3]=="backn-current-vulkan": background="backn-current"
	if args[3]=="window-vulkan": background="window"
	if args[3]=="window-current-vulkan": background="window-current"
	if args[3]=="mode2-nearest-vulkan": background="mode2-nearest"
	if args[3]=="mode5-raw-vulkan": background="mode5-raw"
	if args[3]=="mode5-mip-vulkan": background="mode5-mip"
	if args[3]=="mode5-deform-vulkan": background="mode5-deform"
	if args[3]=="mode5-dual-vulkan": background="mode5-dual"
	if args[3]=="mode5-argb-dual-vulkan": background="mode5-argb-dual"
	if args[3]=="sprite-mask-vulkan": background="sprite-mask"
	if args[3]=="sprite-vector-vulkan": background="sprite-vector"
	if args[3]=="sprite-mode1-vulkan": background="sprite-mode1"
	if args[3]=="rain-owned-vulkan": background="rain-owned"
	if args[3]=="particle-current-vulkan": background="particle-current"
	if args[3]=="mode1-argb-cache-vulkan": background="mode1-argb-cache"
	if args[3]=="mode1-filter-vulkan": background="mode1-filter"
	if args[3]=="mode5-identity-vulkan": background="mode5-identity"
	if args[3]=="mode5-fractional-identity-vulkan": background="mode5-fractional-identity"
	for mode:String in ["mode5-dual-filter","mode6-dual-filter","mode6-dual-mip-filter"]:
		if args[3]==mode+"-vulkan":background=mode
	if args[3]=="bitmap-work-vulkan": background="bitmap-work"
	if args[3]=="bitmap-retained-vulkan": background="bitmap-retained"
	if args[3].begins_with("bitmap-priority-") or args[3].begins_with("bitmap-stateless-") or args[3].begins_with("bitmap-background-"): background=args[3].trim_suffix("-vulkan")
	if args[3]=="backrpl-vulkan": background="backrpl"
	if args[3]=="backd-vulkan": background="backd"
	if args[3]=="backgrd-vulkan": background="backgrd"
	if args[3]=="backmsc-vulkan": background="backmsc"
	if args[3]=="backdst-vulkan": background="backdst"
	if args[3]=="backaffine-vulkan": background="backaffine"
	if args[3]=="backs-vulkan": background="backs"
	if args[3]=="backml-vulkan": background="backml"
	if args[3]=="backml-argb-vulkan": background="backml-argb"
	if args[3]=="mode6-native-vulkan": background="mode6-native"
	if args[3]=="mode6-deform-vulkan": background="mode6-deform"
	if args[3]=="mode6-dual-vulkan": background="mode6-dual"
	if args[3]=="mode6-dual-mip-vulkan": background="mode6-dual-mip"
	if args[3]=="mode6-argb-dual-vulkan": background="mode6-argb-dual"
	if args[3]=="mode6-argb-dual-mip-vulkan": background="mode6-argb-dual-mip"
	if args[3]=="mode6-current-selectors-vulkan": background="mode6-current-selectors"
	if args[3]=="sprite-mask-current-filter-vulkan": background="sprite-mask-current-filter"
	if args[3]=="sprite-vector-current-vulkan": background="sprite-vector-current"
	if args[3]=="current-back-pair-vulkan": background="current-back-pair"
	if args[3]=="current-back-masked-pair-vulkan": background="current-back-masked-pair"
	if args[3]=="current-plain-aux-vulkan": background="current-plain-aux"
	if args[3]=="mode6-filter-vulkan": background="mode6-filter"
	if args[3]=="fixed16-filter-vulkan": background="fixed16-filter"
	if args[3]=="fixed16-argb-filter-vulkan": background="fixed16-argb-filter"
	if args[3]=="transformed-current-selectors-vulkan": background="transformed-current-selectors"
	if args[3]=="plain-current-selectors-vulkan": background="plain-current-selectors"
	if args[3]=="plain-argb-filter-vulkan": background="plain-argb-filter"
	if args[3]=="backml-version-vulkan": background="backml-version"
	var rgbx:=args[3]=="rgbx-vulkan" or not background.is_empty()
	var hardware:=args[3] in ["vulkan","vulkan-paced","bitmap-priority-0-vulkan","bitmap-priority-1-vulkan","bitmap-priority-2-vulkan","bitmap-priority-3-vulkan","rgbx-vulkan","backb-vulkan","backf-vulkan","backf-sentinel-vulkan","backf-masked-vulkan","backn-vulkan","backn-current-vulkan","window-vulkan","window-current-vulkan","mode2-nearest-vulkan","mode5-raw-vulkan","mode5-mip-vulkan","mode5-deform-vulkan","mode5-dual-vulkan","mode5-argb-dual-vulkan","sprite-mask-vulkan","sprite-vector-vulkan","sprite-mode1-vulkan","rain-owned-vulkan","particle-current-vulkan","backrpl-vulkan","backd-vulkan","backgrd-vulkan","backmsc-vulkan","backdst-vulkan","backaffine-vulkan","backs-vulkan","backml-vulkan","backml-argb-vulkan","backml-version-vulkan","mode6-native-vulkan","mode6-deform-vulkan","mode6-dual-vulkan","mode6-dual-mip-vulkan","mode6-filter-vulkan","mode6-argb-dual-vulkan","mode6-argb-dual-mip-vulkan","fixed16-filter-vulkan","fixed16-argb-filter-vulkan","plain-argb-filter-vulkan","mode1-argb-cache-vulkan","mode1-filter-vulkan","mode5-identity-vulkan","mode5-fractional-identity-vulkan","mode5-dual-filter-vulkan","mode6-dual-filter-vulkan","mode6-dual-mip-filter-vulkan","plain-current-selectors-vulkan","transformed-current-selectors-vulkan","mode6-current-selectors-vulkan","sprite-mask-current-filter-vulkan","sprite-vector-current-vulkan","current-back-pair-vulkan","current-back-masked-pair-vulkan","current-plain-aux-vulkan","prefix-effect-vulkan","bitmap-work-vulkan","bitmap-stateless-0-vulkan","bitmap-stateless-1-vulkan","bitmap-stateless-2-vulkan","bitmap-stateless-3-vulkan","bitmap-retained-vulkan","bitmap-background-0-vulkan","bitmap-background-1-vulkan","bitmap-background-2-vulkan","bitmap-background-3-vulkan","bitmap-background-4-vulkan","bitmap-background-5-vulkan","bitmap-background-6-vulkan","bitmap-background-7-vulkan","bitmap-background-8-vulkan","bitmap-background-9-vulkan","bitmap-background-10-vulkan","bitmap-background-11-vulkan","bitmap-background-12-vulkan"]
	var paced:=args[3].ends_with("-paced")
	if hardware and (DisplayServer.get_name()=="headless" or RenderingServer.get_rendering_device()==null):
		printerr("[FAIL] Actual Vulkan display device is unavailable")
		quit(2)
		return
	var reference_dir:=args[4] if args.size()==5 else ""
	var launcher:=load("res://scenes/urgal_main.tscn").instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.set_process(false)
	launcher.save_root=args[1]
	launcher.registry.register_engine("ethornell",func()->UrgalEngine:
		var candidate:=UrgalEthornellEngine.new()
		candidate.core_search_dirs=PackedStringArray([args[2]])
		return candidate)
	var result:=launcher.boot_game_dir(args[0])
	var engine:=launcher.active_engine as UrgalEthornellEngine
	var retirement:=Retirement.new()
	var resident_ref: WeakRef
	if paced: Engine.max_fps=60
	var ok: bool = bool(result.ok) and engine!=null
	if ok:
		ok=(engine.get_runtime_status().presentation_mode=="render_ir")==hardware
		for node in engine.get_player().get_children():
			if node is AudioStreamPlayer: retirement.watch(node)
		if engine._resident!=null: resident_ref=weakref(engine._resident)
		await process_frame
		if paced:
			ok=ok and await _exercise_paced(launcher,engine,hardware)
		elif args[3]=="prefix-effect-vulkan":ok=ok and await _exercise_prefix_effect(launcher,engine,reference_dir)
		else:ok=ok and (await _exercise_rgbx(launcher,engine,background,reference_dir) if rgbx else await _exercise(launcher,engine,hardware,reference_dir))
	else:
		_reason=String(result.get("message","ordinary native boot failed"))
	launcher.stop_game()
	launcher.queue_free()
	engine=null
	ok=(await retirement.wait_for_all(self)) and ok
	var until:=Time.get_ticks_msec()+12000
	while resident_ref!=null and resident_ref.get_ref()!=null and Time.get_ticks_msec()<until:
		await process_frame
	ok=ok and (resident_ref==null or resident_ref.get_ref()==null)
	await process_frame
	await process_frame
	if not ok:
		printerr("ETHORNELL_TIMED_FIRST_DIVERGENCE=%d "%_first + _reason)
		quit(1)
		return
	if args[3]=="prefix-effect-vulkan":
		print("ETHORNELL_CURRENT_PREFIX_EFFECT_NORMAL=PASS BACKEND=VULKAN FULL_RGBA TWO_COMPUTES CPU_SUBMISSIONS=0")
	elif background=="backgrd":
		print("ETHORNELL_BACKGRD_NORMAL=PASS BACKEND=VULKAN VM_STEPS=29 DIRTY_FRAMES=14 EXACT_RGBA CPU_SUBMISSIONS=0 UNSIGNED_Q16_EFFECTIVE_PARAMETER")
	elif background=="backs":
		print("ETHORNELL_BACKS_NORMAL=PASS BACKEND=VULKAN VM_STEPS=20 DIRTY_FRAMES=10 EXACT_RGBA CPU_SUBMISSIONS=0 FULL_QUAD_ROLES_OFFSCREEN_SKIP")
	elif background=="transformed-current-selectors":
		print("ETHORNELL_TRANSFORMED_CURRENT_RAW_MATRIX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=56 DIRTY_FRAMES=26 EXACT_RGBA CPU_SUBMISSIONS=0 ALL25_SELECTORS TWO_FORMATS NEAREST_Q4 QUIET_ENDPOINTS")
	elif background=="plain-current-selectors":
		print("ETHORNELL_PLAIN_CURRENT_RAW_MATRIX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=56 DIRTY_FRAMES=26 EXACT_RGBA CPU_SUBMISSIONS=0 ALL25_SELECTORS THREE_MODES QUIET_ENDPOINTS")
	elif background=="plain-argb-filter":
		print("ETHORNELL_PLAIN_ARGB_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_IDENTITY_CLIP_FIRST_SLOT_STALE_REBIND")
	elif background=="fixed16-argb-filter":
		print("ETHORNELL_FIXED16_ARGB_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_LUT_TOGGLE_NEAREST_Q4_MIP_ROW_POSTFILTER")
	elif background=="fixed16-filter":
		print("ETHORNELL_FIXED16_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 RGB1_NEAREST_Q4_DUAL_MIP_ROW_POSTFILTER")
	elif background.begins_with("bitmap-background-"):
		print("ETHORNELL_BITMAP_BACKGROUND_NORMAL=PASS FAMILY=%s BACKEND=VULKAN VM_STEPS=3 DIRTY_FRAMES=2 EXACT_RGBA CPU_SUBMISSIONS=0 FULL_SINGLETON_CURRENT_WORK"%background.trim_prefix("bitmap-background-"))
	elif background=="bitmap-retained":
		print("ETHORNELL_BITMAP_RETAINED_NORMAL=PASS BACKEND=VULKAN VM_STEPS=3 DIRTY_FRAMES=2 EXACT_RGBA CPU_SUBMISSIONS=0 PLAIN_CHANGED_SOURCE_PRIOR")
	elif background.begins_with("bitmap-stateless-"):
		print("ETHORNELL_BITMAP_STATELESS_NORMAL=PASS MODE=%s BACKEND=VULKAN VM_STEPS=4 DIRTY_FRAMES=3 EXACT_RGBA CPU_SUBMISSIONS=0 LIVE_DRAW_RELEASED_PRIOR_NO_HISTORY"%background.right(1))
	elif background.begins_with("bitmap-priority-"):
		print("ETHORNELL_BITMAP_PRIORITY_NORMAL=PASS MODE=%s BACKEND=VULKAN VM_STEPS=4 DIRTY_FRAMES=3 EXACT_RGBA CPU_SUBMISSIONS=0 NATIVE_ORDER_EXCLUDED_HISTORY"%background.right(1))
	elif background=="bitmap-work":
		print("ETHORNELL_BITMAP_WORK_NORMAL=PASS BACKEND=VULKAN VM_STEPS=4 DIRTY_FRAMES=3 EXACT_RGBA CPU_SUBMISSIONS=0 SYNC_EXPLICIT_READBACK_RETAINED_DISTINCT")
	elif background=="rain-owned":
		print("ETHORNELL_RAIN_OWNED_NORMAL=PASS BACKEND=VULKAN VM_STEPS=9 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_NATIVE_SOURCE_BINARY_MASK_REBIND_HIDDEN")
	elif background=="particle-current":
		print("ETHORNELL_PARTICLE_CURRENT_NORMAL=PASS BACKEND=VULKAN VM_STEPS=27 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_SOURCE_PAIR_TAIL_DISPLAY_COMMIT_RETIRE")
	elif background=="mode1-argb-cache":
		print("ETHORNELL_MODE1_ARGB_CACHE_NORMAL=PASS BACKEND=VULKAN VM_STEPS=54 DIRTY_FRAMES=27 EXACT_RGBA CPU_SUBMISSIONS=0 NAMED_RAW_CACHE_CURRENT_ROUTER_ALIAS")
	elif background=="mode1-filter":
		print("ETHORNELL_MODE1_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=34 DIRTY_FRAMES=16 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_SLOTS_MIX_SECONDARY_QUIET_RELEASE")
	elif background=="mode5-fractional-identity":
		print("ETHORNELL_MODE5_FRACTIONAL_IDENTITY_NORMAL=PASS BACKEND=VULKAN VM_STEPS=12 DIRTY_FRAMES=6 EXACT_RGBA CPU_SUBMISSIONS=0 SIGNED_CEIL_ORIGIN_CLIPPED_LIVE_ROLES")
	elif background=="mode5-identity":
		print("ETHORNELL_MODE5_IDENTITY_NORMAL=PASS BACKEND=VULKAN VM_STEPS=34 DIRTY_FRAMES=16 EXACT_RGBA CPU_SUBMISSIONS=0 LIVE_MODE1_IDENTITY_ROLES_QUIET_RELEASE")
	elif background in ["mode5-dual-filter","mode6-dual-filter","mode6-dual-mip-filter"]:
		var steps:=22 if background=="mode5-dual-filter" else (24 if background=="mode6-dual-filter" else 30)
		print("ETHORNELL_"+background.to_upper().replace("-","_")+"_NORMAL=PASS BACKEND=VULKAN VM_STEPS=%d DIRTY_FRAMES=%d EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_CURRENT_RAW_NAMED_DUAL_FILTER"%[steps,steps>>1])
	elif background=="current-back-pair":
		print("ETHORNELL_CURRENT_BACK_PAIR_NORMAL=PASS BACKEND=VULKAN VM_STEPS=27 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_VERSIONED_MIXED_ROLE_ALIAS_SENTINEL_CLIP")
	elif background=="current-back-masked-pair":
		print("ETHORNELL_CURRENT_BACK_MASKED_PAIR_NORMAL=PASS BACKEND=VULKAN VM_STEPS=25 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_RAW_SECONDARY_SPECIALIZED_PRIMARY_MISMATCH_CLIP_ALIAS")
	elif background=="current-plain-aux":
		print("ETHORNELL_CURRENT_PLAIN_AUX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=116 DIRTY_FRAMES=58 EXACT_RGBA CPU_SUBMISSIONS=0 BOTH_SOURCE_MASK_FORMATS_ALL25_RAW_PARTIAL_FILTER_GENERATION")
	elif background=="sprite-vector-current":
		print("ETHORNELL_SPRITE_VECTOR_CURRENT_NORMAL=PASS BACKEND=VULKAN VM_STEPS=32 DIRTY_FRAMES=14 EXACT_RGBA CPU_SUBMISSIONS=0 PROPERTY11_BYPASS_RAW1_CURRENT_QUIET")
	elif background=="sprite-mask-current-filter":
		print("ETHORNELL_SPRITE_MASK_CURRENT_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=108 DIRTY_FRAMES=54 EXACT_RGBA CPU_SUBMISSIONS=0 BOTH_FORMATS_ALL25_TEMP_FILTER_LIVE_ENDPOINT")
	elif background=="mode6-current-selectors":
		print("ETHORNELL_MODE6_CURRENT_RAW_MATRIX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=100 DIRTY_FRAMES=50 EXACT_RGBA CPU_SUBMISSIONS=0 ALL25_BOTH_FORMATS_DIRECT_TEMP_FILTER")
	elif background=="mode6-filter":
		print("ETHORNELL_MODE6_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=32 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 FIVE_ORDERED_INTEGER_KINDS_CLIP_RAW_SOURCE_QUIET_RELEASE")
	elif background=="mode6-argb-dual":
		print("ETHORNELL_MODE6_ARGB_DUAL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=24 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 NAMED_RAW_AMD_Q7_CACHE_DIRECT_Q15")
	elif background=="mode6-argb-dual-mip":
		print("ETHORNELL_MODE6_ARGB_DUAL_MIP_NORMAL=PASS BACKEND=VULKAN VM_STEPS=30 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 FOUR_ARGB_LEVELS_PARTIAL_ALIAS_DIRECT_Q15")
	elif background=="mode6-dual-mip":
		print("ETHORNELL_MODE6_DUAL_MIP_NORMAL=PASS BACKEND=VULKAN VM_STEPS=30 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 FOUR_RETAINED_LEVELS_ODD_PAVGB_EXPLICIT_PARTIAL")
	elif background=="mode6-dual":
		print("ETHORNELL_MODE6_DUAL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=24 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 LIVE_RGB1_Q8_ROW_Q4_AMD_Q15")
	elif background=="mode6-deform":
		print("ETHORNELL_MODE6_DEFORM_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 SHARED_Q16_Q4_THEN_AMD_Q15")
	elif background=="mode6-native":
		print("ETHORNELL_MODE6_NATIVE_NORMAL=PASS BACKEND=VULKAN VM_STEPS=28 DIRTY_FRAMES=14 EXACT_RGBA CPU_SUBMISSIONS=0 AMD_Q12_NATIVE_ROWS_SAME_STEP_MUTATION")
	elif background=="backml-version":
		print("ETHORNELL_BACKML_VERSION_NORMAL=PASS BACKEND=VULKAN VM_STEPS=70 DIRTY_FRAMES=35 EXACT_RGBA CPU_SUBMISSIONS=0 VERSIONED_TWO_FORMATS_BASE_CLEAR_NOOP")
	elif background=="backml-argb":
		print("ETHORNELL_BACKML_ARGB_NORMAL=PASS BACKEND=VULKAN VM_STEPS=27 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 FULL_PAIR_ONLY_P0_SCALED_LUT")
	elif background=="backml":
		print("ETHORNELL_BACKML_NORMAL=PASS BACKEND=VULKAN VM_STEPS=31 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_Q7_VIRTUAL_TEMP_Q4_STALE_ALIAS")
	elif background=="backaffine":
		print("ETHORNELL_BACKAFFINE_NORMAL=PASS BACKEND=VULKAN VM_STEPS=32 DIRTY_FRAMES=16 EXACT_RGBA CPU_SUBMISSIONS=0 STR_Q4_RTT_NEAREST")
	elif background=="backdst":
		print("ETHORNELL_BACKDST_NORMAL=PASS BACKEND=VULKAN VM_STEPS=37 DIRTY_FRAMES=17 EXACT_RGBA CPU_SUBMISSIONS=0 SIGNED_Q4_Q3_SINGLE_DUAL")
	elif background=="backmsc":
		print("ETHORNELL_BACKMSC_NORMAL=PASS BACKEND=VULKAN VM_STEPS=42 DIRTY_FRAMES=20 EXACT_RGBA CPU_SUBMISSIONS=0 Q16_Q7_Q8_BOTH_ROLES")
	elif background=="backd":
		print("ETHORNELL_BACKD_NORMAL=PASS BACKEND=VULKAN VM_STEPS=18 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 SELECTED_GENERATION_RAW_RGBX")
	elif background=="backrpl":
		print("ETHORNELL_BACKRPL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=17 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_RGBX_VECTOR_NEAREST_Q4")
	elif background=="sprite-mode1":
		print("ETHORNELL_SPRITE_MODE1_NORMAL=PASS BACKEND=VULKAN VM_STEPS=32 DIRTY_FRAMES=16 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_ARGB_RGB1_CACHE_NOOP_INDEPENDENT_OWNERS")
	elif background=="sprite-vector":
		print("ETHORNELL_SPRITE_VECTOR_NORMAL=PASS BACKEND=VULKAN VM_STEPS=24 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 SAME_FORMAT_VECTOR_Q16_Q4_FLAT_AND_XY")
	elif background=="sprite-mask":
		print("ETHORNELL_SPRITE_MASK_NORMAL=PASS BACKEND=VULKAN VM_STEPS=44 DIRTY_FRAMES=22 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_Q12_AND_FORMAT2_INTERMEDIATE")
	elif background=="mode5-argb-dual":
		print("ETHORNELL_MODE5_ARGB_DUAL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 NAMED_RAW_AMD_Q7_CACHE_MIP_ROW")
	elif background=="mode5-dual":
		print("ETHORNELL_MODE5_DUAL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 BOTH_RETAINED_RGB_SOURCES_PRE_ROW")
	elif background=="mode5-deform":
		print("ETHORNELL_MODE5_DEFORM_NORMAL=PASS BACKEND=VULKAN VM_STEPS=24 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 SIGNED_ROW_Q16_TWO_STAGE")
	elif background=="mode5-mip":
		print("ETHORNELL_MODE5_MIP_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 FOUR_ODD_NATIVE_LEVELS_PAVGB")
	elif background=="mode5-raw":
		print("ETHORNELL_MODE5_RAW_NORMAL=PASS BACKEND=VULKAN VM_STEPS=30 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 FRACTIONAL_PROJECTED_LEVEL0")
	elif background=="mode2-nearest":
		print("ETHORNELL_MODE2_AXIS_NORMAL=PASS BACKEND=VULKAN VM_STEPS=182 DIRTY_FRAMES=87 PHASES=91 EXACT_RGBA CPU_SUBMISSIONS=0 PENDING_REBUILD_INVALID_RETAINED ROTATION_PIVOT_FRACTIONAL_Q16_NEAREST_Q4_BILINEAR RGB_PROMOTION_AND_DIRECT_ALPHA_LUT")
	elif background=="window-current":
		print("ETHORNELL_WINDOW_CURRENT_NORMAL=PASS BACKEND=VULKAN VM_STEPS=170 DIRTY_FRAMES=85 EXACT_RGBA CPU_SUBMISSIONS=0 CURRENT_RAW_MIXED_ALPHA_GLOBAL_MASK_MULTIPLIER")
	elif background=="window":
		print("ETHORNELL_WINDOW_NORMAL=PASS BACKEND=VULKAN VM_STEPS=170 DIRTY_FRAMES=85 EXACT_RGBA CPU_SUBMISSIONS=0 OWN_FORMAT2_GLOBAL_MASK_MULTIPLIER")
	elif background=="backn-current":
		print("ETHORNELL_BACKN_CURRENT_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 CURRENT_RAW80_SMALL_EXTENT_STALE_BLACK")
	elif background=="backn":
		print("ETHORNELL_BACKN_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 LITERAL_COPY_STALE_BLACK")
	elif background=="backf-masked":
		print("ETHORNELL_BACKF_MASKED_NORMAL=PASS BACKEND=VULKAN VM_STEPS=17 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 Q7_Q8_Q12_NATIVE_NOOP")
	elif background=="backf-sentinel":
		print("ETHORNELL_BACKF_SENTINEL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=17 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 CONDITIONAL_1PX_FILL")
	elif background=="backf":
		print("ETHORNELL_BACKF_NORMAL=PASS BACKEND=VULKAN VM_STEPS=17 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 UNMASKED_RAW1_CLIPPED")
	elif background=="backb":
		print("ETHORNELL_BACKB_NORMAL=PASS BACKEND=VULKAN VM_STEPS=17 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 MIXED_FORMAT_ORDER")
	elif rgbx:
		print("ETHORNELL_RGBX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 PLAIN_AND_DIRECT")
	elif not paced:
		print("ETHORNELL_TIMED_NORMAL=PASS BACKEND=%s VM_STEPS=13 DIRTY_FRAMES=10 EXACT_RGBA CPU_SUBMISSIONS=%d WGPU_REFERENCE=%s" % [args[3],_cpu_frames,"NOT_RUN" if reference_dir.is_empty() else "PASS"])
	quit(0)
