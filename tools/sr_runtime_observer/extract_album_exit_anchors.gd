extends SceneTree

## Private authored references, independently painted before either observed role.
const ENTRY := Vector2i(80, 122)
const EXIT := Vector2i(499, 441)

func _initialize() -> void:
	call_deferred("_capture")


func _capture() -> void:
	var game := OS.get_environment("SR_ALBUM_GAME")
	var out := OS.get_environment("SR_ALBUM_ANCHORS")
	if OS.get_environment("SR_ALBUM_APPROVED") != "1" or not out.is_absolute_path() \
			or not FileAccess.file_exists(game.path_join("SR.exe")):
		quit(2)
		return
	var fs := UrgalVFS.new()
	var engine := UrgalKogadoHyEngine.new()
	engine.bind_core(fs, null, null, null, null)
	if engine.boot(game) != OK or not engine.profile is SrTitleProfile:
		quit(2)
		return
	var fb := UrgalFramebuffer.new()
	root.add_child(fb)
	fb.configure(640, 480)
	var title := HySurfaceRenderer.new()
	title.configure(fs, fb)
	title.blend_codec = engine.codec
	var form := engine.get_dfm_form("TTitleMenu")
	var album_form := engine.get_dfm_form("TAlbumMenu")
	var extra := HyExtraUiRenderer.new()
	extra.configure(title)
	extra.bind_forms(engine.get_dfm_form)
	title.set_title_form(form)
	title.title_music_visible = engine.profile.is_title_music_visible({})
	if form.get("class") != "TTitleMenu" or album_form.get("class") != "TAlbumMenu" \
			or "album" not in title._dfm_title_root.values() or not extra._authored.get("TAlbumMenu", false) or title.hit_test_title(ENTRY) != "album" \
			or extra.hit_test_album(EXIT, 0).get("type") != "exit":
		quit(2)
		return
	var t0 := UrgalSurface.new(640, 480, Color.BLACK)
	var ta := UrgalSurface.new(640, 480, Color.BLACK)
	if not title.paint_title_base_into(t0) or not title.paint_title_base_into(ta, "album"):
		quit(2)
		return
	if not extra.render_album(0):
		quit(2)
		return
	var a0 := fb.surface.image.duplicate()
	if extra.press_album(EXIT, 0).get("type") != "exit" or not extra.render_album(0):
		quit(2)
		return
	var ap := fb.surface.image.duplicate()
	# Keep the existing press reference independent of this optional third
	# style. A later live comparison never learns hover from the sampled route.
	extra.release_album(EXIT, 0)
	extra.set_album_button_hover(EXIT)
	var ah: Image = null
	if extra.render_album(0):
		ah = fb.surface.image.duplicate()
	var wait := title.load_surface("SR/Wait")
	var noise := title.load_surface(engine.profile.title_return_rule())
	if wait == null or wait.image.get_size() != Vector2i(240, 352) \
			or noise == null or noise.image.get_size() != Vector2i(640, 480):
		quit(2)
		return
	var images := {"title": t0.image, "title_album": ta.image, "album": a0, "held": ap, "noise": noise.image}
	if ah != null:
		images["album_hover"] = ah
	for name: String in images:
		var path := out.path_join(name + ".png")
		var image: Image = images[name].duplicate()
		image.convert(Image.FORMAT_RGB8)
		if FileAccess.file_exists(path) or image.save_png(path) != OK:
			quit(2)
			return
	# This optional witness exports only the decoded source sheet into the
	# private run directory. It never paints the component or learns colors
	# from a screenshot. The required composed anchors above are unchanged.
	var exit_node := extra._album.node("ExitBtn")
	if exit_node.get("class") == "THyRGBBtn" and exit_node.props.get("Text") == "AlbumBtnExit.png" \
			and exit_node.props.get("Parent") == "AlbumPanel" and int(exit_node.props.get("NumBlock", 0)) == 4 \
			and extra.component_rect("TAlbumMenu", "ExitBtn") == Rect2i(469, 434, 60, 14):
		var exit_source := title.load_surface("SR/AlbumBtnExit")
		var exit_path := out.path_join("exit_atlas.png")
		if exit_source != null and exit_source.image.get_size() == Vector2i(60, 56) \
				and exit_source.image.get_format() == Image.FORMAT_RGBA8 and not FileAccess.file_exists(exit_path):
			exit_source.image.save_png(exit_path)
	var atlas := wait.image.duplicate()
	atlas.convert(Image.FORMAT_RGB8)
	var path := out.path_join("wait.png")
	quit(0 if not FileAccess.file_exists(path) and atlas.save_png(path) == OK else 2)
