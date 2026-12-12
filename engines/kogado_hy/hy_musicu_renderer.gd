class_name HyMusicuRenderer
extends RefCounted

## 100% Original-Faithful 640x480 TMusicUnit Pixel Renderer for Symphonic Rain.
## ZERO Godot Control widgets: composites original SR.pak & Song.pak bitmaps at
## verbatim SR.exe TMusicUnit (0x1FE608) DFM coordinates:
##   - BGPanel (640x300 songbg) + Curtain00..18 (SongCurtain) + TitleP (songtitle)
##   - FrameLeft/Right/Top/Bottom + WordP (HyBitmapFont lyrics)
##   - ScoreFrameP (9-digit SongScore + 5 SongPopLarge + 10 SongPopSmall gauge icons)
##   - SheetP (486x180 SongSheet + horizontal right-to-left scrolling SongNote + SongAlphabet)
##   - GClef (140,270) + HitLamp (239,300)

const LOOKAHEAD_UNITS := 264600 # 3.0 seconds scroll window across 360px right of HitLamp
const SCROLL_SPAN_PX := 360.0

var surface_renderer: HySurfaceRenderer = null
var song_bg_surface: UrgalSurface = null
var song_title_surface: UrgalSurface = null


func configure(p_sr: HySurfaceRenderer) -> void:
	surface_renderer = p_sr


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

	# 1. BGPanel (0, 0, 640x300)
	if song_bg_surface != null and song_bg_surface.is_valid():
		dst.blit_rect(song_bg_surface, Rect2i(0, 0, mini(640, song_bg_surface.get_width()), mini(300, song_bg_surface.get_height())), HyOriginalLayout.MUSIC_BG_POS)
	else:
		dst.fill_rect(Rect2i(0, 0, 640, 300), Color(0.05, 0.08, 0.14, 1.0))

	# Intro songtitle card inside TitleP (82, 56, 480x188) during first 5 seconds
	if song_title_surface != null and song_title_surface.is_valid() and mc.current_pcm_pos < HyMusicuController.AUDIO_UNITS_PER_SEC * 5:
		var tx := HyOriginalLayout.MUSIC_TITLE_RECT.position.x + int((HyOriginalLayout.MUSIC_TITLE_RECT.size.x - song_title_surface.get_width()) / 2)
		var ty := HyOriginalLayout.MUSIC_TITLE_RECT.position.y + int((HyOriginalLayout.MUSIC_TITLE_RECT.size.y - song_title_surface.get_height()) / 2)
		dst.blit_alpha(song_title_surface, Rect2i(0, 0, song_title_surface.get_width(), song_title_surface.get_height()), Vector2i(tx, ty))

	# 2. Stage Frame Borders (FrameBottom, FrameLeft, FrameRight, FrameTop)
	_blit_sr("SR/SongFrameBottom", HyOriginalLayout.MUSIC_FRAME_BOTTOM_POS)
	_blit_sr("SR/SongFrameLeft", HyOriginalLayout.MUSIC_FRAME_LEFT_POS)
	_blit_sr("SR/SongFrameRight", HyOriginalLayout.MUSIC_FRAME_RIGHT_POS)
	_blit_sr("SR/SongFrameTop", HyOriginalLayout.MUSIC_FRAME_TOP_POS)

	# 3. WordP Lyrics Bar (32, 262, 576x26) via HyBitmapFont
	if not mc.active_lyric.is_empty() and surface_renderer.font != null:
		surface_renderer.font.draw_text_wrapped(dst, mc.active_lyric, HyOriginalLayout.MUSIC_WORD_RECT, Color.WHITE, Color(0, 0, 0, 0.9), 24)

	# 4. ScoreFrameP (0, 300, 154x180) + 9-digit SongScore + PopBig (10s) + PopSmall (1s)
	_blit_sr("SR/SongScoreFrame", HyOriginalLayout.MUSIC_SCORE_FRAME_POS)
	_render_score_digits(mc.score)
	_render_gauge_pops(mc.gauge, anim_tick)

	# 5. SheetP (154, 300, 486x180) + Scrolling Horizontal Notes (SongNote + SongAlphabet)
	_blit_sr("SR/SongSheet", HyOriginalLayout.MUSIC_SHEET_POS)
	_render_scrolling_notes(mc)

	# 6. GClef (140, 270) & HitLamp (239, 300)
	_blit_sr("SR/SongGclef", HyOriginalLayout.MUSIC_GCLEF_POS)
	if mc.hit_lamp_timer > 0.0:
		_blit_sr("SR/SongHitLamp", HyOriginalLayout.MUSIC_HITLAMP_POS)

	fb.present()
	return true


