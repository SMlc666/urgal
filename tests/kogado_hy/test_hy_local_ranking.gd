extends SceneTree
## Generated v3 archives, DFM controls, artwork and hand-authored native
## ranking records. Hit the ordinary Window input and actual framebuffer.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const PAPER := Color8(13, 27, 41)
const ROW := Color8(70, 80, 90)
const TILES := [Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW]
var failures := 0
var checks := 0

class Profile extends SrTitleProfile:
	var cues: Array[String] = []
	func ui_se_path(event: String, control: String) -> String:
		var path := super.ui_se_path(event, control)
		if not path.is_empty():
			cues.append(path)
		return path

class Art extends RefCounted:
	var images := {}
	func has_entry(path: String) -> bool:
		return images.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return images.get(path, PackedByteArray())


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


static func _color(tile: int) -> Color:
	return Color8(30 + tile, 60 + 2 * tile, 90 + tile)


static func _song_color(i: int) -> Color:
	return Color8(i + 30, 100, 200 - i)


# Intentionally use different control placement than the stock DFM, and
# AutoSize placeholder bounds for buttons. Only the published names/callbacks
# and native glyph/row dimensions are shared.
static func _node(kind: String, id: String, bounds: Rect2i, props := {}) -> Dictionary:
	var fields := {"Parent": "SongRankingPanel", "OffsetX": bounds.position.x,
		"OffsetY": bounds.position.y, "SizeX": bounds.size.x, "SizeY": bounds.size.y}
	fields.merge(props, true)
	return {"class": kind, "name": id, "props": fields}


static func _form() -> Dictionary:
	var children := [{"class": "THyRGBPanel", "name": "SongRankingPanel",
		"props": {"SizeX": 640, "SizeY": 480, "Text": "RankBGRanking.png"}}]
	for i in range(10):
		var y := 45 + i * 38
		children.append(_node("THyRGBPanel", "PanelBase%d" % i, Rect2i(11, y, 416, 34)))
		children.append(_node("THyRGBPanel", "PanelSong%d" % i, Rect2i(12, y + 1, 172, 32)))
		children.append(_node("THyRGBNum", "NumScore%d" % i, Rect2i(190, y, 153, 34),
			{"Column": 9, "AutoSize": false}))
		children.append(_node("THyRGBPanel", "PanelName%d" % i, Rect2i(365, y, 68, 34),
			{"Text": "MustNotDrawDesignerPlaceholder.png"}))
	for i in range(6):
		var id: String = ["BtnEasy", "BtnNormal", "BtnHard", "BtnBack", "BtnFwd", "BtnExit"][i]
		children.append(_node("THyRGBBtn", id, Rect2i(465, 30 + i * 60, 8, 8),
			{"Text": "Fixture" + id + ".png", "NumBlock": 4, "PatFocus": 1, "PatDisable": 1,
			"PatSelected": int(i < 3), "PatDown": int(i >= 3), "OnClick": id + "Click"}))
	children.append(_node("THyRGBNum", "NumCurPg", Rect2i(550, 30, 8, 16), {"Column": 1, "AutoSize": false}))
	children.append(_node("THyRGBNum", "NumMaxPg", Rect2i(568, 30, 8, 16), {"Column": 1, "AutoSize": false}))
	return {"class": "TSongRankingMenu", "children": children}


