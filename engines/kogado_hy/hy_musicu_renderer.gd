class_name HyMusicuRenderer
extends RefCounted

## DFM panels own placement, visibility and composition. The controller still
## owns gameplay; its live values only select frames and custom draw content.
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const Binding := preload("res://engines/kogado_hy/hy_musicu_binding.gd")
var tree := ComponentTree.new()
var uses_authored_form := false

const LOOKAHEAD_UNITS := 264600 # 3.0 seconds scroll window across 360px right of HitLamp
const SCROLL_SPAN_PX := 360.0

var surface_renderer: HySurfaceRenderer = null
var song_bg_surface: UrgalSurface = null
var song_title_surface: UrgalSurface = null


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr
	set_musicu_form({})


func set_musicu_form(form: Dictionary) -> bool:
	uses_authored_form = form.get("class") == "TMusicUnit" and tree.build(form, "MusicPanel")
	if not uses_authored_form:
		tree.build(Binding.fallback(), "MusicPanel")
	Binding.initialize(tree, surface_renderer)
	if surface_renderer != null:
		tree.fit_atlas("SheetP", surface_renderer.load_surface)
	return uses_authored_form


func load_song_visuals(song_pak_path: String, codec: Object) -> bool:
	song_bg_surface = null
	song_title_surface = null
	var prov := HyPackVFSProvider.new()
	if not prov.open(song_pak_path, codec):
		return false
	var bg_raw := prov.read_entry("songbg")
	if not bg_raw.is_empty():
		song_bg_surface = UrgalSurface.from_bytes(bg_raw)
	var title_raw := prov.read_entry("songtitle")
	if not title_raw.is_empty():
		song_title_surface = UrgalSurface.from_bytes(title_raw)
	return song_bg_surface != null and song_bg_surface.is_valid()


func render_musicu_frame(mc: HyMusicuController, anim_tick: int = 0) -> bool:
	if surface_renderer == null or surface_renderer.framebuffer == null or surface_renderer.framebuffer.surface == null or mc == null:
		return false
	var fb := surface_renderer.framebuffer
	var dst := fb.surface

	_update_panels(mc, anim_tick)
	# A hidden/moved panel must not leave the previous frame behind.
	surface_renderer.clear()
	for id in tree.order:
		if not tree.visible(id) or not tree.rect(id).has_area():
			continue
		tree.paint_node(id, dst, surface_renderer.load_surface)
		# OnDraw names select known content only; never call arbitrary methods.
		match tree.event_name(id, "OnDraw"):
			"BGPanelDraw":
				var bounds := tree.rect(id)
				if song_bg_surface != null and song_bg_surface.is_valid():
					var size := bounds.size.min(song_bg_surface.image.get_size())
					if size.x > 0 and size.y > 0:
						dst.blit_rect(song_bg_surface, Rect2i(Vector2i.ZERO, size), bounds.position)
				elif bounds.has_area():
					dst.fill_rect(bounds, Color(0.05, 0.08, 0.14, 1.0))
			"SheetPDraw":
				_render_scrolling_notes(mc, tree.rect(id))
			"WordPDraw":
				if not mc.active_lyric.is_empty() and surface_renderer.font != null:
					surface_renderer.font.draw_text_wrapped(dst, mc.active_lyric, tree.rect(id), Color.WHITE, Color(0, 0, 0, 0.9), 24)
	fb.present()
	return true


func _update_panels(mc: HyMusicuController, anim_tick: int) -> void:
	tree.set_state("WordP", {"visible": not mc.active_lyric.is_empty()})
	tree.set_state("HitLamp", {"visible": mc.hit_lamp_timer > 0.0})
	var value := clampi(mc.score, 0, HyMusicuController.SCORE_CAP)
	for i in range(Binding.SERIES.Score[0]):
		tree.set_state("Score%02d" % i, {"visible": i == 0 or value > 0, "frame": value % 10})
		value = int(value / 10)
	var gauge := clampi(mc.gauge, 0, HyMusicuController.GAUGE_MAX)
	var lit := (10 if gauge >= HyMusicuController.GAUGE_ANGEL_THRESH else 2) + int(anim_tick / 4) % 4
	for prefix in ["PopBig", "PopSmall"]:
		var count := int(gauge / 10) if prefix == "PopBig" else gauge % 10
		for i in range(Binding.SERIES[prefix][0]):
			tree.set_state(prefix + "%02d" % i, {"frame": lit if i < count else 0})


func _render_scrolling_notes(mc: HyMusicuController, sheet: Rect2i) -> void:
	var lamp := tree.rect("HitLamp")
	var judge_x := lamp.get_center().x if lamp.has_area() else sheet.position.x + (HyOriginalLayout.MUSIC_JUDGE_X - HyOriginalLayout.MUSIC_SHEET_POS.x)
	var note_surf := surface_renderer.load_surface("SR/SongNote")
	var alpha_surf := surface_renderer.load_surface("SR/SongAlphabet")
	var dst := surface_renderer.framebuffer.surface
	if note_surf == null or not note_surf.is_valid():
		return

	var vis := mc.get_visible_notes(LOOKAHEAD_UNITS, 44100)
	for n in vis:
		if bool(n["judged"]) and int(n.get("judgment", -1)) >= HyMusicuController.Judgment.GOOD:
			continue # Consumed on successful hit
		var delta_pcm := int(n["pcm_pos"]) - mc.current_pcm_pos
		var x := judge_x + int(round(float(delta_pcm) * SCROLL_SPAN_PX / float(LOOKAHEAD_UNITS)))
		if x < sheet.position.x + 12 or x > sheet.end.x - 8:
			continue

		var tile := HyOriginalLayout.get_qwerty_tile(String(n["key"]))
		var row := clampi(tile.y, 0, 2) if tile.y >= 0 else 1
		var y := sheet.position.y + (HyOriginalLayout.MUSIC_STAFF_ROW_YS[row] - HyOriginalLayout.MUSIC_SHEET_POS.y)

		# Note head from SongNote.png (27x33 tile)
		var note_col := 0 if not bool(n["judged"]) else 3
		var note_src := Rect2i(note_col * HyOriginalLayout.MUSIC_NOTE_TILE_W, row * HyOriginalLayout.MUSIC_NOTE_TILE_H, HyOriginalLayout.MUSIC_NOTE_TILE_W, HyOriginalLayout.MUSIC_NOTE_TILE_H)
		dst.blit_alpha(note_surf, note_src, Vector2i(x - 13, y - 16))

		# QWERTY key letter from SongAlphabet.png (10x3 grid of 27x23 tiles)
		if alpha_surf != null and alpha_surf.is_valid() and tile.x >= 0:
			var a_src := Rect2i(tile.x * HyOriginalLayout.MUSIC_ALPHABET_TILE_W, tile.y * HyOriginalLayout.MUSIC_ALPHABET_TILE_H, HyOriginalLayout.MUSIC_ALPHABET_TILE_W, HyOriginalLayout.MUSIC_ALPHABET_TILE_H)
			dst.blit_alpha(alpha_surf, a_src, Vector2i(x - 13, y - 11))
