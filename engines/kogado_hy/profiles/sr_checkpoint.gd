extends RefCounted

## SR slot capture and isolated VM preflight. This object belongs to one
## picker scan or one commit attempt; never retain it across remount/load.
## It does not run script, bind live input or audio, or publish presentation.

# Godot-specific presentation state must never be written to unknown SR10 offsets.
# Bind it to the exact compressed slot; a replaced original save ignores stale data.
const RESUME_FIELDS := [
	"waiting_click", "waiting_choice", "active_choices", "wait_timer_ms",
	"novel_mode", "speaker", "message_buffer", "pending_voice_id", "dialogue_log",
	"str_vars", "place_id", "map_enabled", "bgm_volume_pct", "rain_level",
]


var _vfs: UrgalVFS
var _codec: Object
var _saves: UrgalSaveSandbox
var _map_pin_available: Callable
var _images := {}
var _checked := {}


func _init(vfs: UrgalVFS, codec: Object, saves: UrgalSaveSandbox, map_pin_available: Callable) -> void:
	_vfs = vfs
	_codec = codec
	_saves = saves
	_map_pin_available = map_pin_available


# The host has already checked live dispatch/gesture eligibility. Capture
# does not mutate that VM or publish any file.
static func capture(vm: SR01ScriptVM, codec: Object, selected: int, visible_chars: float,
		place_tick: int, map_view: Dictionary) -> PackedByteArray:
	# Only cells reachable by a later named return participate in the slot.
	var dormant := PackedInt32Array()
	var high_water := vm.stack.size()
	for depth in vm._named_callers:
		var frame := vm.call_frames[depth - 1]
		high_water = maxi(high_water, frame[4])
	for i in range(vm.stack.size(), high_water):
		if not vm._popped_cells.has(i):
			return PackedByteArray()
		dormant.append(vm._popped_cells[i])
	var flags_dict := {}
	var numeric_flags := {}
	for fi in range(vm.flags.size()):
		if vm.flags[fi] != 0:
			flags_dict[fi] = vm.flags[fi]
			if vm.flags[fi] != 1:
				numeric_flags[fi] = vm.flags[fi]
	var extra := {
		"script_checksum": vm.script_checksum, "scene_alias": vm.current_scene_alias,
		"bg_id": vm.active_bg, "chars": vm.active_chars,
		"pending_bg": vm.pending_bg, "pending_chars": vm.pending_chars,
		"char_shift": vm._char_shift_mode, "rain_active": vm.rain_active,
		"screen_fx1": vm.screen_fx1, "screen_fx2": vm.screen_fx2,
		"ret_reg": vm.ret_reg, "stack": vm.stack, "stack_base": vm.stack_base,
		"frames": vm.call_frames, "dormant": dormant, "vars": vm.vars,
		"line_idx": vm.dialogue_offset + vm.dialogue_log.size(),
		"message_visible": vm.message_visible, "novel_mode": vm.novel_mode,
		"place_id": vm.place_id, "place_label_id": vm.place_label_id, "dispatch_override": vm.dispatch_override,
		"calendar_remainder_ms": vm.calendar_remainder_ms, "calendar_limit": vm.calendar_limit,
	}
	if vm.waiting_map:
		extra.map_enabled = vm.map_enabled
	for key in HySaveFormat.CHANNEL_FIELDS:
		extra[key] = vm.get(key)
	for key in HySaveFormat.CHANNEL_PAIRS:
		extra[key] = vm.get(key)
	var packed := HySaveFormat.build_slot(codec, vm.date_month, vm.date_day, vm.time_hour, vm.time_minute, vm.rain_intensity, vm.script_id, vm.pc, flags_dict, extra)
	if packed.is_empty():
		return PackedByteArray()
	var state := {
		"version": 1, "digest": HySaveFormat.slot_digest(packed), "selected": selected,
		"visible": visible_chars, "numeric_flags": numeric_flags,
		"visibility_yield": vm.visibility_yield, "place_tick": place_tick,
		"revealing_text": vm.revealing_text,
		"extra_vars": vm.vars.slice(64),
		"unset_bg": vm.active_bg == -1, "unset_pending_bg": vm.pending_bg == -1,
	}
	for key in RESUME_FIELDS:
		state[key] = vm.get(key)
	if not vm.native_history.is_empty():
		state.native_history = vm.native_history
	if not vm.session_history.is_empty():
		state.session_history = vm.session_history
	if vm.dialogue_offset:
		state.dialogue_offset = vm.dialogue_offset
	if vm.waiting_map:
		state.version = 2
		state.kind = HySaveFormat.ResumeKind.MAP
		state.hover = map_view.hover
		state.preview_tag = map_view.preview_tag
		state.preview_x = map_view.preview_x
		state.preview_visible = map_view.preview_visible
		state.tick = map_view.tick
		if not _valid_map_companion(state, vm):
			return PackedByteArray()
	return HySaveFormat.pack_checkpoint(packed, var_to_bytes(state))


