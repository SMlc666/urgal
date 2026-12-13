extends RefCounted
## Integer, source-indexed horizontal layout. The same result feeds the
## native caret, screen glyphs and the synchronous Window bitmap.
## Advances come from the selected local face, not a Windows metric oracle.

const NO_LINE_START := ",.!?;:)]，．、。！？；：」】）〕｝〉》』ぁぃぅぇぉっゃゅょァィゥェォッャュョー～"
const MAX_CHARACTERS := 8192
const MAX_WIDTH := 16384
const MAX_LINE_STEP := 2048
const MAX_KINSOKU := 3
const MIN_HYPHEN_WORD := 6
const SYMBOL_FONT_PATH := "res://assets/fonts/EntisCJKSymbols-Regular.otf"
const MISSING_GLYPH := 0x25a1 # Visible square; never stored in the source string.
# The optional unified host supplies a last-resort text face. Standalone
# Entis keeps its existing authored/custom/symbol fallback unchanged.
static var host_fallback: Font
static var _symbols: FontFile
static var _symbols_loaded := false

static func resolve_size(font: Font, request: int, default_px: int = 16) -> int:
	# LOGFONT: negative = character (em) height, positive = cell height.
	# TextServer sizes specify the em. For positive cells choose the largest
	# integer em that fits, using the resolved local face's cell height.
	if request == 0:
		return clampi(default_px, 1, 256)
	var magnitude := clampi(absi(clampi(request, -256, 256)), 1, 256)
	if request < 0:
		return magnitude
	var lo := 1
	var hi := magnitude
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if roundi(font.get_height(mid)) <= magnitude:
			lo = mid
		else:
			hi = mid - 1
	return lo

static func build(content: String, font: Font, size: int, width: int, arrange: Dictionary,
		message: bool = false, custom_fallback: Font = null) -> Dictionary:
	if font == null or content.length() > MAX_CHARACTERS or size < 1 or size > 256:
		return {"ok": false}
	var server := TextServerManager.get_primary_interface()
	var chars := content
	var cache := {}
	var shape := TextLine.new()
	var primary_rids := font.get_rids()
	var advances := PackedInt32Array()
	advances.resize(chars.length())
	for i in chars.length():
		var c := chars.unicode_at(i)
		if c >= 32:
			advances[i] = _glyph(c, font, size, server, shape, cache, primary_rids, custom_fallback).width
	var dash := _glyph(45, font, size, server, shape, cache, primary_rids, custom_fallback)
	var indent := clampi(int(arrange.get("indent", 0)), 0, MAX_WIDTH)
	var step := clampi(int(arrange.get("line_height", roundi(font.get_height(size)))), 1, MAX_LINE_STEP)
	# The original message glyph origin is line height - glyph bearing - 1.
	# Static controls retain a font ascent baseline outside that path.
	var ascent := step - 1 if message and arrange.has("line_height") else roundi(font.get_ascent(size))
	var line_width := clampi(width, 0, MAX_WIDTH) if width > 0 else MAX_WIDTH
	var placements: Array[Dictionary] = []
	var line_ends := PackedInt32Array()
	var begin := 0
	var y := 0
	var caret := Vector2i.ZERO
	while begin < chars.length():
		var stop := begin
		var used := 0
		var hard_break := false
		var initial := 0 if begin == 0 else mini(indent, line_width - 1)
		while stop < chars.length():
			if chars.unicode_at(stop) == 10:
				hard_break = true
				break
			if used + advances[stop] + initial > line_width:
				break
			used += advances[stop]
			stop += 1
		var hyphen := false
		if not hard_break and stop < chars.length() and stop > begin:
			var fit := stop
			while stop > begin and NO_LINE_START.contains(chars[stop]) and fit - stop <= MAX_KINSOKU:
				stop -= 1
			if stop <= begin or fit - stop > MAX_KINSOKU:
				stop = fit
			used = _width(advances, begin, stop)
			if _is_alphabet(chars.unicode_at(stop)):
				var left := stop
				var right := stop
				while left > begin and _is_alphabet(chars.unicode_at(left - 1)):
					left -= 1
				while right < chars.length() and right - left < MIN_HYPHEN_WORD and _is_alphabet(chars.unicode_at(right)):
					right += 1
				if stop - left > 2 and right - left >= MIN_HYPHEN_WORD:
					while stop > left and initial + used + dash.width > line_width:
						stop -= 1
						used -= advances[stop]
					hyphen = stop > left
				elif left > begin:
					stop = left
				if stop <= begin:
					stop = fit
					hyphen = false
		if not hard_break and stop <= begin:
			stop = begin + 1 # Guaranteed progress for overwide glyphs.
		used = _width(advances, begin, stop) + (int(dash.width) if hyphen else 0)
		var x := initial
		match str(arrange.get("align", "left")):
			"center": x += maxi(0, (line_width - initial - used) / 2) if width > 0 else 0
			"right": x += maxi(0, line_width - initial - used) if width > 0 else 0
		for i in range(begin, stop):
			var c := chars.unicode_at(i)
			if not _is_nonprinting(c):
				var info := _glyph(c, font, size, server, shape, cache, primary_rids, custom_fallback)
				placements.append({"glyph": info.glyph, "at": Vector2i(x, y + ascent), "index": i})
			x += advances[i]
		if hyphen:
			placements.append({"glyph": dash.glyph, "at": Vector2i(x, y + ascent), "index": stop - 1})
			x += dash.width
		line_ends.append(stop)
		caret = Vector2i(x, y)
		begin = stop + (1 if hard_break else 0)
		if begin < chars.length() or hard_break:
			y += step
			caret = Vector2i(mini(indent, line_width - 1), y)
	return {"ok": true, "placements": placements, "caret": caret, "line_ends": line_ends, "line_step": step, "baseline": ascent, "em_size": size, "font": font, "fallback_font": custom_fallback}

