class_name UrgalTextRenderer
extends RefCounted

## Unified cross-engine VN text formatter & typewriter state machine.
## Supports ruby annotations [ruby:base|reading], color/pause tags, and cps speed control.

var full_plain_text: String = ""
var visible_chars: int = 0
var chars_per_second: float = 45.0
var _accum: float = 0.0
var finished: bool = true


func set_text(raw_text: String) -> String:
	full_plain_text = strip_ruby_to_plain(raw_text)
	visible_chars = 0
	_accum = 0.0
	finished = full_plain_text.is_empty()
	return full_plain_text


func advance(delta_sec: float) -> String:
	if finished:
		return full_plain_text
	_accum += delta_sec * chars_per_second
	var step_n := int(_accum)
	if step_n > 0:
		_accum -= float(step_n)
		visible_chars = mini(full_plain_text.length(), visible_chars + step_n)
		if visible_chars >= full_plain_text.length():
			finished = true
	return full_plain_text.substr(0, visible_chars)


func reveal_all() -> String:
	visible_chars = full_plain_text.length()
	finished = true
	return full_plain_text


static func parse_ruby_segments(raw_text: String) -> Array[Dictionary]:
	## Parses "[ruby:漢字|かんじ]" into structured segments for RichTextLabel or custom renderers.
	var out: Array[Dictionary] = []
	var pos := 0
	while pos < raw_text.length():
		var start := raw_text.find("[ruby:", pos)
		if start == -1:
			out.append({"type": "text", "text": raw_text.substr(pos)})
			break
		if start > pos:
			out.append({"type": "text", "text": raw_text.substr(pos, start - pos)})
		var close := raw_text.find("]", start)
		if close == -1:
			out.append({"type": "text", "text": raw_text.substr(start)})
			break
		var inner := raw_text.substr(start + 6, close - (start + 6))
		var sep := inner.find("|")
		if sep == -1:
			out.append({"type": "text", "text": inner})
		else:
			out.append({"type": "ruby", "base": inner.substr(0, sep), "reading": inner.substr(sep + 1)})
		pos = close + 1
	return out


static func strip_ruby_to_plain(raw_text: String) -> String:
	var segs := parse_ruby_segments(raw_text)
	var out := ""
	for s in segs:
		if s["type"] == "ruby":
			out += String(s["base"])
		else:
			out += String(s["text"])
	return out
