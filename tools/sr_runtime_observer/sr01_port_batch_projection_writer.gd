extends RefCounted

## Candidate writer for one explicitly adopted private port stream. No launcher,
## signal registration, environment handling or input. Call after a verified
## producer handoff; the Python receiver independently proves visible X pixels.
const Plan := preload("res://tools/sr_runtime_observer/sr01_ordinary_wait_batch.gd")
const Inventory := preload("res://tools/sr_runtime_observer/sr01_checkpoint_inventory.gd")
const ArchivePin := preload("res://tools/sr_runtime_observer/inventory_sr01_checkpoints.gd")
const IMAGE_HASH := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const SCRIPT_CRC := 0x306b85e3
const SEED_REMAINDER := 14750 # Static pinned prefix audit; see SR01_CHECKPOINT_INVENTORY.md.
const EDGE_COUNT := 5
const TARGET := Vector2i(370,270)
const FILE := "letter-state"
const TEMP := "letter-state.batch-next"
const MAX_SEQ := 9999999999
const HEARTBEAT_MS := 40
const PRIVATE_FILE := 384 # 0600
const PRIVATE_DIR := 448 # 0700

var _attempted := false
var _live := false
var _receiver: KogadoHyMainPlayer
var _vm: SR01ScriptVM
var _window: Window
var _scope: DirAccess
var _directory := ""
var _game := ""
var _permit: Callable
var _nonce := ""
var _sequence := 0
var _last_raw := ""
var _last_token := ""
var _last_write_ms := 0
var _waits := PackedInt32Array()
var _remainder := PackedInt32Array()
var _ordinal := 0


static func _canonical_nonce(value: String) -> bool:
	if value.length() != 32:
		return false
	for digit in value:
		if not "0123456789abcdef".contains(digit):
			return false
	return true


static func _resolve_plan(game: String) -> Dictionary:
	# Same bounded desktop archive and strict A01 resolution as the offline
	# inventory. A matched independent decoded image pins the byte stream too.
	if not game.begins_with("/") or game != game.simplify_path():
		return {}
	var path := game.path_join("Script.pak")
	var handle := FileAccess.open(path,FileAccess.READ)
	if handle == null:
		return {}
	var size := handle.get_length()
	handle.close()
	if size <= 0 or size > 8 * 1024 * 1024 or FileAccess.get_sha256(path) != ArchivePin.PIN:
		return {}
	var archive := HyPackVFSProvider.new()
	if not archive.open(path) or archive.get_entry_count() != 186:
		return {}
	var raw := archive.read_entry_bounded("Scene",16 * 1024)
	var table := HySceneTable.new()
	if raw.size() < 8 or raw.decode_u32(0) != raw.size()-8 or raw.decode_u32(4)*32 != raw.size()-8 \
			or not table.parse_bytes(raw) or table.entries_ordered.size() != raw.decode_u32(4) \
			or table.size() != table.entries_ordered.size():
		return {}
	for i in range(table.size()):
		if raw.decode_u16(8+i*32) != 32:
			return {}
	var row := table.resolve("a01")
	if row.is_empty() or row.get("script_id") != 1:
		return {}
	var decoded := Inventory.decode(archive.read_entry_bounded("scr0001",Inventory.MAX_IMAGE),1)
	if decoded == null or decoded.authored_image_sha.hex_encode() != IMAGE_HASH \
			or FileAccess.get_sha256(path) != ArchivePin.PIN:
		return {}
	var plan := Plan.pinned_a01_plan(decoded,true)
	return plan if FileAccess.get_sha256(path) == ArchivePin.PIN else {}


func _admit(plan: Dictionary) -> bool:
	# Only source-derived adjacent waits, with an exact separate actor-bank
	# frontier. No seed count, target PC, reveal budget or text from the caller.
	var edges: Variant = plan.get("edges")
	var frontier: Variant = plan.get("frontier")
	if plan.get("provenance") != "PINNED_SR01_A01" \
			or plan.get("evidence") != "AUTHORED_ORDINARY_WINDOW_PLAN_ONLY" \
			or plan.get("coverage") != "UNKNOWN" or plan.get("coverage_credit") != "NONE" \
			or plan.get("last_wait_click") != "NOT_AUTHORIZED" \
			or plan.get("seed_wait_pc") != Plan.A01_SEED_WAIT \
			or not edges is Array or edges.size() != EDGE_COUNT \
			or not frontier is Dictionary or frontier.size() != 4 \
			or frontier.get("status") != "unresolved" \
			or frontier.get("reason") != "separate_owned_operation" or frontier.get("scope") != "actor_bank":
		return false
	var waits := PackedInt32Array([Plan.A01_SEED_WAIT])
	var times := PackedInt32Array([SEED_REMAINDER])
	for edge in edges:
		if not edge is Dictionary or edge.get("from_wait_pc") != waits[-1] or edge.get("reached") != "UNKNOWN":
			return false
		var target: Variant = edge.get("next_wait_pc")
		var duration: Variant = edge.get("authored_calendar_ms")
		if not target is int or not duration is int or duration < 0 \
				or edge.get("wait_opcode_pc") != target-2 or target-waits[-1] not in [12,22] \
				or duration + times[-1] >= HyScriptCalendar.MINUTE_MS:
			return false
		waits.append(target)
		times.append(times[-1] + duration)
	if plan.get("last_wait_pc") != waits[-1] or frontier.get("pc") != waits[-1]:
		return false
	_waits = waits
	_remainder = times
	return true


