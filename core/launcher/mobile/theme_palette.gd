class_name UrgalMobileTheme
extends RefCounted

## Shared paper-inspired light and dark night-reading palettes and control
## styling helpers for the Urgal mobile launcher.

const LIGHT := {
	"bg": Color("#f7f5ed"),
	"card": Color("#efece0"),
	"card_border": Color("#d8d4c4"),
	"ink": Color("#133d39"),
	"soft": Color("#496760"),
	"primary_bg": Color("#133d39"),
	"primary_hover": Color("#285a53"),
	"primary_text": Color("#f7f5ed"),
	"secondary_bg": Color("#e3ece4"),
	"secondary_hover": Color("#d4e5dc"),
	"disabled_bg": Color("#d9dfd9"),
	"focus": Color("#b35525"),
	"invalid": Color("#9a3921"),
	"badge_ok_bg": Color("#d7eadc"),
	"badge_ok_fg": Color("#13503b"),
	"badge_warn_bg": Color("#f3dcd4"),
	"badge_warn_fg": Color("#9a3921"),
	"badge_new_bg": Color("#e3ece4"),
	"badge_new_fg": Color("#285a53"),
	"toast_bg": Color("#133d39"),
	"toast_fg": Color("#f7f5ed"),
}

const DARK := {
	"bg": Color("#0f1d1b"),
	"card": Color("#172a27"),
	"card_border": Color("#26423d"),
	"ink": Color("#ebe6d8"),
	"soft": Color("#9eb5ae"),
	"primary_bg": Color("#2e6f63"),
	"primary_hover": Color("#3b8779"),
	"primary_text": Color("#f7f5ed"),
	"secondary_bg": Color("#1f3733"),
	"secondary_hover": Color("#294944"),
	"disabled_bg": Color("#1d2b29"),
	"focus": Color("#e08652"),
	"invalid": Color("#ef8b75"),
	"badge_ok_bg": Color("#1c3e35"),
	"badge_ok_fg": Color("#8cd9bc"),
	"badge_warn_bg": Color("#44231d"),
	"badge_warn_fg": Color("#f3a695"),
	"badge_new_bg": Color("#1f3733"),
	"badge_new_fg": Color("#b2d1c8"),
	"toast_bg": Color("#26423d"),
	"toast_fg": Color("#ebe6d8"),
}


static func resolve_dark(theme_mode: String) -> bool:
	if theme_mode == "dark":
		return true
	if theme_mode == "system":
		return DisplayServer.is_dark_mode()
	return false


static func palette(dark: bool) -> Dictionary:
	return DARK if dark else LIGHT


static func scale_px(base_px: int, large: bool) -> int:
	return roundi(float(base_px) * (1.25 if large else 1.0))


static func style_button(button: Button, primary: bool, pal: Dictionary, radius := 18) -> void:
	button.add_theme_color_override("font_focus_color", pal["primary_text"] if primary else pal["ink"])
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = pal["focus"]
	focus.set_border_width_all(3)
	focus.set_corner_radius_all(radius)
	button.add_theme_stylebox_override("focus", focus)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(radius)
		box.content_margin_left = 14
		box.content_margin_right = 14
		box.content_margin_top = 8
		box.content_margin_bottom = 8
		if state == "disabled":
			box.bg_color = pal["disabled_bg"]
		elif state == "pressed" or state == "hover":
			box.bg_color = pal["primary_hover"] if primary else pal["secondary_hover"]
		else:
			box.bg_color = pal["primary_bg"] if primary else pal["secondary_bg"]
		button.add_theme_stylebox_override(state, box)
		var key: String = "font_color" if state == "normal" else "font_%s_color" % state
		var fg: Color = pal["primary_text"] if primary and state != "disabled" else pal["ink"]
		if state == "disabled":
			fg = pal["soft"]
		button.add_theme_color_override(key, fg)


static func style_flat_button(button: Button, pal: Dictionary) -> void:
	button.flat = true
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = pal["focus"]
	focus.set_border_width_all(2)
	focus.set_corner_radius_all(12)
	button.add_theme_stylebox_override("focus", focus)
	for key: String in ["font_color", "font_focus_color", "font_pressed_color", "font_hover_color"]:
		button.add_theme_color_override(key, pal["ink"])
	button.add_theme_color_override("font_disabled_color", pal["soft"])


static func style_card(panel: PanelContainer, pal: Dictionary, radius := 18, padding := 14, highlighted := false) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = pal["card"]
	box.border_color = pal["primary_bg"] if highlighted else pal["card_border"]
	box.set_border_width_all(2 if highlighted else 1)
	box.set_corner_radius_all(radius)
	box.content_margin_left = padding
	box.content_margin_right = padding
	box.content_margin_top = padding
	box.content_margin_bottom = padding
	panel.add_theme_stylebox_override("panel", box)


static func style_badge(panel: PanelContainer, label: Label, kind: String, pal: Dictionary) -> void:
	var bg_key := "badge_new_bg"
	var fg_key := "badge_new_fg"
	if kind == "ok":
		bg_key = "badge_ok_bg"
		fg_key = "badge_ok_fg"
	elif kind == "warn":
		bg_key = "badge_warn_bg"
		fg_key = "badge_warn_fg"
	var box := StyleBoxFlat.new()
	box.bg_color = pal[bg_key]
	box.set_corner_radius_all(10)
	box.content_margin_left = 10
	box.content_margin_right = 10
	box.content_margin_top = 4
	box.content_margin_bottom = 4
	panel.add_theme_stylebox_override("panel", box)
	label.add_theme_color_override("font_color", pal[fg_key])
