class_name UrgalMpvHookTranspiler
extends RefCounted

## Transpiles a parsed mpv-hook GLSL pass into Godot 4 canvas_item shader code
## compatible with gl_compatibility (OpenGL ES 3 / OpenGL 3.3).


static func transpile_pass(pass_desc: Dictionary, is_final_output := false) -> Dictionary:
	var body := String(pass_desc.get("body", ""))
	if body.strip_edges().is_empty():
		return {"ok": false, "error": "Empty pass body", "code": "", "bindings": PackedStringArray()}

	var bindings := _collect_bindings(pass_desc, body)
	var header := PackedStringArray()
	header.append("shader_type canvas_item;")
	header.append("render_mode unshaded, blend_disabled;")
	header.append("")

	# Declare sampler2D + size + pt uniforms for each bound texture.
	var has_main := bindings.has("MAIN")
	var has_hooked := bindings.has("HOOKED")
	var canonical_names := PackedStringArray()
	for b: String in bindings:
		var cname := _canonical_tex_name(b)
		if not canonical_names.has(cname):
			canonical_names.append(cname)

	for cname: String in canonical_names:
		header.append("uniform sampler2D u_tex_%s : filter_linear, repeat_disable;" % cname)
		header.append("uniform vec2 u_size_%s = vec2(1280.0, 720.0);" % cname)
		header.append("uniform vec2 u_pt_%s = vec2(0.00078125, 0.00138889);" % cname)

	header.append("")
	header.append("varying vec2 _mpv_uv;")
	header.append("void vertex() { _mpv_uv = UV; }")
	header.append("")

	# Emit mpv-hook helper accessors for every bound name (and MAIN/HOOKED aliases).
	var declared_aliases := PackedStringArray()
	var alias_list := bindings.duplicate()
	if not alias_list.has("MAIN"):
		alias_list.append("MAIN")
	if not alias_list.has("HOOKED"):
		alias_list.append("HOOKED")

	for alias: String in alias_list:
		if declared_aliases.has(alias):
			continue
		declared_aliases.append(alias)
		var cname := _canonical_tex_name(alias)
		if not canonical_names.has(cname):
			cname = canonical_names[0] if not canonical_names.is_empty() else "MAIN"
		header.append("#define %s_pos _mpv_uv" % alias)
		header.append("#define %s_size u_size_%s" % [alias, cname])
		header.append("#define %s_pt u_pt_%s" % [alias, cname])
		header.append("vec4 %s_tex(vec2 p) { return texture(u_tex_%s, p); }" % [alias, cname])
		header.append("vec4 %s_texOff(vec2 o) { return texture(u_tex_%s, _mpv_uv + o * u_pt_%s); }" % [alias, cname, cname])

	header.append("")

	# Convert GLSL idioms to Godot 4 Shading Language.
	var converted := _convert_glsl_body(body)
	header.append(converted)
	header.append("")
	if is_final_output:
		header.append("void fragment() { vec4 _res = hook(); COLOR = vec4(clamp(_res.rgb, vec3(0.0), vec3(1.0)), 1.0); }")
	else:
		header.append("void fragment() { COLOR = hook(); }")

	return {
		"ok": true,
		"error": "",
		"code": "\n".join(header),
		"bindings": canonical_names,
		"uses_main": has_main,
		"uses_hooked": has_hooked,
	}


static func _canonical_tex_name(raw_name: String) -> String:
	if raw_name == "HOOKED" or raw_name == "NATIVE":
		return "MAIN"
	return raw_name


static func _collect_bindings(pass_desc: Dictionary, body: String) -> PackedStringArray:
	var out := PackedStringArray()
	var raw_binds: Variant = pass_desc.get("binds", PackedStringArray())
	if raw_binds is PackedStringArray or raw_binds is Array:
		for item: Variant in raw_binds:
			var b := String(item).strip_edges()
			if not b.is_empty() and not out.has(b):
				out.append(b)
	if out.is_empty():
		out.append("MAIN")
	# Also ensure any explicit <NAME>_tex reference in body has a binding.
	var re := RegEx.new()
	re.compile("\\b([A-Za-z_][A-Za-z0-9_]*)_(?:tex|texOff)\\s*\\(")
	for m: RegExMatch in re.search_all(body):
		var tname := m.get_string(1)
		if not tname.is_empty() and tname != "L" and not out.has(tname):
			out.append(tname)
	return out


