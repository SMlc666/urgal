extends "res://tests/native_save_slot_layout_smoke.gd"
## Real authored NormalSave with a unique dialogue color witness. A cached
## background or an opaque-but-empty capture cannot produce these glyph pixels.

var witness_applied := false

func _verify_card_hover(card: Host.HostSprite) -> String:
	var failure := await super._verify_card_hover(card)
	if not failure.is_empty() or witness_applied or card.parent_sprite.fields.get("form_page_id") != "ID_PAGE_SAVE":
		return failure
	var window := _active_window()
	var text := _find_live_dialogue(window.root_sprites) if window != null else null
	if text == null:
		return "could not find the original authored dialogue to tag"
	var style := text.message_style.duplicate(true)
	var glyph_style: Dictionary = style.get("text", {})
	glyph_style["color"] = "00FF00FFH"
	glyph_style["transparency"] = "0"
	style["text"] = glyph_style
	text.message_style = style
	text.flush_message()
	witness_applied = true
	return ""


func _find_live_dialogue(sprites: Array) -> Host.HostSprite:
	for spr: Host.HostSprite in sprites:
		if not spr.is_visible or spr.transparency >= 256:
			continue
		if spr.is_message_sprite and spr.message_style.get("id") == "ID_FONT_MESSAGE" and not spr.display_text().is_empty():
			return spr
		var nested := _find_live_dialogue(spr.children)
		if nested != null:
			return nested
	return null


func _exercise(game: String) -> String:
	var error := await super._exercise(game)
	if not error.is_empty():
		return error
	var result: Dictionary = player.host.load_thumbnail_image("Save001.dat")
	var thumb := result.get("image") as Image
	if not bool(result.get("ok", false)) or thumb == null or thumb.get_size() != Vector2i(120, 90):
		return "authored Save.ThumbnailImage did not write a 120×90 picture"
	var alphas := [thumb.get_pixel(8, 8).a, thumb.get_pixel(60, 45).a, thumb.get_pixel(110, 80).a]
	for alpha: float in alphas:
		if alpha < 0.95:
			return "authored save reads the visible Window, not an empty bitmap"
	var glyph_pixels := 0
	for y in range(55, thumb.get_height()):
		for x in range(thumb.get_width()):
			var pixel := thumb.get_pixel(x, y)
			if pixel.r > pixel.g + 0.15 and pixel.b > pixel.g + 0.15:
				glyph_pixels += 1
	if not witness_applied or glyph_pixels < 8:
		return "saved Window thumbnail lost the authored dialogue glyph witness (%d pixels)" % glyph_pixels
	print("PASS original numbered save: 120×90 Window includes %d authored dialogue witness pixels" % glyph_pixels)
	return ""
