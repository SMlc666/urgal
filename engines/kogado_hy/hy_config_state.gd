class_name HyConfigState
extends RefCounted

## Original-faithful Symphonic Rain TConfigMenu settings state + persistence.
## Stores System (volumes, display, fps), Adventure (text speed, mes opacity, auto delay,
## effect, place), and Music Action (main/key vol, auto-play, rank, lyrics, anime, timing).

const CONFIG_FILENAME := "SRConfig.json"
const COMPAT_CONFIG_FILENAME := "SR.ini"
const MAX_CONFIG_BYTES := 64 * 1024
const AUTO_DELAY_MAX_MS := 5000
# 406A41 and 447A36: startup and Adventure standard settings use the authored delay.
const DEFAULT_TEXT_DELAY_PERCENT := 100

# System (calibrated to real SR.exe Option defaults)
var bgm_vol: int = 70
var voice_vol: int = 100
var se_vol: int = 100
var rear_vol: int = 90
var disp_mode: int = 1      # 0=Full, 1=Window
var fps_mode: int = 1       # 0=NoSync, 1=Full, 2=30fps

# Adventure
var text_speed: int = DEFAULT_TEXT_DELAY_PERCENT # Raw SR.ini delay percent: 0 instant, 100 authored.
var mes_alpha: int = 25     # 0..100 (message box transparency, SR.exe default=25)
var auto_delay: int = 2000  # 0..5000 ms (SR.exe default=2000)
var effect_mode: int = 0    # 0=Normal, 1=Simple
var place_show: int = 1     # 1=ON, 0=OFF

# Music Action
var main_vol: int = 100
var key_vol: int = 100
var auto_adv: int = 0       # 1=ON, 0=OFF
var auto_free: int = 0      # 1=ON, 0=OFF
var rank: int = 1           # 0=Easy, 1=Normal, 2=Hard
var word_mode: int = 0      # 0=Normal, 1=Hi-Quality, 2=OFF
var anime_on: int = 1       # 1=ON, 0=OFF
var timing_mode: int = 0    # 0=Sound, 1=Timer


func reset_system_defaults() -> void:
	bgm_vol = 70
	voice_vol = 100
	se_vol = 100
	rear_vol = 90
	disp_mode = 1
	fps_mode = 1


func reset_adv_defaults() -> void:
	text_speed = DEFAULT_TEXT_DELAY_PERCENT
	mes_alpha = 25
	auto_delay = 2000
	effect_mode = 0
	place_show = 1


func reset_music_defaults() -> void:
	main_vol = 100
	key_vol = 100
	auto_adv = 0
	auto_free = 0
	rank = 1
	word_mode = 0
	anime_on = 1
	timing_mode = 0


# 447B25 (Config preview) and 431105 (MesBack) both use transparency
# from 5FD104, truncated to 128ths of opacity before the 8-bit conversion.
func message_box_alpha() -> int:
	var opacity := int((100 - clampi(mes_alpha, 0, 100)) * 128 / 100)
	return roundi(opacity * 255.0 / 128.0)


func get_slider_value(slider_id: String) -> int:
	match slider_id:
		"bgm_vol": return bgm_vol
		"voice_vol": return voice_vol
		"se_vol": return se_vol
		"rear_vol": return rear_vol
		"text_speed": return text_speed
		"mes_alpha": return mes_alpha
		"auto_delay": return auto_delay
		"main_vol": return main_vol
		"key_vol": return key_vol
	return 0


func set_slider_value(slider_id: String, val: int) -> void:
	match slider_id:
		"bgm_vol": bgm_vol = clampi(val, 0, 100)
		"voice_vol": voice_vol = clampi(val, 0, 100)
		"se_vol": se_vol = clampi(val, 0, 100)
		"rear_vol": rear_vol = clampi(val, 0, 100)
		"text_speed": text_speed = clampi(val, 0, 100)
		"mes_alpha": mes_alpha = clampi(val, 0, 100)
		"auto_delay": auto_delay = clampi(val, 0, AUTO_DELAY_MAX_MS)
		"main_vol": main_vol = clampi(val, 0, 100)
		"key_vol": key_vol = clampi(val, 0, 100)


func get_group_value(group_id: String) -> int:
	match group_id:
		"disp": return disp_mode
		"fps": return fps_mode
		"effect": return effect_mode
		"place": return place_show
		"auto_adv": return auto_adv
		"auto_free": return auto_free
		"rank": return rank
		"word": return word_mode
		"anime": return anime_on
		"timing": return timing_mode
	return -1


func set_group_value(group_id: String, val: int) -> void:
	match group_id:
		"disp": disp_mode = val
		"fps": fps_mode = val
		"effect": effect_mode = val
		"place": place_show = val
		"auto_adv": auto_adv = val
		"auto_free": auto_free = val
		"rank": rank = val
		"word": word_mode = val
		"anime": anime_on = val
		"timing": timing_mode = val


