class_name HyExtraUiRenderer
extends RefCounted

## 640x480 Pixel Renderer & Hit-Tester for Slice D Screens:
##   1. TMapUnit (0x1FC814): Town Map 0x80 (MapFrame + MapPoint + MapTN)
##   2. TSongSelectMenu (0x2062E4): 17-Song Free Play Selector (SSelBG + songtitle + songdata)
##   3. TAlbumMenu (0x1F15B0): 2-Page 5x4 CG Album (AlbumBG1/2 + AlbumEv01..40 + PicturePanel)
##   4. TMusicSelMenu (0x1FD3A0): 19-row BGM Jukebox (MusicScreen + MusicSongName + Transport)
## ZERO Godot Control widgets inside the game viewport.

var surface_renderer: HySurfaceRenderer = null
var ending_timeline: HyEndingTimeline = HyEndingTimeline.new()
var _song_title_cache: Dictionary = {} # song_code -> UrgalSurface
var _song_info_cache: Dictionary = {}  # song_code -> UrgalSurface
var _album_table: Array = []          # parsed verbatim from SR/AlbumTbl.csv


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr


# ==============================================================================
# 1. TMapUnit (0x1FC814): Town Map (MapFrame + MapPoint + MapTN)
# ==============================================================================

# 42FC50. Visible means the panel exists, including the entirely offscreen
# first update. A switch slides the old tag out before latching the new tag.
class MapPreview:
	var tag := -1
	var x := 0
	var visible := false

	func advance(hover: int, ticks: int) -> bool:
		if ticks <= 0:
			return false
		var valid := hover >= 0 and hover < HyOriginalLayout.MAP_POINTS.size()
		var from_right := valid and HyOriginalLayout.MAP_POINTS[hover].x < (640 - HyOriginalLayout.MAP_POINT_SIZE.x) / 2
		var off_left := -HyOriginalLayout.MAP_TN_SIZE.x
		if not visible:
			if valid:
				tag = hover
				x = 640 if from_right else off_left
				visible = true
			return false # 42FCE9: no movement or visible pixels this update
		var target := HyOriginalLayout.MAP_TN_RIGHT.x if from_right else HyOriginalLayout.MAP_TN_LEFT.x
		if not valid or hover != tag:
			target = off_left if x < (640 + off_left) / 2 else 640
		var previous := x
		x += clampi(target - x, -32 * ticks, 32 * ticks)
		if x == target and (x == off_left or x == 640):
			visible = false
		return x != previous


func render_map(mask: int, hovered_place: int, pressed: int, preview: MapPreview) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	# Existing approximation: native BG 997 resolves base 010 with scene modifiers.
	var bg := surface_renderer.load_surface("EvBG/srbg010")
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.18, 0.24, 0.34, 1.0))

	# Original MapFrame (640x480 border + Piova emblem)
	var frame := surface_renderer.load_surface("SR/MapFrame")
	if frame != null and frame.is_valid():
		dst.blit_alpha(frame, Rect2i(0, 0, frame.get_width(), frame.get_height()), Vector2i.ZERO)

	# Ten buttons share four frames. 42FB1C opens with no thumbnail.
	var pin := surface_renderer.load_surface("SR/MapPoint")
	if pin != null and pin.is_valid():
		for tag in range(HyOriginalLayout.MAP_POINTS.size()):
			if mask & (1 << tag):
				var frame_index := 1 if tag == hovered_place else 0
				surface_renderer.blit_sprite_block(pin, 2 if tag == pressed else frame_index, 4, HyOriginalLayout.MAP_POINTS[tag])

	# 42FC8C: tags 5 and 6 deliberately share a preview, not a result.
	if preview.visible and (mask & (1 << preview.tag)):
		var tn := surface_renderer.load_surface("SR/MapTN")
		if tn != null and tn.is_valid():
			var pos := Vector2i(preview.x, HyOriginalLayout.MAP_TN_LEFT.y)
			surface_renderer.blit_sprite_block(tn, HyOriginalLayout.MAP_THUMBNAILS[preview.tag], 9, pos)

	surface_renderer.framebuffer.present()
	return true


