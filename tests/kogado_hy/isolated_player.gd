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


## Advance only the measured scr0001 intro. Check both sides of each timer;
## no VM field is mutated and a direct jump to the letter must fail.
static func advance_a01_intro(player: KogadoHyMainPlayer) -> bool:
	var vm := player.engine.vm
	for barrier in [[0x40, 2360, 5000], [0x56, 1585, 3000]]:
		if vm.script_id != 1 or vm.pc != barrier[0] or vm.active_bg != barrier[1] \
				or vm.wait_timer_ms != barrier[2] or not vm.dialogue_log.is_empty() or vm.novel_mode:
			return false
		player._process((float(barrier[2]) - 1.0) / 1000.0)
		if vm.wait_timer_ms != 1 or vm.pc != barrier[0] or not vm.dialogue_log.is_empty():
			return false
		player._process(0.001)
	return vm.pc == 0x84 and vm.revealing_text and vm.novel_mode and vm.dialogue_log.size() == 1