func typewriter_delay_units(script_speed: int, protected: bool) -> int:
	# 427549 converts the authored speed to elapsed units per printed cell.
	# 436178/436204 scales the positive interval (not its inverse rate);
	# dispatch override keeps it unchanged. Zero is an instant draw.
	if script_speed <= 0:
		return 0
	var interval := int(30000 / script_speed)
	if protected or interval <= 0:
		return interval
	var multiplier := clampi(text_speed, 0, 100)
	return 0 if multiplier == 0 else maxi(1, int(interval * multiplier / 100))


static func step_typewriter_reveal(visible: float, delta: float, interval: int) -> float:
	var next := visible + delta * 3000.0 / interval
	if delta > 0.0:
		# Both modes credit the same units. Repeated fractional deliveries
		# can land just below a whole cell. Repair roundoff within 10 ns at
		# the slowest interval, never during a zero-time dispatch.
		var cell := ceilf(next)
		if cell - next <= 1e-9:
			return cell
	return next


func get_auto_advance_ticks() -> int:
	# 436A94 / 437D95: AutoSkipWait is milliseconds; the native AUTO
	# dispatcher uses floor(ms * 30 / 1000) with a minimum of one tick.
	return maxi(1, floori(float(clampi(auto_delay, 0, AUTO_DELAY_MAX_MS) * 30) / 1000.0))


func get_auto_advance_delay() -> float:
	return float(get_auto_advance_ticks()) / 30.0


func step_auto_delay(direction: int) -> void:
	# 447C64 / 447C98: left moves to the preceding 100-ms mark,
	# right to the next mark, even when a slider click gave a nonmultiple.
	if direction < 0 and auto_delay > 0:
		set_slider_value("auto_delay", floori(float(auto_delay - 1) / 100.0) * 100)
	elif direction > 0 and auto_delay < AUTO_DELAY_MAX_MS:
		set_slider_value("auto_delay", floori(float(auto_delay + 100) / 100.0) * 100)


func to_dict() -> Dictionary:
	return {
		"bgm_vol": bgm_vol, "voice_vol": voice_vol, "se_vol": se_vol, "rear_vol": rear_vol,
		"disp_mode": disp_mode, "fps_mode": fps_mode,
		"text_speed": text_speed, "mes_alpha": mes_alpha, "auto_delay_ms": auto_delay,
		"effect_mode": effect_mode, "place_show": place_show,
		"main_vol": main_vol, "key_vol": key_vol,
		"auto_adv": auto_adv, "auto_free": auto_free,
		"rank": rank, "word_mode": word_mode, "anime_on": anime_on, "timing_mode": timing_mode,
	}


func from_dict(d: Dictionary) -> void:
	bgm_vol = clampi(int(d.get("bgm_vol", bgm_vol)), 0, 100)
	voice_vol = clampi(int(d.get("voice_vol", voice_vol)), 0, 100)
	se_vol = clampi(int(d.get("se_vol", se_vol)), 0, 100)
	rear_vol = clampi(int(d.get("rear_vol", rear_vol)), 0, 100)
	disp_mode = int(d.get("disp_mode", disp_mode))
	fps_mode = int(d.get("fps_mode", fps_mode))
	text_speed = clampi(int(d.get("text_speed", text_speed)), 0, 100)
	mes_alpha = clampi(int(d.get("mes_alpha", mes_alpha)), 0, 100)
	if d.has("auto_delay_ms"):
		set_slider_value("auto_delay", int(d["auto_delay_ms"]))
	elif d.has("auto_delay"):
		# Older files did not tag units. Do not infer a percentage from
		# the value: small literal millisecond settings are valid.
		set_slider_value("auto_delay", int(d["auto_delay"]))
	effect_mode = int(d.get("effect_mode", effect_mode))
	place_show = int(d.get("place_show", place_show))
	main_vol = clampi(int(d.get("main_vol", main_vol)), 0, 100)
	key_vol = clampi(int(d.get("key_vol", key_vol)), 0, 100)
	auto_adv = int(d.get("auto_adv", auto_adv))
	auto_free = int(d.get("auto_free", auto_free))
	rank = int(d.get("rank", rank))
	word_mode = int(d.get("word_mode", word_mode))
	anime_on = int(d.get("anime_on", anime_on))
	timing_mode = int(d.get("timing_mode", timing_mode))