static func _is_alphabet(c: int) -> bool:
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)

static func _width(widths: PackedInt32Array, begin: int, end: int) -> int:
	var value := 0
	for i in range(begin, end):
		value += widths[i]
	return value

# Whitespace and common Unicode format/variation controls retain their layout
# advance but must never turn into a missing-glyph square.
static func _is_nonprinting(c: int) -> bool:
	return (c <= 0x20 or (c >= 0x7f and c <= 0xa0) or c == 0xad or c == 0x061c
		or c == 0x1680 or c == 0x180e or (c >= 0x2000 and c <= 0x200f)
		or (c >= 0x2028 and c <= 0x202f) or (c >= 0x205f and c <= 0x206f)
		or c == 0x3000 or (c >= 0xfe00 and c <= 0xfe0f) or c == 0xfeff
		or (c >= 0xe0000 and c <= 0xe0fff))


static func _is_fullwidth_form(c: int) -> bool:
	return ((c >= 0x3000 and c <= 0x303f and not (c >= 0x302a and c <= 0x302f))
		or (c >= 0xff01 and c <= 0xff60) or (c >= 0xffe0 and c <= 0xffe6))


static func _symbol_font() -> FontFile:
	if not _symbols_loaded:
		_symbols_loaded = true
		# Source checkouts can run the asset-free headless suite before an
		# editor import. Exported packs use Godot's imported FontFile.
		if FileAccess.file_exists(SYMBOL_FONT_PATH):
			_symbols = FontFile.new()
			_symbols.load_dynamic_font(SYMBOL_FONT_PATH)
		elif ResourceLoader.exists(SYMBOL_FONT_PATH):
			_symbols = load(SYMBOL_FONT_PATH) as FontFile
		if _symbols != null:
			_symbols.allow_system_fallback = false
	return _symbols


static func _glyph(c: int, font: Font, size: int, server: TextServer, shape: TextLine,
		cache: Dictionary, primary_rids: Array[RID], custom_fallback: Font) -> Dictionary:
	if cache.has(c):
		return cache[c]
	# Preserve the authored face and its metrics for covered codepoints.
	# For misses, an explicit user fallback wins over the platform's pick.
	var primary := _shape(c, font, size, server, shape)
	var result := primary
	var primary_usable := _has_glyph(primary.glyph)
	if not _is_nonprinting(c) and not (primary_usable and primary_rids.has(primary.glyph.font_rid)):
		if custom_fallback != null and custom_fallback != font and (not primary_usable or custom_fallback.has_char(c)):
			var secondary := _shape(c, custom_fallback, size, server, shape)
			# In replace mode the original SystemFont is the secondary face
			# and its OS fallback can help if the strict custom face missed.
			if _has_glyph(secondary.glyph) and (not primary_usable or custom_fallback.get_rids().has(secondary.glyph.font_rid)):
				result = secondary
		if not _has_glyph(result.glyph) and host_fallback != null and host_fallback.has_char(c):
			result = _shape(c, host_fallback, size, server, shape)
		if not _has_glyph(result.glyph):
			var symbols := _symbol_font()
			if symbols != null and symbols.has_char(c):
				result = _shape(c, symbols, size, server, shape)
			if symbols != null and not _has_glyph(result.glyph):
				result = _shape(MISSING_GLYPH, symbols, size, server, shape)
				result.width = maxi(primary.width, result.width)
		# CJK fullwidth punctuation/digits occupy one em even where a local
		# automatic fallback font uses a narrow advance for these forms.
		if _is_fullwidth_form(c):
			result.width = size
	elif c == 0x3000 and not font.has_char(c):
		result.width = size
	cache[c] = result
	return result


static func _has_glyph(glyph: Dictionary) -> bool:
	var rid: RID = glyph.get("font_rid", RID())
	return rid.is_valid() and int(glyph.get("index", 0)) > 0


static func _shape(c: int, font: Font, size: int, server: TextServer, shape: TextLine) -> Dictionary:
	# One scalar at a time: no Godot kerning, ligatures or cluster advances.
	shape.clear()
	shape.add_string(String.chr(c), font, size, "ja")
	var glyphs := server.shaped_text_get_glyphs(shape.get_rid())
	var glyph: Dictionary = glyphs[0] if not glyphs.is_empty() else {}
	return {"glyph": glyph, "width": maxi(0, roundi(shape.get_line_width()))}
