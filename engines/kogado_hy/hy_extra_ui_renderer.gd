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
var _credit_strips := {}
var _closing_black: UrgalSurface
var _song_title_cache: Dictionary = {} # song_code -> UrgalSurface
var _song_info_cache: Dictionary = {}  # song_code -> UrgalSurface
var _album_table: Array = []          # parsed verbatim from SR/AlbumTbl.csv


const HyTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const SONG_FOCUS_FRAME_TICKS := 4
const MUSIC_ACTIONS := {
	"BtnEnd": "exit", "BtnIxBack": "prev", "BtnIxPlay": "play", "BtnStop": "stop",
	"BtnIxFwd": "next", "BtnRepeat": "repeat_one", "BtnLoop": "repeat_all",
}
const SONG_ACTIONS := {"BtnBack": "back", "BtnNext": "next", "BtnPlay": "play", "BtnExit": "exit"}
const ALBUM_PAGES := ["album_page_one", "album_page_two"]
var _music := HyTree.new()
var _album := HyTree.new(true)
var _album_projection := []
var ranking := preload("res://engines/kogado_hy/hy_ranking_menu.gd").new()
var album_wave := preload("res://engines/kogado_hy/hy_album_wave.gd").new()
var _town := HyTree.new()
var _song := HyTree.new(true)
var _song_projection := 0
var _song_projected_revision := -1
var _song_projected_framebuffer := 0
var _song_projected_code := ""
var _music_actions := {}
var _song_actions := {}
var _pins := {}
var _thumbs := {}
var _album_hover_button := ""
var _album_hover_ticks := 0.0
var _authored := {}
var _music_authored := false


func bind_forms(get_form: Callable) -> void:
	_credit_strips.clear()
	_album_table.clear()
	clear_album_button_hover()
	_song_title_cache.clear()
	_song_info_cache.clear()
	set_music_form(get_form.call("TMusicSelMenu") if get_form.is_valid() else {})
	ranking.bind(get_form.call("TSongRankingMenu") if get_form.is_valid() else {})
	_bind(_song, "TSongSelectMenu", "SongSelPanel", get_form)
	_song_actions = _actions(_song, SONG_ACTIONS)
	_bind(_album, "TAlbumMenu", "AlbumPanel", get_form)
	# 4528E4 explicitly hides the unused third page.
	_album.set_state("PageBtn3", {"visible": false})
	_thumbs = _tags(_album, "OnMouseDown", "ThumbNailMouseDown", HyOriginalLayout.ALBUM_PER_PAGE)
	for id in ["GoodEndNum", "GoodEndMax", "BadEndNum", "BadEndMax"]:
		_album.set_state(id, {"asset": "SR/AlbumNum"})
	_bind(_town, "TMapUnit", "MapWin", get_form)
	_town.set_state("MapWin", {"visible": true, "asset": "SR/MapFrame"})
	_town.set_state("TNPanel", {"asset": "SR/MapTN"})
	_pins = _tags(_town, "OnClick", "MapBtnClick", HyOriginalLayout.MAP_POINTS.size())
	# Native map creation places the pins; DFM only has designer coordinates.
	for tag: int in _pins:
		var id: String = _pins[tag]
		_town.set_state(id, {"asset": "SR/MapPoint", "hit": _map_alpha, "visible": false})
		var props: Dictionary = _town.node(id).props
		if not props.has("OffsetX") and not props.has("OffsetY"):
			_town.set_rect(id, Rect2i(HyOriginalLayout.MAP_POINTS[tag], HyOriginalLayout.MAP_POINT_SIZE))
		if surface_renderer != null:
			_town.fit_atlas(id, surface_renderer.load_surface)


func _bind(tree: HyTree, kind: String, root: String, get_form: Callable) -> void:
	var form: Dictionary = get_form.call(kind) if get_form.is_valid() else {}
	_authored[kind] = form.get("class") == kind and _build(tree, form, root)
	if not _authored[kind]:
		tree.build({}, root, "SR/")


func _build(tree: HyTree, form: Dictionary, root: String) -> bool:
	if not tree.build(form, root, "SR/") or tree.rect(root) != Rect2i(0, 0, 640, 480):
		return false
	if surface_renderer != null:
		for id in tree.order:
			if tree.node(id)["class"] == "THyRGBBtn":
				tree.fit_atlas(id, surface_renderer.load_surface)
	return true


