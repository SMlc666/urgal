extends SceneTree
## Authored image and audio names need not end with their actual media
## extension. Exercise the normal VM/codec/save path with generated samples.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const F := preload("res://tests/entis_bitmap_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const OBJECTS := ["direct", "picture", "sound", "attached"]
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _names(mode: String) -> Array[String]:
	match mode:
		"explicit", "legacy-explicit":
			return ["tile.eri", "bgm_old.mio"]
		"dotted":
			return ["tile.alt", "bgm_old.alt"]
		"misleading":
			return ["tile.mio", "bgm_old.eri"]
	return ["tile", "bgm_old"]

static func _fixture(game: String, mode: String) -> bool:
	var names := _names(mode)
	var image_name: String = names[0] if names[0].ends_with(".eri") else names[0] + ".eri"
	var sound_name: String = names[1] if names[1].ends_with(".mio") else names[1] + ".mio"
	var members := {"system.inf": '<forms><page id="fixture" width="16" height="16"/></forms>'.to_utf8_buffer(),
		image_name: F.gray8_eri([96,32]), sound_name: PROGRAM._tiny_generated_music(256),
		"old.eri": F.gray8_eri([48]), "bgm_other.mio": PROGRAM._tiny_generated_music(192)}
	if mode == "misleading":
		# A legitimate but different media resource matches the authored
		# suffix. Restoration must use the successful original load kind.
		members[names[0]] = PROGRAM._tiny_generated_music(128)
		members[names[1]] = F.gray8_eri([16])
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/media-source.noa"), F.pack_noa(members)):
		return false
	var objects := {"direct":"Sprite","picture":"Resource","sound":"Resource","attached":"Sprite",
		"window":"Window","file":"File","skin":"ResourceManager","receipt":"Point","source":"Resource",
		"direct_out":"Sprite","picture_out":"Resource","sound_out":"Resource","attached_out":"Sprite"}
	var code := D._enter("main") + D._call("Title",0) + PackedByteArray([9,1])
	var entries := {"main":0,"Title":code.size()}
	code += D._enter("Title") + D._exec("skin","LoadResource",F.string_bytes("media-source.noa"),1)
	code += F.receipt("direct","LoadImage",F.string_bytes(names[0]),1,"image_loaded")
	code += F.receipt("picture","LoadImage",F.string_bytes(names[0]),1,"picture_loaded")
	if mode == "sound-attach":
		code += D._exec("source","LoadSound",F.string_bytes(names[1]),1)
		code += F.receipt("sound","AttachSound",D._data("source"),1,"sound_loaded")
	else:
		code += F.receipt("sound","LoadSound",F.string_bytes(names[1]),1,"sound_loaded")
	code += F.receipt("attached","AttachImage",D._data("picture"),1,"attached_loaded")
	code += D._exec("direct","SetVisible",D._int(1),1) + D._exec("window","AddSprite",D._int(1)+D._data("direct"),2)
	code += D._exec("attached","MovePosition",D._int(8)+D._int(0),2)
	code += D._exec("attached","SetVisible",D._int(1),1) + D._exec("window","AddSprite",D._int(1)+D._data("attached"),2)
	if mode.begins_with("strict-"):
		for object: String in ["direct_out","picture_out","attached_out"]:
			code += D._exec(object,"LoadImage",F.string_bytes("old.eri"),1)
		code += D._exec("sound_out","LoadSound",F.string_bytes("bgm_other.mio"),1)
	code += F.authored_wait()
	if mode == "rejected":
		code += F.receipt("direct","LoadImage",F.string_bytes("missing"),1,"image_rejected")
		code += F.receipt("picture","LoadImage",F.string_bytes("missing"),1,"picture_rejected")
		code += F.receipt("sound","LoadSound",F.string_bytes("missing"),1,"sound_rejected")
	elif mode == "released":
		for object: String in OBJECTS:
			code += F.receipt(object,"Release",PackedByteArray(),0,object+"_released")
	for object: String in OBJECTS:
		code += D._exec("file","Open",F.string_bytes(object+".json")+D._int(5),2)
		code += F.receipt("file","SaveObject",D._data(object),1,object+"_saved")+D._exec("file","Close")
		if mode.begins_with("strict-"):
			code += D._exec("file","Open",F.string_bytes(object+"_valid.json")+D._int(5),2)
			code += F.receipt("file","SaveObject",D._data(object),1,object+"_valid_saved")+D._exec("file","Close")
	code += F.authored_wait()
	for object: String in OBJECTS:
		code += D._exec("file","Open",F.string_bytes(object+".json")+D._int(0),2)
		code += F.receipt("file","LoadObject",D._data(object+"_out"),1,object+"_restored")+D._exec("file","Close")
	code += D._exec("direct_out","SetVisible",D._int(1),1) + D._exec("direct_out","MovePosition",D._int(16)+D._int(0),2)
	code += D._exec("window","AddSprite",D._int(1)+D._data("direct_out"),2)
	code += D._exec("attached_out","SetVisible",D._int(1),1) + D._exec("attached_out","MovePosition",D._int(24)+D._int(0),2)
	code += D._exec("window","AddSprite",D._int(1)+D._data("attached_out"),2)
	code += F.authored_wait()
	if mode.begins_with("strict-"):
		for object: String in OBJECTS:
			code += D._exec("file","Open",F.string_bytes(object+"_valid.json")+D._int(0),2)
			code += F.receipt("file","LoadObject",D._data(object+"_out"),1,object+"_restored")+D._exec("file","Close")
		code += F.authored_wait()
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

