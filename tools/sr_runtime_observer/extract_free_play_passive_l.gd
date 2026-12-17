extends "res://tools/sr_runtime_observer/extract_free_play_first_hit.gd"

func _failure_exit_code() -> int:
	return _anchor_failure if OS.get_environment("SR_FREE_PLAY_PASSIVE_PROBE") == "1" else 2


## Re-use the same pins and assert every authored score cell, not only the
## first three. This is an offline extractor and sends no gameplay input.
func _extend_captures(engine: UrgalKogadoHyEngine, title: HySurfaceRenderer,
		extra: HyExtraUiRenderer, game: String, captures: Dictionary) -> bool:
	if OS.get_environment("SR_FREE_PLAY_PASSIVE_PROBE") != "1":
		return false
	if not super._extend_captures(engine, title, extra, game, captures):
		return false
	var renderer := HyMusicuRenderer.new()
	renderer.configure(title)
	if not renderer.set_musicu_form(engine.get_dfm_form("TMusicUnit")):
		return _reject_anchor(BAD_PASSIVE_SCORE)
	for digit in range(9):
		if renderer.tree.rect("Score%02d" % digit) != Rect2i(123 - 13 * digit, 360, 12, 20):
			return _reject_anchor(BAD_PASSIVE_SCORE)
	return true
