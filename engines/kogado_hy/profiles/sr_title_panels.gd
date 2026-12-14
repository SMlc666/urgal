extends RefCounted
## SR's event vocabulary and runtime panel assignments. The same component
## tree supplies focus order, hit geometry, inherited state and sprite crops.
const Components := preload("../hy_component_tree.gd")
const Layout := preload("../hy_original_layout.gd")
const ROOT := {
	"BtnStartClick": "start", "BtnLoadClick": "load", "BtnAlbumClick": "album",
	"BtnMusicClick": "music", "BtnFreePlayClick": "free_play", "BtnRankingClick": "ranking",
	"BtnNetRankingClick": "net_rank", "BtnConfigClick": "config", "BtnExitClick": "exit",
}
const PHASES := {
	"": ["TitleMenuPanel", "TitleMenu", ROOT],
	"side": ["SideWin", "SideFrame", {"SideBtnDacapoClick": "dacapo", "SideBtnAlfineClick": "alfine"}],
	"exit": ["ExitWin", "ExitFrame", {"ExitBtnYesClick": "yes", "ExitBtnNoClick": "no"}],
	"map": ["ExitWin", "ExitFrame", {"ExitYesClick": "yes", "ExitNoClick": "no"}],
}

var tree := Components.new()
var buttons := {}
var panel := ""
var _alpha_blit: Callable
var _draw_destination: Image


func bind(form: Dictionary, phase: String, load_surface: Callable, blend: Callable) -> bool:
	var spec: Array = PHASES[phase]
	_alpha_blit = blend
	panel = spec[1]
	buttons.clear()
	if not tree.build(form, "", "SR/"):
		return false
	var host: String = spec[0]
	if tree.node(host).get("class") != "THyRGBPanel" or tree.node(panel).get("class") != "THyRGBPanel" \
			or tree.node(panel).parent != host:
		return false
	# Preserve host ancestors (notably TitleMenuPanel offsets on Side/Exit).
	# The player owns modal activation; no underlying layer can take a hit.
	if phase != "":
		tree.set_state(host, {"visible": true})
	var events: Dictionary = spec[2]
	for id in tree.order:
		var node := tree.node(id)
		if id != panel and (node.parent != panel or node["class"] != "THyRGBBtn"):
			tree.set_state(id, {"OnClick": "", "OnMouseDown": ""})
			continue
		if phase == "map":
			# 42EF0C supplies the resources omitted from TExitUnit.
			if id not in ["ExitFrame", "ExitYes", "ExitNo"] or (id != panel and tree.event_name(id, "OnClick") != id + "Click"):
				return false
			tree.set_state(id, {"asset": "SR/" + id})
		elif node.state.asset.is_empty():
			return false
		tree.set_state(id, {"blit": _blend_panel})
		var auto_size := bool(node.props.get("AutoSize", id != panel and phase in ["", "side"]))
		if not auto_size and not tree.rect(id).has_area():
			return false
		if node.state.blocks < 1:
			return false
		if auto_size and not tree.fit_atlas(id, load_surface):
			tree.set_rect(id, Rect2i(node.local.position, Vector2i.ZERO))
		if id == panel:
			continue
		var action: String = events.get(tree.event_name(id, "OnClick"), "")
		if action.is_empty() or buttons.values().has(action):
			return false
		buttons[id] = action
		if load_surface.call(tree.node(id).state.asset) == null:
			# No invisible pointer targets, but retain no-art keyboard focus.
			tree.set_state(id, {"OnClick": "", "OnMouseDown": ""})
	return buttons.size() == events.size() and (phase != "map" or _valid_confirmation())


func _valid_confirmation() -> bool:
	var bounds := tree.rect(panel)
	if not Rect2i(0, 0, Layout.SCREEN_W, Layout.SCREEN_H).encloses(bounds) \
			or not tree.visible(panel) or tree.node(panel).state.blocks != 1:
		return false
	for id in buttons:
		if not tree.interactive(id) or not bounds.encloses(tree.rect(id)) or tree.node(id).state.blocks != 3:
			return false
	return not tree.rect("ExitYes").intersects(tree.rect("ExitNo"))


