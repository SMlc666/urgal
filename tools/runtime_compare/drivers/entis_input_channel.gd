extends SceneTree
## Opt-in multi-action channel for an owned Entis Godot launch, not the stock executable.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const OWNED_INPUT := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const WIRE := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const PREFIX := "ENTIS_INPUT_CHANNEL_V1 "
const CODES := {"C": "config", "L": "continue", "K": "cancel_request"}


func _initialize() -> void:
	call_deferred("_run")


# Classify the currently observed input owner, not a scripted destination.
# Frame identities stay in the leased session; depth is the number of
# attached native modal scopes, not proof of identical form contents.
static func _state(state: Dictionary, session: OWNED_INPUT) -> Dictionary:
	if state.get("scene") == "title":
		return {"scene": "title", "modal_depth": 0}
	if state.get("scene") == "story_wait" and session._story_enabled:
		return {"scene": "story_wait", "modal_depth": 0}
	if state.get("scene") != "front_modal":
		return {}
	var depth := session._vm.native_modal_frames(false).size()
	return {"scene": "front_modal", "modal_depth": depth} if depth in range(1, 65) else {}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var options := args.slice(3)
	var extended := options == PackedStringArray(["--owned-story-successor", WIRE.EXTENDED_CONTINUATION_FLAG])
	var timing := options == PackedStringArray([WIRE.ACCEPTANCE_TIMING_FLAG])
	var story := extended or options == PackedStringArray(["--owned-story-successor"])
	if args.size() < 3 or (not options.is_empty() and not timing and not story) \
			or args[0] != "--entis-input-channel-v1" or not WIRE.is_nonce(args[1]) \
			or not args[2].is_absolute_path() or not DirAccess.dir_exists_absolute(args[2]) \
			or not ClassDB.class_exists("YzkCodec"):
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-entis-input-saves")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	root.size = Vector2i(1280, 800)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	root.add_child(launcher)
	var action_limit := WIRE.EXTENDED_CONTINUATION_ACTIONS if extended else WIRE.CONTINUATION_ACTIONS
	var step := -1
	var catalog_reason := ""
	if launcher.boot_game_dir(args[2]).ok and launcher.active_patches.is_empty():
		var session := OWNED_INPUT.new(launcher, timing, story)
		var codes := CODES.merged({"N": "new_game", "A": "advance"}) if story else CODES
		var deadline := Time.get_ticks_msec() + 45_000
		while Time.get_ticks_msec() < deadline and session._same_session():
			await process_frame
			var view := session.observe()
			if not view.is_empty() and view.state.scene == "title" and not view.candidates.is_empty():
				step = await WIRE.serve(session, args[1], PREFIX, codes, _state.bind(session),
					Callable(), Callable(), PackedStringArray(), action_limit, {}, timing)
				break
		if story:
			catalog_reason = session.catalog_reason
		session.detach_story()
	launcher.stop_game()
	var clean := launcher.active_player == null and launcher.active_engine == null
	launcher.free()
	temp = null
	WIRE.finish(self, PREFIX, args[1], step, clean and not DirAccess.dir_exists_absolute(folder), catalog_reason)