# Only known SR callbacks drive gameplay. Component names are not action IDs.
func _actions(tree: HyTree, specs: Dictionary) -> Dictionary:
	var actions := {}
	for id in tree.order:
		var callback := tree.event_name(id, "OnClick")
		for key: String in specs:
			if callback == key + "Click":
				actions[specs[key]] = id
				break
	return actions


func _tags(tree: HyTree, event: String, callback: String, count: int) -> Dictionary:
	var tags := {}
	for id in tree.order:
		if tree.event_name(id, event) != callback:
			continue
		var tag := int(tree.node(id).props.get("Tag", 0))
		if tag >= 0 and tag < count and not tags.has(tag):
			tags[tag] = id
	return tags


func uses_authored_form(form_class: String) -> bool:
	if form_class == "TSongRankingMenu":
		return ranking.authored
	return _music_authored if form_class == "TMusicSelMenu" else _authored.get(form_class, false)


func component_rect(form_class: String, id: String) -> Rect2i:
	match form_class:
		"TMusicSelMenu": return _music.rect(id)
		"TSongSelectMenu": return _song.rect(id)
		"TAlbumMenu": return _album.rect(id)
		"TMapUnit": return _town.rect(id)
		"TSongRankingMenu": return ranking.tree.rect(id)
	return Rect2i()


func cancel_extra_presses() -> void:
	cancel_map_press()
	_album.cancel_press()
	_music.cancel_press()
	_song.cancel_press()


func _backdrop(dst: UrgalSurface, color: Color) -> void:
	dst.fill_rect(Rect2i(0, 0, 640, 480), color)


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr
	ranking.renderer = p_sr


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
	if surface_renderer == null or surface_renderer.framebuffer == null or not uses_authored_form("TMapUnit"):
		return false
	var dst := surface_renderer.framebuffer.surface
	# Existing approximation: native BG 997 resolves base 010 with scene modifiers.
	var bg := surface_renderer.load_surface("EvBG/srbg010")
	if bg != null and bg.is_valid():
		dst.blit_rect(bg, Rect2i(0, 0, mini(640, bg.get_width()), mini(480, bg.get_height())), Vector2i.ZERO)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.18, 0.24, 0.34, 1.0))

	_sync_map(mask, hovered_place, pressed)
	# 42FC8C: tags 5 and 6 deliberately share a preview, not a result.
	var show := preview.visible and _pins.has(preview.tag) and (mask & (1 << preview.tag)) != 0
	_town.set_state("TNPanel", {"visible": show})
	if show:
		var rect: Rect2i = _town.node("TNPanel").local
		rect.position.x = preview.x
		_town.set_rect("TNPanel", rect)
		_town.set_state("TNPanel", {"frame": HyOriginalLayout.MAP_THUMBNAILS[preview.tag]})
	_town.paint(dst, surface_renderer.load_surface)
	surface_renderer.framebuffer.present()
	return true


func _sync_map(mask: int, hovered: int, pressed := -1) -> void:
	for tag: int in _pins:
		_town.set_state(_pins[tag], {"visible": (mask & (1 << tag)) != 0, "hovered": tag == hovered, "pressed": tag == pressed})


# 4D7E9C: MouseTrans samples the active tile. A miss falls through to
# the next sibling in tree order (including overlap between 5 and 8).
func _map_alpha(id: String, local: Vector2i) -> bool:
	var pin := surface_renderer.load_surface("SR/MapPoint")
	if pin == null or not pin.is_valid():
		return false
	if not _town.node(id).props.get("MouseTrans", false):
		return true
	local.y += _town.frame(id) * _town.rect(id).size.y
	return Rect2i(Vector2i.ZERO, pin.image.get_size()).has_point(local) and pin.image.get_pixelv(local).a > 0


func captured_map() -> int:
	var tag: Variant = _pins.find_key(_town.capture)
	return -1 if tag == null else int(tag)


func press_map(pos: Vector2i, mask: int, hovered: int) -> int:
	if surface_renderer == null or not mask or not _town.capture.is_empty():
		return -1
	_sync_map(mask, hovered)
	_town.press(pos)
	var tag := captured_map()
	if tag < 0:
		cancel_map_press() # MapWin itself can receive OnMouseDown.
	return tag


