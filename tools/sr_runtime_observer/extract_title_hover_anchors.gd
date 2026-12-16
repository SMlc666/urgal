extends SceneTree

## Render independent port-only title anchors in a disposable headless role.
const START := Vector2i(80, 48)


func _initialize() -> void:
	var game := OS.get_environment("SR_OPENING_HOVER_GAME")
	var output := OS.get_environment("SR_OPENING_HOVER_ANCHORS")
	var neutral_path := output.path_join("neutral.png")
	var hover_path := output.path_join("start.png")
	var approved := OS.get_environment("SR_OPENING_HOVER_PORT_AUTHORIZED") == "1"
	var local_resources := not game.is_empty() and FileAccess.file_exists(game.path_join("SR.exe"))
	var fresh_output := not output.is_empty() and not FileAccess.file_exists(neutral_path) and not FileAccess.file_exists(hover_path)
	if not approved or not local_resources or not fresh_output:
		quit(2)
		return
	var fs := UrgalVFS.new()
	var engine := UrgalKogadoHyEngine.new()
	engine.bind_core(fs, null, null, null, null)
	if engine.boot(game) != OK or not engine.profile is SrTitleProfile:
		quit(2)
		return
	var title := HySurfaceRenderer.new()
	title.configure(fs, null)
	title.blend_codec = engine.codec
	title.set_title_form(engine.get_dfm_form("TTitleMenu"))
	title.title_music_visible = engine.profile.is_title_music_visible({})
	var area := title.title_rect("start")
	var in_title := Rect2i(0, 0, 640, 480).encloses(area) and area.has_point(START)
	var exact_target := title.has_touch_title_action("start", "", true) and title.hit_test_title(START) == "start"
	if not in_title or not exact_target:
		quit(2)
		return
	var neutral := UrgalSurface.new(640, 480)
	var hover := UrgalSurface.new(640, 480)
	var painted := title.paint_title_base_into(neutral) and title.paint_title_base_into(hover, "start")
	if not painted or neutral.image.get_data() == hover.image.get_data():
		quit(2)
		return
	if neutral.image.save_png(neutral_path) != OK or hover.image.save_png(hover_path) != OK:
		quit(2)
		return
	quit(0)
