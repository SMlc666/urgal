extends SceneTree

## End-to-end launcher handoff. Without a private SR directory create tiny
## synthetic packs, never requiring or storing the original game's assets.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const ChoiceFixture := preload("res://tests/kogado_hy/fixture_owned_choice.gd")
const RankingFixture := preload("res://tests/kogado_hy/test_hy_local_ranking.gd")
const TitleDriver := preload("res://tools/runtime_compare/drivers/hy_start_wait.gd")
const TitleChannel := preload("res://tools/runtime_compare/drivers/hy_title_channel.gd")
const RhythmWindow := preload("res://tools/runtime_compare/drivers/hy_owned_rhythm_window.gd")
const OwnedPointerSession := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")

class CountedHostedHy extends UrgalKogadoHyEngine:
	var boot_calls := 0
	var configure_calls := 0

	func configure_hosted_patches(patches: Array[UrgalPatchManifest]) -> Error:
		configure_calls += 1
		return super.configure_hosted_patches(patches)

	func boot(path: String) -> Error:
		boot_calls += 1
		return super.boot(path)


class IndependentMotionDelivery extends "res://tools/runtime_compare/drivers/hy_logical_motion.gd":
	var fixture_state := {}

	func _state(_player: KogadoHyMainPlayer) -> Dictionary:
		return fixture_state.duplicate(true)

	func _clock_shape() -> Dictionary:
		return {} # This generated control is logical, never a paint receipt.

const DialogueWitness := preload("res://tools/runtime_compare/drivers/hy_dialogue_witness.gd")
const StartWitness := preload("res://tests/kogado_hy/hy_start_phase_witness.gd")
const OwnedWire := preload("res://tests/generated_explorer_wire.gd")
const CanvasWindow := preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const ReturnArt := preload("res://tests/kogado_hy/test_hy_title_return.gd").Art
const OWNED_PREFIX := "HY_GENERATED_POINTER_V1 "
const CHOICE_PREFIX := "HY_GENERATED_CHOICE_V1 "
const VISUAL_PREFIX := "HY_GENERATED_POINTER_VISUAL_V1 "
const RETURN_PREFIX := "HY_GENERATED_RHYTHM_RETURN_V1 "
const RETURN_FIXTURES := ["cut", "curtain", "abort", "truncated", "owner", "missing_result", "missing_score", "stale_selector"]
const FIXTURE_TITLE_FILL := Color.CORNFLOWER_BLUE
const FIXTURE_SELECTOR_FILL := Color.DARK_SLATE_GRAY
const OWNED_ACTIONS := {"F": "free_play", "B": "back", "N": "next", "E": "exit"}
var failures := 0
var extra_input := 0
var _title_discovery_exercised := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--test-shared-host-lifecycle"]):
		call_deferred("_run_shared_host_lifecycle")
	elif args == PackedStringArray(["--test-owned-motion-delivery"]):
		call_deferred("_run_owned_motion_delivery")
	elif args == PackedStringArray(["--test-owned-role-coverage"]):
		call_deferred("_run_owned_role_coverage")
	elif args == PackedStringArray(["--test-owned-slider-fields"]):
		call_deferred("_run_owned_slider_fields")
	elif args == PackedStringArray(["--test-owned-ranking-fields"]):
		call_deferred("_run_owned_ranking_fields")
	elif args.size() == 2 and args[0] == "--test-owned-rhythm-window":
		call_deferred("_run_rhythm_window_fixture", args[1])
	elif not args.is_empty() and args[0] == "--generated-hy-title-channel-v1":
		call_deferred("_run_title_channel", args.slice(1))
	elif not args.is_empty() and args[0] in ["--generated-hy-owned-pointer-v1", "--generated-hy-owned-visual-v1"]:
		call_deferred("_run_owned_pointer_channel", args.slice(1), args[0] == "--generated-hy-owned-visual-v1")
	elif not args.is_empty() and args[0] == "--generated-hy-owned-rhythm-return-v1":
		call_deferred("_run_owned_rhythm_return", args.slice(1))
	elif not args.is_empty() and args[0] == "--generated-hy-owned-choice-v1":
		call_deferred("_run_owned_choice_channel", args.slice(1))
	elif not args.is_empty() and args[0] == "--stage-generated-hy-title-fixture":
		call_deferred("_stage_title_fixture", args.slice(1))
	else:
		call_deferred("_run")


func _run_owned_motion_delivery() -> void:
	# Independent generated accumulator deliveries exercise the actual
	# production observer. Never change a live game/VM clock or stage.
	var player: KogadoHyMainPlayer = null # No live VM in this generated observer-only fixture.
	for replaced in [false, true]:
		var reader := IndependentMotionDelivery.new(player, func() -> bool: return true)
		reader.fixture_state = {
			"clock": {"id": [1], "values": [3, 1]},
			"rain5": {"id": [2], "values": [1]},
			"eye1": {"id": [3], "values": [8, 1]},
			"feather1": {"id": [4], "values": [7, 1]}}
		var first := {"clock": 1, "rain": 0, "actor": 1}
		reader.observe("before", player, first)
		reader.fixture_state.clock.values = [4, 1]
		reader.fixture_state.eye1.values = [7, 1]
		reader.fixture_state.feather1.values = [0, 0]
		reader.observe("after", player, first)
		_check(not reader.done and reader.samples.keys().size() == 3 and not reader.samples.has("rain5"),
			"closed clock/actor delivery must not retire a still qualified rain owner")
		var original_clock: Variant = reader.samples.get("clock")
		var second := {"clock": 1, "rain": 1, "actor": 0}
		reader.observe("before", player, second)
		reader.fixture_state.clock.values = [5, 1]
		reader.fixture_state.rain5.values = [0]
		if replaced:
			reader.fixture_state.rain5.id = [5]
		reader.observe("after", player, second)
		_check(reader.done and reader.samples.get("clock") == original_clock,
			"the later delivery must never replace the first closed clock receipt")
		_check(reader.samples.has("rain5") != replaced,
			"only the same qualified rain owner may supply the later closed delivery")
	# Direct generated ordinary scheduler controls. No game time,
	# actual product state or visibility flags are changed.
	for facet: String in ["clock", "rain5", "eye1", "feather1"]:
		var reader := IndependentMotionDelivery.new(player, func() -> bool: return true)
		reader.fixture_state[facet] = {"id": [1], "values": [0] if facet == "rain5" else [3, 1], "fraction": 0.0}
		var delta := {"clock": 0, "rain": 0, "actor": 0, "delta": 1.0 / 60.0}
		for _visit in 3:
			reader.observe("before", player, delta)
			reader.observe("after", player, delta)
		_check(not reader.done and not reader.samples.has(facet), "a single/short missing scheduler window is unknown")
		reader.observe("before", player, delta)
		reader.observe("after", player, delta)
		_check(reader.done and reader.samples.get(facet) == {"delivery": "omitted"},
			"qualified unchanged owner/fraction missed two ordinary tick periods")
	for variation: String in ["fractional", "ambiguous", "replaced", "hidden", "unclosed", "lost", "long"]:
		var lifetime := {"active": true}
		var reader := IndependentMotionDelivery.new(player, func() -> bool: return lifetime.active)
		reader.fixture_state.rain5 = {"id": [1], "values": [0], "fraction": 0.0}
		var delta := {"clock": 0, "rain": 0, "actor": 0, "delta": 1.0 / 60.0}
		for visit in 5:
			if variation == "ambiguous":
				delta.delta = 2.0 / 30.0 # A real regeneration may retain counter and fraction zero.
			elif variation == "long":
				delta.delta = 0.5 # No short ordinary scheduler evidence.
			reader.observe("before", player, delta)
			if variation == "fractional":
				delta.rain = 0 if visit == 0 else 1
				reader.fixture_state.rain5.fraction = 0.5 if visit == 0 else 0.0
				reader.fixture_state.rain5.values = [0] if visit == 0 else [1]
			elif variation == "replaced" and visit == 2:
				reader.fixture_state.rain5.id = [2]
			elif variation == "hidden" and visit == 2:
				reader.fixture_state.clear()
			elif variation == "lost" and visit == 2:
				lifetime.active = false
			if variation != "unclosed":
				reader.observe("after", player, delta)
		if variation == "fractional":
			_check(reader.samples.get("rain5") == {"ticks": 1, "before": [0], "after": [1]},
				"legitimate fractional accumulation must retain actual later consumed ticks")
		else:
			_check(not reader.samples.has("rain5"),
				"ambiguous regeneration, replacement, hidden layer, unclosed/lost/long scope remain unknown")
	_run_calendar_motion_delivery()
	print("HY_GENERATED_MOTION_DELIVERY=" + ("PASS" if failures == 0 else "FAIL"))
	quit(0 if failures == 0 else 1)


# Generated real player, normal AVG scheduler, actual TimeWin show and
# ordinary CPU submissions. No fake observed ticks or generated verdict.
func _run_calendar_motion_delivery() -> void:
	const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
	const Reader := preload("res://tools/runtime_compare/drivers/hy_logical_motion.gd")
	for variant in ["valid", "hidden", "reverse", "rebuilt", "teardown", "unclosed", "unsubmitted", "zero"]:
		var p := KogadoHyMainPlayer.new()
		if not Isolation.attach(root, p):
			p.free()
			_check(false, "calendar motion generated player must attach")
			return
		p.set_process(false)
		var r := p.surface_renderer
		r._surface_cache["EvBG/srbg100"] = UrgalSurface.new(640, 480, Color.BLUE)
		r._surface_cache["SR/CalTimeNum"] = UrgalSurface.new(22, 260, Color.RED)
		r._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, Color.YELLOW)
		r.set_subwin_form({})
		var v := SR01ScriptVM.new()
		p.engine.vm = v
		p._connect_vm_signals()
		p.app_state = p.AppState.AVG
		p.config_state.effect_mode = 1 # Keep stage facets independent; clock remains live.
		p.avg_mes_visible = true
		v.active_bg = 100
		v.novel_mode = false
		v.message_visible = true
		v.waiting_click = true
		v.message_buffer = "Generated WAIT."
		v.click_wait_epoch = 1
		v.time_hour = 18
		v.time_minute = 30
		v.screen_fx1 = false
		v.screen_fx2 = false
		p.avg_visible_chars = v.message_buffer.length()
		p._render_current_state()
		if variant != "hidden":
			v.screen_fx2 = true
			r.request_calendar("SCREEN_FX2", true, false, p.build_avg_render_state())
			p._process(1.0/30.0)
			var time := r.subwin_rect("TimeWin")
			_check(r._subwin.tree.visible("TimeWin") and r._subwin._calendar_slides.has("TimeWin")
				and time.position.x > 640-time.size.x and time.position.y < 0,
				"real ordinary AVG delivery must leave typed clipped calendar in progress")
		var lifetime := {"active":true}
		var owned := func() -> bool: return lifetime.active and p.engine.vm == v \
			and p.app_state == p.AppState.AVG and v.waiting_click and v.click_wait_epoch == 1
		var reader := Reader.new(p, owned)
		r.logical_motion_observer = reader.observe
		r.logical_clock_paint_observer = reader.observe_clock_paint
		p.framebuffer.canvas_submitted.connect(reader.submitted_canvas)
		r.avg_cpu_submitted.connect(reader.submitted_avg)
		p._process(1.0/30.0)
		if variant == "reverse":
			v.screen_fx2 = false
			r.request_calendar("SCREEN_FX2", false, false, p.build_avg_render_state())
		elif variant == "rebuilt":
			r.set_subwin_form({})
			r.request_calendar("SCREEN_FX2", true, false, p.build_avg_render_state())
		elif variant == "teardown":
			lifetime.active = false
		elif variant in ["unsubmitted", "zero"]:
			if variant == "zero":
				p._process(0.0)
			# An explicit adversarial source mutation, never a native
			# observation: move the same typed panel without a following
			# genuine closed delivery and CPU projection.
			var slide: Dictionary = r._subwin._calendar_slides.TimeWin
			var size := r.subwin_rect("TimeWin").size
			slide.level = mini(3, slide.level+1)
			r._subwin.tree.set_rect("TimeWin", Rect2i(Vector2i(640-int(size.x*slide.level/4),
				-int(size.y*(4-slide.level)/4)), size))
		elif variant == "unclosed":
			# Mutate only this generated consumer: an actual ordinary
			# delivery whose after callback is lost cannot seal a clock.
			r.logical_motion_observer = func(phase, player, delivery):
				if phase == "before":
					reader.observe(phase, player, delivery)
		p._process(1.0/30.0)
		if variant == "unclosed":
			r.logical_motion_observer = reader.observe
		if variant == "reverse":
			v.screen_fx2 = true
			r.request_calendar("SCREEN_FX2", true, false, p.build_avg_render_state())
		lifetime.active = true
		for _i in 34:
			p._process(1.0/30.0)
		if variant == "valid":
			_check(not r._subwin._calendar_slides.has("TimeWin") and reader.samples.has("clock")
				and reader.paint == "changed" and reader.done and reader.delivery_closed,
				"same bound calendar show must observe subsequent closed logical tick and actual opposite paint")
		else:
			_check(not reader.samples.has("clock") and reader.paint == "unverified",
				"hidden/reversed/rebuilt/retired owner cannot borrow a later clock result: " + variant)
			if variant == "hidden":
				_check(reader.delivery_closed, "ordinary closed delivery without visible clock remains unqualified")
			elif variant == "teardown":
				_check(not reader.delivery_closed, "retired WAIT cannot retain earlier delivery receipt")
		r.logical_motion_observer = Callable()
		r.logical_clock_paint_observer = Callable()
		p.framebuffer.canvas_submitted.disconnect(reader.submitted_canvas)
		r.avg_cpu_submitted.disconnect(reader.submitted_avg)
		p.free()


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1


static func _write_pack(path: String, entry: String, content: PackedByteArray) -> void:
	_write_pack_entries(path, {entry: content})


static func _write_pack_entries(path: String, entries: Dictionary) -> void:
	var data := PackedByteArray()
	var table := PackedByteArray()
	for entry in entries:
		var content: PackedByteArray = entries[entry]
		var record := String(entry).to_ascii_buffer()
		record.resize(48)
		record.encode_u32(24, data.size())
		record.encode_u32(28, content.size())
		record.encode_u32(32, content.size())
		data.append_array(content)
		table.append_array(record)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("HyPack")
	f.store_16(3)
	f.store_32(data.size())
	f.store_32(entries.size())
	f.store_buffer(data)
	f.store_buffer(table)
	f.store_16(0)
	f.close()


static func _make_fixture(path: String, authored := true, wait_click := false) -> void:
	DirAccess.make_dir_recursive_absolute(path)
	var img := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	img.fill(Color.CORNFLOWER_BLUE)
	var modal := UrgalSurface.new(188, 108, Color8(15, 20, 64)).image.save_png_to_buffer()
	var button := UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer()
	_write_pack_entries(path.path_join("SR.pak"), {"TitleBack": img.save_png_to_buffer(),
		"TitleSidewind": modal, "TitleDacapo": button, "TitleAlfine": button})
	if authored:
		var forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
		var stream := FileAccess.open(path.path_join("FixtureRuntime.exe"), FileAccess.WRITE)
		stream.store_buffer(TitleFixture.serialize(forms.title()))
		stream.close()
	_write_pack(path.path_join("Script.pak"), "a01", _fixture_script(wait_click))


static func _fixture_script(wait_click: bool, text := "", prefix := PackedByteArray()) -> PackedByteArray:
	var body := PackedByteArray([0x49 if wait_click else 0x0f, 0])
	if not text.is_empty():
		# PUSH 1, TEXT, then the usual wait. A completed authored TEXT
		# genuinely marks a read interval before the launcher retires.
		body = PackedByteArray([1, 0, 1, 0, 0, 0, 0x40, 0]) + body
	body = prefix + body
	var name := "main".to_ascii_buffer()
	name.append(0)
	var function_bytes := 12 + name.size() + body.size()
	var data := "SR01".to_ascii_buffer()
	data.resize(64)
	data.encode_u32(8, 1)
	data.encode_u32(28, 52)
	data.encode_u32(32, function_bytes)
	data.encode_u32(36, 1)
	data.encode_u32(40, 52 + function_bytes)
	data.encode_u32(52, function_bytes)
	data.encode_u16(56, name.size())
	data.encode_u32(60, body.size())
	data.append_array(name)
	data.append_array(body)
	if not text.is_empty():
		var row_size := PackedByteArray([0, 0])
		row_size.encode_u16(0, text.length() + 3)
		data.encode_u32(44, text.length() + 3)
		data.encode_u32(48, 1)
		data.append_array(row_size)
		data.append_array(text.to_ascii_buffer())
		data.append(0)
	return data


