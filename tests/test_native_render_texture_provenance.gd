extends SceneTree

const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const IR_DIRTY := 2

class BadRows extends RefCounted:
	var rows: Array[Dictionary] = []
	var reads := 0
	func get_frame_index() -> int: return 1
	func is_instance_active() -> bool: return true
	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(index: int) -> String: return "img_"+rows[index].key
	func get_render_ir_texture_hash(index: int) -> String: return rows[index].key
	func get_render_ir_texture_width(_index: int) -> int: return 1
	func get_render_ir_texture_height(_index: int) -> int: return 1
	func get_render_ir_texture_provenance(index: int) -> String: return rows[index].stamp
	func get_render_ir_texture_rgba8(index: int) -> PackedByteArray:
		reads+=1
		return rows[index].rgba


func _initialize() -> void:
	call_deferred("_run")


func _validate_untrusted_peers() -> bool:
	var source := Capture.new()
	var host := BadRows.new()
	var key := "000000000000001a"
	var name := "img_"+key
	var red := PackedByteArray([19,0,0,255])
	var green := PackedByteArray([0,23,0,255])
	host.rows=[{"key":key,"stamp":"1:1","rgba":red}]
	var first := source.capture(host,{},1)
	if not first.ok or first.uploaded!=1 or host.reads!=1: return false
	var verified := source.capture(host,{},1)
	if not verified.ok or verified.uploaded!=0 or host.reads!=1: return false
	# A legacy label cannot force reusing the old payload after a real token change.
	host.rows=[{"key":key,"stamp":"1:2","rgba":green}]
	var changed := source.capture(host,{},1)
	if not changed.ok or changed.uploaded!=1 or host.reads!=2 or changed.packet.copy_rgba8(name)!=green \
			or first.packet.copy_rgba8(name)!=red: return false
	host.rows.append({"key":key,"stamp":"1:3","rgba":green})
	var equal_alias := source.capture(host,{},1)
	if not equal_alias.ok or equal_alias.uploaded!=1 or equal_alias.packet.copy_rgba8(name)!=green: return false
	host.rows[1].rgba=red
	if source.capture(host,{},1).ok: return false
	host.rows[1]={"key":"000000000000001b","stamp":"1:2","rgba":green}
	if source.capture(host,{},1).ok: return false
	host.rows[1]={"key":key,"stamp":"","rgba":green}
	if source.capture(host,{},1).ok: return false
	host.rows[1].stamp="1:18446744073709551616"
	if source.capture(host,{},1).ok: return false
	host.rows.resize(1)
	var retained := source.capture(host,{},1)
	return retained.ok and retained.uploaded==0 and retained.packet.sequence()==equal_alias.packet.sequence()+1 \
		and retained.packet.copy_rgba8(name)==green


# Independent view of the actual native receipt, not a substitute for the
# existing byte/provenance/owner checks below. Current authored fixtures
# have one 32-byte descriptor and ordinary positive stamp numbers.
func _single_receipt_matches(host:Object, frame:int, receipt:PackedByteArray) -> bool:
	if receipt.size()!=48 or receipt.slice(0,4)!="UTR1".to_utf8_buffer() \
			or receipt.decode_u32(4)!=1 or host.get_render_ir_texture_count()!=1: return false
	var stamp:=String(host.get_render_ir_texture_provenance(0)).split(":")
	var key:=String(host.get_render_ir_texture_hash(0)).hex_decode()
	key.reverse()
	return stamp.size()==2 and str(receipt.decode_u64(8))==stamp[0] \
		and str(receipt.decode_u64(32))==stamp[1] and receipt.slice(40,48)==key \
		and receipt.decode_u32(16)==host.get_render_ir_texture_id(0) \
		and receipt.decode_u32(20)==host.get_render_ir_texture_width(0) \
		and receipt.decode_u32(24)==host.get_render_ir_texture_height(0) \
		and receipt.decode_u32(28)>=4*receipt.decode_u32(20) \
		and host.get_render_ir_texture_descriptor_receipt(frame+1).is_empty()


