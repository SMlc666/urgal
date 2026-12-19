extends RefCounted
## This is a separately versioned port file, not the legacy SRSys table.
## The SHA of the exact script image namespaces the native (script, operand) pair.
const FILE := "SRAuthoredRead-v1.dat"
const LOCK := FILE + ".lock"
const MAGIC := "UHR1"
const DIGEST_BYTES := 32
const ENTRY_BYTES := DIGEST_BYTES + 4
const MAX_ENTRIES := 262144
const HEADER_BYTES := 8

var _observed: Dictionary = {} # Valid committed keys last seen on disk.
var _pending: Dictionary = {} # Actual newly completed reads not yet persisted.
var _profile := ""
var _seen_file := false
var _can_write := true
var dirty: bool:
	get: return not _pending.is_empty()


static func key_for(image_sha: PackedByteArray, sid: int, operand: int) -> String:
	if image_sha.size() != DIGEST_BYTES or not (sid >= 0 and sid <= 0xffff and operand > 0 and operand <= 0xffff):
		return ""
	var packed := image_sha.duplicate()
	packed.resize(ENTRY_BYTES)
	packed.encode_u32(DIGEST_BYTES, (sid << 16) | operand)
	return packed.hex_encode()


func has_key(key: String) -> bool:
	return _observed.has(key) or _pending.has(key)


func mark_key(key: String) -> void:
	if key.length() != ENTRY_BYTES * 2 or has_key(key) or _observed.size() + _pending.size() >= MAX_ENTRIES:
		return
	var packed := key.hex_decode()
	if packed.size() != ENTRY_BYTES or (packed.decode_u32(DIGEST_BYTES) & 0xffff) == 0 or packed.hex_encode() != key:
		return
	_pending[key] = true


static func _profile_for(saves: UrgalSaveSandbox) -> String:
	return "" if saves == null else ProjectSettings.globalize_path(saves.get_game_dir()).simplify_path()


func load_from(saves: UrgalSaveSandbox) -> void:
	_observed.clear()
	_pending.clear()
	_profile = _profile_for(saves)
	_seen_file = false
	_can_write = true
	if _profile.is_empty():
		return
	var disk := _snapshot()
	if disk.error != OK:
		# Unrecognized file stays untouched until a deliberate new profile load.
		_can_write = false
		return
	_observed = disk.entries
	_seen_file = disk.present


func refresh_from(saves: UrgalSaveSandbox) -> Error:
	if not _owns(saves):
		return ERR_UNAVAILABLE
	var disk := _snapshot()
	var err := _validate_current(disk)
	if err != OK:
		return err
	_adopt(disk.entries, disk.present)
	return OK


func is_same_profile(saves: UrgalSaveSandbox) -> bool:
	return not _profile.is_empty() and _profile == _profile_for(saves)


func _owns(saves: UrgalSaveSandbox) -> bool:
	return _can_write and is_same_profile(saves)


func _validate_current(disk: Dictionary) -> Error:
	if disk.error != OK:
		return disk.error
	# A valid peer may add entries, but cannot erase an already observed one.
	# A removal/reset outside this protocol requires the user to restart, not a
	# stale instance resurrecting a deliberately deleted valid file.
	if _seen_file and not disk.present:
		return ERR_INVALID_DATA
	for key in _observed:
		if not disk.entries.has(key):
			return ERR_INVALID_DATA
	return OK


func _adopt(keys: Dictionary, present: bool) -> void:
	_observed = keys
	_seen_file = present
	for key in _pending.keys():
		if keys.has(key):
			_pending.erase(key)


