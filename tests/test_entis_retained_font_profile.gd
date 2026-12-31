extends SceneTree
## Ordinary authored Title message runs must adopt an actually confirmed
## local font choice together, without rebuilding unchanged retained runs.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const F := preload("res://tests/entis_bitmap_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const PROFILE := preload("res://engines/entis_gls/generated/scripts/custom_font_profile.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const FIXTURE := "res://apps/entis/godot_port/tests/fixtures/font/profile_fixture.ttc"
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _fixture(game: String) -> bool:
	var xml := '<forms><style id="profile" type="static_text"><font face="MS Mincho" size="-20"/>'
	xml += '<arrange type="horz" line_height="24" align="left"/><text color="FFFFFFH"/></style>'
	xml += '<page id="fixture" width="320" height="120"/></forms>'
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/retained-font.noa"), F.pack_noa({"system.inf":xml.to_utf8_buffer()})):
		return false
	var objects := {"text":"MessageSprite", "skin":"ResourceManager", "receipt":"Point", "unused":"Sprite", "window":"Window"}
	var code := D._enter("main") + D._call("Title",0) + PackedByteArray([9,1])
	var entries := {"main":0,"Title":code.size()}
	code += D._enter("Title") + D._exec("skin","LoadResource",F.string_bytes("retained-font.noa"),1)
	code += D._exec("text","CreateMessage",D._int(320)+D._int(120),2)
	code += D._exec("text","AttachMessageStyle",D._data("skin")+F.string_bytes("profile"),2)
	code += D._exec("text","SetDefaultMsgSpeed",D._int(0)+D._int(0)+D._int(256),3)
	code += D._exec("text","SetVisible",D._int(1),1)
	code += D._exec("window","AddSprite",D._int(1)+D._data("text"),2)
	code += F.receipt("text","OutputMessage",F.string_bytes("２"),1,"first")
	code += D._exec("text","MoveCursorPos",D._int(0)+D._int(32),2)
	code += F.receipt("text","OutputMessage",F.string_bytes("２"),1,"second")+F.authored_wait()
	code += D._exec("text","MoveCursorPos",D._int(0)+D._int(64),2)
	code += F.receipt("text","OutputMessage",F.string_bytes("２４"),1,"third")+F.authored_wait()
	code += PackedByteArray([9,1])
	return F.write_program(game,code,entries,objects)

func _advance(player: Variant, vm: VM) -> bool:
	var now := maxi(Time.get_ticks_usec(),vm.cooperative_sleep_deadline_usec)+1
	var deadline := Time.get_ticks_msec()+3000
	while Time.get_ticks_msec()<deadline:
		player.run_runtime_frame(0.0,now)
		await process_frame
		if vm.cooperative_sleep_deadline_usec>now:
			return true
	return false

static func _layout(label: RichTextLabel) -> Dictionary:
	var glyphs := label.get_node_or_null("AuthoredGlyphs") if label != null else null
	return glyphs.get("_layout") if glyphs != null else {}

static func _matches(label: RichTextLabel, name: String, width: int) -> bool:
	var layout := _layout(label)
	var font: Variant = layout.get("font")
	if not font is Font or font.get_font_name()!=name or layout.get("caret")!=Vector2i(width,0):
		return false
	var actual: Variant = label.get_theme_font("normal_font")
	return actual == font and layout.placements.size()==1 and font.get_rids().has(layout.placements[0].glyph.font_rid)