func release_map(pos: Vector2i, mask: int, hovered: int) -> int:
	_sync_map(mask, hovered)
	var tag := captured_map()
	cancel_map_press()
	# Do not repeat MouseTrans or allow overlapping siblings to retarget.
	return tag if map_release_inside(tag, pos) else -1


func cancel_map_press() -> void:
	_town.cancel_press()


# 4D8800: captured release checks bounds, not current tile alpha.
func map_release_inside(tag: int, pos: Vector2i) -> bool:
	if not _pins.has(tag) or surface_renderer == null:
		return false
	var id: String = _pins[tag]
	return _town.interactive(id) and _town.rect(id).has_point(pos)


func hit_test_map(logical_pos: Vector2i, mask: int, hovered_place: int) -> int:
	if surface_renderer == null or not mask:
		return -1
	_sync_map(mask, hovered_place)
	var tag: Variant = _pins.find_key(_town.hit_test(logical_pos))
	return -1 if tag == null else int(tag)


# ==============================================================================
# 2. TSongSelectMenu (0x2062E4): 17-Song Free Play Selector
# ==============================================================================

func _load_song_card(game_dir: String, codec: Object, song_code: String) -> void:
	if _song_title_cache.has(song_code):
		return
	var pak_path := UrgalResourcePath.child(game_dir, "Song/%s/Song.pak" % song_code)
	var prov := HyPackVFSProvider.new()
	if not prov.open(pak_path, codec):
		_song_title_cache[song_code] = null
		_song_info_cache[song_code] = null
		return
	var t_raw := prov.read_entry("songtitle")
	_song_title_cache[song_code] = UrgalSurface.from_bytes(t_raw) if not t_raw.is_empty() else null
	var d_raw := prov.read_entry("songdata")
	_song_info_cache[song_code] = UrgalSurface.from_bytes(d_raw) if not d_raw.is_empty() else null


func render_song_select(game_dir: String, codec: Object, code: String, hovered_id := "",
		anim_tick := 0, pressed_id := "", publish := true) -> bool:
	_song_projection = 0
	if surface_renderer == null or surface_renderer.framebuffer == null or not uses_authored_form("TSongSelectMenu"):
		return false
	var dst := surface_renderer.framebuffer.surface
	_backdrop(dst, Color(0.12, 0.16, 0.24))
	_load_song_card(game_dir, codec, code)
	_song.set_state("PanelSongTitle", {"asset": "@songtitle"})
	_song.set_state("PanelSongInfo", {"asset": "@songdata"})
	for action: String in _song_actions:
		_song.set_state(_song_actions[action], {"hovered": action == hovered_id, "pressed": action == pressed_id, "ticks": anim_tick})
	_song.paint(dst, _song_asset.bind(code))
	var fb := surface_renderer.framebuffer
	_song_projection = fb.new_input_projection()
	_song_projected_revision = _song.input_layout_revision
	_song_projected_framebuffer = fb.get_instance_id()
	_song_projected_code = code
	if publish:
		fb.present_input_projection(_song_projection)
	return true


func song_input_projection() -> int:
	return _song_projection


# Internal to the current Hy input owner. A demonstrated release target
# is not an accepted action, and does not cover keyboard or unknown input.
func observe_song_release_candidates(fb: UrgalFramebuffer, selected_code: String) -> Dictionary:
	var names := PackedStringArray(_song_release_targets(fb, selected_code).keys())
	names.sort()
	return {} if names.is_empty() else {"owner": "hy.song_select", "scope": "pointer_release",
		"candidates": names, "catalog_complete": false}


func has_submitted_song_projection(fb: UrgalFramebuffer, selected_code: String) -> bool:
	return surface_renderer != null and is_instance_valid(fb) and fb == surface_renderer.framebuffer \
		and fb.is_visible_in_tree() and uses_authored_form("TSongSelectMenu") \
		and _song_projection != 0 and fb.submitted_input_projection == _song_projection \
		and _song_projected_framebuffer == fb.get_instance_id() and _song_projected_revision == _song.input_layout_revision \
		and not selected_code.is_empty() and selected_code == _song_projected_code