func adopt(receiver: KogadoHyMainPlayer, window: Window, scope: DirAccess, nonce: String,
		prior_sequence: int, drained_and_exclusive: Callable) -> bool:
	## This explicit callback is a trust root requiring the old producer
	## is already drained and will never write again, and that this exact
	## receiver owns the plan-aware stream for this private directory.
	if _attempted:
		return false
	_attempted = true
	if not is_instance_valid(receiver) or not is_instance_valid(window) or scope == null \
			or not receiver.is_inside_tree() or receiver.get_window() != window \
			or not _canonical_nonce(nonce) or prior_sequence < 1 or prior_sequence >= MAX_SEQ \
			or not drained_and_exclusive.is_valid():
		return false
	_receiver = receiver
	_window = window
	_vm = receiver.engine.vm
	_scope = scope
	_directory = scope.get_current_dir()
	_game = receiver.engine.game_dir
	_nonce = nonce
	_sequence = prior_sequence
	_permit = drained_and_exclusive
	if not _owner() or _vm.pc != Plan.A01_SEED_WAIT or _vm.calendar_remainder_ms != SEED_REMAINDER \
			or not _settled() or not _admit(_resolve_plan(_game)) or not _may_publish():
		return false
	_last_token = "actor wait %d" % Plan.A01_SEED_WAIT
	_last_raw = "%s %d %s" % [_nonce,_sequence,_last_token]
	if _read_current() != _last_raw:
		return false
	# Hash/plan loading was offline; reconfirm the actual owner and wait at
	# the final boundary. Node, Window and VM identities are not passed as text.
	_live = _owner() and _vm.pc == _waits[0] and _vm.calendar_remainder_ms == _remainder[0] \
		and _settled() and _may_publish()
	return _live


func _owner() -> bool:
	if not is_instance_valid(_receiver) or not is_instance_valid(_window) or _vm == null \
			or not _receiver.is_inside_tree() or _receiver.get_window() != _window \
			or _receiver.engine.vm != _vm or _receiver.engine.game_dir != _game \
			or _receiver.app_state != _receiver.AppState.AVG or _receiver.avg_menu_open \
			or _receiver._page_wipe.active() or _receiver.manual_mes_owns_input() \
			or _receiver.avg_auto_mode or _receiver.avg_skip_mode or _receiver._forms.ctrl_skip_held() \
			or _receiver.config_state.fps_mode != 0 or _receiver.config_state.text_speed != 100 \
			or _receiver.config_state.effect_mode != 0 or _vm.script_id != 1 \
			or _vm.script_checksum != SCRIPT_CRC or _vm.current_scene_alias.to_lower() != "a01" \
			or _vm.authored_image_sha.hex_encode() != IMAGE_HASH or _vm.halted or _vm.novel_mode \
			or _vm.waiting_stage or _vm.waiting_media != _vm.Media.NONE or _vm.waiting_map \
			or _vm.waiting_choice or _vm.waiting_rhythm or _vm.active_bg != 1260 or _vm.place_id != 2 \
			or _vm.text_speed != 200 or _vm.active_chars != [-1,90,-1] or _vm.active_env_id >= 0 \
			or _vm.date_month != 11 or _vm.date_day != 27 or _vm.time_hour != 18 or _vm.time_minute != 6:
		return false
	var stage := _receiver._last_committed_stage_state
	return stage.get("bg_id") == 1260 and stage.get("stage_asset") == 265 \
		and stage.get("chars") == [-1,90,-1] and stage.get("masked_window_rain") == true \
		and not _receiver.surface_renderer.is_transition_active() \
		and not _receiver.surface_renderer.stage_actors.motion_active()


