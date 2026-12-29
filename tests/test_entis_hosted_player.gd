extends SceneTree

## Synthetic Cotopha container, not an injected vm.image. Exercise the actual
## launcher, file loader, prologues, main entry, cooperative wait and teardown.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const DIALOGUE := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const CSX_VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const CSX_HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const ENTIS_COMPARE := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const OWNED_INPUT := preload("res://tools/runtime_compare/drivers/entis_owned_input_session.gd")
const OWNED_WIRE := preload("res://tests/generated_explorer_wire.gd")
const OWNED_MIXER := preload("res://tools/runtime_compare/drivers/owned_mixer_window.gd")
const BGM_ROUNDTRIP := preload("res://tools/runtime_compare/drivers/entis_bgm_roundtrip.gd")
const SCROLL_POINTERS := preload("res://tests/entis_scroll_pointer_fixture.gd")
const OWNED_PREFIX := "ENTIS_GENERATED_INPUT_V1 "
const OWNED_AUDIO_PREFIX := "ENTIS_GENERATED_INPUT_AUDIO_V1 "
const OWNED_VISUAL_PREFIX := "ENTIS_GENERATED_INPUT_VISUAL_V1 "
const VISUAL_PACED_CHECKPOINTS := 7
const VISUAL_PACED_SLICE_MS := 100
const VISUAL_PACED_GAP_US := 230_000
const WINDOW_PHASES := ["base", "first", "second", "popup"]
const OWNED_AUDIO_BUS := &"EntisGeneratedInputPCM"
const GENERATED_TONE_AMPLITUDE := 9830.0
const GENERATED_BACK_AMPLITUDE := 5400.0
const OWNED_ACTIONS := {"C": "config", "L": "continue", "K": "cancel_request"}
const STORY_SOUND_PREFIX := "ENTIS_GENERATED_STORY_SOUND_V1 "
const STORY_FADE_PREFIX := "ENTIS_GENERATED_STORY_FADE_V1 "
const STORY_FADE_RECT := Rect2i(432, 160, 32, 24)
const STORY_FADE_GAP_US := 120_000
const STORY_FADE_SPRITES := ["fade_from", "fade_to", "fade_overlay"]
const STORY_ACTIONS := {"N": "new_game", "A": "advance"}
const STORY_SOUND_FILES := {"bgm_story.mio": 32, "bgm_story_other.mio": 64, "voice_story_open.mio": 1100,
	"voice_story_next.mio": 1700, "se_story.mio": 920}
const STORY_SOUND_STAGES := ["music", "voice", "effect"]
const STORY_SOUND_BUS := [&"EntisStoryMusic", &"EntisStoryVoice", &"EntisStoryEffect"]
var failures := 0


class CommandFieldBag extends RefCounted:
	var fields := {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-entis-title-channel-v1":
		call_deferred("_run_discovery_channel", args.slice(1))
	elif not args.is_empty() and args[0] == "--generated-entis-owned-input-v1":
		call_deferred("_run_owned_input_channel", args.slice(1))
	elif not args.is_empty() and args[0] == "--generated-entis-owned-audio-v1":
		call_deferred("_run_owned_input_channel", args.slice(1), &"audio")
	elif not args.is_empty() and args[0] == "--generated-entis-owned-visual-v1":
		call_deferred("_run_owned_input_channel", args.slice(1), &"visual")
	elif not args.is_empty() and args[0] == "--generated-entis-story-sound-v1":
		call_deferred("_run_story_sound", args.slice(1))
	elif not args.is_empty() and args[0] == "--generated-entis-story-fade-v1":
		call_deferred("_run_story_fade", args.slice(1))
	elif args == PackedStringArray(["--generated-entis-story-bgm-pcm"]):
		call_deferred("_run_staged_bgm_pcm")
	elif args == PackedStringArray(["--native-mouse-code-smoke"]):
		call_deferred("_run_native_mouse_code_smoke")
	elif args == PackedStringArray(["--native-keyboard-code-smoke"]):
		call_deferred("_run_native_keyboard_code_smoke")
	elif args == PackedStringArray(["--native-scroll-pointer-smoke"]):
		call_deferred("_run_native_scroll_pointer_smoke")
	elif not args.is_empty() and args[0] == "--stage-entis-input-fixture":
		call_deferred("_stage_entis_input_fixture", args.slice(1))
	else:
		call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


static func _u32(value: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(4)
	data.encode_u32(0, value)
	return data


static func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


static func _section(key: String, contents: PackedByteArray) -> PackedByteArray:
	var tag := key.to_ascii_buffer()
	tag.resize(8)
	return tag + _u32(contents.size()) + _u32(0) + contents


static func _write_fixture(path: String, finish := false) -> void:
	var enter := PackedByteArray([4]) + _name("main") + _u32(0)
	var push := PackedByteArray([2, 0, 4])
	var sleep := PackedByteArray([8, 5]) + _u32(1) + _name("Sleep")
	var code := enter + push + _u32(73) + push + _u32(60000) + sleep + PackedByteArray([9, 1])
	if finish:
		code = enter + push + _u32(73) + PackedByteArray([9, 1])
	# A two-op prologue must not be counted as entry execution.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(1) + _u32(0) + _name("main")
	code.append_array(push + _u32(7) + PackedByteArray([9, 0]))
	_write_program(path, code, functions)


static func _write_program(path: String, code: PackedByteArray, functions: PackedByteArray,
		data := PackedByteArray()) -> void:
	var body := _section("image", code) + _section("function", functions)
	if not data.is_empty():
		body.append_array(_section("data", data))
	var header := "456e7469731a0000".hex_decode() + _u32(0xffffffff) + _u32(0)
	header.append_array("Cotopha Image file".to_ascii_buffer())
	header.resize(56)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(header + _u32(body.size()) + _u32(0) + body)
	file.close()


# One generated application exposes two projected title controls. The actual
# CSX scheduler consumes GetCommand and constructs the next screen; the test
# does not poll the command itself or set an expected destination in the VM.
static func _csx_enter(name: String) -> PackedByteArray:
	return PackedByteArray([4]) + _name(name) + _u32(0)


static func _csx_data(name: String) -> PackedByteArray:
	return PackedByteArray([2, 4, 6]) + _name(name)


static func _csx_int(value: int) -> PackedByteArray:
	return PackedByteArray([2, 0, 4]) + _u32(value)


static func _csx_real(value: float) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(8)
	bytes.encode_double(0, value)
	return PackedByteArray([2, 0, 5]) + bytes


static func _csx_string(value: String) -> PackedByteArray:
	return PackedByteArray([2, 0, 6]) + _name(value)


static func _csx_call(name: String, argc: int, member := false) -> PackedByteArray:
	return PackedByteArray([8, 2 if member else 5]) + _u32(argc) + _name(name)


static func _csx_poll(output: String, wait_ms := 0) -> PackedByteArray:
	return _csx_data("window") + _csx_data(output) + _csx_int(wait_ms) + _csx_call("GetCommand", 3, true)


static func _csx_create_form(sprite := "form", page := "generated_form") -> PackedByteArray:
	return _csx_data("skin") + _csx_data(sprite) + PackedByteArray([2, 0, 6]) + _name(page) \
		+ _csx_call("CreateFormPage", 3, true) + PackedByteArray([1])


static func _csx_attach_root(sprite: String, priority := 1) -> PackedByteArray:
	return _csx_data("window") + _csx_int(priority) + _csx_data(sprite) + _csx_call("AddSprite", 3, true) + PackedByteArray([1])


static func _csx_clear_roots() -> PackedByteArray:
	return _csx_data("window") + _csx_call("DetachAllSprite", 1, true) + PackedByteArray([1])


static func _csx_detach_root(sprite: String) -> PackedByteArray:
	return _csx_data("window") + _csx_data(sprite) + _csx_call("DetachSprite", 2, true) + PackedByteArray([1])


static func _csx_redraw_window() -> PackedByteArray:
	return _csx_data("window") + _csx_call("UpdateWindow", 1, true) + PackedByteArray([1])


static func _csx_popup_transition(variant: int) -> PackedByteArray:
	# Disable input but retain the blue form. The paced variants use the
	# same authored window checkpoints and total wait; only the preview's
	# attachment checkpoint moves. The observer never uses that checkpoint.
	var code := _csx_data("continue") + _csx_int(0) + _csx_call("Enable", 2, true) + PackedByteArray([1])
	if variant >= 6:
		return code + _csx_popup_phase_steps(variant)
	var paced := variant >= 3
	var attach_at := 5 if variant == 4 else 0
	for checkpoint in range(VISUAL_PACED_CHECKPOINTS if paced else 1):
		if variant != 1 and checkpoint == attach_at:
			code += _csx_attach_root("popup_preview", 0)
		code += _csx_redraw_window()
		if checkpoint == 0 and variant in [2, 5]:
			code += _csx_redraw_window() # Real coalesced invalidations are not observed revisions.
		code += _csx_int(VISUAL_PACED_SLICE_MS if paced else 80) + _csx_call("Sleep", 1) + PackedByteArray([1])
	if variant != 1:
		code += _csx_detach_root("popup_preview")
	return code


static func _csx_popup_phase_steps(variant: int) -> PackedByteArray:
	var preview := ["popup_preview", "popup_preview_b"]
	if variant == 7:
		preview[1] = "" # Another actual commit of the same phase, not lost sampling.
	elif variant == 8:
		preview.reverse()
	var code := PackedByteArray()
	var previous := ""
	for key: String in preview:
		if not key.is_empty():
			if not previous.is_empty():
				code += _csx_detach_root(previous)
			code += _csx_attach_root(key, 0)
			previous = key
		code += _csx_redraw_window()
		if variant == 9 and key == preview[0]:
			code += _csx_redraw_window() # The next projection coalesces two real revisions.
		code += _csx_int(80) + _csx_call("Sleep", 1) + PackedByteArray([1])
	return code + _csx_detach_root(previous)


static func _csx_play(resource: String, category: int) -> PackedByteArray:
	return _csx_data(resource) + _csx_int(-1) + _csx_int(category) + _csx_call("Play", 3, true) + PackedByteArray([1])


static func _csx_generated_modal(function: String, sprite: String, key: int, on_cancel: PackedByteArray) -> PackedByteArray:
	var code := _csx_enter(function) + _csx_create_form(sprite, "generated_config")
	var poll := code.size()
	code += _csx_poll("next_command") + PackedByteArray([1])
	code += _csx_data(sprite + "_filter") + _csx_int(key) + _csx_call("GetJoyButtonPushed", 2, true)
	code += PackedByteArray([7, 0]) + _u32(on_cancel.size()) + on_cancel
	code += _csx_int(5) + _csx_call("Sleep", 1) + PackedByteArray([1])
	return code + PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)


const GENERATED_MODAL_FUNCTIONS := {"config": "ReviewSheet", "continue": "SaveShelf", "popup": "FollowUpSheet"}
const GENERATED_CANCEL_INDEX := {"config": 19, "continue": 37, "popup": 63}
# Use indices the ordinary on-disk XML filter grammar can represent.
const STAGED_CANCEL_INDEX := {"config": 9, "continue": 12, "popup": 25}


static func _staged_discovery_objects(story := false, foreign_window := false, named_modals := false,
		story_config := false, bgm := false, fade := false) -> PackedByteArray:
	# The VM resolves the native UI window from the fifth data entry.
	var classes := {"form": "Sprite", "config": "Sprite", "continue": "Sprite", "popup": "Sprite",
		"window": "Window", "receipt": "WndSpriteCmd", "next_command": "WndSpriteCmd", "skin": "ResourceManager"}
	for mode: String in STAGED_CANCEL_INDEX:
		classes[mode + "_filter"] = "InputFilter"
	if named_modals or story_config:
		classes.merge({"named_config": "ConfigWindow", "named_load": "LoadSaveWindow"})
	if story_config:
		classes["story_quick"] = "Sprite"
	if bgm:
		classes["settings_sound"] = "Resource"
	if fade:
		for name: String in STORY_FADE_SPRITES:
			classes[name] = "Sprite"
	if story:
		classes.merge({"story_screen": "AdvScreen", "story_message": "MessageFrame", "story_sprite": "MessageSprite", "story_filter": "InputFilter"})
		if foreign_window:
			classes["other_window"] = "Window"
	var bytes := _u32(classes.size())
	for name: String in classes:
		bytes += _name(name) + _u32(0x80000000) + _u32(0) + _name(classes[name])
	return bytes


static func _csx_load_staged_discovery() -> PackedByteArray:
	var code := _csx_data("skin") + _csx_string("demo_forms.noa") + _csx_call("LoadResource", 2, true) + PackedByteArray([1])
	for name: String in ["form", "config", "continue", "popup"]:
		code += _csx_data(name) + _csx_int(1) + _csx_call("SetVisible", 2, true) + PackedByteArray([1])
	for mode: String in STAGED_CANCEL_INDEX:
		code += _csx_data(mode + "_filter") + _csx_string(mode + ".xml") \
			+ _csx_call("LoadInputFilter", 2, true) + PackedByteArray([1])
	return code


static func _story_field(object: String, field: String, value: PackedByteArray) -> PackedByteArray:
	return _csx_data(object) + PackedByteArray([10, 6]) + _name(field) + value + PackedByteArray([3, 255, 1])


static func _csx_named_sound(function: String, source: String) -> PackedByteArray:
	return _csx_string(source) + _csx_call(function, 1) + PackedByteArray([1])


static func _csx_fade_plate(name: String, color: int) -> PackedByteArray:
	var spr := _csx_data(name)
	var code := spr + _csx_int(0x04000001) + _csx_int(STORY_FADE_RECT.size.x) + _csx_int(STORY_FADE_RECT.size.y)
	code += _csx_call("CreateSprite", 4, true) + PackedByteArray([1])
	code += spr + _csx_int(STORY_FADE_RECT.position.x) + _csx_int(STORY_FADE_RECT.position.y)
	code += _csx_call("MovePosition", 3, true) + PackedByteArray([1])
	code += spr + _csx_int(1) + _csx_call("SetVisible", 2, true) + PackedByteArray([1])
	if color >= 0:
		code += spr + PackedByteArray([2, 0, 1]) + _csx_int(color) + _csx_call("FillRect", 3, true) + PackedByteArray([1])
	return code


static func _csx_fade_activate(target: int, ms: int) -> PackedByteArray:
	var spr := _csx_data("fade_overlay")
	var code := spr + _csx_int(target) + _csx_call("SetBlendingEnvelope", 2, true) + PackedByteArray([1])
	code += spr + _csx_int(ms) + _csx_call("BeginActivation", 2, true) + PackedByteArray([1])
	return code + _csx_call("WaitForGeneratedFade", 0) + PackedByteArray([1])


static func _csx_story_fade(control: String) -> PackedByteArray:
	# Actual CSX copy of the outgoing surface, then an ordinary authored
	# blending activation over the new one. The witness does not set alpha.
	var code := _csx_fade_plate("fade_overlay", -1)
	if control != "story-advance-fade-no-copy":
		code += _csx_data("fade_overlay") + _csx_data("fade_from") + _csx_call("DrawImage", 2, true) + PackedByteArray([1])
	code += _csx_fade_plate("fade_to", 0x0000ff) + _csx_detach_root("fade_from")
	code += _csx_attach_root("fade_to", 3) + _csx_attach_root("fade_overlay", 2)
	if control == "story-advance-fade-gap":
		code += _csx_redraw_window() # Coalesces with the first paced redraw.
	var reverse := control == "story-advance-fade-reverse"
	if reverse:
		# Two actual activations: each intermediate band exists, in the other order.
		code += _csx_fade_activate(220, 0) + _csx_fade_activate(52, 190)
	code += _csx_fade_activate(256, 0 if reverse or control == "story-advance-fade-cut" else 280)
	return code + _csx_detach_root("fade_overlay") + _csx_redraw_window()


static func _csx_fade_wait() -> PackedByteArray:
	var start := _csx_enter("WaitForGeneratedFade")
	var query := _csx_data("fade_overlay") + _csx_call("IsActivation", 1, true)
	var paint := _csx_redraw_window() + _csx_int(14) + _csx_call("Sleep", 1) + PackedByteArray([1])
	paint += PackedByteArray([6]) + _u32((-query.size() - 6 - paint.size() - 5) & 0xffffffff)
	return start + query + PackedByteArray([7, 0]) + _u32(paint.size()) + paint + PackedByteArray([9, 1])


# Generated ordinary message/reveal and empty poll with real receivers.
static func _generated_story_code(entries: Dictionary, start: int, control: String) -> PackedByteArray:
	var sound := control.begins_with("story-advance-audio")
	var fade := control.begins_with("story-advance-fade")
	var code := PackedByteArray()
	entries["ScenarioLoop"] = start
	code += _csx_enter("ScenarioLoop") + _csx_clear_roots()
	if fade:
		code += _csx_fade_plate("fade_from", 0xff0000) + _csx_attach_root("fade_from", 3)
	code += _csx_data("story_sprite") + _csx_int(320) + _csx_int(100) + _csx_call("CreateMessage", 3, true) + PackedByteArray([1])
	code += _csx_data("story_sprite") + _csx_int(1) + _csx_call("SetVisible", 2, true) + PackedByteArray([1])
	code += _csx_data("story_sprite") + _csx_int(4) + _csx_int(15) + _csx_int(256) + _csx_call("SetDefaultMsgSpeed", 4, true) + PackedByteArray([1])
	if control == "story-advance-glyph-transparent":
		# Authored synthetic style; the real ordinary renderer has glyph
		# layout but no visible draw. Do not alter the VM or wait witness.
		var style := '<command><style><text transparency="256"/><shadow transparency="256"/></style></command>'
		code += _csx_data("story_sprite") + _csx_string("") + _csx_string(style) + _csx_call("SendCommand", 3, true) + PackedByteArray([1])
	code += _story_field("story_screen", "msgFrame", _csx_data("story_message"))
	code += _story_field("story_message", "msprMess", _csx_data("form" if control == "story-foreign" else "story_sprite"))
	code += _csx_attach_root("story_sprite")
	var menu := control.begins_with("story-config")
	if menu:
		code += _csx_attach_root("story_quick", 0)
		if control == "story-config-disabled":
			code += _csx_data("story_quick") + _csx_int(0) + _csx_call("Enable", 2, true) + PackedByteArray([1])
	var advances := menu or control.begins_with("story-advance")
	var receiver := "story_filter" if control.begins_with("story-advance-direct") else "window"
	if advances:
		code += _csx_data("story_filter") + _csx_string("story.xml") + _csx_call("LoadInputFilter", 2, true) + PackedByteArray([1])
		if control.ends_with("-global"):
			code += _csx_data("story_filter") + _csx_int(0) + _csx_call("OpenFilter", 2, true) + PackedByteArray([1])
		elif control.begins_with("story-advance") and control.ends_with("-foreign"):
			code += _csx_data("story_filter") + _csx_int(0) + _csx_data("other_window") + _csx_call("OpenFilter", 3, true) + PackedByteArray([1])
		elif receiver == "window":
			code += _csx_data("story_filter") + _csx_int(0) + _csx_data("window") + _csx_call("OpenFilter", 3, true) + PackedByteArray([1])
	if sound:
		code += _csx_named_sound("PlayVoice", "voice_story_open.mio")
	var next_message := code.size()
	code += _story_field("story_message", "isShowBlinkHit", _csx_int(0))
	code += _csx_data("story_sprite") + _csx_string("Generated dialogue") + _csx_call("OutputMessage", 2, true) + PackedByteArray([1])
	if control == "story-advance-no-output":
		next_message = code.size()
	code += _csx_poll("next_command") + PackedByteArray([1])
	code += _csx_call("Hitret", 0)
	if advances:
		code += PackedByteArray([1])
		if fade:
			code += _csx_story_fade(control)
		if control == "story-advance-audio-late-voice":
			code += _csx_int(340) + _csx_call("Sleep", 1) + PackedByteArray([1])
		match control:
			"story-advance-audio-stop":
				code += _csx_call("StopBgm", 0) + PackedByteArray([1])
			"story-advance-audio-restart":
				code += _csx_named_sound("PlayBgm", "bgm_story.mio")
			"story-advance-audio-switch":
				code += _csx_named_sound("PlayBgm", "bgm_story_other.mio")
			"story-advance-audio-mute":
				code += _csx_data("settings_sound") + _csx_int(CSX_HOST.AUDIO_PLAY_TYPE_MUSIC)
				code += _csx_real(0.0) + _csx_call("SetTotalVolume", 3, true) + PackedByteArray([1])
		if sound and control != "story-advance-audio-no-voice":
			code += _csx_named_sound("PlayVoice", "voice_story_next.mio")
		if sound and control != "story-advance-audio-no-effect":
			code += _csx_named_sound("PlaySe", "se_story.mio")
		if control == "story-advance-audio-ringing-stop":
			# Allow the real mix echo to hold old samples after StopBgm.
			code += _csx_int(320) + _csx_call("Sleep", 1) + PackedByteArray([1])
			code += _csx_call("StopBgm", 0) + PackedByteArray([1])
		code += PackedByteArray([6]) + _u32((next_message - code.size() - 5) & 0xffffffff)
	else:
		code += PackedByteArray([9, 1])
	entries["Hitret"] = start + code.size()
	code += _csx_enter("Hitret") + _csx_data("story_screen") + _csx_call("hitret", 1, true) + PackedByteArray([9, 1])
	entries["AdvScreen::hitret"] = start + code.size()
	code += PackedByteArray([4]) + _name("AdvScreen::hitret") + _u32(1) + PackedByteArray([0]) + _name("AdvScreen") + _name("this")
	var poll := code.size()
	if menu and control != "story-config-no-poll":
		code += _story_config_dispatch(control)
	code += _csx_data(receiver) + _csx_int(1) + _csx_call("GetJoyButtonPushed", 2, true)
	if control.ends_with("-positive-compare"):
		code += _csx_int(0) + PackedByteArray([14, 4]) # ordinary press count > 0
	if advances:
		var release := _csx_data(receiver) + _csx_call("FlushJoyButtonPushed", 1, true) + PackedByteArray([1, 9, 1])
		code += PackedByteArray([7, 0]) + _u32(release.size()) + release
	else:
		code += PackedByteArray([1])
	var shown := _story_field("story_message", "isShowBlinkHit", _csx_int(0 if control == "story-unready" else -1))
	code += _csx_data("story_sprite") + _csx_call("IsMessagePending", 1, true) + _csx_int(0) + PackedByteArray([14,1,7,0]) + _u32(shown.size()) + shown
	code += PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)
	if menu:
		entries["ConfigWindow::run"] = start + code.size()
		code += _story_config_modal(control)
	if fade:
		entries["WaitForGeneratedFade"] = start + code.size()
		code += _csx_fade_wait()
	return code


