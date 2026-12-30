class_name HyMusicuRenderer
extends RefCounted

## Opt-in rendering receipt for an owned CPU submission, not GPU or audio output.
signal musicu_cpu_submitted(fb: UrgalFramebuffer, chart: HyMusicuController, sequence: int)
## Optional local row occurrence/geometry for the same actual CPU submission.
## Geometry is not visibility: later panels can paint over either note pass.
signal musicu_note_layout_submitted(fb: UrgalFramebuffer, chart: HyMusicuController,
		sequence: int, layout: Dictionary)

## DFM panels own placement, visibility and composition. The controller still
## owns gameplay; its live values only select frames and custom draw content.
const Curtain := preload("res://engines/kogado_hy/profiles/sr_song_curtain.gd")
const LyricRaster := preload("res://engines/kogado_hy/hy_musicu_lyric_raster.gd")
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const Binding := preload("res://engines/kogado_hy/profiles/sr_musicu_binding.gd")
const AnimeZero := preload("res://engines/kogado_hy/profiles/sr_musicu_anim_zero.gd")
var tree := ComponentTree.new()
var _lyric_raster := LyricRaster.new()
var uses_authored_form := false

const PCM_PER_PIXEL := 441
const NOTE_ORIGIN_X := 84
const NOTE_SIZE := Vector2i(HyOriginalLayout.MUSIC_NOTE_TILE_W, HyOriginalLayout.MUSIC_NOTE_TILE_H)
const LETTER_SIZE := Vector2i(HyOriginalLayout.MUSIC_ALPHABET_TILE_W, HyOriginalLayout.MUSIC_ALPHABET_TILE_H)
var _note_source: Image
var _letter_source: Image
var _notes: Image
var _letters: Image
var _clef_bytes := PackedByteArray()
var _clef_keyed: UrgalSurface
var _clef_cache: Dictionary = {}
var _clef_phase := 2
var _active_note_layout: Variant = null

var surface_renderer: HySurfaceRenderer = null
var song_bg_surface: UrgalSurface = null
var anime_layer: AnimeZero
var curtain_title: UrgalSurface
var _strip_source: UrgalSurface
var _strip: UrgalSurface
var curtain: Curtain
var song_title_surface: UrgalSurface = null


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr
	set_musicu_form({})


func set_musicu_form(form: Dictionary) -> bool:
	tree = ComponentTree.new()
	uses_authored_form = form.get("class") == "TMusicUnit" and tree.build(form, "MusicPanel")
	if not uses_authored_form:
		return false
	Binding.initialize(tree, surface_renderer)
	if surface_renderer != null:
		tree.fit_atlas("SheetP", surface_renderer.load_surface)
	return uses_authored_form


func load_song_visuals(song_pak_path: String, codec: Object) -> bool:
	curtain_title = null
	song_bg_surface = null
	song_title_surface = null
	anime_layer = null
	var prov := HyPackVFSProvider.new()
	if not prov.open(song_pak_path, codec):
		return false
	var bg_raw := prov.read_entry("songbg")
	if not bg_raw.is_empty():
		song_bg_surface = UrgalSurface.from_bytes(bg_raw)
	var prepared := AnimeZero.new()
	anime_layer = prepared
	if not prepared.load(prov, song_bg_surface, bg_raw, codec):
		return false
	if prepared.selected_background != null:
		song_bg_surface = prepared.selected_background
	var curtain_raw := prov.read_entry("curtain")
	if not curtain_raw.is_empty():
		curtain_title = UrgalSurface.from_bytes(curtain_raw)
	var title_raw := prov.read_entry("songtitle")
	if not title_raw.is_empty():
		song_title_surface = UrgalSurface.from_bytes(title_raw)
	return song_bg_surface != null and song_bg_surface.is_valid()


func anime_error() -> String:
	return anime_layer.reason if anime_layer != null else ""


func begin_anime(enabled: bool) -> void:
	if anime_layer != null:
		anime_layer.begin(enabled)
		if anime_layer.selected_background != null:
			song_bg_surface = anime_layer.selected_background


func begin_anime_perform() -> void:
	if anime_layer != null:
		anime_layer.perform()
		if anime_layer.selected_background != null:
			song_bg_surface = anime_layer.selected_background


