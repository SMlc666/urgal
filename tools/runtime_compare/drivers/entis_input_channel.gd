extends SceneTree
## Opt-in multi-action channel for an owned Entis Godot launch, not the stock executable.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const OWNED_INPUT := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const NAMED_INPUT := preload("res://tools/runtime_compare/drivers/entis_owned_named_modal_session.gd")
const WIRE := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const LocalChoices := preload("res://tools/runtime_compare/drivers/entis_local_choices.gd")
const PREFIX := "ENTIS_INPUT_CHANNEL_V1 "
const CODES := {"C": "config", "L": "continue", "K": "cancel_request"}


func _initialize() -> void:
	call_deferred("_run")


# Classify the currently observed input owner, not a scripted destination.
# Frame identities stay in the leased session; depth is the number of
# attached native modal scopes, not proof of identical form contents.
static func _named_state(state: Dictionary, session: OWNED_INPUT) -> Dictionary:
	# The independent named profile binds actual relative modal depth to
	# its same observed title lineage and owned successor. The generic
	# frame count remains appropriate for other, non-title-relative paths.
	var ready: Dictionary
	if state.get("scene") == "front_modal":
		var depth: Variant = state.get("modal_depth")
		if not depth is int or depth not in range(1, 65):
			return {}
		ready = {"scene": "front_modal", "modal_depth": depth}
	else:
		ready = _state(state, session)
	if ready.is_empty() or not state.has("modal_kind"):
		return {}
	ready["modal_kind"] = state.modal_kind
	if session._glyph_domain and ready.scene == "story_wait":
		if state.get("glyph_presence") not in ["present", "absent", "unverified"]:
			return {}
		ready["glyph_presence"] = state.glyph_presence
	return ready


static func _state(state: Dictionary, session: OWNED_INPUT) -> Dictionary:
	if state.get("scene") == "title":
		return {"scene": "title", "modal_depth": 0}
	if state.get("scene") == "story_wait" and session._story_enabled:
		return {"scene": "story_wait", "modal_depth": 0}
	if state.get("scene") != "front_modal":
		return {}
	var depth := session._vm.native_modal_frames(false).size()
	return {"scene": "front_modal", "modal_depth": depth} if depth in range(1, 65) else {}


static func _menu_state(state: Dictionary, session: OWNED_INPUT) -> Dictionary:
	if state.get("scene") == "story_config":
		var depth := session._vm.native_modal_frames(false).size()
		return {"scene": "story_config", "modal_depth": depth} if depth in range(1, 65) else {}
	return _state(state, session)


static func _bgm_state(state: Dictionary, session: OWNED_INPUT) -> Dictionary:
	var plain := _menu_state(state, session)
	return plain.merged({"bgm_step": state.get("bgm_step", -1)}) if not plain.is_empty() else {}


static func _local_state(state: Dictionary, session: OWNED_INPUT) -> Dictionary:
	var scene: String = state.get("scene", "")
	if scene in ["choice_menu", "choice_unverified", "choice_branch"]:
		var depth := session._vm.native_modal_frames(false).size()
		return {"scene": scene, "modal_depth": depth, "site": state.get("site", "none")} if depth <= 64 else {}
	var plain := _state(state, session)
	return plain.merged({"site": "none"}) if not plain.is_empty() else {}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var options := args.slice(3)
	var extended := options == PackedStringArray(["--owned-story-successor", WIRE.EXTENDED_CONTINUATION_FLAG])
	var timing := options == PackedStringArray([WIRE.ACCEPTANCE_TIMING_FLAG])
	var local_choices := options == PackedStringArray(["--owned-local-choices"])
	var path_glyph := options == PackedStringArray(["--owned-named-modal", "--owned-dynamic-modal", "--glyph-presence", "--full-button-identity"])
	var glyph_domain := path_glyph or options == PackedStringArray(["--owned-named-modal", "--owned-dynamic-modal", "--glyph-presence"])
	var path_named := path_glyph or options == PackedStringArray(["--owned-named-modal", "--owned-dynamic-modal", "--full-button-identity"])
	var dynamic_named := glyph_domain or path_named or options == PackedStringArray(["--owned-named-modal", "--owned-dynamic-modal"])
	var named := dynamic_named or options == PackedStringArray(["--owned-named-modal"])
	var story_bgm := options == PackedStringArray(["--owned-story-bgm"])
	var story_config := story_bgm or options == PackedStringArray(["--owned-story-config"])
	var story := named or story_config or local_choices or extended or options == PackedStringArray(["--owned-story-successor"])
	if args.size() < 3 or (not options.is_empty() and not timing and not story and not named) \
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
	var view_root: Viewport = root
	if local_choices:
		# A headless Window's system pointer is not changed by its synthetic
		# GUI events. An owned SubViewport supplies ordinary local mouse state
		# to the existing GetCursorPos path; never enqueue a command directly.
		var local_view := SubViewport.new()
		local_view.size = root.size
		root.add_child(local_view)
		view_root = local_view
	view_root.add_child(launcher)
	var action_limit := WIRE.EXTENDED_CONTINUATION_ACTIONS if extended else WIRE.CONTINUATION_ACTIONS
	var step := -1
	var catalog_reason := ""
	if launcher.boot_game_dir(args[2]).ok and launcher.active_patches.is_empty():
		var session: OWNED_INPUT = NAMED_INPUT.new(launcher, false, true) if named else OWNED_INPUT.new(launcher, timing, story, local_choices, story_config, story_bgm)
		session._glyph_domain = glyph_domain
		if dynamic_named:
			(session as NAMED_INPUT).dynamic_modal_buttons = true
			(session as NAMED_INPUT).full_button_identity = path_named
		var codes := CODES.merged({"N": "new_game", "A": "advance"}) if story else CODES
		if story_config:
			codes = codes.merged({"M": "story_config"})
		if story_bgm:
			codes = codes.merged({"D": "bgm_lower", "U": "bgm_raise"})
		if local_choices:
			for i in LocalChoices.SLOTS.length():
				codes[LocalChoices.SLOTS[i]] = "select_%d" % i
		var mapper := _bgm_state.bind(session) if story_bgm else _menu_state.bind(session) if story_config else _local_state.bind(session) if local_choices else (_named_state.bind(session) if named else _state.bind(session))
		var deadline := Time.get_ticks_msec() + 45_000
		while Time.get_ticks_msec() < deadline and session._same_session():
			await process_frame
			var view := session.observe()
			if not view.is_empty() and view.state.scene == "title" and not view.candidates.is_empty():
				if dynamic_named:
					# The current dynamic catalog's bounded ordinal is the existing
					# shared owned protocol, as in Hy/Siglus. No new action table.
					var post := func(receipt: Dictionary, _view: Dictionary) -> Dictionary:
						return receipt.get("command", {}) if receipt.accepted.begins_with("b.") else {}
					step = await WIRE.serve(session, args[1], PREFIX, {}, mapper,
						Callable(), Callable(), PackedStringArray(), action_limit, {}, timing,
						Callable(), post, false, Callable(), true, true)
				else:
					step = await WIRE.serve(session, args[1], PREFIX, codes, mapper,
						Callable(), Callable(), PackedStringArray(), action_limit, {}, timing)
				break
		if story and not named and not local_choices and not story_config:
			catalog_reason = session.catalog_reason
		session.detach_story()
	launcher.stop_game()
	var clean := launcher.active_player == null and launcher.active_engine == null
	launcher.free()
	if local_choices:
		view_root.free()
	temp = null
	WIRE.finish(self, PREFIX, args[1], step, clean and not DirAccess.dir_exists_absolute(folder), catalog_reason)
