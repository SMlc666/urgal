extends SceneTree
## Real authored form background and cropped image child must survive ordinary
## File.SaveObject/LoadObject just as existing button skin descriptors do.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const F := preload("res://tests/entis_bitmap_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

static func _fixture(game: String, mode: String) -> bool:
	var xml := '<forms><image id="back" src="back.eri"/><image id="first" src="first.eri"/><image id="next" src="next.eri"/>'
	xml += '<image id="button" src="button.eri"/><style id="style"><normal image="button"/></style>'
	xml += '<page id="ID_PAGE_CONFIG" width="2" height="2"' + ('' if mode == "no-background" else ' bg="back"') + '>'
	xml += '<image id="ART" rsrc="first" x="8" y="0"/><image id="STAY" rsrc="first:RECT(0,0,1,2)" x="16" y="0"/>'
	xml += '<button id="BTN" style="style" x="24" y="0"/></page></forms>'
	var archive := F.pack_noa({"system.inf": xml.to_utf8_buffer(), "back.eri": F.gray8_eri([64]),
		"first.eri": F.gray8_eri([32]), "next.eri": F.gray8_eri([96]), "button.eri": F.gray8_eri([80])})
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/form-source.noa"), archive):
		return false
	var objects := {"page": "Sprite", "restored": "Sprite", "skin": "ResourceManager", "receipt": "Point",
		"window": "Window", "file": "File"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", F.string_bytes("form-source.noa"), 1)
	for field in ["create", "replace", "reject", "parent_replace", "save", "load"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	code += F.receipt("skin", "CreateFormPage", D._data("page") + F.string_bytes("ID_PAGE_CONFIG"), 2, "create")
	code += D._exec("page", "SetVisible", D._int(1), 1)
	code += D._exec("page", "MovePosition", D._int(16) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("page"), 2)
	if mode.begins_with("strict-"):
		code += D._exec("restored", "LoadImage", F.string_bytes("button.eri"), 1)
		code += D._exec("restored", "MovePosition", D._int(48) + D._int(16), 2)
		code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2)
	code += F.authored_wait()
	code += F.receipt("page", "SetSpriteImage", F.string_bytes("ART") + F.string_bytes("next:RECT(1,0,1,2)"), 2, "replace")
	code += F.receipt("page", "SetSpriteImage", F.string_bytes("ART") + F.string_bytes("absent:RECT(0,0,1,1)"), 2, "reject")
	if mode == "background-replace":
		code += F.receipt("page", "SetSpriteImage", F.string_bytes("") + F.string_bytes("next:RECT(0,0,2,1)"), 2, "parent_replace")
	elif mode == "button-override":
		code += F.receipt("page", "SetSpriteImage", F.string_bytes("BTN") + F.string_bytes("next"), 2, "parent_replace")
	elif mode == "direct-replace":
		code += F.receipt("page", "LoadImage", F.string_bytes("next.eri"), 1, "parent_replace")
	elif mode == "released":
		code += F.receipt("page", "Release", PackedByteArray(), 0, "parent_replace")
		code += D._exec("page", "SetVisible", D._int(1), 1)
	code += D._exec("file", "Open", F.string_bytes("form.json") + D._int(5), 2)
	code += F.receipt("file", "SaveObject", D._data("page"), 1, "save") + D._exec("file", "Close")
	if mode.begins_with("strict-"):
		code += D._exec("file", "Open", F.string_bytes("valid-form.json") + D._int(5), 2)
		code += D._exec("file", "SaveObject", D._data("page"), 1) + D._exec("file", "Close")
	code += F.authored_wait()
	code += D._exec("file", "Open", F.string_bytes("form.json") + D._int(0), 2)
	code += F.receipt("file", "LoadObject", D._data("restored"), 1, "load") + D._exec("file", "Close")
	code += D._exec("restored", "MovePosition", D._int(48) + D._int(16), 2)
	code += D._exec("window", "AddSprite", D._int(1) + D._data("restored"), 2) + F.authored_wait()
	if mode.begins_with("strict-"):
		code += D._exec("file", "Open", F.string_bytes("valid-form.json") + D._int(0), 2)
		code += F.receipt("file", "LoadObject", D._data("restored"), 1, "load") + D._exec("file", "Close") + F.authored_wait()
	code += PackedByteArray([9, 1])
	return F.write_program(game, code, entries, objects)

func _advance(player: Variant, vm: VM) -> bool:
	var now := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		player.run_runtime_frame(0.0, now)
		await process_frame
		if vm.cooperative_sleep_deadline_usec > now:
			return true
	return false

static func _gray(sprite: HOST.HostSprite, extent: Vector2i, gray: int) -> bool:
	if sprite == null or sprite.image == null or sprite.image.get_size() != extent or sprite.texture == null or sprite.size != extent:
		return false
	for y in extent.y:
		for x in extent.x:
			if sprite.image.get_pixel(x,y) != Color8(gray,gray,gray,255):
				return false
	return true

static func _projected(player: Variant, sprite: HOST.HostSprite) -> Texture2D:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id()) if sprite != null else null
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return surface.texture if surface != null else null

