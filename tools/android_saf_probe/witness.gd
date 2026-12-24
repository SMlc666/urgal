extends RefCounted

## Bounded generated fixture acceptance through the common read-provider ABI.
## The ordinary game launcher is never invoked. No actual game data is copied.
const Sandbox := preload("res://addons/urgal_core/save/save_sandbox.gd")
const MARKER := "urgal-saf-witness-v1.txt"
const MARKER_BYTES := "urgal-saf-witness-v1\n"
const PROBE := "probe/譜面 +%.txt"
const NAMES := ["red_tile", "green_tile", "blue_tile"]
const CLOCKS := [0, 16, 33, 50, 100, 250]
const SIZE := Vector2i(640, 480)
const FILES := [MARKER, "Gameexe.ini", "Scene.pck", "slot.txt", PROBE, "probe/empty.bin",
	"g00/red_tile.g00", "g00/green_tile.g00", "g00/blue_tile.g00"]
const DIRECTORIES := ["g00", "probe", "empty"]
const MAX_FILE := 65536

var report: Dictionary
var last_frame: PackedByteArray
var _host: Object
var _scratch := ""

static func _digest(data: PackedByteArray) -> String:
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK or (not data.is_empty() and hash.update(data) != OK):
		return ""
	return hash.finish().hex_encode()

static func _manifest_sizes(manifest: Variant) -> Dictionary:
	if not manifest is Dictionary or manifest.size() != 2 or manifest.get("schema") != 1 \
			or not manifest.get("files") is Dictionary:
		return {}
	var files: Dictionary = manifest["files"]
	if files.size() != FILES.size():
		return {}
	var sizes := {}
	for name in FILES:
		var entry: Variant = files.get(name)
		if not entry is Dictionary or entry.size() != 2 or not entry.get("sha256") is String \
				or entry["sha256"].length() != 64:
			return {}
		var raw: Variant = entry.get("size")
		if not (raw is int or raw is float) or raw < 0 or raw > MAX_FILE or raw != int(raw):
			return {}
		sizes[name] = int(raw)
	return sizes

static func _read(provider: RefCounted, name: String, expected: int) -> Variant:
	var file: Variant = provider.vfs_open(name)
	if not file is FileAccess:
		return null
	var bytes: PackedByteArray = file.get_buffer(expected) if file.get_length() == expected else PackedByteArray()
	var correct: bool = file.get_length() == expected and bytes.size() == expected and file.get_position() == expected
	file.close()
	return bytes if correct else null

static func _listing(provider: RefCounted, path: String, expected: Dictionary) -> bool:
	var row: Variant = provider.vfs_read_dir(path)
	if not row is Array or row.size() != expected.size() * 2:
		return false
	var found := {}
	for i in range(0, row.size(), 2):
		found[row[i + 1]] = row[i]
	return found == expected

func _read_fixture(provider: RefCounted, manifest: Variant) -> Dictionary:
	report["metadata_reason"] = "trusted_manifest"
	var sizes := _manifest_sizes(manifest)
	if sizes.is_empty():
		return {}
	# Read the tiny unique public marker before touching any possible game
	# filename. Never open an arbitrary installation selected by mistake.
	report["metadata_reason"] = "marker"
	if sizes[MARKER] != MARKER_BYTES.to_utf8_buffer().size() \
			or _read(provider, MARKER, sizes[MARKER]) != MARKER_BYTES.to_utf8_buffer():
		return {}
	report["metadata_reason"] = "root_stat"
	var root: Variant = provider.vfs_stat("")
	if not root is Array or root.size() != 4 or root[0] != 2 or root[1] != 0:
		return {}
	report["metadata_reason"] = "directory_contract"
	if not _listing(provider, "", {MARKER: 1, "Gameexe.ini": 1, "Scene.pck": 1, "slot.txt": 1,
			"g00": 2, "probe": 2, "empty": 2}) \
			or not _listing(provider, "g00", {"red_tile.g00": 1, "green_tile.g00": 1, "blue_tile.g00": 1}) \
			or not _listing(provider, "probe", {"譜面 +%.txt": 1, "empty.bin": 1}) \
			or not _listing(provider, "empty", {}) or provider.vfs_stat("empty/missing") != "ENOENT" \
			or provider.vfs_read_dir(MARKER) != "ENOTDIR" or provider.vfs_open("empty") != "EISDIR" \
			or provider.vfs_stat("../escape") != "EACCES" or provider.vfs_stat("@save/slot.txt") != "EACCES":
		return {}
	var payload := {}
	for i in FILES.size():
		var name: String = FILES[i]
		report["metadata_fixture_ordinal"] = i
		report["metadata_reason"] = "file_stat"
		var stat: Variant = provider.vfs_stat(name)
		if not stat is Array or stat.size() != 4 or stat[0] != 1 or stat[1] != sizes[name]:
			return {}
		report["metadata_reason"] = "file_read_or_digest"
		var bytes: Variant = _read(provider, name, sizes[name])
		if not bytes is PackedByteArray or _digest(bytes) != manifest["files"][name]["sha256"]:
			return {}
		payload[name] = bytes
	report["metadata_reason"] = "pass"
	report.erase("metadata_fixture_ordinal")
	return payload

