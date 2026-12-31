class_name UrgalNativeBitmapWork
extends RefCounted

## Explicit native work-bitmap callback. This object has no core reference,
## no ability to step/re-enter the guest, and no independent render device.
const Session=preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const Capture=preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Plan=preload("res://addons/urgal_core/render/urgal_affine_draw_plan.gd")

class Source extends RefCounted:
	var generation:int
	var descriptors:Array
	var payload:PackedByteArray
	func is_instance_active()->bool:return true
	func get_frame_index()->int:return generation
	func get_render_ir_texture_count()->int:return descriptors.size()
	func get_render_ir_texture_key(index:int)->String:return descriptors[index].key
	func get_render_ir_texture_hash(index:int)->String:return descriptors[index].key.substr(4)
	func get_render_ir_texture_width(index:int)->int:return int(descriptors[index].width)
	func get_render_ir_texture_height(index:int)->int:return int(descriptors[index].height)
	func get_render_ir_texture_rgba8(index:int)->PackedByteArray:
		var row:Dictionary=descriptors[index]
		return payload.slice(int(row.offset),int(row.offset)+int(row.bytes))

var _session:Session
var _capture:Capture
var _owner:=OS.get_thread_caller_id()

func _init(session:Session,capture:Capture)->void:
	_session=session
	_capture=capture

func execute_native_bitmap_work(kind:int,id:int,generation:int,width:int,height:int,plan_json:String,rows_json:String,payload:PackedByteArray)->PackedByteArray:
	if OS.get_thread_caller_id()!=_owner or id<=0 or generation<=0 or width<=0 or height<=0 \
			or width>8192 or height>8192 or width*height*4>64*1024*1024:return PackedByteArray()
	var size:=Vector2i(width,height)
	if kind==1:
		if not plan_json.is_empty() or rows_json!="[]" or not payload.is_empty():return PackedByteArray()
		return _session.execute_bitmap_work(id,generation,size,{},null,true)
	if kind!=2 or payload.size()>64*1024*1024:return PackedByteArray()
	var raw:Variant=JSON.parse_string(plan_json)
	var header:=Plan.prepare_handoff(raw,generation)
	if not header.ok or header.size!=size:return PackedByteArray()
	var rows:Variant=JSON.parse_string(rows_json)
	if not rows is Array or rows.size()>512:return PackedByteArray()
	var offset:=0
	for row:Variant in rows:
		if not row is Dictionary or row.size()!=5 or not Plan._content_key(row.get("key")) \
				or not Plan._int(row.get("width"),1,16384) or not Plan._int(row.get("height"),1,16384) \
				or not Plan._int(row.get("offset"),0,payload.size()) or not Plan._int(row.get("bytes"),1,payload.size()):
			return PackedByteArray()
		var bytes:int=int(row.width)*int(row.height)*4
		if int(row.offset)!=offset or int(row.bytes)!=bytes or bytes>payload.size()-offset:return PackedByteArray()
		offset+=bytes
	if offset!=payload.size():return PackedByteArray()
	var source:=Source.new()
	source.generation=generation;source.descriptors=rows;source.payload=payload
	var captured:=_capture.capture_bitmap_work(source,generation)
	if not captured.ok:return PackedByteArray()
	return _session.execute_bitmap_work(id,generation,size,raw,captured.packet,false)