func _verify_art(player: Variant, page: HOST.HostSprite, mode: String, phase: String, replaced: bool) -> void:
	if not replaced and mode != "no-background":
		_check(_gray(page, Vector2i(2,2),64) and _projected(player,page) == page.texture, "Original page background pixels: " + phase + " " + mode)
	elif mode in ["no-background","released"]:
		_check(page.image == null and page.texture == null, "No background remains no background: " + phase + " " + mode)
	elif mode == "background-replace":
		_check(_gray(page,Vector2i(2,1),96) and _projected(player,page) == page.texture, "Actual cropped replacement background pixels: " + phase + " " + mode)
	elif mode == "direct-replace":
		_check(_gray(page,Vector2i(2,2),96) and _projected(player,page) == page.texture, "Actual direct replacement supersedes form background: " + phase + " " + mode)
	else:
		_check(_gray(page,Vector2i(2,2),64) and _projected(player,page) == page.texture, "Original page background retained: " + phase + " " + mode)
	var art := page.find_form_item("ART")
	var stay := page.find_form_item("STAY")
	var button := page.find_form_item("BTN")
	_check(_gray(art,Vector2i(1,2) if replaced else Vector2i(2,2),96 if replaced else 32)
		and art.position == Vector2i(8,0) and _projected(player,art) == art.texture, "Actual image child crop/source preserved: " + phase + " " + mode)
	_check(_gray(stay,Vector2i(1,2),32) and stay.position == Vector2i(16,0)
		and _projected(player,stay) == stay.texture, "Independent cropped image remains exact: " + phase + " " + mode)
	_check(button != null and button.btn_normal_img != null and button.btn_normal_tex != null and button.btn_normal_img.get_pixel(0,0) == Color8(80,80,80,255),
		"Existing button skin descriptor control: " + phase + " " + mode)
	if mode == "button-override" and phase == "before-save":
		_check(_gray(button,Vector2i(2,2),96), "Actual button image override leaves state artwork independently owned")
	if mode == "button-override" and phase == "restored":
		_check(_gray(button,Vector2i(2,2),80) and button.texture == button.btn_normal_tex,
			"Saved button restores its existing normal state artwork, not ordinary form receipt")

static func _saved_button_only_has_state_art(path: String) -> bool:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not doc is Dictionary or not doc.get("payload") is Dictionary:
		return false
	var children: Variant = doc.payload.get("children")
	if not children is Dictionary or not children.get("items") is Array:
		return false
	for child: Variant in children.items:
		if child is Dictionary and child.get("btn_id", "") == "BTN":
			return child.has("button_image_sources") and not child.has("skin_image_source")
	return false