func usable_confirmation(load_surface: Callable) -> bool:
	for id in [panel] + buttons.keys():
		var state: Dictionary = tree.node(id).state
		var art: UrgalSurface = load_surface.call(state.asset)
		var size := tree.rect(id).size
		if art == null or not art.is_valid() or art.image.get_size() != Vector2i(size.x, size.y * state.blocks):
			return false
		if not art.image.get_region(Rect2i(Vector2i.ZERO, size)).get_used_rect().has_area():
			return false
	return true


func set_music(visible: bool) -> void:
	if buttons.values().has("music"):
		tree.set_state(buttons.find_key("music"), {"visible": visible})


func actions() -> PackedStringArray:
	var result := PackedStringArray()
	for id in buttons:
		if tree.interactive(id):
			result.append(buttons[id])
	return result


func pick(pos: Vector2i) -> String:
	return buttons.get(tree.hit_test(pos), "")


func _blend_panel(art: Image, src: Rect2i, pos: Vector2i) -> void:
	if _draw_destination != null:
		_alpha_blit.call(art, src, pos, _draw_destination)


func draw(dst: UrgalSurface, load_surface: Callable, hover: String, pressed: String) -> bool:
	if panel == "TitleMenu":
		if not tree.visible(panel):
			return false
		var bg: UrgalSurface = load_surface.call(tree.node(panel).state.asset)
		if bg == null or not bg.is_valid():
			return false
		var bounds := tree.rect(panel)
		var drawn := Rect2i(bounds.position, bounds.size.min(bg.image.get_size()))
		if not drawn.intersects(Rect2i(Vector2i.ZERO, dst.image.get_size())):
			return false
		dst.blit_rect(bg, Rect2i(Vector2i.ZERO, drawn.size), bounds.position)
	# A single panel draw is synchronous. Clip every alpha layer into the
	# same target as the background, including offscreen supervisor pages.
	_draw_destination = dst.image
	if panel != "TitleMenu":
		tree.paint_node(panel, dst, load_surface)
	for id in buttons:
		var action: String = buttons[id]
		tree.set_state(id, {"hovered": action == hover or action == pressed, "pressed": action == pressed})
		tree.paint_node(id, dst, load_surface)
	_draw_destination = null
	return true


# No-EXE installations use the same runtime, with a synthetic form instead
# of a parallel renderer/hit-test implementation.
static func fallback(phase: String) -> Dictionary:
	var spec: Array = PHASES[phase]
	var entries := Layout.TITLE_BUTTONS
	var origin := Vector2i.ZERO
	var asset := Layout.TITLE_BG
	var size := Vector2i(Layout.SCREEN_W, Layout.SCREEN_H)
	if phase == "side":
		entries = Layout.SIDE_BUTTONS
		origin = Layout.SIDE_FRAME_POS
		asset = Layout.SIDE_FRAME_RES
		size = Vector2i(188, 108)
	elif phase != "":
		entries = Layout.EXIT_BUTTONS
		origin = Layout.EXIT_FRAME_POS
		asset = Layout.EXIT_FRAME_RES
		size = Vector2i(208, 108)
	var children := [
		{"class": "THyRGBPanel", "name": spec[0]},
		{"class": "THyRGBPanel", "name": spec[1], "props": {"Parent": spec[0],
			"OffsetX": origin.x, "OffsetY": origin.y, "SizeX": size.x, "SizeY": size.y,
			"Text": asset.get_file() + ".png", "AutoSize": phase == "side" or phase == "exit"}},
	]
	for entry in entries:
		var file := String(entry.res).get_file()
		var enter := "BtnMouseEnter" if phase == "" else ("SideBtnMouseEnter" if phase == "side" else "")
		children.append({"class": "THyRGBBtn", "name": file, "props": {
			"Parent": spec[1], "OnClick": spec[2].find_key(entry.id), "OnMouseEnter": enter,
			"Text": file + ".png",
			"OffsetX": entry.x - origin.x, "OffsetY": entry.y - origin.y, "SizeX": 46, "SizeY": 22,
			"AutoSize": phase != "map", "NumBlock": entry.blocks, "PatFocus": 1, "PatDown": 1}})
	return {"children": children}
