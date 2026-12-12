extends SceneTree

const MioDecoder = preload("res://scripts/mio_decoder.gd")


func _initialize() -> void:
	var unsigned := PackedByteArray([0, 1, 127, 128, 129, 255])
	var expected := PackedByteArray([128, 129, 255, 0, 1, 127])
	if MioDecoder.pcm_for_wav(unsigned, 8, "pcm_u8") != expected:
		printerr("PCM8 playback changed its signed sample mapping")
		quit(1)
		return
	if unsigned != PackedByteArray([0, 1, 127, 128, 129, 255]):
		printerr("PCM8 conversion mutated the native decoder's unsigned PCM")
		quit(1)
		return
	if (not MioDecoder.pcm_for_wav(unsigned, 8, "").is_empty()
			or MioDecoder.pcm_for_wav(unsigned, 8, "pcm_s8") != unsigned
			or MioDecoder.pcm_for_wav(unsigned, 16, "pcm_s16le") != unsigned):
		printerr("PCM8 conversion reinterpreted unknown, signed, or PCM16 data")
		quit(1)
		return
	print("PASS PCM8 source/playback representation boundary")
	quit(0)
