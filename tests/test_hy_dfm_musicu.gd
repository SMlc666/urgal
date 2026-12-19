extends SceneTree

var failures := 0


func _check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _panel(id: String, parent: String, pos: Vector2i, size: Vector2i, extra := {}) -> Dictionary:
	var props := {"Parent": parent, "OffsetX": pos.x, "OffsetY": pos.y, "SizeX": size.x, "SizeY": size.y}
	props.merge(extra)
	return {"class": "THyRGBPanel", "name": id, "props": props}


func _initialize() -> void:
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(null, fb)
	var r := HyMusicuRenderer.new()
	r.configure(sr)
	var mc := HyMusicuController.new()
	var digits := UrgalSurface.new(3, 40)
	digits.fill_rect(Rect2i(0, 4, 3, 4), Color.RED)
	digits.fill_rect(Rect2i(0, 8, 3, 4), Color.BLUE)
	sr._surface_cache["SR/SongScore"] = digits
	sr._surface_cache["SR/SongScoreFrame"] = UrgalSurface.new(30, 20, Color.YELLOW)
	sr._surface_cache["SR/SongSheet"] = UrgalSurface.new(150, 130, Color.WHITE)
	# Native 57DCA4 / 57DCCC: D and K share a colour column, but use
	# opposite stem rows. Construct sparse keyed atlases without game assets.
	var notes := UrgalSurface.new(135, 132, Color.BLACK)
	notes.fill_rect(Rect2i(54 + 23, 0, 2, 66), Color.GREEN)
	notes.fill_rect(Rect2i(54, 43, 27, 23), Color.GREEN)
	notes.fill_rect(Rect2i(54, 66, 27, 23), Color.BLUE)
	notes.fill_rect(Rect2i(54 + 2, 66, 2, 66), Color.BLUE)
	notes.fill_rect(Rect2i(108, 43, 27, 23), Color.CYAN)
	notes.fill_rect(Rect2i(108, 66, 27, 23), Color.MAGENTA)
	var letters := UrgalSurface.new(270, 69, Color.MAGENTA)
	letters.fill_rect(Rect2i(54, 0, 27, 23), Color.GREEN_YELLOW)
	letters.fill_rect(Rect2i(54 + 11, 8, 3, 5), Color.YELLOW)
	letters.fill_rect(Rect2i(135 + 10, 6, 5, 3), Color.RED)
	sr._surface_cache["SR/SongNote"] = notes
	sr._surface_cache["SR/SongAlphabet"] = letters
	sr._surface_cache["SR/SongHitLamp"] = UrgalSurface.new(9, 9, Color.RED)
	var origin := Vector2i(17, 31)
	var parent := Vector2i(25, 7)
	var units := Vector2i(12, 5)
	var tens := Vector2i(3, 5)
	var sheet := Vector2i(45, 40)
	var lamp := Vector2i(78, 41)
	var form := {"class": "TMusicUnit", "children": [
		_panel("Score01", "ScoreFrameP", tens, Vector2i(3, 4), {"NumBlock": 10, "Visible": false}),
		_panel("Score00", "ScoreFrameP", units, Vector2i(3, 4), {"NumBlock": 10}),
		_panel("ScoreFrameP", "MusicPanel", parent, Vector2i(30, 20)),
		_panel("SheetP", "MusicPanel", sheet, Vector2i(7, 7), {"OnDraw": "SheetPDraw"}),
		_panel("HitLamp", "MusicPanel", lamp, Vector2i(9, 9), {"Visible": false}),
		_panel("MusicPanel", "", origin, Vector2i(300, 300)),
	]}
	_check(r.set_musicu_form(form), "Shuffled authored panels accepted")
	_check(r.tree.rect("SheetP") == Rect2i(origin + sheet, Vector2i(150, 130)), "Sheet fits its loaded atlas")
	mc.score = 12
	mc.set_clock_pcm(100 * 441)
	mc.notes.append({"key": "k", "pcm_pos": 23 * 441, "judged": false})
	mc.notes.append({"key": "d", "pcm_pos": 100 * 441, "judged": false})
	mc.notes.append({"key": "k", "pcm_pos": 135 * 441, "judged": false})
	mc.notes.append({"key": "k", "pcm_pos": 161 * 441, "judged": false})
	mc.hit_lamp_timer = 0.1
	_check(r.render_musicu_frame(mc), "Render live panels")
	var im := fb.surface.image
	# 441681 projects from SheetP x+84, not from the independent lamp.
	var note := origin + sheet + Vector2i(84, 65)
	var k := origin + sheet + Vector2i(119, 55)
	_check(im.get_pixelv(note) == Color.WHITE and im.get_pixelv(note + Vector2i(23, 0)) == Color.GREEN, "D stem and keyed sheet")
	_check(im.get_pixelv(note + Vector2i(11, 51)) == Color.YELLOW and im.get_pixelv(note + Vector2i(0, 43)) == Color.GREEN, "D glyph sits on lower head")
	_check(im.get_pixelv(k + Vector2i(10, 6)) == Color.RED and im.get_pixelv(k) == Color.BLUE and im.get_pixelv(k + Vector2i(2, 65)) == Color.BLUE, "K glyph sits on upper head with full stem")
	_check(im.get_pixelv(origin + sheet + Vector2i(8, 55)) == Color.WHITE and im.get_pixelv(origin + sheet + Vector2i(9, 55)) == Color.BLUE, "Left margin clips at x=9")
	_check(im.get_pixelv(origin + sheet + Vector2i(149, 55)) == Color.BLUE and im.get_pixelv(origin + sheet + Vector2i(150, 55)) == Color.BLACK, "Right edge clips to smaller sheet")
	_check(im.get_pixelv(note + Vector2i(0, 64)) == Color.GREEN and im.get_pixelv(note + Vector2i(0, 65)) == Color.BLACK, "Bottom clips to smaller sheet")
	_check(im.get_pixelv(origin + lamp) == Color.RED, "Timed lamp appears")
	mc.notes[1].automatic = true
	mc.notes[2].automatic = true
	r.render_musicu_frame(mc)
	_check(im.get_pixelv(note + Vector2i(0, 43)) == Color.CYAN and im.get_pixelv(note + Vector2i(11, 51)) == Color.YELLOW,
		"automatic lower head uses pattern 4 without changing D")
	_check(im.get_pixelv(k) == Color.MAGENTA and im.get_pixelv(k + Vector2i(10, 6)) == Color.RED,
		"automatic upper head uses pattern 9 without changing K")
	mc.notes[1].automatic = false
	mc.notes[2].automatic = false
	lamp += Vector2i(15, 0)
	r.tree.set_rect("HitLamp", Rect2i(lamp, Vector2i(9, 9)))
	r.render_musicu_frame(mc)
	_check(im.get_pixelv(origin + lamp) == Color.RED and im.get_pixelv(origin + lamp - Vector2i(15, 0)) == Color.WHITE and im.get_pixelv(note + Vector2i(11, 51)) == Color.YELLOW, "Lamp moves independently from notes")
	sheet += Vector2i(0, 7)
	r.tree.set_rect("SheetP", Rect2i(sheet, Vector2i(150, 130)))
	r.render_musicu_frame(mc)
	note += Vector2i(0, 7)
	_check(im.get_pixelv(note + Vector2i(11, 51)) == Color.YELLOW and im.get_pixelv(note + Vector2i(11, 44)) == Color.GREEN and im.get_pixelv(origin + lamp) == Color.RED, "Notes move with SheetP only")
	_check(im.get_pixelv(origin + parent + units) == Color.BLUE, "Units follow both parents")
	_check(im.get_pixelv(origin + parent + tens) == Color.RED, "Tens become visible")
	mc.score = 2
	mc.hit_lamp_timer = 0.0
	r.tree.set_state("SheetP", {"OnDraw": "unknown"})
	r.render_musicu_frame(mc)
	_check(im.get_pixelv(origin + parent + tens) == Color.YELLOW, "Unused digits disappear")
	_check(im.get_pixelv(origin + lamp) == Color.BLACK and im.get_pixelv(note + Vector2i(11, 51)) == Color.WHITE,
		"Inactive lamp and unbound OnDraw leave sheet unobscured")
	r.tree.set_state("ScoreFrameP", {"visible": false})
	r.render_musicu_frame(mc)
	_check(im.get_pixelv(origin + parent + units) == Color.BLACK, "Parent visibility suppresses score")
	_check(not r.set_musicu_form({"class": "TMusicSelMenu", "children": form.children})
		and not r.tree.rect("SheetP").has_area() and not r.render_musicu_frame(mc),
		"Jukebox cannot bind as rhythm form or synthesize a rhythm frame")
	_check(r.set_musicu_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").musicu()),
		"Gauge uses explicitly authored synthetic panels")
	_check_gauge(r, mc)
	_check_decoration(r, sr, mc)
	fb.free()
	if failures == 0:
		print("[PASS] Hy TMusicUnit panel projection, atlas, dynamic visibility and OnDraw")
	quit(1 if failures else 0)


