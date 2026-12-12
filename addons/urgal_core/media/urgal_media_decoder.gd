class_name UrgalMediaDecoder
extends RefCounted

## Unified cross-engine image & audio container sniffer / decoder for Urgal.
## Dispatches BMP, PNG, JPEG, WebP, TGA, ERI (Entis), and ADP1 (OKI MSM6258) streams.

static func detect_format(bytes: PackedByteArray) -> String:
	if bytes.size() < 4:
		return "unknown"
	if bytes[0] == 0x42 and bytes[1] == 0x4D: # "BM"
		return "bmp"
	if bytes[0] == 0x89 and bytes[1] == 0x50 and bytes[2] == 0x4E and bytes[3] == 0x47:
		return "png"
	if bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF:
		return "jpg"
	if bytes.size() >= 12 and bytes.slice(0, 4).get_string_from_ascii() == "RIFF":
		if bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
			return "webp"
		return "wav"
	if bytes.size() >= 8 and bytes.slice(0, 5).get_string_from_ascii() == "Entis":
		return "eri"
	if bytes.slice(0, 4).get_string_from_ascii() == "ADP1":
		return "adp1"
	if bytes.slice(0, 4).get_string_from_ascii() == "OggS":
		return "ogg"
	return "unknown"


static func decode_image(bytes: PackedByteArray) -> Image:
	var fmt := detect_format(bytes)
	var img := Image.new()
	match fmt:
		"bmp":
			if img.load_bmp_from_buffer(bytes) == OK:
				return img
		"png":
			if img.load_png_from_buffer(bytes) == OK:
				return img
		"jpg":
			if img.load_jpg_from_buffer(bytes) == OK:
				return img
		"webp":
			if img.load_webp_from_buffer(bytes) == OK:
				return img
		_:
			if bytes.size() >= 18 and img.load_tga_from_buffer(bytes) == OK:
				return img
	return null


static func decode_pcm_to_wav(pcm_bytes: PackedByteArray, sample_rate: int = 44100, channels: int = 2) -> AudioStreamWAV:
	if pcm_bytes.is_empty():
		return null
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = maxi(8000, sample_rate)
	wav.stereo = (channels >= 2)
	wav.data = pcm_bytes
	return wav
