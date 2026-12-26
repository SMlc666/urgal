extends RefCounted

## TSongRankingMenu: local SRSys records only. The DFM owns all geometry
## and button tiles; named assets below are the runtime replacements in
## SR.exe 44F9A0, not the designer's placeholder surfaces.
const HyTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const ROOT := "SongRankingPanel"
const TABS := ["BtnEasy", "BtnNormal", "BtnHard"] # port difficulty order
const ACTIONS := {
	"BtnEasy": "easy", "BtnNormal": "normal", "BtnHard": "hard",
	"BtnBack": "back", "BtnFwd": "next", "BtnExit": "exit",
}
const ROWS := 10
const GLYPH := Vector2i(17, 34)
const ALPHABET := "ABCDEFGHIJKLMNOPQRSTUVWXYZ-#.:/!?0123456789*+"
const ROW_FIELDS := ["PanelBase", "PanelSong", "PanelName", "NumScore"]
var tree := HyTree.new(true)
var renderer: HySurfaceRenderer
var authored := false
var rank := 1
var page := 0
var page_count := 0
var hovered := ""
var _rank_rows: Array[Array] = [[], [], []]
var _page_art := {}
var _system: HySystemData
var _game_dir := ""
var _codec: Object
var _input_projection := []


func bind(form: Dictionary) -> bool:
	close()
	authored = form.get("class") == "TSongRankingMenu" and tree.build(form, ROOT, "SR/") \
		and tree.rect(ROOT) == Rect2i(0, 0, 640, 480) and _kind(ROOT, "THyRGBPanel")
	if authored:
		for id: String in ACTIONS:
			authored = authored and _kind(id, "THyRGBBtn") and tree.event_name(id, "OnClick") == id + "Click"
		for id in ["NumCurPg", "NumMaxPg"]:
			authored = authored and _number(id, Vector2i(8, 16), 1)
		for i in range(ROWS):
			authored = authored and _kind("PanelBase%d" % i, "THyRGBPanel") \
				and _kind("PanelSong%d" % i, "THyRGBPanel") \
				and _kind("PanelName%d" % i, "THyRGBPanel") \
				and tree.rect("PanelName%d" % i).size == Vector2i(GLYPH.x * 4, GLYPH.y) \
				and _number("NumScore%d" % i, Vector2i(GLYPH.x * 9, GLYPH.y), 9)
	if not authored:
		tree.build({}, ROOT, "SR/")
	return authored


func _kind(id: String, kind: String) -> bool:
	return tree.node(id).get("class") == kind and tree.rect(id).has_area()


func _number(id: String, size: Vector2i, columns: int) -> bool:
	return _kind(id, "THyRGBNum") and tree.rect(id).size == size \
		and int(tree.node(id).props.get("Column", 1)) == columns


func _art(path: String, size: Vector2i, crop := false) -> bool:
	var surface := renderer.load_surface(path)
	if surface == null or not surface.is_valid():
		return false
	var actual := surface.image.get_size()
	return actual.x >= size.x and actual.y >= size.y if crop else actual == size


func _fit_panel(id: String, path: String) -> bool:
	tree.set_state(id, {"asset": path, "blocks": 1})
	# 40B060 -> 4D4EC0 attaches the decoded card and applies the
	# declared AutoSize policy. Do not freeze the design-time placeholder.
	return tree.fit_atlas(id, _load_asset)


func _prepare_art() -> bool:
	var background: String = tree.node(ROOT).state.asset
	if not _art(background, Vector2i(640, 480)) or not _art("SR/RankAlphabet.png", Vector2i(GLYPH.x, GLYPH.y * ALPHABET.length()), true) \
		or not _art("SR/RankNum.png", Vector2i(8, 160), true):
		return false
	for id: String in ACTIONS:
		if not tree.fit_atlas(id, renderer.load_surface):
			return false
		var node := tree.node(id)
		var surface := renderer.load_surface(node.state.asset)
		if HyTree.sprite_tile(surface, node.state).size != tree.rect(id).size or int(node.state.blocks) != 4:
			return false
	for i in range(ROWS):
		var id := "PanelBase%d" % i
		if not _fit_panel(id, "SR/RankBase.png"):
			return false
	return true