# The in-process test adapter may use the demonstrated sample, not a
# second geometry table or a point supplied by a caller.
func _song_release_targets(fb: UrgalFramebuffer, selected_code: String) -> Dictionary:
	if not has_submitted_song_projection(fb, selected_code):
		return {}
	var bindings := {}
	for action: String in _song_actions:
		if song_action_enabled(action):
			bindings[_song_actions[action]] = action
	return _form_release_targets(_song, fb, bindings)


func _form_release_targets(tree: HyTree, fb: UrgalFramebuffer, bindings: Dictionary) -> Dictionary:
	var box := fb.get_global_rect()
	var logical := Vector2(fb.logical_size)
	var scale := minf(box.size.x / logical.x, box.size.y / logical.y)
	if not box.is_finite() or not is_finite(scale) or scale <= 0.0:
		return {}
	var project := func(point: Vector2i) -> Vector2:
		return box.get_center() + (Vector2(point) + Vector2(0.5, 0.5) - logical * 0.5) * scale
	var visible := fb.get_viewport().get_visible_rect()
	var admits := func(point: Vector2i) -> bool:
		var screen: Vector2 = project.call(point)
		return visible.has_point(screen) and fb.screen_to_logical(screen) == point
	var targets := tree.release_action_targets(bindings, Rect2i(Vector2i.ZERO, fb.logical_size), admits)
	for action: String in targets:
		var point: Vector2i = targets[action]
		targets[action] = [point, project.call(point)]
	return targets


func _song_asset(asset: String, code: String) -> UrgalSurface:
	match asset:
		"@songtitle": return _song_title_cache.get(code)
		"@songdata": return _song_info_cache.get(code)
	return surface_renderer.load_surface(asset)


func song_select_focus_period(id: String) -> int:
	if not _song_actions.has(id):
		return 0
	var p: Dictionary = _song.node(_song_actions[id]).props
	return maxi(1, int(p.get("AnimeWait", 1))) * maxi(0, int(p.get("PatFocus", 0)))


func song_select_focus_frame(id: String, anim_tick: int) -> int:
	var period := song_select_focus_period(id)
	if period <= 0:
		return 0
	var p: Dictionary = _song.node(_song_actions[id]).props
	return int(posmod(anim_tick, period) / maxi(1, int(p.get("AnimeWait", 1))))


func _song_result(id: String) -> String:
	var action: Variant = _song_actions.find_key(id)
	return "" if action == null else String(action)


# 449390 checks the corresponding button before keyboard dispatch.
func song_action_enabled(action: String) -> bool:
	return _song_actions.has(action) and _song.enabled(_song_actions[action])


func hit_test_song_select(logical_pos: Vector2i) -> String:
	return _song_result(_song.hit_test(logical_pos))


func captured_song_select() -> String:
	return _song_result(_song.capture)


func press_song_select(pos: Vector2i) -> String:
	if not _song.capture.is_empty():
		return ""
	var result := _song_result(_song.press(pos))
	if result.is_empty():
		_song.cancel_press()
	return result


func release_song_select(pos: Vector2i) -> String:
	return _song_result(_song.release(pos))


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


