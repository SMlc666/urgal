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


func belongs_to(source: RefCounted) -> bool:
	return source != null and _source == source and _sequence > 0


func sequence() -> int: return _sequence
func native_frame_index() -> int: return _frame_index
func names() -> Array: return _bindings.keys()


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

	func _init(key: String, width: int, height: int, pixels: PackedByteArray) -> void:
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


static func _capture_complete(host: Object, aliases_by_hash: Dictionary, source: RefCounted,
		sequence_id: int, previous: UrgalRenderTexturePacket, expected_frame_index: int) -> Dictionary:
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
		var record: Payload = by_key.get(key)
		if record == null and previous != null:
			record = previous._by_key.get(key)
		if record == null:
			var pixels: Variant = host.call("get_render_ir_texture_rgba8", i)
			if not pixels is PackedByteArray or pixels.size() != expected_bytes:
				return _fail("Native Render IR texture '%s' has an invalid RGBA payload (expected %d bytes)" % [key, expected_bytes])
			record = Payload.new(key, w, h, pixels)
			transferred += 1
		elif record.descriptor().width != w or record.descriptor().height != h:
			return _fail("Native Render IR texture '%s' changed dimensions without changing its content key" % key)
		by_key[key] = record
		var names_for_entry := PackedStringArray([key])
		if has_hash:
			var hash_key: Variant = host.call("get_render_ir_texture_hash", i)
			if not hash_key is String: return _fail("Invalid native Render IR texture hash")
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
	return {"ok": true, "packet": packet, "uploaded": transferred}
