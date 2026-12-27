extends RefCounted

## Supported ECSString.IsMatchUsage subset. The native scanner starts at
## the current input position and succeeds after the final usage node,
## without requiring the input cursor to reach the string's end.
static func match_usage(value: String, usage: String, captures: Variant) -> String:
	var regex_source := "^"
	var cursor := 0
	var capture_count := 0
	var digit_capture := "(<0-9>*)"
	while cursor < usage.length():
		if usage.substr(cursor, digit_capture.length()) == digit_capture:
			regex_source += "([0-9]*)"
			capture_count += 1
			cursor += digit_capture.length()
		elif usage.substr(cursor, 2) == "%s":
			regex_source += ".*?"
			cursor += 2
		elif usage.substr(cursor, 1) == "\\":
			# 427c19 increments the usage cursor and creates one literal
			# character node; an absent escaped character is an error.
			cursor += 1
			if cursor >= usage.length():
				return "!"
			regex_source += _escape_regex_literal(usage.substr(cursor, 1))
			cursor += 1
		elif usage.substr(cursor, 1) == "&":
			var end := cursor + 1
			var literal := ""
			var closed := false
			while end < usage.length():
				var letter := usage.substr(end, 1)
				end += 1
				if letter == "&":
					closed = true
					break
				if letter == "\\":
					# 427fd2 consumes the next unit in a quoted literal,
					# including a literal '&' or one backslash.
					if end >= usage.length():
						break
					letter = usage.substr(end, 1)
					end += 1
				literal += letter
			if closed:
				regex_source += _escape_regex_literal(literal)
				cursor = end
			else:
				# Retain the previous fallback for unsupported/unclosed
				# quote syntax; do not assume the remaining native grammar.
				regex_source += _escape_regex_literal("&")
				cursor += 1
		else:
			regex_source += _escape_regex_literal(usage.substr(cursor, 1))
			cursor += 1

	var regex := RegEx.new()
	if regex.compile(regex_source) != OK:
		return "!"
	var result := regex.search(value)
	if result == null:
		return "!"
	if captures is Array:
		captures.clear()
		for index in range(capture_count):
			# Keep the matched text, including zero padding and empties.
			captures.append(result.get_string(index + 1))
	return ""


static func _escape_regex_literal(value: String) -> String:
	var escaped := ""
	for index in range(value.length()):
		var character := value.substr(index, 1)
		if "\\.^$|?*+()[]{}".contains(character):
			escaped += "\\"
		escaped += character
	return escaped
