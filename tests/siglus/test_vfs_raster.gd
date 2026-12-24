extends SceneTree

## Generated in the runner's temporary directory; never searches an installed game.
const W := 640
const H := 480
const TILE := 32
const CLOCKS := [0, 16, 33, 50, 100, 250]
const NAMES := ["red_tile", "green_tile", "blue_tile"]
const COLORS := [Color.RED, Color.GREEN, Color.BLUE]

class DiskReader extends RefCounted:
	var root: String
	var rasters := {}

	func _init(directory: String) -> void:
		root = directory

	func vfs_stat(path: String) -> Variant:
		var full := root.path_join(path)
		if DirAccess.dir_exists_absolute(full): return [2, 0, 0, 0]
		if not FileAccess.file_exists(full): return "ENOENT"
		var file := FileAccess.open(full, FileAccess.READ)
		return [1, file.get_length(), 0, 0] if file != null else "EIO"

	func vfs_read_dir(path: String) -> Variant:
		var full := root.path_join(path)
		if not DirAccess.dir_exists_absolute(full):
			return "ENOTDIR" if FileAccess.file_exists(full) else "ENOENT"
		var entries := []
		for name in DirAccess.get_directories_at(full): entries.append_array([2, name])
		for name in DirAccess.get_files_at(full): entries.append_array([1, name])
		return entries

	func vfs_open(path: String) -> Variant:
		var full := root.path_join(path)
		if DirAccess.dir_exists_absolute(full): return "EISDIR"
		if not FileAccess.file_exists(full): return "ENOENT"
		var file := FileAccess.open(full, FileAccess.READ)
		if file == null: return "EIO"
		if path.get_extension() in ["g00", "png", "jpg"]: rasters[path] = true
		return file

func _write_tiles(game: String, ext: String) -> bool:
	var images := game.path_join("g00")
	if DirAccess.make_dir_recursive_absolute(images) != OK: return false
	for i in NAMES.size():
		var path := images.path_join("%s.%s" % [NAMES[i], ext])
		var color: Color = COLORS[i]
		if ext == "g00":
			# Type-0: an LE header followed by groups of eight literal BGR pixels.
			var g00 := FileAccess.open(path, FileAccess.WRITE)
			if g00 == null: return false
			g00.store_8(0)
			g00.store_16(TILE)
			g00.store_16(TILE)
			var groups := (TILE * TILE) >> 3
			g00.store_32(8 + groups * 25)
			g00.store_32(TILE * TILE * 4)
			var literal := PackedByteArray([255])
			for _j in 8: literal.append_array(PackedByteArray([color.b8, color.g8, color.r8]))
			for _j in groups: g00.store_buffer(literal)
			if g00.get_error() != OK: return false
		else:
			var image := Image.create_empty(TILE, TILE, false, Image.FORMAT_RGB8)
			image.fill(color)
			var result := image.save_png(path) if ext == "png" else image.save_jpg(path)
			if result != OK: return false
	return true

func _capture(host: Object) -> Array:
	var frames := []
	var previous := 0
	for t: int in CLOCKS:
		var flags := int(host.call("step", t - previous, t))
		previous = t
		var rgba: PackedByteArray = host.call("acquire_framebuffer_rgba8")
		if flags < 0 or host.call("get_framebuffer_width") != W or host.call("get_framebuffer_height") != H or rgba.size() != W * H * 4:
			return []
		if not String(host.call("pop_message_box")).is_empty(): return []
		# Independent visual witness: the three distinct authored tiles appear in order.
		var mask := 0
		for i in NAMES.size():
			var p := (48 * W + 48 + 64 * i) * 4
			if rgba[p + i] > 192 and rgba[p + (i + 1) % 3] < 64 and rgba[p + (i + 2) % 3] < 64:
				mask |= 1 << i
		frames.append([flags, mask, rgba])
	return frames

func _check(host: Object, game: String, ext: String) -> bool:
	if not _write_tiles(game, ext) or not host.call("create_instance", game, "", 0, W, H):
		printerr(ext, ": physical fixture did not load: ", host.call("get_last_error"), " ", host.call("pop_message_box"))
		return false
	var physical := _capture(host)
	host.call("destroy_instance")
	if physical.size() != CLOCKS.size(): return false
	var phases := []
	for frame: Array in physical:
		if phases.is_empty() or phases.back() != frame[1]: phases.append(frame[1])
	if phases != [1, 3, 7]:
		printerr(ext, ": missing independent RGB progression, observed ", phases)
		return false
	var provider := DiskReader.new(game)
	if not host.call("create_instance_with_read_provider", provider, "", 0, W, H):
		printerr(ext, ": delegated fixture did not load: ", host.call("get_last_error"), " ", host.call("pop_message_box"))
		return false
	var delegated := _capture(host)
	host.call("destroy_instance")
	if delegated.size() != physical.size(): return false
	var matches := 0
	for i in physical.size():
		if physical[i] == delegated[i]: matches += 1
	print("%s: full CPU RGBA + flags %d/%d, physical RGB phases %s" % [ext, matches, physical.size(), phases])
	for name in NAMES:
		if not provider.rasters.has("g00/%s.%s" % [name, ext]):
			printerr(ext, ": missing delegated raster: ", name)
			return false
	return matches == physical.size()

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	var so := ProjectSettings.globalize_path("res://native/bin/linux/liburgal_siglus_core.so")
	if args.size() != 1 or host == null or not host.call("load_core", so) or host.call("get_core_name") != "urgal_siglus_core":
		printerr("Expected generated fixture root and production Siglus library")
		quit(1)
		return
	var all_ok := true
	for ext in ["g00", "png", "jpg"]:
		if not _check(host, args[0].path_join(ext), ext): all_ok = false
	if all_ok: print("SIGLUS_READ_PROVIDER=GENERATED_RASTER_MATCH")
	quit(0 if all_ok else 1)
