class_name UrgalRuntimeTrace
extends RefCounted

## Optional test transport. The observing runner supplies a fresh directory
## and a verified source tree ID; the writer does not authenticate the build.
## Gameplay must not read, branch on, or wait for trace records.
const DIRECTORY_ENV := "URGAL_RUNTIME_TRACE_DIR"
const BUILD_ENV := "URGAL_RUNTIME_TRACE_BUILD"
const EVENTS_ENV := "URGAL_RUNTIME_TRACE_EVENTS"
const BASENAME := "runtime.jsonl"
const TOKEN_CHARS := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-"
const HEX := "0123456789abcdef"

var _file: FileAccess
var _first_event_usec := -1
var _events := PackedStringArray()


static func _token(value: String, alphabet: String, limit: int) -> bool:
	if value.is_empty() or value.length() > limit:
		return false
	for character in value:
		if not alphabet.contains(character):
			return false
	return true


static func _is_local_trace_path(path: String, windows: bool) -> bool:
	if path.simplify_path() != path:
		return false
	if path.begins_with("/"):
		return not path.begins_with("//")
	return windows and path.length() >= 3 and path.substr(1, 2) == ":/" \
		and "abcdefghijklmnopqrstuvwxyz".contains(path[0].to_lower())


static func begin(adapter: String) -> UrgalRuntimeTrace:
	var directory := OS.get_environment(DIRECTORY_ENV)
	if directory.is_empty():
		return null
	var build := OS.get_environment(BUILD_ENV)
	if build.length() != 40 or not _token(build, HEX, 40) or not _token(adapter, TOKEN_CHARS, 64):
		push_warning("Runtime trace requires a verified Git tree ID and adapter token.")
		return null
	if not _is_local_trace_path(directory, OS.has_feature("windows")):
		push_warning("Runtime trace requires an absolute local directory.")
		return null
	var selection := OS.get_environment(EVENTS_ENV)
	var events := PackedStringArray() if selection.is_empty() else selection.split(",")
	if events.size() > 32:
		return null
	for event in events:
		if not _token(event, TOKEN_CHARS, 64) or events.count(event) != 1:
			push_warning("Runtime trace requires unique event tokens.")
			return null
	var output := directory.path_join(BASENAME)
	var folder := DirAccess.open(directory)
	if folder == null or folder.is_link(BASENAME) or folder.file_exists(BASENAME) or folder.dir_exists(BASENAME):
		push_warning("Runtime trace requires a fresh output file in the run directory.")
		return null
	var file := FileAccess.open(output, FileAccess.WRITE)
	if file == null:
		push_warning("Runtime trace output is unavailable.")
		return null
	var sink := UrgalRuntimeTrace.new()
	sink._file = file
	sink._events = events
	sink._write({"schema": 1, "adapter": adapter, "fingerprint": build, "status": "ready"})
	return sink if sink._file != null else null


func accepts(event: String) -> bool:
	return _file != null and (_events.is_empty() or _events.has(event))


func accepts_explicit(event: String) -> bool:
	return _file != null and _events.has(event)


func record(event: String, fields: Dictionary) -> void:
	if not accepts(event) or not _token(event, TOKEN_CHARS, 80) or fields.size() > 16:
		return
	for key in fields:
		if not key is String or not _token(key, TOKEN_CHARS, 64):
			return
		var value: Variant = fields[key]
		if not (value is bool or value is int or (value is String and _token(value, TOKEN_CHARS, 128))):
			return
	var now := Time.get_ticks_usec()
	if _first_event_usec < 0:
		_first_event_usec = now
	_write({"event": event, "t_us": now - _first_event_usec, "fields": fields})


func finish() -> void:
	if _file != null:
		_write({"end": true})
		_close()


func _write(row: Dictionary) -> void:
	_file.store_line(JSON.stringify(row))
	_file.flush()
	if _file.get_error() != OK:
		_close() # Never pretend a failed stream reached its terminal record.


func _close() -> void:
	if _file != null:
		_file.close()
		_file = null