func render_album(page_idx: int, hovered_slot: int = -1, viewing_cg_idx: int = -1, good_ends: int = 0, bad_ends: int = 0, unlocked_cgs: Array = [], viewing_variant_idx: int = 0) -> bool:
	_album_projection.clear()
	if surface_renderer == null or surface_renderer.framebuffer == null or not uses_authored_form("TAlbumMenu"):
		return false
	var dst := surface_renderer.framebuffer.surface

	var light := viewing_cg_idx < 0 and _thumbs.has(hovered_slot) and _album.interactive(_thumbs[hovered_slot])
	_album.set_state("LightPanel", {"visible": light})
	_album.set_state("PicturePanel", {"visible": viewing_cg_idx >= 0})
	if viewing_cg_idx >= 0:
		var variants := get_album_unlocked_variants(viewing_cg_idx, unlocked_cgs)
		if variants.is_empty():
			return false
		var ev_num := variants[clampi(viewing_variant_idx, 0, variants.size() - 1)]
		var asset := "EvBG/srbg%03d" % ev_num
		var full := surface_renderer.load_surface(asset)
		if full == null or not full.is_valid():
			asset = "SR/AlbumEv%02d" % (viewing_cg_idx + 1)
			full = surface_renderer.load_surface(asset)
		var bounds := _album.rect("PicturePanel")
		var offset := Vector2i.ZERO
		if full != null and full.is_valid():
			offset = (bounds.size - full.image.get_size()) / 2
		_album.set_state("PicturePanel", {"asset": asset, "offset": offset})
		_backdrop(dst, Color(0.05, 0.06, 0.09))
		_album.paint_node("PicturePanel", dst, surface_renderer.load_surface)
	else:
		_backdrop(dst, Color(0.92, 0.93, 0.95))
		_album.set_state("AlbumPanel", {"asset": "SR/AlbumBG%d" % (page_idx + 1)})
		_album.set_state("PageBtn1", {"selected": page_idx == 0})
		_album.set_state("PageBtn2", {"selected": page_idx == 1})
		_album.set_state("GoodEndNum", {"number": clampi(good_ends, 0, 9)})
		_album.set_state("BadEndNum", {"number": clampi(bad_ends, 0, 9)})
		# 452D28 / 4530C8: empty cells paint nothing. The background
		# itself has 20/16 borders, but both pages retain all 20 tags.
		for slot: int in _thumbs:
			var cg := page_idx * HyOriginalLayout.ALBUM_PER_PAGE + slot
			var unlocked := not get_album_unlocked_variants(cg, unlocked_cgs).is_empty()
			var id: String = _thumbs[slot]
			var asset := "SR/AlbumEv%02d" % (cg + 1) if unlocked else ""
			_album.set_state(id, album_wave.thumbnail(slot, asset, surface_renderer))
			if slot == hovered_slot and light:
				_album.set_rect("LightPanel", _album.rect(id))
				# A THyRGBPanel with no OnAnime callback (4D96EC / 4D4DA4).
				# NumBlock slices the atlas; it does not start an animation.
				_album.set_state("LightPanel", {"frame": 0})
		_album.paint(dst, surface_renderer.load_surface)
	var fb := surface_renderer.framebuffer
	if viewing_cg_idx < 0:
		var projection := fb.new_input_projection()
		_album_projection = [projection, fb.get_instance_id(), _album.input_layout_revision, page_idx]
		fb.present_input_projection(projection)
	else:
		fb.present()
	return true


func has_submitted_album_projection(fb: UrgalFramebuffer, page: int) -> bool:
	return surface_renderer != null and is_instance_valid(fb) and fb == surface_renderer.framebuffer \
		and fb.is_visible_in_tree() and uses_authored_form("TAlbumMenu") and page in [0, 1] \
		and fb.submitted_input_projection > 0 and _album_projection == [
			fb.submitted_input_projection, fb.get_instance_id(), _album.input_layout_revision, page] \
		and _album.visible("AlbumPanel") and surface_renderer.load_surface("SR/AlbumBG%d" % (page + 1)) != null


static func album_release_action(hit: Dictionary, page: int) -> String:
	if hit.get("type") == "exit":
		return "album_exit"
	if hit.get("type") == "page" and page in [0, 1] and hit.page in [0, 1]:
		return ALBUM_PAGES[hit.page]
	return ""


# Only positively demonstrated Page/Exit release targets. Thumbnails use
# OnMouseDown. The selected tab has a real matched OnClick no-op;
# it issues no page change and need not submit a new frame.
func album_release_targets(fb: UrgalFramebuffer, page: int) -> Dictionary:
	if not has_submitted_album_projection(fb, page):
		return {}
	var bindings := {}
	for id in _album.order:
		var action := album_release_action(_album_result(id, page), page)
		if not action.is_empty():
			bindings[id] = action
	var targets := _form_release_targets(_album, fb, bindings)
	for action: String in targets.keys():
		var id := _album.hit_test(targets[action][0])
		var state: Dictionary = _album.node(id).state
		var src := surface_renderer.load_surface(state.asset)
		var tile := HyTree.sprite_tile(src, state)
		var index := _album.frame(id)
		if not tile.has_area() or index < 0 or index >= state.blocks:
			targets.erase(action)
			continue
		tile.position.y += index * tile.size.y
		tile.size = tile.size.min(_album.rect(id).size)
		if not src.image.get_region(tile).get_used_rect().has_area():
			targets.erase(action)
	return targets