static func _story_config_dispatch(control: String) -> PackedByteArray:
	var code := PackedByteArray()
	if control == "story-config-flush":
		code += _csx_data("window") + _csx_call("FlushCommandQueue", 1, true) + PackedByteArray([1])
	var window := "other_window" if control == "story-config-foreign" else "window"
	var output := "story_sprite" if control == "story-config-untyped" else "next_command"
	code += _csx_data(window) + _csx_data(output) + _csx_int(0) + _csx_call("GetCommand", 3, true)
	var open := _csx_data("named_config") + _csx_call("run", 1, true) + PackedByteArray([1])
	var branch := _csx_data("next_command") + PackedByteArray([10, 6]) + _name("strID")
	branch += _csx_string("ID_CONFIG") + PackedByteArray([14, 1])
	# A normal authored repoll after modal return, not a recycled lease from
	# the previous window projection.
	var back := code.size() + 6 + branch.size() + 6 + open.size() + 5
	open += PackedByteArray([6]) + _u32((-back) & 0xffffffff)
	branch += PackedByteArray([7, 0]) + _u32(open.size()) + open
	return code + PackedByteArray([7, 0]) + _u32(branch.size()) + branch


static func _story_config_modal(control: String) -> PackedByteArray:
	var fn := "ConfigWindow::run"
	var page := "ID_PAGE_LOAD" if control == "story-config-wrong-page" else "ID_PAGE_CONFIG"
	var code := PackedByteArray([4]) + _name(fn) + _u32(1) + PackedByteArray([0]) + _name("ConfigWindow") + _name("this")
	code += _csx_create_form("config", page)
	code += _csx_data("config") + _csx_int(0x40B7D9) + _csx_int(-1) + _csx_call("SetBackColor", 3, true) + PackedByteArray([1])
	var bgm := control.begins_with("story-config-bgm")
	if bgm:
		code += _csx_data("config") + _csx_int(128) + _csx_string("ID_VOL_BGM")
		code += _csx_call("SetHorzScrollPos", 3, true) + PackedByteArray([1])
		if control == "story-config-bgm-disabled":
			code += _csx_data("config") + _csx_int(0) + _csx_string("ID_VOL_BGM")
			code += _csx_call("Enable", 3, true) + PackedByteArray([1])
	code += _csx_attach_root("config", -1) + _csx_redraw_window()
	if control.begins_with("story-config-filter-reload-"):
		# The actual current modal first publishes its command and input
		# scope, then sleeps long enough for an ordinary Escape to arrive.
		# Its own continuation changes the filter before the next poll.
		code += _csx_poll("next_command") + PackedByteArray([1])
		code += _csx_data("config_filter") + _csx_int(STAGED_CANCEL_INDEX["config"]) + _csx_call("GetJoyButtonPushed", 2, true) + PackedByteArray([1])
		code += _csx_int(60_000) + _csx_call("Sleep", 1) + PackedByteArray([1])
		if control.ends_with("-delete"):
			code += _csx_data("config_filter") + _csx_call("DeleteInputFilter", 1, true) + PackedByteArray([1])
		if control.ends_with("-close"):
			code += _csx_data("config_filter") + _csx_call("CloseFilter", 1, true) + PackedByteArray([1])
			code += _csx_data("config_filter") + _csx_int(0) + _csx_data("window") + _csx_call("OpenFilter", 3, true) + PackedByteArray([1])
		elif control.ends_with("-other"):
			code += _csx_data("continue_filter") + _csx_string("continue_replacement.xml") + _csx_call("LoadInputFilter", 2, true) + PackedByteArray([1])
		else:
			code += _csx_data("config_filter") + _csx_string("config_replacement.xml") + _csx_call("LoadInputFilter", 2, true) + PackedByteArray([1])
	var poll := code.size()
	code += _story_bgm_poll(control) if bgm else _csx_poll("next_command") + PackedByteArray([1])
	var filter := "continue_filter" if control == "story-config-no-cancel" else "config_filter"
	code += _csx_data(filter) + _csx_int(STAGED_CANCEL_INDEX["config"]) + _csx_call("GetJoyButtonPushed", 2, true)
	var close := PackedByteArray()
	if control == "story-config-filter-reload-close":
		close += _csx_data("config_filter") + _csx_call("CloseFilter", 1, true) + PackedByteArray([1])
	if control != "story-config-residual":
		close += _csx_data("window") + _csx_data("config") + _csx_call("DetachSprite", 2, true) + PackedByteArray([1])
	close += _csx_redraw_window() + _csx_int(0) + PackedByteArray([9, 1])
	if control == "story-config-still-open":
		close = _csx_redraw_window()
	code += PackedByteArray([7, 0]) + _u32(close.size()) + close
	code += _csx_int(5) + _csx_call("Sleep", 1) + PackedByteArray([1])
	return code + PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)


static func _story_bgm_poll(control: String) -> PackedByteArray:
	var code := _csx_poll("next_command", 30)
	if control == "story-config-bgm-peek":
		code = _csx_data("window") + _csx_data("next_command") + _csx_int(30) + _csx_int(0) + _csx_call("GetCommand", 4, true)
	var level := _csx_data("next_command") + PackedByteArray([10, 6]) + _name("nParameter")
	level += _csx_real(256.0) + PackedByteArray([12, 3])
	var data := PackedByteArray([2, 3, 6]) + _name("cnfObj") + PackedByteArray([10, 6]) + _name("volBgm")
	var apply := PackedByteArray()
	if control != "story-config-bgm-knob-only":
		apply += data + level + PackedByteArray([3, 255, 1])
	if control not in ["story-config-bgm-knob-only", "story-config-bgm-model-only"]:
		apply += _csx_data("settings_sound") + data + data + _csx_call("SetVolume", 3, true) + PackedByteArray([1])
	if control == "story-config-bgm-restart":
		apply += _csx_play("settings_sound", CSX_HOST.AUDIO_PLAY_TYPE_MUSIC)
	var id := _csx_data("next_command") + PackedByteArray([10, 6]) + _name("strID")
	id += _csx_string("ID_VOL_BGM") + PackedByteArray([14, 1, 7, 0]) + _u32(apply.size()) + apply
	return code + PackedByteArray([7, 0]) + _u32(id.size()) + id


static func _start_story_bgm() -> PackedByteArray:
	var model := PackedByteArray([2, 3, 6]) + _name("cnfObj")
	var code := model + PackedByteArray([2, 0, 0]) + _name("GeneratedConfig") + PackedByteArray([3, 255, 1])
	code += model + PackedByteArray([10, 6]) + _name("volBgm") + _csx_real(0.5) + PackedByteArray([3, 255, 1])
	code += _csx_data("settings_sound") + _csx_string("bgm_fixture.mio") + _csx_call("LoadSound", 2, true) + PackedByteArray([1])
	code += _csx_data("settings_sound") + _csx_real(0.5) + _csx_real(0.5) + _csx_call("SetVolume", 3, true) + PackedByteArray([1])
	return code + _csx_play("settings_sound", CSX_HOST.AUDIO_PLAY_TYPE_MUSIC)


static func _tiny_generated_music(chunk_count := 16, rate := 22050) -> PackedByteArray:
	# Same independent +96 PCM8 chunk as the native codec smoke; looping
	# the short nonempty decoded stream exercises the owned music lane.
	var header := "456e7469731a0000".hex_decode() + _u32(0x03000100) + _u32(0)
	header.append_array("Music Interleaved and Orthogonal".to_ascii_buffer())
	header.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xfffffffc, 1, rate, chunk_count, 0, chunk_count * 4, 0, 8]:
		info += _u32(value)
	var chunks := PackedByteArray()
	for i in chunk_count:
		chunks += _section("SoundStm", PackedByteArray([1, 1, 0, 0, 4, 0, 0, 0, 0x60, 0x60, 0x40]))
	return header + _section("Header  ", _section("SoundInf", info)) + _section("Stream  ", chunks)


static func _write_discovery_fixture(path: String, keep_title := false, form_owner := "title",
		catalog_modal := false, continuation := false, audio_variant := -1, visual_variant := -1,
		staged := false, story_control := "", cue_episode := false, retire_button := "") -> void:
	var story := not story_control.is_empty()
	var menu := story_control.begins_with("story-config")
	var bgm := story_control.begins_with("story-config-bgm")
	var story_sound := story_control.begins_with("story-advance-audio")
	var entries := {"main": 0}
	var code := _csx_enter("main")
	if staged:
		code += _csx_load_staged_discovery()
	if menu:
		# Author the Story quick menu in the app-owned root, not in a modal.
		code += _csx_data("story_quick") + _csx_int(1) + _csx_call("SetVisible", 2, true) + PackedByteArray([1])
		code += _csx_create_form("story_quick", "story_quick")
	if bgm:
		code += _start_story_bgm()
	if story_sound and story_control != "story-advance-audio-no-origin":
		code += _csx_named_sound("PlayBgm", "bgm_story.mio")
	if audio_variant >= 0:
		# Start the independent right lane once, not each time Title returns.
		code += _csx_play("generated_bgm", CSX_HOST.AUDIO_PLAY_TYPE_MUSIC)
	var restart := code.size()
	code += _csx_call("Title", 0)
	if story:
		var start_story := _csx_call("ScenarioLoop", 0) + PackedByteArray([9, 1])
		code += _csx_data("story_screen") + PackedByteArray([10,6]) + _name("start")
		code += _csx_int(7) + PackedByteArray([14,1,7,0]) + _u32(start_story.size()) + start_story
	if continuation:
		code += PackedByteArray([6]) + _u32((restart - code.size() - 5) & 0xffffffff)
	else:
		code += PackedByteArray([9, 1])
	entries["Title"] = code.size()
	code += _csx_enter("Title")
	# A CSX object literal invokes the same factory as new WndSpriteCmd.
	code += _csx_data("receipt") + PackedByteArray([2, 0, 0]) + _name("WndSpriteCmd") + PackedByteArray([3, 255, 1])
	if continuation:
		code += _csx_clear_roots() + _csx_attach_root("form")
	if form_owner == "title":
		if staged:
			# The same screen may be reentered without reopening the player.
			code += _csx_data("form") + _csx_call("DetachAllSprite", 1, true) + PackedByteArray([1])
		code += _csx_create_form()
	if not retire_button.is_empty():
		# Expose the ordinary Title form, then retire it from the actual
		# authored continuation while a physical press can be held.
		code += _csx_poll("receipt") + PackedByteArray([1])
		if retire_button == "focus_return":
			code += _csx_data("window") + _csx_string("ID_CONFIG") + _csx_call("SetFocus", 2, true) + PackedByteArray([1]) + _csx_redraw_window()
		code += _csx_int(60000) + _csx_call("Sleep", 1) + PackedByteArray([1])
		if retire_button in ["disable", "disable_reenable"]:
			code += _csx_data("form") + _csx_int(0) + _csx_string("ID_CONFIG") + _csx_call("Enable", 3, true) + PackedByteArray([1])
		elif retire_button == "hide_reshow":
			code += _csx_data("form") + _csx_int(0) + _csx_call("SetVisible", 2, true) + PackedByteArray([1])
		elif retire_button == "focus_return":
			code += _csx_data("window") + _csx_string("ID_CONTINUE") + _csx_call("SetFocus", 2, true) + PackedByteArray([1])
		else:
			code += _csx_detach_root("form") + _csx_create_form("popup", "generated_form") + _csx_attach_root("popup")
		code += _csx_redraw_window()
		if retire_button in ["disable_reenable", "hide_reshow", "focus_return"]:
			code += _csx_int(60000) + _csx_call("Sleep", 1) + PackedByteArray([1])
			if retire_button == "disable_reenable":
				code += _csx_data("form") + _csx_int(1) + _csx_string("ID_CONFIG") + _csx_call("Enable", 3, true) + PackedByteArray([1])
			elif retire_button == "focus_return":
				code += _csx_data("window") + _csx_string("ID_CONFIG") + _csx_call("SetFocus", 2, true) + PackedByteArray([1])
			else:
				code += _csx_data("form") + _csx_int(1) + _csx_call("SetVisible", 2, true) + PackedByteArray([1])
			code += _csx_redraw_window()
	var poll := code.size()
	code += _csx_call("GetCommand", 0)
	code += PackedByteArray([7, 0]) + _u32((poll - code.size() - 6) & 0xffffffff)
	for choice: String in ["config", "continue"]:
		if keep_title and choice == "config":
			continue
		var id: String = ENTIS_COMPARE.TITLE_DISCOVERY[choice]
		var destination := _csx_clear_roots() + _csx_attach_root(choice)
		if audio_variant >= 0:
			destination = _csx_play("generated_cue", CSX_HOST.AUDIO_PLAY_TYPE_SYSTEM) + destination
		var next := "ConfigWindow::run" if catalog_modal and choice == "config" else choice + "_ready"
		if continuation:
			next = GENERATED_MODAL_FUNCTIONS[choice]
		destination += _csx_call(next, 0) + PackedByteArray([9, 1])
		code += _csx_data("receipt") + PackedByteArray([10, 6]) + _name("strID")
		code += PackedByteArray([2, 0, 6]) + _name(id) + PackedByteArray([14, 1, 7, 0]) + _u32(destination.size())
		code += destination
	if story:
		var start := _story_field("story_screen", "start", _csx_int(7)) + PackedByteArray([9, 0])
		code += _csx_data("receipt") + PackedByteArray([10, 6]) + _name("strID")
		code += _csx_string("ID_START") + PackedByteArray([14,1,7,0]) + _u32(start.size()) + start
	code += PackedByteArray([6]) + _u32((poll - code.size() - 5) & 0xffffffff)
	entries["GetCommand"] = code.size()
	code += _csx_enter("GetCommand")
	if form_owner == "foreign":
		code += _csx_create_form()
	code += _csx_poll("receipt", 20 if form_owner != "loose" else 0)
	code += _csx_int(5) + _csx_call("Sleep", 1) + PackedByteArray([1, 9, 0])
	var stages := ["config", "continue"]
	if continuation:
		stages.append("popup")
	for stage: String in stages:
		if continuation:
			var name: String = GENERATED_MODAL_FUNCTIONS[stage]
			entries[name] = code.size()
			var done := PackedByteArray([9, 1])
			if stage == "continue":
				# Entis paints lower native depth last: keep the parent visible under this popup.
				var popup := _csx_attach_root("popup", 0)
				if visual_variant >= 0:
					popup = _csx_popup_transition(visual_variant) + popup + _csx_redraw_window()
				done = popup + _csx_call(GENERATED_MODAL_FUNCTIONS["popup"], 0) + done
			# The omission changes only the successful authored Cancel branch's
			# short Resource.Play, never the already-qualified Title choice.
			var scoped_fault := cue_episode and stage == "continue"
			if audio_variant >= 0 and (audio_variant != 1 or cue_episode and not scoped_fault):
				var cue := "generated_cue" if not cue_episode or (scoped_fault and audio_variant == 4) \
					else ("unknown_cue" if scoped_fault and audio_variant == 5 else "modal_cue")
				done = _csx_play(cue, CSX_HOST.AUDIO_PLAY_TYPE_SYSTEM) + done
			var key: int = STAGED_CANCEL_INDEX[stage] if staged else GENERATED_CANCEL_INDEX[stage]
			code += _csx_generated_modal(name, stage, key, done)
			continue
		if catalog_modal and stage == "config":
			entries["ConfigWindow::run"] = code.size()
			code += _csx_enter("ConfigWindow::run") + _csx_create_form("config", "generated_config")
			# Real nested VM call/return at the profile's known Config boundary.
			var nested_poll := _csx_call("GetCommand", 0)
			var at := 0x37622 - nested_poll.size()
			code += PackedByteArray([6]) + _u32(at - code.size() - 5)
			var padding := PackedByteArray()
			padding.resize(at - code.size())
			padding.fill(1) # The validator decodes skipped bytes too; free is one byte.
			code += padding
			code += nested_poll + PackedByteArray([1])
			code += PackedByteArray([6]) + _u32((at - code.size() - 5) & 0xffffffff)
			continue
		entries[stage + "_ready"] = code.size()
		code += _csx_enter(stage + "_ready")
		var ready_poll := code.size()
		code += _csx_poll("next_command") + PackedByteArray([1])
		code += _csx_int(60000) + _csx_call("Sleep", 1) + PackedByteArray([1])
		code += PackedByteArray([6]) + _u32((ready_poll - code.size() - 5) & 0xffffffff)
	if story:
		code += _generated_story_code(entries, code.size(), story_control)
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(entries.size())
	for name: String in entries:
		functions += _u32(entries[name]) + _name(name)
	code += _csx_int(7) + PackedByteArray([9, 0])
	var foreign := (story_control.begins_with("story-advance") or menu) and story_control.ends_with("-foreign")
	_write_program(path, code, functions, _staged_discovery_objects(story, foreign, false, menu, bgm or story_sound,
		story_control.begins_with("story-advance-fade")) if staged else PackedByteArray())


# Ordinary script calls, not assigned VM state. Only this generated fixture
# places distinct real modal polls at the reviewed title profile boundaries.
static func _pad_modal_fixture(code: PackedByteArray, at: int) -> PackedByteArray:
	assert(at >= code.size() + 5)
	code += PackedByteArray([6]) + _u32(at - code.size() - 5)
	var padding := PackedByteArray()
	padding.resize(at - code.size())
	padding.fill(1)
	return code + padding


static func _named_modal_poller(code: PackedByteArray, function: String, receiver: String,
		sprite: String, page: String, poll_return: int) -> PackedByteArray:
	code += PackedByteArray([4]) + _name(function) + _u32(1) + PackedByteArray([0]) + _name(receiver) + _name("this")
	code += _csx_create_form(sprite, page)
	var poll := _csx_call("GetCommand", 0)
	var at := poll_return - poll.size()
	code = _pad_modal_fixture(code, at) + poll + PackedByteArray([1])
	return code + PackedByteArray([6]) + _u32((at - code.size() - 5) & 0xffffffff)


static func _write_named_modal_fixture(path: String, mode: String) -> void:
	var entries := {"main": 0}
	var code := _csx_enter("main") + _csx_load_staged_discovery()
	var restart := code.size()
	code += _csx_call("Title", 0)
	code += PackedByteArray([6]) + _u32((restart - code.size() - 5) & 0xffffffff)
	entries["Title"] = code.size()
	code += _csx_enter("Title") + _csx_clear_roots() + _csx_attach_root("form")
	code += _csx_create_form()
	var title_poll := code.size()
	code += _csx_call("GetCommand", 0)
	code += PackedByteArray([7, 0]) + _u32((title_poll - code.size() - 6) & 0xffffffff)
	var config_at := 0x1200
	var keep_title := mode in ["named-modals-retained-title", "named-modals-nested-config", "named-modals-dynamic-retained"]
	var load_call := (PackedByteArray() if keep_title else _csx_clear_roots()) + _csx_attach_root("continue", 2 if keep_title else 1)
	load_call += _story_field("named_load", "fLoad", _csx_int(0 if mode == "named-modals-save" else -1))
	load_call += _csx_data("named_load") + _csx_call("run", 1, true)
	var load_at := 0x27233 - load_call.size()
	for choice: String in ["config", "continue"]:
		code += _csx_data("receipt") + PackedByteArray([10, 6]) + _name("strID")
		code += _csx_string(ENTIS_COMPARE.TITLE_DISCOVERY[choice]) + PackedByteArray([14, 1, 7, 0]) + _u32(5)
		var to_load := choice == "continue" or mode == "named-modals-swapped"
		code += PackedByteArray([6]) + _u32(((load_at if to_load else config_at) - code.size() - 5) & 0xffffffff)
	code += PackedByteArray([6]) + _u32((title_poll - code.size() - 5) & 0xffffffff)
	entries["GetCommand"] = code.size()
	code += _csx_enter("GetCommand") + _csx_poll("receipt", 20)
	code += _csx_int(5) + _csx_call("Sleep", 1) + PackedByteArray([1, 9, 0])
	code = _pad_modal_fixture(code, config_at)
	if mode == "named-modals-nested-config":
		code += _csx_call("ConfigOverlay", 0) + PackedByteArray([9, 1])
		entries["ConfigOverlay"] = code.size()
		code += _csx_enter("ConfigOverlay") + _csx_attach_root("popup", 2) + _csx_create_form("popup", "generated_config")
		code += _csx_attach_root("config", 3)
	else:
		code += (PackedByteArray() if keep_title else _csx_clear_roots()) + _csx_attach_root("config", 2 if keep_title else 1)
	code += _csx_data("named_config") + _csx_call("run", 1, true) + PackedByteArray([9, 1])
	code = _pad_modal_fixture(code, load_at) + load_call + PackedByteArray([9, 1])
	entries["LoadSaveWindow::run"] = code.size()
	code = _named_modal_poller(code, "LoadSaveWindow::run", "LoadSaveWindow", "continue",
		"ID_PAGE_SAVE" if mode == "named-modals-save" else "ID_PAGE_LOAD", 0x33cba)
	entries["ConfigWindow::run"] = code.size()
	code = _named_modal_poller(code, "ConfigWindow::run", "ConfigWindow", "config",
		"ID_PAGE_LOAD" if mode == "named-modals-wrong-page" else "ID_PAGE_CONFIG", 0x37622)
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(entries.size())
	for name: String in entries:
		functions += _u32(entries[name]) + _name(name)
	code += _csx_int(7) + PackedByteArray([9, 0])
	_write_program(path, code, functions, _staged_discovery_objects(false, false, true))