static func slot_name(slot_idx: int) -> String:
	return "SR%02d.sav" % slot_idx


static func companion_name(fname: String, raw: PackedByteArray) -> String:
	return _companion_digest_name(fname, HySaveFormat.slot_digest(raw).hex_encode())


static func _companion_digest_name(fname: String, digest: String) -> String:
	return fname + "." + digest + ".urgal"


static func valid_resume_pc(image: Dictionary, target: int) -> bool:
	var code: PackedByteArray = image.code
	for fn in image.functions:
		var pos := int(fn.entry_pc)
		var end := mini(pos + int(fn.code_len), code.size())
		if target < pos or target >= end:
			continue
		while pos + 2 <= end:
			var width := 6 if code.decode_u16(pos) in SR01ScriptVM.IMM32_OPCODES else 2
			if pos + width > end:
				return false
			if pos == target:
				return true
			pos += width
	return false


# V2 augments a native map. Never persist a pointer-down across restart.
static func _valid_map_companion(data: Dictionary, vm: SR01ScriptVM) -> bool:
	if not vm.call_frames.is_empty() or not data.get("kind") is int or data.kind != HySaveFormat.ResumeKind.MAP \
			or data.map_enabled != vm.map_enabled or data.place_id != vm.place_id or data.novel_mode != vm.novel_mode:
		return false
	if not data.get("version") is int or not data.get("place_tick") is int or not is_finite(data.visible) \
			or data.bgm_volume_pct != vm.bgm_volume_pct:
		return false
	for key in ["unset_bg", "unset_pending_bg", "visibility_yield", "revealing_text"]:
		if not data.get(key) is bool:
			return false
	if (data.unset_bg and vm.active_bg not in [-1, -3]) or (data.unset_pending_bg and vm.pending_bg not in [-1, -3]):
		return false
	for k in data.str_vars:
		if not k is int or not data.str_vars[k] is String:
			return false
	for k in data.numeric_flags:
		if vm.flags[k] == 0 or data.numeric_flags[k] == 0:
			return false
	if data.waiting_click or data.waiting_choice or not data.active_choices.is_empty() or data.wait_timer_ms != 0 \
			or data.revealing_text or data.visibility_yield:
		return false
	if not data.get("preview_visible") is bool or not data.get("preview_x") is int \
			or not data.get("tick") is float or not is_finite(data.tick) or data.tick < -0.000001 or data.tick >= 1.0:
		return false
	for tag in [data.get("hover"), data.get("preview_tag")]:
		if not tag is int or tag < -1 or tag >= SR01ScriptVM.MAP_TAG_COUNT:
			return false
		if tag >= 0 and not (vm.effective_map_mask() & (1 << tag)):
			return false
	if data.preview_visible and data.preview_tag < 0:
		return false
	return data.preview_x >= -HyOriginalLayout.MAP_TN_SIZE.x and data.preview_x <= 640


static func _decode_resume_state(encoded: PackedByteArray, raw: PackedByteArray, vm: SR01ScriptVM, version: int) -> Dictionary:
	if encoded.is_empty() or encoded.size() > HySaveFormat.MAX_STATE_SIZE:
		return {}
	var data: Variant = bytes_to_var(encoded)
	if not data is Dictionary or not data.get("digest") is PackedByteArray \
			or not data.get("version") is int or data.version != version or data.digest != HySaveFormat.slot_digest(raw):
		return {}
	for key in RESUME_FIELDS:
		if typeof(data.get(key)) != typeof(vm.get(key)):
			return {}
	if not data.get("numeric_flags") is Dictionary or not data.get("extra_vars") is PackedInt32Array:
		return {}
	if data.extra_vars.size() != vm.vars.size() - 64 or data.map_enabled.size() != vm.map_enabled.size():
		return {}
	if not data.get("selected") is int or not data.get("visible") is float or not is_finite(data.visible):
		return {}
	for k in data.numeric_flags:
		if not k is int or k < 0 or k >= vm.flags.size() or not data.numeric_flags[k] is int:
			return {}
	if data.has("native_history"):
		if not data.native_history is PackedStringArray or data.native_history.size() > HySaveFormat.HISTORY_ROWS:
			return {}
		# A single-byte CP932 character can expand to three UTF-8 bytes.
		for row in data.native_history:
			if row.length() > HySaveFormat.ROW_BYTES - 1 or row.to_utf8_buffer().size() > 3 * (HySaveFormat.ROW_BYTES - 1):
				return {}
	if data.has("session_history") and (not data.session_history is PackedStringArray \
			or data.session_history.size() > HySaveFormat.HISTORY_ROWS):
		return {}
	if data.has("dialogue_offset") and (not data.dialogue_offset is int \
			or data.dialogue_offset < 0 or data.dialogue_offset > 0x7fffffff - data.dialogue_log.size()):
		return {}
	for line in data.dialogue_log:
		if not line is Dictionary:
			return {}
	for enabled in data.map_enabled:
		if not enabled is bool:
			return {}
	return data


