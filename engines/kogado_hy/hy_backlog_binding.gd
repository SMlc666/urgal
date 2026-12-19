extends RefCounted

## TSubWinUnit switches NovelWin between presentation and history modes.
## NovelText is a panel with custom history drawing, not THyRGBText.
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const ACTIONS := {
	"BacklogUpClick": "up", "BacklogDownClick": "down",
	"BacklogBarMouseDown": "bar", "NovelWinMouseDown": "close",
}
var tree := ComponentTree.new()
var uses_authored_form := false


func set_form(form: Dictionary) -> void:
	tree = ComponentTree.new()
	uses_authored_form = form.get("class") == "TSubWinUnit" and tree.build(form, "NovelWin", "SR/") \
		and tree.node("NovelText").get("class") == "THyRGBPanel" and tree.node("BacklogPos").get("parent") == "BacklogBar"
	if not uses_authored_form:
		tree = ComponentTree.new()
		return
	# Backlog widgets are hidden at design time, shown only in history mode.
	for id in ["BacklogUp", "BacklogDown", "BacklogBar"]:
		tree.set_state(id, {"visible": true})
	tree.set_state("NovelWait", {"visible": false})


func _action(id: String) -> String:
	var click := tree.event_name(id, "OnClick")
	return ACTIONS.get(tree.event_name(id, "OnMouseDown") if click.is_empty() else click, "")


func hit_test(pos: Vector2i) -> String:
	return _action(tree.hit_test(pos))


func press(pos: Vector2i) -> String:
	var id := tree.press(pos)
	var action := _action(id)
	if not id.is_empty() and action in ["", "close"]:
		cancel_press()
	return action


func release(pos: Vector2i) -> String:
	return _action(tree.release(pos))


func cancel_press() -> void:
	tree.cancel_press()


func has_capture() -> bool:
	return not tree.capture.is_empty()


func captured_scroll() -> bool:
	return tree.event_name(tree.capture, "OnMouseMove") == "BacklogBarMouseMove"


func _travel() -> int:
	return maxi(1, tree.rect("BacklogBar").size.y - tree.rect("BacklogPos").size.y)


func scroll_at_y(y: int, max_scroll: int) -> int:
	# 432420/432464: local y times limit / 322; unlike Save, no centering.
	var local := y - tree.rect("BacklogBar").position.y
	return int(clampi(local, 0, _travel()) * maxi(0, max_scroll) / _travel())


func paint(dst: UrgalSurface, load_surface: Callable, scroll: int, max_scroll: int) -> void:
	if not uses_authored_form:
		return
	# 4321A0 clamps, then truncates. Authored thumb is a child of the bar.
	var thumb: Rect2i = tree.node("BacklogPos").local
	thumb.position.y = int(clampi(scroll, 0, max_scroll) * _travel() / maxi(1, max_scroll))
	tree.set_rect("BacklogPos", thumb)
	tree.paint(dst, load_surface)