func _asset(name: String) -> UrgalSurface:
	if name == "@curtain":
		return curtain_title
	var src := surface_renderer.load_surface(name)
	if name == "SR/SongGclef" and src != null and src.is_valid():
		return _clef_surface(src)
	if name != "SR/SongCurtain" or src == null or not src.is_valid():
		return src
	if src != _strip_source:
		_strip_source = src
		_strip = UrgalSurface.new(src.get_width(), src.get_height(), Color.TRANSPARENT)
		_strip.blit_colorkey(src, Rect2i(Vector2i.ZERO, src.image.get_size()), Vector2i.ZERO, Color.GREEN, 0.0)
	return _strip


func _clef_surface(src: UrgalSurface) -> UrgalSurface:
	var original := Vector2i(64, 160)
	var backing := Vector2i(96, 240)
	var source := src.image.get_data()
	if _clef_keyed == null or _clef_keyed.image.get_size() != src.image.get_size() or source != _clef_bytes:
		_clef_bytes = source
		_clef_cache.clear()
		# Key once; building another phase only remaps already-keyed pixels.
		_clef_keyed = UrgalSurface.new(src.get_width(), src.get_height(), Color.TRANSPARENT)
		_clef_keyed.blit_colorkey(src, Rect2i(Vector2i.ZERO, src.image.get_size()), Vector2i.ZERO, Color.GREEN, 0.05)
	if src.image.get_size() != original or tree.rect("GClef").size != backing:
		return _clef_keyed
	if not _clef_cache.has(_clef_phase):
		# 43EE74: green 96x240 backing, centered 48+8s × 120+20s copy.
		# The native stretcher iterates max(src,dst) positions and writes
		# every step: on reductions the last source mapped to a pixel wins.
		var scaled := Vector2i(48 + _clef_phase * 8, 120 + _clef_phase * 20)
		var origin := (backing - scaled) / 2
		var surface := UrgalSurface.new(backing.x, backing.y, Color.TRANSPARENT)
		if scaled == original:
			surface.blit_rect(_clef_keyed, Rect2i(Vector2i.ZERO, original), origin)
		else:
			var x_samples := PackedInt32Array()
			x_samples.resize(scaled.x)
			for x in scaled.x:
				x_samples[x] = _clef_sample(x, original.x, scaled.x)
			var pixels := surface.image.get_data()
			var keyed := _clef_keyed.image.get_data()
			for y in scaled.y:
				var row := _clef_sample(y, original.y, scaled.y) * original.x
				var dst_row := (origin.y + y) * backing.x + origin.x
				for x in scaled.x:
					var src_i := (row + x_samples[x]) * 4
					var dst_i := (dst_row + x) * 4
					pixels[dst_i] = keyed[src_i]
					pixels[dst_i + 1] = keyed[src_i + 1]
					pixels[dst_i + 2] = keyed[src_i + 2]
					pixels[dst_i + 3] = keyed[src_i + 3]
			surface.image.set_data(backing.x, backing.y, false, Image.FORMAT_RGBA8, pixels)
		_clef_cache[_clef_phase] = surface
	return _clef_cache[_clef_phase]


static func _clef_sample(pos: int, source_size: int, dest_size: int) -> int:
	return int(((pos + 1) * source_size - 1) / dest_size) if source_size > dest_size else int(pos * source_size / dest_size)


func clear_curtain() -> void:
	if curtain != null:
		curtain.clear(tree)
		curtain = null


# Snapshot the very same program painter without presenting an early chart.
# Several authored panel blitters resolve the renderer's current canvas,
# so the scoped swap routes custom draws offscreen as well.
func capture_musicu_frame(mc: HyMusicuController, anim_tick: int = 0) -> Image:
	if surface_renderer == null or surface_renderer.framebuffer == null:
		return null
	var fb := surface_renderer.framebuffer
	var visible := fb.surface
	if visible == null or not visible.is_valid():
		return null
	fb.surface = UrgalSurface.new(visible.get_width(), visible.get_height(), Color.BLACK)
	var composed := render_musicu_frame(mc, anim_tick, false)
	var snapshot := fb.surface.image if composed else null
	fb.surface = visible
	return snapshot