static func _mutate_only_generated_form(path: String, mode: String) -> bool:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not doc is Dictionary or not doc.get("payload") is Dictionary:
		return false
	var payload: Dictionary = doc.payload
	var target := payload
	if mode == "strict-missing-child":
		var children: Variant = payload.get("children")
		if not children is Dictionary or not children.get("items") is Array:
			return false
		for child: Variant in children.items:
			if child is Dictionary and child.get("fields",{}).get("items",{}).get("form_item_id","") == "ART":
				target = child
				break
		if target == payload:
			return false
	var source: Variant = target.get("skin_image_source")
	if not source is Dictionary or not source.get("items") is Dictionary:
		return false
	if mode == "strict-bad-crop":
		source.items["crop"] = [0,0,1]
	elif mode == "strict-conflicting-owner":
		target["filename"] = "back.eri"
	else:
		source.items["filename"] = "missing.eri"
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(doc))
	file.close()
	return true

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-form-bitmap-restore")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"),mode):
		_check(false,"Generated ordinary form fixture: " + mode)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800,600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false,"Ordinary generated form startup: " + mode)
		view.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if vm == null:
			vm = player.vm as VM
		if vm != null and vm.cooperative_sleep_deadline_usec > 0:
			break
	player.set_process(false)
	if vm == null or vm.cooperative_sleep_deadline_usec <= 0:
		_check(false,"Actual authored first form wait: " + mode)
		launcher.stop_game()
		view.free()
		return
	var page := vm.data_by_name.get("page") as HOST.HostSprite
	var restored := vm.data_by_name.get("restored") as HOST.HostSprite
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	if page == null or restored == null or receipt == null:
		_check(false,"Actual form sprites/receipts present")
		launcher.stop_game()
		view.free()
		return
	_check(int(receipt.get_field("create")) == 0,"Actual CreateFormPage succeeds: " + mode)
	_verify_art(player,page,mode,"initial",false)
	_check(await _advance(player,vm),"Ordinary SetSpriteImage replacement and save reached: " + mode)
	_check(int(receipt.get_field("replace")) == 0 and int(receipt.get_field("reject")) == 1 and int(receipt.get_field("save")) == 0,
		"Committed crop, failed replacement and authored save receipt: " + mode)
	if mode in ["background-replace","direct-replace","released","button-override"]:
		_check(int(receipt.get_field("parent_replace")) == 0,"Actual form source change status: " + mode)
	_verify_art(player,page,mode,"before-save",true)
	if mode == "button-override":
		_check(_saved_button_only_has_state_art(player.host.get_save_path("form.json")),
			"Actual authored button override does not record ordinary nonbutton art descriptor")
	var prior_image := restored.image
	var prior_texture := restored.texture
	if mode.begins_with("strict-"):
		_check(_mutate_only_generated_form(player.host.get_save_path("form.json"),mode),"Vary only the actual generated saved form descriptor: " + mode)
	_check(await _advance(player,vm),"Actual File.LoadObject reaches new window: " + mode)
	if mode.begins_with("strict-"):
		_check(int(receipt.get_field("load")) == 1 and restored.image == prior_image and restored.texture == prior_texture
			and restored.filename == "button.eri" and _gray(restored,Vector2i(2,2),80)
			and restored.children.is_empty() and _projected(player,restored) == prior_texture,
			"Rejected malformed/missing form source leaves existing live target untouched: " + mode)
		_check(await _advance(player,vm),"Actual later independent valid form restore")
	_check(int(receipt.get_field("load")) == 0,"Actual form graph load success: " + mode)
	var art := restored.find_form_item("ART")
	var stay := restored.find_form_item("STAY")
	print("Generated form restore %s bg=%s art=%s still=%s" % [mode,restored.image != null,
		art != null and art.image != null,stay != null and stay.image != null])
	_verify_art(player,restored,mode,"restored",true)
	_check(vm.last_error.is_empty(),"No generated form VM fault: " + mode)
	launcher.stop_game()
	view.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual generated form fixture requires native codec")
		quit(2)
		return
	for mode: String in ["background","no-background","background-replace","direct-replace","released","button-override",
			"strict-missing-child","strict-missing-background","strict-bad-crop","strict-conflicting-owner"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_form_bitmap_restore: actual authored form art, crop replacement, save/restore and source retirement")
	quit(1 if failures else 0)