func _check_bound_title_readiness(host: UrgalLauncher, root_path: String) -> void:
	var good := root_path.path_join("renamed")
	var bad := root_path.path_join("broken")
	for directory in [good, bad]:
		_make_fixture(directory, false)
		# The loader scans embedded TPF0; this file has no executable code.
		var form := FileAccess.open(directory.path_join("FixtureLayout.exe"), FileAccess.WRITE)
		form.store_buffer(TitleFixture.form_bytes())
		form.close()
	var authored := Image.create(200, 100, false, Image.FORMAT_RGBA8)
	authored.fill(Color.CORNFLOWER_BLUE)
	_write_pack(good.path_join("SR.pak"), "FixtureBackground", authored.save_png_to_buffer())
	_write_pack_entries(bad.path_join("SR.pak"), {
		"FixtureBackground": PackedByteArray([1, 2, 3]),
		"TitleBack": authored.save_png_to_buffer(),
	})
	host.save_root = root_path.path_join("bound-title-saves")
	var renamed := host.boot_game_dir(good)
	var previous := host.active_player as KogadoHyMainPlayer
	_check(renamed.ok and previous != null and not previous.vfs.exists("SR/TitleBack") \
		and previous.framebuffer.surface.image.get_pixel(17, 22) == Color.CORNFLOWER_BLUE,
		"Valid bound title art must boot without a legacy TitleBack asset")
	var rejected := host.boot_game_dir(bad)
	_check(not rejected.ok and host.active_player == previous and previous != null and previous.engine.is_booted,
		"Malformed bound title art may not replace a running player, even with valid legacy TitleBack")
	host.stop_game()
	# Exercise the actual standalone CLI entry rather than only its argument
	# parser or a hosted instance. Both subprocesses use these synthetic packs.
	var good_log: Array = []
	var bad_log: Array = []
	var good_status := _standalone_title(good, good_log)
	var bad_status := _standalone_title(bad, bad_log)
	_check(good_status == 0 and "".join(good_log).contains("Standalone title ready:"),
		"Standalone rejected valid bound art without legacy TitleBack")
	_check(bad_status == 1 and not "".join(bad_log).contains("Standalone title ready:"),
		"Standalone accepted malformed bound art with valid legacy TitleBack")
	for directory in [good, bad]:
		for file in ["FixtureLayout.exe", "SR.pak", "Script.pak"]:
			DirAccess.remove_absolute(directory.path_join(file))
		DirAccess.remove_absolute(directory)



func _check_startup_patch(host: UrgalLauncher) -> void:
	var fixture := DirAccess.create_temp("urgal-hy-startup-patch")
	var game_dir := fixture.get_current_dir()
	_make_fixture(game_dir)
	var manifest := game_dir.path_join("urgal_patch.toml")
	var overlay := game_dir.path_join("overlay/SR")
	DirAccess.make_dir_recursive_absolute(overlay)
	var image := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	var patched := FileAccess.open(overlay.path_join("TitleBack"), FileAccess.WRITE)
	patched.store_buffer(image.save_png_to_buffer())
	patched.close()

	var sha := FileAccess.get_sha256(game_dir.path_join("SR.pak"))
	var config := "id = 'title_test'\nengine = 'kogado_hy'\ntarget_game_ids = ['symphonic_rain']\n[target_sha256]\n'SR.pak' = '%s'\n[[file_overlays]]\npath = 'overlay'\n"
	var f := FileAccess.open(manifest, FileAccess.WRITE)
	f.store_string(config % sha)
	f.close()
	host.save_root = game_dir.path_join("saves")
	var accepted := host.boot_game_dir(game_dir)
	var player := host.active_player as KogadoHyMainPlayer
	_check(accepted.ok and player != null and int(accepted.get("patch_count", 0)) == 1, "Launcher did not apply the checked Hy patch")
	if player != null:
		_check(player.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.RED.to_rgba32(),
			"The first visible title must use the overlay rather than paint the base game then mount")
	var bad := FileAccess.open(manifest, FileAccess.WRITE)
	bad.store_string(config % "0".repeat(64))
	bad.close()
	var refused := host.boot_game_dir(game_dir)
	_check(not refused.ok and host.active_player == player, "Wrong-build patch must not replace the running game")
	host.stop_game()
	DirAccess.remove_absolute(manifest)
	var reset := host.boot_game_dir(game_dir)
	var original := host.active_player as KogadoHyMainPlayer
	_check(reset.ok and original != null and original.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32(),
		"Removing the overlay must restore the first original title frame")
	host.stop_game()


func _counted_engine(path: String) -> CountedHostedHy:
	var eng := CountedHostedHy.new()
	var saves := UrgalSaveSandbox.new()
	_check(saves.configure_installation("kogado_hy", "symphonic_rain", path, path.path_join("saves")) == OK,
		"prepare independent real hosted save directory")
	eng.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), saves)
	return eng


func _check_shared_host_lifecycle(path: String) -> void:
	_make_fixture(path)
	var detection := {"game_id": "symphonic_rain"}
	for scope_kind in ["detached", "queued", "ancestor"]:
		var refused := _counted_engine(path)
		var bad_parent := Control.new()
		if scope_kind == "queued":
			root.add_child(bad_parent)
			bad_parent.queue_free()
		elif scope_kind == "ancestor":
			var retiring := Control.new()
			root.add_child(retiring)
			retiring.add_child(bad_parent)
			retiring.queue_free()
		var err := refused.start_hosted(path, bad_parent, detection, [], false)
		_check(err == ERR_UNCONFIGURED and refused.configure_calls == 0 and refused.boot_calls == 0
			and not refused.is_booted and refused.get_player() == null and bad_parent.get_child_count() == 0,
			"shared preflight must reject %s mount before configuring or starting core" % scope_kind)
		refused.shutdown()
		if scope_kind == "detached":
			bad_parent.free()

	var eng := _counted_engine(path)
	var parent := Control.new()
	root.add_child(parent)
	_check(eng.start_hosted(path, parent, {"game_id": "foreign"}, [], false) == ERR_UNAVAILABLE
		and eng.configure_calls == 0 and eng.boot_calls == 0 and parent.get_child_count() == 0,
		"unsupported title refuses before core configuration or boot")
	_check(eng.start_hosted(path, parent, detection, [], false) == OK and eng.boot_calls == 1 and eng.configure_calls == 1,
		"ordinary hosted launch mounts the real native-backed core exactly once")
	var player := eng.get_player() as KogadoHyMainPlayer
	_check(player != null and player.is_inside_tree() and player.engine == eng and player.vfs == eng.vfs
		and player.clock == eng.audio_clock and player.input_bus == eng.input_bus and player.saves == eng.save_sandbox
		and player.is_title_boot_ready() and player.framebuffer.surface.image.get_pixel(0, 0) == Color.CORNFLOWER_BLUE,
		"same hosted core's ordinary first title is actually presented")
	_check(eng.start_hosted(path, parent, detection, [], false) == ERR_ALREADY_IN_USE
		and eng.boot_calls == 1 and eng.configure_calls == 1 and eng.get_player() == player and eng.is_booted
		and parent.get_child_count() == 1,
		"repeat start cannot remount or exchange the active player")
	eng.shutdown()
	_check(not eng.is_booted and eng.get_player() == null and parent.get_child_count() == 0,
		"ordinary hosted shutdown retires the player immediately")
	var already_booted := _counted_engine(path)
	_check(already_booted.boot(path) == OK, "mount an independent ordinary standalone core")
	_check(already_booted.start_hosted(path, parent, detection, [], false) == ERR_ALREADY_IN_USE
		and already_booted.boot_calls == 1 and already_booted.configure_calls == 0 and parent.get_child_count() == 0,
		"shared start does not reinitialize an already mounted core without a player")
	already_booted.shutdown()
	parent.queue_free()


func _run_shared_host_lifecycle() -> void:
	var fixture := DirAccess.create_temp("urgal-shared-host-hy")
	_check(fixture != null, "create a fresh generated fixture")
	if fixture != null:
		_check_shared_host_lifecycle(fixture.get_current_dir())
	await process_frame
	print("HY_SHARED_HOST_LIFECYCLE=%s" % ("PASS" if failures == 0 else "FAIL"))
	quit(0 if failures == 0 else 1)


func _check_read_handoff(host: UrgalLauncher, fixture: String) -> void:
	host.save_root = fixture.path_join("read-handoff")
	_make_fixture(fixture)
	var initial := host.boot_game_dir(fixture)
	var first := host.active_player as KogadoHyMainPlayer
	_check(initial.ok and first != null, "boot real hosted Hy for read-history handoff")
	if first == null:
		return
	var ledger := first.system_data.authored_reads
	var script_sha := HySaveFormat.slot_digest("owned synthetic file for launcher".to_ascii_buffer())
	var a: String = ledger.key_for(script_sha, 8, 1)
	var b: String = ledger.key_for(script_sha, 8, 2)
	var c: String = ledger.key_for(script_sha, 8, 3)
	ledger.mark_key(a)
	_check(first.flush_authored_reads() == OK, "seed the current profile")
	var written := first.saves.read_bytes(ledger.FILE)
	ledger.mark_key(b)
	var lock := first.saves.get_file_path(ledger.LOCK)
	var acquired := DirAccess.make_dir_absolute(lock) == OK
	_check(acquired, "hold a competing author-read lock")
	if acquired:
		var rejected := host.boot_game_dir(fixture)
		_check(not rejected.ok and host.active_player == first and first.engine.is_booted
			and ledger.dirty and first.saves.read_bytes(ledger.FILE) == written,
			"failed handoff keeps old live player, accepted pending read and original file")
		_check(DirAccess.remove_absolute(lock) == OK, "remove test-owned lock")
	var replacement := host.boot_game_dir(fixture)
	var second := host.active_player as KogadoHyMainPlayer
	_check(replacement.ok and second != null and is_instance_valid(first) and first.is_queued_for_deletion()
		and first.get_parent() == null,
		"same-project launcher really switches to a new Hy player")
	if second == null:
		return
	var next := second.system_data.authored_reads
	_check(next.has_key(a) and next.has_key(b) and not next.dirty,
		"successor immediately sees old player's last flush, not the pre-activation snapshot")
	next.mark_key(c)
	var reopen := host.boot_game_dir(fixture)
	var third := host.active_player as KogadoHyMainPlayer
	_check(reopen.ok and third != null and second.is_queued_for_deletion() and second.get_parent() == null,
		"second same-project handoff succeeds")
	if third != null:
		var persisted := third.system_data.authored_reads
		_check(persisted.has_key(a) and persisted.has_key(b) and persisted.has_key(c),
			"successive actual launcher switches preserve every accepted read")
	host.stop_game()



func _standalone_title(directory: String, logs: Array) -> int:
	return OS.execute(OS.get_executable_path(), ["--headless", "--audio-driver", "Dummy",
		"--path", ProjectSettings.globalize_path("res://"), "--quit-after", "3",
		"res://scenes/main.tscn", "--", "--game-dir=" + directory], logs, true)


func _click(fb: UrgalFramebuffer, pos: Vector2) -> void:
	_button(fb, pos, true)
	_button(fb, pos, false)


func _button(fb: UrgalFramebuffer, pos: Vector2, down: bool) -> void:
	var rect := fb.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = down
	mouse.position = rect.get_center() + (pos - Vector2(320, 240)) * scale_factor
	root.push_input(mouse, true)


