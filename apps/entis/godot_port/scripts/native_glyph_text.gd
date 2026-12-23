extends Control
## Child of the retained label: draws the shared authored layout without
## letting RichTextLabel reshape it. The parent label still owns the authored
## node's visibility, position, and theme state.

const Style = preload("res://scripts/native_text_style.gd")
const MessageRun = preload("res://scripts/native_message_run.gd")
var _key: Array = []
var _layout: Dictionary = {}
var _foreground := Color.WHITE
var _shadow := Color.TRANSPARENT
var _shadow_offset := Vector2.ZERO
var _border := false
var _count := -1
var _reveal := Vector3.ZERO

static func bind(label: RichTextLabel, content: String, authored: Dictionary, bordering: bool,
		count: int = -1, reveal: Vector3 = Vector3.ZERO, message: bool = false, run: MessageRun = null, paint := -1) -> void:
	var view := label.get_node_or_null("AuthoredGlyphs") as Control
	if view == null and content.is_empty():
		return
	if view == null:
		view = load("res://scripts/native_glyph_text.gd").new()
		view.name = "AuthoredGlyphs"
		view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_child(view)
		label.clip_contents = true
	var extent := Vector2i(label.size)
	var prepared := run.take(view, content, extent.x, authored, paint) if run != null and message else {}
	view.publish(content, authored, bordering, count, reveal, extent, message, prepared)
	label.self_modulate.a = 0.0  # Descendant CanvasItems are not self-modulated.


func publish(content: String, authored: Dictionary, bordering: bool, count: int,
		reveal: Vector3, extent: Vector2i, message: bool, prepared := {}) -> void:
	var revision := Style.revision()
	var key := [content, authored, extent, message, revision]
	var changed := _key != key
	if changed:
		_key = [content, authored.duplicate(true), extent, message, revision]
		size = Vector2(extent)
		_layout = prepared if not prepared.is_empty() else Style.layout_run(content, extent.x, authored, message)
		_foreground = Style._color(authored.get("text", {}))
		var shadow: Dictionary = authored.get("shadow", {})
		_shadow = Style._color(shadow) if not shadow.is_empty() else Color.TRANSPARENT
		_shadow_offset = Vector2(float(shadow.get("x", 0)), float(shadow.get("y", 0))).clamp(Vector2(-2048, -2048), Vector2(2048, 2048))
	# Between characters the Host clock may still advance after every
	# visible glyph has reached full opacity. The newest admitted index
	# has the least progress, so its saturated fade makes older ones equal.
	# Only the draw state is canonicalized; the Host retains its full clock.
	var paint_reveal := reveal
	if count == 0 or reveal.z <= 0.0 or (count > 0 and reveal.is_finite() and reveal.y >= 0.0
			and reveal.x - float(count - 1) * reveal.y >= reveal.z):
		paint_reveal = Vector3.ZERO
	if changed or _border != bordering or count != _count or paint_reveal != _reveal:
		_border = bordering
		_count = count
		_reveal = paint_reveal
		queue_redraw()


func _draw() -> void:
	if not _layout.get("ok", false) or _count == 0:
		return
	var server := TextServerManager.get_primary_interface()
	for entry: Dictionary in _layout.placements:
		if entry.at.y > size.y + 256:
			break
		if _count >= 0 and entry.index >= _count:
			continue
		var glyph: Dictionary = entry.glyph
		var rid: RID = glyph.get("font_rid", RID())
		if not rid.is_valid():
			continue
		var p := Vector2(entry.at) + Vector2(glyph.offset)
		var fade := clampf((_reveal.x - float(entry.index) * _reveal.y) / _reveal.z, 0.0, 1.0) if _reveal.z > 0.0 else 1.0
		if fade <= 0.0:
			continue
		var fg := _foreground
		var shadow := _shadow
		fg.a *= fade
		shadow.a *= fade
		if shadow.a > 0.0:
			server.font_draw_glyph(rid, get_canvas_item(), glyph.font_size, p + _shadow_offset, glyph.index, shadow)
			if _border:
				server.font_draw_glyph_outline(rid, get_canvas_item(), glyph.font_size, 2, p, glyph.index, shadow)
		server.font_draw_glyph(rid, get_canvas_item(), glyph.font_size, p, glyph.index, fg)
