extends SceneTree
## Real TextServer atlas -> Hy CPU framebuffer. No game or user files.
const Fonts := preload("res://addons/urgal_core/text/game_fonts.gd")
const FontPanel := preload("res://core/launcher/mobile/font_panel.gd")
const Layout := preload("res://engines/entis_gls/generated/scripts/native_text_layout.gd")
var failures := 0
var checks := 0


func _initialize() -> void:
	call_deferred("_run")


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)


func _cell(font: HyBitmapFont, ch: String) -> Rect2i:
	var target := UrgalSurface.new(20, 23, Color.TRANSPARENT)
	font.draw_text_cells(target, ch, Rect2i(0, 0, 20, 23), Vector2i(20, 23), Color.WHITE, Color.TRANSPARENT)
	return target.image.get_used_rect()


func _coverage(font: HyBitmapFont) -> void:
	var table := FileAccess.get_file_as_bytes(UrgalCp932Decoder.TABLE_PATH)
	var seen := {}
	var private_count := 0
	var printed := 0
	for i in range(0, table.size(), 2):
		var c := table.decode_u16(i)
		if c == 0 or seen.has(c):
			continue
		seen[c] = true
		if c >= 0xe000 and c <= 0xf8ff:
			private_count += 1
			continue
		var cell := _cell(font, String.chr(c))
		if c == 0x3000:
			check(not cell.has_area(), "Fullwidth space must remain blank")
			continue
		check(cell.has_area() and not font.missing.has(c), "No real ink at U+%04X" % c)
		printed += 1
	check(printed == 7325 and private_count == 1880, "Unexpected CP932 coverage inventory")
	print("CP932: ", printed, " ink checks including the ≒ vector fallback; 1 space; ", private_count, " private-use excluded")


func _dialogs(font: HyBitmapFont) -> void:
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(UrgalVFS.new(), fb)
	sr.font = font
	for novel in [false, true]:
		var state := {"message": Fonts.SAMPLE, "novel_mode": novel, "visible_chars": 5}
		check(sr.render_avg_frame(state, false), "Draw normal and novel at native resolution")
		var rect := sr._avg_panels().tree.rect("NovelText" if novel else "MesText")
		var pixels := []
		for i in 6:
			var origin := rect.position + Vector2i(20 * i, 0)
			var count := 0
			for y in 23:
				for x in 20:
					if fb.surface.image.get_pixelv(origin + Vector2i(x, y)).r > 0.5:
						count += 1
			pixels.append(count)
			check(count > 0 if i < 5 else count == 0, "Reveal prefix and no hidden text")
		print("Novel" if novel else "Message", " ink per cell ", pixels)
		check(font.missing.is_empty(), "Expected real glyphs, not boxes")
	fb.free()


func _preferences(face: FontFile) -> void:
	var panel := FontPanel.new()
	root.add_child(panel)
	panel.open()
	panel._picking = true
	panel._picked(false, PackedStringArray(), 0)
	check(not panel._picking and panel.visible and not panel._pick.disabled, "Picker cancel keeps the preview")
	panel._picking = true
	panel._picked(true, PackedStringArray(["content://invalid/tree/abc"]), 0)
	check(not panel._reader.is_started(), "Do not read an arbitrary folder as a font")
	panel._import(face.data.slice(0, 80))
	check(panel._save.disabled and Fonts.selected() == null, "Reject truncated document")
	panel._import(face.data)
	check(not panel._save.disabled and Fonts.selected() == null and panel._sample.has_theme_font_override("font"), "Preview before saving")
	panel._back.pressed.emit()
	check(not FileAccess.file_exists(Fonts._local_path), "Back discards uncommitted bytes")
	panel.open()
	panel._import(face.data)
	panel._save.pressed.emit()
	check(not panel.visible and Fonts.selected() != null, "Explicit save")
	Fonts._loaded = false
	Fonts._custom = null
	var restored := Fonts.selected()
	check(restored != null and restored.data == face.data, "Reload without URI permission")
	panel.open()
	panel._reset.pressed.emit()
	panel._save.pressed.emit()
	check(Fonts.selected() == null and not FileAccess.file_exists(Fonts._local_path), "Reset local copy")
	panel.free()


func _run() -> void:
	var temp := DirAccess.create_temp("font-test")
	Fonts._local_path = temp.get_current_dir().path_join("local.bin")
	var none := HyBitmapFont.new(20, [])
	for ch in ["Я", "雨", "𠀀"]:
		check(_cell(none, ch).has_area() and none.missing.has(ch.unicode_at(0)), "Visible missing marker " + ch)
	check(not _cell(none, " ").has_area(), "Space must not become a marker")
	var latin := ThemeDB.fallback_font
	var limited := HyBitmapFont.new(20, [latin])
	check(_cell(limited, "A").has_area() and not limited.missing.has(65), "Real Latin ink")
	check(_cell(limited, "雨").has_area() and limited.missing.has(0x96e8), "Latin-only control must expose missing CJK")
	check(Fonts.decode(PackedByteArray([0, 1, 0, 0])) == null, "Reject invalid SFNT")
	var face := Fonts.bundled()
	if face == null:
		check(not OS.get_cmdline_user_args().has("--require-bundled"), "Required Android font missing")
		print("NOT_RUN bundled Japanese fixture (stage it for the Android gate)")
	else:
		check(face.get_font_name() == "Noto Sans CJK JP", "Pinned Japanese face")
		var font := HyBitmapFont.new(20, [face], face)
		_coverage(font)
		_dialogs(font)
		var mixed := HyBitmapFont.new(20, [latin, face], face)
		for ch in ["雨", "Я", "ク", "今", "。", "A"]:
			check(_cell(mixed, ch).has_area() and not mixed.missing.has(ch.unicode_at(0)), "Real fallback for " + ch)
			check(mixed._get_glyph(ch.unicode_at(0)).adv == font._get_glyph(ch.unicode_at(0)).adv, "Preserve advance " + ch)
		check(_cell(mixed, "𠀀").has_area() and mixed.missing.has(0x20000), "Unsupported Unicode is visible but reported")
		_preferences(face)
		Layout.host_fallback = face
		var run := Layout.build("あ雨", latin, 20, 150, {}, false, null)
		check(run.ok and run.placements.size() == 2, "Hosted Entis keeps its own layout")
		Layout.host_fallback = null
	print("App fonts: ", checks, " checks; failures=", failures)
	quit(1 if failures else 0)