static func _make_title_offer_fixture(game: String, free_enabled: bool, delayed := false,
		selector_variant := -1, visual_control := false, enable_start := false, rhythm := "", album := "",
		return_visual := -1, extra_art := {}, system_menus := "") -> void:
	_make_fixture(game, false, true)
	var form := preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title()
	for node: Dictionary in form.children:
		if node.name == "TitleStart":
			node.props.OffsetX = 357
			node.props.OffsetY = 148
			if selector_variant >= 0 and not enable_start:
				node.props.Enabled = false
		elif node.name == "TitleFree":
			node.props.OffsetX = 411
			node.props.OffsetY = 276
			node.props.Enabled = free_enabled
		elif node.name == "TitleAlbum" and not album.is_empty():
			# Runtime uses the authored callback, not the component name or stock location.
			node.name = "OwnedGalleryEntry"
			node.props.OffsetX = 252 if album == "open" else 541
			node.props.OffsetY = 33 if album == "open" else 369
		if not system_menus.is_empty():
			if node.name == "TitleOption":
				node.props.merge({"OffsetX": 209, "OffsetY": 105}, true)
			elif node.name == "TitleLoad":
				node.props.merge({"OffsetX": 453, "OffsetY": 361, "Enabled": system_menus not in ["disabled", "identity_disabled"]}, true)
		if system_menus.begins_with("identity_"):
			# Raw field names independent of the bitmap resource names.
			match node.name:
				"TitleStart": node.name = "BtnStart"
				"TitleFree": node.name = "BtnFreePlay"
				"OwnedGalleryEntry": node.name = "BtnAlbum"
				"TitleLoad": node.name = "BtnLoad"
				"TitleRanking":
					if system_menus == "identity_ranking":
						node.name = "BtnRanking"
						node.props.merge({"OffsetX": 100, "OffsetY": 335}, true)
				"TitleOption":
					node.name = "BtnConfig"
					node.props.Text = "FixtureRenamedOption.png"
	var song_form := preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form("TSongSelectMenu")
	if selector_variant >= 0:
		for node: Dictionary in song_form.children[0].children:
			if node.name == "BtnBack":
				node.props.OffsetX = 109
				node.props.OffsetY = 319
			elif node.name == "BtnNext":
				node.props.OffsetX = 361
				node.props.OffsetY = 291
			elif node.name == "BtnExit" and rhythm == "return_curtain":
				node.props.OffsetX = 580
				node.props.OffsetY = 66
			if rhythm.begins_with("return_") and node.name in ["BtnBack", "BtnNext"]:
				node.props.Enabled = false # A fresh generated save has only its first song.
			if selector_variant == 1 and node.name in ["BtnBack", "BtnExit"]:
				node.props.Enabled = false
	if not rhythm.is_empty():
		for node: Dictionary in song_form.children[0].children:
			if node.name == "BtnPlay":
				node.props.OffsetX = 437
				node.props.OffsetY = 347
				node.props.Enabled = rhythm != "disabled"
	var stream := FileAccess.open(game.path_join("FixtureRuntime.exe"), FileAccess.WRITE)
	stream.store_buffer(TitleFixture.serialize(form))
	stream.store_buffer(TitleFixture.serialize(song_form))
	if not album.is_empty():
		var gallery := preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form("TAlbumMenu")
		for node: Dictionary in gallery.children[0].children:
			match node.name:
				"PageBtn1": node.props.merge({"OffsetX": 383, "OffsetY": 27}, true)
				"PageBtn2": node.props.merge({"OffsetX": 98, "OffsetY": 56, "Enabled": album != "disabled"}, true)
				"ExitBtn": node.props.merge({"OffsetX": 75 if album == "open" else 240, "OffsetY": 442}, true)
		stream.store_buffer(TitleFixture.serialize(gallery))
	if not rhythm.is_empty():
		var musicu := preload("res://tests/kogado_hy/fixture_runtime_forms.gd").musicu()
		if rhythm == "live_hidden":
			# Ordinary loaded opaque authored component, later in draw order
			# than the sheet. The chart is valid but its glyphs are obscured.
			for panel: Dictionary in musicu.children:
				if panel.name == "FrameRight":
					panel.props.merge({"OffsetX": 155, "OffsetY": 325, "SizeX": 430, "SizeY": 155}, true)
		if rhythm == "live_post_flat_clef":
			# The real renderer uses a static keyed fallback if the authored
			# panel does not provide an animation-sized backing.
			for panel: Dictionary in musicu.children:
				if panel.name == "GClef":
					panel.props.SizeX = 64
		if rhythm == "return_curtain":
			for i in 19:
				musicu.children.append(preload("res://tests/kogado_hy/fixture_runtime_forms.gd")._panel(
					"Curtain%02d" % i, Vector2i(0, i * 16), Vector2i(640, 16), "MusicPanel", 3))
		stream.store_buffer(TitleFixture.serialize(musicu))
	if not system_menus.is_empty():
		var runtime := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
		var config := runtime.config()
		var field_collision := {}
		for node: Dictionary in config.children:
			if node.name == "BGMVBtnL":
				node.props.merge({"OffsetX": 338, "OffsetY": 95,
					"Enabled": system_menus not in ["disabled", "identity_disabled"]}, true)
				if system_menus == "identity_alias":
					node.name = "RenamedGainControl" # Same command and bitmap, a different raw field.
				elif system_menus == "identity_collision":
					field_collision = node.duplicate(true)
					field_collision.name = "bgmvbtnl"
			elif node.name == "VoiceVBtnR" and system_menus == "identity_disabled":
				node.props.Visible = false
		if not field_collision.is_empty():
			config.children.append(field_collision)
		if system_menus == "identity_obscured":
			config.children.append({"class": "THyRGBBtn", "name": "UnknownOverlay", "props": {
				"Parent": "ConfigPanel", "OffsetX": 338, "OffsetY": 95, "SizeX": 11, "SizeY": 12,
				"OnClick": "UnknownFixtureClick"}})
		stream.store_buffer(TitleFixture.serialize(config))
		var save := runtime.save()
		stream.store_buffer(TitleFixture.serialize(save))
	if system_menus == "identity_ranking":
		stream.store_buffer(TitleFixture.serialize(RankingFixture._form()))
	stream.close()
	var button := UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer()
	var art := {
		"TitleBack": UrgalSurface.new(640, 480, FIXTURE_TITLE_FILL).image.save_png_to_buffer(),
		"TitleStart": button, "TitleFree": button,
		"SSelBG": UrgalSurface.new(640, 480, FIXTURE_SELECTOR_FILL).image.save_png_to_buffer(),
		"SSelBtnPlay": UrgalSurface.new(48, 180, Color.ORANGE).image.save_png_to_buffer(),
	}
	if delayed:
		# Generated assets activate the actual Start Wait and Free Play wipe;
		# no callback, timing hook, or destination in the channel is replaced.
		var mask := UrgalSurface.new(640, 480, Color.GRAY).image
		if visual_control:
			# Same form and endpoint art in both fixtures. Distinct bands
			# give actual submissions during the wipe even though the two
			# outer witnesses can visibly hold across several cause ticks.
			for band in range(4):
				var shade := 255 - band * 85
				mask.fill_rect(Rect2i(band * 160, 0, 160, 480), Color8(shade, shade, shade))
		else:
			art["Wait"] = UrgalSurface.new(240, 352, Color.CORAL).image.save_png_to_buffer()
		art["FadeMask14_Windmill.bmp"] = mask.save_png_to_buffer()
	if not album.is_empty():
		var noise := UrgalSurface.new(640, 480, Color.BLACK).image
		noise.fill_rect(Rect2i(221, 0, 230, 480), Color.GRAY)
		noise.fill_rect(Rect2i(451, 0, 189, 480), Color.WHITE)
		if return_visual == 2:
			noise.fill(Color.GRAY) # Valid uniform mask, with no first-side erasure.
		elif return_visual == 3:
			noise.fill_rect(Rect2i(0, 0, 221, 480), Color.WHITE)
			noise.fill_rect(Rect2i(451, 0, 189, 480), Color.BLACK)
		if return_visual >= 0:
			art["Wait"] = UrgalSurface.new(240, 352, Color.BLACK).image.save_png_to_buffer() \
				if return_visual == 1 else ReturnArt.new().read_entry("Wait")
		art.merge({"TitleAlbum": button, "FadeMask16_Noise.bmp": noise.save_png_to_buffer(),
			"AlbumBG1": UrgalSurface.new(640, 480, Color.BEIGE).image.save_png_to_buffer(),
			"AlbumBG2": UrgalSurface.new(640, 480, Color.LIGHT_STEEL_BLUE).image.save_png_to_buffer(),
			"AlbumP1": UrgalSurface.new(69, 140, Color.OLIVE).image.save_png_to_buffer(),
			"AlbumP2": UrgalSurface.new(69, 140, Color.ORCHID).image.save_png_to_buffer(),
			"AlbumBtnExit": UrgalSurface.new(60, 56, Color.ORANGE).image.save_png_to_buffer()})
	if selector_variant >= 0:
		art["SSelBtnBack"] = UrgalSurface.new(100, 162, Color.MEDIUM_PURPLE).image.save_png_to_buffer()
		art["SSelBtnNext"] = UrgalSurface.new(100, 162, Color.TEAL).image.save_png_to_buffer()
		art["SSelBtnExit"] = UrgalSurface.new(60, 56, Color.GOLD).image.save_png_to_buffer()
	if rhythm.begins_with("live") or rhythm.begins_with("return_"):
		var notes := UrgalSurface.new(135, 132, Color.GREEN)
		for y in 2:
			for x in 5:
				notes.fill_rect(Rect2i(x * 27 + 17, y * 66 + 3, 3, 4), Color.VIOLET)
		var glyphs := UrgalSurface.new(270, 69, Color.GREEN)
		for y in 3:
			for x in 10:
				glyphs.fill_rect(Rect2i(x * 27 + 2, y * 23 + 3, 7, 5), Color8(230 - 4 * x, 20, 180 + 5 * y))
				glyphs.fill_rect(Rect2i(x * 27 + 11, y * 23 + 9, 4, 7), Color8(20, 190 - 7 * y, 163 + x))
		var clef := UrgalSurface.new(64, 160, Color.GREEN)
		clef.fill_rect(Rect2i(4, 8, 14, 132), Color.CORAL)
		art.merge({"SongNote": notes.image.save_png_to_buffer(), "SongGclef": clef.image.save_png_to_buffer()})
		if not rhythm.ends_with("_unknown_glyph"):
			art["SongAlphabet"] = glyphs.image.save_png_to_buffer()
		if rhythm == "live_hidden":
			art["SongFrameRight"] = UrgalSurface.new(430, 155, Color.DARK_ORCHID).image.save_png_to_buffer()
	if rhythm == "return_curtain":
		art["SongCurtain"] = UrgalSurface.new(640, 48, Color.MIDNIGHT_BLUE).image.save_png_to_buffer()
	if not system_menus.is_empty():
		var runtime := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
		var save_art := runtime.SaveArt.new()
		for key: String in ["SaveLoadScreen", "SaveSaveBtn", "SaveLoadBtn", "SaveCloseBtn", "SaveScrollUp", "SaveScrollDown", "SaveSelect", "SaveScrollBar"]:
			art[key] = save_art.read_entry(key)
		art.merge({"TitleLoad": button, "TitleOption": button, "FixtureRenamedOption": button,
			"CfgBack": UrgalSurface.new(640, 480, Color.BEIGE).image.save_png_to_buffer(),
			"CfgParts": UrgalSurface.new(552, 224, Color.TEAL).image.save_png_to_buffer(),
			"CfgMesBox": UrgalSurface.new(92, 20, Color.ORANGE).image.save_png_to_buffer()})
		var star := UrgalSurface.new(640, 480, Color.GRAY)
		star.fill_rect(Rect2i(0, 0, 220, 480), Color.BLACK)
		star.fill_rect(Rect2i(440, 0, 200, 480), Color.WHITE)
		art["FadeMask11_Star"] = star.image.save_png_to_buffer()
		if system_menus == "identity_badart":
			art.erase("CfgParts")
	if system_menus == "identity_ranking":
		var ranking_art := RankingFixture._art()
		for key: String in ranking_art.images:
			if key.begins_with("Rank") or key.begins_with("FixtureBtn") or key in [
					"FadeMask10_StripesN.bmp", "Wait", "FadeMask16_Noise.bmp"]:
				art[key] = ranking_art.images[key]
		art["TitleRanking"] = button
	art.merge(extra_art, true)
	_write_pack_entries(game.path_join("SR.pak"), art)
	var song := game.path_join("Song/SR01")
	DirAccess.make_dir_recursive_absolute(song)
	_write_pack(song.path_join("Song.pak"), "songtitle", button)
	if selector_variant >= 0:
		var other := game.path_join("Song/SR02")
		DirAccess.make_dir_recursive_absolute(other)
		_write_pack(other.path_join("Song.pak"), "songtitle",
			UrgalSurface.new(46, 66, Color.CORAL).image.save_png_to_buffer())

	if not rhythm.is_empty():
		for directory in [song, game.path_join("Song/SR02")]:
			var chart := "132300,1.5,key1,v\n352800,4,key1,l" if rhythm.begins_with("live_alt") else "88200,1,key1,d\n352800,4,key1,l"
			match rhythm:
				"live_long":
					chart = "352800,4,key1,w\n529200,6,key1,l"
				"live_overlap":
					chart = "88200,1,key1,d\n88280,1,key1,d"
				"live_natural_batch":
					# Two generated manual events expire on the very same update.
					# A single natural receipt may not pick one by fiat.
					chart = "88200,1,key1,d\n88200,1,key1,f\n352800,4,key1,l"
				"live_skip_overlap":
					chart = "88200,1,key1,d\n88280,1,key1,f\n238140,2.7,key1,i\n423360,4.8,key1,d"
				"live_far":
					chart = "1411200,16,key1,v"
				"live_natural_none":
					# Easy assists this generated row; no manual timeout can arise.
					chart = "1411200,16,key1,a"
				"live_natural_late":
					# Its manual phase is beyond the existing 55-second settlement
					# budget; an ordinary long track must not extend that bound.
					chart = "5644800,64,key1,v"
				"live_post_late_miss", "live_post_flat_clef":
					# A later independently rendered row expires after the
					# target's fifth bounce pose, but before the clef can seal.
					chart = "88200,1,key1,d\n111132,1.26,key1,l\n352800,4,key1,w"
				"live_natural_neighbor":
					chart = "88200,1,key1,d\n102753,1.165,key1,d\n352800,4,key1,w"
				"live_natural_overlap":
					chart = "88200,1,key1,d\n95256,1.08,key1,d\n352800,4,key1,w"
				"live_post_early_miss":
					# A non-QWERTY row can't own a glyph/key, but the ordinary
					# chart still expires it while the target is animating.
					chart = "79380,0.9,key1,!\n88200,1,key1,d\n352800,4,key1,w"
			if rhythm.begins_with("return_"):
				chart = "110250,1.25,key1,w" if rhythm == "return_truncated" else "22050,0.25,key1,d"
			var song_entries := {"songtitle": button, "song": chart.to_ascii_buffer(),
				"songbg": UrgalSurface.new(640, 300, Color.CHARTREUSE).image.save_png_to_buffer()}
			if rhythm == "return_curtain":
				song_entries["curtain"] = UrgalSurface.new(480, 188, Color.CORAL).image.save_png_to_buffer()
			_write_pack_entries(directory.path_join("Song.pak"), song_entries)
			var cue_samples := 3072 if rhythm.begins_with("live") else 128
			_write_pack(directory.path_join("Key.pak"), "key1", _generated_rhythm_adp(cue_samples))
			if rhythm != "no_audio":
				var audio := FileAccess.open(directory.path_join("song.adp"), FileAccess.WRITE)
				var track_samples := 144000 if rhythm in ["live_far", "live_natural_none"] else (64000 if rhythm == "live_long" else 48000)
				if rhythm == "live_natural_late":
					track_samples = 536000
				if rhythm.begins_with("return_"):
					track_samples = 4000 if rhythm == "return_truncated" else 30400
				audio.store_buffer(_generated_rhythm_adp(track_samples))
				audio.close()


static func _generated_rhythm_adp(samples: int) -> PackedByteArray:
	var data := "ADP1".to_ascii_buffer()
	data.resize(16 + samples / 2)
	data.encode_u32(4, samples)
	data.encode_u32(8, 8000)
	data.encode_u32(12, 1)
	for i in range(16, data.size()):
		data[i] = 0x08
	return data


# One-way setup for testing the real child entry on the same generated assets.
func _stage_title_fixture(args: PackedStringArray) -> void:
	if args.is_empty() or args.size() > 3 \
			or (args.size() == 3 and (args[1] not in ["--generated-rhythm-ready", "--generated-rhythm-disabled"]
				or args[2] not in ["--generated-album-open", "--generated-album-disabled"])) \
			or (args.size() == 2 and args[1] not in ["--generated-authored-read", "--generated-story-repeat", "--generated-story-event_budget", "--generated-story-reload", "--generated-story-paced", "--generated-story-voice", "--generated-story-timer", "--generated-story-choices", "--generated-rhythm-ready", "--generated-rhythm-disabled", "--generated-rhythm-no_audio", "--generated-rhythm-live", "--generated-rhythm-live_long", "--generated-rhythm-live_overlap", "--generated-rhythm-live_post_late_miss", "--generated-rhythm-live_post_early_miss", "--generated-album-open", "--generated-album-disabled", "--generated-system-open", "--generated-system-disabled", "--generated-system-identity_open", "--generated-system-identity_disabled", "--generated-system-identity_alias", "--generated-system-identity_collision", "--generated-system-identity_obscured", "--generated-system-identity_badart", "--generated-system-identity_full", "--generated-system-identity_full_natural_batch", "--generated-system-identity_full_natural_far", "--generated-system-identity_full_natural_none", "--generated-system-identity_full_natural_late", "--generated-system-identity_ranking", "--generated-system-identity_story", "--generated-system-identity_story_audio", "--generated-system-identity_story_roles", "--generated-system-identity_motion"]):
		quit(2)
		return
	var folder := args[0]
	var dir := DirAccess.open(folder) if folder.is_absolute_path() else null
	if not folder.get_file().begins_with("urgal-hy-authored-fixture-") or dir == null \
			or not dir.get_directories().is_empty() or not dir.get_files().is_empty():
		quit(2)
		return
	var game := folder.path_join("game")
	var rhythm := args[1].trim_prefix("--generated-rhythm-") if args.size() >= 2 and args[1].begins_with("--generated-rhythm-") else ""
	var local_choices := args.size() == 2 and args[1] == "--generated-story-choices"
	var album := args[-1].trim_prefix("--generated-album-") if args.size() >= 2 and args[-1].begins_with("--generated-album-") else ""
	var system_menus := args[1].trim_prefix("--generated-system-") if args.size() == 2 and args[1].begins_with("--generated-system-") else ""
	var identity_story_audio := system_menus == "identity_story_audio"
	var identity_story_roles := system_menus == "identity_story_roles"
	var identity_story := system_menus == "identity_story" or identity_story_audio or identity_story_roles
	var identity_motion := system_menus == "identity_motion"
	if identity_story or identity_motion:
		system_menus = "identity_open"
	var identity_rhythm := {"identity_full": "ready", "identity_full_natural_batch": "live_natural_batch",
		"identity_full_natural_far": "live_far", "identity_full_natural_none": "live_natural_none",
		"identity_full_natural_late": "live_natural_late"}
	if system_menus in identity_rhythm:
		rhythm = identity_rhythm[system_menus]
		system_menus = "identity_full"
		album = "open"
	var extra_art := {}
	if identity_motion:
		extra_art["CalColon"] = UrgalSurface.new(11, 21, Color.YELLOW).image.save_png_to_buffer()
		extra_art["CalTimeNum"] = UrgalSurface.new(22, 260, Color.CRIMSON).image.save_png_to_buffer()
	_make_title_offer_fixture(game, true, not local_choices, 0, false, true, rhythm, album, -1, extra_art, system_menus)
	if identity_motion:
		# Generated-only authored normal date/time, wet room, actor, text.
		# Real title and manual advance through the product VM; no clock/VM
		# mutation or synthetic frame submission.
		var body := "01000100000040004900010026070000720001000200000076000100ec0400000100ffffffff6200".hex_decode()
		body.append_array(("01003a0100000100010000000100000000006500" +
			"4200010002000000400049000f00").hex_decode())
		_write_pack(game.path_join("Script.pak"), "a01", ChoiceFixture._script_image(body,
			["An ordinary dialogue.", "The actor waits here."]))
		var room := UrgalSurface.new(640, 480, Color(0.2, 0.3, 0.4, 0.0))
		room.image.fill_rect(Rect2i(34, 38, 150, 100), Color(0.2, 0.3, 0.4, .5))
		_write_pack(game.path_join("EvBG.pak"), "srbg265", room.image.save_png_to_buffer())
		var eye := UrgalSurface.new(2, 3, Color.YELLOW)
		var wing := UrgalSurface.new(2, 3, Color.GREEN)
		for i in 3:
			eye.image.fill_rect(Rect2i(0, i, 2, 1), [Color.YELLOW, Color.ORANGE, Color.RED][i])
			wing.image.fill_rect(Rect2i(0, i, 2, 1), [Color.GREEN, Color.BLUE, Color.WHITE][i])
		_write_pack_entries(game.path_join("EvCG.pak"), {
			"srchr314": UrgalSurface.new(24, 24, Color.PURPLE).image.save_png_to_buffer(),
			"sreye314.png": eye.image.save_png_to_buffer(), "srfea314.png": wing.image.save_png_to_buffer(),
			"EyeAnime.csv": "#,314,4,4,\n".to_utf8_buffer(),
			"FeaAnime.csv": "#,314,8,10,\n".to_utf8_buffer()})
		_append_authored_choice_form(game)
		var ini := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
		ini.store_string("[SR]\nUserTextSpeed=0\n")
		ini.close()
	elif local_choices:
		_write_pack(game.path_join("Script.pak"), "a01", ChoiceFixture.local_image())
		_append_authored_choice_form(game)
		var ini := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
		ini.store_string("[SR]\nUserTextSpeed=0\n")
		ini.close()
	elif identity_story or (args.size() == 2 and rhythm.is_empty() and album.is_empty() and system_menus.is_empty()):
		var text := "Read."
		var prefix := PackedByteArray()
		if args[1] == "--generated-story-event_budget":
			text = "x".repeat(180)
		elif identity_story_audio:
			# A generated first manual WAIT, then ordinary numeric BGM
			# submission and a fresh presented line. The test stages a
			# non-musical PCM Track15 fixture separately or omits it.
			prefix = PackedByteArray([0x42,0, 1,0,1,0,0,0, 0x40,0, 0x49,0,
				1,0,15,0,0,0, 0x8a,0, 0x42,0])
		elif identity_story_roles:
			# Generated ordinary first WAIT, then VM voice + numbered SE.
			# Arbitrary alternating PCM test signal, not game audio or music.
			prefix = PackedByteArray([0x42,0, 1,0,1,0,0,0, 0x40,0, 0x49,0,
				1,0,0xed,3,0,0, 0x4b,0, 1,0,45,0,0,0, 0x54,0, 0x42,0])
			var pcm := PackedByteArray()
			pcm.resize(800 * 2)
			for i in range(800):
				pcm.encode_s16(i * 2, 1200 if i % 2 else -1200)
			var wav := "524946460000000057415645666d742010000000010001000000000000000000020010006461746100000000".hex_decode()
			wav.encode_u32(4, pcm.size() + 36)
			wav.encode_u32(24, 8000)
			wav.encode_u32(28, 16000)
			wav.encode_u32(40, pcm.size())
			wav.append_array(pcm)
			DirAccess.make_dir_recursive_absolute(game.path_join("Voice"))
			_write_pack(game.path_join("Voice/srev001.PAK"), "001005.wav", wav)
			_write_pack(game.path_join("EvSE.pak"), "srse045", wav)
		elif identity_story or args[1] == "--generated-story-repeat":
			# CLEAR; PUSH 1; TEXT; WAIT; relative jump to CLEAR.
			prefix = PackedByteArray([0x42,0, 1,0,1,0,0,0, 0x40,0, 0x49,0, 3,0,0,0,0,0])
			prefix.encode_s32(14, -12)
		elif args[1] == "--generated-story-voice":
			# Ordinary generated short PCM voice through the same game audio load.
			prefix = PackedByteArray([0x42,0, 1,0,0xed,3,0,0, 0x4b,0, 1,0,1,0,0,0, 0x40,0, 0x49,0, 3,0,0,0,0,0])
			prefix.encode_s32(22, -20)
			var pcm := PackedByteArray()
			pcm.resize(882 * 2)
			for i in range(882):
				pcm.encode_s16(i * 2, roundi(4096 * sin(TAU * 440 * i / 44100.0)))
			var wav := "524946460000000057415645666d742010000000010001000000000000000000020010006461746100000000".hex_decode()
			wav.encode_u32(4, pcm.size() + 36)
			wav.encode_u32(24, 44100)
			wav.encode_u32(28, 88200)
			wav.encode_u32(40, pcm.size())
			wav.append_array(pcm)
			DirAccess.make_dir_recursive_absolute(game.path_join("Voice"))
			_write_pack(game.path_join("Voice/srev001.PAK"), "001005.wav", wav)
		elif args[1] == "--generated-story-timer":
			# Ordinary authored TIMER before a fresh message, repeated after each wait.
			prefix = PackedByteArray([0x42,0, 1,0,0,0,0,0, 0x48,0, 1,0,1,0,0,0, 0x40,0, 0x49,0, 3,0,0,0,0,0])
			prefix.encode_u32(4, 500)
			prefix.encode_s32(22, -20)
		elif args[1] == "--generated-story-paced":
			# A normal authored text delay, followed by the same repeated wait.
			prefix = PackedByteArray([1,0,0,0,0,0,0x45,0, 0x42,0, 1,0,1,0,0,0, 0x40,0, 0x49,0, 3,0,0,0,0,0])
			prefix.encode_u32(2, 250)
			prefix.encode_s32(22, -12)
		elif args[1] == "--generated-story-reload":
			# Text and wait; GOTO same script through the normal VM loader.
			text = "a01"
			prefix = PackedByteArray([1,0,1,0,0,0, 0x40,0, 0x49,0, 1,0,1,0,0,0, 0x30,0])
		_write_pack(game.path_join("Script.pak"), "a01", _fixture_script(true, text, prefix))
	print("HY_GENERATED_TITLE_FIXTURE=READY")
	quit(0)