static func _write_fixture_bytes(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	var ok := file.get_error() == OK
	file.close()
	return ok


static func _single_story_start(scenario: String) -> bool:
	return scenario.begins_with("story-advance-audio") or scenario.begins_with("story-advance-fade")


static func _staged_entis_forms(config_button: bool, story := false, named_modals := false,
		story_config := false, scenario := "") -> PackedByteArray:
	var bgm := scenario.begins_with("story-config-bgm")
	var xml := '<forms><image id="demo_pixel" src="tile.eri"/><style id="demo"><normal image="demo_pixel"/></style>'
	if bgm:
		xml += '<style id="demo_rail"><arrange type="horz"/><normal bar="demo_pixel"/></style>'
	var duplicate := scenario.begins_with("story-title-duplicate")
	xml += '<page id="generated_form" width="192" height="%d">' % (120 if duplicate else 96)
	if config_button:
		xml += '<button id="ID_CONFIG" style="demo" x="137" y="22"/>'
	if scenario == "story-title-duplicate":
		xml += '<button id="ID_CONFIG" style="demo" x="60" y="22"/>'
	elif scenario == "story-title-duplicate-overlap":
		xml += '<button id="ID_CONFIG" style="demo" x="24" y="57"/>'
	if story:
		xml += '<button id="ID_START" style="demo" x="80" y="%d"/>' % (88 if duplicate else 40)
	if not _single_story_start(scenario):
		xml += '<button id="ID_CONTINUE" style="demo" x="24" y="57"/>'
	xml += '</page>'
	xml += '<page id="generated_config" width="520" height="120"><image rsrc="demo_pixel" x="16" y="16"/></page>'
	if story_config:
		xml += '<page id="story_quick" width="300" height="50"><button id="ID_CONFIG" style="demo" x="241" y="19"/></page>'
	if named_modals or story_config:
		xml += '<page id="ID_PAGE_SAVE_INDEX" width="20" height="16"><image rsrc="demo_pixel"/>'
		if scenario.begins_with("named-modals-dynamic-path"):
			xml += '<button id="ID_GENERATED_SLOT" style="demo" x="6" y="6"/>'
		xml += '</page>'
		for page: String in ["ID_PAGE_CONFIG", "ID_PAGE_LOAD", "ID_PAGE_SAVE"]:
			var spaced := scenario == "named-modals-dynamic-path" and page != "ID_PAGE_CONFIG"
			xml += '<page id="%s" width="%d" height="%d"><image rsrc="demo_pixel" x="16" y="16"/>' % [page, 700 if spaced else 520, 200 if spaced else 120]
			if scenario.begins_with("named-modals-dynamic") and page != "ID_PAGE_SAVE":
				xml += '<button id="ID_GENERATED_TOGGLE" style="demo" x="%d" y="30"/>' % (555 if spaced else 120)
				xml += '<button id="ID_GENERATED_RADIO" style="demo" x="%d" y="%d"/>' % [555 if spaced else 215, 90 if spaced else 65]
				if scenario == "named-modals-dynamic-duplicate":
					xml += '<button id="ID_GENERATED_TOGGLE" style="demo" x="285" y="30"/>'
			if bgm and page == "ID_PAGE_CONFIG":
				var rail := '<scroll_bar id="ID_VOL_BGM" style="demo_rail" x="%d" y="%d" width="258" height="24"/>'
				xml += rail % [33 if scenario == "story-config-bgm-relocated" else 118, 47]
				if scenario == "story-config-bgm-ambiguous":
					xml += rail % [62, 81]
			if page != "ID_PAGE_CONFIG":
				for i in range(1, 10):
					# The native projection has a true minimum-sized Control.
					# A healthy distinct-parent fixture must not hide its
					# siblings beneath overlapping hit rectangles.
					var x := 20 + 175 * ((i - 1) % 3) if spaced else 30 * i
					var y := 15 + 50 * floori(float(i - 1) / 3.0) if spaced else 50
					xml += '<object id="ID_SELECT%02d" style="ID_PAGE_SAVE_INDEX" x="%d" y="%d"/>' % [i, x, y]
			xml += '</page>'
	var sound := scenario.begins_with("story-advance-audio")
	return _pack_staged_forms(xml + '</forms>', bgm or _single_story_start(scenario), sound)


static func _pack_staged_forms(xml: String, codec_art := false, story_sound := false) -> PackedByteArray:
	# The generated 2x2 Gray8 zero-residual frame used by the codec smoke.
	var tile := "456e7469731a0000".hex_decode() + _u32(0x03000100) + _u32(0)
	tile.append_array("Entis Rasterized Image".to_ascii_buffer())
	tile.resize(64)
	var info := PackedByteArray()
	for value: int in [0x00020100, 0x03020000, 0xffffffff, 2, 2, 2, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0]:
		info += _u32(value)
	tile += _section("Header  " if codec_art else "Header", _section("ImageInf", info))
	tile += _section("Stream  " if codec_art else "Stream", _section("ImageFrm", PackedByteArray([8, 0, 0, 8, 0x28])))
	var members := {"system.inf": xml.to_utf8_buffer(), "tile.eri": tile}
	if story_sound:
		# Keep this presence/omission fixture independent of resampling phase.
		for name: String in STORY_SOUND_FILES:
			members[name] = _tiny_generated_music(STORY_SOUND_FILES[name], roundi(AudioServer.get_mix_rate()))
	elif codec_art:
		members["bgm_fixture.mio"] = _tiny_generated_music()
	var offset := 16 + 4 + 40 * members.size()
	for name: String in members:
		offset += name.length()
	var directory := _u32(members.size())
	var payloads := PackedByteArray()
	for name: String in members:
		var payload: PackedByteArray = members[name]
		directory += _u32(payload.size()) + _u32(0) + _u32(0) + _u32(0)
		directory += _u32(offset + payloads.size()) + _u32(0) + _u32(0) + _u32(0) + _u32(0)
		directory += _u32(name.length()) + name.to_ascii_buffer()
		payloads += _section("filedata", payload)
	var header := "456e7469731a0000".hex_decode() + _u32(0x02000400) + _u32(0)
	header.append_array("ERISA-Archive file".to_ascii_buffer())
	header.resize(64)
	return header + _section("DirEntry", directory) + payloads


# Stage only generated files. The separate owned child loads all objects,
# forms and input XML through its ordinary launcher/CSX runtime.
func _stage_entis_input_fixture(args: PackedStringArray) -> void:
	var dir := DirAccess.open(args[0]) if args.size() == 2 and args[0].is_absolute_path() else null
	var title_modes := ["story-title-duplicate", "story-title-duplicate-overlap"]
	var menu_modes := ["story-config", "story-config-no-poll", "story-config-untyped", "story-config-foreign",
		"story-config-disabled", "story-config-flush", "story-config-wrong-page", "story-config-no-cancel", "story-config-still-open", "story-config-residual",
		"story-config-bgm", "story-config-bgm-relocated", "story-config-bgm-disabled", "story-config-bgm-ambiguous",
		"story-config-bgm-peek", "story-config-bgm-knob-only", "story-config-bgm-model-only", "story-config-bgm-restart"]
	if dir == null or (args[1] not in menu_modes and args[1] not in title_modes and args[1] not in ["both", "continue-only", "named-modals", "named-modals-swapped", "named-modals-save", "named-modals-wrong-page", "named-modals-retained-title", "named-modals-nested-config", "named-modals-dynamic", "named-modals-dynamic-retained", "named-modals-dynamic-duplicate", "named-modals-dynamic-path", "named-modals-dynamic-path-overlap", "story", "story-unready", "story-foreign", "story-advance", "story-advance-positive-compare", "story-advance-direct-positive-compare", "story-advance-direct", "story-advance-direct-global", "story-advance-direct-foreign", "story-advance-window-global", "story-advance-window-foreign", "story-advance-ambiguous", "story-advance-mouse", "story-advance-no-output", "story-advance-glyph-transparent"]) \
			or not dir.get_directories().is_empty() or not dir.get_files().is_empty():
		quit(2)
		return
	var named := args[1].begins_with("named-modals")
	var menu: bool = args[1] in menu_modes
	if not _write_staged_input_bundle(dir.get_current_dir(), args[1], named, menu):
		quit(2)
		return
	print("ENTIS_GENERATED_INPUT_FIXTURE=READY")
	quit(0)


static func _write_staged_input_bundle(folder: String, variant: String, named: bool, menu: bool) -> bool:
	var system := folder.path_join("game/system")
	if DirAccess.make_dir_recursive_absolute(system) != OK or not _write_fixture_bytes(
			system.path_join("demo_forms.noa"), _staged_entis_forms(variant != "continue-only" and not _single_story_start(variant),
				variant.begins_with("story"), named, menu, variant)):
		return false
	for mode: String in STAGED_CANCEL_INDEX:
		var xml := '<filter><key_assign><input device="keyboard" key="code:1BH"/>'
		xml += '<output device="joystick" key="button:%d"/></key_assign></filter>' % (STAGED_CANCEL_INDEX[mode] - 4)
		if not _write_fixture_bytes(system.path_join(mode + ".xml"), xml.to_utf8_buffer()):
			return false
	if variant.begins_with("story-advance") or menu:
		var mapping := '<key_assign><input device="keyboard" key="code:0DH"/><output device="joystick" key="down"/></key_assign>'
		if variant == "story-advance-ambiguous":
			mapping += '<key_assign><input device="keyboard" key="code:0DH"/><output device="joystick" key="up"/></key_assign>'
		elif variant == "story-advance-mouse":
			mapping = '<key_assign><input device="mouse" key="code:1"/><output device="joystick" key="down"/></key_assign>'
		if not _write_fixture_bytes(system.path_join("story.xml"), ("<filter>" + mapping + "</filter>").to_utf8_buffer()):
			return false
	if named:
		_write_named_modal_fixture(system.path_join("yosuga.csx"), variant)
	else:
		_write_discovery_fixture(system.path_join("yosuga.csx"), false, "title", false, true, -1, -1, true, variant if variant.begins_with("story") else "")
	return FileAccess.file_exists(system.path_join("yosuga.csx"))


func _discovery_sprite(vm: Variant, position: Vector2i, color: Color, id := "") -> Variant:
	var sprite: Variant = vm.create_object("Sprite")
	sprite.create_sprite(0x04000001, 64, 64)
	sprite.position = position
	sprite.is_visible = true
	sprite.image.fill(color)
	sprite.texture = ImageTexture.create_from_image(sprite.image)
	if not id.is_empty():
		sprite.is_button = true
		sprite.btn_id = id
		sprite.btn_normal_img = sprite.image
		sprite.btn_normal_tex = sprite.texture
	return sprite


# Both the hosted regression and the owned channel use this one real fixture.
func _boot_discovery(launcher: Variant, game: String, include_continue: bool, include_config := true) -> Variant:
	if not launcher.boot_game_dir(game).ok:
		return null
	var p: Variant = launcher.active_player
	var vm: Variant = p.vm
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	vm.data_by_name["window"] = window
	vm.data_by_name["receipt"] = null
	vm.data_by_name["next_command"] = vm.create_object("WndSpriteCmd")
	vm.data_by_name["config"] = _discovery_sprite(vm, Vector2i(16, 16), Color.GOLD)
	vm.data_by_name["continue"] = _discovery_sprite(vm, Vector2i(16, 16), Color.CORNFLOWER_BLUE)
	var skin: Variant = vm.create_object("ResourceManager")
	skin.skin_pages = {"generated_form": {"width": 192, "height": 96}, "generated_config": {"width": 520, "height": 120}}
	vm.data_by_name["skin"] = skin
	var form: Variant = _discovery_sprite(vm, Vector2i.ZERO, Color.TRANSPARENT)
	vm.data_by_name["form"] = form
	window.add_sprite(1, form)
	if include_config:
		form.add_sprite(1, _discovery_sprite(vm, Vector2i(16, 16), Color.GREEN, "ID_CONFIG"))
	if include_continue:
		form.add_sprite(2, _discovery_sprite(vm, Vector2i(96, 16), Color.RED, "ID_CONTINUE"))
	return p


func _wait_discovery_offer(p: Variant) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var offer := ENTIS_COMPARE.observe_title_actions(p)
		if not offer.is_empty():
			return offer
	return {}


# The destination comes from the executing CSX stack and its independently
# ready projection. Do not infer it from the selected control or receipt.
func _settle_discovery(p: Variant, timeout_ms := 2000) -> Dictionary:
	var vm: Variant = p.vm
	var window: Variant = vm.native_ui_host_window()
	var receipt: Variant = vm.data_by_name["receipt"]
	if not receipt is CSX_HOST.HostWndSpriteCmd or receipt.host != p.host:
		return {}
	var accepted_at := -1
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(p) or not p.is_running or p.vm != vm or vm.native_ui_host_window() != window:
			return {}
		if accepted_at < 0 and receipt.fields.has("strID") and p.host.pending_command_count() == 0:
			accepted_at = Time.get_ticks_usec()
		if accepted_at < 0 or vm.call_stack.is_empty() or p._presentation_held:
			continue
		var frame_name: String = vm.call_stack[-1].name
		if frame_name not in ["config_ready", "continue_ready"] or vm.cooperative_sleep_deadline_usec <= 0:
			continue
		var branch := frame_name.trim_suffix("_ready")
		var sprite: Variant = vm.data_by_name[branch]
		var wrapper: Control = p.host_sprite_controls.get(sprite.get_instance_id())
		var roots: Array = window.root_sprites
		if wrapper == null or not wrapper.is_visible_in_tree() or roots.size() != 1 or roots[0] != sprite or sprite.is_button \
				or not p._native_window_ready_for_input(window) \
				or p.host.is_native_command_dispatch_pending(window.get_instance_id()):
			continue
		var image: Image = window.readback_bitmap().image
		var expected := Color.GOLD if branch == "config" else Color.CORNFLOWER_BLUE
		var accepted: Variant = ENTIS_COMPARE.TITLE_DISCOVERY.find_key(receipt.fields.get("strID"))
		if not accepted is String or image == null or not Rect2i(Vector2i.ZERO, image.get_size()).has_point(Vector2i(32, 32)) \
				or image.get_pixel(32, 32).to_rgba32() != expected.to_rgba32():
			return {}
		return {"accepted": accepted, "scene": "config" if branch == "config" else "load",
			"after_us": Time.get_ticks_usec() - accepted_at}
	return {}


# One scoped transaction per isolated generated application. The parent
# closes stdin after one fixed-width request; overlong or missing requests
# do not dispatch. Only typed packets, not credentials or raw media, leave.
const CHANNEL_PREFIX := "ENTIS_TITLE_CHANNEL_V1 "


func _run_discovery_channel(args: PackedStringArray) -> void:
	if args.size() != 2 or args[0].length() != 32 or args[1] not in ["both", "config-only"]:
		quit(2)
		return
	var nonce := args[0]
	for byte: int in nonce.to_utf8_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			quit(2)
			return
	var game := OS.get_cache_dir().path_join("entis-channel-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(2)
		return
	var path := system.path_join("yosuga.csx")
	_write_discovery_fixture(path)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	var p: Variant = _boot_discovery(launcher, game, args[1] == "both")
	var result := {}
	if p != null:
		var offer := await _wait_discovery_offer(p)
		if not offer.is_empty():
			print(CHANNEL_PREFIX + JSON.stringify({"nonce": nonce, "kind": "offer", "enabled": offer.targets.keys()}))
			var op := OWNED_WIRE.read_single_request(OS.read_buffer_from_stdin, nonce, ENTIS_COMPARE.CHANNEL_CODES)
			if op == "X":
				result = {"kind": "closed"}
			elif ENTIS_COMPARE.CHANNEL_CODES.has(op):
				var name: String = ENTIS_COMPARE.CHANNEL_CODES[op]
				if ENTIS_COMPARE.submit_title_action(p, offer, name) == {"name": name}:
					var watch := ENTIS_COMPARE.watch_title_receipt(p, offer, name)
					if not watch.is_empty():
						p.host.native_command_consumed.connect(watch.listener)
						result = await _settle_discovery(p)
						p.host.native_command_consumed.disconnect(watch.listener)
						var sealed := ENTIS_COMPARE.seal_title_action(watch, result.get("scene", ""))
						if not sealed.is_empty() and result.get("accepted") == sealed.accepted:
							result["kind"] = sealed.kind
						else:
							result = {}
	launcher.stop_game()
	launcher.free()
	var clean := DirAccess.remove_absolute(path) == OK and DirAccess.remove_absolute(system) == OK \
		and DirAccess.remove_absolute(game) == OK
	if not result.is_empty() and clean:
		result["nonce"] = nonce
		print(CHANNEL_PREFIX + JSON.stringify(result))
		quit(0)
	else:
		quit(2)


func _exercise_title_discovery(launcher: Variant, game: String, path: String) -> void:
	_write_discovery_fixture(path)
	var retired := {}
	for trial: int in 5:
		var branch := "continue" if trial == 1 else "config"
		var include_continue := trial != 2
		if trial >= 2:
			_write_discovery_fixture(path, trial == 3, "loose" if trial == 2 else "title")
		var p: Variant = _boot_discovery(launcher, game, include_continue)
		if p == null:
			_check(false, "Generated title exploration application boots")
			break
		var offer := await _wait_discovery_offer(p)
		if offer.is_empty():
			_check(false, "Generated title published an authored command poll")
			launcher.stop_game()
			continue
		var receipt: Variant = p.vm.data_by_name["receipt"]
		if not receipt is CSX_HOST.HostWndSpriteCmd or receipt.host != p.host:
			_check(false, "Generated CSX must have constructed its owned native WndSpriteCmd")
			launcher.stop_game()
			continue
		_check(offer.targets.keys() == (["config", "continue"] if include_continue else ["config"]),
			"Live front controls declare both actions, or only Config after Continue is removed")
		var title_frame: Variant = p.vm.call_stack[-2]
		var front: Variant = p.vm.front_native_modal_frame()
		_check((front == null if trial == 2 else front == title_frame),
			"Real generated CreateFormPage belongs to the immediate Title, not to its GetCommand")
		_check(ENTIS_COMPARE._title_action_snapshot(p, p.vm.call_stack[-1].return_ip + 1).get("reason") 			== "port_title_return_unverified", "Same live Title owner does not cover a wrong continuation")
		_check(ENTIS_COMPARE.submit_title_action(p, {"spent": false}, branch).is_empty() \
			and p.host.pending_command_count() == 0, "A malformed discovery offer cannot dispatch an input")
		if not retired.is_empty():
			_check(ENTIS_COMPARE.submit_title_action(p, retired, branch).is_empty() \
				and p.host.pending_command_count() == 0, "An old hosted player offer cannot drive this title")
		if not include_continue:
			_check(ENTIS_COMPARE.submit_title_action(p, offer, "continue").is_empty() \
				and p.host.pending_command_count() == 0, "Missing Continue cannot dispatch an input")
			offer = ENTIS_COMPARE.observe_title_actions(p)
		if trial == 0:
			var blocker := Button.new()
			blocker.position = offer.targets[branch][2] - Vector2(16, 16)
			blocker.size = Vector2(32, 32)
			var blocker_presses: Array[bool] = []
			blocker.button_down.connect(func() -> void: blocker_presses.append(true))
			root.add_child(blocker)
			_check(ENTIS_COMPARE.submit_title_action(p, offer, branch).is_empty() \
				and p.host.pending_command_count() == 0 and blocker_presses.is_empty(), \
				"An overlapping widget refuses dispatch before mouse down")
			blocker.free()
			# A generated nested form instance takes its own authored item
			# ID, not its template page ID, in the actual Sprite parent chain.
			var source_form: CSX_HOST.HostSprite = p.vm.data_by_name["form"]
			var source_button := source_form.find_form_item("ID_CONFIG")
			var nested: CSX_HOST.HostSprite = _discovery_sprite(p.vm, Vector2i.ZERO, Color.TRANSPARENT)
			nested.fields["form_page_id"] = "GENERATED_TEMPLATE"
			nested.fields["form_item_id"] = "GENERATED_NESTED04"
			source_form.add_sprite(3, nested)
			nested.add_sprite(1, source_button)
			p._sync_host_window_canvas()
			offer = ENTIS_COMPARE.observe_title_actions(p)
		retired = ENTIS_COMPARE.observe_title_actions(p)
		var queued := ENTIS_COMPARE.submit_title_action(p, offer, branch)
		_check(queued == {"name": branch} and receipt is CSX_HOST.HostWndSpriteCmd \
			and not receipt.fields.has("strID"), "Pointer queues one command; the CSX factory record has not been filled")
		_check(ENTIS_COMPARE.submit_title_action(p, offer, branch).is_empty(), "The same offer is never spent twice")
		var watch := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
		if watch.is_empty():
			_check(false, "The owned viewport queue arms its exact pending command receipt")
			launcher.stop_game()
			continue
		var window: int = offer.owner[2]
		var source: int = offer.targets[branch][1]
		var pending: Dictionary = p.host.peek_command_for_window(window)
		if trial == 0 or trial == 1:
			var expected_leaf: String = "ID_CONFIG" if trial == 0 else "ID_CONTINUE"
			var prefix := "generated_form\\GENERATED_NESTED04" if trial == 0 else "generated_form"
			var expected_full := prefix + "\\" + expected_leaf + "\\" + expected_leaf
			_check(pending.id == expected_leaf and pending.full_id == expected_full \
				and pending.notification == 0 and pending.parameter == 0,
				"Normal projected pointer must queue exact native 45b580 sender ancestry, duplicated sender and leaf")
		var seq: int = pending.sequence
		if trial == 0 or trial == 4:
			var correct: Variant = p.vm.create_object("WndSpriteCmd")
			correct.fields = {"strID": pending.id, "strFullID": pending.full_id,
				"nNotification": pending.notification, "nParameter": pending.parameter}
			if trial == 0:
				_exercise_title_command_refusals(p, offer, branch, [window, seq, source], correct)
			else:
				p.host.begin_command_scope("retired_title_fixture")
				watch.listener.call(window, seq, source, correct)
				_check(ENTIS_COMPARE._unsettled_title_action(watch, branch).get("reason") == "port_consume_context_unverified"
					and ENTIS_COMPARE.watch_title_receipt(p, offer, branch).is_empty(),
					"Neither an authentic-looking callback nor arming can revive the retired command generation")
				launcher.stop_game()
				continue
		p.host.native_command_consumed.connect(watch.listener)
		var settled := await _settle_discovery(p, 250 if trial == 3 else 2000)
		p.host.native_command_consumed.disconnect(watch.listener)
		_check(ENTIS_COMPARE._matches_title_command_fields(receipt.fields, pending) and p.host.pending_command_count() == 0 \
			and watch.state.seen == 1 and watch.state.name == branch,
			"Only CSX GetCommand consumes the scoped viewport command and fills its factory WndSpriteCmd")
		if trial == 0:
			_exercise_native_usage_consumer(p.vm, receipt.fields.strFullID)
		var sealed := ENTIS_COMPARE.seal_title_action(watch, settled.get("scene", ""))
		if trial == 3:
			_check(settled.is_empty() and sealed.is_empty(),
				"Accepted command without a new destination is not a settled action")
			_check(ENTIS_COMPARE._unsettled_title_action(watch, branch) == {
				"kind": "refused", "reason": "port_ready_unverified"}, "Typed acceptance without a fresh destination is not ready")
		else:
			_check(sealed.get("scene") == ("config" if branch == "config" else "load") \
				and ENTIS_COMPARE.observe_title_actions(p).is_empty(),
				"The independently ready projection shows the branch output and retires both title actions")
		launcher.stop_game()
	await _exercise_title_projection_refusals(launcher, game, path, retired)
	if failures == 0:
		print("PASS generated Entis title discovery: two live offers, viewport queue, CSX acceptance, two independent ready branches; retired and missing offers refuse")


func _exercise_native_usage_consumer(vm: CSX_VM, full_id: String) -> void:
	var prefix_pattern := "&generated_form\\\\GENERATED_NESTED&(<0-9>*)&\\\\ID_CONFIG&"
	var captures: Array = []
	_check(vm._dispatch_string_method(full_id, "IsMatchUsage", [prefix_pattern, captures]) == ""
		and captures == ["04"], "The actual native-form command prefix captures the authored slot including zero padding")
	var wildcard_pattern := "%s&\\\\GENERATED_NESTED&(<0-9>*)&\\\\ID_CONFIG&"
	_check(vm._dispatch_string_method(full_id, "IsMatchUsage", [wildcard_pattern, captures]) == ""
		and captures == ["04"], "Current wildcard-plus-quoted-prefix consumer accepts the actual repeated sender ancestry")
	for invalid in ["other_" + full_id, full_id.replace("04", "A4"),
			full_id.replace("GENERATED_NESTED", "WRONG_NESTED"), full_id.replace("\\", "\\\\"),
			full_id.replace("\\ID_CONFIG", "ID_CONFIG")]:
		captures.assign(["untouched"])
		_check(vm._dispatch_string_method(invalid, "IsMatchUsage", [prefix_pattern, captures]) != ""
			and captures == ["untouched"], "A native pattern rejects wrong owner ancestry, separators or nonnumeric slots")
	_check(vm._dispatch_string_method("A\\B&CD-tail", "IsMatchUsage", ["&A\\\\B\\&C&D", captures]) == "",
		"Quoted syntax consumes escaped slash and delimiter; ordinary literal follows it")
	_check(vm._dispatch_string_method("A\\B-tail", "IsMatchUsage", ["A\\\\B", captures]) == "",
		"Unquoted backslash consumes one literal escaped character")
	_check(vm._dispatch_string_method("A/B-tail", "IsMatchUsage", ["A\\\\B", captures]) != "",
		"Native consumption does not normalize forward and backward slashes")
	_check(vm._dispatch_string_method("A-tail", "IsMatchUsage", ["A\\", captures]) != "",
		"A trailing unquoted escape is not a successful native pattern")


func _exercise_title_command_refusals(p: Variant, offer: Dictionary, branch: String, binding: Array, correct: CSX_HOST.HostWndSpriteCmd) -> void:
	var wrong_notice: Variant = p.vm.create_object("WndSpriteCmd")
	wrong_notice.fields = correct.fields.duplicate()
	wrong_notice.fields.nNotification = false # Numeric equality is not a typed field.
	var incomplete: Variant = p.vm.create_object("WndSpriteCmd")
	incomplete.fields = correct.fields.duplicate()
	incomplete.fields.erase("strFullID")
	var plain: Variant = p.vm.create_object("Window")
	plain.fields = correct.fields.duplicate()
	for index in range(3):
		var shifted := binding.duplicate()
		shifted[index] += 1
		var foreign := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
		foreign.listener.callv(shifted + [correct])
		_check(ENTIS_COMPARE._unsettled_title_action(foreign, branch).get("reason") == "port_consume_command_unverified",
			"Wrong window, sequence or sprite is not the scoped command")
	for output: Object in [wrong_notice, incomplete, plain]:
		var rejected := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
		rejected.listener.callv(binding + [output])
		_check(ENTIS_COMPARE._unsettled_title_action(rejected, branch).get("reason") == "port_consume_output_unverified",
			"Malformed fields and a plain Window cannot attest typed command output")
	var duplicate := ENTIS_COMPARE.watch_title_receipt(p, offer, branch)
	_check(ENTIS_COMPARE._unsettled_title_action(duplicate, branch).get("reason") == "port_consume_not_observed",
		"Not observing a typed callback is not evidence that the queue did not advance")
	duplicate.listener.callv(binding + [correct])
	duplicate.listener.callv(binding + [correct])
	_check(ENTIS_COMPARE._unsettled_title_action(duplicate, branch).get("reason") == "port_consume_duplicate",
		"Repeated typed callbacks cannot attest a unique command")


func _exercise_title_projection_refusals(launcher: Variant, game: String, path: String, prior: Dictionary) -> void:
	for form_owner: String in ["foreign", "title"]:
		var reason := "port_title_owner_unverified" if form_owner == "foreign" else "port_title_targets_unavailable"
		_write_discovery_fixture(path, false, form_owner)
		var p: Variant = _boot_discovery(launcher, game, false, form_owner == "foreign")
		if p == null:
			_check(false, "Generated title refusal fixture must boot")
			return
		var deadline := Time.get_ticks_msec() + 1000
		var witnessed := false
		while Time.get_ticks_msec() < deadline:
			await process_frame
			var snapshot := ENTIS_COMPARE._title_action_snapshot(p)
			if snapshot.get("reason", "") != reason:
				continue
			var vm: Variant = p.vm
			var expected_frame: Variant = vm.call_stack[-1] if form_owner == "foreign" else vm.call_stack[-2]
			if vm.front_native_modal_frame() != expected_frame or not expected_frame.has_native_command_poll:
				continue
			witnessed = true
			break
		var stale := prior.duplicate(true)
		_check(witnessed and ENTIS_COMPARE.observe_title_actions(p).is_empty() and stale.get("spent") == false
			and ENTIS_COMPARE.submit_title_action(p, stale, "config").is_empty()
			and stale.get("spent") == true and p.host.pending_command_count() == 0,
			"A different live modal or no supported target refuses even a prior offer without sending input")
		launcher.stop_game()


# A real generated modal reaches the profile's typed Config return site,
# with synthetic controls. Only the existing title operation is ever sent.
func _exercise_modal_catalog(launcher: UrgalLauncher, game: String, path: String, projected: bool) -> void:
	_write_discovery_fixture(path, false, "title", true)
	var p: Variant = _boot_discovery(launcher, game, false)
	if p == null:
		_check(false, "Generated successor catalog fixture must boot")
		return
	var trace := UrgalRuntimeTrace.new()
	var trace_path := game.path_join("catalog-trace.jsonl")
	trace._file = FileAccess.open(trace_path, FileAccess.WRITE)
	p._runtime_trace = trace

	var vm := p.vm as CSX_VM
	var window := vm.native_ui_host_window()
	var config := vm.data_by_name["config"] as CSX_HOST.HostSprite
	var first := _discovery_sprite(vm, Vector2i(64, 0), Color.SEA_GREEN, "GENERATED_COMMAND") as CSX_HOST.HostSprite
	var second := _discovery_sprite(vm, Vector2i(140, 0), Color.ROYAL_BLUE, "GENERATED_COMMAND") as CSX_HOST.HostSprite
	second.full_btn_id = "generated/other"
	var disabled := _discovery_sprite(vm, Vector2i(218, 0), Color.RED, "GENERATED_DISABLED") as CSX_HOST.HostSprite
	disabled.enable(false)
	var hidden := _discovery_sprite(vm, Vector2i(296, 0), Color.RED, "GENERATED_HIDDEN") as CSX_HOST.HostSprite
	hidden.is_visible = false
	var outside := _discovery_sprite(vm, Vector2i(930, 0), Color.RED, "GENERATED_OFFSCREEN") as CSX_HOST.HostSprite
	var anonymous := _discovery_sprite(vm, Vector2i(374, 0), Color.RED, "GENERATED_EMPTY") as CSX_HOST.HostSprite
	anonymous.btn_id = ""
	if not projected:
		first.enable(false)
		second.enable(false)
	for child: CSX_HOST.HostSprite in [first, second, disabled, hidden, outside, anonymous]:
		config.add_sprite(1, child)

	var title := await _wait_discovery_offer(p)
	_check(not title.is_empty() and ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(),
		"Title projection is not a successor catalog checkpoint")
	var result := await ENTIS_COMPARE._authored_title_action(launcher, p, title, "config")
	var expected := "observed" if projected else "unverified"
	_check(result == {"kind": "action", "accepted": "config", "scene": "config", "successor_catalog": expected},
		"The owned action keeps typed Config readiness; its same-frame catalog is only a fixed enum")
	var lease := ENTIS_COMPARE.arm_modal_catalog(p, "config")
	_check(not lease.is_empty() and p.host.pending_command_count() == 0
		and (vm.data_by_name["receipt"] as CSX_HOST.HostWndSpriteCmd).fields.get("strID") == "ID_CONFIG",
		"The actual Config poll is ready without submitting a modal command")
	if not lease.is_empty():
		var catalog := ENTIS_COMPARE.read_modal_catalog(p, lease)
		if projected:
			_check(catalog == {"scene": "config", "commands": [["GENERATED_COMMAND", ""], ["GENERATED_COMMAND", "generated/other"]]},
				"Projected Config provides the two qualified aliases, not disabled, hidden, unbound or offscreen controls")
			_exercise_catalog_refusals(p, vm, window, first, second)
		else:
			_check(catalog.is_empty(), "Ready Config without eligible controls is not an observed catalog")
		_check(ENTIS_COMPARE.read_modal_catalog(p, lease).is_empty(), "The same catalog cannot be read twice")
	trace.finish()
	DirAccess.remove_absolute(trace_path)
	launcher.stop_game()
	if failures == 0:
		print("PASS generated Entis Config catalog: actual published modal, two qualified projected aliases, no modal input"
			if projected else "PASS generated Entis Config catalog: ready modal with unverified successor, no modal input")


func _exercise_catalog_refusals(p: Variant, vm: CSX_VM, window: CSX_HOST.HostWindow,
		first: CSX_HOST.HostSprite, second: CSX_HOST.HostSprite) -> void:
	var read := func() -> Dictionary: return ENTIS_COMPARE.read_modal_catalog(p, ENTIS_COMPARE.arm_modal_catalog(p, "config"))
	var modal := vm.call_stack[-2]
	var poll := vm.call_stack[-1]
	var alive := read.call() as Dictionary
	_check(alive.get("commands", []).size() == 2 and ENTIS_COMPARE.arm_modal_catalog(p, "load").is_empty(),
		"A live Config modal cannot satisfy a Load checkpoint")
	poll.return_ip += 1
	_check(ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(), "A lookalike poll is not the typed continuation")
	poll.return_ip -= 1
	var wrapper := p.host_sprite_controls.get(first.get_instance_id()) as Control
	modal.has_native_command_poll = false
	_check(wrapper != null and wrapper.is_visible_in_tree() and ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(),
		"A rendered form that has not polled cannot declare native actions")
	modal.has_native_command_poll = true

	var other := _discovery_sprite(vm, Vector2i(452, 0), Color.RED, "GENERATED_FOREIGN_ROOT") as CSX_HOST.HostSprite
	window.add_sprite(2, other)
	p._sync_host_window_canvas()
	_check(read.call() == alive, "A foreign projected root is not part of Config's inventory")
	var previous_form := poll.authored_form_ref
	poll.authored_form_ref = weakref(other)
	_check(vm.front_native_modal_frame() == poll and ENTIS_COMPARE.arm_modal_catalog(p, "config").is_empty(),
		"An active foreign frame defeats even an exact Config poll")
	poll.authored_form_ref = previous_form
	window.detach_sprite(other)
	p._sync_host_window_canvas()

	second.full_btn_id = ""
	_check((read.call() as Dictionary).is_empty(), "One unqualified native alias cannot name two eligible projected controls")
	first.enable(false)
	second.enable(false)
	_check((read.call() as Dictionary).is_empty(), "An empty eligible catalog is unverified, not terminal")
	first.enable(true)
	second.enable(true)
	second.full_btn_id = "generated/other"
	var stale := ENTIS_COMPARE.arm_modal_catalog(p, "config")
	p.host.begin_command_scope("generated-retire-catalog")
	_check(not stale.is_empty() and ENTIS_COMPARE.read_modal_catalog(p, stale).is_empty() and stale.spent \
		and (read.call() as Dictionary).is_empty() and p.host.pending_command_count() == 0 \
		and (vm.data_by_name["receipt"] as CSX_HOST.HostWndSpriteCmd).fields.get("strID") == "ID_CONFIG",
		"Retired scope consumes the catalog lease without submitting any modal command")


func _boot_owned_input_fixture(launcher: UrgalLauncher, game: String, layout: int, both := false) -> Variant:
	var p: Variant = _boot_discovery(launcher, game, true, layout == 0 or both)
	if p != null:
		var vm := p.vm as CSX_VM
		vm.data_by_name["popup"] = _discovery_sprite(vm, Vector2i(16, 16), Color.MEDIUM_PURPLE)
		for name: String in GENERATED_CANCEL_INDEX:
			var filter := vm.create_object("InputFilter") as CSX_HOST.HostInputFilter
			filter.input_assignments["button:%d" % GENERATED_CANCEL_INDEX[name]] = [{"device": "keyboard", "key": KEY_ESCAPE}]
			vm.data_by_name[name + "_filter"] = filter
	return p


# The local modal handle is never a comparison key. In this generated
# fixture only, map the current proven projected owner and visible surface
# to its finite semantic page, not to the previously submitted action.
static func _generated_entis_state(state: Dictionary, p: Variant) -> Dictionary:
	if state.get("scene") == "title":
		return {"page": "title"}
	if state.get("scene") != "front_modal":
		return {}
	var vm := p.vm as CSX_VM
	var frame := vm.front_native_modal_frame(false)
	if frame == null:
		return {}
	var kind: Variant = GENERATED_MODAL_FUNCTIONS.find_key(frame.name)
	if not kind is String:
		return {}
	var sprite := vm.data_by_name.get(kind) as CSX_HOST.HostSprite
	if sprite == null or vm.native_modal_surfaces(frame, false) != [sprite]:
		return {}
	var wrapper := p.host_sprite_controls.get(sprite.get_instance_id()) as Control
	if wrapper == null or not wrapper.is_visible_in_tree():
		return {}
	return {"page": {"config": "review_sheet", "continue": "save_shelf", "popup": "follow_up"}[kind]}


# A window readback is a fresh CPU composition of the owned native surfaces
# at a reconciled scene revision. It is not the Godot backbuffer or a submit.
class NativePhaseWindow extends RefCounted:
	static func projected(session: OWNED_INPUT, window: CSX_HOST.HostWindow, scope: int) -> bool:
		if not session._same_session() or window == null or session._vm.native_ui_host_window() != window:
			return false
		var p := session._player
		var host := session._host
		return p.is_running and not p.runtime_shutdown and not host.runtime_shutdown and window.host == host \
			and not p._presentation_held and session._canvas.is_visible_in_tree() \
			and host.current_command_scope() == scope and p._projected_redraw_window_id == window.get_instance_id() \
			and p._projected_redraw_window_revision == window.redraw_revision \
			and p._projected_redraw_host_revision == host.runtime_redraw_revision


class OwnedVisualSession extends RefCounted:
	var _session: OWNED_INPUT
	var _expected: Array[PackedByteArray]
	var _expected_commits: int
	var _max_gap_us: int
	var _phase_window: bool

	func _init(session: OWNED_INPUT, expected: Array[PackedByteArray], paced: bool, phase_window := false) -> void:
		_session = session
		_expected = expected
		_phase_window = phase_window
		_expected_commits = 3 if phase_window else (VISUAL_PACED_CHECKPOINTS + 1 if paced else 2)
		_max_gap_us = VISUAL_PACED_GAP_US if paced else 1_000_000

	func observe() -> Dictionary:
		return _session.observe()

	func _projected(window: CSX_HOST.HostWindow, scope: int) -> bool:
		return NativePhaseWindow.projected(_session, window, scope)

	func _read_phase(window: CSX_HOST.HostWindow) -> int:
		var snapshot := window.readback_bitmap()
		var image := snapshot.image
		if image == null or snapshot.omitted_features != 0 or image.get_size() != Vector2i(800, 600) \
				or image.get_format() != Image.FORMAT_RGBA8:
			return -1
		var bytes := image.get_data()
		for phase in _expected.size():
			if bytes == _expected[phase]:
				return phase
		return -1

	func _consumed(stamp: Dictionary, window: CSX_HOST.HostWindow, scope: int) -> void:
		stamp.accepted_us = Time.get_ticks_usec()
		if not _projected(window, scope):
			stamp.reason = "source_unavailable"
		elif _read_phase(window) != 0:
			stamp.reason = "unverified"
		else:
			stamp.origin = window.redraw_revision
			stamp.revision = stamp.origin
			if _phase_window:
				stamp.samples.append([0, 0, null, [WINDOW_PHASES[0]]])

	func _committed(stamp: Dictionary, window: CSX_HOST.HostWindow, scope: int) -> void:
		if stamp.origin < 0 or not stamp.reason.is_empty():
			return
		if not _projected(window, scope):
			stamp.reason = "source_unavailable"
			return
		var revision := window.redraw_revision
		if revision == stamp.revision:
			return # Repeated callbacks do not add fresh coverage or prove a stall.
		var elapsed := Time.get_ticks_usec() - int(stamp.accepted_us)
		if revision != stamp.revision + 1 or revision > stamp.origin + _expected_commits \
				or elapsed <= stamp.last_us or elapsed - stamp.last_us > _max_gap_us:
			stamp.reason = "capture_gap"
			return
		var phase := _read_phase(window)
		var final_commit: bool = revision == stamp.origin + _expected_commits
		if phase < 0 or final_commit != (phase == _expected.size() - 1) \
				or (not _phase_window and not final_commit and phase == 0 and stamp.mixed_us != null):
			stamp.reason = "unverified"
			return
		if _phase_window:
			stamp.samples[-1][2] = elapsed - stamp.last_us
			stamp.samples.append([revision - stamp.origin, elapsed, null, [WINDOW_PHASES[phase]]])
		elif phase == 1 and stamp.mixed_us == null:
			stamp.mixed_us = elapsed # First changed composite, not the end of its hold.
		stamp.last_us = elapsed
		stamp.revision = revision

	func submit(ticket: RefCounted, selected: String) -> Dictionary:
		# Only this generated media profile's Cancel declares a visual
		# window. The preceding title edge is semantic only.
		if selected != "cancel_request":
			return await _session.submit(ticket, selected)
		if not _session._same_session():
			return {}
		if _phase_window:
			var frame := _session._vm.front_native_modal_frame(false)
			if frame == null or frame.name != GENERATED_MODAL_FUNCTIONS["continue"]:
				return await _session.submit(ticket, selected) # Only this proven local surface layer.
		var window := _session._vm.native_ui_host_window()
		var scope := _session._host.current_command_scope()
		var committed := _session._player.native_window_projection_committed
		var stamp := {"origin": -1, "revision": -1, "accepted_us": -1, "last_us": 0, "mixed_us": null,
			"reason": "", "samples": []}
		var sample := _committed.bind(stamp, window, scope)
		committed.connect(sample)
		var result := await _session.submit(ticket, selected, _consumed.bind(stamp, window, scope))
		if not committed.is_null() and committed.is_connected(sample):
			committed.disconnect(sample)
		if result.get("kind") != "action" or result.get("accepted") != selected:
			return result
		var reason: String = stamp.reason
		var end := Time.get_ticks_usec() - int(stamp.accepted_us)
		if reason.is_empty():
			if stamp.origin < 0 or not _projected(window, scope):
				reason = "source_unavailable"
			elif stamp.revision != stamp.origin + _expected_commits or window.redraw_revision != stamp.revision \
					or end < stamp.last_us or end - stamp.last_us > _max_gap_us:
				reason = "capture_gap"
		if _phase_window:
			var packet := {"boundary": "entis_native_window_cpu_composite", "scope": "entis_generated_preview"}
			packet.merge({"status": "observed", "settled_us": end, "channels": ["preview"], "samples": stamp.samples} \
				if reason.is_empty() else {"status": "incomplete", "reason": reason})
			result["native_window_phases"] = packet
		else:
			result["native_window_visual"] = {"status": "observed", "settled_us": end, "mixed_us": stamp.mixed_us} \
				if reason.is_empty() else {"status": "incomplete", "reason": reason}
		return result


# Own the mixer observation, not the script's playback. Both signals are
# independently matched by the ordinary player session before CSX returns.
class OwnedAudioSession extends RefCounted:
	var _session: OWNED_INPUT
	var _host: CSX_HOST
	var _music: CSX_HOST.HostResource
	var _variant: int
	var _cue_episode: bool

	func _init(session: OWNED_INPUT, host: CSX_HOST, music: CSX_HOST.HostResource, variant: int,
			cue_episode := false) -> void:
		_session = session
		_host = host
		_music = music
		_variant = variant
		_cue_episode = cue_episode

	func observe() -> Dictionary:
		return _session.observe()

	func _retained_music() -> AudioStreamPlayback:
		if not _session._same_session() or not _music.is_playback_active():
			return null
		var bgm := _host.bgm_player
		var cue := _host.system_player
		if not is_instance_valid(bgm) or not is_instance_valid(cue) or bgm.bus != OWNED_AUDIO_BUS \
				or cue.bus != OWNED_AUDIO_BUS or not is_zero_approx(bgm.volume_db) \
				or not is_zero_approx(cue.volume_db) or cue.stream_paused:
			return null
		return bgm.get_stream_playback()

	func submit(ticket: RefCounted, selected: String) -> Dictionary:
		var before := _retained_music()
		var mix := OWNED_MIXER.new()
		var cancel := selected == "cancel_request"
		var overflow := cancel and _variant == 2
		var attached := before != null and not (cancel and _variant == 3 and not _cue_episode) \
			and mix.attach(OWNED_AUDIO_BUS, 0.025 if overflow else 3.0)
		var witness := {"marked": false}
		var on_consumed := func() -> void:
			if attached and not (cancel and _variant == 3) and _retained_music() == before \
					and not _host.system_player.playing:
				witness.marked = mix.mark_receiver()
		var result := await _session.submit(ticket, selected, on_consumed)
		if result.get("kind") == "action" and result.get("accepted") == selected:
			var reason := "source_unavailable" if not attached else ("receiver_unverified" if _cue_episode \
				and not witness.marked else "unverified")
			result["pcm_window"] = {"status": "incomplete", "reason": reason}
			if attached and witness.marked and _retained_music() == before:
				var tree := _host.bgm_player.get_tree()
				if overflow:
					# Leave the observer's tiny ring unread across several real
					# mixer blocks. The fixture script and UI stay unchanged.
					await tree.create_timer(0.18).timeout
				var count := 128 if overflow else roundi(AudioServer.get_mix_rate() * 0.22)
				var window := await mix.read(tree, count)
				if _retained_music() == before:
					result["pcm_window"] = window
		mix.close()
		return result


static func _generated_entis_audio(receipt: Dictionary, cue_episode := false) -> Dictionary:
	var mix: Dictionary = receipt.get("pcm_window", {})
	if mix.get("status") != "observed":
		var reason: String = mix.get("reason", "unverified")
		return {"status": "incomplete", "reason": reason if reason in ["capture_gap", "source_unavailable", \
			"receiver_unverified"] else "unverified"}
	var peak: Variant = mix.get("peak")
	var rate := roundi(AudioServer.get_mix_rate())
	if mix.get("boundary") != OWNED_MIXER.BOUNDARY or mix.get("sample_rate") != rate \
			or mix.get("frames") != roundi(rate * 0.22) or not peak is Vector2 or not peak.is_finite() \
			or absf(peak.y - GENERATED_TONE_AMPLITUDE / 32768.0) >= 0.02 \
			or peak.x < 0.0 or (peak.x > 0.002 and peak.x <= 0.08):
		return {"status": "incomplete", "reason": "unverified"}
	if not cue_episode:
		return {"status": "observed", "cue": peak.x > 0.08}
	# Only these independent generated tones have known signatures; reject
	# other nonquiet peaks instead of labeling them by the requested action.
	if peak.x <= 0.002:
		return {"status": "observed", "cue": null}
	for cue: Array in [["title_choice", GENERATED_TONE_AMPLITUDE], ["modal_cancel", GENERATED_BACK_AMPLITUDE]]:
		if absf(peak.x - float(cue[1]) / 32768.0) < 0.012:
			return {"status": "observed", "cue": cue[0]}
	return {"status": "incomplete", "reason": "unverified"}


static func _generated_entis_cue_episode(receipt: Dictionary, _view: Dictionary) -> Dictionary:
	var cue := _generated_entis_audio(receipt, true)
	var packet := {"scope": "entis_generated_modal_cues", "boundary": OWNED_MIXER.BOUNDARY,
		"end": true, "status": cue.status}
	packet.merge({"windows": [["consume", cue.cue]]} if cue.status == "observed" else {"reason": cue.reason})
	return packet


static func _generated_entis_window_plate(phase: int, phase_window := false) -> Image:
	var expected := Image.create(800, 600, false, Image.FORMAT_RGBA8)
	expected.fill_rect(Rect2i(16, 16, 520, 120),
		Color.MEDIUM_PURPLE if phase == (3 if phase_window else 2) else Color.CORNFLOWER_BLUE)
	if phase == 1 or (phase_window and phase == 2):
		expected.fill_rect(Rect2i(32 if phase == 1 else 144, 32, 64, 64), Color.MEDIUM_PURPLE)
	return expected


static func _generated_entis_popup_state(state: Dictionary, p: Variant) -> Dictionary:
	var ready := _generated_entis_state(state, p)
	if ready.get("page") != "follow_up":
		return ready
	# Verify every byte against the same independent opaque popup rectangle
	# in every mode. No image or fingerprint is sent through the pipe.
	var vm := p.vm as CSX_VM
	var window := vm.native_ui_host_window()
	var screen := window.readback_bitmap()
	var paper := screen.image
	if paper == null or screen.omitted_features != 0 or paper.get_size() != Vector2i(800, 600):
		return {}
	return ready if paper.get_data() == _generated_entis_window_plate(2).get_data() else {}


func _prepare_owned_audio(player: Variant, cue_episode := false) -> CSX_HOST.HostResource:
	var vm := player.vm as CSX_VM
	var host := player.host as CSX_HOST
	AudioServer.add_bus()
	AudioServer.set_bus_name(AudioServer.bus_count - 1, OWNED_AUDIO_BUS)
	host.bgm_player.bus = OWNED_AUDIO_BUS
	host.system_player.bus = OWNED_AUDIO_BUS
	# Only generated resource data is installed; actual Play bytecode is always
	# executed by the hosted VM. There is no direct play call in the adapter.
	var music := _test_sound(vm, "GeneratedLoop", "bgm", false)
	vm.data_by_name["generated_bgm"] = music
	vm.data_by_name["generated_cue"] = _test_sound(vm, "GeneratedPulse", "system", true)
	if cue_episode:
		vm.data_by_name["modal_cue"] = _test_sound(vm, "GeneratedBack", "system", true, GENERATED_BACK_AMPLITUDE)
		vm.data_by_name["unknown_cue"] = _test_sound(vm, "GeneratedOther", "system", true, 7400.0)
	return music


func _run_owned_input_channel(args: PackedStringArray, media: StringName = &"") -> void:
	var audio := media == &"audio"
	var visual := media == &"visual"
	var allowed := ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"] if audio or visual else ["0", "1"]
	var variant := OWNED_WIRE.layout(args, allowed)
	if variant < 0 or (audio and (AudioServer.get_driver_name() != "Dummy" or DisplayServer.get_name() != "headless")):
		quit(2)
		return
	var cue_episode := audio and variant >= 4
	var phase_window := visual and variant >= 6
	var audio_variant := variant - 4 if cue_episode else variant
	var layout := 1 if audio or visual else variant
	var prefix := OWNED_AUDIO_PREFIX if audio else (OWNED_VISUAL_PREFIX if visual else OWNED_PREFIX)
	var temp := DirAccess.create_temp("urgal-entis-owned-input")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(2)
		return
	_write_discovery_fixture(system.path_join("yosuga.csx"), false, "title", false, true,
		audio_variant if audio else -1, variant if visual else -1, false, "", cue_episode)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	root.add_child(launcher)
	var step := -1
	var p: Variant = _boot_owned_input_fixture(launcher, game, layout, cue_episode or phase_window)
	if p != null and launcher.active_patches.is_empty():
		var music: CSX_HOST.HostResource = _prepare_owned_audio(p, cue_episode) if audio else null
		if visual:
			p.vm.data_by_name["popup_preview"] = _discovery_sprite(p.vm, Vector2i(32, 32), Color.MEDIUM_PURPLE)
			if phase_window:
				p.vm.data_by_name["popup_preview_b"] = _discovery_sprite(p.vm, Vector2i(144, 32), Color.MEDIUM_PURPLE)
		var title := await _wait_discovery_offer(p)
		if not title.is_empty():
			var session := OWNED_INPUT.new(launcher)
			if audio:
				var owner := OwnedAudioSession.new(session, p.host, music, audio_variant, cue_episode)
				step = await OWNED_WIRE.serve(owner, args[0], prefix, OWNED_ACTIONS, _generated_entis_popup_state.bind(p),
					Callable(), Callable() if cue_episode else _generated_entis_audio, PackedStringArray(), 2,
					{}, false, Callable(), _generated_entis_cue_episode if cue_episode else Callable())
			elif visual:
				var expected: Array[PackedByteArray] = []
				for phase in range(4 if phase_window else 3):
					expected.append(_generated_entis_window_plate(phase, phase_window).get_data())
				var owner := OwnedVisualSession.new(session, expected, variant in [3, 4, 5], phase_window)
				var packet := func(receipt: Dictionary) -> Dictionary: return receipt.get("native_window_visual", {})
				var phases := func(receipt: Dictionary, _view: Dictionary) -> Dictionary: return receipt.get("native_window_phases", {})
				step = await OWNED_WIRE.serve(owner, args[0], prefix, OWNED_ACTIONS, _generated_entis_popup_state.bind(p),
					Callable() if phase_window else packet, Callable(), PackedStringArray(["cancel_request"]), 2,
					{}, false, Callable(), phases if phase_window else Callable())
			else:
				step = await OWNED_WIRE.serve(session, args[0], prefix, OWNED_ACTIONS, _generated_entis_state.bind(p))
	launcher.stop_game()
	var clean: bool = launcher.active_player == null and launcher.active_engine == null
	launcher.free()
	var bus := AudioServer.get_bus_index(OWNED_AUDIO_BUS) if audio else -1
	if bus > 0:
		AudioServer.remove_bus(bus)
	temp = null
	OWNED_WIRE.finish(self, prefix, args[0], step, clean and not DirAccess.dir_exists_absolute(folder))


# A file-backed story uses the same ordinary typed input and CSX playback.
# Reserve one actual software bus per authored lane so BGM can never hide
# a missing voice or effect. The adapter loads sources, but never plays them.
class OwnedStorySound extends RefCounted:
	var _session: OWNED_INPUT
	var _host: CSX_HOST
	var _players: Array[AudioStreamPlayer]
	var _sources := {}
	var _origin := {}
	var _variant: int

	func _init(session: OWNED_INPUT, host: CSX_HOST, variant: int) -> void:
		_session = session
		_host = host
		_variant = variant
		_players = [host.bgm_player, host.voice_player, host.se_player]
		for i in STORY_SOUND_BUS.size():
			_players[i].bus = STORY_SOUND_BUS[i]

	func admit_sources(host: CSX_HOST) -> void:
		for name: String in STORY_SOUND_FILES:
			var source := host.load_sound(name).get("stream") as AudioStreamWAV
			if source == null or source.stereo or source.format != AudioStreamWAV.FORMAT_8_BITS \
					or source.mix_rate != roundi(AudioServer.get_mix_rate()) or source.data.size() != 4 * STORY_SOUND_FILES[name] \
					or source.data.slice(0, 4) != PackedByteArray([224, 64, 160, 0]):
				return
			_sources[name] = source
		_origin = _music_state()

	func release() -> void:
		_origin.clear()
		_sources.clear()

	func observe() -> Dictionary:
		return _session.observe()

	func _lanes_current() -> bool:
		if not _session._same_session() or _sources.size() != STORY_SOUND_FILES.size() \
				or _players != [_host.bgm_player, _host.voice_player, _host.se_player]:
			return false
		for i in _players.size():
			var player := _players[i]
			if not is_instance_valid(player) or player.bus != STORY_SOUND_BUS[i] or player.stream_paused \
					or not is_zero_approx(player.volume_db) or player.get_meta("csx_dual_channel", false):
				return false
		return true

	func _known_clip(name: String, stream: AudioStreamWAV) -> bool:
		var source: AudioStreamWAV = _sources.get(name)
		return stream != null and source != null and stream.mix_rate == source.mix_rate \
			and stream.format == source.format and stream.stereo == source.stereo and stream.data == source.data

	func _music_state() -> Dictionary:
		if not _lanes_current():
			return {}
		var player := _players[0]
		var name: String = player.get_meta("csx_audio_name", "")
		var stream := player.stream as AudioStreamWAV
		if name not in ["bgm_story.mio", "bgm_story_other.mio"] or not _known_clip(name, stream):
			return {}
		if not player.playing:
			return {"source": name, "clip": stream, "playback": null} if _host.current_bgm.is_empty() else {}
		var playback := player.get_stream_playback()
		return {"source": name, "clip": stream, "playback": playback} \
			if playback != null and _host.current_bgm == name else {}

	static func _music_relation(before: Dictionary, after: Dictionary) -> String:
		if after.is_empty():
			return ""
		if after.playback == null:
			return "stopped_music" if after.source == before.source and after.clip == before.clip else ""
		if after.playback == before.playback:
			return "retained_music" if after == before else ""
		if after.clip == before.clip:
			return ""
		return "restarted_music" if after.source == before.source else "switched_music"

	static func _quiet(peak: Vector2) -> bool:
		return peak.is_finite() and peak.length_squared() <= 0.000008

	static func _known_peak(peak: Vector2) -> bool:
		# The authored signed PCM8 has a -96/128 sample in both mixer lanes.
		return peak.is_finite() and (peak - Vector2(0.75, 0.75)).abs().length_squared() < 0.0009

	func _cue(lane: int, peak: Vector2) -> Variant:
		if _quiet(peak):
			return null
		var player := _players[lane]
		var name: String = player.get_meta("csx_audio_name", "")
		var label := {"voice_story_open.mio": "first_voice", "voice_story_next.mio": "next_voice"} \
			if lane == 1 else {"se_story.mio": "story_effect"}
		return label[name] if _known_peak(peak) and label.has(name) \
			and _known_clip(name, player.stream as AudioStreamWAV) else "invalid"

	static func _missing_pcm(packet: Dictionary) -> String:
		return packet.reason if packet.reason in ["capture_gap", "source_unavailable"] else "unverified"

	func submit(ticket: RefCounted, action: String) -> Dictionary:
		var prior := _music_state()
		var overflow := _variant in [3, 13] and action == "advance"
		var unavailable := _variant == 4 and action == "advance"
		var taps: Array[OWNED_MIXER] = []
		var attached := prior.get("playback") != null and prior == _origin
		for i in STORY_SOUND_BUS.size():
			var tap := OWNED_MIXER.new()
			taps.append(tap)
			attached = not (unavailable and i == 1) \
				and tap.attach(STORY_SOUND_BUS[i], 0.025 if overflow and i == 1 else 3.0) and attached
		# Allocate both effects before the first anchor. Installing a new
		# effect mid-window can reinitialize the existing bus capture.
		var follow := OWNED_MIXER.new()
		var follow_available := action == "advance" and _variant != 11 and follow.attach(STORY_SOUND_BUS[0])
		var anchor := {"marked": false, "streams": []}
		var consumed := func() -> void:
			if attached and _music_state() == prior and not _players[1].playing and not _players[2].playing:
				anchor.marked = true
				anchor.streams = [_players[1].stream, _players[2].stream]
				for tap in taps:
					anchor.marked = tap.mark_receiver() and anchor.marked
		var result := await _session.submit(ticket, action, consumed)
		if result.get("kind") == "action":
			var reason := "source_unavailable" if not attached else ("receiver_unverified" if not anchor.marked else "")
			var stages := []
			var settled := _music_state()
			var relation := _music_relation(prior, settled) if reason.is_empty() else ""
			# A retained source is witnessed in the accepted prefix. Samples
			# from that prefix cannot prove what a replacement actually mixes.
			if reason.is_empty() and relation.is_empty():
				reason = "unverified"
			if reason.is_empty():
				var tree := _players[0].get_tree()
				if overflow:
					await tree.create_timer(0.18).timeout
				var count := roundi(AudioServer.get_mix_rate() * 0.22)
				for i in taps.size():
					var packet := await taps[i].read(tree, 128 if overflow and i == 1 else count)
					if packet.status != "observed":
						reason = _missing_pcm(packet)
						break
					if packet.frames != count or _music_state() != settled:
						reason = "unverified"
						break
					if i == 0:
						if relation == "retained_music" and not _known_peak(packet.peak):
							reason = "unverified"
							break
						stages.append([STORY_SOUND_STAGES[i], relation])
						continue
					var cue: Variant = _cue(i, packet.peak)
					# A new playback outside this PCM prefix is not absence.
					if cue == "invalid" or (cue == null) != (_players[i].stream == anchor.streams[i - 1]):
						reason = "unverified"
						break
					stages.append([STORY_SOUND_STAGES[i], cue])
				# Mark only after the receiver-anchored prefix has actually
				# elapsed and the settled playback still agrees. A native stop
				# or restart can precede retirement of the old mixed block.
				if reason.is_empty() and relation != "retained_music":
					if not follow_available or not follow.mark_settled_owner():
						reason = "source_unavailable"
					elif _music_state() != settled:
						reason = "unverified"
				if reason.is_empty() and relation != "retained_music":
					var after_count := roundi(AudioServer.get_mix_rate() * 0.10)
					var after := await follow.read(tree, after_count)
					if after.status != "observed":
						reason = _missing_pcm(after)
					elif after.frames != after_count or _music_state() != settled \
							or not (_quiet(after.peak) if relation == "stopped_music" else _known_peak(after.peak)):
						reason = "unverified"
			var row := {"scope": "entis_generated_story_sound", "boundary": OWNED_MIXER.BOUNDARY, "end": true}
			row.merge({"status": "observed", "windows": stages} if reason.is_empty() \
				else {"status": "incomplete", "reason": reason})
			result["story_sound"] = row
		follow.close()
		for tap in taps:
			tap.close()
		return result


func _run_story_sound(args: PackedStringArray) -> void:
	var variant := OWNED_WIRE.layout(args, ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13"])
	if variant < 0 or AudioServer.get_driver_name() != "Dummy" or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-entis-story-sound")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var suffix: String = ["", "-no-voice", "-no-effect", "", "", "-late-voice",
		"-stop", "-restart", "-switch", "-no-origin", "-mute", "-stop", "-ringing-stop", "-stop"][variant]
	if not _write_staged_input_bundle(folder, "story-advance-audio" + suffix, false, false):
		quit(2)
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	root.add_child(launcher)
	var step := -1
	if launcher.boot_game_dir(folder.path_join("game")).get("ok") == true and launcher.active_patches.is_empty():
		var session := OWNED_INPUT.new(launcher, false, true)
		for bus: StringName in STORY_SOUND_BUS:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
		if variant == 12:
			# Real residual samples from the old software mix, not a new
			# Resource.Play. Too quiet to alter the 0.75 source fingerprint.
			var echo := AudioEffectDelay.new()
			echo.tap1_delay_ms = 280.0
			echo.tap2_delay_ms = 530.0
			echo.tap1_level_db = -40.0
			echo.tap2_level_db = -40.0
			echo.tap1_pan = 0.0
			echo.tap2_pan = 0.0
			AudioServer.add_bus_effect(AudioServer.get_bus_index(STORY_SOUND_BUS[0]), echo)
		var player: Variant = launcher.active_player
		var owner := OwnedStorySound.new(session, player.host, variant)
		var deadline := Time.get_ticks_msec() + 1800
		while session._same_session() and Time.get_ticks_msec() < deadline:
			await process_frame
			var view := owner.observe()
			if view.get("state", {}).get("scene") == "title" and view.candidates == PackedStringArray(["new_game"]):
				owner.admit_sources(player.host)
				step = await OWNED_WIRE.serve(owner, args[0], STORY_SOUND_PREFIX, STORY_ACTIONS,
					func(state: Dictionary) -> Dictionary: return state, Callable(), Callable(), PackedStringArray(), 2,
					{}, false, Callable(), func(receipt: Dictionary, _view: Dictionary) -> Dictionary: return receipt.story_sound)
				break
		owner.release()
		session.detach_story()
	launcher.stop_game()
	var clean: bool = launcher.active_player == null and launcher.active_engine == null
	launcher.free()
	# Retire the owned Dummy mix voices after the last closed receipt.
	await create_timer(0.05).timeout
	for bus: StringName in STORY_SOUND_BUS:
		var index := AudioServer.get_bus_index(bus)
		if index > 0:
			AudioServer.remove_bus(index)
	temp = null
	OWNED_WIRE.finish(self, STORY_SOUND_PREFIX, args[0], step, clean and not DirAccess.dir_exists_absolute(folder))


# Same-layer logical bitmap readback after a reconciled Story projection,
# anchored to the matched Hitret input; no framebuffer or GPU pixel claim.
class OwnedStoryFade extends RefCounted:
	var _session: OWNED_INPUT
	var _sprites: Array[CSX_HOST.HostSprite]

	func _init(session: OWNED_INPUT) -> void:
		_session = session
		for name: String in STORY_FADE_SPRITES:
			_sprites.append(session._vm.data_by_name.get(name) as CSX_HOST.HostSprite)

	func observe() -> Dictionary:
		return _session.observe()

	func _projected_plate(window: CSX_HOST.HostWindow, sprite: CSX_HOST.HostSprite) -> bool:
		if sprite == null or sprite.get_root_window() != window or sprite.position != STORY_FADE_RECT.position \
				or sprite.size != STORY_FADE_RECT.size or sprite.texture == null:
			return false
		var wrapper := _session._player.host_sprite_controls.get(sprite.get_instance_id()) as Control
		var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if is_instance_valid(wrapper) else null
		return is_instance_valid(surface) and surface.is_visible_in_tree() and surface.texture == sprite.texture \
			and _session._canvas.is_ancestor_of(wrapper) and wrapper.position == Vector2(STORY_FADE_RECT.position) \
			and is_equal_approx(wrapper.modulate.a, 1.0 - float(sprite.transparency) / 256.0)

	func _retired(sprite: CSX_HOST.HostSprite) -> bool:
		return sprite != null and sprite.get_root_window() == null \
			and not _session._player.host_sprite_controls.has(sprite.get_instance_id())

	func _phase(window: CSX_HOST.HostWindow, overlay: CSX_HOST.HostSprite = null) -> String:
		var snapshot := window.readback_bitmap()
		if snapshot.status != 0 or snapshot.omitted_features != 0 or snapshot.image == null \
				or snapshot.image.get_size() != Vector2i(800, 600) or snapshot.image.get_format() != Image.FORMAT_RGBA8:
			return ""
		var region := snapshot.image.get_region(STORY_FADE_RECT)
		var color := region.get_pixel(0, 0)
		if color.g != 0.0 or color.a != 1.0:
			return ""
		for y in region.get_height():
			for x in region.get_width():
				if region.get_pixel(x, y) != color:
					return ""
		if color == Color.RED:
			return "old"
		if color == Color.BLUE:
			return "new"
		# Independently require this pixel to be a valid blend of the two
		# known projected plates within one byte of CPU quantization.
		if overlay == null or overlay.transparency <= 0 or overlay.transparency >= 256:
			return ""
		var incoming := float(overlay.transparency) / 256.0
		if absf(color.r - (1.0 - incoming)) > 1.001 / 255.0 or absf(color.b - incoming) > 1.001 / 255.0:
			return ""
		return "early" if color.b < 0.5 else "late"

	func _scenario() -> CSX_VM.StackFrame:
		for frame: CSX_VM.StackFrame in _session._vm.call_stack:
			if frame.name == "ScenarioLoop":
				return frame
		return null

	func _note_frame(stamp: Dictionary, window: CSX_HOST.HostWindow, scope: int) -> void:
		if stamp.origin < 0 or not stamp.reason.is_empty():
			return
		if not NativePhaseWindow.projected(_session, window, scope) or _scenario() != stamp.scenario \
				or not _session._player.story_window_compositor_active:
			stamp.reason = "source_unavailable"
			return
		var frame := Engine.get_process_frames()
		var revision := window.redraw_revision
		var elapsed := Time.get_ticks_usec() - int(stamp.origin)
		if frame == stamp.frame and revision == stamp.revision:
			return
		if (stamp.frame >= 0 and frame != stamp.frame + 1) \
				or (stamp.frame < 0 and frame not in [stamp.anchor_frame, stamp.anchor_frame + 1]) \
				or revision < stamp.revision or revision > stamp.revision + 1 \
				or elapsed < stamp.last or elapsed - stamp.last > STORY_FADE_GAP_US \
				or stamp.samples.size() >= 42:
			stamp.reason = "capture_gap"
			return
		# Check the actual projected plate owners as well as the bitmap.
		var overlay := _sprites[2]
		var original := _projected_plate(window, _sprites[0])
		var next := _projected_plate(window, _sprites[1])
		var over := _projected_plate(window, overlay)
		var phase := _phase(window, overlay if next and over else null)
		if phase.is_empty() or not (phase == "old" and (original or next and over) \
				or phase in ["early", "late"] and next and over or phase == "new" and next):
			stamp.reason = "unverified"
			return
		stamp.samples[-1][2] = elapsed - stamp.last
		stamp.samples.append([stamp.samples.size(), elapsed, null, [phase]])
		stamp.last = elapsed
		stamp.frame = frame
		stamp.revision = revision

	func submit(ticket: RefCounted, action: String) -> Dictionary:
		if action != "advance" or not _session._same_session():
			return await _session.submit(ticket, action)
		var window := _session._vm.native_ui_host_window()
		var scope := _session._host.current_command_scope()
		var stamp := {"origin": -1, "reason": "", "scenario": null, "frame": -1, "revision": -1, "last": 0,
			"anchor_frame": -1, "anchor_revision": -1, "samples": []}
		var arm := func() -> void:
			stamp.scenario = _scenario()
			if stamp.scenario == null or not NativePhaseWindow.projected(_session, window, scope):
				stamp.reason = "source_unavailable"
				return
			if not _projected_plate(window, _sprites[0]) or not _retired(_sprites[1]) or not _retired(_sprites[2]) \
					or _phase(window) != "old":
				stamp.reason = "unverified"
				return
			stamp.origin = Time.get_ticks_usec()
			stamp.anchor_frame = Engine.get_process_frames()
			stamp.anchor_revision = window.redraw_revision
			stamp.revision = stamp.anchor_revision
			stamp.samples.append([0, 0, null, ["old"]])
		var signal_ := _session._player.native_window_projection_committed
		var sample := _note_frame.bind(stamp, window, scope)
		signal_.connect(sample)
		var result := await _session.submit(ticket, action, arm)
		if not signal_.is_null() and signal_.is_connected(sample):
			signal_.disconnect(sample)
		if result.get("kind") != "action":
			return result
		var reason: String = stamp.reason
		var end := Time.get_ticks_usec() - int(stamp.origin)
		if reason.is_empty():
			if stamp.origin < 0 or not NativePhaseWindow.projected(_session, window, scope) or _scenario() != stamp.scenario:
				reason = "source_unavailable"
			elif stamp.samples.size() < 2 or window.redraw_revision != stamp.revision \
					or stamp.revision <= stamp.anchor_revision or Engine.get_process_frames() - stamp.frame > 1 \
					or end < stamp.last or end > 5_000_000 or end - stamp.last > STORY_FADE_GAP_US:
				reason = "capture_gap"
			elif stamp.samples[-1][3] != ["new"] or not _retired(_sprites[0]) or not _retired(_sprites[2]) \
					or not _projected_plate(window, _sprites[1]) or _sprites[0].image == null or _sprites[2].image == null \
					or _sprites[2].image.get_data() != _sprites[0].image.get_data():
				reason = "unverified"
		var packet := {"boundary": "entis_native_window_cpu_composite", "scope": "entis_generated_story_fade"}
		packet.merge({"status": "observed", "settled_us": end, "channels": ["fade"], "samples": stamp.samples} \
			if reason.is_empty() else {"status": "incomplete", "reason": reason})
		result["story_fade"] = packet
		return result


func _run_story_fade(args: PackedStringArray) -> void:
	var variant := OWNED_WIRE.layout(args, ["0", "1", "2", "3", "4"])
	if variant < 0 or DisplayServer.get_name() != "headless":
		quit(2)
		return
	# Bound the fixture's projection count, not its expected transition time.
	Engine.max_fps = 60
	var temp := DirAccess.create_temp("urgal-entis-story-fade")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var suffix: String = ["", "-cut", "-reverse", "-gap", "-no-copy"][variant]
	if not _write_staged_input_bundle(folder, "story-advance-fade" + suffix, false, false):
		quit(2)
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	root.add_child(launcher)
	var step := -1
	if launcher.boot_game_dir(folder.path_join("game")).get("ok") == true and launcher.active_patches.is_empty():
		var session := OWNED_INPUT.new(launcher, false, true)
		var owner := OwnedStoryFade.new(session)
		var deadline := Time.get_ticks_msec() + 1800
		while session._same_session() and Time.get_ticks_msec() < deadline:
			await process_frame
			var view := owner.observe()
			if view.get("state", {}).get("scene") == "title" and view.candidates == PackedStringArray(["new_game"]):
				# The existing replay API prevents parked pipe wall time
				# from consuming a genuine authored animation.
				var player := session._player
				player.set_process(false)
				var replay := {"now": Time.get_ticks_usec()}
				var tick := func() -> void:
					if session._same_session():
						replay.now += 16_667
						player.run_runtime_frame(0.016667, replay.now)
				process_frame.connect(tick)
				step = await OWNED_WIRE.serve(owner, args[0], STORY_FADE_PREFIX, STORY_ACTIONS,
					func(state: Dictionary) -> Dictionary: return state, Callable(), Callable(), PackedStringArray(), 2,
					{}, false, Callable(), func(receipt: Dictionary, _view: Dictionary) -> Dictionary:
						return receipt.get("story_fade", {}))
				process_frame.disconnect(tick)
				break
		session.detach_story()
	launcher.stop_game()
	var clean: bool = launcher.active_player == null and launcher.active_engine == null
	launcher.free()
	temp = null
	OWNED_WIRE.finish(self, STORY_FADE_PREFIX, args[0], step, clean and not DirAccess.dir_exists_absolute(folder))


func _exercise_owned_entis_continuation(launcher: UrgalLauncher, game: String, path: String) -> void:
	var before := failures
	_write_discovery_fixture(path, false, "title", false, true)
	var opened := PackedStringArray()
	var cancel_destinations := PackedStringArray()
	for layout in range(2):
		var p: Variant = _boot_owned_input_fixture(launcher, game, layout)
		if p == null:
			_check(false, "Boot an authored generated continuation fixture")
			return
		var vm := p.vm as CSX_VM
		var host := p.host as CSX_HOST
		var window := vm.native_ui_host_window()

		var session := OWNED_INPUT.new(launcher, true)
		var title := await _wait_discovery_offer(p)
		var witness := {"canvas": 0, "title": [], "filter": []}
		var on_projection := func() -> void: witness.canvas += 1
		var on_title := func(_window: int, _serial: int, _source: int, output: Object) -> void:
			var typed := output as CSX_HOST.HostWndSpriteCmd
			witness.title.append([typed.fields.get("strID") if typed != null else "", witness.canvas])
		var on_filter := func(w: CSX_HOST.HostWindow, scope: int, frame: CSX_VM.StackFrame,
				filter: CSX_HOST.HostInputFilter, index: int, serial: int, value: int) -> void:
			witness.filter.append([w, scope, frame, filter, index, serial, value, witness.canvas])
		p.native_window_projection_committed.connect(on_projection)
		host.native_command_consumed.connect(on_title)
		vm.scoped_filter_press_returned.connect(on_filter)

		var last := {}
		var visited := {}
		var steps := 0
		var last_serial := 0
		_check(not title.is_empty(), "The real generated Title has begun its typed command poll")
		while steps < 6:
			var offer := session.observe()
			if offer.is_empty():
				break
			var state: Dictionary = offer.state
			_check(not offer.catalog_complete and (last.is_empty() or last == state),
				"The same freshly published Entis owner offers only its supported semantics")
			var key := JSON.stringify(state)
			var used: PackedStringArray = visited.get(key, PackedStringArray())
			var action := ""
			for name: String in offer.candidates:
				if not used.has(name):
					action = name
					break
			if action.is_empty():
				break
			witness.title.clear()
			witness.filter.clear()
			var front := vm.front_native_modal_frame(false)
			var filter := front.authored_input_filter_ref.get_ref() as CSX_HOST.HostInputFilter \
				if front != null and front.authored_input_filter_ref != null else null
			var index := -1 if front == null else front.authored_input_filter_query
			var scope := host.current_command_scope()
			if steps == 1:
				window.request_redraw() # The real renderer has not yet published this revision.
				var refused := await session.submit(offer.ticket, action)
				_check(refused.is_empty() and session.observe().is_empty() and not host.has_pending_scoped_input_press(),
					"A stale projected cancel cannot manufacture an owned key press or timing")
				p._publish_runtime_canvas()
				offer = session.observe()
				if offer.is_empty():
					_check(false, "A fresh same-owner projection must recover the modal lease")
					break
			used.append(action)
			visited[key] = used
			var result := await session.submit(offer.ticket, action)
			var destination: Dictionary = result.get("state", {})
			_check(result.get("kind") == "action" and result.get("accepted") == action and not destination.is_empty(),
				"A discovered Entis action requires actual consumption and a fresh, independently ready owner")
			if destination.is_empty():
				break
			_check(result.get("acceptance_duration_us", 0) > 0, "Time only typed consumption and settled projection")
			if state.scene == "title":
				if steps == 0:
					opened.append(action)
				_check(witness.title.size() == 1 and witness.title[0][0] == ENTIS_COMPARE.TITLE_DISCOVERY[action]
					and witness.canvas > witness.title[0][1] and witness.filter.is_empty(),
					"Exact typed command populated first, then native CPU projection")
			else:
				var edge: Array = witness.filter[0] if witness.filter.size() == 1 else []
				_check(edge.size() == 8 and edge.slice(0, 5) == [window, scope, front, filter, index]
					and edge[5] > last_serial and edge[6] == 1 and witness.canvas > edge[7]
					and witness.title.is_empty() and not host.has_pending_scoped_input_press(),
					"The owning script actually returned 1 for this exact scoped key before committing its output")
				if not edge.is_empty():
					last_serial = edge[5]
				if steps == 1:
					cancel_destinations.append(destination.scene)
					if destination.scene == "front_modal":
						var live_front := vm.front_native_modal_frame(false)
						var popup := vm.data_by_name["popup"] as CSX_HOST.HostSprite
						var projected := p.host_sprite_controls.get(popup.get_instance_id()) as Control
						_check(destination != state and live_front != front and vm.call_stack.has(front) \
							and vm.native_modal_surfaces(live_front, false) == [popup] and projected != null and projected.is_visible_in_tree(),
							"Cancel projected a distinct popup owner above the still-running prior modal")
						var paper := window.readback_bitmap().image as Image
						var ink := paper.get_pixel(32, 32).to_rgba32() if paper != null else 0
						_check(ink == Color.MEDIUM_PURPLE.to_rgba32(),
							"The generated foreground popup is visible in the composed native window (ink=%08x)" % ink)
			_check(launcher.active_player == p and p.vm == vm and p.host == host,
				"Continue within this exact hosted player, VM and command host")
			var repeated := await session.submit(offer.ticket, action)
			_check(repeated.is_empty(), "A consumed one-use Entis lease must not repeat")
			last = destination
			steps += 1
		_check(steps >= 2 and last.get("scene") == "title" and vm.last_error.is_empty(),
			"Actual generated continuation returns to independently ready Title without rebooting")
		p.native_window_projection_committed.disconnect(on_projection)
		host.native_command_consumed.disconnect(on_title)
		vm.scoped_filter_press_returned.disconnect(on_filter)
		launcher.stop_game()
	_check(opened == PackedStringArray(["config", "continue"]) and cancel_destinations == PackedStringArray(["title", "front_modal"]),
		"Different live choices and distinct authored Cancel destinations, not a fixed route or close assumption")
	if failures == before:
		print("ENTIS_OWNED_INPUT_CONTINUATION=PASS layouts=2")


func _exercise_modal_cancel_projection(launcher: UrgalLauncher, game: String, path: String) -> void:
	_write_fixture(path)
	if not launcher.boot_game_dir(game).ok:
		_check(false, "generated modal request player boot")
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as CSX_VM
	var host := player.host as CSX_HOST
	var window := vm.create_object("Window") as CSX_HOST.HostWindow
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	var main := CSX_VM.StackFrame.new("GeneratedMain")
	var panel := CSX_VM.StackFrame.new("DifferentArbitraryModal")
	var form := _discovery_sprite(vm, Vector2i(16, 16), Color.GOLD) as CSX_HOST.HostSprite
	window.add_sprite(1, form)
	panel.authored_form_ref = weakref(form)
	vm.call_stack = [main, panel]
	var output := vm.create_object("WndSpriteCmd") as CSX_HOST.HostWndSpriteCmd
	var filter := CSX_HOST.HostInputFilter.new(host)
	var escape := {"device": "keyboard", "key": KEY_ESCAPE}
	filter.input_assignments["button:19"] = [escape]
	# Actual normal owned command/input poll methods, no input dispatch.
	vm._dispatch_window_method(window, "GetCommand", [output, 0])
	vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [10])
	player._publish_runtime_canvas()
	_check(player.observe_modal_cancel_request().is_empty(),
		"an assigned Escape with a different observed query is not an offer")
	vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [19])
	_check(player.observe_modal_cancel_request().is_empty(), "new input owner evidence needs a current CPU projection")
	player._publish_runtime_canvas()
	var expected := {"owner": "entis.front_modal", "scope": "authored_keyboard_request",
		"candidates": PackedStringArray(["cancel_request"]), "catalog_complete": false}
	var projected := player.host_sprite_controls.get(form.get_instance_id()) as Control
	_check(projected != null and projected.is_visible_in_tree() and player.observe_modal_cancel_request() == expected,
		"published arbitrary modal with its exact current authored Escape poll exposes one scoped request")
	_check(player.observe_modal_cancel_request() == expected and host.pending_command_count() == 0
		and not host.has_pending_scoped_input_press() and not filter.has_buffered_platform_input()
		and player._native_cancel_visual_frame == null, "repeated observation does not send or consume input")
	filter._button_edges[19] = 1
	filter._edge_deadline_usec = 0
	_check(player.observe_modal_cancel_request().is_empty() and filter._button_edges == {19: 1},
		"even an old queued edge blocks observation and is not expired by it")
	filter.clear_platform_input()

	filter.input_assignments["button:22"] = [escape]
	_check(player.observe_modal_cancel_request().is_empty(), "ambiguous authored binding does not guess a cancel index")
	filter.input_assignments.erase("button:22")
	player._native_input_suspended = true
	_check(player.observe_modal_cancel_request().is_empty(), "suspended runtime cannot offer the projected request")
	player._native_input_suspended = false
	form.enable(false)
	player._publish_runtime_canvas()
	_check(player.observe_modal_cancel_request().is_empty(), "disabled front modal cannot retain an earlier offer")
	form.enable(true)
	_check(player.observe_modal_cancel_request().is_empty(), "enable without a refreshed projection does not restore the offer")
	player._publish_runtime_canvas()
	_check(player.observe_modal_cancel_request() == expected, "ready again after enabled CPU projection")

	var popup := CSX_VM.StackFrame.new("NewIndependentModal")
	var popup_form := _discovery_sprite(vm, Vector2i(24, 24), Color.RED) as CSX_HOST.HostSprite
	window.add_sprite(2, popup_form)
	popup.authored_form_ref = weakref(popup_form)
	vm.call_stack.append(popup)
	_check(player.observe_modal_cancel_request().is_empty() and not popup.has_owned_modal_surface,
		"unpublished foreign front modal neither borrows old ownership nor gets recorded by the read")
	vm.call_stack.pop_back()
	window.detach_sprite(popup_form)
	window.request_redraw()
	_check(player.observe_modal_cancel_request().is_empty(), "changed window redraw invalidates earlier projection evidence")
	player._publish_runtime_canvas()
	var other_filter := CSX_HOST.HostInputFilter.new(host)
	other_filter.input_assignments["button:19"] = [escape]
	vm._dispatch_input_filter_method(other_filter, "GetJoyButtonPushed", [19])
	vm._dispatch_input_filter_method(filter, "GetJoyButtonPushed", [19])
	_check(player.observe_modal_cancel_request().is_empty(), "an intervening filter identity cannot ABA-reuse the old snapshot")
	player._publish_runtime_canvas()
	_check(player.observe_modal_cancel_request() == expected, "fresh CPU projection uses the same current filter query")
	host.begin_command_scope("generated-retire-cancel-evidence")
	_check(player.observe_modal_cancel_request().is_empty() and host.pending_command_count() == 0
		and not host.has_pending_scoped_input_press(), "retired command scope does not provide a cancel request")
	launcher.stop_game()


