extends RefCounted

## Test-only. Configure before adding the node: _ready can boot from KOGADO_SR_DIR.
static func attach(root: Window, player: KogadoHyMainPlayer) -> bool:
	var profile := DirAccess.create_temp("urgal-hy-test")
	if profile == null:
		push_error("Cannot create an isolated Hy test profile")
		return false
	# Keep the auto-deleting directory alive for precisely this player's lifetime.
	player.set_meta("_test_profile", profile)
	player._ensure_initialized()
	player.saves.configure("symphonic_rain", profile.get_current_dir())
	root.add_child(player)
	return true