# 4D8800: captured release checks bounds, not current tile alpha.
func map_release_inside(tag: int, pos: Vector2i) -> bool:
	if tag < 0 or tag >= HyOriginalLayout.MAP_POINTS.size() or surface_renderer == null:
		return false
	var pin := surface_renderer.load_surface("SR/MapPoint")
	if pin == null or not pin.is_valid():
		return false
	var size := Vector2i(pin.get_width(), int(pin.get_height() / 4))
	return Rect2i(HyOriginalLayout.MAP_POINTS[tag], size).has_point(pos)


func hit_test_map(logical_pos: Vector2i, mask: int, hovered_place: int) -> int:
	if surface_renderer == null or not mask:
		return -1
	var pin := surface_renderer.load_surface("SR/MapPoint")
	if pin == null or not pin.is_valid():
		return -1
	# TMapUnit MouseTrans, 4D7E9C: ignore transparent pixels of the
	# currently displayed block. In particular, tags 5 and 8 overlap.
	var size := Vector2i(pin.get_width(), int(pin.get_height() / 4))
	for tag in range(HyOriginalLayout.MAP_POINTS.size() - 1, -1, -1): # 4D7B6C: topmost first
		var local := logical_pos - HyOriginalLayout.MAP_POINTS[tag]
		if not (mask & (1 << tag)) or not Rect2i(Vector2i.ZERO, size).has_point(local):
			continue
		if tag == hovered_place:
			local.y += size.y
		if pin.image.get_pixelv(local).a > 0.0:
			return tag
	return -1


# ==============================================================================
# 2. TSongSelectMenu (0x2062E4): 17-Song Free Play Selector
# ==============================================================================

# TSongSelectMenu DFM: BtnBack/Next/Play: normal=1, focus=3, down=1,
# disabled=1. BtnExit has one focus frame. Native 4DC184 counts
# AnimeWait=4 callbacks and the omitted AnimeType defaults to loop.
const SONG_BUTTONS := {
	"back": [HyOriginalLayout.SSEL_BTN_BACK_RECT, "SR/SSelBtnBack", 6, 3],
	"next": [HyOriginalLayout.SSEL_BTN_NEXT_RECT, "SR/SSelBtnNext", 6, 3],
	"play": [HyOriginalLayout.SSEL_BTN_PLAY_RECT, "SR/SSelBtnPlay", 6, 3],
	"exit": [HyOriginalLayout.SSEL_BTN_EXIT_RECT, "SR/SSelBtnExit", 4, 1],
}
const SONG_FOCUS_FRAME_TICKS := 4


func _load_song_card(game_dir: String, codec: Object, song_code: String) -> void:
	if _song_title_cache.has(song_code):
		return
	var pak_path := game_dir + "/Song/" + song_code + "/Song.pak"
	var prov := HyPackVFSProvider.new()
	if not prov.open(pak_path, codec):
		_song_title_cache[song_code] = null
		_song_info_cache[song_code] = null
		return
	var t_raw := prov.read_entry("songtitle")
	_song_title_cache[song_code] = UrgalSurface.from_bytes(t_raw) if not t_raw.is_empty() else null
	var d_raw := prov.read_entry("songdata")
	_song_info_cache[song_code] = UrgalSurface.from_bytes(d_raw) if not d_raw.is_empty() else null


func render_song_select(game_dir: String, codec: Object, song_index: int, hovered_id: String = "", anim_tick: int = 0, pressed_id: String = "") -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	var bg := surface_renderer.load_surface("SR/SSelBG")
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.12, 0.16, 0.24, 1.0))

	var idx := posmod(song_index, HyOriginalLayout.SONG_CODES.size())
	var code := HyOriginalLayout.SONG_CODES[idx]
	_load_song_card(game_dir, codec, code)

	# PanelSongTitle (140, 44, 360x148) + SSelFrame overlay
	var title_s: UrgalSurface = _song_title_cache.get(code, null)
	if title_s != null and title_s.is_valid():
		dst.blit_alpha(title_s, Rect2i(0, 0, mini(360, title_s.get_width()), mini(148, title_s.get_height())), HyOriginalLayout.SSEL_TITLE_RECT.position)
	var sframe := surface_renderer.load_surface("SR/SSelFrame")
	if sframe != null and sframe.is_valid():
		dst.blit_alpha(sframe, Rect2i(0, 0, sframe.get_width(), sframe.get_height()), HyOriginalLayout.SSEL_TITLE_RECT.position)

	# PanelSongInfo (193, 218, 254x187)
	var info_s: UrgalSurface = _song_info_cache.get(code, null)
	if info_s != null and info_s.is_valid():
		dst.blit_alpha(info_s, Rect2i(0, 0, mini(254, info_s.get_width()), mini(187, info_s.get_height())), HyOriginalLayout.SSEL_INFO_RECT.position)

	for id in SONG_BUTTONS:
		var spec: Array = SONG_BUTTONS[id]
		var rect: Rect2i = spec[0]
		var art := surface_renderer.load_surface(spec[1])
		if art != null:
			var count := int(spec[3])
			var frame := 0
			if id == pressed_id:
				frame = 1 + count
			elif id == hovered_id:
				frame = 1 + song_select_focus_frame(id, anim_tick)
			surface_renderer.blit_sprite_block(art, frame, int(spec[2]), rect.position)

	surface_renderer.framebuffer.present()
	return true