# Host-side fixture, not additional CSX bytecode. Use the live player's own
# VM factories, projection and command queue; do not replace its host or VM.
func _exercise_choice(player: Variant, filename: String) -> bool:
	var vm: Variant = player.vm
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	var sprite: Variant = vm.create_object("Sprite")
	sprite.create_sprite(0x04000001, 64, 64)
	sprite.position = Vector2i(16, 16)
	sprite.is_visible = true
	sprite.is_button = true
	sprite.btn_id = "SYNTHETIC_RIGHT"
	sprite.image.fill(Color.CORNFLOWER_BLUE)
	sprite.btn_normal_img = sprite.image
	sprite.btn_normal_tex = ImageTexture.create_from_image(sprite.image)
	sprite.texture = sprite.btn_normal_tex
	window.add_sprite(1, sprite)
	var cmd: Variant = vm.create_object("Command")
	_check(vm._dispatch_window_method(window, "GetCommand", [cmd, 0]) == 0, "New window must have no input")
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper else null
	if button == null or not player.is_ancestor_of(button):
		_check(false, "Player did not own the projected button")
		return false
	var bitmap: Variant = window.readback_bitmap().image
	_check(bitmap != null and bitmap.get_pixel(32, 32).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32() \
		and bitmap.get_pixel(0, 0).a == 0 and button.texture_normal == sprite.texture, "Wrong native window image")
	_check(button.is_visible_in_tree() and not button.disabled, "Projected choice must be interactive")
	var commits: Array[int] = []
	var typed: Variant = vm.create_object("WndSpriteCmd")
	var observed_outputs: Array[Object] = []
	var note := func(_window: int, seq: int, _sprite: int, output: Object) -> void:
		commits.append(seq)
		observed_outputs.append(output)
	player.host.native_command_consumed.connect(note)
	var tap := func() -> void:
		for pressed: bool in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			event.position = button.get_global_rect().get_center()
			root.push_input(event, true)
	tap.call()
	_check(player.host.pending_command_count() == 1, "Click must generate one command")
	_check(vm._dispatch_window_method(window, "GetCommand", [typed, 0, 0]) == 1 \
		and typed.fields.get("strID") == sprite.btn_id \
		and player.host.pending_command_count() == 1 and commits.is_empty(), "Typed peek copies but does not consume")
	window.flush_command_queue()
	_check(player.host.pending_command_count() == 0 and commits.is_empty(), "Flush is not consumption")
	for fallback: Variant in [vm.create_object("Window"), CommandFieldBag.new()]:
		tap.call()
		_check(vm._dispatch_window_method(window, "GetCommand", [fallback, 0]) == 1 \
			and fallback.fields.get("strID") == sprite.btn_id and commits.is_empty(),
			"A plain Window or field bag retains the old copy-back but does not emit a typed receipt")
		vm._dispatch_window_method(window, "GetCommand", [typed, 0])
	tap.call()
	var native_pending: Dictionary = player.host.peek_command_for_window(window.get_instance_id())
	_check(vm._dispatch_window_method(window, "GetCommand", [typed, 0]) == 1 \
		and ENTIS_COMPARE._matches_title_command_fields(typed.fields, native_pending) \
		and player.host.pending_command_count() == 0 and commits == [native_pending.get("sequence")] \
		and observed_outputs == [typed], "Native typed receipt names the exact post-copy-back WndSpriteCmd")
	vm._dispatch_window_method(window, "GetCommand", [typed, 0])
	tap.call()
	var pending: Dictionary = player.host.peek_command_for_window(window.get_instance_id())
	_check(vm._dispatch_window_method(window, "GetCommand", [cmd, 0]) == 1 \
		and cmd.get_field("strID") == sprite.btn_id and player.host.pending_command_count() == 0 \
		and commits == [native_pending.get("sequence"), pending.get("sequence")] \
		and observed_outputs == [typed, cmd], "Previously typed CsxInstance receipts are unchanged")
	player.host.native_command_consumed.disconnect(note)
	return player.host.save_object_file(filename, cmd, {"ok": true, "has_image": false})


