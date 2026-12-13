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
	sr._surface_cache["SR/SongNote"] = UrgalSurface.new(108, 99, Color.GREEN)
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
	mc.notes.append({"key": "q", "pcm_pos": 0, "judged": false})
	mc.hit_lamp_timer = 0.1
	_check(r.render_musicu_frame(mc), "Render live panels")
	var im := fb.surface.image
	var note := origin + Vector2i(lamp.x + 4, sheet.y + 42)
	_check(im.get_pixelv(note) == Color.GREEN, "Note follows lamp center and sheet origin")
	_check(im.get_pixelv(origin + lamp) == Color.RED, "Timed lamp appears")
	_check(im.get_pixelv(origin + parent + units) == Color.BLUE, "Units follow both parents")
	_check(im.get_pixelv(origin + parent + tens) == Color.RED, "Tens become visible")
	mc.score = 2
	mc.hit_lamp_timer = 0.0
	r.tree.set_state("SheetP", {"OnDraw": "unknown"})
	r.render_musicu_frame(mc)
	_check(im.get_pixelv(origin + parent + tens) == Color.YELLOW, "Unused digits disappear")
	_check(im.get_pixelv(origin + lamp) == Color.WHITE and im.get_pixelv(note) == Color.WHITE,
		"Inactive lamp and unbound OnDraw leave sheet unobscured")
	r.tree.set_state("ScoreFrameP", {"visible": false})
	r.render_musicu_frame(mc)
	_check(im.get_pixelv(origin + parent + units) == Color.BLACK, "Parent visibility suppresses score")
	_check(not r.set_musicu_form({"class": "TMusicSelMenu", "children": form.children})
		and r.tree.rect("SheetP").position == HyOriginalLayout.MUSIC_SHEET_POS, "Jukebox cannot bind as rhythm form")
	fb.free()
	if failures == 0:
		print("[PASS] Hy TMusicUnit panel projection, atlas, dynamic visibility and OnDraw")
	quit(1 if failures else 0)