static func _art() -> Art:
	var art := Art.new()
	art.images["RankBGRanking"] = UrgalSurface.new(640, 480, PAPER).image.save_png_to_buffer()
	art.images["RankBase.png"] = UrgalSurface.new(416, 34, ROW).image.save_png_to_buffer()
	var alphabet := UrgalSurface.new(17, 34 * 45)
	for i in range(45):
		alphabet.image.fill_rect(Rect2i(0, i * 34, 17, 34), _color(i))
	art.images["RankAlphabet.png"] = alphabet.image.save_png_to_buffer()
	var nums := UrgalSurface.new(8, 160)
	for i in range(10):
		nums.image.fill_rect(Rect2i(0, i * 16, 8, 16), _color(i))
	art.images["RankNum.png"] = nums.image.save_png_to_buffer()
	for id in ["BtnEasy", "BtnNormal", "BtnHard", "BtnBack", "BtnFwd", "BtnExit"]:
		var strip := UrgalSurface.new(50, 20 * 4)
		for i in range(4):
			strip.image.fill_rect(Rect2i(0, i * 20, 50, 20), TILES[i])
		art.images["Fixture" + id] = strip.image.save_png_to_buffer()
	art.images["TitleBack"] = UrgalSurface.new(640, 480, Color.PURPLE).image.save_png_to_buffer()
	for spec in Forms.TITLE_BUTTONS:
		var key: String = spec.res.get_file()
		art.images[key] = UrgalSurface.new(80, 22 * 3, Color.WHITE).image.save_png_to_buffer()
	# Fixture masks/assets only: exercise real entry and return coordinators.
	art.images["FadeMask10_StripesN.bmp"] = UrgalSurface.new(640, 480, Color.GRAY).image.save_png_to_buffer()
	art.images["Wait"] = UrgalSurface.new(240, 352, Color.CORAL).image.save_png_to_buffer()
	art.images["FadeMask16_Noise.bmp"] = UrgalSurface.new(640, 480, Color.GRAY).image.save_png_to_buffer()
	return art


# Native 0x0300 directory with separate 21-byte stems / 3-byte extension,
# deliberately not the old test fixture convention containing a dot in stem.
static func _pack(path: String, entries: Dictionary) -> void:
	var data := PackedByteArray()
	var table := PackedByteArray()
	for name: String in entries:
		var record := name.get_basename().to_ascii_buffer()
		record.resize(21)
		var ext := name.get_extension().to_ascii_buffer()
		ext.resize(3)
		record.append_array(ext)
		record.resize(48)
		var raw: PackedByteArray = entries[name]
		record.encode_u32(24, data.size())
		record.encode_u32(28, raw.size())
		record.encode_u32(32, raw.size())
		data.append_array(raw)
		table.append_array(record)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("HyPack")
	file.store_16(0x0300)
	file.store_32(data.size())
	file.store_32(entries.size())
	file.store_buffer(data)
	file.store_buffer(table)
	file.store_16(0)
	file.close()


func _make_song(dir: String, code: String, i: int, id_code := "", version := "Ver1.02",
		archive := "Song.pak", song_art := true) -> void:
	var song_dir := dir.path_join("Song").path_join(code)
	check(DirAccess.make_dir_recursive_absolute(song_dir) == OK, "prepare generated " + code)
	var entries := {"SONG.ID": ("%s\r\n%s\r\n-\r\n-\r\n-\r\n-\r\n-\r\n-\r\n" % [
		version, code.to_upper() if id_code.is_empty() else id_code]).to_ascii_buffer()}
	if song_art:
		entries["songname.png"] = UrgalSurface.new(172, 32, _song_color(i)).image.save_png_to_buffer()
	_pack(song_dir.path_join(archive), entries)


static func _record_offset(bank: int, slot: int) -> int:
	# Independent native bank order N/H/E; no production mapping helper.
	return 0x418 + bank * 0x1000 + slot * 16