static func _independent_seek(provider: RefCounted, expected: PackedByteArray) -> bool:
	var a: Variant = provider.vfs_open(PROBE)
	var b: Variant = provider.vfs_open(PROBE)
	var correct := false
	if a is FileAccess and b is FileAccess and a != b and expected.size() == 8192:
		var prefix: PackedByteArray = a.get_buffer(4)
		b.seek(4096)
		var middle: PackedByteArray = b.get_buffer(4)
		b.seek(8188)
		var tail: PackedByteArray = b.get_buffer(4)
		b.seek(0)
		correct = prefix == "PACK".to_utf8_buffer() and middle == "SAF!".to_utf8_buffer() \
			and tail == "DONE".to_utf8_buffer() and b.get_buffer(4) == prefix \
			and a.get_position() == 4 and a.get_buffer(4) == expected.slice(4, 8)
	if a is FileAccess:
		a.close()
	if b is FileAccess:
		b.close()
	return correct

static func _write_owned(path: String, bytes: PackedByteArray) -> bool:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var stored := file.store_buffer(bytes)
	file.close()
	return stored and FileAccess.get_size(path) == bytes.size()

func _capture(keep_last: bool) -> Array:
	var frames := []
	var previous := 0
	var frame_index := int(_host.call("get_frame_index"))
	if frame_index != 0:
		return []
	var phases := []
	for t: int in CLOCKS:
		var flags := int(_host.call("step", t - previous, t))
		previous = t
		var new_index := int(_host.call("get_frame_index"))
		if new_index != frame_index + 1:
			return []
		frame_index = new_index
		var rgba: PackedByteArray = _host.call("acquire_framebuffer_rgba8")
		if flags < 0 or _host.call("get_framebuffer_width") != SIZE.x \
				or _host.call("get_framebuffer_height") != SIZE.y or rgba.size() != SIZE.x * SIZE.y * 4 \
				or not String(_host.call("pop_message_box")).is_empty():
			return []
		var mask := 0
		for i in NAMES.size():
			var p: int = (48 * SIZE.x + 48 + 64 * i) * 4
			if rgba[p + i] > 192 and rgba[p + (i + 1) % 3] < 64 and rgba[p + (i + 2) % 3] < 64:
				mask |= 1 << i
		var digest := _digest(rgba)
		if digest.is_empty():
			return []
		frames.append([frame_index, flags, mask, digest])
		if phases.is_empty() or phases.back() != mask:
			# A changed independent visible phase requires a dirty submission.
			# Idle steps may legitimately keep the same owned CPU frame.
			if (flags & 1) == 0:
				return []
			phases.append(mask)
		if keep_last and t == CLOCKS.back():
			last_frame = rgba
	return frames if phases == [1, 3, 7] else []

