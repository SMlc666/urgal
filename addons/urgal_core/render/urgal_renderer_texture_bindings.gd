class_name UrgalRendererTextureBindings
extends RefCounted

const _TexturePacket := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const _TextureCapture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")

## One renderer/device lifetime owns its logical bindings and monotonically
## allocated entry IDs. A native stream owns immutable texture payloads;
## different device consumers never share these mutable binding entries.
## The renderer owns the actual RID cache and its thread policy. Retirement
## callbacks are supplied per operation, never retained here.
var _textures: Dictionary = {}
var _auxiliary_tables: Array[Dictionary] = []
var _owner := RefCounted.new()
var _native_capture := _TextureCapture.new()
var _native_packet_source: RefCounted = _native_capture.source()
var _native_packet: _TexturePacket
var _native_entries: Dictionary = {}
var _next_texture_id := 0


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


## Trusted renderer-only borrowed entries, for reading/uploading the exact
## payload. Do not write bindings or their internal pixels through this view.
func render_entries() -> Dictionary:
	return _textures


func current_packet() -> _TexturePacket:
	return _native_packet


## The current device cache may borrow both bound entries and as-yet
## unpublished staged render targets, but never another binding epoch's ID.
func owns_entry(entry: Dictionary) -> bool:
	return entry.get("_binding_owner") == _owner and entry.get("id") is int \
		and entry.id > 0 and entry.get("refs") is int and entry.refs >= 0


## The engine retains its independent target/history policy; its auxiliary
## name table is still part of this one binding owner's reference space.
func create_auxiliary_table() -> Dictionary:
	var table: Dictionary = {}
	_auxiliary_tables.append(table)
	return table


func _owns_table(table: Dictionary) -> bool:
	if is_same(table, _textures):
		return true
	for candidate: Dictionary in _auxiliary_tables:
		if is_same(candidate, table):
			return true
	return false


## Reset all logical binding tables in place as one device cache clear.
## The renderer clears its actual device RIDs, not these logical entries
## individually. Preserve borrowed table identity and never reuse entry IDs.
## This invalidates pre-reset entries even if a caller still retains one.
func reset_device_bindings() -> void:
	_textures.clear()
	for table: Dictionary in _auxiliary_tables:
		table.clear()
	_owner = RefCounted.new()
	_native_packet = null
	_native_entries.clear()
	_native_capture = _TextureCapture.new()
	_native_packet_source = _native_capture.source()


func create_entry(width: int, height: int, rgba8: PackedByteArray) -> Dictionary:
	_next_texture_id += 1
	return {"width": width, "height": height, "rgba8": rgba8.duplicate(), "id": _next_texture_id,
		"refs": 0, "_binding_owner": _owner}


## Internal renderer-owned auxiliary binding tables (for example a compositor's
## target history) use the same local IDs and lifetime accounting. A foreign or
## pre-reset entry cannot accidentally retire a RID in this device's cache.
func bind_owned_entry(table: Dictionary, name: String, entry: Dictionary, retire := Callable()) -> bool:
	if not _owns_table(table):
		return false
	var old: Dictionary = table.get(name, {})
	if (not old.is_empty() and (not owns_entry(old) or old.refs <= 0)) \
			or (not entry.is_empty() and not owns_entry(entry)):
		return false
	if is_same(old, entry):
		return true
	if not old.is_empty():
		old.refs -= 1
		if old.refs == 0 and retire.is_valid():
			retire.call(int(old.id))
	if entry.is_empty():
		table.erase(name)
	else:
		table[name] = entry
		entry.refs += 1
	return true


func register_texture(key: String, width: int, height: int, rgba8: PackedByteArray, alias := "", retire := Callable()) -> Dictionary:
	if key.is_empty():
		return _fail("register_texture: empty key")
	if width <= 0 or height <= 0:
		return _fail("register_texture: invalid dimensions %dx%d" % [width, height])
	var expected: int = width * height * 4
	if rgba8.size() != expected:
		return _fail("register_texture: byte size %d != expected %d" % [rgba8.size(), expected])
	var entry := create_entry(width, height, rgba8)
	for name: String in [key] if alias.is_empty() or alias == key else [key, alias]:
		bind_owned_entry(_textures, name, entry, retire)
	return {"ok": true}


## An explicit renderer consumer starts with a fresh stream token, not a
## native host instance. Never replace an active stream implicitly.
func bind_native_texture_stream(source: RefCounted) -> bool:
	if source == null or _native_packet != null or not _native_entries.is_empty():
		return false
	_native_packet_source = source
	return true


## Local/device bindings are separate from the immutable CPU payload. Aliases
## share one local allocation; a second renderer can consume the same packet
## without another host read or pixel copy, but never shares the device IDs.
func apply_native_texture_packet(packet: _TexturePacket, retire := Callable()) -> Dictionary:
	if packet == null or not packet.belongs_to(_native_packet_source) \
			or (_native_packet != null and packet.sequence() <= _native_packet.sequence()):
		return _fail("Wrong native texture packet owner or stale sequence")
	var next: Dictionary = {}
	var entries: Dictionary = {}
	for name: String in packet.names():
		var record := packet._entry_for_renderer(name)
		var descriptor := record.descriptor()
		var key: String = descriptor.native_key
		var entry: Dictionary = entries.get(key, {})
		if entry.is_empty():
			entry = _native_entries.get(key, {})
			if entry.is_empty() or entry.refs <= 0 or not is_same(entry.packet_record, record):
				_next_texture_id += 1
				# This internal borrow feeds only existing read-only shader/upload
				# paths. Never expose it through packet inspection or modify it.
				entry = {"width": descriptor.width, "height": descriptor.height, "rgba8": record._borrow_for_renderer(),
					"native_key": key, "packet_record": record, "id": _next_texture_id, "refs": 0, "_binding_owner": _owner}
			entries[key] = entry
		next[name] = entry
	for name: String in next:
		bind_owned_entry(_textures, name, next[name], retire)
	for name: String in _textures.keys():
		if not next.has(name) and _textures[name].has("native_key"):
			bind_owned_entry(_textures, name, {}, retire)
	_native_entries = entries
	_native_packet = packet
	return {"ok": true}


## The existing synchronous path uses that same immutable capture/consumer
## protocol. `uploaded` still counts only actual newly transferred host views.
func replace_native_texture_frame(host: Object, aliases_by_hash: Dictionary, expected_frame_index := -1, retire := Callable()) -> Dictionary:
	if _native_packet_source != _native_capture.source():
		return _fail("Explicit native texture stream requires immutable packet handoff")
	var captured := _native_capture.capture(host, aliases_by_hash, expected_frame_index)
	if not captured.ok: return captured
	var applied := apply_native_texture_packet(captured.packet, retire)
	if not applied.ok: return applied
	return {"ok": true, "uploaded": captured.uploaded}