func render_musicu_frame(mc: HyMusicuController, anim_tick: int = 0, publish: bool = true) -> bool:
	if not uses_authored_form or surface_renderer == null or surface_renderer.framebuffer == null or surface_renderer.framebuffer.surface == null or mc == null:
		return false
	var fb := surface_renderer.framebuffer
	var dst := fb.surface
	# Only the opted-in observer gets layout rows; normal rendering has no
	# receipt allocations and an offscreen snapshot cannot submit one.
	var layout: Variant = {"sheet_count": 0, "rows": [], "later_clef": Rect2i()} \
		if publish and musicu_note_layout_submitted.has_connections() else null
	var previous_layout: Variant = _active_note_layout
	_active_note_layout = layout

	_clef_phase = mc.clef_phase
	_update_panels(mc, anim_tick)
	if curtain != null:
		curtain.apply(tree)
		tree.set_state("WordP", {"visible": false})
		tree.set_state("HitLamp", {"visible": false})
	# A hidden/moved panel must not leave the previous frame behind.
	surface_renderer.clear()
	for id in tree.order:
		if not tree.visible(id) or not tree.rect(id).has_area():
			continue
		tree.paint_node(id, dst, _asset)
		if layout != null and id == "GClef" and layout.sheet_count > 0:
			# A later visible component's bounds are only possible overlap,
			# not an opaque pixel mask or proof of note occlusion.
			layout.later_clef = tree.rect(id)
		# OnDraw names select known content only; never call arbitrary methods.
		match tree.event_name(id, "OnDraw"):
			"BGPanelDraw":
				var bounds := tree.rect(id)
				if song_bg_surface != null and song_bg_surface.is_valid():
					var size := bounds.size.min(song_bg_surface.image.get_size())
					if size.x > 0 and size.y > 0:
						dst.blit_rect(song_bg_surface, Rect2i(Vector2i.ZERO, size), bounds.position)
				if anime_layer != null:
					anime_layer.paint(dst, bounds)
			"SheetPDraw":
				if curtain == null:
					_render_scrolling_notes(mc, tree.rect(id))
			"WordPDraw":
				if not mc.active_lyric.is_empty() and surface_renderer.font != null:
					if mc.lyric_high_quality:
						_lyric_raster.draw(dst, mc.active_lyric, tree.rect(id), surface_renderer.font)
					else:
						_lyric_raster.draw_normal(dst, mc.active_lyric, tree.rect(id), surface_renderer.font)
	_active_note_layout = previous_layout
	if publish:
		var before := fb.perf_submit_sequence if musicu_cpu_submitted.has_connections() or layout != null else -1
		fb.present()
		if before >= 0 and fb.perf_submit_sequence == before + 1:
			if layout != null:
				musicu_note_layout_submitted.emit(fb, mc, fb.perf_submit_sequence, layout)
			musicu_cpu_submitted.emit(fb, mc, fb.perf_submit_sequence)
	return true


func _update_panels(mc: HyMusicuController, anim_tick: int) -> void:
	tree.set_state("WordP", {"visible": not mc.active_lyric.is_empty()})
	tree.set_state("HitLamp", {"visible": mc.hit_lamp_timer > 0.0})
	var value := clampi(mc.score, 0, HyMusicuController.SCORE_CAP)
	for i in range(Binding.SERIES.Score[0]):
		tree.set_state("Score%02d" % i, {"visible": i == 0 or value > 0, "frame": value % 10})
		value = int(value / 10)
	var gauge := clampi(mc.gauge, 0, HyMusicuController.GAUGE_MAX)
	# Each lamp has its own column, including the unlit bank. Only large
	# lamps pulse, and only at/above the angel threshold.
	var bank := 5
	if gauge >= HyMusicuController.GAUGE_ANGEL_THRESH:
		bank = [5, 10, 15, 10][int(anim_tick / 4) % 4]
	for i in range(Binding.SERIES.PopBig[0]):
		tree.set_state("PopBig%02d" % i, {"frame": i + (bank if i < int(gauge / 10) else 0)})
	# The units digit indexes the last lit lamp, not the number of lamps.
	for i in range(Binding.SERIES.PopSmall[0]):
		tree.set_state("PopSmall%02d" % i, {"frame": i + (10 if i <= gauge % 10 else 0)})


