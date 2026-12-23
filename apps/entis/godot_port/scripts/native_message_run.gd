extends RefCounted
## One message's decoded source and optional caret-to-renderer handoff.
## Never keep a second layout after the existing visible renderer takes it.
const Style = preload("res://scripts/native_text_style.gd")
const Layout = preload("res://scripts/native_text_layout.gd")

var _source := ""
var _decoded := {"content": ""}
var _renderer: WeakRef
var _prepared: Array = []


func decode(source: String) -> Dictionary:
	if _source != source:
		_source = source
		_decoded = Style.decode_message(source)
		discard()
	return _decoded


func discard() -> void:
	_prepared = []


static func _live(renderer: Control) -> bool:
	if renderer == null or not renderer.is_visible_in_tree() or renderer.self_modulate.a <= 0.0:
		return false
	var item: CanvasItem = renderer
	for _depth in range(64):
		if item.modulate.a <= 0.0 or item.is_queued_for_deletion():
			return false
		item = item.get_parent() as CanvasItem
		if item == null:
			return true
	return false


static func measure(content: String, width: int, style: Dictionary, run: RefCounted, paint: int) -> Vector2i:
	var layout := Style.layout_run(content, width, style, true)
	if run != null:
		run.discard()
		var renderer: Control = run._renderer.get_ref() if run._renderer != null else null
		if not content.is_empty() and layout.get("ok", false) and _live(renderer):
			var fonts := [Style.revision(), Layout.host_fallback, layout.font, layout.fallback_font]
			run._prepared = [Engine.get_process_frames(), paint, content, width, style.duplicate(true), fonts, layout]
	return layout.get("caret", Vector2i.ZERO)


func take(renderer: Control, content: String, width: int, style: Dictionary, paint: int) -> Dictionary:
	var original: Object = _renderer.get_ref() if _renderer != null else null
	if original != renderer:
		_renderer = weakref(renderer)
		discard()
		return {}
	if _prepared.is_empty():
		return {}
	var pending := _prepared
	discard()
	if pending[0] != Engine.get_process_frames() or pending[1] != paint or pending[2] != content \
			or pending[3] != width or pending[4] != style or not _live(renderer):
		return {}
	var fonts := Style.layout_fonts(style)
	return pending[6] if pending[5] == [Style.revision(), Layout.host_fallback, fonts[0], fonts[1]] else {}
