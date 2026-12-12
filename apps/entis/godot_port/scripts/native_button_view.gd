extends RefCounted
## A projected button's input eligibility and its authored frame are independent.
## Godot's disabled flag is only a delivery gate; select its art explicitly.

const Host = preload("res://scripts/csx_host.gd")


static func _fallback(preferred: Texture2D, fallback: Texture2D) -> Texture2D:
	return preferred if preferred != null else fallback


static func apply(view: TextureButton, sprite: Host.HostSprite, input_allowed: bool, pointer_input: bool) -> void:
	var checked := sprite.is_button_checked()
	var normal := _fallback(sprite.btn_normal_tex, sprite.texture)
	var focus := _fallback(sprite.btn_focus_tex, normal)
	var pushed := _fallback(sprite.btn_pushed_tex, focus)
	var pushed_focus := _fallback(sprite.button_extra_textures.get("pushed_focus"), pushed)
	var active := _fallback(sprite.button_extra_textures.get("active_pushed"), pushed_focus)
	var authored_disabled := not sprite.is_enabled or sprite.btn_state == "disabled"
	var disabled_art := _fallback(sprite.button_extra_textures.get("push_disabled"), pushed) if checked else _fallback(sprite.btn_disabled_tex, normal)
	var base := pushed if checked else normal
	var hover := pushed_focus if checked else focus
	var eligible := input_allowed and not authored_disabled and sprite.transparency < 256
	var has_focus := (sprite.has_window_focus and not pointer_input) or sprite.btn_state == "focus"
	view.texture_normal = hover if eligible and has_focus else base
	view.texture_hover = hover
	view.texture_pressed = active
	view.texture_disabled = disabled_art if authored_disabled else base
	view.disabled = not eligible
	view.mouse_filter = Control.MOUSE_FILTER_STOP if eligible else Control.MOUSE_FILTER_IGNORE
	view.focus_mode = Control.FOCUS_ALL if eligible else Control.FOCUS_NONE
