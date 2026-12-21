class_name UrgalMpvHookParser
extends RefCounted

## Parses mpv-hook multi-pass GLSL shaders (//!DESC, //!HOOK, //!BIND, //!SAVE,
## //!WIDTH, //!HEIGHT, //!COMPONENTS, //!WHEN) into structured pass descriptors.


static func parse(source: String) -> Dictionary:
	var passes: Array[Dictionary] = []
	var current: Dictionary = {}
	var body_lines := PackedStringArray()
	var lines := source.replace("\r\n", "\n").replace("\r", "\n").split("\n")

	for raw_line: String in lines:
		var trimmed := raw_line.strip_edges()
		if trimmed.begins_with("//!"):
			var directive := trimmed.substr(3).strip_edges()
			var sp := directive.find(" ")
			var key := (directive.substr(0, sp) if sp >= 0 else directive).to_upper()
			var val := directive.substr(sp + 1).strip_edges() if sp >= 0 else ""

			# A new //!DESC or //!HOOK after GLSL body starts a new pass.
			if (key == "DESC" or key == "HOOK") and _has_code(body_lines):
				_finalize_pass(current, body_lines, passes)
				current = {}
				body_lines = PackedStringArray()
			elif key == "DESC" and not current.is_empty() and not String(current.get("desc", "")).is_empty():
				_finalize_pass(current, body_lines, passes)
				current = {}
				body_lines = PackedStringArray()

			if current.is_empty():
				current = _new_pass()

			match key:
				"DESC":
					current["desc"] = val
				"HOOK":
					if not val.is_empty():
						var hooks: PackedStringArray = current["hooks"]
						if not hooks.has(val):
							hooks.append(val)
						current["hooks"] = hooks
				"BIND":
					if not val.is_empty():
						var binds: PackedStringArray = current["binds"]
						if not binds.has(val):
							binds.append(val)
						current["binds"] = binds
				"SAVE":
					current["save"] = val
					if not val.is_empty():
						var saves: PackedStringArray = current["saves"]
						if not saves.has(val):
							saves.append(val)
						current["saves"] = saves
				"WIDTH":
					current["width_expr"] = val
				"HEIGHT":
					current["height_expr"] = val
				"COMPONENTS":
					current["components"] = clampi(int(val), 1, 4)
				"WHEN":
					current["when_expr"] = val
		else:
			if current.is_empty():
				if trimmed.is_empty() or trimmed.begins_with("//"):
					continue
				current = _new_pass()
			body_lines.append(raw_line)

	if not current.is_empty() and _has_code(body_lines):
		_finalize_pass(current, body_lines, passes)

	if passes.is_empty():
		return {"ok": false, "error": "No valid mpv-hook passes found", "passes": passes}
	return {"ok": true, "error": "", "passes": passes}


static func parse_file(res_path: String) -> Dictionary:
	if not FileAccess.file_exists(res_path):
		return {"ok": false, "error": "Shader file not found: %s" % res_path, "passes": []}
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "Unable to open shader file: %s" % res_path, "passes": []}
	var text := f.get_as_text()
	f.close()
	return parse(text)


static func eval_dim_expr(expr: String, dims: Dictionary, fallback: float) -> int:
	var s := expr.strip_edges()
	if s.is_empty():
		return maxi(1, int(round(fallback)))

	# Support simple infix "A * 2" / "A / 2" as well as mpv RPN "A 2 *".
	var tokens := s.split(" ", false)
	if tokens.size() == 3 and (tokens[1] in ["*", "/", "+", "-"]):
		var a := _resolve_dim_token(tokens[0], dims, fallback)
		var b := _resolve_dim_token(tokens[2], dims, fallback)
		return maxi(1, int(round(_apply_op(tokens[1], a, b))))

	var stack: Array[float] = []
	for tok: String in tokens:
		if tok in ["*", "/", "+", "-"]:
			if stack.size() < 2:
				return maxi(1, int(round(fallback)))
			var rhs := float(stack.pop_back())
			var lhs := float(stack.pop_back())
			stack.append(_apply_op(tok, lhs, rhs))
		else:
			stack.append(_resolve_dim_token(tok, dims, fallback))
	if stack.is_empty():
		return maxi(1, int(round(fallback)))
	return maxi(1, int(round(float(stack[-1]))))


static func _resolve_dim_token(tok: String, dims: Dictionary, fallback: float) -> float:
	if tok.is_valid_float():
		return float(tok)
	var dot := tok.rfind(".")
	if dot > 0:
		var tex_name := tok.substr(0, dot)
		var axis := tok.substr(dot + 1).to_lower()
		if dims.has(tex_name):
			var v: Vector2 = dims[tex_name]
			if axis == "w" or axis == "x":
				return v.x
			if axis == "h" or axis == "y":
				return v.y
		if tex_name == "HOOKED" and dims.has("MAIN"):
			var mv: Vector2 = dims["MAIN"]
			return mv.x if (axis == "w" or axis == "x") else mv.y
	return fallback


static func _apply_op(op: String, a: float, b: float) -> float:
	match op:
		"*":
			return a * b
		"/":
			return a / b if absf(b) > 0.00001 else a
		"+":
			return a + b
		"-":
			return a - b
	return a


static func _new_pass() -> Dictionary:
	return {
		"desc": "",
		"hooks": PackedStringArray(),
		"binds": PackedStringArray(),
		"save": "",
		"saves": PackedStringArray(),
		"is_mrt": false,
		"width_expr": "",
		"height_expr": "",
		"components": 4,
		"when_expr": "",
		"body": "",
	}


static func _has_code(lines: PackedStringArray) -> bool:
	for line: String in lines:
		var s := line.strip_edges()
		if not s.is_empty() and not s.begins_with("//"):
			return true
	return false


static func _finalize_pass(pass_dict: Dictionary, body_lines: PackedStringArray, out: Array[Dictionary]) -> void:
	pass_dict["body"] = "\n".join(body_lines)
	var saves: PackedStringArray = pass_dict.get("saves", PackedStringArray())
	pass_dict["is_mrt"] = saves.size() > 1
	out.append(pass_dict)