# Generated assets exercise exactly the same owned channel as a staged install.
func _run_title_channel(args: PackedStringArray) -> void:
	if args.size() != 2 or args[1] not in ["both", "start-only", "both-delayed"]:
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-hy-title-fixture")
	if temp == null:
		quit(2)
		return
	var fixture := temp.get_current_dir()
	var game := fixture.path_join("game")
	_make_title_offer_fixture(game, args[1] != "start-only", args[1] == "both-delayed")
	var result := await TitleChannel.serve(self, game, args[0])
	temp = null
	TitleChannel.finish(self, args[0], result if not DirAccess.dir_exists_absolute(fixture) else {})


static func _generated_hy_state(state: Dictionary) -> Dictionary:
	if state.get("scene") == "title":
		return {"scene": "title"}
	if state.get("scene") == "song_select" and state.get("selection") in ["SR01", "SR02"]:
		return {"scene": "song_select", "selection": state.selection}
	return {}


# Generated-only witnesses outside all fixture controls. Check the visible
# result at two points, not the wipe flag, resource name, or VM state.
static func _generated_hy_canvas_identity(image: Image) -> int:
	if image.get_size() != Vector2i(640, 480):
		return -1
	var source := FIXTURE_TITLE_FILL.to_rgba32()
	var target := FIXTURE_SELECTOR_FILL.to_rgba32()
	var first := image.get_pixel(1, 1).to_rgba32()
	var second := image.get_pixel(638, 1).to_rgba32()
	if first == source and second == source:
		return 0
	if first == target and second == target:
		return 2
	for sample: int in [first, second]:
		if sample == source or sample == target:
			continue
		var matched := false
		for weight in range(1, 128):
			var color := 255
			for shift: int in [8, 16, 24]:
				var a := (source >> shift) & 0xff
				var b := (target >> shift) & 0xff
				color |= ((a * (128 - weight) + b * weight) >> 7) << shift
			if color == sample:
				matched = true
				break
		if not matched:
			return -1
	return 1 # Only an observed mixture of the generated endpoints' colors.


static func _generated_hy_visual(receipt: Dictionary) -> Dictionary:
	var window: Dictionary = receipt.get("canvas_window", {})
	if receipt.get("accepted") != "free_play" or window.get("status") != "observed" \
			or window.get("boundary") != "cpu_canvas_submit":
		return {}
	var samples: Array = window.get("samples", [])
	if samples.size() < 2 or samples[0].identity != 0 or samples[-1].identity != 2:
		return {}
	var previous := 0
	var first_mixed: Variant = null
	for i in range(1, samples.size()):
		var sample: Dictionary = samples[i]
		if sample.identity < previous or sample.identity > 2:
			return {}
		if sample.identity == 1 and first_mixed == null:
			first_mixed = sample.elapsed_us
		previous = sample.identity
	return {"status": "observed", "settled_us": window.settled_us, "mixed_us": first_mixed}


# Drop one real delivery only from this observer. The ordinary owned action
# and the framebuffer's producer sequence run unchanged.
class DroppedReturnSample extends CanvasWindow:
	var _dropped := false

	func _on_submit(seq: int, stamp: int, image: Image) -> void:
		if not _dropped and _accepted_us >= 0 and _frames.size() == 2:
			_dropped = true
			return
		super._on_submit(seq, stamp, image)


class ReturnPhases extends RefCounted:
	const SCOPE := "hy_generated_album_return"
	const NAMES := ["album", "dim", "loading", "blank", "erase_right", "erase_left", "uniform", "title"]
	var _owner: OwnedPointerSession
	var _title: PackedByteArray
	var _drop: bool

	func _init(owner: OwnedPointerSession, drop: bool) -> void:
		_owner = owner
		_title = owner._fb.surface.image.get_data()
		_drop = drop

	func observe() -> Dictionary:
		return _owner.observe()

	static func _mix(pixel: Color, old: Color, target: Color) -> bool:
		for w in range(1, 128):
			if pixel.r8 == ((old.r8 * (128 - w) + target.r8 * w) >> 7) \
					and pixel.g8 == ((old.g8 * (128 - w) + target.g8 * w) >> 7) \
					and pixel.b8 == ((old.b8 * (128 - w) + target.b8 * w) >> 7):
				return true
		return false

	func _identity(image: Image) -> int:
		# These swatches are deliberately outside all generated controls.
		# Classify paint, not the supervisor's logical phase or resource name.
		var left := image.get_pixel(1, 1)
		var right := image.get_pixel(638, 1)
		var l := left.to_rgba32()
		var r := right.to_rgba32()
		var title := FIXTURE_TITLE_FILL.to_rgba32()
		var black := Color.BLACK.to_rgba32()
		if l == r:
			if l in [Color.BEIGE.to_rgba32(), Color.LIGHT_STEEL_BLUE.to_rgba32()]:
				return 0
			if l == title:
				return 7 if image.get_data() == _title else -1
			if l == black:
				var mark := image.get_pixel(400, 400).to_rgba32()
				return 2 if mark == Color8(240, 240, 240).to_rgba32() else (3 if mark == black else -1)
			if _mix(left, Color.BEIGE, Color.BLACK) or _mix(left, Color.LIGHT_STEEL_BLUE, Color.BLACK):
				return 1
			return 6 if _mix(left, Color.BLACK, FIXTURE_TITLE_FILL) else -1
		if r == title and (l == black or _mix(left, Color.BLACK, FIXTURE_TITLE_FILL)):
			return 4
		if l == title and (r == black or _mix(right, Color.BLACK, FIXTURE_TITLE_FILL)):
			return 5
		return -1

	func submit(ticket: RefCounted, selected: String) -> Dictionary:
		if selected != "album_exit" or not _owner._same_session():
			return await _owner.submit(ticket, selected)
		var fb := _owner._fb
		var probe: CanvasWindow = DroppedReturnSample.new() if _drop else CanvasWindow.new()
		var budget := CanvasWindow.MAX_EXTENDED_PHASE_SAMPLES
		var watching := probe.attach(fb, _identity, budget, CanvasWindow.MAX_ALLOWED_SAMPLE_GAP_US)
		var seen := [0]
		var release := func(scope: StringName, action: String) -> void:
			seen[0] += 1
			if watching and seen[0] == 1 and scope == &"album" and action == selected and _owner._same_session():
				probe.mark_accepted()
		_owner._forms.pointer_release_received.connect(release)
		var edge := await _owner.submit(ticket, selected)
		_owner._forms.pointer_release_received.disconnect(release)
		if edge.get("kind") == "action" and edge.get("accepted") == selected:
			# The existing owner independently checked the accepted command
			# and the actual terminal Noise pixels before unlocking Title.
			var packet := {}
			if watching and seen[0] == 1 and _owner._same_session() and fb.surface.image.get_data() == _title:
				var table := {}
				for i in NAMES.size():
					table[i] = [NAMES[i]]
				packet = probe.finish_phases(fb.perf_submit_sequence, SCOPE, PackedStringArray(["return"]),
					table, budget)
			if packet.get("status") != "observed":
				var reason: String = packet.get("reason", "unverified")
				packet = {"status": "incomplete", "scope": SCOPE, "boundary": "cpu_canvas_submit",
					"reason": "capture_gap" if reason in ["producer_sequence_gap", "sample_coverage_gap", "capture_budget"]
					else "unverified"}
			edge["return_phases"] = packet
		probe.cancel()
		return edge


func _run_owned_pointer_channel(args: PackedStringArray, visual_control := false) -> void:
	var variant := OwnedWire.layout(args, ["0", "1", "2", "3", "4", "5", "6"] if visual_control else ["0", "1"])
	if variant < 0:
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-hy-owned-pointer")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	var return_phases := visual_control and variant >= 2
	_make_title_offer_fixture(game, true, variant == 0 or return_phases, 0 if visual_control else variant,
		visual_control, false, "", "open" if return_phases else "", variant - 2 if return_phases else -1)
	var prefix := VISUAL_PREFIX if visual_control else OWNED_PREFIX
	root.size = Vector2i(640, 480)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	var step := -1
	var saves: UrgalSaveSandbox
	if host.boot_game_dir(game).ok and host.active_patches.is_empty():
		await process_frame
		var player := host.active_player as KogadoHyMainPlayer
		if player != null:
			saves = player.saves
			player.system_data.unlocked_bgm.assign([1, 2])
			if return_phases:
				var owner := OwnedPointerSession.new(host, Callable(), OwnedPointerSession.SETTLE_MS,
					false, false, false, false, false, Callable(), Callable(), true)
				var project := func(receipt: Dictionary, _view: Dictionary) -> Dictionary: return receipt.get("return_phases", {})
				step = await OwnedWire.serve(ReturnPhases.new(owner, variant == 6), args[0], prefix,
					OWNED_ACTIONS.merged(TitleChannel.ALBUM_CODES), TitleChannel._pointer_state.bind(false, true),
					Callable(), Callable(), PackedStringArray(), 2, {}, false, Callable(), project)
			else:
				var identity := _generated_hy_canvas_identity if visual_control else Callable()
				var project_visual := _generated_hy_visual if visual_control else Callable()
				step = await OwnedWire.serve(OwnedPointerSession.new(host, identity), args[0], prefix,
					OWNED_ACTIONS, _generated_hy_state, project_visual, Callable(), PackedStringArray(["free_play"]))
	host.stop_game()
	var saved := DirAccess.open(saves.get_game_dir()) if saves != null else null
	var clean: bool = host.active_player == null and host.active_engine == null and saved != null \
		and saved.get_files().is_empty() and saved.get_directories().is_empty()
	saved = null
	host.free()
	temp = null
	OwnedWire.finish(self, prefix, args[0], step, clean and not DirAccess.dir_exists_absolute(folder))


# The only entry to the natural-return scope authors its own fresh assets.
# No input supplies a game path or chooses a note, key, or coordinates.
func _run_owned_rhythm_return(args: PackedStringArray, fixtures := RETURN_FIXTURES, stage := Callable(),
		prepare_capture := Callable(), expected_score := 0) -> void:
	var allowed := []
	for i in fixtures.size():
		allowed.append(str(i))
	var variant := OwnedWire.layout(args, allowed)
	var temp := DirAccess.create_temp("urgal-hy-generated-return") if variant >= 0 else null
	if temp == null:
		quit(2)
		return
	var mode: String = fixtures[variant]
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	if stage.is_valid():
		stage.call(game, mode)
	else:
		_make_title_offer_fixture(game, true, false, 0, false, false, "return_" + mode)
	Engine.max_fps = 60
	root.size = Vector2i(640, 480)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	var diagnostic := {"phase": "port_boot", "step": 0}
	var witnessed := {"started": false, "fault": "", "result": false, "scores": {}}
	var scoped_rank := false
	var saved: UrgalSaveSandbox
	var step := -1
	if host.boot_game_dir(game).ok and host.active_patches.is_empty():
		var player := host.active_player as KogadoHyMainPlayer
		if player != null:
			saved = player.saves
			var capture: Callable = prepare_capture.call(player, mode) if prepare_capture.is_valid() else Callable()
			var transport := player._performance
			var renderer := player.musicu_renderer
			var result := func(_request: int, chart: HyMusicuController, summary: Dictionary) -> void:
				witnessed.result = summary.get("score") == expected_score and summary.get("aborted") == (mode == "abort")
				if capture.is_valid() and witnessed.result and expected_score > 0:
					var song := player.selected_song_code()
					var rank := chart.performance_rank
					if rank not in [0, 1, 2] or song not in ["SR01", "SR02"]:
						witnessed.result = false
					else:
						var scores: Array = witnessed.scores.get(song, [0, 0, 0])
						scores[rank] = expected_score
						witnessed.scores[song] = scores
				if mode == "abort" and summary.get("aborted") == true:
					witnessed.fault = "abort"
				if mode == "missing_score":
					summary.erase("score") # The real game score was not changed.
					witnessed.fault = "missing_score"
				if mode == "stale_selector" and player._forms.owns_song_pointer():
					player.framebuffer.present() # Unowned refresh revokes the selector projection.
					player._render_current_state.call_deferred() # A later normal redraw must not replace it.
					witnessed.fault = "stale_selector"
			var onset := func(_fb: UrgalFramebuffer, chart: HyMusicuController, _seq: int) -> void:
				if witnessed.started:
					if mode == "missing_result" and witnessed.fault.is_empty():
						_drop_generated_return_receiver(transport, result, witnessed)
					return
				if not chart.is_playing or not transport.can_judge():
					return
				witnessed.started = true
				if mode == "abort":
					_perturb_rhythm_post.call_deferred("live_post_owner") # Actual viewport Escape.
				elif mode == "owner":
					host.stop_game.call_deferred()
			transport.result_delivered.connect(result)
			renderer.musicu_cpu_submitted.connect(onset)
			await process_frame
			var session := OwnedPointerSession.new(host, Callable(), 5000, false, false, false, false,
				true, Callable(), capture, false, true)
			var codes := OWNED_ACTIONS.merged({"P": "play"})
			var project := (func(receipt: Dictionary, _view: Dictionary) -> Variant:
				return receipt.get("rhythm_window") if receipt.accepted == "play" else {}) if capture.is_valid() else Callable()
			step = await OwnedWire.serve(session, args[0], RETURN_PREFIX, codes, _generated_hy_state,
				Callable(), Callable(), PackedStringArray(), OwnedWire.CONTINUATION_ACTIONS, diagnostic,
				false, Callable(), project)
			if mode == "owner" and step < 0 and host.active_player == null and host.active_engine == null \
					and not is_instance_valid(player):
				witnessed.fault = "owner" # Observe retirement, not just the scheduled test control.
			if step < 0 and is_instance_valid(player):
				if mode == "truncated" and transport.error == "Audio ended early":
					witnessed.fault = "truncated"
				if mode == "stale_selector":
					await process_frame
					if player.extra_ui_renderer.has_submitted_song_projection(player.framebuffer, player.selected_song_code()):
						witnessed.fault = "stale_selector_redrawn"
			if step >= 0 and not witnessed.scores.is_empty() and is_instance_valid(player):
				scoped_rank = _generated_return_rank(temp, saved, player.engine.codec, witnessed.scores)
			transport.result_delivered.disconnect(result)
			renderer.musicu_cpu_submitted.disconnect(onset)
	host.stop_game()
	var stored := DirAccess.open(saved.get_game_dir()) if saved != null else null
	if stored != null and not witnessed.scores.is_empty():
		stored.include_hidden = true
	var clean: bool = host.active_player == null and host.active_engine == null and stored != null \
		and stored.get_directories().is_empty() and (stored.get_files().is_empty() if witnessed.scores.is_empty()
		else scoped_rank and stored.get_files() == PackedStringArray([HySystemData.SRSYS_FILENAME])
			and not stored.is_link(HySystemData.SRSYS_FILENAME))
	stored = null
	host.free()
	temp = null
	await create_timer(0.12).timeout # Private Dummy teardown after the observation.
	clean = clean and not DirAccess.dir_exists_absolute(folder)
	var proper_fault: bool = witnessed.fault == ("stale_selector_redrawn" if mode == "stale_selector" else mode)
	if step < 0 and clean and witnessed.started and proper_fault and diagnostic.phase == "port_settlement" \
			and (witnessed.result or mode in ["owner", "truncated"]):
		print(RETURN_PREFIX + JSON.stringify({"kind": "refused", "phase": witnessed.fault,
			"step": diagnostic.step, "nonce": args[0]}))
		quit(2)
	else:
		# A shared explorer may close an unrelated branch without playing.
		# Once this fixture began a Play, cleanup still requires the actual score.
		OwnedWire.finish(self, RETURN_PREFIX, args[0], step, clean and (witnessed.result
			or (prepare_capture.is_valid() and not witnessed.started)))


static func _generated_return_rank(temp: DirAccess, saves: UrgalSaveSandbox, codec: Object, expected: Dictionary) -> bool:
	# Genuine positive Play writes one ordinary rank save; a no-Play or
	# zero-score branch still needs an empty profile. Never read extra files.
	if saves.root_dir != temp.get_current_dir().path_join("saves") or temp.is_link("saves"):
		return false
	var parent := DirAccess.open(saves.root_dir)
	if parent == null:
		return false
	parent.include_hidden = true
	if parent.is_link(saves.game_id) or not parent.get_files().is_empty() \
			or parent.get_directories() != PackedStringArray([saves.game_id]):
		return false
	var directory := DirAccess.open(saves.get_game_dir())
	if directory == null:
		return false
	directory.include_hidden = true
	if directory.is_link(HySystemData.SRSYS_FILENAME) \
			or directory.get_files() != PackedStringArray([HySystemData.SRSYS_FILENAME]) \
			or not directory.get_directories().is_empty():
		return false
	var loaded := HySystemData.new()
	return loaded.load_from_sandbox(codec, saves) and loaded.high_scores == expected