func _snapshot() -> Dictionary:
	var dir := DirAccess.open(_profile)
	if dir == null:
		return {"error": ERR_CANT_OPEN}
	if dir.is_link(FILE) or dir.dir_exists(FILE):
		return {"error": ERR_INVALID_DATA}
	if not dir.file_exists(FILE):
		return {"error": OK, "present": false, "raw": PackedByteArray(), "entries": {}}
	var path := _profile.path_join(FILE)
	var min_size := HEADER_BYTES + DIGEST_BYTES
	# Bound by stat before fopen as well: an obvious non-file/oversized
	# replacement (e.g. a FIFO reporting size zero on Unix) is never opened.
	var size := FileAccess.get_size(path)
	if size < min_size or size > min_size + MAX_ENTRIES * ENTRY_BYTES:
		return {"error": ERR_FILE_CORRUPT}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() != size:
		return {"error": ERR_FILE_CANT_READ}
	var raw := file.get_buffer(size)
	if raw.size() != size or file.get_length() != size:
		return {"error": ERR_FILE_CANT_READ}
	var body := raw.slice(0, -DIGEST_BYTES)
	if body.slice(0, 4).get_string_from_ascii() != MAGIC or HySaveFormat.slot_digest(body) != raw.slice(-DIGEST_BYTES):
		return {"error": ERR_FILE_CORRUPT}
	var count := body.decode_u32(4)
	if count > MAX_ENTRIES or body.size() != HEADER_BYTES + count * ENTRY_BYTES:
		return {"error": ERR_FILE_CORRUPT}
	var keys := {}
	for i in count:
		var off := HEADER_BYTES + i * ENTRY_BYTES
		var key := body.slice(off, off + ENTRY_BYTES).hex_encode()
		if (body.decode_u32(off + DIGEST_BYTES) & 0xffff) == 0 or keys.has(key):
			return {"error": ERR_FILE_CORRUPT}
		keys[key] = true
	return {"error": OK, "present": true, "raw": raw, "entries": keys}


func flush(saves: UrgalSaveSandbox) -> Error:
	if not dirty:
		return OK
	if not _owns(saves):
		return ERR_UNAVAILABLE
	var lock := _profile.path_join(LOCK)
	# A single mkdir is exclusive on the supported local filesystems. Never
	# adopt/delete a preexisting lock (including after a process crash).
	var acquired := DirAccess.make_dir_absolute(lock)
	if acquired != OK:
		return acquired
	var err := _flush_locked()
	var unlocked := DirAccess.remove_absolute(lock)
	return err if err != OK else unlocked


func _flush_locked() -> Error:
	var disk := _snapshot()
	var err := _validate_current(disk)
	if err != OK:
		return err
	var union: Dictionary = disk.entries.duplicate()
	union.merge(_pending)
	if union.size() > MAX_ENTRIES:
		return ERR_OUT_OF_MEMORY
	if union.size() == disk.entries.size():
		_adopt(union, disk.present)
		return OK
	var entries := union.keys()
	entries.sort()
	var body := MAGIC.to_ascii_buffer()
	body.resize(HEADER_BYTES + ENTRY_BYTES * entries.size())
	body.encode_u32(4, entries.size())
	# The on-disk format is a sorted set; allocate once, not one copy per row.
	for i in entries.size():
		var encoded := String(entries[i]).hex_decode()
		for j in ENTRY_BYTES:
			body[HEADER_BYTES + ENTRY_BYTES * i + j] = encoded[j]
	body.append_array(HySaveFormat.slot_digest(body))
	var target := _profile.path_join(FILE)
	var tmp := "%s.%d.%d.%d.tmp" % [target, OS.get_process_id(), get_instance_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var stored := file.store_buffer(body)
	file.flush()
	err = file.get_error()
	file.close()
	if err == OK and (not stored or FileAccess.get_size(tmp) != body.size()):
		err = ERR_FILE_CANT_WRITE
	if err == OK:
		# Cooperating writers cannot change the file under our lock. This
		# additional check notices replacements we can see from external tools;
		# it isn't a filesystem compare-and-swap against unrelated processes.
		var before := _snapshot()
		err = before.error
		if err == OK and (before.present != disk.present or before.raw != disk.raw):
			err = ERR_BUSY
	if err == OK:
		err = UrgalSaveSandbox.replace_prepared_file(tmp, target)
	if err == OK:
		_adopt(union, true)
	else:
		DirAccess.remove_absolute(tmp)
	return err