func _render_scrolling_notes(mc: HyMusicuController, sheet: Rect2i) -> void:
	var layout: Variant = _active_note_layout
	if layout != null:
		layout.sheet_count += 1
	var note_surf := surface_renderer.load_surface("SR/SongNote")
	var alpha_surf := surface_renderer.load_surface("SR/SongAlphabet")
	if note_surf == null or not note_surf.is_valid() or note_surf.image.get_size() != NOTE_SIZE * Vector2i(5, 2):
		return
	if note_surf.image != _note_source:
		_note_source = note_surf.image
		_notes = _keyed_atlas(_note_source, _note_source.get_size())
	var has_letters := alpha_surf != null and alpha_surf.is_valid() and alpha_surf.image.get_size() == LETTER_SIZE * Vector2i(10, 3)
	if has_letters and alpha_surf.image != _letter_source:
		_letter_source = alpha_surf.image
		_letters = _keyed_atlas(_letter_source, LETTER_SIZE)

	# SheetPDraw (43F21F..43F542): crop both passes within the sheet, not
	# the framebuffer. Draw all stems before any letters, even on chords.
	var clip := sheet.intersection(Rect2i(sheet.position + Vector2i(9, 0), Vector2i(477, 180)))
	var dst := surface_renderer.framebuffer.surface.image
	var letters: Array[Vector4i] = []
	var clock_x := int(mc.current_pcm_pos / PCM_PER_PIXEL)
	if layout != null:
		layout.clip = clip
		layout.source_chart = mc
		layout.scroll_x = sheet.position.x + NOTE_ORIGIN_X
		layout.clock_x = clock_x
	var vis := mc.get_visible_notes((486 - NOTE_ORIGIN_X) * PCM_PER_PIXEL, (NOTE_ORIGIN_X + 18) * PCM_PER_PIXEL)
	for n in vis:
		var tile := HyOriginalLayout.get_qwerty_tile(String(n["key"]))
		if tile.x < 0:
			continue
		# 441308 / 441681: divide the two positions separately, not their difference.
		var x := int(int(n["pcm_pos"]) / PCM_PER_PIXEL) - clock_x + NOTE_ORIGIN_X
		if x <= -18 or x >= 486:
			continue
		var pos := sheet.position + Vector2i(x, HyOriginalLayout.MUSIC_NOTE_Y[tile.x] + mc.note_visual_y(n))
		var pattern := HyOriginalLayout.MUSIC_NOTE_PATTERN[tile.x]
		# Automatic notes retain their glyph and stem direction.
		if n.get("automatic", false):
			pattern = 4 if pattern < 5 else 9
		var src := Vector2i(pattern % 5, int(pattern / 5)) * NOTE_SIZE
		_blend_clipped(dst, _notes, src, pos, NOTE_SIZE, clip)
		var stem_pos := pos
		if pattern < 5:
			pos.y += NOTE_SIZE.y - LETTER_SIZE.y
		if layout != null:
			var baseline := sheet.position + Vector2i(x, HyOriginalLayout.MUSIC_NOTE_Y[tile.x]
				+ (NOTE_SIZE.y - LETTER_SIZE.y if pattern < 5 else 0))
			layout.rows.append({"row": n, "stem": Rect2i(stem_pos, NOTE_SIZE).intersection(clip),
				"letter": Rect2i(pos, LETTER_SIZE).intersection(clip) if has_letters else Rect2i(),
				"letter_full": Rect2i(pos, LETTER_SIZE) if has_letters else Rect2i(),
				"nominal_letter": Rect2i(baseline, LETTER_SIZE)})
		letters.append(Vector4i(tile.x, tile.y, pos.x, pos.y))
		if letters.size() == 256: # 4416BC: native draw-list capacity
			break
	if has_letters:
		for item in letters:
			_blend_clipped(dst, _letters, Vector2i(item.x, item.y) * LETTER_SIZE, Vector2i(item.z, item.w), LETTER_SIZE, clip)


static func _blend_clipped(dst: Image, atlas: Image, src: Vector2i, pos: Vector2i, size: Vector2i, clip: Rect2i) -> void:
	var rect := Rect2i(pos, size).intersection(clip)
	if rect.has_area():
		dst.blend_rect(atlas, Rect2i(src + rect.position - pos, rect.size), rect.position)


static func _keyed_atlas(source: Image, cell: Vector2i) -> Image:
	# 4CCB54 uses the surface key; 43F43A samples each glyph's own key.
	# Decode once without mutating the shared opaque resource.
	var result := UrgalSurface.new(source.get_width(), source.get_height(), Color.TRANSPARENT)
	var raw := UrgalSurface.new()
	raw.image = source
	for y in range(0, source.get_height(), cell.y):
		for x in range(0, source.get_width(), cell.x):
			var pos := Vector2i(x, y)
			result.blit_colorkey(raw, Rect2i(pos, cell), pos, source.get_pixelv(pos), 0.0)
	return result.image