# Generated stereo PCM: music occupies the left lane, the separate SE the right.
# No MIO decode, authored game data, or hardware playback is assumed here.
static func _test_sound(vm: Variant, name: String, channel: String, left: bool,
		amplitude := GENERATED_TONE_AMPLITUDE) -> CSX_HOST.HostResource:
	var sound := vm.create_object("Resource") as CSX_HOST.HostResource
	sound.name = name
	sound.audio_channel = channel
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = roundi(AudioServer.get_mix_rate())
	stream.stereo = true
	var pcm := PackedByteArray()
	pcm.resize(4096 * 4)
	for i in 4096:
		pcm.encode_s16(i * 4 + (0 if left else 2), roundi(sin(TAU * i / 64.0) * amplitude))
	stream.data = pcm
	sound.audio_stream = stream
	return sound


func _gain_curve(from: Vector2, to: Vector2) -> CSX_VM.CsxInstance:
	var curve := CSX_VM.CsxInstance.new("Bezier2D")
	var points: Array = []
	for i in 4:
		var point := CSX_VM.CsxInstance.new("Point")
		var value := from.lerp(to, i / 3.0)
		point.set_field("x", value.x)
		point.set_field("y", value.y)
		points.append(point)
	curve.set_field("parent", points)
	return curve


func _expect_pcm(capture: AudioEffectCapture, expected: Vector2, stage: String) -> void:
	capture.clear_buffer()
	var limit := Time.get_ticks_msec() + 2000
	while not capture.can_get_buffer(8192) and Time.get_ticks_msec() < limit:
		await process_frame
	if not capture.can_get_buffer(8192):
		_check(false, stage + ": mixer did not deliver fresh PCM")
		return
	# Discard the initial buffer so an AudioServer volume ramp cannot masquerade
	# as the settled gain. Normalize RMS back to the sinusoid's peak amplitude.
	var frames := capture.get_buffer(8192)
	var squares := Vector2.ZERO
	for i in range(4096, frames.size()):
		squares += frames[i] * frames[i]
	var observed := Vector2(sqrt(squares.x / 2048.0), sqrt(squares.y / 2048.0))
	var delta := (observed - expected).abs()
	_check(delta.x < 0.007 and delta.y < 0.007,
		"%s: observed mixed PCM %s, expected %s" % [stage, observed, expected])