func _album_result(id: String, page_idx: int) -> Dictionary:
	match _album.event_name(id, "OnClick"):
		"ExitBtnClick": return {"type": "exit"}
		"PageBtn1Click": return {"type": "page", "page": 0}
		"PageBtn2Click": return {"type": "page", "page": 1}
	var slot: Variant = _thumbs.find_key(id)
	if slot != null:
		return {"type": "thumb", "slot": slot, "enter": _album.event_name(id, "OnMouseEnter"), "cg_idx": page_idx * HyOriginalLayout.ALBUM_PER_PAGE + int(slot)}
	return {"type": "none"}


func hit_test_album(logical_pos: Vector2i, page_idx: int) -> Dictionary:
	return _album_result(_album.hit_test(logical_pos), page_idx)


func album_picture_hit(pos: Vector2i) -> bool:
	return _album.event_name(_album.hit_test(pos), "OnMouseDown") == "PicturePanelMouseDown"


func set_album_button_hover(pos: Vector2i) -> bool:
	var id := _album.hit_test(pos)
	if _album_result(id, 0).get("type") not in ["page", "exit"]:
		id = ""
	if id == _album_hover_button:
		return false
	var changed := clear_album_button_hover()
	if id.is_empty():
		return changed
	var before := _album_tile(id)
	_album_hover_button = id
	_album.set_state(id, {"hovered": true, "ticks": 0})
	return changed or _album_tile(id) != before


func _album_tile(id: String) -> int:
	return _album.frame(id) if _album.visible(id) else -1


func clear_album_button_hover() -> bool:
	if _album_hover_button.is_empty():
		return false
	var id := _album_hover_button
	var before := _album_tile(id)
	_album.set_state(id, {"hovered": false, "ticks": 0})
	_album_hover_button = ""
	_album_hover_ticks = 0.0
	return _album_tile(id) != before


func advance_album_button_hover(delta: float) -> bool:
	if _album_hover_button.is_empty():
		return false
	var id := _album_hover_button
	var props: Dictionary = _album.node(id).props
	var count := int(props.get("PatFocus", 0))
	if count <= 1 or not _album.interactive(id):
		return false
	# 4195A0 / 41B5F8: Album shares the 30 Hz panel animation scheduler.
	# 4DC184 advances one authored tile per AnimeWait panel ticks.
	var repeat := 2 * (count - 1) if props.get("AnimeType") == "batRoundtrip" else count
	var period := float(repeat * maxi(1, int(props.get("AnimeWait", 1))))
	var before := _album.frame(id)
	_album_hover_ticks = fposmod(_album_hover_ticks + delta * 30.0, period)
	_album.set_state(id, {"ticks": floori(_album_hover_ticks + 0.000001)})
	return _album.frame(id) != before


func captured_album(page_idx: int) -> Dictionary:
	return {} if _album.capture.is_empty() else _album_result(_album.capture, page_idx)


func album_has_capture() -> bool:
	return not _album.capture.is_empty()


func press_album(pos: Vector2i, page_idx: int) -> Dictionary:
	if not _album.capture.is_empty():
		return {"type": "none"}
	var id := _album.hit_test(pos)
	var before := _album_tile(id)
	var result := _album_result(_album.press(pos), page_idx)
	if result.type not in ["page", "exit"]:
		_album.cancel_press() # Thumbnail OnMouseDown acts immediately.
	else:
		# Focus/press capture is real, even without a visible selected/down tile.
		result.tile_changed = _album_tile(id) != before
	return result


func release_album(pos: Vector2i, page_idx: int) -> Dictionary:
	var id := _album.capture
	var before := _album_tile(id)
	var result := _album_result(_album.release(pos), page_idx)
	result.tile_changed = _album_tile(id) != before
	return result


# ==============================================================================
# 4. TMusicSelMenu (0x1FD3A0): 19-row BGM Jukebox
# ==============================================================================

func set_music_form(form: Dictionary) -> void:
	_music_authored = form.get("class") == "TMusicSelMenu" and _build(_music, form, "MusicSelPanel")
	if not _music_authored:
		_music.build({}, "MusicSelPanel", "SR/")
	# Native 451694 shares the authored first row's callback, not another
	# command selected from geometry or an unrecognized callback.
	if _music.event_name("BtnSelBgm0", "OnClick") == "BtnSelBgm0Click":
		for i in HyOriginalLayout.MSEL_TOTAL_TRACKS:
			_music.set_state("BtnSelBgm%d" % i, {"OnClick": "BtnSelBgm0Click"})
	_music.set_state("BtnSelBgm19", {"visible": false})
	_music_actions = _actions(_music, MUSIC_ACTIONS)
	for id in ["NumTrack10", "NumTrack1", "NumMin", "NumSec"]:
		_music.set_state(id, {"asset": "SR/MusicTimeNum", "zero_pad": true})