func _slot_image(sid: int) -> Dictionary:
	if sid <= 0 or sid > 9999:
		return {}
	if not _images.has(sid):
		var path := "Script/scr%04d" % sid
		var image := SR01ScriptVM.parse_script_image(_vfs.read_bytes(path)) if _vfs.exists(path) else {}
		_images[sid] = image if not image.is_empty() and image.id == sid else {}
	return _images[sid]


func _stage_callers(vm: SR01ScriptVM, parsed: Dictionary) -> bool:
	# 00424498 checks every script header, not just the innermost image.
	# Walk outward: CALL_REL cannot have changed the current image.
	var child_id := vm.script_id
	for i in range(parsed.frames.size() - 1, -1, -1):
		var frame: PackedInt32Array = parsed.frames[i]
		var sid := frame[0]
		var caller := _slot_image(sid)
		if caller.is_empty():
			return false
		var ret := frame[2]
		if (frame[1] & 0xffffffff) != caller.checksum or not valid_resume_pc(caller, ret):
			return false
		# Check instruction boundaries too: a CALL_REL immediate can end in 07 00.
		if ret >= 2 and caller.code.decode_u16(ret - 2) == 7 and valid_resume_pc(caller, ret - 2):
			if frame[4] <= frame[3]:
				return false
			vm._named_callers[i + 1] = caller
		elif child_id != sid or ret < 6 or caller.code.decode_u16(ret - 6) != 6 or not valid_resume_pc(caller, ret - 6):
			return false
		child_id = sid
	for frame: PackedInt32Array in parsed.frames:
		vm.call_frames.append(frame)
		vm.call_stack.append(frame[2])
	if vm.has_named_call():
		for i in range(parsed.dormant.size()):
			vm._popped_cells[parsed.stack.size() + i] = parsed.dormant[i]
	return true


