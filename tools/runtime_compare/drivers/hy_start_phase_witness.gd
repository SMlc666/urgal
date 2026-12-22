extends RefCounted

const TitleEntry := preload("res://engines/kogado_hy/hy_title_entry.gd")


class PhasePairs:
	var frame := -1
	var stamp := -1
	var phase := "unknown"
	var wall_us := {}
	var largest_gap_us := 0
	var skipped_pairs := 0
	var valid := true

	func sample(next_frame: int, next_stamp: int, next_phase: String) -> void:
		if next_frame <= frame or next_stamp < stamp:
			valid = false
			return
		if frame >= 0:
			var width := next_stamp - stamp
			largest_gap_us = maxi(largest_gap_us, width)
			if next_frame != frame + 1:
				skipped_pairs += 1
			elif phase == next_phase and phase != "unknown":
				wall_us[phase] = int(wall_us.get(phase, 0)) + width
		frame = next_frame
		stamp = next_stamp
		phase = next_phase


static func _phase(player: KogadoHyMainPlayer, vm: SR01ScriptVM) -> String:
	if player.get_tree().paused or not player.is_processing():
		return "unknown"
	if player.app_state == player.AppState.TITLE_ENTRY:
		match player._entry._phase:
			TitleEntry.Phase.ARRIVING: return "wait_arrive"
			TitleEntry.Phase.PREPARING: return "wait_prepare"
			TitleEntry.Phase.DEPARTING: return "wait_depart"
	if player.app_state == player.AppState.OPENING:
		return "opening_media"
	if player.app_state != player.AppState.AVG:
		return "unknown"
	if vm.waiting_stage:
		return "stage_transition" if (player.surface_renderer.is_transition_active()
			or player.surface_renderer.stage_actors.motion_active()) else "unknown"
	match vm.pause_phase:
		SR01ScriptVM.Pause.TIMER: return "script_timer"
		SR01ScriptVM.Pause.NOVEL_IN, SR01ScriptVM.Pause.NOVEL_OUT, SR01ScriptVM.Pause.MODE_SWITCH: return "panel_transition"
		SR01ScriptVM.Pause.RELEASED, SR01ScriptVM.Pause.MODE_SWITCH_RELEASED: return "unknown"
	return "text_reveal" if vm.revealing_text else "unknown"


const PHASES := ["opening_media", "panel_transition", "script_timer", "stage_transition",
	"text_reveal", "wait_arrive", "wait_depart", "wait_prepare"]
var pairs := PhasePairs.new()
var mark := {"release": -1, "dispatch": -1, "first_non_title": -1, "first_avg": -1,
	"prep_begin": -1, "prep_end": -1, "valid": true}
var _forms: RefCounted
var _entry: RefCounted
var _tree: SceneTree
var _dispatch: Callable
var _frame: Callable
var _prep: Callable


func attach(player: KogadoHyMainPlayer, vm: SR01ScriptVM, same: Callable) -> void:
	_forms = player._forms
	_entry = player._entry
	_tree = player.get_tree()
	_dispatch = func(action: String, accepted: bool) -> void:
		if not same.call() or action != "start" or not accepted or mark.release < 0 or mark.dispatch >= 0:
			mark.valid = false
			return
		mark.dispatch = Time.get_ticks_usec()
	_frame = func() -> void:
		if same.call() and mark.release >= 0:
			pairs.sample(Engine.get_process_frames(), Time.get_ticks_usec(), _phase(player, vm))
	_prep = func(begin_us: int, end_us: int) -> void:
		if not same.call() or mark.release < 0 or mark.prep_begin >= 0:
			mark.valid = false
			return
		mark.prep_begin = begin_us
		mark.prep_end = end_us
	_forms.title_pointer_dispatched.connect(_dispatch)
	_tree.process_frame.connect(_frame)
	_entry.wait_preparation_spanned.connect(_prep)


func released(release_us: int) -> void:
	if mark.release >= 0 or release_us < 0:
		mark.valid = false
	else:
		mark.release = release_us


func submitted(stamp: int, scene: int) -> void:
	if mark.release < 0 or stamp < mark.release:
		return
	if scene != KogadoHyMainPlayer.AppState.TITLE and mark.first_non_title < 0:
		mark.first_non_title = stamp
	if scene == KogadoHyMainPlayer.AppState.AVG and mark.first_avg < 0:
		mark.first_avg = stamp


func detach() -> void:
	if is_instance_valid(_forms) and _forms.title_pointer_dispatched.is_connected(_dispatch):
		_forms.title_pointer_dispatched.disconnect(_dispatch)
	if is_instance_valid(_tree) and _tree.process_frame.is_connected(_frame):
		_tree.process_frame.disconnect(_frame)
	if is_instance_valid(_entry) and _entry.wait_preparation_spanned.is_connected(_prep):
		_entry.wait_preparation_spanned.disconnect(_prep)
	_dispatch = Callable()
	_frame = Callable()
	_prep = Callable()
	_forms = null
	_entry = null
	_tree = null


# Reuse the exact owned acceptance and strict settled timestamps. A delivered
# callback pair is wall time, not CPU usage or GPU/screen frame cadence.
func snapshot(ready_us: int) -> Dictionary:
	var unavailable := {"status": "unobserved"}
	if (not mark.valid or not pairs.valid or mark.release < 0
			or not (mark.release <= mark.dispatch and mark.dispatch <= ready_us)
			or not (mark.release <= mark.first_non_title and mark.first_non_title <= mark.first_avg and mark.first_avg <= ready_us)
			or pairs.stamp > ready_us):
		return unavailable
	var total := ready_us - int(mark.release)
	var paired := 0
	var walls := {}
	for phase: String in PHASES:
		var width := int(pairs.wall_us.get(phase, 0))
		walls[phase] = width
		paired += width
	if total <= 0 or paired > total or pairs.largest_gap_us > total or pairs.skipped_pairs > 1_000_000:
		return unavailable
	var preparation: Variant = null
	if mark.prep_begin >= 0:
		if not (mark.release <= mark.prep_begin and mark.prep_begin <= mark.prep_end and mark.prep_end <= ready_us):
			return unavailable
		preparation = {"begin_us": int(mark.prep_begin) - int(mark.release),
			"end_us": int(mark.prep_end) - int(mark.release)}
	return {"status": "observed", "dispatch_us": int(mark.dispatch) - int(mark.release),
		"first_non_title_cpu_us": int(mark.first_non_title) - int(mark.release),
		"first_avg_cpu_us": int(mark.first_avg) - int(mark.release),
		"same_phase_wall_us": walls, "unattributed_wall_us": total - paired,
		"max_callback_gap_us": pairs.largest_gap_us, "skipped_process_pairs": pairs.skipped_pairs,
		"preparation": preparation}