static func _drop_generated_return_receiver(transport: Variant, keep: Callable, witnessed: Dictionary) -> void:
	for row: Dictionary in transport.result_delivered.get_connections():
		if row.callable != keep:
			transport.result_delivered.disconnect(row.callable)
			witnessed.fault = "missing_result"


func _run_owned_choice_channel(args: PackedStringArray) -> void:
	var variant := OwnedWire.layout(args, ["0", "1", "2", "3"])
	var temp := DirAccess.create_temp("urgal-hy-owned-choice") if variant >= 0 else null
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	_make_title_offer_fixture(game, false)
	var mutation := int(variant == 1)
	var relocated := variant == 3
	var image := ChoiceFixture.script_image(mutation, relocated)
	var expected: String = ChoiceFixture.RELOCATED_IMAGE if relocated else ChoiceFixture.IMAGE[mutation]
	if HySaveFormat.slot_digest(image).hex_encode() != expected:
		quit(2)
		return
	_write_pack(game.path_join("Script.pak"), "a01", image)
	_append_authored_choice_form(game, relocated)
	root.size = Vector2i(640, 480)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	var step := -1
	var saved_scope := false
	if host.boot_game_dir(game).ok and host.active_patches.is_empty():
		await process_frame
		var p := host.active_player as KogadoHyMainPlayer
		if p != null:
			p.config_state.text_speed = 0
			saved_scope = p.saves.root_dir == host.save_root
			var session := OwnedPointerSession.new(host, Callable(), 5000, false, false, true, false, false,
				ChoiceFixture.projection.bind(mutation, relocated))
			if variant != 2 or await _reject_stale_choice(session, p):
				var codes := {"S": "start", "A": "advance"}
				for slot in OwnedPointerSession.CHOICE_ACTIONS.size():
					codes[str(slot)] = OwnedPointerSession.CHOICE_ACTIONS[slot]
				step = await OwnedWire.serve(session, args[0], CHOICE_PREFIX, codes, _choice_wire_state,
					Callable(), Callable(), PackedStringArray(), OwnedWire.CONTINUATION_ACTIONS)
			session.detach_story()
	host.stop_game()
	var clean := saved_scope and host.active_player == null and host.active_engine == null
	host.free()
	temp = null
	OwnedWire.finish(self, CHOICE_PREFIX, args[0], step, clean and not DirAccess.dir_exists_absolute(folder))


static func _append_authored_choice_form(game: String, relocated := false) -> void:
	# Exercise an authored and offset SelText tree, not hardcoded screen coordinates.
	var panels := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")._fallback()
	panels["class"] = "TSubWinUnit"
	for node: Dictionary in panels.children:
		if node.name == "SelWin":
			node.props.OffsetX += -13 if relocated else 18
			node.props.OffsetY += -11 if relocated else 7
	var stream := FileAccess.open(game.path_join("FixtureRuntime.exe"), FileAccess.READ_WRITE)
	stream.seek_end()
	stream.store_buffer(TitleFixture.serialize(panels))
	stream.close()


func _choice_wire_state(state: Dictionary) -> Dictionary:
	match state.get("scene"):
		"title":
			return {"scene": "title", "site": "none"}
		"choice_wait":
			if state.get("site") in ["fork", "crossing"]:
				return {"scene": "choice_wait", "site": state.site}
		"story_wait":
			if state.get("site") in ["approach", "bridge", "shelter"]:
				return {"scene": "story_wait", "site": state.site}
	return {}


func _reject_stale_choice(session: OwnedPointerSession, player: KogadoHyMainPlayer) -> bool:
	for action in ["start", "advance"]:
		var view := session.observe()
		if view.is_empty() or not view.candidates.has(action) \
				or (await session.submit(view.ticket, action)).get("accepted") != action:
			return false
	var stale := session.observe()
	var vm := player.engine.vm
	var wait := vm.authored_choice_wait()
	var received: Array[int] = []
	var listener := func(_epoch: int, slot: int) -> void: received.append(slot)
	vm.choice_wait_consumed.connect(listener)
	var projection := player.framebuffer.submitted_input_projection
	player._render_current_state() # Identical authored list, freshly submitted by its own renderer.
	var replaced := projection < player.framebuffer.submitted_input_projection
	var rejected := (await session.submit(stale.get("ticket"), "choose_0")).is_empty()
	var fresh := session.observe()
	var disabled := (await session.submit(fresh.get("ticket"), "choose_1")).is_empty()
	vm.choice_wait_consumed.disconnect(listener)
	return not wait.is_empty() and replaced and rejected and disabled and received.is_empty() \
		and vm.authored_choice_wait() == wait and fresh.get("candidates") == PackedStringArray(["choose_0", "choose_2"])


func _check_title_request_framing() -> void:
	var nonce := "a".repeat(32)
	var valid := (nonce + ":X").to_ascii_buffer()
	var cases := [
		[valid, "X"], [(nonce + ":S").to_ascii_buffer(), "S"], [(nonce + ":F").to_ascii_buffer(), "F"],
		[valid.slice(0, 33), ""], [valid + PackedByteArray([0]), ""],
		[valid + PackedByteArray([10]), ""], [valid + valid, ""],
		[("b" + nonce.substr(1) + ":X").to_ascii_buffer(), ""], [(nonce + ":C").to_ascii_buffer(), ""],
	]
	for win_padding: bool in [false, true]:
		for entry: Array in cases:
			var payload: PackedByteArray = entry[0]
			var offset: Array[int] = [0]
			var reader := func(count: int) -> PackedByteArray:
				var finish := mini(offset[0] + count, payload.size())
				var block := payload.slice(offset[0], finish)
				offset[0] = finish
				if win_padding and not block.is_empty():
					block.resize(count)
				return block
			_check(OwnedWire.read_single_request(reader, nonce, TitleChannel.ACTIONS) == entry[1], "Require one exact title request and EOF")
	# The continuing protocol must bind the current step and leave subsequent
	# bytes for the next parked offer (unlike the single-shot EOF rule).
	var expected := nonce + ":2:"
	for entry: Array in [[expected + "F" + nonce + ":3:B", "F"],
			[nonce + ":1:F", ""], [expected, ""]]:
		var payload: PackedByteArray = String(entry[0]).to_ascii_buffer()
		var offset: Array[int] = [0]
		var reader := func(count: int) -> PackedByteArray:
			var finish := mini(offset[0] + count, payload.size())
			var block := payload.slice(offset[0], finish)
			offset[0] = finish
			return block
		_check(OwnedWire.read_code(reader, expected) == entry[1], "Require current retained nonce and step")
		if not String(entry[1]).is_empty():
			_check(offset[0] == expected.length() + 1, "Do not consume the next retained request")


func _observe_title_canvas(host: UrgalLauncher, p: KogadoHyMainPlayer, offer: Dictionary,
		selected: String, accepted: bool) -> Dictionary:
	var fb := p.framebuffer
	var forms := p._forms
	var received: Array[Array] = []
	var dispatched: Array[Array] = []
	var first := {"seq": -1, "identity": -1}
	# Generated visual scope, not a claim about the contents of an arbitrary frame.
	var identity := func(image: Image) -> int: return image.get_pixel(1, 1).to_rgba32()
	var on_receive := func(scope: StringName, action: String) -> void:
		received.append([scope, action, fb.perf_submit_sequence])
	var on_dispatch := func(action: String, ok: bool) -> void:
		dispatched.append([action, ok, fb.perf_submit_sequence])
	var on_submit := func(seq: int, _stamp: int, image: Image) -> void:
		if not received.is_empty() and dispatched.is_empty() and first.seq < 0:
			first.seq = seq
			first.identity = identity.call(image)
	forms.pointer_release_received.connect(on_receive)
	forms.title_pointer_dispatched.connect(on_dispatch)
	fb.canvas_submitted.connect(on_submit)
	var report := await TitleChannel._observe_branch(self, host, p, offer, selected, identity, 1_000_000)
	forms.pointer_release_received.disconnect(on_receive)
	forms.title_pointer_dispatched.disconnect(on_dispatch)
	fb.canvas_submitted.disconnect(on_submit)
	var matched: bool = received.size() == 1 and dispatched.size() == 1 \
		and received[0][0] == &"title" and received[0][1] == selected \
		and dispatched[0][0] == selected and dispatched[0][1] == accepted
	_check(matched, "Matched release receipt and separate command result: " + selected)
	_check(matched and first.seq == received[0][2] + 1 and first.seq <= dispatched[0][2],
		"Real first synchronous CPU submit is strictly between receiver and command receipts")
	_check(not fb.canvas_submitted.has_connections() and not forms.pointer_release_received.has_connections(),
		"No recorder left connected after accepting or refusing")
	if not accepted:
		_check(report.is_empty() and p.app_state == p.AppState.TITLE,
			"A received release rejected by the command must not expose a comparable frame window")
		return report
	var window: Dictionary = report.get("canvas_window", {})
	var samples: Array = window.get("samples", [])
	_check(window.get("status") == "observed" and window.get("boundary") == "cpu_canvas_submit" and samples.size() > 1,
		"Seal only a complete CPU submit window at independently verified readiness")
	if matched and samples.size() > 1:
		_check(samples.size() == fb.perf_submit_sequence - received[0][2] + 1
			and samples[0].sequence == 0 and samples[0].elapsed_us <= 0
			and samples[1].sequence == 1 and samples[1].elapsed_us >= 0 and samples[1].identity == first.identity,
			"Preserve the last outgoing and the first synchronous frame, not only the terminal frame")
	return report


func _check_title_discovery(host: UrgalLauncher) -> void:
	var before := failures
	var temp := DirAccess.create_temp("urgal-hy-title-offer")
	if temp == null:
		_check(false, "Create owned title-discovery fixture")
		return
	var fixture := temp.get_current_dir()
	for selected: String in ["start", "free_play"]:
		var game := fixture.path_join(selected)
		_make_title_offer_fixture(game, true)
		host.save_root = fixture.path_join(selected + "-saves")
		if not host.boot_game_dir(game).ok:
			_check(false, "Independent live game boot for each title branch")
			return
		await process_frame
		var p := host.active_player as KogadoHyMainPlayer
		var offer := TitleDriver.observe_title_actions(host)
		_check(offer.get("targets", {}).keys() == ["start", "free_play"], "One live title exposes both supported choices")
		if offer.is_empty() or not offer.targets.has(selected):
			host.stop_game()
			continue
		var layer := p.surface_renderer._title_layer("")
		var id: String = layer.buttons.find_key(selected)
		var original: Rect2i = layer.tree.node(id).local
		layer.tree.set_rect(id, Rect2i(original.position + Vector2i(40, 0), original.size))
		_check(TitleDriver.submit_title_action(host, offer, selected).is_empty()
			and p.app_state == p.AppState.TITLE and p.title_pressed.is_empty(),
			"Old moved target must not receive input and its offer is spent")
		layer.tree.set_rect(id, original)
		var fresh := TitleDriver.observe_title_actions(host)
		if selected == "free_play":
			# Same authored title target, but a deliberately empty generated song list.
			var unlocked := p.system_data.unlocked_bgm.duplicate()
			p.system_data.unlocked_bgm.clear()
			await _observe_title_canvas(host, p, fresh, selected, false)
			p.system_data.unlocked_bgm.assign(unlocked)
			fresh = TitleDriver.observe_title_actions(host)
		var receipt := await _observe_title_canvas(host, p, fresh, selected, true)
		var expected := "story_wait" if selected == "start" else "song_select"
		_check(receipt.get("kind") == "action" and receipt.get("accepted") == selected and receipt.get("scene") == expected,
			"Actual release and independently observed branch agree")
		_check(TitleDriver.submit_title_action(host, fresh, selected).is_empty()
			and p.saves.list_files().is_empty(), "Spent offers cannot replay, no saves touched")
		host.stop_game()

	var game := fixture.path_join("one-offer")
	_make_title_offer_fixture(game, false)
	host.save_root = fixture.path_join("one-offer-saves")
	if not host.boot_game_dir(game).ok:
		_check(false, "Boot disabled-title-button fixture")
		return
	await process_frame
	var p := host.active_player as KogadoHyMainPlayer
	var live := TitleDriver.observe_title_actions(host)
	_check(live.get("targets", {}).keys() == ["start"]
		and TitleDriver.submit_title_action(host, live, "free_play").is_empty()
		and p.app_state == p.AppState.TITLE and p.title_pressed.is_empty(),
		"Authored disabled Free Play is an absent scoped offer, not a failed dispatch")
	host.stop_game()
	if failures == before:
		_title_discovery_exercised = true
		print("HY_PORT_TITLE_DISCOVERY=PASS branches=2")


func _check_owned_pointer_continuation(host: UrgalLauncher) -> void:
	var before := failures
	var temp := DirAccess.create_temp("urgal-hy-action-continuation")
	if temp == null:
		_check(false, "Create generated continuation fixture")
		return
	var first_successor_actions := PackedStringArray()
	var saw_title_again := false
	for variant in range(2):
		var path := temp.get_current_dir().path_join("layout-%d" % variant)
		_make_title_offer_fixture(path, true, variant == 0, variant)
		host.save_root = temp.get_current_dir().path_join("saves-%d" % variant)
		if not host.boot_game_dir(path).ok:
			_check(false, "Boot the generated continuation fixture")
			return
		await process_frame
		var p := host.active_player as KogadoHyMainPlayer
		p.system_data.unlocked_bgm.assign([1, 2]) # Generated initial profile, not a player action.
		var vm := p.engine.vm
		var fb := p.framebuffer
		var forms := p._forms
		var session := OwnedPointerSession.new(host, Callable(), OwnedPointerSession.SETTLE_MS, true)
		var receipts: Array[Array] = []
		var dispatched: Array[Array] = []
		var cpu := {"seq": -1, "scene": -1, "card": 0}
		var on_release := func(scope: StringName, action: String) -> void:
			receipts.append([scope, action, fb.perf_submit_sequence])
		var on_title := func(action: String, ok: bool) -> void:
			dispatched.append([action, ok])
		var on_song := func(action: String, result: String) -> void:
			dispatched.append([action, result == "ssel_" + action])
		var on_canvas := func(seq: int, _stamp: int, image: Image) -> void:
			cpu.seq = seq
			cpu.scene = p.app_state
			var card := p.extra_ui_renderer.component_rect("TSongSelectMenu", "PanelSongTitle").position + Vector2i.ONE
			cpu.card = image.get_pixelv(card).to_rgba32()
		forms.pointer_release_received.connect(on_release)
		forms.title_pointer_dispatched.connect(on_title)
		forms.song_pointer_dispatched.connect(on_song)
		fb.canvas_submitted.connect(on_canvas)

		# No route array. Take the first unseen (state, offered action) edge.
		var visited := {}
		var reached := {}
		var last := {}
		var steps := 0
		while steps < 8:
			var offer := session.observe()
			if offer.is_empty():
				break
			var state: Dictionary = offer.state
			_check(not offer.catalog_complete and (last.is_empty() or state == last),
				"Re-observe the same rendered successor; never claim complete coverage")
			var key := JSON.stringify(state)
			var tried: PackedStringArray = visited.get(key, PackedStringArray())
			var action := ""
			for name: String in offer.candidates:
				if not tried.has(name):
					action = name
					break
			if action.is_empty():
				break
			receipts.clear()
			dispatched.clear()
			if steps == 1:
				first_successor_actions.append(action)
				var supported := PackedStringArray(p.observe_pointer_actions().get("candidates", []))
				_check(supported.has("play") and not offer.candidates.has("play"), "Do not dispatch the Play candidate")
				var refused := await session.submit(offer.ticket, "play")
				_check(refused.is_empty() and receipts.is_empty() and dispatched.is_empty(), "No input for unscoped Play")
				offer = session.observe()
				var spent_projection: RefCounted = offer.get("ticket")
				fb.present() # An unowned submit invalidates the old selector projection.
				refused = await session.submit(spent_projection, action)
				_check(refused.is_empty() and session.observe().is_empty() and receipts.is_empty()
					and p.extra_ui_renderer.captured_song_select().is_empty(), "No gesture or timing from a stale rendered offer")
				p._render_current_state()
				offer = session.observe()
				if offer.is_empty():
					_check(false, "Fresh, independently repainted selector did not recover an offer")
					break
			tried.append(action)
			visited[key] = tried
			var report := await session.submit(offer.ticket, action)
			var settled: Dictionary = report.get("state", {})
			_check(report.get("kind") == "action" and report.get("accepted") == action and not settled.is_empty(),
				"Each discovered edge has a real matched dispatch and a separately settled successor")
			if settled.is_empty():
				break
			_check(report.get("acceptance_duration_us", 0) > 0, "Measure only a verified release and settled owner")
			var expected_scope := &"title" if state.scene == "title" else &"song_select"
			_check(receipts.size() == 1 and receipts[0].slice(0, 2) == [expected_scope, action]
				and dispatched == [[action, true]] and cpu.seq > receipts[0][2] and cpu.scene == p.app_state,
				"Observe exactly one ordinary receiver and command, then new current CPU content")
			_check(host.active_player == p and p.engine.vm == vm, "Do not reboot to take a successor action")
			if settled.scene == "song_select":
				var code := p.selected_song_code()
				reached[code] = true
				var expected := Color.AQUA if code == "SR01" else Color.CORAL
				_check(settled.selection == code and not p._page_wipe.active() and cpu.card == expected.to_rgba32(),
					"The independently sampled generated card changed with the actual live selection")
			else:
				saw_title_again = true
				_check(p.app_state == p.AppState.TITLE and p.is_title_boot_ready(), "A discovered return settles on live Title")
			last = settled
			var reused := await session.submit(offer.ticket, action)
			_check(reused.is_empty() and receipts.size() == 1, "A spent offer cannot deliver a second action")
			steps += 1

		_check(steps >= 3 and reached.has("SR01") and reached.has("SR02") and p.saves.list_files().is_empty(),
			"One living session reached multiple rendered states with no save writes")
		var in_view := session.observe()
		var choices: PackedStringArray = in_view.get("candidates", PackedStringArray())
		_check(not choices.is_empty(), "The generated owner can lease a real action before remount")
		if not choices.is_empty():
			var subviewport := SubViewport.new()
			var mount := fb.get_parent()
			p.add_child(subviewport)
			var count := receipts.size()
			fb.reparent(subviewport, false)
			var moved := await session.submit(in_view.ticket, choices[0])
			_check(fb.get_viewport() == subviewport and p.get_viewport() != subviewport and not session._same_session()
				and moved.is_empty() and session.observe().is_empty() and receipts.size() == count,
				"A same-player framebuffer remounted in another viewport cannot receive an old owner's action")
			fb.reparent(mount, false)
			subviewport.free()
			p._render_current_state()
		forms.pointer_release_received.disconnect(on_release)
		forms.title_pointer_dispatched.disconnect(on_title)
		forms.song_pointer_dispatched.disconnect(on_song)
		fb.canvas_submitted.disconnect(on_canvas)
		var retired_offer := session.observe()
		choices = retired_offer.get("candidates", PackedStringArray())
		_check(not choices.is_empty(), "The restored generated owner can lease another action before retirement")
		host.stop_game()
		if not choices.is_empty():
			var retired := await session.submit(retired_offer.ticket, choices[0])
			_check(retired.is_empty() and session.observe().is_empty(), "A retired owner cannot make or spend an offer")
	_check(saw_title_again and first_successor_actions == PackedStringArray(["back", "next"]),
		"Different authored eligibility let the same walker discover different first successor edges")
	if failures == before:
		print("HY_OWNED_POINTER_CONTINUATION=PASS layouts=2")