func _run_staged_bgm_pcm() -> void:
	var temp := DirAccess.create_temp("entis-story-bgm-pcm")
	if temp == null or not ClassDB.class_exists("YzkCodec") or AudioServer.get_driver_name() != "Dummy":
		quit(2)
		return
	var path := temp.get_current_dir()
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = path.path_join("saves")
	root.size = Vector2i(1280, 800)
	root.add_child(launcher)
	const BUS := &"GeneratedEntisSettingMusic"
	AudioServer.add_bus()
	var bus := AudioServer.get_bus_count() - 1
	AudioServer.set_bus_name(bus, BUS)
	var healthy_origin := []
	for faulty in [false, true]:
		var variant := "story-config-bgm-model-only" if faulty else "story-config-bgm"
		var folder := path.path_join(variant)
		if not _write_staged_input_bundle(folder, variant, false, true) or not launcher.boot_game_dir(folder.path_join("game")).ok:
			_check(false, "File-backed BGM setting test fixture failed to boot")
			break
		var session := OWNED_INPUT.new(launcher, false, true, false, true, true)
		var player := session._host.bgm_player
		player.bus = BUS
		var taps: Array[OWNED_MIXER] = []
		for _i in range(2 if faulty else 3):
			var tap := OWNED_MIXER.new()
			taps.append(tap)
			_check(tap.attach(BUS), "Native software BGM window unavailable")
		var delivered := [0]
		var count := func(_window: int, _seq: int, _source: int, output: Object) -> void:
			var command := output as CSX_HOST.HostWndSpriteCmd
			if command != null and command.fields.get("strID") == "ID_VOL_BGM":
				delivered[0] += 1
		session._host.native_command_consumed.connect(count)
		if failures == 0:
			await _verify_staged_bgm_pcm(session, player, taps, faulty, healthy_origin)
		session._host.native_command_consumed.disconnect(count)
		if failures == 0:
			_check(delivered[0] == taps.size() - 1, "Each scoped BGM gesture must have exactly one typed copyback")
		for tap: OWNED_MIXER in taps:
			tap.close()
		session.detach_story()
		launcher.stop_game()
		await process_frame
		if failures != 0:
			break
	launcher.free()
	AudioServer.remove_bus(bus)
	temp = null
	if failures == 0:
		print("PASS generated Entis BGM PCM: unchanged transport, 0.5x/1.5x gain, model-only 1.0x")
	quit(0 if failures == 0 else 1)


