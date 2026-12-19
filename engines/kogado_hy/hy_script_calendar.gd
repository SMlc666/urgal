class_name HyScriptCalendar
extends RefCounted
## SR01 script time, independent of render, input, audio and wall clocks.

const MINUTE_MS := 60000
const DAYS: PackedInt32Array = [0, 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

const YEAR_DAYS := 366
const YEAR_MINUTES := YEAR_DAYS * 1440
const MONTH_START: PackedInt32Array = [0, 0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335]

static func day_index(month: int, day: int) -> int:
	return MONTH_START[month] + day - 1

static func day_from_index(index: int) -> Vector2i:
	for month in range(12, 0, -1):
		if index >= MONTH_START[month]:
			return Vector2i(month, index - MONTH_START[month] + 1)
	return Vector2i(1, 1)

static func cycle_minute(date: Vector4i) -> int:
	var day := posmod(day_index(date.x, date.y) - MONTH_START[11], YEAR_DAYS)
	return day * 1440 + date.z * 60 + date.w

static func valid_limit(limit: Vector4i) -> bool:
	return limit.x >= 1 and limit.x <= 12 and limit.y >= 1 and limit.y <= DAYS[limit.x] \
		and limit.z >= 0 and limit.z < 24 and limit.w >= 0 and limit.w < 60

static func later(date: Vector4i, limit: Vector4i) -> bool:
	# 4052F8 orders the authored year Nov → Oct, not Jan → Dec.
	var date_month := date.x + (12 if date.x < 11 else 0)
	var limit_month := limit.x + (12 if limit.x < 11 else 0)
	if date_month != limit_month:
		return date_month > limit_month
	if date.y != limit.y:
		return date.y > limit.y
	if date.z != limit.z:
		return date.z > limit.z
	return date.w > limit.w

static func text_units(raw: PackedByteArray) -> int:
	# Stream the shaped 255-byte buffer without materializing it. Keep
	# its byte budget separate from chargeable segment bytes: the two
	# bytes of a literal backslash-n/p consume space but are not cells
	# (427324). 427549 recognizes the instant prefix per segment.
	var used := 0
	var segment := 0
	var total := 0
	var instant := false
	var pending_backslash := false
	var i := 0
	var size := raw.size()
	while i < size:
		var b := raw[i]
		if b == 0:
			break
		var pair := ((b >= 0x81 and b <= 0x9f) or (b >= 0xe0 and b <= 0xfc)) and i + 1 < size
		if pair:
			if used >= 254:
				break # 405E58 never cuts a CP932 pair.
			if segment == 0:
				instant = b == 0x81 and raw[i + 1] == 0x79
			used += 2
			segment += 2
			pending_backslash = false # A trail 5C is not a single-byte backslash.
			i += 2
			continue

		if b == 0x20 or b == 0x09 or b == 0x0a or b == 0x0d:
			i += 1
			continue # 424FC0 strips single-byte formatting whitespace.
		if b == 0x25:
			if i + 1 < size:
				var marker := raw[i + 1]
				# Do not substitute translated glyph counts for native
				# live percent substitutions that are still not modeled.
				if marker == 0x72 or marker == 0x76 or marker == 0x73:
					return 0
			i += 1
			continue
		if used >= 255:
			break
		used += 1
		if pending_backslash and (b == 0x6e or b == 0x70):
			if not instant:
				total += (segment - 1) >> 1 # Don't charge the pending backslash.
			segment = 0
			instant = false
			pending_backslash = false
		else:
			segment += 1
			pending_backslash = b == 0x5c
		i += 1
	return total if instant else total + (segment >> 1)
