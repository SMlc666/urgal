extends SceneTree
## Actual generated audio source replacement refusal. Losing a source
## descriptor while its loop is live must not strand its owned transport.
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

static func _play(name: String, field: String) -> PackedByteArray:
	return F.receipt(name,"PlayFrom",D._int(0)+D._int(-1)+D._int(1)+D._int(0)+D._int(0),5,field)

static func _fixture(game: String, mode: String) -> bool:
	# Existing generated codec witness samples, independently sized. No
	# original game audio, melody or external resources.
	var archive := F.pack_noa({"system.inf": '<forms><page id="fixture" width="16" height="16"/></forms>'.to_utf8_buffer(),
		"bgm_old.mio": PROGRAM._tiny_generated_music(256),
		"bgm_new.mio": PROGRAM._tiny_generated_music(384),
		"se_other.mio": PROGRAM._tiny_generated_music(192),
		"bgm_corrupt.mio": PackedByteArray([0,1,2])})
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/audio-source.noa"),archive):
		return false
	var objects := {"a":"Resource","b":"Resource","restored":"Resource","receipt":"Point",
		"window":"Window","file":"File","skin":"ResourceManager"}
	var code := D._enter("main")+D._call("Title",0)+PackedByteArray([9,1])
	var entries := {"main":0,"Title":code.size()}
	code += D._enter("Title")+D._exec("skin","LoadResource",F.string_bytes("audio-source.noa"),1)
	for field in ["load","play","pause","other_load","other_play","reject","playing","save","restore",
			"resume","volume","stop","other_playing","other_stop","new_load","new_play","new_stop"]:
		code += PROGRAM._story_field("receipt",field,D._int(-99))
	if mode != "fresh":
		code += F.receipt("a","LoadSound",F.string_bytes("bgm_old.mio"),1,"load")+_play("a","play")
		if mode == "paused":
			code += F.receipt("a","Pause",PackedByteArray(),0,"pause")
	var other_name := "bgm_old.mio" if mode == "foreign" else "se_other.mio"
	code += F.receipt("b","LoadSound",F.string_bytes(other_name),1,"other_load")+_play("b","other_play")+F.authored_wait()
	var bad_name := "bgm_corrupt.mio" if mode == "corrupt" else "bgm_missing.mio"
	code += F.receipt("a","LoadSound",F.string_bytes(bad_name),1,"reject")
	code += F.receipt("a","IsPlaying",PackedByteArray(),0,"playing")
	code += D._exec("file","Open",F.string_bytes("audio.json")+D._int(5),2)
	code += F.receipt("file","SaveObject",D._data("a"),1,"save")+D._exec("file","Close")
	code += D._exec("file","Open",F.string_bytes("audio.json")+D._int(0),2)
	code += F.receipt("file","LoadObject",D._data("restored"),1,"restore")+D._exec("file","Close")+F.authored_wait()
	if mode == "paused":
		code += F.receipt("a","Restart",PackedByteArray(),0,"resume")
	if mode not in ["foreign","fresh"]:
		code += F.receipt("a","SetVolume",PROGRAM._csx_real(0.5)+PROGRAM._csx_real(0.5),2,"volume")
	code += F.receipt("a","Stop",PackedByteArray(),0,"stop")
	code += F.receipt("b","IsPlaying",PackedByteArray(),0,"other_playing")+F.authored_wait()
	code += F.receipt("b","Stop",PackedByteArray(),0,"other_stop")
	code += F.receipt("a","LoadSound",F.string_bytes("bgm_new.mio"),1,"new_load")+_play("a","new_play")+F.authored_wait()
	code += F.receipt("a","Stop",PackedByteArray(),0,"new_stop")+F.authored_wait()+PackedByteArray([9,1])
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