static func _pixels(image: Image, frames: Array[Image]) -> bool:
	return image != null and image.get_size() == Vector2i(2,2) and image.get_pixel(0,0) == Color8(96,96,96,255) \
		and frames.size() == 2 and frames[0].get_pixel(0,0) == Color8(96,96,96,255) and frames[1].get_pixel(0,0) == Color8(32,32,32,255)

static func _sprite_pixels(sprite: HOST.HostSprite) -> bool:
	return sprite != null and _pixels(sprite.image,sprite.animation_frames) and sprite.texture != null

static func _projection(player: Variant, sprite: HOST.HostSprite) -> bool:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var rect := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return rect != null and rect.texture == sprite.texture

static func _receipt_document(path: String, role: String, mode: String) -> bool:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not doc is Dictionary or not doc.get("payload") is Dictionary:
		return false
	var payload: Dictionary = doc.payload
	if mode == "released":
		return not payload.has("media_kind")
	var source: Variant = payload.get("attached_resource") if role == "attached" else payload
	if not source is Dictionary or source.get("media_kind") != ("mio" if role == "sound" else "eri"):
		return false
	if role == "attached" and payload.has("media_kind"):
		return false
	if mode == "legacy-explicit":
		source.erase("media_kind")
	elif mode == "strict-missing":
		source["filename" if role == "direct" else "name"] = "missing"
	elif mode == "strict-malformed":
		source["media_kind"] = 17 if role == "direct" else "unknown"
	elif mode == "strict-conflicting" and role == "attached":
		payload["media_kind"] = "eri"
	else:
		return true
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(doc))
	file.close()
	return true

