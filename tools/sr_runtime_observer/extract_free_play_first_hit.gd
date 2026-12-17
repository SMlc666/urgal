extends "res://tools/sr_runtime_observer/extract_free_play_first_note.gd"

## Adds only raw pins needed by the passive first-hit proof. No input.
func _extend_captures(engine: UrgalKogadoHyEngine, title: HySurfaceRenderer,
		extra: HyExtraUiRenderer, game: String, captures: Dictionary) -> bool:
	if OS.get_environment("SR_FREE_PLAY_HIT_PROBE") != "1":
		return _reject_anchor(BAD_HIT_FORM)
	if not super._extend_captures(engine, title, extra, game, captures):
		return false
	var renderer := HyMusicuRenderer.new()
	renderer.configure(title)
	if not renderer.set_musicu_form(engine.get_dfm_form("TMusicUnit")):
		return _reject_anchor(BAD_HIT_FORM)
	for row: Array in [["GClef", Rect2i(140, 270, 96, 240)],
			["ScoreFrameP", Rect2i(0, 300, 154, 180)],
			["Score00", Rect2i(123, 360, 12, 20)],
			["Score01", Rect2i(110, 360, 12, 20)],
			["Score02", Rect2i(97, 360, 12, 20)]]:
		if renderer.tree.rect(row[0]) != row[1]:
			return _reject_anchor(BAD_HIT_FORM)
	for asset: Array in [["sr_clef", "SR/SongGclef", Vector2i(64, 160)],
			["sr_score_atlas", "SR/SongScore", Vector2i(12, 200)],
			["sr_score_frame", "SR/SongScoreFrame", Vector2i(154, 180)]]:
		var surface := title.load_surface(asset[1])
		if not _save_asset(captures, asset[0], surface, asset[2]) \
				or surface.image.detect_alpha() != Image.ALPHA_NONE:
			return _reject_anchor(BAD_HIT_ASSET)
	return true