static func _bgm_pcm_scope(view: Dictionary) -> Array:
	var bgm: Dictionary = view.get("bgm", {})
	if view.get("scope") != &"story_config" or bgm.is_empty():
		return []
	var owner: Dictionary = view.owner
	return [owner.window, owner.scope, owner.modal, view.surface, bgm.rail, bgm.slider, bgm.step, bgm.audio]


func _bgm_pcm_offer(session: OWNED_INPUT, expected: Array, action: String) -> Dictionary:
	if expected.is_empty():
		return {}
	var vm := session._vm
	var sleep := vm.cooperative_sleep_deadline_usec
	var limit := Time.get_ticks_msec() + 250
	while Time.get_ticks_msec() < limit:
		if _bgm_pcm_scope(session._snapshot()) != expected:
			return {}
		if vm._pending_modal_command != null:
			var fresh := session.observe()
			# The first real poll either offers it or does not. No action retry.
			return fresh if fresh.get("candidates", PackedStringArray()).has(action) else {}
		# The mix can finish during this same modal's authored Sleep(5).
		# Wait for this one sleep's natural exit, never through other cycles.
		if sleep <= 0 or vm.cooperative_sleep_deadline_usec != sleep or not vm.cooperative_yield_requested:
			return {}
		await process_frame
	return {}


func _verify_staged_bgm_pcm(session: OWNED_INPUT, player: AudioStreamPlayer,
		taps: Array[OWNED_MIXER], faulty: bool, healthy_origin: Array) -> void:
	await _wait_discovery_offer(session._player)
	for action: String in ["new_game", "story_config"]:
		var view := session.observe()
		if not view.get("candidates", PackedStringArray()).has(action):
			_check(false, "Ordinary BGM fixture lacks a qualified input receiver: " + action)
			return
		var receipt := await session.submit(view.ticket, action)
		_check(receipt.get("accepted") == action and receipt.get("kind") == "action", "Ordinary native settings entry failed")
	var playback := player.get_stream_playback()
	var clip := player.stream as AudioStreamWAV
	var bus := player.bus
	var owner := int(player.get_meta("csx_audio_owner", 0))
	var authored := PackedByteArray()
	for _chunk in range(16):
		authored.append_array(PackedByteArray([224, 64, 160, 0]))
	if owner == 0 or playback == null or clip == null or clip.stereo or clip.format != AudioStreamWAV.FORMAT_8_BITS \
			or clip.mix_rate != 22050 or clip.data != authored or clip.loop_mode != AudioStreamWAV.LOOP_FORWARD:
		_check(false, "Generated looping PCM source is unverified")
		return
	var levels := [0.5, 0.25, 0.75]
	var ratios := [1.0, 1.0] if faulty else [1.0, 0.5, 1.5]
	var baseline := Vector2.ZERO
	var actions := ["bgm_lower", "bgm_raise"]
	var next_scope := []
	for i in taps.size():
		if i > 0:
			var action: String = actions[i - 1]
			var offer := await _bgm_pcm_offer(session, next_scope, action)
			if offer.is_empty():
				_check(false, "Unverified native rail target at the current owned poll: " + action)
				return
			var effect := await session.submit(offer.ticket, action)
			_check(effect.get("accepted") == action and effect.get("kind") == ("incomplete" if faulty else "action"),
				"Only a connected rail may certify the typed setting")
		if i + 1 < taps.size():
			next_scope = _bgm_pcm_scope(session._snapshot())
			if next_scope.is_empty():
				_check(false, "Unverified native rail owner before the mix window")
				return
			if i == 0:
				if not faulty:
					healthy_origin.assign(next_scope)
				else:
					_check(not healthy_origin.is_empty() and next_scope != healthy_origin \
						and (await _bgm_pcm_offer(session, healthy_origin, "bgm_lower")).is_empty() \
						and session._host.pending_command_count() == 0, "A new actual owner must reject the earlier lease")
			else:
				_check((await _bgm_pcm_offer(session, healthy_origin, "bgm_raise")).is_empty() \
					and session._host.pending_command_count() == 0, "The old setting state may not authorize the next move")
		# The captures were installed before playback. Settled gain is not
		# the first post-command block and makes no timing claim.
		await create_timer(0.24).timeout
		var packet := await taps[i].read(self, roundi(AudioServer.get_mix_rate() * 0.10)) if taps[i].mark_settled_owner() else {}
		if packet.get("status") != "observed" or not player.playing or player.stream_paused or player.bus != bus \
				or player.get_stream_playback() != playback or player.stream != clip \
				or int(player.get_meta("csx_audio_owner", 0)) != owner:
			_check(false, "Unverified software BGM window: " + String(packet.get("reason", "source_unavailable")))
			return
		_check(BGM_ROUNDTRIP._matches_gain(BGM_ROUNDTRIP._model_bgm(session._player), roundi(levels[i] * 256)),
			"Native authored model did not update to the independent fixture value")
		var peak: Vector2 = packet.peak
		if i == 0:
			# Resampling can change the peak of the independently pinned
			# short waveform. Its gain ratios, not absolute peaks, are fixed.
			if minf(peak.x, peak.y) <= 0.20:
				_check(false, "Unverified software BGM window: inaudible origin")
				return
			baseline = peak
		_check((peak / baseline - Vector2.ONE * ratios[i]).abs().length() < 0.02,
			"Independently expected software mix gain differs: %s at stage %d" % [peak / baseline, i])


func _exercise_bgm_rail(player: Variant) -> void:
	var start_failures := failures
	var vm: Variant = player.vm
	var host: Variant = player.host
	var window: Variant = vm.native_ui_host_window()
	if window == null:
		_check(false, "Missing owned window for generated Entis BGM rail")
		return
	var rail: Variant = vm.create_object("Sprite")
	rail.create_sprite(0x04000001, 216, 20)
	rail.position = Vector2i(96, 40)
	rail.is_visible = true
	var track := Image.create(216, 20, false, Image.FORMAT_RGBA8)
	var thumb := Image.create(12, 20, false, Image.FORMAT_RGBA8)
	track.fill(Color.DARK_BLUE)
	thumb.fill(Color.GOLD)
	rail.fields.merge({"control_type": "scroll_bar", "form_item_id": "ID_VOL_BGM",
		"scroll_axis": "horz", "scroll_horz_range": 256, "scroll_horz_pos": 192,
		"scroll_normal_column": ImageTexture.create_from_image(track),
		"scroll_normal_bar": ImageTexture.create_from_image(thumb)}, true)
	window.add_sprite(2, rail)
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls.get(rail.get_instance_id())
	var slider := wrapper.get_node_or_null("NativeScroll") as Slider if wrapper else null
	if slider == null or not slider.is_visible_in_tree() or not slider.editable:
		_check(false, "Generated owned Entis rail was not projected for pointer input")
		return

	# This fixture replaces only the proprietary Config form/handler. The
	# projected pointer, scoped Window.GetCommand and CSX Resource dispatch
	# belong to production. Freeze VM/scene ticks to step just the envelope.
	player.set_process(false)
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 0.5
	var effect := AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0, capture)
	var old: Variant = _test_sound(vm, "bgm_fixture.mio", "bgm", true)
	var bgm: Variant = _test_sound(vm, old.name, "bgm", true)
	var se: Variant = _test_sound(vm, "SE_Fixture.mio", "se", false)
	_check(vm._dispatch_resource_method(old, "SetTotalVolume", [0, 0.5]) == 0, "Music category gain")
	_check(vm._dispatch_resource_method(se, "SetTotalVolume", [1, 0.75]) == 0, "Sound category gain")
	_check(se.play_from(0, -1, true, -1, 1) == 1 and vm._dispatch_resource_method(old, "Play", [-1, 0]) == 0,
		"Generated BGM and SE started on their own hosted players")
	var fade := _gain_curve(Vector2(0.75, 0.75), Vector2(0.25, 0.25))
	_check(vm._dispatch_resource_method(old, "SetVolumeEnvelope", [fade, 1000]) == 0, "Live BGM envelope armed")
	host.advance_audio_envelopes(0.5)
	await _expect_pcm(capture, Vector2(0.075, 0.225), "Owning BGM envelope is audible")

	_check(vm._dispatch_resource_method(bgm, "SetVolume", [0.75, 0.75]) == 0 \
		and vm._dispatch_resource_method(bgm, "Play", [-1, 0]) == 0, "Same-name replacement takes ownership")
	var playback: AudioStreamPlayback = host.bgm_player.get_stream_playback()
	_check(bgm.is_playback_active() and not old.is_playback_active() and playback != null, "Retired BGM is no longer the owner")
	host.advance_audio_envelopes(0.5)
	await _expect_pcm(capture, Vector2(0.1125, 0.225), "Retired BGM envelope cannot change the replacement")
	_check(vm._dispatch_resource_method(old, "SetVolume", [0.125, 0.125]) == 0 \
		and old.volume_left == 0.125, "Retired BGM still stores its own requested gain")
	await _expect_pcm(capture, Vector2(0.1125, 0.225), "Retired BGM SetVolume cannot change the replacement")

	var half := slider.get_theme_icon("grabber").get_width() / 2.0
	var target := Vector2(half + (slider.size.x - half * 2.0) * 0.25, slider.size.y / 2.0)
	for pressed in [true, false]:
		var edge := InputEventMouseButton.new()
		edge.button_index = MOUSE_BUTTON_LEFT
		edge.pressed = pressed
		edge.position = slider.get_global_transform() * target
		root.push_input(edge, true)
	var command: Variant = vm.create_object("Command")
	var pending: Dictionary = host.peek_last_command_for_window(window.get_instance_id())
	var delivered: int = vm._dispatch_window_method(window, "GetCommand", [command, 0])
	var position := int(command.get_field("nParameter"))
	_check(delivered == 1 and command.get_field("strID") == "ID_VOL_BGM" and command.get_field("nNotification") == 4 \
		and pending.get("source_sprite_id") == rail.get_instance_id() and absi(position - 64) <= 2 \
		and position == int(slider.value) and host.pending_command_count() == 0,
		"Viewport rail click delivered its own native command and projected value")
	# Stand-in for the game's Config handler; it uses the real SetVolume dispatch.
	var gain := position / 256.0
	_check(vm._dispatch_resource_method(bgm, "SetVolume", [gain, gain]) == 0, "Current Sound.SetVolume applied the rail command")
	await _expect_pcm(capture, Vector2(0.15 * gain, 0.225), "Rail changes only the current BGM's mixed samples")

	var split := _gain_curve(Vector2(0.125, 0.875), Vector2(0.625, 0.75))
	_check(vm._dispatch_resource_method(old, "SetVolumeEnvelope", [split, 0]) == 0 \
		and host.bgm_player.get_stream_playback() == playback and not host.bgm_player.get_meta("csx_dual_channel", false),
		"Retired asymmetric envelope cannot split or restart the replacement")
	await _expect_pcm(capture, Vector2(0.15 * gain, 0.225), "Retired asymmetric request leaves both mixed lanes intact")
	AudioServer.remove_bus_effect(0, effect)
	bgm.stop()
	se.stop()
	old.release()
	window.detach_sprite(rail)
	vm._dispatch_window_method(window, "GetCommand", [command, 0])
	player._sync_host_window_canvas()
	player.set_process(true)
	if failures == start_failures:
		print("PASS hosted Entis BGM rail: step %d, five fresh PCM windows and same-name playback ownership" % position)


func _exercise_continue_load_classifier(player: Variant) -> void:
	var title := CSX_VM.StackFrame.new("Title", 0x25196)
	var poll := CSX_VM.StackFrame.new("GetCommand", 0x33cba)
	var operation := CSX_VM.CsxInstance.new("LoadSaveWindow")
	operation.set_field("fLoad", -1)
	var modal := CSX_VM.StackFrame.new("LoadSaveWindow::run", 0x27233, operation)
	_check(player._is_continue_load_poll([title, modal, poll]), "Continue Load poll must qualify")
	operation.set_field("fLoad", 0)
	_check(not player._is_continue_load_poll([title, modal, poll]), "Save mode is not Continue Load")
	operation.set_field("fLoad", -1)
	modal.return_ip = 0x1a0b4
	var story := CSX_VM.StackFrame.new("AdvScreen::callLoadSave", 0x15d00)
	_check(not player._is_continue_load_poll([title, story, modal, poll]),
		"Story Save/Load cannot reuse Title provenance")
	modal.return_ip = 0x27233
	poll.return_ip = 0x37622
	_check(not player._is_continue_load_poll([title, modal, poll]), "A different poll cannot qualify")


func _exercise_new_game_trace(player: Variant, path: String) -> void:
	var vm: Variant = player.vm
	var saved_frames: Array = vm.call_stack.duplicate()
	var saved_trace: Variant = player._runtime_trace
	var saved_title: bool = player._runtime_trace_title
	var saved_story: bool = player._runtime_trace_story
	var trace := UrgalRuntimeTrace.new()
	trace._file = FileAccess.open(path, FileAccess.WRITE)
	_check(trace._file != null, "Could not open synthetic Entis trace")
	player._runtime_trace = trace
	player._runtime_trace_title = false
	player._runtime_trace_story = false
	var fresh := CSX_VM.StackFrame.new("ScenarioLoop", 0x251eb)
	fresh.add_local("func", "00_Z000")
	vm.call_stack.assign([fresh])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "New game before title is not a route")
	player._runtime_trace_title = true
	var continued := CSX_VM.StackFrame.new("ScenarioLoop", 0x2525f)
	continued.add_local("func", "00_Z000")
	vm.call_stack.assign([continued])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "Continue to the exact same scene is not New Game")
	fresh.set_local("func", "00_Z005")
	vm.call_stack.assign([fresh])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "The right call site alone is not the authored first scenario")
	fresh.set_local("func", "00_Z000")
	player._note_runtime_trace_story()
	player._note_runtime_trace_story()
	trace.finish()
	var records := FileAccess.get_file_as_string(path).split("\n", false)
	_check(player._runtime_trace_story and records.size() == 2,
		"Only one committed New Game entry and one terminal record are allowed")
	if records.size() == 2:
		var entry = JSON.parse_string(records[0])
		_check(entry is Dictionary and entry.get("event") == "scene.entered"
			and entry.get("fields") == {"scene": "00_Z000"}, "Wrong New Game entry")
	vm.call_stack.assign(saved_frames)
	player._runtime_trace = saved_trace
	player._runtime_trace_title = saved_title
	player._runtime_trace_story = saved_story
	DirAccess.remove_absolute(path)