func _settled() -> bool:
	if not _vm.waiting_click or _vm.pause_phase != _vm.Pause.NONE or _vm.revealing_text \
			or not _vm.message_visible or _vm.visibility_yield or _vm.message_buffer.is_empty() \
			or _receiver.avg_visible_chars != _vm.message_buffer.length() \
			or _vm.pc < 2 or _vm.pc > _vm.code.size() or _vm.code.decode_u16(_vm.pc-2) != 0x49:
		return false
	var renderer := _receiver.surface_renderer
	var panels := renderer._avg_panels()
	var tree := panels.tree
	var body := renderer._resolve_char_surface(90)
	return panels.authored and tree.visible("MesWin") and tree.visible("MesWait") \
		and not tree.visible("NovelWin") and not tree.visible("NovelWait") \
		and tree.rect("MesWin") == Rect2i(50,322,545,124) and tree.rect("MesWait") == Rect2i(612,452,20,20) \
		and tree.visible("TimeWin") and tree.rect("TimeWin") == Rect2i(559,0,81,26) \
		and tree.rect("TimeSep") == Rect2i(594,2,11,21) \
		and body != null and body.get_width() == 320 and body.get_height() == 480 \
		and renderer.StageActors.origin_for(1,Vector2i(320,480),480) == Vector2i(160,0) \
		and renderer.hit_test_avg(TARGET,_receiver.build_avg_render_state()).get("type") == "advance"


func _may_publish() -> bool:
	# The caller is responsible for the trusted, exclusive directory
	# lifetime. Path checks only reject common replacement errors; they
	# don't create a lock or authenticate ownership against a malicious peer.
	return _permit.is_valid() and _permit.call(_receiver,_window,_scope,_waits.duplicate()) == true \
		and _scope.get_current_dir() == _directory and _directory.begins_with("/") \
		and _directory == _directory.simplify_path() and _directory != "/" \
		and FileAccess.get_unix_permissions(_directory) == PRIVATE_DIR


func _read_current() -> String:
	if _scope.is_link(FILE) or _scope.dir_exists(FILE) or not _scope.file_exists(FILE):
		return ""
	var path := _directory.path_join(FILE)
	if FileAccess.get_unix_permissions(path) != PRIVATE_FILE:
		return ""
	var file := FileAccess.open(path,FileAccess.READ)
	if file == null or file.get_length() < 1 or file.get_length() > 80:
		return ""
	var raw := file.get_buffer(file.get_length()).get_string_from_ascii()
	file.close()
	return raw


func _replace(token: String) -> bool:
	if not _may_publish() or _read_current() != _last_raw:
		return false
	var now := Time.get_ticks_msec()
	if token == _last_token and (token == "other" or now-_last_write_ms < HEARTBEAT_MS):
		return true
	if _sequence >= MAX_SEQ or _scope.is_link(TEMP) or _scope.file_exists(TEMP) or _scope.dir_exists(TEMP):
		return false
	var line := "%s %d %s" % [_nonce,_sequence+1,token]
	var path := _directory.path_join(TEMP)
	var out := FileAccess.open(path,FileAccess.WRITE)
	if out == null:
		return false
	var stored := out.store_string(line)
	out.flush()
	var status := out.get_error()
	out.close()
	if not stored or status != OK or FileAccess.set_unix_permissions(path,PRIVATE_FILE) != OK \
			or not _may_publish() or _read_current() != _last_raw or _scope.rename(TEMP,FILE) != OK:
		_scope.remove(TEMP)
		return false
	_sequence += 1
	_last_raw = line
	_last_token = token
	_last_write_ms = now
	return true


func _stop() -> String:
	_live = false
	# Invalidate immediately only if the retained exclusive lease still
	# permits us to touch the exact last packet. Otherwise touch nothing.
	_replace("other")
	return ""


func observe(receiver: KogadoHyMainPlayer,window: Window) -> String:
	if not _live:
		return ""
	if receiver != _receiver or window != _window or not _owner() or not _may_publish():
		return _stop()
	var pc := _vm.pc
	if pc < _waits[_ordinal] or pc > _waits[mini(_ordinal+1,EDGE_COUNT)]:
		return _stop()
	var token := "other"
	if _settled():
		var index := _waits.find(pc)
		if index < _ordinal or index > _ordinal+1 or _vm.calendar_remainder_ms != _remainder[index]:
			return _stop()
		_ordinal = index
		token = "actor wait %d" % pc if index == 0 else "actor batch wait %d" % pc
	if not _replace(token):
		_live = false
		return ""
	return token


func close() -> void:
	if _live:
		_stop()