func _run_owned_role_coverage() -> void:
	root.size = Vector2i(640, 480)
	var temp := DirAccess.create_temp("urgal-generated-role-coverage")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	_make_title_offer_fixture(game, true, true, -1, false, true, "", "", -1, {}, "identity_open")
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		quit(2)
		return
	var p := host.active_player as KogadoHyMainPlayer
	var audio := p.audio_mgr
	var voice := audio.voice_player
	var source := FileAccess.get_sha256(game.path_join("FixtureRuntime.exe"))
	var session := OwnedPointerSession.new(host, Callable(), 7000, false, false, false, false,
		true, Callable(), Callable(), true, false, false, source)
	var observer_script := preload("res://tools/runtime_compare/drivers/hy_action_events.gd")
	var offer := {}
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline and offer.is_empty():
		offer = session.observe()
		if offer.is_empty():
			await process_frame
	var title := true
	var tested := 0
	for variant: String in ["healthy", "attach_alias", "accept_alias", "finish_alias", "detach_aba", "manager", "legacy", "freed"]:
		var role_enabled := variant != "legacy"
		var observer := observer_script.new()
		if variant == "attach_alias":
			audio.voice_player = audio.se_player
		observer.attach(p, func(): return host.active_player == p, true, role_enabled)
		audio.voice_player = voice
		if variant == "accept_alias":
			audio.voice_player = audio.se_player
		observer.accepted()
		audio.voice_player = voice
		var action := "ttitlemenu.btnconfig" if title else "tconfigmenu.btnexit"
		var receipt := await session.submit(offer.get("ticket"), action)
		_check(receipt.get("kind") == "action" and receipt.get("accepted") == action,
			"Ordinary generated Config action closes before role coverage proof")
		var replacement: HyAudioManager
		if variant == "finish_alias":
			audio.voice_player = audio.se_player
		if variant == "detach_aba":
			audio.remove_child(voice)
			audio.add_child(voice)
		if variant in ["manager", "legacy"]:
			replacement = HyAudioManager.new()
			p.audio_mgr = replacement
		if variant == "freed":
			voice.free()
			voice = AudioStreamPlayer.new()
			audio.add_child(voice)
			audio.voice_player = voice
		var packet: Dictionary = observer.finish(p.framebuffer.perf_submit_sequence)
		p.audio_mgr = audio
		audio.voice_player = voice
		if replacement != null:
			replacement.free()
		observer.detach()
		_check(packet.get("status") == ("unverified" if variant == "manager" else "observed"),
			"Retain independent symbolic coverage except actual manager loss: " + variant)
		if variant == "healthy":
			_check(packet.get("roles") == {"status": "observed", "starts": []}, "Same empty role window is observed")
		elif variant == "legacy":
			_check(not packet.has("roles"), "The legacy symbolic-only receipt is unchanged")
		else:
			_check(packet.get("roles") == {"status": "unverified"}, "Unqualified role owner cannot certify silence: " + variant)
		if receipt.get("kind") != "action":
			break
		offer = session.observe()
		title = not title
		tested += 1
	_check(tested == 8, "All independent generated role ownership controls ran")
	host.stop_game()
	host.free()
	await process_frame
	temp = null
	if failures == 0:
		print("HY_OWNED_ROLE_SCOPE=PASS cases=8")
	quit(0 if failures == 0 else 1)


func _run_owned_slider_fields() -> void:
	root.size = Vector2i(640, 480)
	var temp := DirAccess.create_temp("urgal-generated-slider-fields")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	_make_title_offer_fixture(game, true, true, -1, false, true, "", "", -1, {}, "identity_open")
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		quit(2)
		return
	var source := FileAccess.get_sha256(game.path_join("FixtureRuntime.exe"))
	var session := OwnedPointerSession.new(host, Callable(), 7000, false, false, false, false,
		true, Callable(), Callable(), true, false, false, source, true)
	var offer := {}
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		offer = session.observe()
		if not offer.is_empty():
			break
		await process_frame
	var entered := await session.submit(offer.get("ticket"), "ttitlemenu.btnconfig")
	_check(entered == {"kind": "action", "accepted": "ttitlemenu.btnconfig", "state": {"scene": "config"}},
		"Generated ordinary Config entry before track discovery")
	offer = session.observe()
	var expected := {"tconfigmenu.bgmvslider": [25, 75, 100, false],
		"tconfigmenu.voicevslider": [25, 75, 100, false], "tconfigmenu.sevslider": [25, 75, 100, false],
		"tconfigmenu.rearvslider": [25, 75, 100, false], "tconfigmenu.speedslider": [75, 25, 100, true],
		"tconfigmenu.mesboxslider": [25, 75, 100, false], "tconfigmenu.askipslider": [1250, 3750, 5000, false],
		"tconfigmenu.mainvslider": [25, 75, 100, false], "tconfigmenu.keyvslider": [25, 75, 100, false]}
	var offered := []
	for action: String in offer.get("candidates", PackedStringArray()):
		if action.ends_with("slider"):
			offered.append(action)
	_check(offered.size() == 9 and offered.all(func(name): return expected.has(name)), "All nine actual authored track identities")
	var stale: RefCounted = offer.get("ticket")
	offer = session.observe()
	_check((await session.submit(stale, "tconfigmenu.bgmvslider")).is_empty(), "Stale panel lease cannot dispatch")
	var count := 0
	for action: String in offered:
		if not offer.get("candidates", PackedStringArray()).has(action):
			_check(false, "Real current track vanished")
			break
		var receipt := await session.submit(offer.ticket, action)
		var value: Dictionary = receipt.get("control_value", {})
		_check(receipt.get("kind") == "action" and receipt.get("accepted") == action \
			and receipt.get("state") == {"scene": "config"} and [value.get("down"), value.get("move"),
				value.get("maximum"), value.get("inverse")] == expected[action], "Actual owned track " + action)
		if receipt.get("kind") != "action":
			break
		count += 1
		offer = session.observe()
	_check(count == 9, "Nine actual press/held motion/release receipts")
	var exited := await session.submit(offer.get("ticket"), "tconfigmenu.btnexit")
	_check(exited == {"kind": "action", "accepted": "tconfigmenu.btnexit", "state": {"scene": "title"}},
		"Ordinary Exit still follows all tracks without a stuck capture")
	host.stop_game()
	host.free()
	await process_frame
	temp = null
	if failures == 0:
		print("HY_OWNED_SLIDER_FIELDS=PASS actions=9")
	quit(0 if failures == 0 else 1)


# Synthetic records are created only in this generated test, via the
# production score API. The ordinary owned child remains fresh-save-only.
func _run_owned_ranking_fields() -> void:
	root.size = Vector2i(640, 480)
	var temp := DirAccess.create_temp("urgal-generated-ranking-fields")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	_make_title_offer_fixture(game, true, true, -1, false, true, "", "", -1, {}, "identity_ranking")
	for i in range(12):
		var code := "AA%02d" % (i + 1)
		var song := game.path_join("Song").path_join(code)
		DirAccess.make_dir_recursive_absolute(song)
		RankingFixture._pack(song.path_join("Song.pak"), {
			"SONG.ID": ("Ver1.02\r\n%s\r\n-\r\n-\r\n-\r\n-\r\n-\r\n-\r\n" % code).to_ascii_buffer(),
			"songname.png": UrgalSurface.new(172, 32, Color.CORAL).image.save_png_to_buffer()})
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		quit(2)
		return
	var player := host.active_player as KogadoHyMainPlayer
	for i in range(12):
		var code := "AA%02d" % (i + 1)
		_check(player.system_data.record_song_score(code, 1, 100 + i), "Generated Normal score")
	_check(player.system_data.record_song_score("AA01", 0, 10), "Generated Easy score")
	_check(player.system_data.record_song_score("AA02", 2, 15), "Generated Hard score")
	var source := FileAccess.get_sha256(game.path_join("FixtureRuntime.exe"))
	var session := OwnedPointerSession.new(host, Callable(), 7000, false, false, false, false,
		true, Callable(), Callable(), true, false, false, source)
	var offer := {}
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		offer = session.observe()
		if not offer.is_empty():
			break
		await process_frame
	var actions := [
		["ttitlemenu.btnranking", "rank_1_page_0_of_2"],
		["tsongrankingmenu.btnfwd", "rank_1_page_1_of_2"],
		["tsongrankingmenu.btnback", "rank_1_page_0_of_2"],
		["tsongrankingmenu.btneasy", "rank_0_page_0_of_2"],
		["tsongrankingmenu.btnfwd", "rank_0_page_1_of_2"],
		["tsongrankingmenu.btnhard", "rank_2_page_0_of_2"],
		["tsongrankingmenu.btnexit", ""]]
	for step in actions.size():
		var action: String = actions[step][0]
		var selection: String = actions[step][1]
		if offer.is_empty() or not offer.get("candidates", PackedStringArray()).has(action):
			_check(false, "Current Ranking component not offered: " + action)
			break
		if step == 1:
			_check(not offer.candidates.has("tsongrankingmenu.btnnormal") and not offer.candidates.has("tsongrankingmenu.btnback"),
				"Selected callback/no-op and disabled edge have no raw command")
		if step == 2:
			_check(not offer.candidates.has("tsongrankingmenu.btnfwd"), "Terminal page cannot navigate farther")
		var receipt := await session.submit(offer.ticket, action)
		var state := {"scene": "title"} if selection.is_empty() else {"scene": "ranking", "selection": selection}
		_check(receipt == {"kind": "action", "accepted": action, "state": state}, "Actual Ranking release: " + action)
		if receipt.get("kind") != "action":
			break
		offer = session.observe()
	_check(player.config_state.rank == 1, "Local Ranking tabs preserve configured difficulty")
	_check(player.app_state == player.AppState.TITLE and not offer.is_empty() and offer.state == {"scene": "title"},
		"Actual Wait/Noise terminal unlocks Title")
	host.stop_game()
	host.free()
	await process_frame
	temp = null
	if failures == 0:
		print("HY_OWNED_RANKING_FIELDS=PASS actions=7")
	quit(0 if failures == 0 else 1)


func _check_stale_rhythm_offer(host: UrgalLauncher) -> void:
	var before := failures
	var temp := DirAccess.create_temp("urgal-hy-stale-rhythm")
	if temp == null:
		_check(false, "Generated stale Play setup")
		return
	var fixture := temp.get_current_dir()
	var game := fixture.path_join("game")
	_make_title_offer_fixture(game, true, true, 0, false, true, "ready")
	host.save_root = fixture.path_join("saves")
	if not host.boot_game_dir(game).ok:
		_check(false, "Generated stale Play launch")
		return
	var p := host.active_player as KogadoHyMainPlayer
	p.system_data.unlock_bgm(2) # A second generated track for the stale-identity control.
	var session := OwnedPointerSession.new(host, Callable(), 55000, false, false, false, false, true)
	var offer := {}
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		offer = session.observe()
		if not offer.is_empty():
			break
		await process_frame
	if not offer.is_empty():
		await session.submit(offer.get("ticket"), "free_play")
		var play := session.observe()
		if not play.is_empty() and play.candidates.has("play"):
			var old := p.selected_song_code()
			var request := p._performance._request
			for down in [true, false]:
				var event := InputEventKey.new()
				event.keycode = KEY_RIGHT
				event.pressed = down
				root.push_input(event, true)
			var refused := await session.submit(play.ticket, "play")
			_check(p.selected_song_code() != old and refused.is_empty() and p._performance._request == request,
				"A fresh ordinary Next changes identity; stale Play must not retarget or dispatch")
			# The ordinary Wait fades for 32 Hy ticks even after a quick decode.
			# Close this diagnostic early, with a real normal Wait submission.
			var current := session.observe()
			var predecessor := p.framebuffer.perf_submit_sequence
			session._settle_ms = 120
			var loading := await session.submit(current.get("ticket"), "play")
			_check(loading == {"kind": "incomplete", "accepted": "play", "reason": "successor_unobserved"}
				and p.framebuffer.perf_submit_sequence > predecessor and p._performance.pending
				and p._performance._wait != null and p._performance._wait.fading() and session.observe().is_empty(),
				"A live Wait canvas after the ordinary Play release is not a rhythm-ready successor")
		else:
			_check(false, "Expected moved authored Play target")
	else:
		_check(false, "Expected current Title offer")
	host.stop_game()
	if failures == before:
		print("HY_OWNED_RHYTHM_NEGATIVES=PASS stale_selection pending_wait")


func _check_typed_rhythm_outputs() -> void:
	var baseline := {"status": "observed", "note_motion": "bounced", "treble": "animated",
		"upper_art": "matched_samples", "software_mix": "nonquiet", "key_voice": "started"}
	var admitted := RhythmWindow.admit_outputs(baseline)
	_check(admitted.size() == 5 and not admitted.has("status"), "Only closed typed rhythm domains are admitted")
	var stationary := baseline.merged({"note_motion": "stationary"}, true)
	_check(RhythmWindow.admit_outputs(stationary).get("note_motion") != admitted.get("note_motion"),
		"Known stationary output must differ from an observed bounce")
	var unknown := baseline.merged({"note_motion": "unverified"}, true)
	_check(RhythmWindow.admit_outputs(unknown).size() == 4 and not RhythmWindow.admit_outputs(unknown).has("note_motion"),
		"Unverified movement is neither missing nor equal")
	for bad in [baseline.merged({"status": "not_run"}, true), baseline.merged({"selection": "fixture"}),
			baseline.merged({"note_motion": false}, true), baseline.merged({"software_mix": "unrecognized"}, true)]:
		_check(RhythmWindow.admit_outputs(bad).is_empty(), "Malformed rhythm observation cannot leak a valid suffix")
	_check(RhythmWindow._clock_stop(100, 100, 19, 20, 18, 1) == "wall_budget"
		and RhythmWindow._clock_stop(99, 100, 20, 20, 19, 1) == "progress_budget"
		and RhythmWindow._clock_stop(99, 100, 18, 20, 19, 1) == "clock_regressed"
		and RhythmWindow._clock_stop(1301, 2000, 18, 20, 18, 1) == "clock_stalled"
		and RhythmWindow._clock_stop(1301, 2000, 19, 20, 18, 1).is_empty(), "Exact elapsed budgets and live PCM progression")
	_check(RhythmWindow.admit_refusal({"status": "not_run", "reason": "candidate_stale"}) == "candidate_stale"
		and RhythmWindow.admit_refusal({"status": "not_run", "reason": "other/path"}).is_empty()
		and RhythmWindow.admit_refusal({"status": "not_run", "reason": "candidate_stale", "raw": 1}).is_empty(),
		"Only finite closed rhythm refusal labels cross admission")
	_check_post_hit_clock_guard()
	_check_post_hit_commit_guard()
	_check_clef_prefix_guard()


func _check_clef_prefix_guard() -> void:
	var base := PackedInt32Array()
	var neutral_layer := PackedInt32Array()
	var onset := PackedInt32Array()
	var decay := PackedInt32Array()
	var decay_layer := PackedInt32Array()
	var ink := 0x083719ff
	var backdrop := 0x000000ff
	for i in 12:
		base.append(ink if i < 4 else backdrop)
		neutral_layer.append(ink if i < 4 else 0)
		onset.append(ink)
		decay.append(ink if i < 8 else backdrop)
		decay_layer.append(ink if i < 8 else 0)
	var frames: Array[Array] = []
	for i in 5:
		frames.append([i, 6 if i < 4 else 5, onset if i < 4 else decay, onset if i < 4 else decay_layer])
	_check(RhythmWindow._proved_clef_prefix(base, neutral_layer, 6, frames),
		"Five consecutive owned visual opportunities with two projected nonneutral CPU poses can prove only the clef prefix")
	var logical_only: Array[Array] = frames.duplicate(true)
	logical_only[4][2] = onset
	var skip: Array[Array] = frames.duplicate(true)
	skip[3][0] = 4
	var wrong_ink: Array[Array] = frames.duplicate(true)
	wrong_ink[4][2] = PackedInt32Array([1,2,3,4,5,6,7,8,9,10,11,12])
	_check(not RhythmWindow._proved_clef_prefix(base, neutral_layer, 6, logical_only)
		and not RhythmWindow._proved_clef_prefix(base, neutral_layer, 6, skip)
		and not RhythmWindow._proved_clef_prefix(base, neutral_layer, 6, wrong_ink)
		and not RhythmWindow._proved_clef_prefix(base, PackedInt32Array(), 6, frames)
		and not RhythmWindow._proved_clef_prefix(base, neutral_layer, 5, frames),
		"Missing baseline backing, skipped age, unsupported onset, logical-only decay or unrelated raster are not clef evidence")