func save_to_sandbox(saves: UrgalSaveSandbox) -> Error:
	if saves == null:
		return ERR_INVALID_PARAMETER
	var json_text := JSON.stringify(to_dict())
	# Keep both existing independent writes. JSON remains authoritative;
	# do not advertise that both files were saved if either write failed.
	var compat_error := saves.write_bytes_atomic(COMPAT_CONFIG_FILENAME, to_sr_ini().to_ascii_buffer())
	var primary_error := saves.write_bytes_atomic(CONFIG_FILENAME, json_text.to_utf8_buffer())
	return primary_error if primary_error != OK else compat_error


func _usable_saved_json(data: Dictionary) -> bool:
	var fields := to_dict()
	var found := false
	for key: String in data:
		# Partial legacy JSON and its literal millisecond key remain valid.
		if key == "auto_delay" and data.has("auto_delay_ms"):
			continue
		if not fields.has(key) and key != "auto_delay":
			continue
		var value: Variant = data[key]
		# Preserve full-token decimal strings accepted by the old int()
		# reader, but reject partial/non-numeric tokens and containers.
		if not (value is int or value is float or (value is String and value.is_valid_int())):
			return false
		var number := float(value)
		if not is_finite(number) or floorf(number) != number or absf(number) > 0x7fffffff:
			return false
		match key:
			"disp_mode", "effect_mode", "place_show", "auto_adv", "auto_free", "anime_on", "timing_mode":
				if int(value) not in [0, 1]:
					return false
			"fps_mode", "rank", "word_mode":
				if int(value) not in [0, 1, 2]:
					return false
		found = true
	return found


func load_from_sandbox(saves: UrgalSaveSandbox) -> bool:
	if saves == null:
		return false
	if saves.has_file(CONFIG_FILENAME):
		var raw := saves.read_bytes(CONFIG_FILENAME, MAX_CONFIG_BYTES)
		var json := JSON.new()
		if not raw.is_empty() and raw.find(0) < 0 and json.parse(raw.get_string_from_utf8()) == OK \
				and json.data is Dictionary and _usable_saved_json(json.data):
			from_dict(json.data)
			return true
	# This is the compatibility file already written into this installation's
	# private profile, not the original game directory. Use it only if the
	# authoritative primary is absent or unusable. Recovery is read-only.
	if saves.has_file(COMPAT_CONFIG_FILENAME):
		var raw := saves.read_bytes(COMPAT_CONFIG_FILENAME, MAX_CONFIG_BYTES)
		var recovered := HyConfigState.new()
		recovered.from_dict(to_dict())
		if not raw.is_empty() and raw.find(0) < 0 and recovered.from_sr_ini(raw.get_string_from_ascii(), true):
			from_dict(recovered.to_dict())
			return true
	return false


static func _parse_sr_text_delay(raw: String, fallback := DEFAULT_TEXT_DELAY_PERCENT) -> int:
	# 5234C4 -> 52A3CC requires a full token. Native unsigned hex has
	# a $/x/0x prefix; a leading sign selects decimal. 406F01 bounds
	# the result to 0..100, so no larger intermediate is needed here.
	var token := raw.to_lower()
	var digits := token
	var radix := 10
	var negative := token.begins_with("-")
	if negative or token.begins_with("+"):
		digits = token.substr(1)
	elif token.begins_with("0x"):
		radix = 16
		digits = token.substr(2)
	elif token.begins_with("$") or token.begins_with("x"):
		radix = 16
		digits = token.substr(1)
	if digits.is_empty():
		return fallback
	var value := 0
	for index in digits.length():
		var digit := "0123456789abcdef".find(digits.substr(index, 1))
		if digit < 0 or digit >= radix:
			return fallback
		value = value * radix + digit
		if value > 100 or (negative and value > 0):
			return fallback
	return value


