class_name UrgalMpvHookComputeTranspiler
extends RefCounted

## Transpiles parsed mpv-hook passes — including multi-output `shaders/gles-mrt/`
## (`//!SAVE` x2..4 with `void hook()` + `fragColor0..3`) and single-output
## `vec4 hook()` passes (VN-SR reconstruction, Anime4K CNN M/L) — into
## GLSL 450 Compute Shaders for Godot's Vulkan RenderingDevice.

const MAX_BINDS := 16
const MAX_OUTPUTS := 4
const LOCAL_SIZE_X := 8
const LOCAL_SIZE_Y := 8


static func transpile_pass(pass_desc: Dictionary, is_final_output := false) -> Dictionary:
	var body := String(pass_desc.get("body", ""))
	if body.strip_edges().is_empty():
		return {"ok": false, "error": "Empty pass body", "code": ""}

	var bindings := _collect_bindings(pass_desc, body)
	var canonical_names := PackedStringArray()
	for b: String in bindings:
		var cname := _canonical_tex_name(b)
		if not canonical_names.has(cname):
			canonical_names.append(cname)
	if canonical_names.size() > MAX_BINDS:
		return {
			"ok": false,
			"error": "Pass exceeds max compute bindings (%d > %d)" % [canonical_names.size(), MAX_BINDS],
			"code": "",
		}

	var saves := _collect_saves(pass_desc)
	if saves.size() > MAX_OUTPUTS:
		return {
			"ok": false,
			"error": "Pass exceeds max MRT compute outputs (%d > %d)" % [saves.size(), MAX_OUTPUTS],
			"code": "",
		}
	var is_mrt := _is_void_hook(body) or saves.size() > 1
	var out_count := maxi(1, saves.size())
	var out_format := "rgba8" if is_final_output else "rgba16f"

	var lines := PackedStringArray()
	lines.append("#version 450")
	lines.append("layout(local_size_x = %d, local_size_y = %d, local_size_z = 1) in;" % [LOCAL_SIZE_X, LOCAL_SIZE_Y])
	lines.append("")
	lines.append("layout(set = 0, binding = 0, std140) uniform PassUniforms {")
	lines.append("\tvec4 u_out_info;")
	lines.append("\tvec4 u_tex_info[%d];" % MAX_BINDS)
	lines.append("};")
	lines.append("")

	var bind_index := {}
	for i in canonical_names.size():
		var cname := canonical_names[i]
		bind_index[cname] = i
		lines.append("layout(set = 0, binding = %d) uniform sampler2D u_tex_%s;" % [1 + i, cname])

	lines.append("")
	var out_binding_base := 1 + canonical_names.size()
	for j in out_count:
		lines.append("layout(set = 0, binding = %d, %s) uniform writeonly image2D u_out_%d;" % [
			out_binding_base + j, out_format, j
		])

	lines.append("")
	lines.append("vec2 _urgal_uv;")
	if is_mrt:
		for j in out_count:
			lines.append("vec4 fragColor%d = vec4(0.0);" % j)
	lines.append("")

	# Emit mpv-hook helper accessors for every bound name + MAIN/HOOKED aliases.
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
		if not bind_index.has(cname):
			cname = canonical_names[0] if not canonical_names.is_empty() else "MAIN"
		var bidx: int = int(bind_index.get(cname, 0))
		lines.append("#define %s_pos _urgal_uv" % alias)
		lines.append("#define %s_size u_tex_info[%d].xy" % [alias, bidx])
		lines.append("#define %s_pt u_tex_info[%d].zw" % [alias, bidx])
		lines.append("vec4 %s_tex(vec2 p) { return texture(u_tex_%s, p); }" % [alias, cname])
		lines.append("vec4 %s_texOff(vec2 o) { return texture(u_tex_%s, _urgal_uv + o * u_tex_info[%d].zw); }" % [alias, cname, bidx])

	lines.append("")
	lines.append(_clean_glsl_body(body))
	lines.append("")
	lines.append("void main() {")
	lines.append("\tivec2 px = ivec2(gl_GlobalInvocationID.xy);")
	lines.append("\tivec2 out_sz = ivec2(u_out_info.xy);")
	lines.append("\tif (px.x >= out_sz.x || px.y >= out_sz.y) { return; }")
	lines.append("\t_urgal_uv = (vec2(px) + vec2(0.5)) * u_out_info.zw;")
	if is_mrt:
		lines.append("\thook();")
		for j in out_count:
			if is_final_output and j == 0:
				lines.append("\timageStore(u_out_0, px, vec4(clamp(fragColor0.rgb, vec3(0.0), vec3(1.0)), 1.0));")
			else:
				lines.append("\timageStore(u_out_%d, px, fragColor%d);" % [j, j])
	else:
		lines.append("\tvec4 _res = hook();")
		if is_final_output:
			lines.append("\timageStore(u_out_0, px, vec4(clamp(_res.rgb, vec3(0.0), vec3(1.0)), 1.0));")
		else:
			lines.append("\timageStore(u_out_0, px, _res);")
	lines.append("}")

	return {
		"ok": true,
		"error": "",
		"code": "\n".join(lines),
		"bindings": canonical_names,
		"saves": saves,
		"out_count": out_count,
		"is_mrt": is_mrt,
		"out_format": out_format,
	}


static func _canonical_tex_name(raw_name: String) -> String:
	if raw_name == "HOOKED" or raw_name == "NATIVE":
		return "MAIN"
	return raw_name


static func _collect_saves(pass_desc: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var raw_saves: Variant = pass_desc.get("saves", PackedStringArray())
	if raw_saves is PackedStringArray or raw_saves is Array:
		for s: Variant in raw_saves:
			var name := String(s).strip_edges()
			if not name.is_empty() and not out.has(name):
				out.append(name)
	if out.is_empty():
		var single := String(pass_desc.get("save", "")).strip_edges()
		out.append(single if not single.is_empty() else "MAIN")
	return out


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
	var re := RegEx.new()
	re.compile("\\b([A-Za-z_][A-Za-z0-9_]*)_(?:tex|texOff)\\s*\\(")
	for m: RegExMatch in re.search_all(body):
		var tname := m.get_string(1)
		if not tname.is_empty() and tname != "L" and not out.has(tname):
			out.append(tname)
	return out


static func _is_void_hook(body: String) -> bool:
	var re := RegEx.new()
	re.compile("\\bvoid\\s+hook\\s*\\(")
	return re.search(body) != null


static func _clean_glsl_body(body: String) -> String:
	var cleaned_lines := PackedStringArray()
	for line: String in body.split("\n"):
		var stripped := line.strip_edges()
		if stripped.begins_with("#define"):
			var cidx := line.find("//")
			if cidx >= 0:
				line = line.substr(0, cidx).strip_edges(false, true)
		cleaned_lines.append(line)
	var text := "\n".join(cleaned_lines)
	# Normalize `hook(void)` -> `hook()` for clean GLSL 450 compatibility.
	var re_void := RegEx.new()
	re_void.compile("\\b(vec4|void)\\s+hook\\s*\\(\\s*void\\s*\\)")
	text = re_void.sub(text, "$1 hook()", true)
	return text