func _check_post_hit_commit_guard() -> void:
	const M := preload("res://engines/kogado_hy/musicu_controller.gd")
	var pcm := 100_000
	var start := pcm + M.WIN_BAD
	_check(RhythmWindow._post_commit_issue(M.Judgment.MISS, 0, pcm, pcm - 1, start, true).is_empty()
		and RhythmWindow._post_commit_issue(M.Judgment.MISS, 0, pcm, pcm, start, true) == "post_hit_miss_interference"
		and RhythmWindow._post_commit_issue(M.Judgment.MISS, 0, pcm, pcm - 1, start - 1, true) == "post_hit_miss_interference"
		and RhythmWindow._post_commit_issue(M.Judgment.MISS, 0, pcm, pcm - 1, start, false) == "post_hit_miss_interference"
		and RhythmWindow._post_commit_issue(M.Judgment.BAD, 0, pcm, pcm - 1, start, true) == "post_hit_competing_commit"
		and RhythmWindow._post_commit_issue(M.Judgment.MISS, 1, pcm, pcm - 1, start, true) == "post_hit_competing_commit",
		"Only a zero-score elapsed later MISS can keep a complete target trace")


func _check_post_hit_clock_guard() -> void:
	var witness := RhythmWindow.new()
	witness._deadline_ms = 2000
	witness._end_cursor = 300
	witness._hit_cursor = 50
	witness._paint_cursor = 50
	_check(witness._sample_clock(10, 50) and witness._sample_clock(13, 51)
		and witness._post_clock_issue() == "post_hit_clock_unobserved", "A live clock tick without a later CPU paint is not evidence")
	witness._paint_cursor = 51
	_check(witness._post_clock_issue().is_empty(), "A monotonic later submitted cursor can qualify")
	_check(not witness._sample_clock(14, 49) and not witness._sample_clock(16, 54)
		and witness._post_clock_issue() == "clock_regressed", "Later advances never erase a post-hit rewind")
	var stalled := RhythmWindow.new()
	stalled._deadline_ms = 2000
	stalled._end_cursor = 300
	_check(stalled._sample_clock(10, 50) and stalled._sample_clock(1309, 50)
		and not stalled._sample_clock(1310, 50) and stalled._post_clock_issue() == "clock_stalled",
		"Same progress watchdog applies across the post-hit boundary")


func _run_rhythm_window_fixture(expected: String) -> void:
	if expected not in ["bounced", "stationary", "unchanged_clef", "missing_upper_art", "quiet_mix", "unknown_glyph", "next_note", "post_hit"]:
		quit(2)
		return
	root.size = Vector2i(640, 480)
	# Real process/mixer clocks, no artificial ticks; cap the fixture's
	# CPU load so it doesn't erase its own 30 Hz observability window.
	Engine.max_fps = 60
	var host := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(host)
	_check_typed_rhythm_outputs()
	await _check_live_rhythm_window(host, expected)
	host.free()
	# Early refusal can exit before Dummy retires its stopped WAV. Let
	# the normal mixer drain after the fixture, outside all observations.
	await create_timer(0.12).timeout
	quit(0 if failures == 0 else 1)


# Deliberate controls happen only after the fixture's real viewport hit.
func _perturb_rhythm_post(mode: String) -> void:
	if mode == "live_post_paint_gap":
		OS.delay_msec(int(RhythmWindow.MAX_GAP_US / 1000) + 30)
		return
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE if mode == "live_post_owner" else KEY_A
	event.physical_keycode = event.keycode
	event.unicode = 0 if mode == "live_post_owner" else "a".unicode_at(0)
	event.pressed = true
	root.push_input(event, true)
	var up := event.duplicate() as InputEventKey
	up.pressed = false
	root.push_input(up, true)


func _check_live_rhythm_window(host: UrgalLauncher, expected := "bounced") -> void:
	var modes := ["live", "live_alt"]
	if expected == "next_note":
		modes = ["live_long", "live_overlap", "live_skip_overlap", "live_hidden", "live_far", "live_stale"]
	elif expected == "post_hit":
		modes = ["live_post_late_miss", "live_post_flat_clef", "live_post_early_miss", "live_post_extra_key",
			"live_post_paint_gap", "live_post_owner", "live_overlap"]
	var stops := {"live_overlap": "note_overlap", "live_hidden": "note_projection_unobserved",
		"live_far": "progress_budget", "live_stale": "candidate_stale",
		"live_post_early_miss": "post_hit_miss_interference", "live_post_extra_key": "post_hit_competing_input",
		"live_post_paint_gap": "post_hit_paint_gap", "live_post_owner": "post_hit_owner_changed"}
	for mode: String in modes:
		var temp := DirAccess.create_temp("urgal-owned-rhythm-live")
		if temp == null:
			_check(false, "Generated live rhythm fixture")
			return
		var game := temp.get_current_dir().path_join("game")
		host.save_root = temp.get_current_dir().path_join("saves")
		_make_title_offer_fixture(game, true, true, 0, false, true, mode + ("_unknown_glyph" if expected == "unknown_glyph" else ""))
		if not host.boot_game_dir(game).ok:
			_check(false, "Generated live rhythm launcher")
			return
		var witness := RhythmWindow.new()
		var seen := {"calls": 0, "bound": 0, "keys": 0, "lead": 0, "interfered": false,
			"hits": 0, "misses": 0, "late": false, "target": -1, "before_miss": []}
		var capture := func(player_session: OwnedPointerSession) -> Dictionary:
			seen.calls += 1
			_check(player_session._busy and player_session._settled_state().get("scene") == "rhythm_ready",
				"Optional rhythm receipt must begin inside its verified ordinary Play action")
			var chart := player_session._engine.musicu
			var started := chart.current_pcm_pos
			var key := func(_symbol: String, _stamp: int) -> void:
				seen.keys += 1
			var bound := func() -> void:
				seen.bound += 1
				seen.lead = chart.current_pcm_pos - started
				if mode == "live_stale":
					# Competing ordinary viewport input consumes the exact
					# selected note before the witness can use the binding.
					var event := InputEventKey.new()
					event.keycode = witness._key.to_upper().unicode_at(0) as Key
					event.unicode = witness._key.unicode_at(0)
					event.pressed = true
					root.push_input(event, true)
					var up := event.duplicate() as InputEventKey
					up.pressed = false
					root.push_input(up, true)
					seen.interfered = witness._row.judged
			var commit := func(pcm: int, _symbol: String, tier: int, points: int, _stamp: int) -> void:
				if tier == HyMusicuController.Judgment.MISS:
					seen.misses += 1
					seen.late = pcm > seen.target
					seen.before_miss = witness._poses.duplicate()
				elif tier in [HyMusicuController.Judgment.GOOD, HyMusicuController.Judgment.GREAT] and points > 0:
					seen.hits += 1
					seen.target = pcm
					if mode in ["live_post_extra_key", "live_post_paint_gap", "live_post_owner"]:
						_perturb_rhythm_post.call_deferred(mode)
			chart.key_received.connect(key)
			if expected == "post_hit":
				chart.note_committed.connect(commit)
			witness.candidate_bound.connect(bound)
			var media := await witness.capture(player_session)
			witness.candidate_bound.disconnect(bound)
			chart.key_received.disconnect(key)
			if expected == "post_hit":
				chart.note_committed.disconnect(commit)
			return media
		var session := OwnedPointerSession.new(host, Callable(), 7000, false, false, false, false,
			true, Callable(), capture)
		var offer := {}
		var deadline := Time.get_ticks_msec() + 5000
		while Time.get_ticks_msec() < deadline:
			offer = session.observe()
			if not offer.is_empty():
				break
			await process_frame
		var visits := {}
		var played := {}
		for _step in 8:
			if offer.is_empty() or offer.candidates.is_empty():
				break
			# Generic fresh-offer policy; never synthesize a missing control.
			var action: String = offer.candidates[0]
			for candidate: String in offer.candidates:
				if candidate == "play" or action != "play" and int(visits.get(candidate, 0)) < int(visits.get(action, 0)):
					action = candidate
			var result := await session.submit(offer.ticket, action)
			if action == "play":
				played = result
				break
			if result.get("kind") != "action":
				break
			_check(not result.has("rhythm_window"), "No rhythm sidecar outside ordinary Play")
			visits[action] = int(visits.get(action, 0)) + 1
			offer = session.observe()
		if mode == "live_post_owner":
			_check(played.get("kind") == "incomplete" and played.get("accepted") == "play"
				and played.get("reason") == "successor_unobserved" and not played.has("state") and seen.calls == 1,
				"An ordinary Escape that retires the owner cannot certify a ready successor")
		else:
			_check(played.get("kind") == "action" and played.get("accepted") == "play"
				and played.get("state", {}).get("scene") == "rhythm_ready" and seen.calls == 1,
				"Same owner must stay live through the Play-sidecar return")
		var observed: Dictionary = played.get("rhythm_window", {})
		var wanted := {"status": "observed", "note_motion": "stationary" if expected == "stationary" else "bounced",
			"treble": "unchanged_samples" if expected == "unchanged_clef" else "animated",
			"upper_art": "different_samples" if expected == "missing_upper_art" else "matched_samples",
			"software_mix": "quiet_prefix" if expected == "quiet_mix" else "nonquiet", "key_voice": "started"}
		var stop: String = "glyph_source_unavailable" if expected == "unknown_glyph" else stops.get(mode, "")
		if not stop.is_empty():
			wanted = {"status": "not_run", "reason": stop}
		var late_miss := mode in ["live_post_late_miss", "live_post_flat_clef"]
		if late_miss:
			wanted["treble"] = "animated_prefix" if mode == "live_post_late_miss" else "unverified"
		var domains := 0 if not stop.is_empty() else (4 if mode == "live_post_flat_clef" else 5)
		var admitted := RhythmWindow.admit_outputs(observed)
		var matched := observed == wanted and admitted.size() == domains and RhythmWindow.admit_refusal(observed) == stop
		if late_miss:
			matched = matched and admitted.has("treble") == (mode == "live_post_late_miss") \
				and seen.hits == 1 and seen.misses == 1 and seen.late \
				and seen.before_miss == [16, 12, 8, 4, 0] and seen.keys == 1 and seen.bound == 1
		elif mode == "live_post_early_miss":
			matched = matched and seen.hits == 1 and seen.misses == 1 and not seen.late \
				and seen.before_miss.size() < 5 and seen.keys == 1 and seen.bound == 1
		elif mode.begins_with("live_post_"):
			matched = matched and seen.hits == 1 and seen.misses == 0 and seen.bound == 1 \
				and seen.keys == (2 if mode == "live_post_extra_key" else 1)
		elif mode == "live_stale":
			matched = matched and seen.interfered and seen.keys == 1 and seen.bound == 1
		elif not stop.is_empty():
			matched = matched and seen.keys == 0 and seen.bound == 0
		else:
			matched = matched and seen.keys == 1 and seen.bound == 1
			if mode in ["live_long", "live_skip_overlap"]:
				matched = matched and int(seen.lead) > 2 * HyMusicuController.AUDIO_UNITS_PER_SEC
		_check(matched, "Generated live rhythm window %s: %s (expected %s; ingresses %s, hits %s, misses %s)" %
			[mode, observed, wanted, seen.keys, seen.hits, seen.misses])
		if matched:
			print("HY_OWNED_RHYTHM_WINDOW=PASS ", mode, " ", expected)
		host.stop_game()
		await process_frame


func _check_owned_story_waits(host: UrgalLauncher) -> void:
	var before := failures
	var temp := DirAccess.create_temp("urgal-owned-story-waits")
	if temp == null:
		_check(false, "Create generated story wait fixture")
		return
	var game := temp.get_current_dir().path_join("game")
	_make_title_offer_fixture(game, true, false)
	# A paced first line gives a reveal-only click before the first true wait.
	var script := PackedByteArray([1,0,0,0,0,0,0x45,0, 0x42,0, 1,0,1,0,0,0, 0x40,0, 0x49,0, 3,0,0,0,0,0])
	script.encode_u32(2, 1500)
	script.encode_s32(22, -12)
	_write_pack(game.path_join("Script.pak"), "a01", _fixture_script(true, "Repeat.", script))
	host.save_root = temp.get_current_dir().path_join("saves")
	if not host.boot_game_dir(game).ok:
		_check(false, "Boot owned generated story")
		return
	await process_frame
	var player := host.active_player as KogadoHyMainPlayer
	var vm := player.engine.vm
	var fb := player.framebuffer
	# A diagnostic cannot replace an already installed probe or leave it behind.
	var existing := RefCounted.new()
	var perf_sample_before := fb.perf_sample
	player.perf_probe = existing
	var detail := DialogueWitness.new()
	detail.attach(player, vm, func() -> bool: return true)
	_check(player.perf_probe == existing, "Do not replace existing performance observer")
	detail.detach()
	_check(player.perf_probe == existing and fb.perf_sample == perf_sample_before, "Preserve existing observer on detach")
	player.perf_probe = null
	var owned_detail := DialogueWitness.new()
	owned_detail.attach(player, vm, func() -> bool: return true)
	_check(player.perf_probe == owned_detail and fb.perf_sample, "Own only an unoccupied performance observer")
	owned_detail.detach()
	_check(player.perf_probe == null and fb.perf_sample == perf_sample_before, "Restore prior framebuffer sample mode")
	var session := OwnedPointerSession.new(host, Callable(), 1800, false, false, true)
	var consumes: Array[int] = []
	var record := func(epoch: int) -> void: consumes.append(epoch)
	vm.click_wait_consumed.connect(record)
	var start := TitleDriver.observe_title_actions(host)
	_check(TitleDriver.submit_title_action(host, start, "start").get("accepted") == "start", "Real start")
	var deadline := Time.get_ticks_msec() + 5000
	while not vm.revealing_text and Time.get_ticks_msec() < deadline:
		await process_frame
	var reveal_offer := session.observe()
	_check(vm.revealing_text and not reveal_offer.get("candidates", PackedStringArray()).has("advance"),
		"An unfinished reveal cannot offer a click-wait successor")
	if vm.revealing_text:
		var rect := player.surface_renderer.subwin_rect("MesText")
		var logical := rect.get_center()
		_check(player.surface_renderer.hit_test_avg(logical, player.build_avg_render_state()).get("type") == "advance",
			"Generated reveal uses the actual background hit")
		_click(fb, Vector2(logical))
		_check(consumes.is_empty(), "Reveal-only click must not consume a wait epoch")
	deadline = Time.get_ticks_msec() + 5000
	var offer := session.observe()
	while not offer.get("candidates", PackedStringArray()).has("advance") and Time.get_ticks_msec() < deadline:
		await process_frame
		offer = session.observe()
	_check(offer.get("candidates", PackedStringArray()).has("advance"), "Fresh full CPU-painted wait offers advance")
	if offer.get("candidates", PackedStringArray()).has("advance"):
		fb.present()
		var stale := await session.submit(offer.ticket, "advance")
		_check(stale.is_empty() and consumes.is_empty(), "Bare CPU redraw invalidates prior offer without a press")
		player._render_current_state()
		offer = session.observe()
		_check(offer.get("candidates", PackedStringArray()).has("advance"), "Normal fresh repaint restores offer")
		if offer.get("candidates", PackedStringArray()).has("advance"):
			# Detach only when a real down consumes a wait: no successor evidence
			# even though the live player will continue to render normally.
			var remove := func(_epoch: int) -> void: session.detach_story()
			vm.click_wait_consumed.connect(remove)
			var report := await session.submit(offer.ticket, "advance")
			vm.click_wait_consumed.disconnect(remove)
			_check(report.get("kind") == "incomplete" and consumes.size() == 1,
				"Accepted down without a fresh bound CPU submission cannot seal or repeat")
	session.detach_story()
	vm.click_wait_consumed.disconnect(record)
	host.stop_game()
	await process_frame
	_check(not is_instance_valid(player), "Dispose the actual story owner")
	if failures == before:
		print("HY_OWNED_STORY_WAIT_NEGATIVES=PASS")