func song_select_focus_period(id: String) -> int:
	var spec: Array = SONG_BUTTONS.get(id, [])
	return SONG_FOCUS_FRAME_TICKS * int(spec[3]) if not spec.is_empty() else 0


func song_select_focus_frame(id: String, anim_tick: int) -> int:
	var period := song_select_focus_period(id)
	return floori(float(posmod(anim_tick, period)) / SONG_FOCUS_FRAME_TICKS) if period > 0 else 0


func hit_test_song_select(logical_pos: Vector2i) -> String:
	for id in SONG_BUTTONS:
		var rect: Rect2i = SONG_BUTTONS[id][0]
		if rect.has_point(logical_pos):
			return id
	return ""

# ==============================================================================
# 3. TAlbumMenu (0x1F15B0): 2-Page 5x4 CG Album + Full-Screen PicturePanel
# ==============================================================================


func ensure_album_table() -> Array:
	if not _album_table.is_empty():
		return _album_table
	if surface_renderer == null or surface_renderer.vfs == null:
		return _album_table
	var raw := surface_renderer.vfs.read_bytes("SR/AlbumTbl.csv")
	if raw.is_empty():
		raw = surface_renderer.vfs.read_bytes("SR/AlbumTbl")
	if raw.is_empty():
		return _album_table
	var text := raw.get_string_from_ascii()
	for line in text.replace("\r", "").split("\n"):
		if not line.begins_with("#,"):
			continue
		var cols := line.split(",")
		if cols.size() < 3 or not cols[1].is_valid_int():
			continue
		var slot_idx := int(cols[1])
		if slot_idx < 0 or slot_idx >= HyOriginalLayout.ALBUM_TOTAL_CGS:
			continue
		var variants: Array[int] = []
		for ci in range(2, cols.size()):
			var tok := cols[ci].strip_edges()
			if not tok.is_valid_int() or int(tok) == 0:
				break
			var ev := int(tok)
			if ev >= 500 and ev < 628:
				variants.append(ev)
		while _album_table.size() <= slot_idx:
			_album_table.append([])
		_album_table[slot_idx] = variants
	return _album_table


func get_album_cg_variants(slot_idx: int) -> Array[int]:
	var tbl := ensure_album_table()
	if slot_idx >= 0 and slot_idx < tbl.size():
		var arr: Array = tbl[slot_idx]
		var out: Array[int] = []
		for v in arr:
			out.append(int(v))
		if not out.is_empty():
			return out
	return []


func get_album_unlocked_variants(slot_idx: int, unlocked_cgs: Array) -> Array[int]:
	# 4528E4 makes one ordered, bounded list per AlbumTbl row, using the
	# distinct SRSys bit for each EvBG file rather than the thumbnail index.
	var enabled: Array[int] = []
	for ev_bg in get_album_cg_variants(slot_idx):
		if unlocked_cgs.has(ev_bg - 500):
			enabled.append(ev_bg)
			if enabled.size() == 8:
				break
	return enabled