func _check_gauge(r: HyMusicuRenderer, mc: HyMusicuController) -> void:
	for sample in [
		[0, 0, [0, 1, 2, 3, 4], 1],
		[20, 0, [5, 6, 2, 3, 4], 1],
		[21, 12, [5, 6, 2, 3, 4], 2],
		[39, 8, [5, 6, 7, 3, 4], 10],
		[40, 0, [5, 6, 7, 8, 4], 1],
		[49, 4, [10, 11, 12, 13, 4], 10],
		[50, 8, [15, 16, 17, 18, 19], 1],
		[59, 12, [10, 11, 12, 13, 14], 10],
	]:
		mc.gauge = sample[0]
		r.render_musicu_frame(mc, sample[1])
		for i in range(5):
			_check(r.tree.frame("PopBig%02d" % i) == sample[2][i], "large lamp %d at %d" % [i, mc.gauge])
		for i in range(10):
			_check(r.tree.frame("PopSmall%02d" % i) == i + (10 if i < sample[3] else 0), "small lamp %d at %d" % [i, mc.gauge])


func _check_decoration(r: HyMusicuRenderer, sr: HySurfaceRenderer, mc: HyMusicuController) -> void:
	var dst := sr.framebuffer.surface
	var overlay := UrgalSurface.new(6, 2, Color.MAGENTA)
	overlay.image.set_pixel(1, 0, Color8(255, 12, 255)) # within the original 5% tolerance
	overlay.image.set_pixel(2, 0, Color8(255, 13, 255))
	overlay.image.set_pixel(3, 0, Color(0, 1, 0, 0)) # non-key forces opaque
	var form := {"class": "TMusicUnit", "children": [
		_panel("MusicPanel", "", Vector2i.ZERO, Vector2i(640, 480)),
		_panel("BGPanel", "MusicPanel", Vector2i.ZERO, Vector2i(6, 2), {"OnDraw": "BGPanelDraw"}),
		_panel("FrameTop", "MusicPanel", Vector2i.ZERO, Vector2i(6, 2)),
	]}
	_check(r.set_musicu_form(form), "bind a keyed frame over a changing song")
	sr._surface_cache["SR/SongFrameTop"] = overlay
	var original := overlay.image.get_data()
	for color in [Color.WHITE, Color.BLUE]:
		r.song_bg_surface = UrgalSurface.new(6, 2, color)
		r.render_musicu_frame(mc)
		_check(dst.image.get_pixel(1, 0) == color and dst.image.get_pixel(2, 0) == Color8(255, 13, 255)
			and dst.image.get_pixel(3, 0) == Color.GREEN, "key holes track the current song, not a cached frame")
	_check(overlay.image.get_data() == original, "keying must not mutate a shared atlas")
	overlay.image.set_pixel(3, 0, Color.RED)
	r.render_musicu_frame(mc)
	_check(dst.image.get_pixel(3, 0) == Color.RED, "in-place atlas edit invalidates keyed pixels")
	sr._surface_cache["SR/SongFrameTop"] = UrgalSurface.new(6, 2, Color.CYAN)
	r.render_musicu_frame(mc)
	_check(dst.image.get_pixel(3, 0) == Color.CYAN, "same-sized replacement from another mount")
	var old_mask: WeakRef = weakref(r.tree.node("FrameTop").state.blit.get_bound_arguments().back().mask)
	r.render_musicu_frame(mc)
	_check(old_mask.get_ref() != null, "unchanged source keeps the same prepared mask")
	r.set_musicu_form(form)
	_check(old_mask.get_ref() == null, "rebinding releases the old form's decoration mask")
	var slot := HyMusicuRenderer.Binding.KeyedPanel.new()
	var tile := Rect2i(0, 0, 6, 2)
	for format in [Image.FORMAT_RGBA8, Image.FORMAT_RGB565]:
		overlay.image.convert(format)
		for key in [Color.MAGENTA, Color.GREEN]:
			var reference := UrgalSurface.new(6, 2, Color.BLUE)
			reference.blit_colorkey(overlay, tile, Vector2i.ZERO, key, 0.05)
			dst.fill_rect(tile, Color.BLUE)
			HyMusicuRenderer.Binding._keyed(overlay.image, tile, Vector2i.ZERO, sr, key, slot)
			_check(dst.image.get_region(tile).get_data() == reference.image.get_data(),
				"key/format changes match scalar blit")