func _body(provider: RefCounted, tree: String, manifest: Variant, library: String) -> void:
	var payload := _read_fixture(provider, manifest)
	if payload.is_empty():
		report["metadata"] = "fail"
		return
	report["metadata"] = "pass"
	if not _independent_seek(provider, payload[PROBE]):
		report["read_seek"] = "fail"
		return
	report["read_seek"] = "pass"
	# Only validated generated content is copied to an isolated physical
	# baseline, and only for the same-device CPU comparison.
	_scratch = "user://saf-witness-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if DirAccess.make_dir_absolute(_scratch) != OK:
		_scratch = ""
		report["physical_baseline"] = "fail"
		return
	var game := _scratch.path_join("physical")
	for name in FILES:
		if not _write_owned(game.path_join(name), payload[name]):
			report["physical_baseline"] = "fail"
			return
	var sandbox := Sandbox.new()
	if sandbox.configure_installation("siglus", "saf-witness", tree, _scratch.path_join("saves")) != OK \
			or sandbox.write_bytes_atomic("slot.txt", "SAVED".to_utf8_buffer()) != OK \
			or sandbox.read_bytes("slot.txt") != "SAVED".to_utf8_buffer() \
			or _read(provider, "slot.txt", 6) != "SOURCE".to_utf8_buffer():
		report["private_save_sandbox"] = "fail"
		return
	report["private_save_sandbox"] = "pass"
	if not ClassDB.class_exists("UrgalCoreHost"):
		report["native_load"] = "fail"
		return
	_host = ClassDB.instantiate("UrgalCoreHost")
	if _host == null or not bool(_host.call("load_core", library)) or _host.call("get_core_name") != "urgal_siglus_core":
		report["native_load"] = "fail"
		return
	report["native_load"] = "pass"
	if not bool(_host.call("create_instance", ProjectSettings.globalize_path(game), "", 0, SIZE.x, SIZE.y)):
		report["physical_baseline"] = "fail"
		return
	var physical := _capture(false)
	_host.call("destroy_instance")
	if physical.size() != CLOCKS.size():
		report["physical_baseline"] = "fail"
		return
	report["physical_baseline"] = "pass"
	if not _host.has_method("create_instance_with_read_provider"):
		report["native_provider_cpu"] = "not_run_legacy_host"
		return
	provider.opened_paths.clear()
	var save_dir := ProjectSettings.globalize_path(sandbox.get_game_dir())
	if not bool(_host.call("create_instance_with_read_provider", provider, save_dir, 0, SIZE.x, SIZE.y)):
		report["native_provider_cpu"] = "fail"
		return
	var observed := _capture(true)
	# Preserve finite failure context before native teardown or grant tests
	# can perform another provider operation.
	var last_error: String = provider.last_error
	var error_counts: Dictionary = provider.error_counts.duplicate()
	_host.call("destroy_instance")
	var read_all: bool = provider.opened_paths.has("Scene.pck")
	for name in NAMES:
		read_all = read_all and provider.opened_paths.has("g00/" + name + ".g00")
	report["native_provider_cpu"] = "pass" if read_all and observed == physical else "fail"
	report["cpu_frames"] = observed.size()
	if report["native_provider_cpu"] == "pass":
		report["cpu_frame_matches"] = physical.size()
	else:
		report["provider_last_error"] = last_error
		report["provider_error_counts"] = error_counts

func _cleanup() -> bool:
	if _scratch.is_empty():
		return true
	# Only this run's newly created app-private directory can be removed,
	# never the selected content tree, and never across symlinks.
	return _remove_owned(_scratch)

static func _remove_owned(path: String) -> bool:
	var dir := DirAccess.open(path)
	if dir == null:
		return false
	for name in dir.get_files():
		if dir.is_link(name) or DirAccess.remove_absolute(path.path_join(name)) != OK:
			return false
	for name in dir.get_directories():
		if dir.is_link(name) or not _remove_owned(path.path_join(name)):
			return false
	return DirAccess.remove_absolute(path) == OK

func run(provider: RefCounted, tree: String, trusted_manifest: Variant, library: String) -> Dictionary:
	report = {"schema": 1, "metadata": "not_run", "metadata_reason": "not_run", "read_seek": "not_run", "private_save_sandbox": "not_run",
		"native_save_callback": "not_run", "native_load": "not_run", "physical_baseline": "not_run",
		"native_provider_cpu": "not_run", "cpu_frames": 0, "cpu_frame_matches": 0,
		"descriptor_close": "not_run", "cleanup": "not_run", "provider_seek64": "not_run"}
	last_frame.clear()
	_body(provider, tree, trusted_manifest, library)
	var last_error: String = provider.last_error
	var error_counts: Dictionary = provider.error_counts.duplicate()
	if _host != null:
		_host.call("destroy_instance")
		_host = null
	var leases_closed := true
	for item: WeakRef in provider.opened:
		if item.get_ref() != null:
			leases_closed = false
	report["descriptor_close"] = "not_run" if provider.opened.is_empty() else ("pass" if leases_closed else "fail")
	report["cleanup"] = "pass" if _cleanup() else "fail"
	_scratch = ""
	report["status"] = "pass" if report["native_provider_cpu"] == "pass" and report["descriptor_close"] == "pass" \
		and report["cleanup"] == "pass" else "incomplete"
	if report["status"] != "pass" and not report.has("provider_last_error"):
		report["provider_last_error"] = last_error
		# Includes the intentional negative controls if those phases ran.
		report["provider_error_counts"] = error_counts
	return report