func _exercise(fixture: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-retained-font")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game")):
		_check(false,"Generated independent authored Title font fixture")
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	root.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false,"Ordinary generated Title boot")
		launcher.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec()+2000
	while Time.get_ticks_msec()<deadline:
		await process_frame
		if vm == null: vm = player.vm as VM
		if vm != null and vm.cooperative_sleep_deadline_usec>0: break
	player.set_process(false)
	if vm == null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Actual authored Title reached first wait")
		launcher.stop_game()
		launcher.free()
		return
	var sprite := vm.data_by_name.get("text") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id()) if sprite != null else null
	var group := wrapper.get_node_or_null("NativeTextRuns") as Control if wrapper != null else null
	var current := wrapper.get_node_or_null("NativeText") as RichTextLabel if wrapper != null else null
	var retained := group.get_child(0) as RichTextLabel if group != null and group.get_child_count()==1 else null
	if sprite == null or receipt == null or group == null or current == null or retained == null:
		_check(false,"Actual authored retained and current Title surfaces")
		launcher.stop_game()
		launcher.free()
		return
	var paint := sprite.message_paint_revision
	var origin := sprite.message_origin
	var contents := sprite.message_retained_runs.duplicate(true)
	_check(int(receipt.get_field("first"))==0 and int(receipt.get_field("second"))==0 and sprite.display_text()=="２"
		and sprite.message_retained_runs.size()==1 and _matches(retained,"Test Profile A",10) and _matches(current,"Test Profile A",10),
		"Actual retained/current authored run starts on selected face A and 10px glyph")
	_check(player._can_open_platform_fonts(),"Actual normal Title permits font preferences")
	player._open_platform_fonts()
	await process_frame
	var panel: Variant = player._font_settings_screen
	if panel == null:
		_check(false,"Actual platform font settings screen opened")
		launcher.stop_game()
		launcher.free()
		return
	var revision := PROFILE.revision()
	panel._picked_font(true,PackedStringArray([fixture]),0)
	panel._faces.select(1)
	panel._mode.select(1)
	panel._family.select(1)
	panel._changed(1)
	_check(panel._mincho.layout.font.get_font_name()=="Test Profile B" and PROFILE.revision()==revision,
		"Actual chooser previews second synthetic face without changing the confirmed profile")
	panel._save.pressed.emit()
	await process_frame
	_check(PROFILE.revision()==revision+1 and PROFILE.settings().get("face")==1 and player._font_settings_screen==null,
		"Actual font selection confirmation applies second face and closes settings")
	print("Actual font change: retained=%s/%s current=%s/%s" % [_layout(retained).font.get_font_name(),_layout(retained).caret,
		_layout(current).font.get_font_name(),_layout(current).caret])
	_check(group.get_child(0)==retained and wrapper.get_node("NativeText")==current and _matches(current,"Test Profile B",20),
		"Current authored run changes actual face and 20px glyph without replacing the label")
	_check(_matches(retained,"Test Profile B",20),
		"Retained authored run must immediately use confirmed face B, matching 20px geometry")
	_check(sprite.message_paint_revision==paint and sprite.message_origin==origin and sprite.message_retained_runs==contents,
		"Font confirmation changes only projection, not authored run state or positions")
	var stable_retained := _layout(retained)
	var stable_current := _layout(current)
	var style_state: Array = retained.get_meta("native_run_style",[])
	_check(style_state.size()==3 and style_state[2]==PROFILE.revision(),
		"Retained label stores actual confirmed font revision in its style cache")
	player._open_platform_fonts()
	await process_frame
	panel = player._font_settings_screen
	_check(panel!=null and panel.request_cancel(),"Actual reopened font settings cancels without modifying preferences")
	await process_frame
	_check(PROFILE.revision()==revision+1 and is_same(_layout(retained),stable_retained) and is_same(_layout(current),stable_current),
		"Cancel matching profile does not rebuild either existing glyph layout")
	var theme_changes := {"count":0}
	retained.theme_changed.connect(func() -> void: theme_changes.count+=1)
	_check(await _advance(player,vm),"Actual authored third positioned message reaches next wait")
	_check(int(receipt.get_field("third"))==0 and group.get_child_count()==2 and group.get_child(0)==retained
		and _matches(retained,"Test Profile B",20) and is_same(_layout(retained),stable_retained) and theme_changes.count==0,
		"Actual later retained append does not re-theme or reshape the unchanged first run")
	var next_layout := _layout(current)
	var next_font: Variant = next_layout.get("font")
	_check(sprite.display_text()=="２４" and next_font is Font and next_font.get_font_name()=="Test Profile B"
		and next_layout.placements.size()==2 and next_font.get_rids().has(next_layout.placements[0].glyph.font_rid)
		and not next_font.get_rids().has(next_layout.placements[1].glyph.font_rid)
		and next_layout.placements[1].glyph.get("index",0)>0,
		"Later actual text uses selected face for its covered glyph and visible fallback for an uncovered digit")
	_check(vm.last_error.is_empty(),"Ordinary authored Title completes without script fault")
	launcher.stop_game()
	launcher.free()

func _run() -> void:
	if FileAccess.file_exists(PROFILE.PREFS) or not ClassDB.class_exists("YzkCodec"):
		printerr("FAIL use isolated Godot user data and generated Entis codec")
		quit(2)
		return
	var fixture := ProjectSettings.globalize_path(FIXTURE)
	var catalog := PROFILE.read_font(fixture)
	_check(catalog.get("faces",[]).size()==2 and PROFILE.save_font(catalog,0,PROFILE.MODE_REPLACE,PROFILE.FACE_MINCHO).is_empty(),
		"Seed isolated local generated face A")
	if failures==0:
		await _exercise(fixture)
	_check(PROFILE.reset_font().is_empty() and not FileAccess.file_exists(PROFILE.PREFS),"Clear isolated generated font preference")
	if failures==0:
		print("PASS entis_retained_font_profile: actual Title font confirmation, retained layout and unchanged append")
	quit(1 if failures else 0)