func render_album(page_idx: int, hovered_slot: int = -1, viewing_cg_idx: int = -1, good_ends: int = 0, bad_ends: int = 0, anim_tick: int = 0, unlocked_cgs: Array = [], viewing_variant_idx: int = 0) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface

	# Full-screen CG preview mode (PicturePanel 640x480)
	if viewing_cg_idx >= 0:
		var variants := get_album_unlocked_variants(viewing_cg_idx, unlocked_cgs)
		if variants.is_empty():
			return false
		var ev_num := variants[clampi(viewing_variant_idx, 0, variants.size() - 1)]
		var full_s := surface_renderer.load_surface("EvBG/srbg%03d" % ev_num)
		if full_s == null or not full_s.is_valid():
			full_s = surface_renderer.load_surface("SR/AlbumEv%02d" % (viewing_cg_idx + 1))
		if full_s != null and full_s.is_valid():
			if full_s.get_width() == 640 and full_s.get_height() == 480:
				dst.blit_rect(full_s, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
			else:
				dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.05, 0.06, 0.09, 1.0))
				var cx := int((640 - full_s.get_width()) / 2)
				var cy := int((480 - full_s.get_height()) / 2)
				dst.blit_rect(full_s, Rect2i(0, 0, full_s.get_width(), full_s.get_height()), Vector2i(cx, cy))
		surface_renderer.framebuffer.present()
		return true

	# Grid mode: AlbumBG1 (page 0) or AlbumBG2 (page 1)
	var bg_name := "SR/AlbumBG2" if page_idx == 1 else "SR/AlbumBG1"
	var bg := surface_renderer.load_surface(bg_name)
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.92, 0.93, 0.95, 1.0))

	# Drawing and input share the two visible page buttons.
	for p in range(HyOriginalLayout.ALBUM_PAGE_RECTS.size()):
		var p_surf := surface_renderer.load_surface("SR/AlbumP%d" % (p + 1))
		if p_surf != null and p_surf.is_valid():
			var blk := 8 if p == page_idx else 0
			surface_renderer.blit_sprite_block(p_surf, blk, 10, (HyOriginalLayout.ALBUM_PAGE_RECTS[p] as Rect2i).position)

	# 20 Thumbnails (5x4 grid, 106x80 each)
	var base_cg := page_idx * HyOriginalLayout.ALBUM_PER_PAGE
	var hikari := surface_renderer.load_surface("SR/AlbumHikari")
	for slot in range(HyOriginalLayout.ALBUM_PER_PAGE):
		var cg_idx := base_cg + slot
		if cg_idx >= HyOriginalLayout.ALBUM_TOTAL_CGS:
			break
		var col := slot % HyOriginalLayout.ALBUM_COLS
		var row := int(slot / HyOriginalLayout.ALBUM_COLS)
		var pos := Vector2i(
			HyOriginalLayout.ALBUM_THUMB_X0 + col * HyOriginalLayout.ALBUM_THUMB_STEP_X,
			HyOriginalLayout.ALBUM_THUMB_Y0 + row * HyOriginalLayout.ALBUM_THUMB_STEP_Y
		)
		var is_unlocked := not get_album_unlocked_variants(cg_idx, unlocked_cgs).is_empty()
		if is_unlocked:
			var thumb := surface_renderer.load_surface("SR/AlbumEv%02d" % (cg_idx + 1))
			if thumb != null and thumb.is_valid():
				dst.blit_rect(thumb, Rect2i(0, 0, mini(HyOriginalLayout.ALBUM_THUMB_W, thumb.get_width()), mini(HyOriginalLayout.ALBUM_THUMB_H, thumb.get_height())), pos)
			if slot == hovered_slot and hikari != null and hikari.is_valid():
				surface_renderer.blit_sprite_block(hikari, (anim_tick / 4) % 3, 3, pos)
		else:
			dst.fill_rect(Rect2i(pos.x, pos.y, HyOriginalLayout.ALBUM_THUMB_W, HyOriginalLayout.ALBUM_THUMB_H), Color(0.10, 0.12, 0.16, 1.0))

	# Ending counts (AlbumNum 8x100, 10 digits)
	var anum := surface_renderer.load_surface("SR/AlbumNum")
	if anum != null and anum.is_valid():
		surface_renderer.blit_sprite_block(anum, clampi(good_ends, 0, 9), 10, HyOriginalLayout.ALBUM_GOOD_NUM_POS)
		surface_renderer.blit_sprite_block(anum, 6, 10, HyOriginalLayout.ALBUM_GOOD_MAX_POS)
		surface_renderer.blit_sprite_block(anum, clampi(bad_ends, 0, 9), 10, HyOriginalLayout.ALBUM_BAD_NUM_POS)
		surface_renderer.blit_sprite_block(anum, 3, 10, HyOriginalLayout.ALBUM_BAD_MAX_POS)

	# ExitBtn
	var ex := surface_renderer.load_surface("SR/AlbumBtnExit")
	if ex != null:
		surface_renderer.blit_sprite_block(ex, 0, 4, HyOriginalLayout.ALBUM_EXIT_RECT.position)

	surface_renderer.framebuffer.present()
	return true


