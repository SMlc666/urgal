class_name UrgalRenderTexturePacket
extends RefCounted

## Complete immutable CPU-side texture view of one captured render frame.
## No native object/lease or device allocation crosses the handoff. Each
## consumer creates its own device bindings; identical content keys share a
## read-only descriptor and one detached RGBA backing inside the packet.

# Same admission limits as the native Render IR texture bridge, not a new
# engine-specific budget (native/src/gdext/core_host_bindings.cpp).
const MAX_TEXTURE_DESCRIPTORS := 512
const MAX_FRAME_RGBA_BYTES := 128 * 1024 * 1024
const _REQUIRED_METHODS := ["get_render_ir_texture_count", "get_render_ir_texture_key",
	"get_render_ir_texture_width", "get_render_ir_texture_height", "get_render_ir_texture_rgba8"]

var _source: RefCounted
var _sequence := 0
var _frame_index := -1
var _by_key: Dictionary = {}
var _bindings: Dictionary = {}
var _descriptor_rows: Array = [] # exact native order: key,width,height,immutable allocation/revision
var _complete_provenance := false
var _native_descriptor_receipt := PackedByteArray()


func belongs_to(source: RefCounted) -> bool:
	return source != null and _source == source and _sequence > 0


func sequence() -> int: return _sequence
func native_frame_index() -> int: return _frame_index
func names() -> Array: return _bindings.keys()


## Byte-identical keys alone are not ownership proof. Require every native
## descriptor to carry the same issued immutable provenance in the exact
## native order, including all independently verified duplicate glyphs.
## Alternate-name bindings are not qualified by this canonical path.
## V1/no-provenance deliberately cannot qualify this optimization.
func shares_exact_owned_payloads(previous: UrgalRenderTexturePacket, source: RefCounted) -> bool:
	if previous == null or not belongs_to(source) or not previous.belongs_to(source) \
			or _sequence <= previous._sequence or previous._frame_index <= 0 or _frame_index <= previous._frame_index \
			or not _complete_provenance or not previous._complete_provenance \
			or _descriptor_rows.is_empty() or _by_key.size() != _bindings.size() \
			or previous._by_key.size() != previous._bindings.size() or previous._bindings.size() != _bindings.size():
		return false
	# A complete matching native receipt creates a new generation of
	# the exact already verified immutable dictionaries and ordered rows.
	if not _native_descriptor_receipt.is_empty() and _native_descriptor_receipt==previous._native_descriptor_receipt \
			and is_same(_descriptor_rows,previous._descriptor_rows) and is_same(_by_key,previous._by_key) \
			and is_same(_bindings,previous._bindings):
		return true
	if previous._descriptor_rows != _descriptor_rows: return false
	for key: String in _bindings:
		var payload: Payload = _bindings[key]
		if payload == null or not is_same(payload,previous._bindings.get(key)):
			return false
	return true


func entry(name: String) -> Dictionary:
	var payload: Payload = _bindings.get(name)
	return payload.descriptor() if payload != null else {}


# PackedByteArray is reference-shared in GDScript, even in a read-only
# Dictionary. Expose only an explicit independent copy for inspection.
func copy_rgba8(name: String) -> PackedByteArray:
	var payload: Payload = _bindings.get(name)
	return payload.copy_rgba8() if payload != null else PackedByteArray()


## Internal renderer path: metadata is immutable and the payload may only be
## borrowed by the audited texture upload/renderer read paths, never modified.
func _entry_for_renderer(name: String) -> Payload: return _bindings.get(name)


class Payload:
	extends RefCounted
	var _descriptor: Dictionary
	var _rgba8: PackedByteArray
	var _provenance: String

	func _init(key: String, width: int, height: int, pixels: PackedByteArray, provenance: String) -> void:
		_provenance = provenance
		_descriptor = {"native_key": key, "width": width, "height": height}
		_descriptor.make_read_only()
		_rgba8 = pixels.duplicate()

	func descriptor() -> Dictionary: return _descriptor
	func copy_rgba8() -> PackedByteArray: return _rgba8.duplicate()
	func _borrow_for_renderer() -> PackedByteArray: return _rgba8


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _same_native_frame(host: Object, expected: int) -> bool:
	if expected < 0: return true
	if not host.has_method("get_frame_index") or (host.has_method("is_instance_active")
			and host.call("is_instance_active") != true):
		return false
	var actual: Variant = host.call("get_frame_index")
	return actual is int and actual == expected


static func _valid_content_hash(value: String) -> bool:
	if value.length()!=16: return false
	for character: String in value:
		if character not in "0123456789abcdef": return false
	return true


