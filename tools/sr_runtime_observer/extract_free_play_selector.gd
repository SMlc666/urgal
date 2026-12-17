extends SceneTree

## Paint private references from verified original DFM and archive inputs,
## before observing either live role. No game input and no save mutation.
const FORM := "TSongSelectMenu"
const ENTRY := Vector2i(93, 198)
const EXE_SHA := "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
const SR_PACK_SHA := "0244c8622c58b8f334bfbd63f97eae4abd6ca68378ca11f2967f64e238f21284"
const SONG_SHA := "621af95d03f3d6ad9a049dbd5bf086a5f13ba01a1c488c1992ea65ed252cc79b"
const WRONG_SONG_SHA := "ecf036272627690fbc95ebb1f3c55f9ff6105997c4449954dfe4f4484b59dcfd"
const RECTS := {
	"PanelSongTitle": Rect2i(140, 44, 360, 148),
	"PanelSongInfo": Rect2i(193, 218, 254, 187),
	"BtnPlay": Rect2i(271, 432, 100, 27),
}

# Only the explicitly selected passive child exposes these fixed exit codes.
const BAD_PINS := 61
const BAD_ENGINE := 62
const BAD_TITLE := 63
const BAD_SELECTOR := 64
const BAD_SELECTOR_PAINT := 65
const BAD_NOTE_FORM := 66
const BAD_NOTE_ART := 67
const BAD_NOTE_CHART := 68
const BAD_HIT_FORM := 69
const BAD_HIT_ASSET := 70
const BAD_PASSIVE_SCORE := 71
const BAD_PNG_WRITE := 72
var _anchor_failure := 2


func _initialize() -> void:
	call_deferred("_capture")


func _capture() -> void:
	quit(0 if _extract() else _failure_exit_code())


func _failure_exit_code() -> int:
	return 2


func _reject_anchor(code: int) -> bool:
	_anchor_failure = code
	return false


func _extract() -> bool:
	var game := OS.get_environment("SR_FREE_PLAY_GAME")
	var out := OS.get_environment("SR_FREE_PLAY_ANCHORS")
	if OS.get_environment("SR_FREE_PLAY_APPROVED") != "1" or not game.is_absolute_path() \
			or not out.is_absolute_path() or not DirAccess.dir_exists_absolute(out) \
			or not DirAccess.get_files_at(out).is_empty() or not DirAccess.get_directories_at(out).is_empty() \
			or FileAccess.get_sha256(game.path_join("SR.exe")) != EXE_SHA \
			or FileAccess.get_sha256(game.path_join("SR.pak")) != SR_PACK_SHA \
			or FileAccess.get_sha256(game.path_join("Song/SR01/Song.pak")) != SONG_SHA \
			or FileAccess.get_sha256(game.path_join("Song/SR02/Song.pak")) != WRONG_SONG_SHA:
		return _reject_anchor(BAD_PINS)
	var fs := UrgalVFS.new()
	var engine := UrgalKogadoHyEngine.new()
	engine.bind_core(fs, null, null, null, null)
	if engine.boot(game) != OK or not engine.profile is SrTitleProfile:
		return _reject_anchor(BAD_ENGINE)
	var fb := UrgalFramebuffer.new()
	root.add_child(fb)
	fb.configure(640, 480)
	var title := HySurfaceRenderer.new()
	title.configure(fs, fb)
	title.blend_codec = engine.codec
	var title_form := engine.get_dfm_form("TTitleMenu")
	title.set_title_form(title_form)
	title.title_music_visible = engine.profile.is_title_music_visible({})
	if title_form.get("class") != "TTitleMenu" or "free_play" not in title._dfm_title_root.values() \
			or title.hit_test_title(ENTRY) != "free_play" or title.title_rect("free_play").get_center() != ENTRY:
		return _reject_anchor(BAD_TITLE)
	var normal := UrgalSurface.new(640, 480)
	var hover := UrgalSurface.new(640, 480)
	var mask := title.load_surface("SR/FadeMask14_Windmill.bmp")
	if not title.paint_title_base_into(normal) or not title.paint_title_base_into(hover, "free_play") \
			or mask == null or mask.image.get_size() != Vector2i(640, 480):
		return _reject_anchor(BAD_TITLE)
	var extra := HyExtraUiRenderer.new()
	extra.configure(title)
	extra.bind_forms(engine.get_dfm_form)
	if not extra.uses_authored_form(FORM):
		return _reject_anchor(BAD_SELECTOR)
	for id: String in RECTS:
		if extra.component_rect(FORM, id) != RECTS[id]:
			return _reject_anchor(BAD_SELECTOR)
	var play: Rect2i = RECTS["BtnPlay"]
	if not extra.song_action_enabled("play") or extra.hit_test_song_select(play.get_center()) != "play" \
			or extra._song.event_name("BtnPlay", "OnClick") != "BtnPlayClick":
		return _reject_anchor(BAD_SELECTOR)
	# Compare against blank cards and an excluded-but-installed SR02. Neither
	# is ever selected via interaction or inserted into the actual unlock list.
	var captures := {"title": normal.image, "title_freeplay": hover.image, "windmill": mask.image}
	for pair: Array in [["sr01", "SR01"], ["sr02", "SR02"], ["empty", ""]]:
		if not extra.render_song_select(game, engine.codec, pair[1]):
			return _reject_anchor(BAD_SELECTOR_PAINT)
		if not String(pair[1]).is_empty() and (extra._song_title_cache.get(pair[1]) == null \
				or extra._song_info_cache.get(pair[1]) == null):
			return _reject_anchor(BAD_SELECTOR_PAINT)
		captures[pair[0]] = fb.surface.image.duplicate()
	# Disabled is a negative render, not an alternate scene or launch policy.
	extra._song.set_state("BtnPlay", {"enabled": false})
	if extra.song_action_enabled("play") or not extra.render_song_select(game, engine.codec, "SR01"):
		return _reject_anchor(BAD_SELECTOR_PAINT)
	captures["disabled"] = fb.surface.image.duplicate()
	if not _extend_captures(engine, title, extra, game, captures):
		return false
	for name: String in captures:
		var image: Image = captures[name]
		image.convert(Image.FORMAT_RGB8)
		if image.save_png(out.path_join(name + ".png")) != OK:
			return _reject_anchor(BAD_PNG_WRITE)
	return true


func _extend_captures(_engine: UrgalKogadoHyEngine, _title: HySurfaceRenderer,
		_extra: HyExtraUiRenderer, _game: String, _captures: Dictionary) -> bool:
	return true