static func _convert_glsl_body(body: String) -> String:
	var text := body
	# 1. Strip line comments inside #define macros so macro expansion never comments out trailing tokens.
	var cleaned_lines := PackedStringArray()
	for line: String in text.split("\n"):
		var stripped := line.strip_edges()
		if stripped.begins_with("#define"):
			var cidx := line.find("//")
			if cidx >= 0:
				line = line.substr(0, cidx).strip_edges(false, true)
		cleaned_lines.append(line)
	text = "\n".join(cleaned_lines)

	# 2. Rewrite vec4 hook(void) -> vec4 hook()
	var re_hook_void := RegEx.new()
	re_hook_void.compile("\\bvec4\\s+hook\\s*\\(\\s*void\\s*\\)")
	text = re_hook_void.sub(text, "vec4 hook()", true)

	# 3. Rewrite 16-scalar mat4(a0, ..., a15) constructors into mat4(vec4(...), vec4(...), vec4(...), vec4(...))
	text = _rewrite_mat4_constructors(text)

	# 3b. Fold constant Anime4K array-size #defines (Godot requires literal integer array sizes).
	if text.find("#define SPATIAL_SIGMA 1.0") >= 0:
		text = text.replace("#define KERNELSIZE int(max(int(SPATIAL_SIGMA), 1) * 2 + 1)", "#define KERNELSIZE 3")
		text = text.replace("#define KERNELHALFSIZE (int(KERNELSIZE/2))", "#define KERNELHALFSIZE 1")
		text = text.replace("#define KERNELLEN (KERNELSIZE * KERNELSIZE)", "#define KERNELLEN 9")
	text = text.replace("vec4(0)", "vec4(0.0)")

	# 4. Fix Anime4K integer-to-float vec2(...) patterns that Godot Shading Language rejects.
	text = text.replace(
		"vec2((i % KERNELSIZE) - KERNELHALFSIZE, (i / KERNELSIZE) - KERNELHALFSIZE)",
		"vec2(float((i % KERNELSIZE) - KERNELHALFSIZE), float((i / KERNELSIZE) - KERNELHALFSIZE))"
	)
	text = text.replace(
		"vec2(i - KERNELHALFSIZE, 0)",
		"vec2(float(i - KERNELHALFSIZE), 0.0)"
	)
	text = text.replace(
		"vec2(0, i - KERNELHALFSIZE)",
		"vec2(0.0, float(i - KERNELHALFSIZE))"
	)
	text = text.replace(
		"vec2(i, 0)",
		"vec2(float(i), 0.0)"
	)
	text = text.replace(
		"vec2(0, i)",
		"vec2(0.0, float(i))"
	)
	text = text.replace(
		"vec2(float(i), 0)",
		"vec2(float(i), 0.0)"
	)
	text = text.replace(
		"vec2(0, float(i))",
		"vec2(0.0, float(i))"
	)

	# 5. Godot Shading Language uses float(x) instead of implicit int->float in common Anime4K calls.
	var re_vec2_int_zero := RegEx.new()
	re_vec2_int_zero.compile("vec2\\(\\s*([a-zA-Z_][a-zA-Z0-9_]*\\s*-\\s*[a-zA-Z0-9_]+)\\s*,\\s*0\\s*\\)")
	text = re_vec2_int_zero.sub(text, "vec2(float($1), 0.0)", true)

	var re_vec2_zero_int := RegEx.new()
	re_vec2_zero_int.compile("vec2\\(\\s*0\\s*,\\s*([a-zA-Z_][a-zA-Z0-9_]*\\s*-\\s*[a-zA-Z0-9_]+)\\s*\\)")
	text = re_vec2_zero_int.sub(text, "vec2(0.0, float($1))", true)

	# 6. Fix `int(KERNELSIZE/2)` or `max(x, 0)` where float/int mismatch occurs in GLSL->gdshader.
	var re_gauss_int := RegEx.new()
	re_gauss_int.compile("gaussian\\(\\s*([a-zA-Z_][a-zA-Z0-9_]*)\\s*,")
	text = re_gauss_int.sub(text, "gaussian(float($1),", true)

	return text


static func _rewrite_mat4_constructors(src: String) -> String:
	var out := PackedStringArray()
	var pos := 0
	var length := src.length()
	while pos < length:
		var idx := src.find("mat4(", pos)
		if idx < 0:
			out.append(src.substr(pos))
			break
		# Ensure "mat4(" is not part of a longer identifier.
		if idx > 0:
			var prev := src.unicode_at(idx - 1)
			if (prev >= 65 and prev <= 90) or (prev >= 97 and prev <= 122) or (prev >= 48 and prev <= 57) or prev == 95:
				out.append(src.substr(pos, idx - pos + 5))
				pos = idx + 5
				continue
		out.append(src.substr(pos, idx - pos))
		var start_args := idx + 5
		var depth := 1
		var i := start_args
		var args: Array[String] = []
		var arg_start := start_args
		while i < length and depth > 0:
			var ch := src.unicode_at(i)
			if ch == 40: # '('
				depth += 1
			elif ch == 41: # ')'
				depth -= 1
				if depth == 0:
					args.append(src.substr(arg_start, i - arg_start).strip_edges())
			elif ch == 44 and depth == 1: # ','
				args.append(src.substr(arg_start, i - arg_start).strip_edges())
				arg_start = i + 1
			i += 1
		if depth == 0 and args.size() == 16:
			var cols := PackedStringArray()
			for c in 4:
				var base := c * 4
				cols.append("vec4(%s,%s,%s,%s)" % [args[base], args[base + 1], args[base + 2], args[base + 3]])
			out.append("mat4(%s)" % ",".join(cols))
		else:
			out.append(src.substr(idx, i - idx))
		pos = i
	return "".join(out)