static func _valid_provenance(stamp: String) -> bool:
	if stamp.length() < 3 or stamp.length() > 41: return false
	var fields := stamp.split(":")
	if fields.size() != 2: return false
	for field: String in fields:
		if field.is_empty() or field[0] == "0" or field.length() > 20 or (field.length() == 20 and field > "18446744073709551615"):
			return false
		for digit: String in field:
			if digit < "0" or digit > "9": return false
	return true


## The only qualifying source is the actual script-free native owner.
## Its UTR1 receipt is the ordered bounded scalar descriptor table, not
## a hash of that table. An unknown format is just ineligible for reuse.
static func _read_native_descriptor_receipt(host: Object, frame: int) -> PackedByteArray:
	if not host.has_method("get_render_ir_texture_descriptor_receipt"): return PackedByteArray()
	var receipt: Variant=host.call("get_render_ir_texture_descriptor_receipt",frame)
	if not receipt is PackedByteArray or receipt.size()<16 or receipt.size()>16+32*MAX_TEXTURE_DESCRIPTORS \
			or receipt[0]!=85 or receipt[1]!=84 or receipt[2]!=82 or receipt[3]!=49 \
			or receipt.decode_u64(8)==0: return PackedByteArray()
	var count:int=receipt.decode_u32(4)
	return receipt if count>0 and count<=MAX_TEXTURE_DESCRIPTORS and receipt.size()==16+32*count else PackedByteArray()


