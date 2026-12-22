extends RefCounted

const PointerSession := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const PhasePairs := preload("res://tools/runtime_compare/drivers/hy_start_phase_witness.gd").PhasePairs


# Generated fixtures may read the private owned timing only after their
# known player and disposable game/save root have retired.
static func observe(session: PointerSession, ticket: RefCounted, temp: DirAccess) -> Callable:
	if temp == null or not session._same_session():
		return Callable()
	var folder := temp.get_current_dir()
	var host := session._host
	var player := session._player
	if (not folder.get_file().begins_with("urgal-hy-start-phase-")
			or session._engine.game_dir != folder.path_join("game") or host.save_root != folder.path_join("saves")):
		return Callable()
	session._acceptance_timing = true
	session._start_phase_timing = true
	var settled := await session.submit(ticket, "start")
	var report: Dictionary = settled.get("start_phases", {})
	if settled.get("kind") != "action" or settled.get("accepted") != "start" or report.get("status") != "observed":
		return Callable()
	report["release_to_settled_us"] = settled.acceptance_duration_us
	var sealed: Array[Dictionary] = [report]
	var host_ref: WeakRef = weakref(host)
	var player_ref: WeakRef = weakref(player)
	return func() -> Dictionary:
		var live_host := host_ref.get_ref() as UrgalLauncher
		if (sealed.is_empty() or live_host == null or live_host.active_player != null or live_host.active_engine != null
				or player_ref.get_ref() != null or DirAccess.dir_exists_absolute(folder) or FileAccess.file_exists(folder)):
			return {}
		return sealed.pop_back()