func hit_test_album(logical_pos: Vector2i, page_idx: int) -> Dictionary:
	if HyOriginalLayout.ALBUM_EXIT_RECT.has_point(logical_pos):
		return {"type": "exit"}
	for p in range(HyOriginalLayout.ALBUM_PAGE_RECTS.size()):
		if (HyOriginalLayout.ALBUM_PAGE_RECTS[p] as Rect2i).has_point(logical_pos):
			return {"type": "page", "page": p}
	var base_cg := page_idx * HyOriginalLayout.ALBUM_PER_PAGE
	for slot in range(HyOriginalLayout.ALBUM_PER_PAGE):
		var cg_idx := base_cg + slot
		if cg_idx >= HyOriginalLayout.ALBUM_TOTAL_CGS:
			break
		var col := slot % HyOriginalLayout.ALBUM_COLS
		var row := int(slot / HyOriginalLayout.ALBUM_COLS)
		var r := Rect2i(
			HyOriginalLayout.ALBUM_THUMB_X0 + col * HyOriginalLayout.ALBUM_THUMB_STEP_X,
			HyOriginalLayout.ALBUM_THUMB_Y0 + row * HyOriginalLayout.ALBUM_THUMB_STEP_Y,
			HyOriginalLayout.ALBUM_THUMB_W,
			HyOriginalLayout.ALBUM_THUMB_H
		)
		if r.has_point(logical_pos):
			return {"type": "thumb", "slot": slot, "cg_idx": cg_idx}
	return {"type": "none"}


# ==============================================================================
# 4. TMusicSelMenu (0x1FD3A0): 19-row BGM Jukebox
# ==============================================================================

# TMusicSelMenu identifies children with the runtime Parent property. Offset/Size
# controls art placement and input, not the Delphi designer's Left/Top/Width/Height.
const MUSIC_DFM_ACTIONS := {
	"exit": "BtnEnd", "prev": "BtnIxBack", "play": "BtnIxPlay",
	"stop": "BtnStop", "next": "BtnIxFwd", "repeat_one": "BtnRepeat", "repeat_all": "BtnLoop",
}
const MUSIC_DFM_DISPLAYS := {
	"names": "NamesPanel", "track10": "NumTrack10", "track1": "NumTrack1",
	"min": "NumMin", "sec": "NumSec",
}
const FALLBACK_MUSIC_ACTIONS := {
	"exit": HyOriginalLayout.MSEL_BTN_EXIT_RECT, "prev": HyOriginalLayout.MSEL_BTN_BACK_RECT,
	"play": HyOriginalLayout.MSEL_BTN_PLAY_RECT, "stop": HyOriginalLayout.MSEL_BTN_STOP_RECT,
	"next": HyOriginalLayout.MSEL_BTN_NEXT_RECT, "repeat_one": HyOriginalLayout.MSEL_BTN_ONEREP_RECT,
	"repeat_all": HyOriginalLayout.MSEL_BTN_ALLREP_RECT,
}
var _music_rects: Dictionary = {}
var _music_button_art: Dictionary = {}


