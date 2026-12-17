extends "res://tools/sr_runtime_observer/extract_free_play_selector.gd"

## Additional private, authored inputs only; never capture a game's pixels
## or run a chart to build the expected notes/background.
func _extend_captures(engine: UrgalKogadoHyEngine, title: HySurfaceRenderer,
		extra: HyExtraUiRenderer, game: String, captures: Dictionary) -> bool:
	if OS.get_environment("SR_FREE_PLAY_CONTINUATION") != "1" \
			or extra.song_select_focus_period("play") != 12:
		return _reject_anchor(BAD_NOTE_FORM)
	var renderer := HyMusicuRenderer.new()
	renderer.configure(title)
	if not renderer.set_musicu_form(engine.get_dfm_form("TMusicUnit")) \
			or renderer.tree.event_name("BGPanel", "OnDraw") != "BGPanelDraw" \
			or renderer.tree.event_name("SheetP", "OnDraw") != "SheetPDraw" \
			or renderer.tree.rect("BGPanel") != Rect2i(0, 0, 640, 300) \
			or renderer.tree.rect("SheetP") != Rect2i(154, 300, 486, 180):
		return _reject_anchor(BAD_NOTE_FORM)

	# Native loads the BGPIC selected by Init. This pinned pack must contain
	# precisely the supported static arrangement, with no timed mutations.
	var song := HyPackVFSProvider.new()
	var wrong := HyPackVFSProvider.new()
	if not song.open(engine.song_archive_path("SR01"), engine.codec) \
			or not wrong.open(engine.song_archive_path("SR02"), engine.codec):
		return _reject_anchor(BAD_NOTE_ART)
	var shape := PackedStringArray()
	for raw: String in UrgalCp932Decoder.decode(song.read_entry("Anime.txt")).split("\n"):
		var line := raw.split("//", true, 1)[0].replace(" ", "").replace("\t", "").strip_edges()
		if not line.is_empty():
			shape.append(line.to_lower())
	if shape != PackedStringArray(["[load]", "bgpic,0,songbg.jpg", "[init]", "t0,bgpic,0,0",
			"[before]", "[perform]", "[after]"]):
		return _reject_anchor(BAD_NOTE_ART)
	var art := song.read_entry("songbg.jpg")
	if art.is_empty() or art != song.read_entry("songbg"):
		return _reject_anchor(BAD_NOTE_ART)
	var bg := UrgalSurface.from_bytes(art)
	var negative := UrgalSurface.from_bytes(wrong.read_entry("songbg"))
	if not _save_asset(captures, "sr01_init_picture", bg, Vector2i(640, 300)) \
			or not _save_asset(captures, "sr02_picture_control", negative, Vector2i(640, 300)):
		return _reject_anchor(BAD_NOTE_ART)
	for rec: Array in [["sr_staff", "SR/SongSheet", Vector2i(486, 180)],
			["sr_stem_atlas", "SR/SongNote", Vector2i(135, 132)],
			["sr_letter_atlas", "SR/SongAlphabet", Vector2i(270, 69)]]:
		if not _save_asset(captures, rec[0], title.load_surface(rec[1]), rec[2]):
			return _reject_anchor(BAD_NOTE_ART)

	# Read the source note independently of the player's parser/projection.
	if not _verify_chart(game, song.read_entry("song")):
		return _reject_anchor(BAD_NOTE_CHART)

	extra._song.set_state("BtnPlay", {"enabled": true})
	if extra.hit_test_song_select(Vector2i(321, 445)) != "play":
		return _reject_anchor(BAD_NOTE_FORM)
	for phase in range(3):
		if not extra.render_song_select(game, engine.codec, "SR01", "play", 4*phase, "", false):
			return _reject_anchor(BAD_NOTE_ART)
		captures["sr01_play_focus_%d" % phase] = title.framebuffer.surface.image.duplicate()
	return true


func _save_asset(captures: Dictionary, name: String, surface: UrgalSurface, size: Vector2i) -> bool:
	if surface == null or not surface.is_valid() or surface.image.get_size() != size:
		return false
	captures[name] = surface.image.duplicate()
	return true


func _verify_chart(game: String, chart: PackedByteArray) -> bool:
	# 43E658..43E673 indexes the native ASCII table at VA 57DC24.
	# Pinned .data starts at 57D000 / raw 17BA00. 43C4ED..43C50F
	# projects non-Hard indices modulo ten, adjusting columns above 7.
	var exe := FileAccess.open(game.path_join("SR.exe"), FileAccess.READ)
	if exe == null:
		return false
	exe.seek(0x17ba00 + (0x57dc24 - 0x57d000))
	var native_keys := exe.get_buffer(128)
	if native_keys.size() != 128 or native_keys[111] != 16 or native_keys[108] != 6:
		return false
	var first := -1
	var last := -1
	for raw: String in UrgalCp932Decoder.decode(chart).split("\n"):
		var line := raw.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var fields := line.split(",")
		if fields.size() < 4 or not fields[0].strip_edges().is_valid_int():
			return false
		var pcm := int(fields[0].strip_edges())
		if pcm < last:
			return false
		last = pcm
		if fields[2].strip_edges() == "@":
			continue
		var key := fields[3].strip_edges()
		if key.length() != 1 or key.unicode_at(0) >= native_keys.size():
			return false
		var index := int(native_keys[key.unicode_at(0)])
		if index >= 30:
			return false
		var normal := index % 10
		if normal > 7:
			normal -= 5
		if first < 0:
			if key.to_lower() != "o" or normal != 6 or pcm != 869395:
				return false
			first = pcm
		elif normal == 6:
			return pcm - first == 1379692
	return false