func _exercise_first_dialogue_trace(player: Variant, path: String) -> void:
	var vm: Variant = player.vm
	var host: Variant = player.host
	var saved_frames: Array = vm.call_stack.duplicate()
	var saved_ip: int = vm.ip
	var saved_sleep: int = vm.cooperative_sleep_deadline_usec
	var saved_yield: bool = vm.cooperative_yield_requested
	var saved_trace: Variant = player._runtime_trace
	var saved_story: bool = player._runtime_trace_story
	var trace := UrgalRuntimeTrace.new()
	trace._file = FileAccess.open(path, FileAccess.WRITE)
	player._runtime_trace = trace
	player._runtime_trace_story = true
	player.set_process(false)

	var scenario := CSX_VM.StackFrame.new("ScenarioLoop", 0x251eb)
	scenario.add_local("func", "00_Z000")
	var script_frame := CSX_VM.StackFrame.new("sc00_Z000", 0x91ff)
	var hit := CSX_VM.StackFrame.new("Hitret", 0xbb55aa)
	var screen := CSX_VM.CsxInstance.new("AdvScreen")
	var message := CSX_VM.CsxInstance.new("MessageFrame")
	var sprite: Variant = vm.create_object("MessageSprite")
	_check(sprite.create_message(120, 28) == 1, "Fixture message sprite must be initialized")
	var saved_vars: Array = vm.data_vars.duplicate()
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	sprite.is_visible = true
	window.add_sprite(1, sprite)
	sprite.output_message("ABC")
	screen.set_field("msgFrame", message)
	message.set_field("msprMess", sprite)
	message.set_field("isShowBlinkHit", 0)
	var advance := CSX_VM.StackFrame.new("AdvScreen::hitret", 0x28345, screen)
	vm.call_stack.assign([scenario, script_frame, hit, advance])
	vm.cooperative_sleep_deadline_usec = 0
	vm.cooperative_yield_requested = false
	host.is_waiting_input = true
	sprite.message_pending = true
	host.active_messages[sprite.get_instance_id()] = weakref(sprite)

	vm.ip = 0x14c54
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "Broad tracing must not opt into the first dialogue profile")
	trace._events = PackedStringArray(["dialogue.ready"])
	vm.ip = 0x14c7f
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "A call to GetCommand is not the parked VM boundary")
	vm.ip = 0x14c54
	hit.return_ip = 0xbb55ab
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "Wrong authored Hitret cannot arm the profile")
	hit.return_ip = 0xbb55aa
	player._note_runtime_trace_dialogue()
	_check(not player._dialogue_owner.is_empty() and not player._runtime_trace_dialogue,
		"Same PC and wait flag while revelation pending must only arm the profile")

	sprite.message_pending = false
	host.active_messages.clear()
	message.set_field("isShowBlinkHit", -1)
	vm._story_idle_poll_frame = weakref(advance)
	vm._story_idle_reveal_revision = host.message_reveal_revision
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "An old prompt without a new completed reveal cannot settle")
	host.message_reveal_revision += 1
	vm._story_idle_reveal_revision = host.message_reveal_revision
	host.advance_requested = true
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_retired and not player._runtime_trace_dialogue,
		"Later input invalidates the passive first-wait witness")

	# A fresh observation profile receives the same genuine two phases.
	player._dialogue_owner.clear()
	player._dialogue_retired = false
	message.set_field("isShowBlinkHit", 0)
	sprite.message_pending = true
	host.advance_requested = false
	host.active_messages[sprite.get_instance_id()] = weakref(sprite)
	player._note_runtime_trace_dialogue()
	sprite.message_pending = false
	host.active_messages.clear()
	host.message_reveal_revision += 1
	vm._story_idle_reveal_revision = host.message_reveal_revision
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "Completed reveal without the authored prompt is not ready")
	message.set_field("isShowBlinkHit", -1)
	vm.cooperative_yield_requested = true
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "A cooperative/time wait is not a parked manual wait")
	vm.cooperative_yield_requested = false
	player._note_runtime_trace_dialogue()
	player._note_runtime_trace_dialogue()
	_check(not player._runtime_trace_dialogue, "Two samples in one frame do not show parked VM")
	await process_frame
	player._note_runtime_trace_dialogue()
	player._note_runtime_trace_dialogue()
	trace.finish()
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	_check(player._runtime_trace_dialogue and lines.size() == 2, "One logical event and one end record required")
	if lines.size() == 2:
		var event = JSON.parse_string(lines[0])
		_check(event is Dictionary and event.get("event") == "dialogue.ready" \
			and event.get("fields") == {"scene": "00_Z000", "wait": "first_user_advance"}, "Wrong receipt")
	_check(ENTIS_COMPARE.first_page_cpu(player) == "ink_present", "Owned body must yield real CPU glyph ink")
	sprite.message_style = {"text": {"transparency": "256"}}
	_check(player._runtime_trace_dialogue and ENTIS_COMPARE.first_page_cpu(player) == "no_ink",
		"Suppressing ink must not erase the independent logical receipt")
	window.detach_sprite(sprite)
	_check(ENTIS_COMPARE.first_page_cpu(player) == "unverified", "Detached glyph receiver is not evidence")
	vm.data_vars.assign(saved_vars)
	vm.call_stack.assign(saved_frames)
	vm.ip = saved_ip
	vm.cooperative_sleep_deadline_usec = saved_sleep
	vm.cooperative_yield_requested = saved_yield
	vm._story_idle_poll_frame = null
	vm._story_idle_reveal_revision = -1
	host.is_waiting_input = false
	host.message_reveal_revision = 0
	player._runtime_trace = saved_trace
	player._runtime_trace_story = saved_story
	player.set_process(true)
	DirAccess.remove_absolute(path)


# The actual file-backed Story consumes the XML's native input code through
# its normal Window.GetJoyButtonPushed and FlushJoyButtonPushed. No driver
# injects a command or a logical edge. Code 4 is the native middle button,
# not Godot's enumeration value 4 (wheel up).
func _exercise_native_input_code(device: String, code: String, positive: int, negatives: Array[int],
		focus_loss := 0) -> void:
	var temp := DirAccess.create_temp("urgal-entis-input-code")
	if temp == null:
		_check(false, "A generated input fixture needs a temporary directory")
		return
	var game := temp.get_current_dir().path_join("game")
	var xml := '<filter><key_assign><input device="%s" key="code:%s"/><output device="joystick" key="down"/></key_assign></filter>' % [device, code]
	if not DIALOGUE.write(game) or not _write_fixture_bytes(game.path_join("system/story.xml"), xml.to_utf8_buffer()):
		_check(false, "Generated native input XML and CSX must load from disk")
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(game).ok:
		_check(false, "Generated native input CSX must start via the launcher")
		view.free()
		return
	var player: Variant = launcher.active_player
	for i in range(12):
		await process_frame
		if player.vm != null and player.vm.cooperative_yield_requested:
			break
	var vm := player.vm as CSX_VM
	player.set_process(false)
	var now := vm.cooperative_sleep_deadline_usec + 1
	player.run_runtime_frame(0.0, now)
	player.run_runtime_frame(0.0, now)
	await process_frame
	var window := vm.native_ui_host_window()
	var sprite := vm.data_by_name.get("text") as CSX_HOST.HostSprite
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id()) if sprite != null else null
	if window == null or wrapper == null or not player.host.is_waiting_input or not sprite.message_pending:
		_check(false, "Generated native input CSX must render its actual first pending wait")
		launcher.stop_game()
		view.free()
		return
	var source := {"positive": 0}
	vm.owned_story_input_sample.connect(func(phase: StringName, receiver: RefCounted, key: int, device: int, value: int) -> void:
		if phase == &"returned" and receiver == window and key == 1 and device == 0 and value > 0:
			source.positive += value)
	var revision := sprite.message_paint_revision
	var point := wrapper.get_global_transform_with_canvas() * (wrapper.size * 0.5)
	var physical := func(button: int, pressed: bool) -> void:
		if device == "keyboard":
			var event := InputEventKey.new()
			event.keycode = button
			event.physical_keycode = button
			event.pressed = pressed
			view.push_input(event, true)
		else:
			var event := InputEventMouseButton.new()
			event.position = point
			event.global_position = point
			event.button_index = button
			event.pressed = pressed
			view.push_input(event, true)
	for button: int in negatives:
		physical.call(button, true)
		physical.call(button, false)
		player.run_runtime_frame(0.0, now)
		_check(source.positive == 0 and sprite.message_pending and sprite.message_paint_revision == revision,
			"Native %s code %s must not consume Godot input %d" % [device, code, button])
	if focus_loss != 0:
		# An OS may revoke focus without delivering a matching key-up, or
		# report application focus before a Window/paused notification.
		physical.call(positive, true)
		_check(player.host.has_pending_platform_input(), "Authored wait has a physical edge before focus is lost")
		player.notification(focus_loss)
		player.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		player.run_runtime_frame(0.0, now)
		_check(source.positive == 0 and sprite.message_pending and sprite.message_paint_revision == revision,
			"Focus loss %d must not replay a stale press into the waiting line" % focus_loss)
	if positive > 0:
		physical.call(positive, true)
		physical.call(positive, false)
		player.run_runtime_frame(0.0, now)
		_check(source.positive == 1 and not sprite.message_pending and sprite.message_paint_revision == revision,
			"Native %s code %s must consume exactly one ordinary mapped press and fill the old line" % [device, code])
		physical.call(positive, true)
		physical.call(positive, false)
		player.run_runtime_frame(0.0, now)
		_check(source.positive == 2 and sprite.message_paint_revision == revision + 1 and player.host.is_waiting_input,
			"Native %s code %s must consume a second independent press and reach the next authored wait" % [device, code])
	launcher.stop_game()
	view.free()


func _exercise_native_mouse_codes() -> void:
	await _exercise_native_input_code("mouse", "1", MOUSE_BUTTON_LEFT, [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_UP])
	await _exercise_native_input_code("mouse", "2", MOUSE_BUTTON_RIGHT, [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_UP])
	await _exercise_native_input_code("mouse", "4", MOUSE_BUTTON_MIDDLE,
		[MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_LEFT])
	await _exercise_native_input_code("mouse", "3", 0, [MOUSE_BUTTON_MIDDLE])
	await _exercise_native_input_code("mouse", "38", MOUSE_BUTTON_WHEEL_DOWN, [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_UP])
	await _exercise_native_input_code("mouse", "28H", MOUSE_BUTTON_WHEEL_UP, [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_DOWN])


func _exercise_native_keyboard_codes() -> void:
	# Decimal and H/h hexadecimal follow the native XML parser, not the
	# Godot key enum or an implicit hexadecimal conversion of every token.
	await _exercise_native_input_code("keyboard", "13", KEY_ENTER, [KEY_SPACE, KEY_A])
	await _exercise_native_input_code("keyboard", "0Dh", KEY_ENTER, [KEY_SPACE])
	await _exercise_native_input_code("keyboard", "20H", KEY_SPACE, [KEY_ENTER, KEY_A])
	await _exercise_native_input_code("keyboard", "41H", KEY_A, [KEY_Z, KEY_SPACE])
	await _exercise_native_input_code("keyboard", "65", KEY_A, [KEY_Z, KEY_ENTER])
	await _exercise_native_input_code("keyboard", "37", KEY_LEFT, [KEY_RIGHT, KEY_7])
	await _exercise_native_input_code("keyboard", "25h", KEY_LEFT, [KEY_RIGHT, KEY_5])
	await _exercise_native_input_code("keyboard", "28H", KEY_DOWN, [KEY_UP, KEY_SPACE])
	await _exercise_native_input_code("keyboard", "48", KEY_0, [KEY_8, KEY_A])
	await _exercise_native_input_code("keyboard", "70H", KEY_F1, [KEY_F2, KEY_A])
	await _exercise_native_input_code("keyboard", "112", KEY_F1, [KEY_F2])
	await _exercise_native_input_code("keyboard", "46", KEY_DELETE, [KEY_BACKSPACE, KEY_6])
	await _exercise_native_input_code("keyboard", "20G", 0, [KEY_SPACE, KEY_ENTER])
	await _exercise_native_input_code("keyboard", "0x20", 0, [KEY_SPACE, KEY_ENTER])
	await _exercise_native_input_code("keyboard", "100H", 0, [KEY_SPACE, KEY_ENTER])
	await _exercise_native_input_code("keyboard", "0", 0, [KEY_SPACE, KEY_ENTER])
	await _exercise_native_input_code("keyboard", "81", KEY_Q, [KEY_W], Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _exercise_native_input_code("keyboard", "81", KEY_Q, [KEY_W], Node.NOTIFICATION_APPLICATION_FOCUS_OUT)


func _exercise_native_scroll_pointer_cases() -> void:
	var problems: Array[String] = await SCROLL_POINTERS.new().run(self)
	for message: String in problems:
		_check(false, message)
	if problems.is_empty():
		print("PASS Entis native scrollbar: four viewport cases with grab, blank, overlap, and keyboard")


func _run_native_scroll_pointer_smoke() -> void:
	await _exercise_native_scroll_pointer_cases()
	quit(1 if failures else 0)


func _run_native_keyboard_code_smoke() -> void:
	await _exercise_native_keyboard_codes()
	if failures == 0:
		print("PASS Entis native keyboard codes: real XML, ordinary mapped key presses and fresh wait")
	quit(1 if failures else 0)


func _run_native_mouse_code_smoke() -> void:
	await _exercise_native_mouse_codes()
	if failures == 0:
		print("PASS Entis native mouse codes: real XML, ordinary presses, original middle/wheel distinction and fresh wait")
	quit(1 if failures else 0)


func _run() -> void:
	var game := OS.get_cache_dir().path_join("entis-frame-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(1)
		return
	var path := system.path_join("yosuga.csx")
	_write_fixture(path)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	await process_frame
	var choose := launcher.get_node_or_null("VBox/ChooseFolder") as Button
	if choose == null or not choose.is_visible_in_tree() or choose.disabled:
		push_error("No interactive launch path without --game-dir")
		quit(1)
		return
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = choose.get_global_rect().get_center()
		root.push_input(click, true)
	var dialog := launcher.get_node_or_null("GameFolder") as FileDialog
	if dialog == null or not dialog.visible or dialog.file_mode != FileDialog.FILE_MODE_OPEN_DIR \
			or dialog.access != FileDialog.ACCESS_FILESYSTEM:
		push_error("Desktop chooser must allow directory selection")
		quit(1)
		return
	dialog.get_cancel_button().pressed.emit()
	await process_frame
	_check(not dialog.visible and launcher.active_engine == null, "Cancel must leave the launcher idle")
	choose.pressed.emit()
	var empty := game.path_join("empty")
	DirAccess.make_dir_absolute(empty)
	dialog.current_dir = empty
	dialog.get_ok_button().pressed.emit()
	_check(not dialog.visible and launcher.active_engine == null and choose.is_visible_in_tree() \
		and launcher.status_label.text.contains("No matching engine"), "Invalid directory must allow retry")
	# A user can select the system directory containing the entry script.
	# Loading main alone is insufficient if sibling assets are then invisible.
	var loose_path := game.path_join("fixture.txt")
	var loose := FileAccess.open(loose_path, FileAccess.WRITE)
	loose.store_string("sibling")
	loose.close()
	choose.pressed.emit()
	dialog.current_dir = system
	dialog.get_ok_button().pressed.emit()
	_check(not dialog.visible and launcher.active_player != null and not choose.is_visible_in_tree(),
		"Selected system folder failed to launch")
	if launcher.active_player != null:
		var selected: Variant = launcher.active_player
		_check(selected.csx_script_path == path and selected.host.find_loose_game_resource("fixture.txt") == loose_path,
			"Hosted CSX lost sibling resources after selecting the system folder")
		_check(launcher.vfs.read_bytes("fixture.txt").get_string_from_utf8() == "sibling" and launcher.vfs.exists("system/yosuga.csx"),
			"Launcher VFS must share the selected game's root")
		var selected_install := launcher.save_sandbox.game_id
		launcher.stop_game()
		var expected_install := UrgalSaveSandbox.installation_id("entis_gls", "entis_gls_title", game)
		_check(launcher.save_sandbox == null and selected_install == expected_install
			and UrgalSaveSandbox.installation_id("entis_gls", "entis_gls_title", game.path_join("other")) != expected_install,
			"Selecting system/ must share the real installation, but other roots must not")
	DirAccess.remove_absolute(loose_path)
	var result := launcher.boot_game_dir(game)
	if not result.get("ok", false) or result.get("engine_id") != "entis_gls":
		push_error("Entis launch failed: %s" % result)
		quit(1)
		return
	var engine := launcher.active_engine as UrgalEntisGlsEngine
	var player: Variant = engine.get_player()
	if player == null:
		push_error("Detection is not execution: no hosted player")
		quit(1)
		return
	_check(launcher.active_player == player and player.get_parent() == launcher, "Launcher must host exactly one player")
	_check(engine.attach_player(launcher) == ERR_ALREADY_IN_USE, "Reject a second VM")
	var initial := engine.get_runtime_status()
	_check(player.vm != null and player.vm.executed_instructions == 2, "Expected two real prologue operations")
	if FileAccess.file_exists("res://engines/entis_gls/generated/tools/yzk_codec.gdextension"):
		_check(initial.has_yzk_codec and ClassDB.class_has_method("YzkCodec", "decode_eri"), "Missing real Entis codec")
	_check(initial.player_attached and not initial.running and initial.vm_executed == 0, "Attachment alone cannot count as execution")
	for i in 5:
		await process_frame
		if engine.get_runtime_status().running:
			break
	var status := engine.get_runtime_status()
	_check(status.running and status.vm_executed == 4, "The scheduler must enter main and reach Sleep: %s" % status)
	if player.vm != null:
		_check(player.host == player.vm.host and player.csx_script_path == path, "Wrong VM host or file")
		_check(player.vm.ip == 51 and player.vm.eval_stack == [73, 0] and player.vm.cooperative_yield_requested, "Missing authored wait")
		_check(player.host.save_dir == launcher.save_sandbox.get_game_dir(), "Save directory must be isolated")
		await process_frame
		_check(player.vm.executed_instructions == 6 and player.vm.ip == 51, "Sleeping VM must not advance")
	var filename := game.get_file() + ".json"
	var save_path := ProjectSettings.globalize_path(str(player.host.get_save_path(filename)))
	if FileAccess.file_exists(save_path) or FileAccess.file_exists(save_path + ".bak"):
		push_error("Refusing to overwrite an existing save")
		quit(1)
		return
	_exercise_continue_load_classifier(player)
	_exercise_new_game_trace(player, game.path_join("new_game_trace.jsonl"))
	await _exercise_first_dialogue_trace(player, game.path_join("first_dialogue_trace.jsonl"))
	var saved := _exercise_choice(player, filename)
	await _exercise_bgm_rail(player)
	_check(player.vm.ip == 51 and player.vm.executed_instructions == 6, "Host input must not double-step the VM")
	_check(saved, "Failed to save selected command")
	var bad := FileAccess.open(path, FileAccess.WRITE)
	bad.store_string("not a Cotopha file")
	bad.close()
	var rejected := launcher.boot_game_dir(game)
	_check(not rejected.ok and launcher.active_player == player, "Bad CSX must not replace a running game")
	DirAccess.remove_absolute(path)
	var missing := launcher.boot_game_dir(game)
	_check(not missing.ok and launcher.active_player == player, "Failed replacement must retain the current player")
	launcher.stop_game()
	_check(not engine.is_booted and engine.get_player() == null and player.runtime_shutdown, "Detached VM must terminate")
	if saved:
		_write_fixture(path)
		var next := launcher.boot_game_dir(game)
		_check(next.ok and launcher.active_player != player, "Relaunch requires a fresh session")
		if next.ok:
			var fresh: Variant = launcher.active_player
			_check(fresh.host.pending_command_count() == 0 and fresh.vm.native_ui_host_window() == null,
				"Previous window or input leaked into the new session")
			var loaded: Variant = fresh.vm.create_object("Command")
			_check(fresh.host.load_object_file(filename, loaded, fresh.vm) and loaded.get_field("strID") == "SYNTHETIC_RIGHT",
				"Fresh player failed to restore choice")
			launcher.stop_game()
		_check(DirAccess.remove_absolute(save_path) == OK, "Synthetic save not cleaned up")
		DirAccess.remove_absolute(path)
	# Normal return from main must retire this player, not quit Urgal.
	_write_fixture(path, true)
	var short_game := launcher.boot_game_dir(game)
	_check(short_game.ok, "Short application failed to start")
	var completed := launcher.active_engine
	for i in 8:
		await process_frame
		if launcher.active_engine == null:
			break
	_check(completed != null and not completed.is_booted and launcher.active_player == null \
		and launcher.active_engine == null and launcher.get_node("VBox").visible, "Return from main must restore chooser")
	_write_fixture(path)
	choose.pressed.emit()
	dialog.current_dir = game
	dialog.get_ok_button().pressed.emit()
	_check(launcher.active_player != null, "Could not launch after main returned")
	await process_frame
	await process_frame
	_check(launcher.active_engine != null and launcher.active_engine.get_runtime_status().running, "New session did not run")
	launcher.stop_game()
	await _exercise_title_discovery(launcher, game, path)
	await _exercise_modal_catalog(launcher, game, path, true)
	await _exercise_modal_catalog(launcher, game, path, false)
	_exercise_modal_cancel_projection(launcher, game, path)
	await _exercise_owned_entis_continuation(launcher, game, path)
	DirAccess.remove_absolute(path)
	launcher.free()
	DirAccess.remove_absolute(empty)
	DirAccess.remove_absolute(system)
	DirAccess.remove_absolute(game)
	await _exercise_native_mouse_codes()
	await _exercise_native_keyboard_codes()
	await _exercise_native_scroll_pointer_cases()
	if failures == 0:
		print("PASS hosted native window: bitmap, viewport click, command object save/relaunch")
		print("PASS entis_hosted_player: main, 4 instructions, PC 51, Sleep and teardown")
	quit(1 if failures else 0)