func _native(args: PackedStringArray) -> bool:
	var family := args[2]
	var ethornell := family=="ethornell"
	var dimensions := Vector2i(800,600) if ethornell else Vector2i(160,120)
	for subdir: String in ["first","second"]:
		if DirAccess.make_dir_recursive_absolute(args[3].path_join(subdir))!=OK: return false
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	if host==null or not host.load_core(args[0]) or host.get_core_name()!="urgal_"+family+"_core" \
			or not host.has_method("get_render_ir_texture_provenance") \
			or not host.has_method("get_render_ir_texture_descriptor_receipt"):
		return false
	if ethornell and not host.exclude_base_resource("patches/blue"): return false
	if not host.create_instance(args[1],args[3].path_join("first"),1,dimensions.x,dimensions.y):
		printerr("Real native fixture create: ",host.get_last_error())
		return false
	var capture := Capture.new()
	var consumer := Bindings.new()
	var other := Bindings.new()
	var flags := int(host.step(16,16))
	var generation := int(host.get_frame_index())
	var no_receipt_before:bool=host.get_render_ir_texture_descriptor_receipt(generation).is_empty()
	var red_ir := String(host.acquire_render_ir_json())
	var red_receipt:PackedByteArray=host.get_render_ir_texture_descriptor_receipt(generation)
	var foreign_thread:=Thread.new()
	if foreign_thread.start(func()->PackedByteArray:return host.get_render_ir_texture_descriptor_receipt(generation))!=OK:
		host.destroy_instance();return false
	var foreign_receipt:PackedByteArray=foreign_thread.wait_to_finish()
	var red_stamp := String(host.get_render_ir_texture_provenance(0))
	var red_key := String(host.get_render_ir_texture_key(0))
	var raw_red: PackedByteArray = host.get_render_ir_texture_rgba8(0)
	var first := capture.capture(host,{},generation)
	var optional_capture:=Capture.new(true)
	var optional_first:=optional_capture.capture(host,{},generation)
	var optional_same:=optional_capture.capture(host,{},generation)
	var alias_capture:=Capture.new(true)
	var aliases:Dictionary={String(host.get_render_ir_texture_hash(0)):PackedStringArray(["authored_alias"])}
	var alias_first:=alias_capture.capture(host,aliases,generation)
	var ok: bool = (flags & IR_DIRTY)!=0 and generation==1 and not red_ir.is_empty() \
		and red_stamp.contains(":") and not raw_red.is_empty() and first.ok and first.uploaded==1 \
		and not first.descriptor_receipt_reused and no_receipt_before and foreign_receipt.is_empty() \
		and _single_receipt_matches(host,generation,red_receipt) \
		and optional_first.ok and optional_same.ok and not optional_first.descriptor_receipt_reused \
		and not optional_same.descriptor_receipt_reused and optional_same.packet.copy_rgba8(red_key)==raw_red \
		and alias_first.ok and not alias_first.descriptor_receipt_reused \
		and alias_first.packet._native_descriptor_receipt.is_empty() \
		and alias_first.packet.copy_rgba8("authored_alias")==raw_red \
		and not optional_first.packet.shares_exact_owned_payloads(first.packet,capture.source())
	if ok:
		ok=consumer.bind_native_texture_stream(capture.source()) and consumer.apply_native_texture_packet(first.packet).ok \
			and not other.apply_native_texture_packet(first.packet).ok and first.packet.copy_rgba8(red_key)==raw_red
		ok=ok and String(host.acquire_render_ir_json())==red_ir and String(host.get_render_ir_texture_provenance(0))==red_stamp \
			and host.get_render_ir_texture_descriptor_receipt(generation)==red_receipt
		var repeated := capture.capture(host,{},generation)
		ok=ok and repeated.ok and repeated.uploaded==0 and repeated.packet.copy_rgba8(red_key)==raw_red \
			and consumer.apply_native_texture_packet(repeated.packet).ok and not consumer.apply_native_texture_packet(first.packet).ok
	if not ok:
		printerr("Same actual native lease with fresh ABI borrow did not verify/exactly reuse")
		host.destroy_instance()
		return false

	# Ordinary input drives the real runtime to a different material.
	if not host.push_input_event(3,13,0.,0.,1):
		host.destroy_instance(); return false
	var second_flags := int(host.step(16,32))
	var before_second := int(host.get_frame_index())
	if not ethornell:
		if not host.push_input_event(3,13,0.,0.,0):
			host.destroy_instance(); return false
		second_flags=int(host.step(16,48))
		before_second=int(host.get_frame_index())
	var stale := capture.capture(host,{},before_second)
	var optional_stale:=optional_capture.capture(host,{},before_second)
	ok=before_second>generation and not stale.ok and not optional_stale.ok \
		and String(host.get_render_ir_texture_provenance(0))=="unavailable" \
		and host.get_render_ir_texture_descriptor_receipt(generation).is_empty() \
		and host.get_render_ir_texture_descriptor_receipt(before_second).is_empty() \
		and (second_flags & IR_DIRTY)!=0
	var green_ir := String(host.acquire_render_ir_json())
	var green_receipt:PackedByteArray=host.get_render_ir_texture_descriptor_receipt(before_second)
	var green_stamp := String(host.get_render_ir_texture_provenance(0))
	var green_key := String(host.get_render_ir_texture_key(0))
	var raw_green: PackedByteArray = host.get_render_ir_texture_rgba8(0)
	var next := capture.capture(host,{},before_second)
	var optional_next:=optional_capture.capture(host,{},before_second)
	ok=ok and optional_next.ok and not optional_next.descriptor_receipt_reused \
		and optional_next.uploaded==1 and optional_next.packet.copy_rgba8(green_key)==raw_green \
		and optional_first.packet.copy_rgba8(red_key)==raw_red \
		and not green_ir.is_empty() and green_ir!=red_ir and green_stamp.contains(":") \
		and green_stamp!=red_stamp and green_key!=red_key and raw_green!=raw_red and next.ok and next.uploaded==1 \
		and not next.descriptor_receipt_reused and green_receipt!=red_receipt \
		and _single_receipt_matches(host,before_second,green_receipt)
	if ok:
		ok=consumer.apply_native_texture_packet(next.packet).ok and first.packet.copy_rgba8(red_key)==raw_red \
			and next.packet.copy_rgba8(green_key)==raw_green
	host.destroy_instance()
	if not ok:
		printerr("Native transition or stale-frame rejection failed: ",family,
			" flags=",second_flags," stale=",stale.get("ok",false)," fresh=",next.get("ok",false))
		return false

	# Reset of the same C++ wrapper still must not make an old instance's
	# allocation or generation look current when a new native instance opens.
	if ethornell and not host.exclude_base_resource("patches/blue"): return false
	if not host.create_instance(args[1],args[3].path_join("second"),1,dimensions.x,dimensions.y): return false
	var restarted_flags := int(host.step(16,16))
	var restarted_ir := String(host.acquire_render_ir_json())
	var restarted_receipt:PackedByteArray=host.get_render_ir_texture_descriptor_receipt(1)
	var original_again := Capture.new()
	var reopened := original_again.capture(host,{},1)
	ok=ok and (restarted_flags & IR_DIRTY)!=0 and not restarted_ir.is_empty() and reopened.ok and reopened.uploaded==1 \
		and String(host.get_render_ir_texture_provenance(0))!=red_stamp \
		and restarted_receipt!=red_receipt and _single_receipt_matches(host,1,restarted_receipt) \
		and reopened.packet.copy_rgba8(red_key)==raw_red and not consumer.apply_native_texture_packet(reopened.packet).ok
	host.destroy_instance()
	return ok


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=4 or args[2] not in ["ethornell","siglus"] \
			or DirAccess.make_dir_recursive_absolute(args[3])!=OK:
		printerr("Expected real native core, generated game, engine ID and scratch saves")
		quit(2); return
	var ok := _validate_untrusted_peers() and _native(args)
	if ok:
		print("NATIVE_TEXTURE_PACKET_PROVENANCE=PASS ENGINE=",args[2],
			" SAME_ALLOCATION_NO_REREAD EXACT_CHANGED_BYTES STALE_FOREIGN_REFUSED RESET_EPOCH EXACT_ORDERED_RECEIPT")
	else:
		printerr("Real native peer texture provenance failed for ",args[2])
	quit(0 if ok else 1)