# The picker and commit path use the exact same preflight. The list retains
# only UI metadata, never 100 VMs, dialogue histories or private save payloads.
func prepare(slot_idx: int, meta: Dictionary) -> Dictionary:
	meta.merge({"exists": false, "loadable": false, "reason": ""}, true)
	var fname := slot_name(slot_idx)
	if not _saves.has_file(fname):
		return {}
	meta.reason = "Bad file"
	var raw := _saves.read_bytes(fname, HySaveFormat.MAX_CHECKPOINT_SIZE)
	meta.fingerprint = HySaveFormat.slot_digest(raw).hex_encode() if not raw.is_empty() else ""
	var encoded := PackedByteArray()
	var bare := false
	var native := raw.slice(0, 4) == HySaveFormat.SAVE_MAGIC.to_ascii_buffer()
	if native:
		var companion := _companion_digest_name(fname, meta.fingerprint)
		bare = not _saves.has_file(companion)
		if not bare:
			encoded = _saves.read_bytes(companion, HySaveFormat.MAX_STATE_SIZE)
			meta.fingerprint += ":"
			if not encoded.is_empty():
				meta.fingerprint += HySaveFormat.slot_digest(encoded).hex_encode()
	# Duplicate copies may have different legacy companions. Reuse only a
	# byte-identical decision within this scan. Commit always has a fresh cache.
	if _checked.has(meta.fingerprint):
		meta.merge(_checked[meta.fingerprint], true)
		return {}
	_checked[meta.fingerprint] = meta
	if not native:
		var checkpoint := HySaveFormat.unpack_checkpoint(raw)
		if checkpoint.is_empty():
			return {}
		raw = checkpoint.native_slot
		encoded = checkpoint.state
	var parsed := HySaveFormat.parse_slot(_codec, raw, bare)
	if not bool(parsed.get("ok", false)):
		return {}
	meta.exists = true
	for key in ["month", "day", "hour", "minute", "script_id", "pc", "resume_kind"]:
		meta[key] = parsed[key]
	meta.reason = "Bad state"
	if parsed.halted:
		return {}
	# 435684: selection and map waits each owe the caller one answer.
	var native_choice: bool = parsed.resume_kind == HySaveFormat.ResumeKind.CHOICE
	var native_map: bool = parsed.resume_kind == HySaveFormat.ResumeKind.MAP
	if native_choice or native_map:
		if not parsed.pending_result or parsed.stack.size() >= HySaveFormat.STACK_LIMIT:
			return {}
	elif parsed.resume_kind != HySaveFormat.ResumeKind.CLICK:
		meta.reason = "Type %d N/A" % parsed.resume_kind
		return {}
	elif parsed.pending_result:
		return {}
	var sid := int(parsed.script_id)
	meta.reason = "Script N/A"
	var source := _slot_image(sid)
	if source.is_empty() or source.checksum != parsed.script_checksum:
		return {}
	meta.reason = "Bad state"
	if not valid_resume_pc(source, parsed.pc):
		return {}
	if native_choice or native_map:
		var site := int(parsed.pc) - 2
		var expected := 0x80 if native_map else 0x78
		if not valid_resume_pc(source, site) or source.code.decode_u16(site) != expected:
			return {}
	# Only an admissible resume image needs an isolated execution VM.
	# No start_new_game, signals, input, audio or VM steps.
	var vm := SR01ScriptVM.new()
	vm._use_image(source)
	vm.reset_execution()
	vm.script_source = _vfs
	if not _stage_callers(vm, parsed):
		return {}
	vm.pc = parsed.pc
	vm.message_visible = parsed.message_visible
	vm.place_id = parsed.place_id
	vm.place_label_id = parsed.place_label_id
	vm.dispatch_override = parsed.dispatch_override
	vm.novel_mode = parsed.novel_mode
	for key in parsed.channels:
		vm.set(key, parsed.channels[key])
	vm.stack.assign(parsed.stack)
	vm.stack_base = parsed.stack_base
	vm.ret_reg = parsed.ret_reg
	vm.current_scene_alias = parsed.scene_alias
	vm.date_month = parsed.month
	vm.date_day = parsed.day
	vm.time_hour = parsed.hour
	vm.time_minute = parsed.minute
	vm.calendar_remainder_ms = parsed.calendar_remainder_ms
	vm.calendar_limit = parsed.calendar_limit
	vm.rain_intensity = parsed.rain
	vm.rain_level = clampi(int(vm.rain_intensity / 50), 0, 4)
	vm.rain_active = parsed.rain_active
	vm.screen_fx1 = parsed.screen_fx1
	vm.screen_fx2 = parsed.screen_fx2
	vm.active_bg = HySaveFormat.runtime_background(parsed.bg_id)
	vm.pending_bg = HySaveFormat.runtime_background(parsed.pending_bg)
	vm.active_chars.assign(parsed.chars)
	vm.pending_chars.assign(parsed.pending_chars)
	vm._char_shift_mode = parsed.char_shift
	for k in parsed.nonzero_flags:
		vm.flags[k] = 1
	for i in range(64):
		vm.vars[i] = parsed.vars[i]
	var state := {} if bare else _decode_resume_state(encoded, raw, vm, 2 if native_map else 1)
	if bare:
		vm.message_buffer = parsed.native_text.message
		vm.native_history = parsed.native_text.history
	elif state.is_empty():
		# Never downgrade invalid embedded or legacy resume data to a bare click.
		return {}
	elif state.has("native_history"):
		vm.native_history = state.native_history
	# Native stack words suffice for RET, but not Urgal's pending click/wait.
	# Do not treat foreign or incomplete named checkpoints as resumable.
	if vm.has_named_call() and state.is_empty():
		return {}
	if native_choice and not state.is_empty():
		return {}
	if native_map:
		# Avoid replacing a live session with an unusable mouse-only panel.
		if not bool(_map_pin_available.call()):
			meta.reason = "No map"
			return {}
		vm.map_enabled.assign(parsed.map_enabled)
		vm.waiting_map = true
		# Only a bare SR10 is a foreign save. Require coherent MAP state otherwise.
		if not bare and not _valid_map_companion(state, vm):
			return {}
	elif native_choice:
		# 432F5C(1) resets selection to zero, without replaying the opcode.
		vm.waiting_choice = true
		vm.active_choices = parsed.choices
	elif state.is_empty():
		vm.waiting_click = true # native kind 1 enters AVG dispatcher state 3
	if not state.is_empty():
		vm.visibility_yield = state.get("visibility_yield", false) == true
		vm.revealing_text = state.get("revealing_text", false) == true
		if state.get("unset_bg", false) == true:
			vm.active_bg = -1
		if state.get("unset_pending_bg", false) == true:
			vm.pending_bg = -1
		for key in RESUME_FIELDS:
			if key == "dialogue_log":
				vm.dialogue_log.assign(state[key])
			elif key == "map_enabled":
				vm.map_enabled.assign(state[key])
			else:
				vm.set(key, state[key])
		vm.session_history = state.get("session_history", PackedStringArray())
		vm.dialogue_offset = state.get("dialogue_offset", 0)
		vm.trim_backlog() # migrate earlier checkpoints with unbounded combined history
		for k in state.numeric_flags:
			vm.flags[k] = state.numeric_flags[k]
		for i in range(state.extra_vars.size()):
			vm.vars[64 + i] = state.extra_vars[i]

	meta.loadable = true
	meta.reason = ""
	return {"vm": vm, "state": state}
