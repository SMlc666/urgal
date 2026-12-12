extends RefCounted
## Straight-alpha transfer for the CPU compositor. Keep the color math in
## step with native_tone_transfer.gdshaderinc; surface coverage comes later.

var red: PackedByteArray
var green: PackedByteArray
var blue: PackedByteArray
var alpha: PackedByteArray
var flags := 0
var mode := 0

static func preset_mode(filter_type: String) -> int:
	match filter_type.to_upper():
		"SEPIA": return 1
		"MONO", "GRAY", "MONOCHROME": return 2
		"NEGATIVE", "INVERT": return 3
	return 0

static func _byte(value: float) -> int:
	return clampi(floori(value * 255.0 + 0.5), 0, 255)

func apply(color: Color) -> Color:
	if mode != 0:
		if mode == 3:
			return Color(1.0 - color.r, 1.0 - color.g, 1.0 - color.b, color.a)
		var gray := color.r * 0.299 + color.g * 0.587 + color.b * 0.114
		if mode == 1:
			return Color(minf(gray * 1.2, 1.0), gray * 0.95, gray * 0.7, color.a)
		return Color(gray, gray, gray, color.a)
	if (flags & 8) != 0:
		var gray := color.r * 0.299 + color.g * 0.587 + color.b * 0.114
		color.r = gray
		color.g = gray
		color.b = gray
	elif (flags & 4) != 0:
		var y := (color.r * 75.0 + color.g * 149.0 + color.b * 32.0) / 256.0
		var u := (color.r * -43.0 + color.g * -85.0 + color.b * 128.0) / 256.0 + 0.5
		var v := (color.r * 121.0 + color.g * -100.0 + color.b * -21.0) / 256.0 + 0.5
		y = blue[_byte(y)] / 255.0
		u = green[_byte(u)] / 255.0 - 0.5
		v = red[_byte(v)] / 255.0 - 0.5
		color.r = clampf(y + 1.5 * v, 0.0, 1.0)
		color.g = clampf(y - 0.375 * u - 0.75 * v, 0.0, 1.0)
		color.b = clampf(y + 1.75 * u, 0.0, 1.0)
	else:
		color.r = red[_byte(color.r)] / 255.0
		color.g = green[_byte(color.g)] / 255.0
		color.b = blue[_byte(color.b)] / 255.0
	color.a = alpha[_byte(color.a)] / 255.0
	if (flags & 2) != 0:
		color.r *= color.a
		color.g *= color.a
		color.b *= color.a
	return color

# Ordinary 8-bit lookup needs no per-pixel color conversions. The compositor
# only provides a bounded owned crop; this never modifies a source bitmap.
func can_remap_bytes() -> bool:
	return mode == 0 and (flags & 12) == 0

func remap_bytes(crop: Image) -> void:
	var bytes := crop.get_data()
	if ClassDB.class_exists("YzkCodec") and ClassDB.class_has_method("YzkCodec", "remap_rgba8"):
		var codec: RefCounted = ClassDB.instantiate("YzkCodec")
		var mapped: PackedByteArray = codec.call("remap_rgba8", bytes, red, green, blue, alpha, (flags & 2) != 0)
		if mapped.size() == bytes.size():
			crop.set_data(crop.get_width(), crop.get_height(), false, Image.FORMAT_RGBA8, mapped)
			return
	if (flags & 2) == 0:
		for i in range(0, bytes.size(), 4):
			bytes[i] = red[bytes[i]]
			bytes[i + 1] = green[bytes[i + 1]]
			bytes[i + 2] = blue[bytes[i + 2]]
			bytes[i + 3] = alpha[bytes[i + 3]]
	else:
		for i in range(0, bytes.size(), 4):
			var a := int(alpha[bytes[i + 3]])
			# Round to the nearest byte before the native RGBA8 blend.
			bytes[i] = (int(red[bytes[i]]) * a + 127) / 255
			bytes[i + 1] = (int(green[bytes[i + 1]]) * a + 127) / 255
			bytes[i + 2] = (int(blue[bytes[i + 2]]) * a + 127) / 255
			bytes[i + 3] = a
	crop.set_data(crop.get_width(), crop.get_height(), false, Image.FORMAT_RGBA8, bytes)

func quantize(color: Color) -> Color:
	return Color8(_byte(color.r), _byte(color.g), _byte(color.b), _byte(color.a))