func _fixture_records(codec: Object, p: KogadoHyMainPlayer) -> void:
	var raw := PackedByteArray()
	raw.resize(0x3470 + 8)
	raw.encode_u32(0x3470, 8)
	var keys: Array[String] = []
	for i in range(1, 20):
		keys.append("AA%02d" % i)
	for slot in range(keys.size()):
		var key := keys[slot].to_ascii_buffer()
		for i in range(4):
			raw[0x18 + slot * 4 + i] = key[i]
		for bank in range(3):
			var at := _record_offset(bank, slot)
			# Normal 12 valid rows; another 5 positive records are rejected
			# because installed metadata or package is wrong. Easy one, Hard
			# two; no Free Play unlock is needed. AA18 signed-negative.
			var score := 0
			if bank == 0:
				score = 2341 if slot == 1 else (999 - slot * 11 if slot < 17 else (0xffffffff if slot == 17 else 0))
			elif bank == 1 and slot in [1, 10]:
				score = 4321 + slot
			elif bank == 2 and slot == 4:
				score = 123
			raw.encode_u32(at, score)
			for j in range(8):
				raw[at + 4 + j] = (slot * 7 + bank * 41 + j) % 256
			var name: PackedByteArray = ["A-0?", "Z#+!", "B:9/"][bank].to_ascii_buffer()
			for j in range(4):
				raw[at + 12 + j] = name[j]
	var packed := "SR10".to_ascii_buffer()
	packed.resize(8)
	packed.encode_u32(4, raw.size())
	packed.append_array(codec.call("range_encode", raw))
	check(p.saves.write_bytes_atomic("SRSys.sav", packed) == OK, "authored native save written")
	check(p.system_data.load_from_sandbox(codec, p.saves), "authored native save parsed by production system data")
	check(p.system_data.get_song_high_score("AA05", 0) == 123
		and p.system_data.get_song_high_score("AA05", 1) == 955
		and p.system_data.get_song_high_score("AA02", 2) == 4322,
		"native Easy bank2, Normal bank0, Hard bank1")
	check(p.system_data.get_song_ranking_initials("AA05", 0).get_string_from_ascii() == "B:9/"
		and p.system_data.get_song_ranking_initials("AA05", 1).get_string_from_ascii() == "A-0?"
		and p.system_data.get_song_ranking_initials("AA05", 2).get_string_from_ascii() == "Z#+!",
		"four identity bytes follow the right native bank")
	check(p.system_data.get_song_high_score("AA18", 1) == 0, "signed nonpositive native score excluded")
	p.system_data.set_global_flag(23)
	check(p.system_data.save_to_sandbox(codec, p.saves) == OK, "unrelated flag update writes save")
	var saved := p.saves.read_bytes("SRSys.sav")
	var decoded: PackedByteArray = codec.call("range_decode", saved.slice(8), saved.decode_u32(4))
	check(decoded.size() == raw.size(), "wire length unchanged")
	for bank in range(3):
		for slot in range(keys.size()):
			var at := _record_offset(bank, slot)
			check(decoded.slice(at, at + 16) == raw.slice(at, at + 16), "opaque record unchanged %d/%d" % [bank, slot])
	check(p.system_data.record_song_score("AA02", 2, 8000), "native Hard record raised independently")
	check(p.system_data.record_song_score("AA20", 2, 1234), "new native record")
	check(p.system_data.save_to_sandbox(codec, p.saves) == OK, "score writes")
	saved = p.saves.read_bytes("SRSys.sav")
	decoded = codec.call("range_decode", saved.slice(8), saved.decode_u32(4))
	check(decoded.decode_u32(_record_offset(1, 1)) == 8000
		and decoded.slice(_record_offset(1, 1) + 4, _record_offset(1, 1) + 16) ==
			raw.slice(_record_offset(1, 1) + 4, _record_offset(1, 1) + 16), "updated score preserves loaded opaque/name bytes")
	for bank in range(3):
		var at := _record_offset(bank, 19)
		check(decoded.decode_u32(at) == (1234 if bank == 1 else 0)
			and decoded.slice(at + 4, at + 16) == PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 32, 32, 32, 32]),
			"new native record initializes unknown bytes and blank initials")
	check(p.system_data.load_from_sandbox(codec, p.saves), "cold reload of updated native record")


func _button(p: KogadoHyMainPlayer, id: String, pressed: bool) -> void:
	var b := p.extra_ui_renderer.ranking.tree.rect(id)
	var ev := InputEventMouseButton.new()
	ev.position = Vector2(b.get_center())
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	p.get_viewport().push_input(ev, true)


func _click(p: KogadoHyMainPlayer, id: String) -> void:
	_button(p, id, true)
	_button(p, id, false)


func _pix(p: KogadoHyMainPlayer, id: String, offset := Vector2i.ZERO) -> Color:
	return p.framebuffer.surface.image.get_pixelv(p.extra_ui_renderer.ranking.tree.rect(id).position + offset)


func _finish_wipe(p: KogadoHyMainPlayer) -> void:
	var until := Time.get_ticks_msec() + 3000
	while p._page_wipe.active() and Time.get_ticks_msec() < until:
		OS.delay_msec(35)
		p._process(0.035)
	check(not p._page_wipe.active(), "ranking entry publishes terminal wipe and releases input")


