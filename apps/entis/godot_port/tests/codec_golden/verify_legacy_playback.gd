extends SceneTree
## Runs alongside the candidate's production MEI group decoder and extension.
## Its official frame-hash manifest contains only sequential playback outputs.
const Group = preload("res://scripts/mei_group_decoder.gd")
const INPUT_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"
const LEGACY_PLAYBACK_COUNT := 2519

var _witness: FileAccess
var _pixels_exact := 0
var _references_exact := 0

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or not ClassDB.class_exists("YzkCodec"):
		printerr("Pass unmodified opening.mei, official playback_sha.jsonl and flags (0, 1024, 2048)")
		quit(2)
		return
	var flags := int(args[2])
	_witness = FileAccess.open(args[1], FileAccess.READ)
	if _witness == null or flags not in [0, 1024, 2048] or FileAccess.get_sha256(args[0]) != INPUT_SHA:
		printerr("Unsupported capture mode, asset or manifest")
		quit(2)
		return
	var bytes := FileAccess.get_file_as_bytes(args[0])
	var player: Object = ClassDB.instantiate("YzkCodec")
	var container: Dictionary = player.call("decode_mei", bytes)
	var first: Dictionary = player.call("decode_mei_i_frame", bytes, 0, flags)
	if not container.get("ok", false) or not first.get("ok", false):
		printerr("Unable to open MEI with the candidate")
		quit(2)
		return
	var frames: Array = container.video_frame_info
	var reference: PackedByteArray = first.reference_rgba
	var previous := 0
	var count := 1
	if not _verify(0, first.rgba, reference):
		quit(2)
		return
	while count < frames.size():
		var group := Group.new(previous, reference, 64 * 1024 * 1024)
		if group.step(player, bytes, frames, flags) != Group.READY:
			printerr("Candidate MEI stopped at ", count, ": ", group.error)
			quit(2)
			return
		for item: Dictionary in group.frames:
			var index := int(item.index)
			if index != count:
				printerr("Candidate output index not contiguous")
				quit(2)
				return
			if index < LEGACY_PLAYBACK_COUNT:
				var ref: PackedByteArray = group.next_reference_rgba if index == group.next_anchor_index else item.rgba
				if not _verify(index, item.rgba, ref):
					quit(2)
					return
			count += 1
		previous = group.next_anchor_index
		reference = group.next_reference_rgba
	if count != 2520 or not _witness.get_line().is_empty() or FileAccess.get_sha256(args[0]) != INPUT_SHA:
		printerr("Unexpected witness length, candidate length, or original file modification")
		quit(2)
		return
	print(JSON.stringify({"candidate_frames": count, "official_sequential_frames": LEGACY_PLAYBACK_COUNT,
		"display_exact": _pixels_exact, "reference_exact": _references_exact, "flags": flags}))
	quit(int(_pixels_exact != LEGACY_PLAYBACK_COUNT or _references_exact != LEGACY_PLAYBACK_COUNT))

func _verify(index: int, pixels: PackedByteArray, reference: PackedByteArray) -> bool:
	var gold: Variant = JSON.parse_string(_witness.get_line())
	if not gold is Dictionary or int(gold.get("index", -1)) != index:
		printerr("Official stream witness diverges at index ", index)
		return false
	var display := _rgb_sha(pixels)
	var ref := _rgb_sha(reference)
	var display_exact: bool = display == gold.display_rgb_sha256
	var reference_exact: bool = ref == gold.reference_rgb_sha256
	_pixels_exact += int(display_exact)
	_references_exact += int(reference_exact)
	if not display_exact or not reference_exact:
		print(JSON.stringify({"index": index, "display_exact": display_exact, "reference_exact": reference_exact}))
	return true

func _rgb_sha(rgba: PackedByteArray) -> String:
	if rgba.size() != 800 * 600 * 4:
		return ""
	var image := Image.create_from_data(800, 600, false, Image.FORMAT_RGBA8, rgba)
	image.convert(Image.FORMAT_RGB8)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(image.get_data())
	return hash.finish().hex_encode()