func _exercise(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-sound-source")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game"),mode):
		_check(false,"Generate actual audio source fixture: "+mode)
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	root.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false,"Ordinary generated audio source boot: "+mode)
		launcher.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec()+1500
	while Time.get_ticks_msec()<deadline:
		await process_frame
		if vm == null:
			vm = player.vm as VM
		if vm != null and vm.cooperative_sleep_deadline_usec>0:
			break
	player.set_process(false)
	if vm == null or vm.cooperative_sleep_deadline_usec<=0:
		_check(false,"Actual authored audio first wait: "+mode)
		launcher.stop_game()
		launcher.free()
		return
	var a := vm.data_by_name.get("a") as HOST.HostResource
	var b := vm.data_by_name.get("b") as HOST.HostResource
	var restored := vm.data_by_name.get("restored") as HOST.HostResource
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	var host: HOST = player.host
	if a == null or b == null or restored == null or receipt == null or host.bgm_player == null or host.se_player == null:
		_check(false,"Actual ordinary audio resources and players present: "+mode)
		launcher.stop_game()
		launcher.free()
		return
	var owns := mode not in ["foreign","fresh"]
	var active := owns and mode != "paused"
	var own_audio := a.audio_stream
	var own_name := a.name
	var own_channel := a.audio_channel
	var bgm_stream := host.bgm_player.stream
	var other_stream := b.audio_stream
	var old_position := a.current_position
	_check(int(receipt.get_field("other_load")) == 0 and int(receipt.get_field("other_play")) == 0 and b.is_playback_active(),
		"Actual independent/same-name replacement resource owns its transport: "+mode)
	if mode != "fresh":
		_check(int(receipt.get_field("load")) == 0 and int(receipt.get_field("play")) == 0 and a.audio_stream != null and a.audio_channel == "bgm",
			"Actual previous generated sound loaded and played: "+mode)
	_check(a.is_playback_active() == active and (mode != "paused" or (int(receipt.get_field("pause")) == 0 and host.bgm_player.stream_paused)),
		"Previous playing/paused/unowned state before rejection: "+mode)
	_check(await _advance(player,vm),"Actual failed LoadSound + save/restore reaches wait: "+mode)
	print("Generated sound refusal %s code=%s name=%s old_name=%s stream_same=%s playing=%s restored=%s" % [
		mode,receipt.get_field("reject"),a.name,own_name,a.audio_stream==own_audio,receipt.get_field("playing"),receipt.get_field("restore")])
	_check(int(receipt.get_field("reject")) == 1 and a.name == own_name and a.audio_stream == own_audio and a.audio_channel == own_channel
		and a.current_position == old_position and a.is_playback_active() == active and int(receipt.get_field("playing")) == (-1 if active else 0),
		"Rejected ordinary sound load preserves exact prior source and transport ownership: "+mode)
	_check(host.bgm_player.stream == bgm_stream and b.audio_stream == other_stream and b.is_playback_active(),
		"Failed source load leaves actual previous/other device playback untouched: "+mode)
	_check(int(receipt.get_field("save")) == 0 and int(receipt.get_field("restore")) == 0
		and restored.name == own_name and restored.audio_stream == own_audio and not restored.is_playback_active(),
		"Actual saved source restores its previously committed sound, without taking live lane: "+mode)
	_check(await _advance(player,vm),"Actual resume/volume/Stop after rejected source: "+mode)
	if mode == "paused":
		_check(int(receipt.get_field("resume")) == 0,"Actual paused previous sound restarts: "+mode)
	if owns:
		_check(int(receipt.get_field("volume")) == 0 and int(receipt.get_field("stop")) == 0
			and not host.bgm_player.playing and not a.is_playback_active(),"Actual old owner can change gain and stop transport after rejection: "+mode)
	else:
		_check(int(receipt.get_field("stop")) == 1 and not a.is_playback_active(),"Stale/unloaded owner cannot stop a different resource: "+mode)
	_check(int(receipt.get_field("other_playing")) == -1 and b.is_playback_active(),
		"Previous stopped/rejected owner cannot affect independent or replacement lane: "+mode)
	_check(await _advance(player,vm),"Actual later successful new source load/play: "+mode)
	_check(int(receipt.get_field("other_stop")) == 0 and int(receipt.get_field("new_load")) == 0
		and int(receipt.get_field("new_play")) == 0 and a.name == "bgm_new.mio" and a.audio_stream != null
		and a.audio_stream != own_audio and a.is_playback_active() and not b.is_playback_active(),
		"Valid later source reacquires the actual playback lane: "+mode)
	_check(await _advance(player,vm),"Actual later new Stop: "+mode)
	_check(int(receipt.get_field("new_stop")) == 0 and not host.bgm_player.playing and vm.last_error.is_empty(),
		"Later valid owned transport stops normally: "+mode)
	launcher.stop_game()
	launcher.free()

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual generated audio source fixture requires codec")
		quit(2)
		return
	for mode: String in ["missing","corrupt","paused","foreign","fresh"]:
		await _exercise(mode)
	if failures == 0:
		print("PASS entis_sound_source_replace: actual rejected decode, saved source, owned playback and later valid sound")
	quit(1 if failures else 0)