func set_music_form(form: Dictionary) -> void:
	_music_rects = {}
	_music_button_art = {}
	if form.get("class", "") != "TMusicSelMenu":
		return
	var nodes := {}
	for child in form.get("children", []):
		var n := String(child.get("name", ""))
		if nodes.has(n):
			return
		nodes[n] = child
	var root_node: Dictionary = nodes.get("MusicSelPanel", {})
	if root_node.get("class", "") != "THyRGBPanel":
		return
	var frame := _music_component_rect(root_node.get("props", {}))
	if frame != Rect2i(0, 0, 640, 480):
		return
	var required := MUSIC_DFM_ACTIONS.merged(MUSIC_DFM_DISPLAYS)
	# The native initializer registers 19 rows, not every Delphi placeholder.
	for i in range(HyOriginalLayout.MSEL_TOTAL_TRACKS):
		required["row%d" % i] = "BtnSelBgm%d" % i
	var parsed := {}
	var art_specs := {}
	for id: String in required:
		var node: Dictionary = nodes.get(required[id], {})
		var expected_class := "THyRGBBtn"
		if id == "names":
			expected_class = "THyRGBPanel"
		elif MUSIC_DFM_DISPLAYS.has(id):
			expected_class = "THyRGBNum"
		if node.get("class", "") != expected_class:
			return
		var props: Dictionary = node.get("props", {})
		if props.get("Parent", "") != "MusicSelPanel":
			return
		var rect := _music_component_rect(props)
		if not rect.has_area() or not frame.encloses(rect):
			return
		if MUSIC_DFM_ACTIONS.has(id):
			var asset := String(props.get("Text", ""))
			var blocks: Variant = props.get("NumBlock", 0)
			if not asset.is_empty():
				if not asset.is_valid_filename() or asset.get_extension().to_lower() != "png" \
						or typeof(blocks) != TYPE_INT or blocks < 1 or blocks > 32:
					return
				art_specs[id] = {"resource": "SR/" + asset, "blocks": int(blocks)}
			# 4D4EC0: AutoSize uses the loaded atlas width and one tile height.
			# The Exit component declares 96x28 in the DFM but is 60x14 at runtime.
			if not art_specs.has(id) or not props.get("AutoSize", true):
				parsed[id] = rect
				continue
			var dimensions: Vector2i = FALLBACK_MUSIC_ACTIONS[id].size
			if surface_renderer != null:
				var sprite := surface_renderer.load_surface(art_specs[id].resource)
				if sprite != null and sprite.is_valid() and sprite.get_height() % int(blocks) == 0:
					dimensions = Vector2i(sprite.get_width(), int(sprite.get_height() / int(blocks)))
			rect.size = dimensions
			if not rect.has_area() or not frame.encloses(rect):
				return
		parsed[id] = rect
	_music_rects = parsed
	_music_button_art = art_specs


func _music_component_rect(props: Dictionary) -> Rect2i:
	for key in ["OffsetX", "OffsetY", "SizeX", "SizeY"]:
		if typeof(props.get(key, 0)) != TYPE_INT:
			return Rect2i()
	var x := int(props.get("OffsetX", 0))
	var y := int(props.get("OffsetY", 0))
	var w := int(props.get("SizeX", 0))
	var h := int(props.get("SizeY", 0))
	if mini(x, y) < 0 or maxi(x, w) > 640 or maxi(y, h) > 480:
		return Rect2i()
	return Rect2i(x, y, w, h)


func _music_row_rect(i: int) -> Rect2i:
	if not _music_rects.is_empty():
		return _music_rects["row%d" % i]
	var x := HyOriginalLayout.MSEL_COL0_X if i < 12 else HyOriginalLayout.MSEL_COL1_X
	var y := HyOriginalLayout.MSEL_ROW_Y0 + (i if i < 12 else i - 12) * HyOriginalLayout.MSEL_ROW_STEP_Y
	return Rect2i(x, y, HyOriginalLayout.MSEL_ITEM_W, HyOriginalLayout.MSEL_ITEM_H)


func _music_action_rect(id: String) -> Rect2i:
	return _music_rects.get(id, FALLBACK_MUSIC_ACTIONS[id])


func _music_display_pos(id: String, fallback: Vector2i) -> Vector2i:
	var rect: Rect2i = _music_rects.get(id, Rect2i(fallback, Vector2i.ZERO))
	return rect.position