func _exercise(mode: String) -> void:
	var tmp := DirAccess.create_temp("urgal-entis-media-kind")
	if tmp == null or not _fixture(tmp.get_current_dir().path_join("game"),mode):
		_check(false,"Generated independent authored media fixture: "+mode)
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = tmp.get_current_dir().path_join("saves")
	root.add_child(launcher)
	if not launcher.boot_game_dir(tmp.get_current_dir().path_join("game")).ok:
		_check(false,"Ordinary generated media boot: "+mode)
		launcher.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec()+1500
	while Time.get_ticks_msec()<deadline:
		await process_frame
		if vm == null: vm = player.vm as VM
		if vm != null and vm.cooperative_sleep_deadline_usec>0: break
	player.set_process(false)
	if vm == null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Ordinary authored source first wait: "+mode)
		launcher.stop_game()
		launcher.free()
		return
	var names := _names(mode)
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	var direct := vm.data_by_name.get("direct") as HOST.HostSprite
	var picture := vm.data_by_name.get("picture") as HOST.HostResource
	var sound := vm.data_by_name.get("sound") as HOST.HostResource
	var attached := vm.data_by_name.get("attached") as HOST.HostSprite
	var direct_out := vm.data_by_name.get("direct_out") as HOST.HostSprite
	var picture_out := vm.data_by_name.get("picture_out") as HOST.HostResource
	var sound_out := vm.data_by_name.get("sound_out") as HOST.HostResource
	var attached_out := vm.data_by_name.get("attached_out") as HOST.HostSprite
	if receipt == null or direct == null or picture == null or sound == null or attached == null or direct_out == null or picture_out == null or sound_out == null or attached_out == null:
		_check(false,"Actual independent ordinary VM objects: "+mode)
		launcher.stop_game()
		launcher.free()
		return
	_check(int(receipt.get_field("image_loaded"))==0 and int(receipt.get_field("picture_loaded"))==0 and int(receipt.get_field("sound_loaded"))==0 and int(receipt.get_field("attached_loaded"))==0,
		"Actual image, sound and attachment load results: "+mode)
	var stream := sound.audio_stream
	var prior_direct := direct_out.image
	var prior_picture := picture_out.image
	var prior_sound := sound_out.audio_stream
	var prior_attached := attached_out.image
	if mode.begins_with("strict-"):
		_check(prior_direct!=null and prior_picture!=null and prior_attached!=null and prior_sound!=null
			and prior_direct.get_pixel(0,0)==Color8(48,48,48,255) and prior_picture.get_pixel(0,0)==Color8(48,48,48,255)
			and prior_attached.get_pixel(0,0)==Color8(48,48,48,255) and prior_sound.data.size()==768,
			"Actual separate prior live restore targets loaded: "+mode)
	_check(direct.filename==names[0] and picture.name==names[0] and sound.name==names[1] and _sprite_pixels(direct)
		and _pixels(picture.image,picture.image_frames) and _sprite_pixels(attached) and attached.attached_resource==picture and stream!=null and stream.data.size()==1024,
		"Actual authored raw names and distinct media decoded before save: "+mode)
	_check(await _advance(player,vm),"Actual generated media saved: "+mode)
	for object: String in OBJECTS:
		_check(int(receipt.get_field(object+"_saved"))==0,"Actual SaveObject succeeded: "+mode+" "+object)
	for object: String in OBJECTS:
		_check(_receipt_document(player.host.get_save_path(object+".json"),object,mode),"Actual optional saved successful media receipt and control: "+object+" "+mode)
	if mode == "rejected":
		for field: String in ["image_rejected","picture_rejected","sound_rejected"]:
			_check(int(receipt.get_field(field))==1,"Actual failed replacement retains prior media: "+field)
	_check(await _advance(player,vm),"Actual authored LoadObject reached wait: "+mode)
	print("Media restore %s returns [%s,%s,%s,%s] direct=%s image=%s sound=%s attached=%s" % [mode,
		receipt.get_field("direct_restored"),receipt.get_field("picture_restored"),receipt.get_field("sound_restored"),receipt.get_field("attached_restored"),
		direct_out.image!=null,picture_out.image!=null,sound_out.audio_stream!=null,attached_out.image!=null])
	if mode.begins_with("strict-"):
		var all_rejected := mode != "strict-conflicting"
		for object: String in OBJECTS:
			_check(int(receipt.get_field(object+"_restored"))==(1 if all_rejected or object == "attached" else 0),
				"Actual malformed/missing/conflicting typed restore result: "+mode+" "+object)
		if all_rejected:
			_check(direct_out.image==prior_direct and picture_out.image==prior_picture and sound_out.audio_stream==prior_sound
				and direct_out.filename=="old.eri" and picture_out.name=="old.eri" and sound_out.name=="bgm_other.mio",
				"Failed actual typed source restore preserves distinct prior live target owners: "+mode)
		_check(attached_out.image==prior_attached and attached_out.attached_resource==null and attached_out.filename=="old.eri",
			"Failed conflicting/nested attachment restore preserves prior live image: "+mode)
		_check(await _advance(player,vm),"Actual later intact save recovers after typed source refusal: "+mode)
	for object: String in OBJECTS:
		_check(int(receipt.get_field(object+"_restored"))==0,"Actual authored LoadObject returns success: "+mode+" "+object)
	if mode == "released":
		_check(direct_out.image==null and picture_out.image==null and sound_out.audio_stream==null and attached_out.image==null,
			"Released authored sources remain unbound after restoration")
	else:
		_check(direct_out.filename==names[0] and _sprite_pixels(direct_out) and _projection(player,direct_out),"Direct authored raw-name source restored with actual pixels/projection: "+mode)
		_check(picture_out.name==names[0] and _pixels(picture_out.image,picture_out.image_frames) and picture_out.audio_stream==null,
			"Standalone authored image resource restores exact loaded kind and pixels: "+mode)
		_check(sound_out.name==names[1] and sound_out.audio_stream==stream and sound_out.image==null and sound_out.audio_channel=="bgm",
			"Standalone authored audio source restores exact decoded stream and kind: "+mode)
		_check(attached_out.filename==names[0] and _sprite_pixels(attached_out) and _projection(player,attached_out)
			and attached_out.attached_resource!=null and attached_out.attached_resource.image==attached_out.image and attached_out.attached_resource.audio_stream==null,
			"Attached authored image resource restores its own exact role without sound: "+mode)
	_check(vm.last_error.is_empty(),"Ordinary authored media VM completed without script fault: "+mode)
	launcher.stop_game()
	launcher.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		quit(2)
		return
	for mode: String in ["explicit","bare","dotted","misleading","rejected","released","sound-attach","legacy-explicit","strict-malformed","strict-missing","strict-conflicting"]:
		await _exercise(mode)
	if failures==0:
		print("PASS entis_media_source_kind: authored media names, loaded kind and actual ordinary restore")
	quit(1 if failures else 0)
