extends SceneTree

const Eri = preload("res://scripts/eri_decoder.gd")
const WIDTH := 17
const HEIGHT := 13
const FRAME_COUNT := 6


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Usage: eri_chain_sdk_smoke.gd -- SDK_WITNESS_DIRECTORY")
		quit(2)
		return
	for stem in ["rgb-top-chain", "rgba-bottom-chain", "rgb-bottom-chain", "rgba-top-chain", "rgb-top-chain"]:
		if not _verify(args[0], stem):
			quit(1)
			return
	print("PASS independently authored ERI chains through the Godot decoder")
	quit(0)


func _verify(folder: String, stem: String) -> bool:
	var alpha := stem.begins_with("rgba")
	var channels := 4 if alpha else 3
	var path := folder.path_join(stem)
	var expected := FileAccess.get_file_as_bytes(path + (".bgra" if alpha else ".bgr"))
	var result := Eri.decode(FileAccess.get_file_as_bytes(path + ".eri"))
	if not result.get("ok", false):
		printerr(stem, ": ", result.get("error", "unknown error"))
		return false
	if result.frames.size() != FRAME_COUNT or result.frame_sequence != [0, 1, 2, 3, 4, 5] \
			or result.total_time_ms != 300 or expected.size() != WIDTH * HEIGHT * FRAME_COUNT * channels:
		printerr(stem, ": incorrect animation shape or timing")
		return false
	for i in FRAME_COUNT:
		var frame: Image = result.frames[i]
		if frame.get_size() != Vector2i(WIDTH, HEIGHT):
			return false
		var actual := frame.get_data()
		for pixel in WIDTH * HEIGHT:
			var offset := (i * WIDTH * HEIGHT + pixel) * channels
			var dst := pixel * 4
			if actual[dst] != expected[offset + 2] or actual[dst + 1] != expected[offset + 1] \
					or actual[dst + 2] != expected[offset] or actual[dst + 3] != (expected[offset + 3] if alpha else 255):
				printerr(stem, ": mismatch at frame ", i, ", pixel ", pixel)
				return false
	return true
