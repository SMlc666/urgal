extends SceneTree

## Extract checked authored title and opaque Load panel art, never live captures.
const TARGET := Vector2i(80, 72)

func _initialize() -> void:
	var game := OS.get_environment("SR_OPENING_CLICK_GAME")
	var out := OS.get_environment("SR_OPENING_CLICK_ANCHORS")
	if OS.get_environment("SR_OPENING_CLICK_AUTHORIZED") != "1" or not out.is_absolute_path() \
			or not FileAccess.file_exists(game.path_join("SR.exe")):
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
	var form := engine.get_dfm_form("TTitleMenu")
	var save := engine.get_dfm_form("TSaveMenu")
	title.set_title_form(form)
	title.title_music_visible = engine.profile.is_title_music_visible({})
	if form.get("class") != "TTitleMenu" or save.get("class") != "TSaveMenu" \
			or "load" not in title._dfm_title_root.values() or title.hit_test_title(TARGET) != "load":
		quit(2)
		return
	var neutral := UrgalSurface.new(640, 480)
	var hover := UrgalSurface.new(640, 480)
	var modal := title.load_surface("SR/SaveLoadScreen")
	if modal == null or not modal.is_valid() or modal.image.get_size() != Vector2i(640, 480) \
			or not title.paint_title_base_into(neutral) or not title.paint_title_base_into(hover, "load"):
		quit(2)
		return
	for row: Array in [["neutral", neutral.image], ["load_hover", hover.image], ["load_art", modal.image]]:
		var path := out.path_join(String(row[0]) + ".png")
		if FileAccess.file_exists(path) or row[1].save_png(path) != OK:
			quit(2)
			return
	quit(0)