func _blit_sr(res_path: String, pos: Vector2i) -> void:
	var s := surface_renderer.load_surface(res_path)
	if s != null and s.is_valid():
		surface_renderer.framebuffer.surface.blit_alpha(s, Rect2i(0, 0, s.get_width(), s.get_height()), pos)


func _render_score_digits(score_val: int) -> void:
	var digits := surface_renderer.load_surface("SR/SongScore")
	if digits == null or not digits.is_valid():
		return
	var v := clampi(score_val, 0, HyMusicuController.SCORE_CAP)
	for i in range(HyOriginalLayout.MUSIC_SCORE_DIGIT_XS.size()):
		if i > 0 and v == 0:
			break
		var d := v % 10
		v = int(v / 10)
		surface_renderer.blit_sprite_block(digits, d, 10, Vector2i(HyOriginalLayout.MUSIC_SCORE_DIGIT_XS[i], HyOriginalLayout.MUSIC_SCORE_Y))


func _render_gauge_pops(gauge_val: int, anim_tick: int) -> void:
	## Exact TMusicUnit PopBig00..04 (10s) and PopSmall00..09 (1s) matching 0..59 max gauge.
	var g := clampi(gauge_val, 0, HyMusicuController.GAUGE_MAX)
	var big_count := int(g / 10)
	var small_count := g % 10
	var angel := g >= HyMusicuController.GAUGE_ANGEL_THRESH
	var pulse := (anim_tick / 4) % 4

	var big_surf := surface_renderer.load_surface("SR/SongPopLarge")
	if big_surf != null and big_surf.is_valid():
		for i in range(HyOriginalLayout.MUSIC_POP_BIG_XS.size()):
			var blk := (10 + pulse) if (i < big_count and angel) else ((2 + pulse) if i < big_count else 0)
			surface_renderer.blit_sprite_block(big_surf, blk, 20, Vector2i(HyOriginalLayout.MUSIC_POP_BIG_XS[i], HyOriginalLayout.MUSIC_POP_BIG_Y))

	var small_surf := surface_renderer.load_surface("SR/SongPopSmall")
	if small_surf != null and small_surf.is_valid():
		for i in range(HyOriginalLayout.MUSIC_POP_SMALL_XS.size()):
			var blk := (10 + pulse) if (i < small_count and angel) else ((2 + pulse) if i < small_count else 0)
			surface_renderer.blit_sprite_block(small_surf, blk, 20, Vector2i(HyOriginalLayout.MUSIC_POP_SMALL_XS[i], HyOriginalLayout.MUSIC_POP_SMALL_Y))


func _render_scrolling_notes(mc: HyMusicuController) -> void:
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
		var x := HyOriginalLayout.MUSIC_JUDGE_X + int(round(float(delta_pcm) * SCROLL_SPAN_PX / float(LOOKAHEAD_UNITS)))
		if x < HyOriginalLayout.MUSIC_SHEET_POS.x + 12 or x > HyOriginalLayout.SCREEN_W - 8:
			continue

		var tile := HyOriginalLayout.get_qwerty_tile(String(n["key"]))
		var row := clampi(tile.y, 0, 2) if tile.y >= 0 else 1
		var y := HyOriginalLayout.MUSIC_STAFF_ROW_YS[row]

		# Note head from SongNote.png (27x33 tile)
		var note_col := 0 if not bool(n["judged"]) else 3
		var note_src := Rect2i(note_col * HyOriginalLayout.MUSIC_NOTE_TILE_W, row * HyOriginalLayout.MUSIC_NOTE_TILE_H, HyOriginalLayout.MUSIC_NOTE_TILE_W, HyOriginalLayout.MUSIC_NOTE_TILE_H)
		dst.blit_alpha(note_surf, note_src, Vector2i(x - 13, y - 16))

		# QWERTY key letter from SongAlphabet.png (10x3 grid of 27x23 tiles)
		if alpha_surf != null and alpha_surf.is_valid() and tile.x >= 0:
			var a_src := Rect2i(tile.x * HyOriginalLayout.MUSIC_ALPHABET_TILE_W, tile.y * HyOriginalLayout.MUSIC_ALPHABET_TILE_H, HyOriginalLayout.MUSIC_ALPHABET_TILE_W, HyOriginalLayout.MUSIC_ALPHABET_TILE_H)
			dst.blit_alpha(alpha_surf, a_src, Vector2i(x - 13, y - 11))