func _music_row_rect(i: int) -> Rect2i:
	return _music.rect("BtnSelBgm%d" % i)


func _music_action_rect(id: String) -> Rect2i:
	return _music.rect(_music_actions.get(id, ""))


static func music_clock_digits(elapsed_sec: float) -> Vector2i:
	var seconds := maxi(0, int(elapsed_sec))
	# Only the minutes field saturates; seconds keep wrapping.
	@warning_ignore("integer_division")
	return Vector2i(mini(99, seconds / 60), seconds % 60)


func render_music_sel(selected_track: int, is_playing: bool, repeat_one: bool, repeat_all: bool, elapsed_sec: float = 0.0, hovered_id: String = "", pressed_id: String = "") -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null or not uses_authored_form("TMusicSelMenu"):
		return false
	var dst := surface_renderer.framebuffer.surface
	_backdrop(dst, Color(0.10, 0.14, 0.22))
	var row := _music_row_rect(clampi(selected_track, 0, HyOriginalLayout.MSEL_TOTAL_TRACKS - 1))
	_music.set_rect("LightPanel", row)
	var selected := {"play": is_playing, "stop": not is_playing, "repeat_one": repeat_one, "repeat_all": repeat_all}
	for action: String in _music_actions:
		_music.set_state(_music_actions[action], {"selected": selected.get(action, false),
			"hovered": action == hovered_id, "pressed": action == pressed_id})
	var track := clampi(selected_track + 1, 1, 99)
	var clock := music_clock_digits(elapsed_sec)
	_music.set_state("NumTrack10", {"number": int(track / 10)})
	_music.set_state("NumTrack1", {"number": track % 10})
	_music.set_state("NumMin", {"number": clock.x})
	_music.set_state("NumSec", {"number": clock.y})
	_music.paint(dst, surface_renderer.load_surface)
	surface_renderer.framebuffer.present()
	return true


func _music_result(id: String) -> Dictionary:
	var action: Variant = _music_actions.find_key(id)
	if action != null:
		return {"type": "action", "id": action}
	if id.begins_with("BtnSelBgm") and _music.event_name(id, "OnClick") == "BtnSelBgm0Click":
		var index := id.trim_prefix("BtnSelBgm").to_int()
		if index >= 0 and index < HyOriginalLayout.MSEL_TOTAL_TRACKS and id == "BtnSelBgm%d" % index:
			return {"type": "track", "index": index}
	return {"type": "none"}


func hit_test_music_sel(pos: Vector2i) -> Dictionary:
	return _music_result(_music.hit_test(pos))


func captured_music_sel() -> Dictionary:
	return {} if _music.capture.is_empty() else _music_result(_music.capture)


func press_music_sel(pos: Vector2i) -> Dictionary:
	if not _music.capture.is_empty():
		return {"type": "none"}
	var result := _music_result(_music.press(pos))
	if result.type == "none":
		_music.cancel_press()
	return result


func release_music_sel(pos: Vector2i) -> Dictionary:
	return _music_result(_music.release(pos))


# ==============================================================================
# 5. TEndingUnit (0x1F5108): Original ED_Credit01..18 + ED_Logo Credits Roll
# ==============================================================================

static func credit_mask(source: UrgalSurface) -> UrgalSurface:
	# Use the grayscale image as a mask for white credit ink
	# as its coverage, not as opaque black pixels over the particle layer.
	var pixels := source.image.get_data()
	for i in range(0, pixels.size(), 4):
		pixels[i + 3] = pixels[i]
		pixels[i] = 255
		pixels[i + 1] = 255
		pixels[i + 2] = 255
	var strip := UrgalSurface.new()
	strip.image = Image.create_from_data(source.get_width(), source.get_height(), false, Image.FORMAT_RGBA8, pixels)
	return strip


