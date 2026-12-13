extends RefCounted

## Use the active row's painted geometry even for disabled controls.
static func menu(player: KogadoHyMainPlayer, action: String) -> Vector2i:
	for row in player.system_ui_renderer.menu_win.get_paint_rows():
		if row.id == action:
			return row.rect.get_center()
	push_error("Missing MenuWin control: " + action)
	return -Vector2i.ONE


static func save_button(player: KogadoHyMainPlayer, action: String = "action") -> Vector2:
	var save := player.system_ui_renderer.save_layout
	return Vector2(save.button(action, player.app_state == player.AppState.SAVE_MENU).rect.get_center())


static func slot(player: KogadoHyMainPlayer, row: int) -> Vector2:
	return Vector2(player.system_ui_renderer.save_layout.tree.rect("SaveData%d" % (row + 1)).get_center())