# 40E78C (AL=0) uses the installed Song.pak only, not Event.pak. The
# native SONG.ID header has at least eight text rows, a seven-byte
# version token (40E678), and the uppercased second row is the code.
static func _valid_song_id(raw: PackedByteArray, code: String) -> bool:
	if raw.is_empty() or raw.find(0) >= 0:
		return false
	# Count logical CRLF/LF/CR lines but decode only the two ASCII
	# fields used by the native test; descriptive rows may contain CP932.
	var lines := 0
	var first_two := PackedStringArray()
	var at := 0
	while at < raw.size():
		var end := at
		while end < raw.size() and raw[end] not in [10, 13]:
			end += 1
		if lines < 2:
			var field := raw.slice(at, end)
			for byte in field:
				if byte >= 128:
					return false
			first_two.append(field.get_string_from_ascii())
		lines += 1
		at = end + 1
		if end + 1 < raw.size() and raw[end] == 13 and raw[end + 1] == 10:
			at += 1
	if lines < 8 or first_two[0].length() != 7:
		return false
	if first_two[0][3] != "1" or first_two[0].substr(5, 2) not in ["00", "01", "02"]:
		return false
	return first_two[1] == code.to_upper()


static func _safe_code(code: String) -> bool:
	if code.length() != 4:
		return false
	for c in code:
		if c not in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-":
			return false
	return true


# Reject oversized/foreign-format SongName data before inflating pixels.
# This filename is native PNG, not a generic fallback format.
static func _song_name(data: PackedByteArray) -> UrgalSurface:
	if data.size() < 33 or data.slice(0, 8) != PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]) \
			or data.slice(8, 16) != PackedByteArray([0, 0, 0, 13, 73, 72, 68, 82]):
		return null
	var width := data[16] << 24 | data[17] << 16 | data[18] << 8 | data[19]
	var height := data[20] << 24 | data[21] << 16 | data[22] << 8 | data[23]
	if width < 1 or width > 640 or height < 1 or height > 480:
		return null
	return UrgalSurface.from_bytes(data)


func _song_pack(code: String) -> HyPackVFSProvider:
	var pak := HyPackVFSProvider.new()
	return pak if pak.open(UrgalResourcePath.child(_game_dir, "Song/%s/Song.pak" % code), _codec) else null


func open(game_dir: String, codec: Object, system: HySystemData, difficulty: int) -> bool:
	close()
	if not authored or renderer == null or renderer.framebuffer == null or codec == null \
			or system == null or difficulty not in [0, 1, 2] or not _prepare_art():
		return false
	_system = system
	_game_dir = game_dir
	_codec = codec
	rank = difficulty
	var codes := system.high_scores.keys()
	codes.sort()
	# 44F240/44F2AC enumerate the sorted 256-entry SRSys table, not
	# Free Play's unlock bits and not scores in descending order.
	for key in codes.slice(0, 256):
		var code := String(key)
		if not _safe_code(code):
			continue
		var eligible: Array[int] = []
		for r in range(3):
			if system.get_song_high_score(code, r) > 0:
				eligible.append(r)
		if eligible.is_empty():
			continue
		var pack := _song_pack(code)
		if pack == null or not _valid_song_id(pack.read_entry_bounded("SONG.ID", 4096), code):
			continue
		for r in eligible:
			_rank_rows[r].append(code)
	# 44F740 sets +11C once. Btn*Click calls 44F3F0(0) without
	# recalculating it; even unequal rank lengths retain the opening count.
	page_count = ceili(float(_rank_rows[rank].size()) / ROWS)
	for r in range(3):
		tree.set_state(TABS[r], {"enabled": not _rank_rows[r].is_empty()})
	_refresh_page()
	return true


func close() -> void:
	_input_projection.clear()
	cancel_pointer()
	_system = null
	_codec = null
	_game_dir = ""
	for rows in _rank_rows:
		rows.clear()
	_page_art.clear()
	page = 0
	page_count = 0


func _initials_art(initials: PackedByteArray) -> UrgalSurface:
	var surface := UrgalSurface.new(GLYPH.x * 4, GLYPH.y, Color.TRANSPARENT)
	var alphabet := renderer.load_surface("SR/RankAlphabet.png")
	# 44F0C4 / table 58F774: unsupported characters leave blank cells.
	# Copy RGBA into the intermediate, then blend once in the actual tree.
	for i in range(mini(4, initials.size())):
		var index := ALPHABET.find(char(initials[i]))
		if index >= 0:
			surface.blit_rect(alphabet, Rect2i(Vector2i(0, index * GLYPH.y), GLYPH), Vector2i(i * GLYPH.x, 0))
	return surface