func _run() -> void:
	var p := KogadoHyMainPlayer.new()
	if not ClassDB.class_exists("UrgalHyCodec") or not Isolation.attach(root, p):
		printerr("[FAIL] native codec and isolated player required")
		p.free()
		quit(1)
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.set_process(false) # Drive the ordinary delivery coordinator explicitly.
	var dir := DirAccess.create_temp("rank-installed-generated")
	p.engine.game_dir = dir.get_current_dir()
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	var profile := Profile.new()
	p.engine.profile = profile
	var art := _art()
	p.vfs.mount_provider("SR", art, 100)
	p.surface_renderer.set_title_form(Forms.title())
	var r := p.extra_ui_renderer.ranking
	var bad := _form()
	bad.children[1].name = "WrongOwner"
	check(not r.bind(bad), "wrong DFM field rejected")
	p.enter_title()
	check(p.handle_logical_click(p.surface_renderer.title_rect("ranking").get_center()) == "ranking_unavailable"
		and p.app_state == p.AppState.TITLE, "missing form never changes owner")
	# Exercise the production shared form initializer too: a different
	# game/partial fixture can omit the other forms without losing Ranking.
	p.extra_ui_renderer.bind_forms(func(kind: String) -> Dictionary:
		return _form() if kind == "TSongRankingMenu" else {})
	check(p.extra_ui_renderer.uses_authored_form("TSongRankingMenu") and r.authored,
		"valid authored local Ranking through shared initializer")
	for i in range(1, 13):
		_make_song(p.engine.game_dir, "AA%02d" % i, i)
	_make_song(p.engine.game_dir, "AA13", 13, "WRNG")
	_make_song(p.engine.game_dir, "AA14", 14, "", "Ver1.03")
	_make_song(p.engine.game_dir, "AA15", 15, "", "Ver1.01", "Event.pak")
	_make_song(p.engine.game_dir, "AA16", 16, "aa16")
	_make_song(p.engine.game_dir, "AA18", 18)
	_make_song(p.engine.game_dir, "AA19", 19)
	# AA16's lowercase ID fails exact comparison; AA17 not installed.
	_fixture_records(p.engine.codec, p)
	profile.cues.clear()
	# Genuine complete Window gesture on an ordinary title control.
	Isolation.authored_click(p, p.surface_renderer.title_rect("ranking").get_center())
	check(p.app_state == p.AppState.RANKING_MENU and p._page_wipe.active(), "title Ranking dispatch to ordinary entry wipe")
	check(profile.cues == ["SR/SysSERain03.adp"], "source-backed title cue")
	_click(p, "BtnFwd")
	check(r.page == 0, "input cannot advance under wipe")
	_finish_wipe(p)
	check(r.rank == 1 and r.page == 0 and r.page_count == 2, "configured Normal, two opening pages")
	check(_pix(p, "PanelSong0") == _song_color(1) and _pix(p, "PanelSong9") == _song_color(10),
		"actual named image rows ordered by code, not by descending synthetic score")
	check(_pix(p, "PanelName0") == _color(0) and _pix(p, "PanelName0", Vector2i(17, 0)) == _color(26)
		and _pix(p, "PanelName0", Vector2i(34, 0)) == _color(33)
		and _pix(p, "PanelName0", Vector2i(51, 0)) == _color(32), "four native initials glyphs")
	check(_pix(p, "NumScore0") == ROW and _pix(p, "NumScore0", Vector2i(8 * 17, 0)) == _color(42),
		"right-aligned 999, no leading zero tiles")
	check(_pix(p, "NumCurPg") == _color(1) and _pix(p, "NumMaxPg") == _color(2),
		"actual page glyphs")
	check(_pix(p, "BtnNormal") == Color.BLUE and _pix(p, "BtnBack") == Color.YELLOW,
		"selected rank and disabled Back native atlas tiles")
	var cues_before := profile.cues.size()
	_click(p, "BtnNormal")
	_click(p, "BtnBack")
	check(profile.cues.size() == cues_before, "selected/disabled button is silent")
	_button(p, "BtnFwd", true)
	_button(p, "BtnExit", false)
	check(r.page == 0 and p.app_state == p.AppState.RANKING_MENU, "release on another button cannot retarget")
	_button(p, "BtnFwd", true)
	p._forms.window_event(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_button(p, "BtnFwd", false)
	p._forms.window_event(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	check(r.page == 0 and r.tree.capture.is_empty(), "focus loss disarms the original press")
	_click(p, "BtnFwd")
	check(r.page == 1 and _pix(p, "PanelSong0") == _song_color(11)
		and _pix(p, "PanelSong1") == _song_color(12) and _pix(p, "PanelBase2") == PAPER,
		"page 2 contains only valid installed positive rows; suffix cleared")
	check(not r.tree.enabled("BtnFwd") and r.tree.enabled("BtnBack"), "bounded page buttons")
	_click(p, "BtnEasy")
	check(r.rank == 0 and r.page == 0 and r.page_count == 2 and _pix(p, "PanelSong0") == _song_color(5)
		and _pix(p, "PanelBase1") == PAPER, "native opening page-count quirk and independent Easy bank")
	_click(p, "BtnHard")
	check(r.rank == 2 and r.page == 0 and _pix(p, "PanelSong0") == _song_color(2)
		and _pix(p, "PanelSong1") == _song_color(11) and _pix(p, "PanelBase2") == PAPER,
		"independent Hard bank, uninstalled positive AA20 omitted")
	check(_pix(p, "PanelName0") == _color(25) and _pix(p, "PanelName0", Vector2i(17, 0)) == _color(27),
		"Hard initials change with bank")
	check(p.config_state.rank == 1, "Ranking tab does not modify configured music difficulty")
	_click(p, "BtnExit")
	check(p.app_state == p.AppState.TITLE_RETURN
		and profile.cues[-1] == "SR/SysSEClick05.adp", "authored Exit returns with distinct cue")
	p._process(32.0 / 30.0)
	check(p.app_state == p.AppState.TITLE_RETURN and p.framebuffer.surface.image.get_pixel(400, 430) == Color.CORAL,
		"actual exit paints Wait before title Noise")
	p._process(0.0)
	p._process(32.0 / 30.0)
	check(p.app_state == p.AppState.TITLE, "shared title supervisor return")
	p.system_data.high_scores.clear()
	profile.cues.clear()
	Isolation.authored_click(p, p.surface_renderer.title_rect("ranking").get_center())
	_finish_wipe(p)
	check(r.page_count == 0 and _pix(p, "NumCurPg") == _color(0) and _pix(p, "NumMaxPg") == _color(0),
		"empty save opens a genuine 0/0 Ranking page")
	for id in ["BtnEasy", "BtnNormal", "BtnHard", "BtnBack", "BtnFwd"]:
		check(not r.tree.enabled(id), "empty page disables " + id)
	_click(p, "BtnExit")
	check(Isolation.finish_title_return(p), "empty page can return")
	# Opening rank has no score. Another rank is eligible: native keeps
	# 0/0 pagination even when a tab draws a row. Missing artwork must
	# not bleed pixels from the prior page or borrow a different asset.
	p.system_data.high_scores = {"AA01": [81, 0, 0], "AA17": [85, 0, 0]}
	_make_song(p.engine.game_dir, "AA17", 17, "", "Ver1.00", "Song.pak", false)
	Isolation.authored_click(p, p.surface_renderer.title_rect("ranking").get_center())
	_finish_wipe(p)
	check(r.page_count == 0 and r.tree.enabled("BtnEasy"), "different-rank positive record enables native tab")
	_click(p, "BtnEasy")
	check(r.rank == 0 and _pix(p, "PanelSong0") == _song_color(1)
		and _pix(p, "PanelBase1") == PAPER and _pix(p, "NumCurPg") == _color(0)
		and _pix(p, "NumMaxPg") == _color(0) and not r.tree.enabled("BtnFwd"),
		"native 0/0 opening count retained and missing image row hidden")
	_click(p, "BtnExit")
	check(Isolation.finish_title_return(p), "return from other rank")
	check(p.handle_logical_click(p.surface_renderer.title_rect("net_rank").get_center()) == "net_rank"
		and p.app_state == p.AppState.TITLE, "Internet Ranking remains a separate unimplemented route")
	art.images.erase("RankAlphabet.png")
	p.surface_renderer._surface_cache.erase("SR/RankAlphabet.png")
	check(p.handle_logical_click(p.surface_renderer.title_rect("ranking").get_center()) == "ranking_unavailable"
		and p.app_state == p.AppState.TITLE, "missing required glyph atlas cannot enter fabricated page")
	p.free()
	print("Hy local ranking checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