func render_music_sel(selected_track: int, is_playing: bool, repeat_one: bool, repeat_all: bool, elapsed_sec: float = 0.0, hovered_id: String = "", pressed_id: String = "") -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	var bg := surface_renderer.load_surface("SR/MusicScreen")
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.10, 0.14, 0.22, 1.0))

	# Highlight bar under selected track (MusicSelect 280x21)
	var sel_bar := surface_renderer.load_surface("SR/MusicSelect")
	if sel_bar != null and sel_bar.is_valid():
		var t_idx := clampi(selected_track, 0, HyOriginalLayout.MSEL_TOTAL_TRACKS - 1)
		dst.blit_alpha(sel_bar, Rect2i(0, 0, sel_bar.get_width(), sel_bar.get_height()), _music_row_rect(t_idx).position)

	# Song names sheet (MusicSongName 544x323 @ 47, 79)
	var names := surface_renderer.load_surface("SR/MusicSongName")
	if names != null and names.is_valid():
		dst.blit_alpha(names, Rect2i(0, 0, names.get_width(), names.get_height()), _music_display_pos("names", HyOriginalLayout.MSEL_NAMES_POS))

	# THyRGBBtn.ChangeState: Selected takes precedence over Down, then Focus.
	_draw_music_button("prev", "MusicBtnBack", 5, hovered_id, pressed_id)
	_draw_music_button("play", "MusicBtnPlay", 5, hovered_id, pressed_id, is_playing)
	_draw_music_button("stop", "MusicBtnStop", 5, hovered_id, pressed_id, not is_playing)
	_draw_music_button("next", "MusicBtnNext", 5, hovered_id, pressed_id)
	_draw_music_button("repeat_one", "MusicBtnOneRep", 5, hovered_id, pressed_id, repeat_one)
	_draw_music_button("repeat_all", "MusicBtnAllRep", 5, hovered_id, pressed_id, repeat_all)
	_draw_music_button("exit", "MusicBtnExit", 4, hovered_id, pressed_id)

	# Track number & mm:ss digits (MusicTimeNum 8x140, 10 digits)
	var tnum := surface_renderer.load_surface("SR/MusicTimeNum")
	if tnum != null and tnum.is_valid():
		var disp_track := clampi(selected_track + 1, 1, 99)
		surface_renderer.blit_sprite_block(tnum, int(disp_track / 10), 10, _music_display_pos("track10", HyOriginalLayout.MSEL_TRACK10_POS))
		surface_renderer.blit_sprite_block(tnum, disp_track % 10, 10, _music_display_pos("track1", HyOriginalLayout.MSEL_TRACK1_POS))
		var sec_total := maxi(0, int(elapsed_sec))
		var mins := mini(99, int(sec_total / 60))
		var secs := sec_total % 60
		surface_renderer.blit_sprite_block(tnum, int(mins / 10), 10, _music_display_pos("min", HyOriginalLayout.MSEL_MIN_POS))
		surface_renderer.blit_sprite_block(tnum, mins % 10, 10, _music_display_pos("min", HyOriginalLayout.MSEL_MIN_POS) + Vector2i(8, 0))
		surface_renderer.blit_sprite_block(tnum, int(secs / 10), 10, _music_display_pos("sec", HyOriginalLayout.MSEL_SEC_POS))
		surface_renderer.blit_sprite_block(tnum, secs % 10, 10, _music_display_pos("sec", HyOriginalLayout.MSEL_SEC_POS) + Vector2i(8, 0))

	surface_renderer.framebuffer.present()
	return true


func _draw_music_button(id: String, default_stem: String, default_blocks: int, hovered_id: String, pressed_id: String, selected: bool = false) -> void:
	var art: Dictionary = _music_button_art.get(id, {})
	var sprite := surface_renderer.load_surface(art.get("resource", "SR/" + default_stem))
	var blocks := int(art.get("blocks", default_blocks))
	# 4DC2C4: Exit has no PatSelected, so its Down block follows Focus.
	var frame := 1 if hovered_id == id else 0
	if pressed_id == id:
		frame = 2 if id == "exit" else 3
	if selected:
		frame = 2
	surface_renderer.blit_sprite_block(sprite, frame, blocks, _music_action_rect(id).position)


func hit_test_music_sel(logical_pos: Vector2i) -> Dictionary:
	for id: String in MUSIC_DFM_ACTIONS:
		if _music_action_rect(id).has_point(logical_pos):
			return {"type": "action", "id": id}
	for i in range(HyOriginalLayout.MSEL_TOTAL_TRACKS):
		if _music_row_rect(i).has_point(logical_pos):
			return {"type": "track", "index": i}
	return {"type": "none"}


# ==============================================================================
# 5. TEndingUnit (0x1F5108): Original ED_Credit01..18 + ED_Logo Credits Roll
# ==============================================================================