func _refresh_page() -> void:
	_page_art.clear()
	var rows := _rank_rows[rank]
	for i in range(ROWS):
		var visible := false
		var index := page * ROWS + i
		if index < rows.size():
			var code: String = rows[index]
			var pack := _song_pack(code)
			if pack != null and _valid_song_id(pack.read_entry_bounded("SONG.ID", 4096), code):
				var song := _song_name(pack.read_entry_bounded("songname.png", 1024 * 1024))
				# 44F521 requires the song image before enabling row fields.
				# A corrupt/missing image must never expose a previous row.
				if song != null and song.is_valid() and song.get_width() <= 640 and song.get_height() <= 480:
					_page_art["@rank_song%d" % i] = song
					visible = _fit_panel("PanelSong%d" % i, "@rank_song%d" % i)
					_page_art["@rank_name%d" % i] = _initials_art(_system.get_song_ranking_initials(code, rank))
					tree.set_state("PanelName%d" % i, {"asset": "@rank_name%d" % i, "blocks": 1})
					tree.set_state("PanelBase%d" % i, {"asset": "SR/RankBase.png", "blocks": 1})
					tree.set_state("NumScore%d" % i, {"asset": "SR/RankAlphabet.png", "blocks": 10,
						"tile": Rect2i(Vector2i(0, 33 * GLYPH.y), GLYPH), "number": _system.get_song_high_score(code, rank)})
		for field in ROW_FIELDS:
			tree.set_state(field + str(i), {"visible": visible, "mouse": false})
	for r in range(3):
		tree.set_state(TABS[r], {"selected": r == rank})
	tree.set_state("NumCurPg", {"asset": "SR/RankNum.png", "blocks": 10, "tile": Rect2i(0, 0, 8, 16), "number": page + 1 if page_count > 0 else 0})
	tree.set_state("NumMaxPg", {"asset": "SR/RankNum.png", "blocks": 10, "tile": Rect2i(0, 0, 8, 16), "number": page_count})
	tree.set_state("BtnBack", {"enabled": page > 0})
	tree.set_state("BtnFwd", {"enabled": page + 1 < page_count})


func _load_asset(path: String) -> UrgalSurface:
	return _page_art.get(path) if path.begins_with("@") else renderer.load_surface(path)


func paint(publish := true) -> bool:
	if _system == null:
		return false
	var fb := renderer.framebuffer
	fb.surface.fill_rect(Rect2i(0, 0, 640, 480), Color.BLACK)
	for id: String in ACTIONS:
		tree.set_state(id, {"hovered": hovered == id})
	tree.paint(fb.surface, _load_asset)
	var projection := fb.new_input_projection()
	_input_projection = [projection, fb.get_instance_id(), tree.input_layout_revision, rank, page, page_count]
	if publish:
		fb.present_input_projection(projection)
	return true


func input_projection() -> int:
	return 0 if _input_projection.is_empty() else _input_projection[0]


func has_submitted_projection(fb: UrgalFramebuffer, system: HySystemData) -> bool:
	return authored and _system != null and _system == system and renderer != null \
		and is_instance_valid(fb) and fb == renderer.framebuffer and fb.is_visible_in_tree() \
		and fb.submitted_input_projection > 0 and _input_projection == [
			fb.submitted_input_projection, fb.get_instance_id(), tree.input_layout_revision, rank, page, page_count]


func move(pos: Vector2i) -> bool:
	var id := tree.hit_test(pos)
	if not tree.capture.is_empty() or hovered == id:
		return false
	hovered = id
	return true


func press(pos: Vector2i) -> bool:
	var id := tree.press(pos)
	if id.is_empty():
		return false
	hovered = id
	return true


func release(pos: Vector2i) -> String:
	var id := tree.release(pos)
	move(pos)
	return ACTIONS.get(id, "")


func cancel_pointer(clear_hover := true) -> bool:
	var dirty := not tree.capture.is_empty() or (clear_hover and not hovered.is_empty())
	tree.cancel_press()
	if clear_hover:
		hovered = ""
	return dirty


# Callback acceptance is distinct from a button hit. Selected tab and
# terminal page controls never play a cue; only successful transitions do.
func can_activate(action: String) -> bool:
	if _system == null:
		return false
	var id: String = ACTIONS.find_key(action) if action in ACTIONS.values() else ""
	if id.is_empty() or not tree.interactive(id):
		return false
	match action:
		"exit": return true
		"back": return page > 0
		"next": return page + 1 < page_count
		_: return TABS.find(id) != rank


func activate(action: String) -> bool:
	if not can_activate(action):
		return false
	match action:
		"exit": return true
		"back": page -= 1
		"next": page += 1
		_:
			rank = TABS.find(ACTIONS.find_key(action))
			page = 0
	_refresh_page()
	return true