func from_sr_ini(ini_text: String, strict := false) -> bool:
	## Parses verbatim original SR.ini ([SR] section, 19 keys). The local
	## compatibility fallback uses the same parser but refuses malformed
	## recognized values rather than applying defaults from a damaged mirror.
	var recognized := false
	for raw_line in ini_text.replace("\r", "").split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with(";"):
			continue
		if line.begins_with("["):
			if strict and not line.ends_with("]"):
				return false
			continue
		var eq := line.find("=")
		if eq <= 0:
			if strict:
				return false
			continue
		var k := line.substr(0, eq).strip_edges()
		var v := line.substr(eq + 1).strip_edges()
		var valid := true
		match k:
			"WindowMode":
				valid = v in ["ON", "OFF"]
				disp_mode = 1 if v == "ON" else 0
			"FPSMode":
				valid = v in ["NoSync", "30", "Full"]
				fps_mode = 0 if v == "NoSync" else (2 if v == "30" else 1)
			"VolumeBGM", "VolumeVoice", "VolumeSE", "VolumeRear", "VolumeMainPlay", "VolumeKeyboard":
				valid = v.is_valid_int()
				match k:
					"VolumeBGM": bgm_vol = clampi(int(v), 0, 100)
					"VolumeVoice": voice_vol = clampi(int(v), 0, 100)
					"VolumeSE": se_vol = clampi(int(v), 0, 100)
					"VolumeRear": rear_vol = clampi(int(v), 0, 100)
					"VolumeMainPlay": main_vol = clampi(int(v), 0, 100)
					"VolumeKeyboard": key_vol = clampi(int(v), 0, 100)
			"MesBoxTrans":
				# 406C63..406C7D defaults invalid / out-of-range values to 25.
				valid = v.is_valid_int()
				mes_alpha = int(v) if valid and int(v) >= 0 and int(v) <= 100 else 25
			"AvgAutoMode":
				valid = v in ["Auto", "NoAuto"]
				auto_adv = 1 if v == "Auto" else 0
			"UserTextSpeed":
				# 406EE5/406F01: invalid or out-of-range original settings use 100.
				var parsed := _parse_sr_text_delay(v, -1)
				valid = parsed >= 0
				text_speed = parsed if valid else DEFAULT_TEXT_DELAY_PERCENT
			"AutoSkipWait":
				valid = v.is_valid_int()
				if valid:
					set_slider_value("auto_delay", int(v))
			"SimpleDisplay", "ShowPlaceName", "MusicAnime":
				valid = v in ["ON", "OFF"]
				match k:
					"SimpleDisplay": effect_mode = 1 if v == "ON" else 0
					"ShowPlaceName": place_show = 1 if v == "ON" else 0
					"MusicAnime": anime_on = 1 if v == "ON" else 0
			"MusicRankMode":
				valid = v in ["Easy", "Normal", "Hard"]
				rank = 0 if v == "Easy" else (2 if v == "Hard" else 1)
			"MusicAutoMode":
				valid = v in ["Auto", "NoAuto"]
				auto_free = 1 if v == "Auto" else 0
			"MusicWordMode":
				# High and OFF are legacy Urgal exports.
				valid = v.to_upper() in ["NORMAL", "HIGHQUALITY", "HIGH", "NOTHING", "OFF"]
				match v.to_upper():
					"HIGHQUALITY", "HIGH": word_mode = 1
					"NOTHING", "OFF": word_mode = 2
					_: word_mode = 0
			"MusicTimingMode":
				valid = v in ["Timer", "Wave"]
				timing_mode = 1 if v == "Timer" else 0
			_: continue
		if strict and not valid:
			return false
		recognized = true
	return recognized


func to_sr_ini() -> String:
	var fps_s := "NoSync" if fps_mode == 0 else ("30" if fps_mode == 2 else "Full")
	var rank_s := "Easy" if rank == 0 else ("Hard" if rank == 2 else "Normal")
	var word_s := "Nothing" if word_mode == 2 else ("HighQuality" if word_mode == 1 else "Normal")
	var wait_ms := clampi(auto_delay, 0, AUTO_DELAY_MAX_MS)
	var lines := PackedStringArray([
		"[SR]",
		"WindowMode=%s" % ("ON" if disp_mode == 1 else "OFF"),
		"FPSMode=%s" % fps_s,
		"VolumeBGM=%d" % bgm_vol,
		"VolumeVoice=%d" % voice_vol,
		"VolumeSE=%d" % se_vol,
		"VolumeRear=%d" % rear_vol,
		"MesBoxTrans=%d" % clampi(mes_alpha, 0, 100),
		"AvgAutoMode=%s" % ("Auto" if auto_adv == 1 else "NoAuto"),
		"UserTextSpeed=%d" % text_speed,
		"AutoSkipWait=%d" % wait_ms,
		"SimpleDisplay=%s" % ("ON" if effect_mode == 1 else "OFF"),
		"ShowPlaceName=%s" % ("ON" if place_show == 1 else "OFF"),
		"VolumeMainPlay=%d" % main_vol,
		"VolumeKeyboard=%d" % key_vol,
		"MusicRankMode=%s" % rank_s,
		"MusicAutoMode=%s" % ("Auto" if auto_free == 1 else "NoAuto"),
		"MusicWordMode=%s" % word_s,
		"MusicAnime=%s" % ("ON" if anime_on == 1 else "OFF"),
		"MusicTimingMode=%s" % ("Timer" if timing_mode == 1 else "Wave"),
	])
	return "\r\n".join(lines) + "\r\n"


func load_from_sr_ini(ini_path: String) -> bool:
	if not FileAccess.file_exists(ini_path):
		return false
	var raw := FileAccess.get_file_as_bytes(ini_path)
	if raw.is_empty():
		return false
	from_sr_ini(raw.get_string_from_ascii())
	return true