func render_ending_frame(elapsed_sec: float, _duration_sec: float = 101.5) -> bool:
	## Exact SR.exe TEndingUnit renderer (menus_ending.c FUN_00445b38 + FUN_00445e4c):
	##   - 256 #5FAEF7 star specks + 480 #7D6E37 golden trail particles
	##   - 4-frame ping-pong SR/ED_Phorni at (fairy_x >> 8) + 393, (fairy_y >> 8) + 150
	##   - Continuous 9120px vertical scroll across ED_Credit01..18 + ED_Logo
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.0, 0.0, 0.0, 1.0))

	# Sync timeline ticks if driven directly by elapsed_sec (e.g., deterministic tests)
	var target_tick := maxi(0, int(elapsed_sec * 60.0))
	if ending_timeline.step_index == HyEndingTimeline.STEP_CREDITS_ROLL and target_tick > ending_timeline.step_tick:
		ending_timeline.advance_ticks(target_tick - ending_timeline.step_tick)

	# 1. Background 256 stars + 480 golden sparkle trail (FUN_00445b38)
	ending_timeline.render_background_particles(dst)

	# 2. Animated SR/ED_Phorni fairy sprite (ping-pong 0..3..1 @ (fx>>8)+393, (fy>>8)+150)
	var bg_alpha := ending_timeline.get_bg_alpha()
	if bg_alpha > 0:
		var phorni := surface_renderer.load_surface("SR/ED_Phorni")
		if phorni != null and phorni.is_valid():
			var af := ending_timeline.anim_frame
			var p_frame := (6 - af) if af > 3 else af
			var px := (ending_timeline.fairy_x >> 8) + 393
			var py := (ending_timeline.fairy_y >> 8) + 150
			var a255 := clampi(bg_alpha * 2, 0, 255)
			surface_renderer.blit_sprite_block(phorni, clampi(p_frame, 0, 3), 4, Vector2i(px, py), a255)

	# 3. Continuous 9120px vertical credits scroll (FUN_00445e4c)
	var pages := ending_timeline.get_active_credit_pages()
	var p0 := int(pages.get("page0", -1))
	var p1 := int(pages.get("page1", 0))
	var split_y := int(pages.get("split_y", 480))
	var sub_y := int(pages.get("sub_y", 0))

	if p0 >= 0 and p0 <= 18 and split_y > 0:
		var r0 := ("SR/ED_Credit%02d" % (p0 + 1)) if p0 < 18 else "SR/ED_Logo"
		var s0 := surface_renderer.load_surface(r0)
		if s0 != null and s0.is_valid():
			var sh := mini(split_y, maxi(0, s0.get_height() - sub_y))
			if sh > 0:
				dst.blit_alpha(s0, Rect2i(0, sub_y, mini(640, s0.get_width()), sh), Vector2i(0, 0), 255)

	if p1 >= 0 and p1 <= 18 and split_y < 480:
		var r1 := ("SR/ED_Credit%02d" % (p1 + 1)) if p1 < 18 else "SR/ED_Logo"
		var s1 := surface_renderer.load_surface(r1)
		if s1 != null and s1.is_valid():
			var sh := mini(480 - split_y, s1.get_height())
			if sh > 0:
				dst.blit_alpha(s1, Rect2i(0, 0, mini(640, s1.get_width()), sh), Vector2i(0, split_y), 255)

	surface_renderer.framebuffer.present()
	return true


# ==============================================================================
# 6. Opening Splash / SROP.mpg Companion (Original SR/Cap_Logo)
# ==============================================================================

func render_opening_frame(elapsed_sec: float, duration_sec: float = 4.0) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.0, 0.0, 0.0, 1.0))

	var t := clampf(elapsed_sec / maxf(0.5, duration_sec), 0.0, 1.0)
	var alpha_f := 1.0
	if t < 0.25:
		alpha_f = t / 0.25
	elif t > 0.75:
		alpha_f = (1.0 - t) / 0.25
	var alpha_255 := clampi(int(alpha_f * 255.0), 0, 255)

	var logo := surface_renderer.load_surface("SR/Cap_Logo")
	if logo != null and logo.is_valid() and alpha_255 > 0:
		var cx := int((640 - logo.get_width()) / 2)
		var cy := int((480 - logo.get_height()) / 2)
		dst.blit_alpha(logo, Rect2i(0, 0, logo.get_width(), logo.get_height()), Vector2i(cx, cy), alpha_255)

	surface_renderer.framebuffer.present()
	return true