func _credit_strip(page: int) -> UrgalSurface:
	if page == 18:
		return surface_renderer.load_surface("SR/ED_Logo")
	if not _credit_strips.has(page):
		var raw := surface_renderer.load_surface("SR/ED_Credit%02d" % (page + 1))
		if raw == null or not raw.is_valid():
			return null
		if _credit_strips.size() >= 2:
			_credit_strips.erase(_credit_strips.keys().front())
		_credit_strips[page] = credit_mask(raw)
	return _credit_strips[page]


func render_ending_frame(_elapsed_sec: float, _duration_sec: float = 0.0) -> bool:
	## Exact SR.exe TEndingUnit renderer (menus_ending.c FUN_00445b38 + FUN_00445e4c):
	##   - 256 #5FAEF7 star specks + 480 #7D6E37 golden trail particles
	##   - 4-frame ping-pong SR/ED_Phorni at (fairy_x >> 8) + 393, (fairy_y >> 8) + 150
	##   - Continuous 9120px vertical scroll across ED_Credit01..18 + ED_Logo
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.0, 0.0, 0.0, 1.0))

	# Player owns the clock. A redraw (including hover) never advances it.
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
		var s0 := _credit_strip(p0)
		if s0 != null and s0.is_valid():
			var sh := mini(split_y, maxi(0, s0.get_height() - sub_y))
			if sh > 0:
				dst.blit_alpha(s0, Rect2i(0, sub_y, mini(640, s0.get_width()), sh), Vector2i(0, 0), 255)

	if p1 >= 0 and p1 <= 18 and split_y < 480:
		var s1 := _credit_strip(p1)
		if s1 != null and s1.is_valid():
			var sh := mini(480 - split_y, s1.get_height())
			if sh > 0:
				dst.blit_alpha(s1, Rect2i(0, 0, mini(640, s1.get_width()), sh), Vector2i(0, split_y), 255)

	# Fade the logo to black over the final 32 ticks.
	if ending_timeline.step_index == HyEndingTimeline.STEP_CLOSING_HOLD:
		if _closing_black == null:
			_closing_black = UrgalSurface.new(640, 480)
		_closing_black.image.fill(Color(0, 0, 0, ending_timeline.step_tick / 32.0))
		dst.blit_alpha(_closing_black, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	surface_renderer.framebuffer.present()
	return true


# ==============================================================================
# 6. Opening Splash / SROP.mpg Companion (Original SR/Cap_Logo)
# ==============================================================================

const OPENING_FIRST_TICK := 1.0 / 30.0
const OPENING_LOGO := "SR/Cap_Logo"


static func _opening_logo_alpha(elapsed_sec: float, duration_sec: float) -> int:
	var t := clampf(elapsed_sec / maxf(0.5, duration_sec), 0.0, 1.0)
	var alpha_f := 1.0
	if t < 0.25:
		alpha_f = t / 0.25
	elif t > 0.75:
		alpha_f = (1.0 - t) / 0.25
	return clampi(int(alpha_f * 255.0), 0, 255)


func opening_logo_changed(previous: float, elapsed: float, duration: float) -> bool:
	# Only skip when the unchanged layer is already decoded. A missing
	# or invalid asset retains the prior retry behavior.
	if surface_renderer == null or not surface_renderer.has_cached_surface(OPENING_LOGO):
		return true
	return _opening_logo_alpha(maxf(previous, OPENING_FIRST_TICK), duration) != \
		_opening_logo_alpha(maxf(elapsed, OPENING_FIRST_TICK), duration)


func render_opening_frame(elapsed_sec: float, duration_sec: float = 4.0) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return false
	var dst := surface_renderer.framebuffer.surface
	dst.fill_rect(Rect2i(0, 0, 640, 480), Color(0.0, 0.0, 0.0, 1.0))
	var alpha_255 := _opening_logo_alpha(elapsed_sec, duration_sec)
	var logo := surface_renderer.load_surface(OPENING_LOGO)
	if logo != null and logo.is_valid() and alpha_255 > 0:
		var cx := int((640 - logo.get_width()) / 2)
		var cy := int((480 - logo.get_height()) / 2)
		dst.blit_alpha(logo, Rect2i(0, 0, logo.get_width(), logo.get_height()), Vector2i(cx, cy), alpha_255)

	surface_renderer.framebuffer.present()
	return true