func _check_owned_refused_mode_release(host: UrgalLauncher) -> void:
	var before := failures
	var temp := DirAccess.create_temp("urgal-owned-refused-mode")
	if temp == null:
		_check(false, "Create refused Mode release fixture")
		return
	var folder := temp.get_current_dir()
	var colors := [Color.BLUE, Color.ORANGE, Color.GREEN, Color.OLIVE, Color.TEAL, Color.RED, Color.GRAY]
	var strip := UrgalSurface.new(17, 119).image
	for tile in colors.size():
		strip.fill_rect(Rect2i(0, 17 * tile, 17, 17), colors[tile])
	var atlas := strip.save_png_to_buffer()
	var body := "010000000000450001000100000040004900010003000000640049000f00".hex_decode()
	var checked := 0
	for with_down in ["skip", "auto"]:
		var game := folder.path_join(with_down)
		_make_title_offer_fixture(game, true, false, 0, false, true, "", "", -1,
			{"MesSkip": atlas, "MesAuto": atlas})
		_write_pack(game.path_join("Script.pak"), "a01", ChoiceFixture._script_image(body, ["Before the stage."]))
		var form := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")._fallback()
		form["class"] = "TSubWinUnit"
		for node: Dictionary in form.children:
			var action: String = {"MesAutoClick": "auto", "MesSkipClick": "skip"}.get(node.props.get("OnClick"), "")
			if not action.is_empty():
				node.props.merge({"PatDown": int(action == with_down), "OffsetX": node.props.OffsetX - 59}, true)
		var stream := FileAccess.open(game.path_join("FixtureRuntime.exe"), FileAccess.READ_WRITE)
		stream.seek_end()
		stream.store_buffer(TitleFixture.serialize(form))
		stream.close()

		host.save_root = folder.path_join("saves-" + with_down)
		if not host.boot_game_dir(game).ok:
			_check(false, "Boot ordinary authored Mode release fixture")
			continue
		await process_frame
		var owner := OwnedPointerSession.new(host, Callable(), 2000, false, false, true)
		var player := owner._player
		var fb := owner._fb
		var vm := owner._vm
		var ui := player.surface_renderer._avg_panels()
		var receipts: Array[int] = []
		var delivered := {"seq": -1, "image": null, "uploads": 0}
		vm.click_wait_consumed.connect(func(epoch: int) -> void: receipts.append(epoch))
		fb.canvas_submitted.connect(func(seq: int, _stamp: int, image: Image) -> void:
			delivered.seq = seq
			delivered.image = image.duplicate())
		fb.texture.changed.connect(func() -> void: delivered.uploads += 1)
		var start := owner.observe()
		var started := await owner.submit(start.get("ticket"), "start")
		var wait := owner._story_offer()
		if started.get("kind") != "action" or wait.is_empty() or not ui.authored:
			_check(false, "Ordinary Start must settle an authored visible wait")
			host.stop_game()
			continue
		var bindings := {}
		for id: String in ui.buttons:
			if ui.buttons[id] in ["auto", "skip"] and ui._painted_buttons.has(ui.buttons[id]):
				bindings[id] = ui.buttons[id]
		var targets := player.extra_ui_renderer._form_release_targets(ui.tree, fb, bindings)
		if targets.size() != 2:
			_check(false, "Real currently painted Skip/Auto targets")
			host.stop_game()
			continue
		var allowed: Vector2 = targets[with_down][1]
		for selected: bool in [true, false]:
			TitleDriver._title_button(root, allowed, true)
			var seq := fb.perf_submit_sequence
			TitleDriver._title_button(root, allowed, false)
			_check((player.avg_skip_mode if with_down == "skip" else player.avg_auto_mode) == selected \
				and fb.perf_submit_sequence == seq + 1 and receipts.is_empty() and vm.waiting_click,
				"Allowed release toggles once and publishes once without advancing")
		var advance: Vector2 = owner._story_offer().targets.advance[1]
		TitleDriver._title_button(root, advance, true)
		TitleDriver._title_button(root, advance, false)
		_check(vm.waiting_stage and player.surface_renderer.is_transition_active() and receipts == [1],
			"Ordinary wait input enters a real authored Stage holding dispatch")
		var pc := vm.pc
		var phase := player.avg_transition_elapsed
		var around := player.extra_ui_renderer._form_release_targets(ui.tree, fb, bindings)
		if around == targets:
			for action: String in around:
				var point: Array = around[action]
				var id: String = bindings.find_key(action)
				TitleDriver._title_button(root, point[1], true)
				var sequence := fb.perf_submit_sequence
				var uploads: int = delivered.uploads
				var expected: Image = delivered.image.duplicate()
				var change: bool = action == with_down
				_check(ui.tree.capture == id and expected.get_pixelv(point[0]) == colors[5 if change else 1],
					"Real down owns its DFM control and paints the authored tile")
				expected.fill_rect(ui.tree.rect(id), colors[1])
				TitleDriver._title_button(root, point[1], false)
				_check(ui.tree.capture.is_empty() and not player.avg_auto_mode and not player.avg_skip_mode \
					and vm.waiting_stage and vm.pc == pc and receipts == [1] and player.avg_transition_elapsed == phase,
					"Refused matching release retires capture without switching mode, time, or VM wait")
				_check(delivered.seq == sequence + int(change) and delivered.uploads == uploads + int(change) \
					and delivered.image.get_data() == expected.get_data(),
					"Only a stale real Down tile publishes the restored full composite")
				var settled := fb.perf_submit_sequence
				TitleDriver._title_button(root, point[1], false)
				_check(fb.perf_submit_sequence == settled and receipts == [1],
					"A release without native capture cannot repaint or advance")
				checked += 1
		owner.detach_story()
		host.stop_game()
	_check(checked == 4, "Both real mode receivers and both no-PatDown controls exercised")
	temp = null
	_check(not DirAccess.dir_exists_absolute(folder), "Refused Mode generated profiles retire")
	if failures == before:
		print("HY_OWNED_REFUSED_MODE_RELEASE=PASS changed=2 unchanged=2")


func _check_owned_start_phases(host: UrgalLauncher) -> void:
	var before := failures
	var pairs := StartWitness.PhasePairs.new()
	pairs.sample(3, 10, "script_timer")
	pairs.sample(4, 30, "script_timer")
	pairs.sample(6, 65, "script_timer")
	pairs.sample(7, 80, "text_reveal")
	pairs.sample(8, 100, "text_reveal")
	_check(pairs.wall_us == {"script_timer": 20, "text_reveal": 20} and pairs.largest_gap_us == 35
		and pairs.skipped_pairs == 1, "Do not attribute a skipped delivery or cross-phase interval")
	pairs.sample(9, 99, "text_reveal")
	_check(not pairs.valid, "Reject backwards process timestamps")
	for variant in range(4):
		var temp := DirAccess.create_temp("urgal-hy-start-phase-")
		if temp == null:
			_check(false, "Create owned Start phase fixture")
			return
		var folder := temp.get_current_dir()
		var game := folder.path_join("game")
		_make_title_offer_fixture(game, true, variant != 2)
		if variant == 1:
			# PUSH 500; TIMER; PUSH 180; text delay; TEXT; WAIT_CLICK.
			var prefix := PackedByteArray([1, 0, 0, 0, 0, 0, 0x48, 0, 1, 0, 0, 0, 0, 0, 0x45, 0])
			prefix.encode_u32(2, 500)
			prefix.encode_u32(10, 180)
			_write_pack(game.path_join("Script.pak"), "a01", _fixture_script(true, "ABC", prefix))
		host.save_root = folder.path_join("saves")
		if not host.boot_game_dir(game).ok:
			_check(false, "Boot owned Start phase fixture")
			host.stop_game()
			return
		await process_frame
		var player := host.active_player as KogadoHyMainPlayer
		player.config_state.text_speed = 100
		# The zero-settle negative control keeps actual accepted dispatch but cannot seal.
		var session := OwnedPointerSession.new(host, Callable(), 0 if variant == 3 else OwnedPointerSession.SETTLE_MS)
		var stale := session.observe()
		var offer := session.observe()
		if variant == 0:
			var refused := await StartWitness.observe(session, stale.get("ticket"), temp)
			_check(not refused.is_valid() and player.app_state == player.AppState.TITLE, "Stale offer must not expose a phase witness")
		var read := await StartWitness.observe(session, offer.get("ticket"), temp)
		if variant == 3:
			_check(not read.is_valid() and player.app_state == player.AppState.TITLE_ENTRY,
				"Accepted Start without settled successor must discard observations")
		else:
			_check(read.is_valid() and read.call().is_empty(), "Do not reveal a phase witness while the owner is running")
		host.stop_game()
		if read.is_valid():
			_check(read.call().is_empty(), "A queued retirement is not a closed fixture")
		await process_frame
		temp = null
		_check(not is_instance_valid(player) and not DirAccess.dir_exists_absolute(folder), "Retire the owner and remove its fixture")
		if variant == 3 or not read.is_valid():
			continue
		var report: Dictionary = read.call()
		_check(not report.is_empty() and read.call().is_empty(), "Only a cleaned-up fixture releases its report, once")
		if report.is_empty():
			continue
		var visits: Dictionary = report.same_phase_wall_us
		var paired := 0
		for width: int in report.same_phase_wall_us.values():
			paired += width
		_check(paired + report.unattributed_wall_us == report.release_to_settled_us
			and report.first_non_title_cpu_us <= report.first_avg_cpu_us
			and report.first_avg_cpu_us <= report.release_to_settled_us, "Bound phase observations by release and strict ready")
		_check((visits.script_timer > 0) == (variant == 1) and (visits.text_reveal > 0) == (variant == 1),
			"Only the authored paced fixture receives timer and reveal phases")
		if variant == 2:
			_check(report.preparation == null and report.first_non_title_cpu_us == report.first_avg_cpu_us,
				"Missing Wait atlas admits the real fallback, not fictitious Wait phases")
		else:
			_check(report.preparation != null and visits.wait_arrive > 0 and visits.wait_depart > 0,
				"Real generated Wait atlas traverses arrival, preparation, and departure")
	if failures == before:
		print("HY_OWNED_START_PHASES=PASS")


func _run() -> void:
	_check_title_request_framing()
	var host := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(host)
	host.compositor.configure_resolution(321, 123)
	var fixture := OS.get_cache_dir().path_join("urgal_launcher_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(fixture):
		push_error("Refusing to reuse an existing test directory")
		quit(1)
		return
	_check(host.save_root == "user://urgal_launcher_saves", "Standalone saves must stay separate")
	host.save_root = fixture.path_join("fresh")
	_make_fixture(fixture)
	var shared_legacy := UrgalSaveSandbox.new()
	shared_legacy.configure("symphonic_rain", host.save_root)
	var marker := "Legacy fixture cannot be attributed to this installation".to_utf8_buffer()
	_check(shared_legacy.write_bytes_atomic("manual-recovery.txt", marker) == OK, "Seed unrelated legacy fixture")
	var choose := host.get_node("VBox/ChooseFolder") as Button
	choose.pressed.emit()
	var dialog := host.get_node("GameFolder") as FileDialog
	dialog.current_dir = fixture
	dialog.get_ok_button().pressed.emit()
	var p := host.active_player as KogadoHyMainPlayer
	_check(not dialog.visible and p != null, "Synthetic Hy folder selection did not produce a player")
	if p != null:
		_check(host.active_engine == p.engine and host.vfs == p.vfs and host.input_bus == p.input_bus \
			and host.audio_clock == p.clock and host.save_sandbox == p.saves, "Launcher must use player's services")
		_check(not host.get_node("VBox").visible and not host.compositor.visible, "Launcher obscures player")
		_check(p.engine.compositor == host.compositor and host.compositor.logical_size == Vector2i(640, 480),
			"Hy boot retains shared compositor geometry compatibility while the real player owns its viewport")
		_check(p.saves.get_game_dir() == host.save_root.path_join(UrgalSaveSandbox.installation_id("kogado_hy", "symphonic_rain", fixture)) \
			and shared_legacy.read_bytes("manual-recovery.txt") == marker and p.saves.list_files().is_empty() \
			and not p.system_data.has_global_flag(0x3D), "Synthetic fresh profile must start empty")
		_check(p.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32(), "Title not drawn")
		p.clock.enable_manual_mode()
		host._process(0.025)
		p._process(0.025)
		_check(is_equal_approx(p.clock.get_time_sec(), 0.025), "Clock must tick exactly once")
		host.input_bus.action_triggered.connect(func(_a, _b, _c): extra_input += 1)
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.pressed = true
		host._unhandled_input(key)
		_check(extra_input == 0, "Input double-dispatched")
		var down := InputEventKey.new()
		down.keycode = KEY_DOWN
		down.pressed = true
		p._input(down)
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.title_modal.is_empty() and p.avg_current_script == "a01",
			"Fresh focused Start must load the synthetic a01 without showing SideWin")
		# Prepare a separate SRSys and verify a new player loads it at boot.
		var prepared := UrgalSaveSandbox.new()
		host.save_root = fixture.path_join("prepared")
		prepared.configure_installation("kogado_hy", "symphonic_rain", fixture, host.save_root)
		var unlocked := HySystemData.new()
		unlocked.set_global_flag(0x3D, true)
		_check(unlocked.save_to_sandbox(p.engine.codec, prepared) == OK, "Failed to stage SRSys")
		p.exit_requested.emit()
		var prepared_boot := host.boot_game_dir(fixture)
		await process_frame
		_check(host.active_player != null, "A deferred exit stopped the replacement player")
		p = host.active_player as KogadoHyMainPlayer
		_check(prepared_boot.ok and p != null and p.saves.get_game_dir() == prepared.get_game_dir() \
			and p.system_data.has_global_flag(0x3D), "Prepared player must load side unlock from its own profile")
		if p == null:
			quit(1)
			return
		p._input(down)
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.TITLE and p.title_modal == "side",
			"Flag 0x3D focused Start must enter SideWin, not AVG")
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.avg_current_script == "a01",
			"Confirming Da Capo in SideWin must load the same synthetic a01")
		_write_pack(fixture.path_join("Script.pak"), "a01", PackedByteArray([0]))
		var rejected := host.boot_game_dir(fixture)
		_check(not rejected.ok and host.active_player == p and host.active_engine == p.engine and p.engine.is_booted,
			"Corrupt game must not replace a running player")
		var previous := p.engine
		p.exit_requested.emit()
		await process_frame
		_check(not previous.is_booted and not is_instance_valid(p) and host.active_engine == null \
			and host.get_node("VBox").visible, "Teardown must release the player and restore the chooser")
	var shared_fixture := DirAccess.create_temp("urgal-shared-host-hy")
	_check(shared_fixture != null, "create independent lifecycle fixture")
	if shared_fixture != null:
		_check_shared_host_lifecycle(shared_fixture.get_current_dir())
	_check_read_handoff(host, fixture)
	for file in ["SR.pak", "Script.pak", "FixtureRuntime.exe"]:
		DirAccess.remove_absolute(fixture.path_join(file))
	_check_bound_title_readiness(host, fixture)
	_check_startup_patch(host)
	await _check_title_discovery(host)
	_check(_title_discovery_exercised, "Title discovery did not finish both branches and refusal controls")
	await _check_owned_pointer_continuation(host)
	await _check_stale_rhythm_offer(host)
	_check_typed_rhythm_outputs()
	await _check_owned_start_phases(host)
	await _check_owned_story_waits(host)
	await _check_owned_refused_mode_release(host)

	var sr := OS.get_environment("URGAL_SR_DIR")
	if sr.is_empty():
		sr = OS.get_environment("KOGADO_SR_DIR")
	if not sr.is_empty():
		for cycle in range(2):
			host.save_root = fixture.path_join("live-%d" % cycle)
			if cycle == 0:
				choose.pressed.emit()
				dialog.current_dir = sr
				dialog.get_ok_button().pressed.emit()
				_check(not dialog.visible, "Chooser must close before entering Hy")
			else:
				_check(host.boot_game_dir(sr).ok, "Direct Hy boot failed")
			p = host.active_player as KogadoHyMainPlayer
			_check(p != null, "Real Hy title boot failed")
			if p != null:
				await process_frame
				_check(p.engine.game_dir == sr.rstrip("/") and p.app_state == KogadoHyMainPlayer.AppState.TITLE, "Wrong title selection")
				_check(p.saves.get_game_dir() == host.save_root.path_join(UrgalSaveSandbox.installation_id("kogado_hy", "symphonic_rain", sr)) \
					and p.saves.list_files().is_empty() and not p.system_data.has_global_flag(0x3D),
					"Real boot must not inherit synthetic or previous live saves")
				_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("start").get_center()))
				_check(p.title_modal.is_empty(), "Fresh Start must bypass SideWin")
				_check(preload("res://tests/kogado_hy/isolated_player.gd").advance_title_entry(p), "Submitted Start completes both page transitions")
				_check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
				_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.avg_current_script == "scr0001" \
					and p.engine.vm.dialogue_log.size() == 1 and not p.engine.vm.message_buffer.is_empty(), "Expected first Da Capo dialogue")
				print("[Urgal] Live launcher: first dialogue count=", p.engine.vm.dialogue_log.size())
				if cycle == 0:
					host.stop_game()
				else:
					p.enter_title()
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("exit").get_center()))
					_check(p.title_modal == "exit", "Real Title Exit opens confirmation")
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("no", "exit").get_center()))
					_check(p.title_modal.is_empty() and host.active_player == p, "Real No stays on title")
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("exit").get_center()))
					_button(p.framebuffer, Vector2(p.surface_renderer.title_rect("yes", "exit").get_center()), true)
					_check(p.title_pressed == "yes" and host.active_player == p, "Real Yes waits for release")
					_button(p.framebuffer, Vector2(p.surface_renderer.title_rect("yes", "exit").get_center()), false)
					await process_frame
					_check(host.get_node("VBox").visible, "Real confirmation returns to the chooser")
				await process_frame
				_check(not is_instance_valid(p) and host.active_player == null and host.active_engine == null,
					"Live handoff %d left a player attached" % cycle)
		# The audio thread retires stopped WAV playback asynchronously.
		var deadline := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < deadline:
			await process_frame
	host.free()
	for profile in ["fresh", "prepared", "read-handoff", "bound-title-saves", "live-0", "live-1"]:
		var profile_root := fixture.path_join(profile)
		if DirAccess.dir_exists_absolute(profile_root):
			for profile_id: String in DirAccess.get_directories_at(profile_root):
				var game := profile_root.path_join(profile_id)
				for file in DirAccess.get_files_at(game):
					DirAccess.remove_absolute(game.path_join(file))
				DirAccess.remove_absolute(game)
			DirAccess.remove_absolute(profile_root)
	_check(DirAccess.remove_absolute(fixture) == OK, "Fixture cleanup failed")
	print("[Urgal] Launcher/Hy handoff failures=", failures)
	quit(1 if failures > 0 else 0)
