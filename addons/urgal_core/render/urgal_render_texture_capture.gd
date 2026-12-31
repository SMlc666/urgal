class_name UrgalRenderTextureCapture
extends RefCounted

const _Packet := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")

## A capture stream lives on the native owner's thread. Its distinct token is
## the only ownership identity sent with a packet; the host stays at the call
## site. The retained previous packet is bounded to one complete frame.
var _thread_id := OS.get_thread_caller_id()
var _source := RefCounted.new()
var _previous: _Packet
var _host: WeakRef
var _sequence := 0
var _reuse_verified_native_duplicates := false

## Independent duplicate allocations require the native owner capability
## and an advancing generation in addition to this caller's opt in.
func _init(reuse_verified_native_duplicates := false) -> void:
	_reuse_verified_native_duplicates = reuse_verified_native_duplicates

func source() -> RefCounted: return _source

func capture(host: Object, aliases_by_hash: Dictionary, expected_frame_index := -1) -> Dictionary:
	if OS.get_thread_caller_id() != _thread_id:
		return {"ok": false, "error": "Native texture capture requires its owner thread"}
	if host == null or (_host != null and _host.get_ref() != host):
		return {"ok": false, "error": "Native texture capture cannot replace its owned host"}
	var result := _Packet._capture_complete(host, aliases_by_hash,
		_source, _sequence + 1, _previous, expected_frame_index, _reuse_verified_native_duplicates)
	if result.ok:
		if _host == null: _host = weakref(host)
		_previous = result.packet
		_sequence += 1
	return result


## Same owned renderer stream, but explicit synchronous script bitmap
## callbacks borrow their own immutable packet. They are not a replacement
## native host or ordinary retained descriptor; always read their bytes.
func capture_bitmap_work(source: Object,generation:int)->Dictionary:
	if OS.get_thread_caller_id()!=_thread_id or source==null or generation<=0:
		return {"ok":false,"error":"Foreign script bitmap texture work"}
	var result:=_Packet._capture_complete(source,{},_source,_sequence+1,null,generation,false)
	if result.ok:_sequence+=1
	return result
