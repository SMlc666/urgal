extends SceneTree
## Generated fixture only: the ordinary Start lease must produce a fresh
## Story wait. A projected label or CanvasItem.draw is not pixel evidence.
const Fixture := preload("res://tests/test_entis_hosted_player.gd")
const Dialogue := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const Press := preload("res://tests/entis_generated_press_input.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const InputSession := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const CpuText := preload("res://engines/entis_gls/generated/scripts/native_window_text_readback.gd")
const Wire := preload("res://tools/runtime_compare/drivers/owned_explorer_wire.gd")
const EXTENT := Vector2i(800, 600)
const MARK := Vector2i(792, 592)
const FLAG := "--generated-entis-story-ink-v1"
const PREFIX := "ENTIS_GENERATED_STORY_INK_V1 "
const CODES := {"N": "new_game", "A": "advance"}
const PRESS_LOGIC_FLAG := "--generated-entis-story-press-logic-v1"
const PRESS_PREFIX := "ENTIS_GENERATED_STORY_PRESS_V1 "
const PRESS_CODES := {"C": "confirm"}


class InkInput extends RefCounted:
	var _input: InputSession
	var _measure: Callable

	func _init(input: InputSession, measure: Callable) -> void:
		_input = input
		_measure = measure

	func observe() -> Dictionary:
		var offer := _input.observe()
		if not offer.is_empty():
			# Only this Story scope is admitted; never attest the Title catalog.
			var story_actions := PackedStringArray()
			for name: String in offer.candidates:
				if name in CODES.values():
					story_actions.append(name)
			offer.candidates = story_actions
		return offer

	func submit(ticket: RefCounted, action: String) -> Dictionary:
		var previous := _input._story_committed
		var result := await _input.submit(ticket, action)
		if result.get("kind") == "action":
			result["display_ink"] = await _measure.call(result, previous)
		return result


func _initialize() -> void:
	_run.call_deferred()


static func _fixture(system: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(system) != OK or not Fixture._write_fixture_bytes(
			system.path_join("demo_forms.noa"), Fixture._staged_entis_forms(true, true)):
		return false
	for name: String in Fixture.STAGED_CANCEL_INDEX:
		var map := '<filter><key_assign><input device="keyboard" key="code:1BH"/><output device="joystick" key="button:%d"/></key_assign></filter>'
		if not Fixture._write_fixture_bytes(system.path_join(name + ".xml"), (map % (Fixture.STAGED_CANCEL_INDEX[name] - 4)).to_utf8_buffer()):
			return false
	var advance := '<filter><key_assign><input device="keyboard" key="code:0DH"/><output device="joystick" key="down"/></key_assign></filter>'
	if not Fixture._write_fixture_bytes(system.path_join("story.xml"), advance.to_utf8_buffer()):
		return false
	var path := system.path_join("yosuga.csx")
	Fixture._write_discovery_fixture(path, false, "title", false, true, -1, -1, true, "story-advance")
	return FileAccess.file_exists(path)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var logic := args == PackedStringArray(["--logic-check"])
	var variant := args[2].to_int() if args.size() == 3 else -1
	var press_logic := args.size() == 3 and args[0] == PRESS_LOGIC_FLAG and args[2] in ["4", "5"]
	var display := args.size() == 3 and args[0] == FLAG and args[2] in ["0", "1", "2", "3", "4", "5", "6", "7"]
	var channel := (display or press_logic) and Wire.is_nonce(args[1])
	var press := channel and variant >= 4
	if (not args.is_empty() and not logic and not channel) \
			or (not logic and not press_logic and DisplayServer.get_name().to_lower() != "x11") \
			or (display and not RenderingServer.get_video_adapter_name().to_lower().contains("llvmpipe")) \
			or (press_logic and DisplayServer.get_name() != "headless") \
			or (channel and AudioServer.get_driver_name() != "Dummy"):
		printerr("FAIL Entis Story framebuffer requires an actual X11 rendering lane")
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-story-framebuffer")
	var folder := temp.get_current_dir() if temp != null else ""
	if folder.is_empty() or not ClassDB.class_exists("YzkCodec"):
		quit(1)
		return
	var game := folder.path_join("game")
	if not (Dialogue.write(game, variant == 5) if press else _fixture(game.path_join("system"))):
		printerr("FAIL generated Story framebuffer fixture or codec unavailable")
		quit(1)
		return
	var view := SubViewport.new()
	view.size = EXTENT
	view.world_2d = World2D.new()
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var launcher := Launcher.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	view.add_child(launcher)
	var marker := ColorRect.new()
	marker.position = Vector2(MARK)
	marker.size = Vector2(4, 4)
	marker.color = Color.RED
	marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	marker.z_index = 64
	view.add_child(marker)
	var error := "ordinary generated launcher did not start isolated Entis"
	var step := -1
	if launcher.boot_game_dir(folder.path_join("game")).ok and launcher.active_patches.is_empty():
		var session := InputSession.new(launcher, false, true)
		if press:
			var input := Press.new(session, _press_ink.bind(session, view, marker, variant, press_logic))
			if await input.start():
				step = await Wire.serve(input, args[1], PRESS_PREFIX, PRESS_CODES,
					func(state: Dictionary) -> Dictionary: return state,
					Callable(), Callable(), PackedStringArray(), 2, {}, false, Callable(),
					func(receipt: Dictionary, _view: Dictionary) -> Dictionary: return receipt.get("post", {}))
			input.detach()
		elif channel:
			if not (await _title(session)).is_empty():
				var input := InkInput.new(session, _display_ink.bind(session, view, marker, int(args[2])))
				step = await Wire.serve(input, args[1], PREFIX, CODES, _ready,
					Callable(), Callable(), PackedStringArray(), 2, {}, false, Callable(), _ink_row)
		else:
			error = await _exercise(session, view, marker, logic)
		session.detach_story()
	launcher.stop_game()
	var clean := launcher.active_player == null and launcher.active_engine == null
	view.queue_free()
	await process_frame
	await process_frame
	temp = null
	if channel:
		Wire.finish(self, PRESS_PREFIX if press else PREFIX, args[1], step, clean and not DirAccess.dir_exists_absolute(folder))
		return
	if not error.is_empty() or DirAccess.dir_exists_absolute(folder):
		printerr("FAIL Entis Story framebuffer: ", error if not error.is_empty() else "temporary fixture did not close")
		quit(1)
		return
	if logic:
		print("PASS Entis generated Story logic and mask classifier; display not run")
	else:
		print("PASS Entis owned Story framebuffer: Start=ink suppressed=missing_ink stale=not_run")
	quit(0)


func _title(session: InputSession) -> Dictionary:
	var until := Time.get_ticks_msec() + 3000
	while session._same_session() and Time.get_ticks_msec() < until:
		await process_frame
		var offer := session.observe()
		if offer.get("state", {}).get("scene") == "title" and offer.candidates.has("new_game"):
			return offer
	return {}


static func _ready(state: Dictionary) -> Dictionary:
	return state if state.get("scene") in ["title", "story_wait"] else {}


static func _ink_row(receipt: Dictionary, _view: Dictionary) -> Dictionary:
	return receipt.get("display_ink", {})


static func _source(session: InputSession, owner: Dictionary, view: SubViewport) -> Dictionary:
	if owner.is_empty() or owner != session._story_committed or owner != session._story_wait_owner():
		return {}
	var window := session._vm.native_ui_host_window()
	var sprite := session._vm.data_by_name.get("story_sprite") as Host.HostSprite
	if window == null or sprite == null or window.root_sprites != [sprite] or owner.story[5] != sprite.get_instance_id() \
			or sprite.display_text() != "Generated dialogue" or sprite.has_visible_back_fill():
		return {}
	return _text_source(session, window, sprite, view)


static func _text_source(session: InputSession, window: Host.HostWindow, sprite: Host.HostSprite,
		view: SubViewport) -> Dictionary:
	var wrapper := session._player.host_sprite_controls.get(sprite.get_instance_id()) as Control
	var glyph := wrapper.get_node_or_null("NativeText/AuthoredGlyphs") as Control if wrapper != null else null
	var layer := window._describe_window_readback_layer(sprite, window, CpuText.Budget.new())
	if glyph == null or layer == null or not layer.visible or layer.transparency != 0 or layer.omitted_features != 0 or layer.text_bitmap == null:
		return {}
	var cpu := layer.text_bitmap
	var transform := glyph.get_global_transform_with_canvas()
	var region := Rect2i(Vector2i(transform.origin), cpu.get_size())
	if transform != Transform2D(0.0, Vector2(region.position)) or Vector2(region.size) != glyph.size \
			or not Rect2i(Vector2i.ZERO, view.size).encloses(region) or region.intersects(Rect2i(MARK, Vector2i(4, 4))) \
			or not cpu.get_used_rect().has_area():
		return {}
	return {"cpu": cpu, "region": region, "glyph": glyph, "sprite": sprite}


func _press_ink(stamp: Dictionary, observe: Callable, initial: bool, session: InputSession,
		view: SubViewport, marker: ColorRect, variant: int, logic: bool) -> Dictionary:
	var proof := _text_source(session, stamp.window, stamp.sprite, view)
	var source := "native_cpu" if logic else "display"
	var unknown := {"status": "incomplete", "reason": "source_unavailable", "source": source}
	if proof.is_empty():
		return unknown
	var cpu: Image = proof.cpu
	# This fixture has only two small glyphs on its first line. Require a
	# nonempty known mask; the existing large-page rule stays unchanged.
	var minimum := 16
	if _mask(cpu, cpu, minimum) != "ink":
		return unknown
	var token := Color.GREEN if initial else (Color.CYAN if marker.color == Color.MAGENTA else Color.MAGENTA)
	var first := not initial and marker.color == Color.GREEN
	var glyph: Control = proof.glyph
	var opacity := glyph.self_modulate
	if first and variant == 6:
		glyph.self_modulate.a = 0.0
	var stale := first and variant == 7
	if stale:
		view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var ink := "ink" if logic else await _read_frame(view, proof.region, cpu, marker, token,
		func() -> bool: return observe.call() == stamp, minimum)
	if is_instance_valid(glyph):
		glyph.self_modulate = opacity
	if stale:
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if observe.call() != stamp:
		return unknown
	var verified := _text_source(session, stamp.window, stamp.sprite, view)
	if verified.is_empty() or verified.glyph != glyph \
			or verified.region != proof.region or verified.cpu.get_data() != cpu.get_data():
		return unknown
	if ink == "not_run":
		return {"status": "incomplete", "reason": "capture_gap", "source": source, "bounds": cpu.get_used_rect()}
	return {"status": "observed", "ink": ink, "bounds": cpu.get_used_rect(), "source": source}


func _display_ink(receipt: Dictionary, previous: Dictionary, session: InputSession, view: SubViewport,
		marker: ColorRect, variant: int) -> Dictionary:
	var owner := session._story_wait_owner()
	var proof := _source(session, owner, view)
	if receipt.get("state") != {"scene": "story_wait"} or owner == previous or proof.is_empty():
		return {"status": "incomplete", "reason": "source_unavailable"}
	var first: bool = receipt.accepted == "new_game"
	var glyph: Control = proof.glyph
	var modulation := glyph.self_modulate
	if variant == (1 if first else 2):
		glyph.self_modulate.a = 0.0
	var stale := variant == 3 and not first
	if stale:
		view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var ink := await _frame(session, owner, view, proof.region, proof.cpu, marker, Color.GREEN if first else Color.MAGENTA)
	var verified := _source(session, owner, view)
	if is_instance_valid(glyph):
		glyph.self_modulate = modulation
	if stale:
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if verified.is_empty() or verified.glyph != glyph or verified.region != proof.region \
			or verified.cpu.get_data() != proof.cpu.get_data():
		return {"status": "incomplete", "reason": "source_unavailable"}
	return {"status": "incomplete", "reason": "capture_gap"} if ink == "not_run" else {"status": "observed", "ink": ink}


func _exercise(session: InputSession, view: SubViewport, marker: ColorRect, logic: bool) -> String:
	var offer := await _title(session)
	var result := {}
	if not offer.is_empty():
		result = await session.submit(offer.ticket, "new_game")
	if result.get("kind") != "action" or result.get("accepted") != "new_game" or result.get("state") != {"scene": "story_wait"}:
		return "native Start was not consumed into a fresh committed Story wait"
	var owner := session._story_wait_owner()
	var proof := _source(session, owner, view)
	if proof.is_empty():
		return "qualified current native CPU text and viewport layer unavailable"
	var glyph: Control = proof.glyph
	var window := session._vm.native_ui_host_window()
	var sprite: Host.HostSprite = proof.sprite
	var cpu: Image = proof.cpu
	var region: Rect2i = proof.region
	var ink := _logic_pixels(region, cpu) if logic else await _frame(session, owner, view, region, cpu, marker, Color.GREEN)
	# Suppress only the projected drawable, preserving visible=true, CPU text
	# and the exact CSX wait. This must affect the actual framebuffer.
	glyph.self_modulate.a = 0.0
	var unchanged := window._describe_window_readback_layer(sprite, window, CpuText.Budget.new())
	if session._story_wait_owner() != owner or unchanged == null or unchanged.omitted_features != 0 \
			or unchanged.text_bitmap == null or unchanged.text_bitmap.get_data() != cpu.get_data():
		return "suppressed drawable also changed the native Story owner or CPU text reference"
	if logic:
		return "" if ink == "ink" else "pixel classifier failed its reference, blank, wrong or stale control"
	var blank := await _frame(session, owner, view, region, cpu, marker, Color.MAGENTA)
	glyph.self_modulate.a = 1.0
	# The old blank is still readable, but never with this fresh token.
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var gap := await _frame(session, owner, view, region, cpu, marker, Color.CYAN)
	if ink != "ink" or blank != "missing_ink" or gap != "not_run" or session._story_wait_owner() != owner:
		return "unexpected Start/suppressed/stale observations: %s/%s/%s" % [ink, blank, gap]
	return ""


func _frame(session: InputSession, owner: Dictionary, view: SubViewport, region: Rect2i,
		cpu: Image, marker: ColorRect, token: Color) -> String:
	return await _read_frame(view, region, cpu, marker, token, func() -> bool: return session._story_wait_owner() == owner)


func _read_frame(view: SubViewport, region: Rect2i, cpu: Image, marker: ColorRect, token: Color,
		qualified: Callable, minimum := 100) -> String:
	var posted := [false]
	var mark_post := func() -> void: posted[0] = true
	RenderingServer.frame_post_draw.connect(mark_post)
	marker.color = token
	var result := "not_run"
	for _frame_idx in range(20):
		await process_frame
		if not qualified.call():
			break
		if posted[0]:
			result = _pixels(view.get_texture().get_image(), region, cpu, token, minimum)
			if result != "not_run":
				break
	RenderingServer.frame_post_draw.disconnect(mark_post)
	return result


static func _pixels(frame: Image, region: Rect2i, cpu: Image, token: Color, minimum := 100) -> String:
	if frame == null or frame.get_size() != EXTENT or frame.get_pixelv(MARK + Vector2i.ONE).to_rgba32() != token.to_rgba32():
		return "not_run"
	return _mask(cpu, frame.get_region(region), minimum)


static func _logic_pixels(region: Rect2i, cpu: Image) -> String:
	var frame := Image.create(EXTENT.x, EXTENT.y, false, Image.FORMAT_RGBA8)
	frame.blit_rect(cpu, Rect2i(Vector2i.ZERO, cpu.get_size()), region.position)
	frame.set_pixelv(MARK + Vector2i.ONE, Color.GREEN)
	var good := _pixels(frame, region, cpu, Color.GREEN)
	frame.fill(Color.TRANSPARENT)
	frame.set_pixelv(MARK + Vector2i.ONE, Color.MAGENTA)
	var blank := _pixels(frame, region, cpu, Color.MAGENTA)
	var gap := _pixels(frame, region, cpu, Color.CYAN)
	frame.fill_rect(region, Color.WHITE)
	var wrong := _pixels(frame, region, cpu, Color.MAGENTA)
	return good if blank == "missing_ink" and gap == "not_run" and wrong == "wrong_ink" else "not_run"


static func _mask(cpu: Image, rendered: Image, minimum := 100) -> String:
	# Same alpha-mask rule as the existing standalone native-font GL smoke.
	var hits := 0
	var different := 0
	var expected_ink := 0
	var actual_ink := 0
	for y in cpu.get_height():
		for x in cpu.get_width():
			var expected := cpu.get_pixel(x, y).a > 0.25
			var actual := rendered.get_pixel(x, y).a > 0.25
			hits += int(expected and actual)
			different += int(expected != actual)
			expected_ink += int(expected)
			actual_ink += int(actual)
	if expected_ink < minimum:
		return "not_run"
	var tolerance := mini(5, floori(expected_ink * 0.1))
	return "missing_ink" if actual_ink == 0 else ("ink" if different <= tolerance and hits > 0 else "wrong_ink")