static func _capture_complete(host: Object, aliases_by_hash: Dictionary, source: RefCounted,
		sequence_id: int, previous: UrgalRenderTexturePacket, expected_frame_index: int,
		allow_verified_native_duplicates := false) -> Dictionary:
	if host == null or source == null or sequence_id <= 0 or expected_frame_index < -1 \
			or (previous != null and (not previous.belongs_to(source) or sequence_id <= previous.sequence()
				or (previous.native_frame_index() >= 0 and expected_frame_index < previous.native_frame_index()))):
		return _fail("Invalid native texture packet owner or sequence")
	for method: String in _REQUIRED_METHODS:
		if not host.has_method(method): return _fail("Missing native Render IR texture method: " + method)
	if not _same_native_frame(host, expected_frame_index):
		return _fail("Native Render IR frame changed before texture capture")
	var by_key: Dictionary = {}
	var bindings: Dictionary = {}
	var transferred := 0
	var frame_bytes := 0
	var has_hash := host.has_method("get_render_ir_texture_hash")
	var has_provenance := host.has_method("get_render_ir_texture_provenance")
	# Only the native bridge itself issues owner-epoch/immutable-token
	# stamps for its exact acquired frame. A script peer can advertise the
	# same methods and counterfeit a stamp but has no such capability.
	# Preserve the existing revalidation contract for ordinary capture,
	# same-frame reacquisition, legacy sources and all script peers.
	var native_owner := allow_verified_native_duplicates and has_provenance \
		and host.is_class("UrgalCoreHost") and host.get_script() == null
	var reuse_native_duplicates := native_owner and previous != null \
		and previous._frame_index > 0 and expected_frame_index > previous._frame_index
	var descriptor_receipt := PackedByteArray()
	if native_owner and expected_frame_index>0 and aliases_by_hash.is_empty():
		descriptor_receipt=_read_native_descriptor_receipt(host,expected_frame_index)
	if reuse_native_duplicates and not descriptor_receipt.is_empty() \
			and previous._complete_provenance and not previous._descriptor_rows.is_empty() \
			and previous._native_descriptor_receipt==descriptor_receipt \
			and previous._by_key.size()==previous._bindings.size():
		if not _same_native_frame(host, expected_frame_index):
			return _fail("Native Render IR frame changed during descriptor receipt")
		var packet := UrgalRenderTexturePacket.new()
		packet._source=source
		packet._sequence=sequence_id
		packet._frame_index=expected_frame_index
		packet._by_key=previous._by_key
		packet._bindings=previous._bindings
		packet._descriptor_rows=previous._descriptor_rows
		packet._complete_provenance=true
		packet._native_descriptor_receipt=descriptor_receipt
		return {"ok":true,"packet":packet,"uploaded":0,"descriptor_receipt_reused":true}
	var provenance_present: Variant = null
	var current_stamp_keys := {}
	var descriptor_rows: Array = []
	var count: Variant = host.call("get_render_ir_texture_count")
	if not count is int or count < 0 or count > MAX_TEXTURE_DESCRIPTORS:
		return _fail("Invalid native Render IR texture count")
	for i in int(count):
		var raw_key: Variant = host.call("get_render_ir_texture_key", i)
		var raw_width: Variant = host.call("get_render_ir_texture_width", i)
		var raw_height: Variant = host.call("get_render_ir_texture_height", i)
		if not raw_key is String or not raw_width is int or not raw_height is int:
			return _fail("Invalid native Render IR texture descriptor at index %d" % i)
		var key: String = raw_key
		var w: int = raw_width
		var h: int = raw_height
		if key.is_empty() or w <= 0 or h <= 0:
			return _fail("Invalid native Render IR texture descriptor at index %d" % i)
		# Match the existing ABI total per descriptor (even duplicate keys),
		# and check the product before any backing read or allocation.
		@warning_ignore("integer_division")
		var remaining_pixels := (MAX_FRAME_RGBA_BYTES - frame_bytes) / 4
		@warning_ignore("integer_division")
		if h > remaining_pixels or w > remaining_pixels / h:
			return _fail("Native Render IR texture frame exceeds the ABI byte budget")
		var expected_bytes := w * h * 4
		frame_bytes += expected_bytes
		var stamp := ""
		var hash_key: Variant = host.call("get_render_ir_texture_hash",i) if has_hash else ""
		if not hash_key is String: return _fail("Invalid native Render IR texture hash")
		if has_provenance:
			var read_stamp: Variant = host.call("get_render_ir_texture_provenance",i)
			if not read_stamp is String or (not read_stamp.is_empty() and (not _valid_provenance(read_stamp) \
					or not has_hash or key != "img_"+hash_key or not _valid_content_hash(hash_key))):
				return _fail("Invalid native Render IR texture provenance")
			stamp = read_stamp
			if provenance_present != null and provenance_present != not stamp.is_empty():
				return _fail("Mixed native Render IR texture provenance")
			provenance_present = not stamp.is_empty()
			if not stamp.is_empty():
				var shape := [key,w,h]
				if current_stamp_keys.get(stamp,shape)!=shape:
					return _fail("Conflicting native texture provenance in one frame")
				current_stamp_keys[stamp] = shape
		var descriptor := [key,w,h,stamp]
		descriptor.make_read_only()
		descriptor_rows.append(descriptor)
		var record: Payload = by_key.get(key)
		var adjacent := record == null
		if adjacent and previous != null:
			var old: Payload = previous._by_key.get(key)
			if old != null and old._provenance == stamp:
				record = old
		if record != null and (record.descriptor().width != w or record.descriptor().height != h):
			return _fail("Native Render IR texture '%s' changed dimensions without changing its content key" % key)
		# Cross-frame reuse requires the same owner-issued allocation when the
		# producer supports it. A current alias claiming the same content key
		# from another allocation must actually have identical pixels.
		# A previously verified duplicate may borrow the same canonical
		# immutable backing only with its own exact same issued descriptor,
		# same source, same ordinal and same canonical Payload identity.
		# Changed stamp/order/canonical allocation still requires a real read.
		var prior_duplicate_verified: bool = reuse_native_duplicates and not adjacent and not stamp.is_empty() \
			and i < previous._descriptor_rows.size() and previous._descriptor_rows[i] == descriptor \
			and is_same(record,previous._by_key.get(key))
		if record == null or (not adjacent and record._provenance != stamp and not prior_duplicate_verified):
			var pixels: Variant = host.call("get_render_ir_texture_rgba8", i)
			if not pixels is PackedByteArray or pixels.size() != expected_bytes:
				return _fail("Native Render IR texture '%s' has an invalid RGBA payload (expected %d bytes)" % [key, expected_bytes])
			if record == null:
				record = Payload.new(key,w,h,pixels,stamp)
			elif pixels != record._borrow_for_renderer():
				return _fail("Native Render IR aliases disagree on immutable texture bytes")
			transferred += 1
		by_key[key] = record
		var names_for_entry := PackedStringArray([key])
		if has_hash:
			var aliases: Variant = aliases_by_hash.get(hash_key, PackedStringArray())
			if not aliases is PackedStringArray: return _fail("Invalid native Render IR aliases")
			names_for_entry.append_array(aliases)
		for name: String in names_for_entry:
			if name.is_empty() or (bindings.has(name) and not is_same(bindings[name], record)):
				return _fail("Ambiguous native Render IR texture binding '%s'" % name)
			bindings[name] = record
	if not _same_native_frame(host, expected_frame_index):
		return _fail("Native Render IR frame changed during texture capture")
	by_key.make_read_only()
	bindings.make_read_only()
	var packet: UrgalRenderTexturePacket = new()
	packet._source = source
	packet._sequence = sequence_id
	packet._frame_index = expected_frame_index
	packet._by_key = by_key
	packet._bindings = bindings
	descriptor_rows.make_read_only()
	packet._descriptor_rows = descriptor_rows
	packet._complete_provenance = provenance_present == true
	# A receipt can become a baseline only after full existing validation
	# of every descriptor/alias byte on this owned acquired frame.
	if packet._complete_provenance and not descriptor_receipt.is_empty() and descriptor_receipt.decode_u32(4)==int(count):
		packet._native_descriptor_receipt=descriptor_receipt
	return {"ok": true, "packet": packet, "uploaded": transferred, "descriptor_receipt_reused":false}
