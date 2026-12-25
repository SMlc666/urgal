class_name SR01ScriptVM
extends RefCounted

## Kogado Hy / Symphonic Rain SR01 Stack Virtual Machine.
## Matches exact SR.exe stack pop counts, FUN_004276d8 3-slot character auto-shift,
## 4-choice SelWin (0x78), Novel mode (0x46), packed Date/Time (0x6D/0x72),
## BGM/SE/Voice/Env audio channels (0x4B..0x5B), extended opcodes (0x76..0x98),
## and pending/commit stage transitions.

signal dialogue_emitted(speaker: String, text: String)
signal click_wait_consumed(epoch: int)
signal choice_presented(choices: PackedStringArray)
signal choice_wait_consumed(epoch: int, slot: int)
signal stage_command(cmd: String, args: Array)
signal audio_command(cmd: String, args: Array)
signal scene_requested(script_name: String)
signal rhythm_triggered(song_id: int)
signal map_triggered()
signal ending_triggered(ending_id: int)
signal movie_triggered(movie_id: int)
signal title_return_requested()
signal bgm_unlocked(track_id: int)
signal vm_halted(reason: String)

const IMM32_OPCODES: Array[int] = [0x01, 0x03, 0x04, 0x05, 0x06]
# Native 4052DC reads signed month offsets at 57DDB4 (one-based).
# This authored calendar is not derived from a Gregorian year.
const WEEKDAY_MONTH_OFFSETS: PackedInt32Array = [61, 92, 130, 161, 191, 222, 252, 283, 314, 334, 0, 30]
const MAX_SCRIPT_BYTES := 32 * 1024 * 1024
const MAX_FUNCTIONS := 65536
const MAX_STRINGS := 65536
const MAX_INTERPOLATED_CHARS := 262144
# Only operations that can add an operand without consuming one first.
const GROWING_STACK_OPS: Array[int] = [0x01, 0x08, 0x0a, 0x2b, 0x6e, 0x6f, 0x70, 0x71,
	0x73, 0x74, 0x75, 0x77, 0x92, 0x94]

var script_id: int = 0
var script_checksum: int = 0
var authored_image_sha := PackedByteArray()
# The native pre-display read flag does not change when paint completes.
var authored_text_was_read := false
var _pending_authored_read := ""
var current_scene_alias: String = ""
var code: PackedByteArray = PackedByteArray()
var strings: PackedStringArray = PackedStringArray()
var _authored_text_units := PackedInt32Array()
var functions: Array[Dictionary] = []

var pc: int = 0
var stack: Array[int] = []
var call_stack: Array[int] = []
# Caller register and stack bounds survive checkpoints alongside the return PC.
var call_frames: Array[PackedInt32Array] = []
var stack_base: int = 0
var script_source: UrgalVFS = null
# Keyed by frame depth: a relative call can nest inside a named call.
var _named_callers: Dictionary = {}
var _popped_cells: Dictionary = {}
var ret_reg: int = 0

var flags: PackedInt32Array = PackedInt32Array()
# Standalone VMs have an isolated bank. A hosted VM uses the active profile.
var system_data := HySystemData.new()
var vars: PackedInt32Array = PackedInt32Array()
var str_vars: Dictionary = {}

# Runtime AVG state (mirrors SR.exe globals DAT_005e13b4..DAT_005ee874)
var halted: bool = false
var waiting_click: bool = false
var click_wait_epoch := 0 # Transient observation generation; not reset or serialized.
var dispatch_override: bool = false # SR10 +13E5, set by 4A until 49
var revealing_text: bool = false # 4359B8 state 5; completion does not need input
var waiting_choice: bool = false
var _choice_wait_epoch := 0 # Local publication, monotonic across execution resets.
var _choice_wait_pc := -1
var _choice_wait_operands := PackedInt64Array() # Authored cells, not reconstructed captions.
enum Media { NONE, OPENING, ENDING }
var waiting_media := Media.NONE
var waiting_stage := false # Set only by a host presenting a timed stage.
var waiting_rhythm: bool = false
var waiting_map: bool = false
var pending_song_id: int = -1
var wait_timer_ms: int = 0
# Hosted controller phases are distinct from unhosted script analysis.
enum Pause { NONE, TIMER, NOVEL_IN, NOVEL_OUT, RELEASED, MODE_SWITCH, MODE_SWITCH_RELEASED }
const MODE_SWITCH_STEPS := 5
var pause_phase := Pause.NONE
var pause_ticks := 0
var mode_switch_advance := false # Transient confirm (AVG +0x81), never a save field.
var pending_novel_text: Variant = null
var _pending_novel_time_ms := 0
var active_choices: PackedStringArray = PackedStringArray()
var novel_mode: bool = false
var message_visible: bool = false # SR10 +13E1, independent of user hide
var visibility_yield: bool = false # controller +64; not a click or millisecond delay
var speaker: String = ""
var message_buffer: String = ""
var pending_voice_id: int = -1
var text_speed: int = 100 # SR10 +0x1848; NOT a voice id

# Pending & committed stage state (exact FUN_004276d0 / FUN_004276d8)
var pending_bg: int = -1          # -1=none, -2=black, -3=white, >=0=srbg###
var pending_chars: Array[int] = [-1, -1, -1] # [Left=0, Center=1, Right=2]
var active_bg: int = -1
var active_chars: Array[int] = [-1, -1, -1]
var _char_shift_mode: int = 0     # DAT_005e13d0
var rain_active: bool = false
var rain_level: int = 0
var rain_intensity: int = 100     # 0..255 (exact vm_opcodes.c 0x91..0x98)

# Extended VM state (exact vm_opcodes.c 0x76..0x90)
var place_id: int = 0
var place_label_id: int = 0 # +13E8, independent of 0x76/0x77
const MAP_TAG_COUNT := 10
var map_enabled: Array[bool] = []
var bgm_volume_pct: int = 100
var voice_volume_pct: int = 100
var se_volume_pct: int = 100
var env_volume_pct: int = 100
var rain_audio_id: int = -1 # +E868: zero-based pair, independent of the overlay
var rain_volume_pct: int = 100
var looping_bgm_id: int = -1
var active_env_id: int = -1
var active_env_pair := Vector2i.ZERO
var pending_voice_pair := Vector2i.ZERO
var pending_se_pair := Vector2i.ZERO
var pending_env_pair := Vector2i.ZERO
# Date/time requests, retained under the save schema names.
var screen_fx1: bool = true
var screen_fx2: bool = true

var date_month: int = 0
var date_day: int = 0
var time_hour: int = 0
var time_minute: int = 0
var calendar_remainder_ms := 0 # Native SR10 +0x94C.
var calendar_limit := Vector4i.ZERO # Native SR10 +0x954 through +0x957.

var executed_insns: int = 0
var dialogue_log: Array[Dictionary] = []
# Imported physical rows are display-only, not speaker/voice/read events.
var native_history := PackedStringArray()
# Earlier scripts' rendered lines need not fit an imported 53-byte CP932 row.
var session_history := PackedStringArray()
var dialogue_offset := 0 # evicted events in THIS script; backlog/save ordinal, not a read key
var event_log: Array[Dictionary] = []
var unimplemented_opcodes: Array[int] = []


func _init() -> void:
	flags.resize(512)
	vars.resize(512)
	map_enabled.resize(16) # 404EF5: all raw bytes initially zero.


# Parse a script image without creating or resetting any execution state.
# This is the same image contract used by named calls and slot preflight.
static func parse_script_image(data: PackedByteArray) -> Dictionary:
	const HEADER_BYTES := 52
	const FUNCTION_HEADER_BYTES := 12
	if data.size() < HEADER_BYTES or data.size() > MAX_SCRIPT_BYTES \
			or data.decode_u32(0) != 0x31305253: # SR01
		return {}
	var code_off := data.decode_u32(28)
	var code_size := data.decode_u32(32)
	var func_cnt := data.decode_u32(36)
	var str_off := data.decode_u32(40)
	var str_size := data.decode_u32(44)
	var str_cnt := data.decode_u32(48)
	@warning_ignore("integer_division")
	if code_off < HEADER_BYTES or code_size > data.size() - code_off \
			or func_cnt < 1 or func_cnt > MAX_FUNCTIONS or func_cnt > code_size / FUNCTION_HEADER_BYTES:
		return {}
	if str_cnt > MAX_STRINGS or str_cnt > (str_size >> 1):
		return {}
	if str_size > 0 and (str_off < HEADER_BYTES or str_size > data.size() - str_off \
			or (str_off < code_off + code_size and code_off < str_off + str_size)):
		return {}

	var next_functions: Array[Dictionary] = []
	var function_pos := code_off
	var code_end := code_off + code_size
	for _i in func_cnt:
		if function_pos > code_end - FUNCTION_HEADER_BYTES:
			return {}
		var ftotal := data.decode_u32(function_pos)
		var fnlen := data.decode_u16(function_pos + 4)
		var fcodelen := data.decode_u32(function_pos + 8)
		if ftotal < FUNCTION_HEADER_BYTES or ftotal > code_end - function_pos \
				or fnlen > ftotal - FUNCTION_HEADER_BYTES or fcodelen > ftotal - FUNCTION_HEADER_BYTES - fnlen:
			return {}
		var body_pos := function_pos + FUNCTION_HEADER_BYTES + fnlen
		var raw_name := data.slice(function_pos + FUNCTION_HEADER_BYTES, body_pos)
		var nul := raw_name.find(0)
		if nul >= 0:
			raw_name = raw_name.slice(0, nul)
		next_functions.append({
			"name": UrgalCp932Decoder.decode(raw_name),
			"header_pc": function_pos - code_off,
			"entry_pc": body_pos - code_off,
			"end_pc": function_pos - code_off + ftotal,
			"code_len": fcodelen,
		})
		function_pos += ftotal
	if next_functions[0].code_len < 2:
		return {}

	# Validate both tables completely before publishing a parsed image.
	var next_strings := PackedStringArray([""])
	var next_units := PackedInt32Array([0])
	var pos := str_off
	var str_end := str_off + str_size
	for _i in str_cnt:
		if pos > str_end - 2:
			return {}
		var slen := data.decode_u16(pos)
		if slen < 2 or slen > str_end - pos:
			return {}
		var raw_s := data.slice(pos + 2, pos + slen)
		var nul := raw_s.find(0)
		if nul >= 0:
			raw_s = raw_s.slice(0, nul)
		next_strings.append(UrgalCp932Decoder.decode(raw_s))
		next_units.append(HyScriptCalendar.text_units(raw_s))
		pos += slen

	return {"id": data.decode_u32(8), "checksum": data.decode_u32(12),
		"code": data.slice(code_off, code_end), "strings": next_strings,
		"text_units": next_units, "functions": next_functions,
		"authored_image_sha": HySaveFormat.slot_digest(data)}


func load_script(data: PackedByteArray) -> bool:
	var image := parse_script_image(data)
	if image.is_empty():
		return false
	_use_image(image)
	reset_execution(0)
	return true


func reset_execution(func_index: int = 0) -> void:
	pc = int(functions[func_index]["entry_pc"]) if (func_index >= 0 and func_index < functions.size()) else 0
	stack.clear()
	call_stack.clear()
	call_frames.clear()
	_named_callers.clear()
	_popped_cells.clear()
	stack_base = 0
	ret_reg = 0
	halted = false
	waiting_click = false
	dispatch_override = false
	revealing_text = false
	waiting_choice = false
	_clear_authored_choice_wait()
	waiting_media = Media.NONE
	waiting_rhythm = false
	waiting_map = false
	pending_song_id = -1
	wait_timer_ms = 0
	pause_phase = Pause.NONE
	pause_ticks = 0
	mode_switch_advance = false
	pending_novel_text = null
	_pending_novel_time_ms = 0
	authored_text_was_read = false
	_pending_authored_read = ""
	waiting_stage = false
	active_choices = PackedStringArray()
	novel_mode = false
	message_visible = false
	visibility_yield = false
	speaker = ""
	message_buffer = ""
	pending_voice_id = -1
	pending_bg = -1
	pending_chars = [-1, -1, -1]
	active_bg = -1
	active_chars = [-1, -1, -1]
	_char_shift_mode = 0
	rain_active = false
	rain_level = 0
	rain_intensity = 100
	place_id = 0
	place_label_id = 0
	map_enabled.fill(false)
	text_speed = 100
	bgm_volume_pct = 100
	voice_volume_pct = 100
	se_volume_pct = 100
	env_volume_pct = 100
	rain_audio_id = -1
	rain_volume_pct = 100
	looping_bgm_id = -1
	active_env_id = -1
	active_env_pair = Vector2i.ZERO
	pending_voice_pair = Vector2i.ZERO
	pending_se_pair = Vector2i.ZERO
	pending_env_pair = Vector2i.ZERO
	screen_fx1 = true
	screen_fx2 = true
	executed_insns = 0
	dialogue_log.clear()
	native_history.clear()
	session_history.clear()
	dialogue_offset = 0
	event_log.clear()
	unimplemented_opcodes.clear()


static func backlog_line(entry: Dictionary) -> String:
	var spk := String(entry.get("speaker", ""))
	var txt := String(entry.get("text", "")).replace("\n", " ")
	return ("【%s】%s" % [spk, txt]) if not spk.is_empty() else txt


func backlog_prefix() -> PackedStringArray:
	return native_history + session_history


func trim_backlog() -> void:
	# Retain a 1000-row ring, oldest first. The port counts a
	# rendered dialogue event as a row, not a claim of native CP932 wrapping.
	var excess := native_history.size() + session_history.size() + dialogue_log.size() - HySaveFormat.HISTORY_ROWS
	if excess <= 0:
		return
	var skip := mini(excess, native_history.size())
	if skip:
		native_history = native_history.slice(skip)
		excess -= skip
	if excess > 0:
		skip = mini(excess, session_history.size())
		session_history = session_history.slice(skip)
		excess -= skip
	if excess > 0:
		dialogue_log = dialogue_log.slice(excess)
		dialogue_offset += excess


func _pop() -> int:
	if stack.is_empty():
		return 0
	var value: int = stack.pop_back()
	if not _named_callers.is_empty():
		# SR's fixed operand array retains popped cells when restoring SP.
		_popped_cells[stack.size()] = value
	return value


func has_named_call() -> bool:
	return not _named_callers.is_empty()


func _image() -> Dictionary:
	return {"id": script_id, "checksum": script_checksum, "code": code,
		"strings": strings, "text_units": _authored_text_units,
		"functions": functions, "authored_image_sha": authored_image_sha}


func _use_image(image: Dictionary) -> void:
	script_id = image.id
	script_checksum = image.checksum
	code = image.code
	strings = image.strings
	_authored_text_units = image.text_units
	functions = image.functions
	authored_image_sha = image.authored_image_sha


func _call_named(return_pc: int) -> bool:
	# 004255c0: the string index is part of the caller's saved operand depth.
	if stack.size() <= stack_base or call_frames.size() >= HySaveFormat.FRAME_LIMIT \
			or call_stack.size() >= HySaveFormat.FRAME_LIMIT or stack.size() >= HySaveFormat.STACK_LIMIT:
		return false
	var index := int(stack.back())
	var target := String(str_vars.get(index & 0x7fffffff, "")) if (index & 0x80000000) else _get_str(index)
	var separator := target.find("::")
	var name := target.substr(separator + 2) if separator >= 0 else target
	var caller := _image()
	var image := caller
	if separator > 0:
		var prefix := target.left(separator).to_lower()
		if prefix.length() != 7 or not prefix.begins_with("scr"):
			return false
		for ch in prefix.substr(3):
			if ch < "0" or ch > "9":
				return false
		var sid := int(prefix.substr(3))
		if sid != script_id:
			if script_source == null or not script_source.exists("Script/" + prefix):
				return false
			image = parse_script_image(script_source.read_bytes("Script/" + prefix))
			if image.is_empty() or image.id != sid:
				return false
	# 00424edc: use the named function's first opcode, not script entry zero.
	var entry := -1
	for fn in image.functions:
		if fn.name == name and fn.entry_pc + 2 <= fn.end_pc and fn.end_pc <= image.code.size():
			entry = fn.entry_pc
			break
	if entry < 0:
		return false
	call_frames.append(PackedInt32Array([script_id, script_checksum, return_pc, stack_base, stack.size(), ret_reg]))
	call_stack.append(return_pc)
	_named_callers[call_frames.size()] = caller
	ret_reg = 0
	_pop()
	_use_image(image)
	pc = entry
	return true


func _return_named() -> void:
	# 00425ad8: an optional result is popped only if SP exceeds saved SP.
	var depth := call_frames.size()
	var frame: PackedInt32Array = call_frames.pop_back()
	var value := _pop() if stack.size() > frame[4] else 0
	_use_image(_named_callers[depth])
	_named_callers.erase(depth)
	pc = call_stack.pop_back()
	stack_base = frame[3]
	ret_reg = frame[5]
	while stack.size() < frame[4]:
		stack.append(int(_popped_cells.get(stack.size(), 0)))
	while stack.size() > frame[4]:
		_pop()
	stack.append(value)
	if _named_callers.is_empty():
		_popped_cells.clear()


func _get_str(idx: int) -> String:
	if idx < 0 or idx >= strings.size():
		return ""
	return _interpolate(strings[idx])


# SR.exe 426264 -> 4276B8 -> 40637C. The renderer replays all rows
# through the current one (436354); 406088 replaces, not appends to, a row.
func _position_text(x: int, y: int) -> void:
	if x < 0 or x >= 26 or y < 0 or y >= 16:
		return
	var rows := message_buffer.split("\n")
	var current := rows.size() - 1
	var used := 0
	if current == y:
		for ch in rows[current]:
			var cp := ch.unicode_at(0)
			used += 1 if cp < 128 or (cp >= 0xFF61 and cp <= 0xFF9F) else 2
	if y < current or (y == current and 2 * x < used):
		rows.clear()
	rows.resize(y + 1)
	rows[y] = "　".repeat(x) # CP932 81 40
	message_buffer = "\n".join(rows)


func _interpolate(s: String) -> String:
	if str_vars.is_empty():
		return s
	var start := s.find("$s")
	if start < 0:
		return s
	var pieces := PackedStringArray()
	var copied := 0
	var scheduled := 0
	while start >= 0:
		var key_start := start + 2
		var cursor := key_start
		if cursor < s.length() and s[cursor] == "-":
			cursor += 1
		var digit_start := cursor
		while cursor < s.length():
			var cp := s.unicode_at(cursor)
			if cp < 48 or cp > 57:
				break
			cursor += 1
		if cursor > digit_start and cursor - key_start <= 20:
			var key := s.substr(key_start, cursor - key_start)
			var index := key.to_int()
			# Match the complete canonical token, never a prefix of a longer
			# ID; replacement text is data, not a new template.
			if str(index) == key and str_vars.has(index):
				var replacement := String(str_vars[index])
				scheduled += start - copied + replacement.length()
				if scheduled > MAX_INTERPOLATED_CHARS:
					# A pathological replacement cannot amplify one bounded
					# string into an unbounded allocation or dispatch target.
					return s
				pieces.append(s.substr(copied, start - copied))
				pieces.append(replacement)
				copied = cursor
		start = s.find("$s", cursor)
	if copied == 0:
		return s
	pieces.append(s.substr(copied))
	return "".join(pieces)


# 433224: slot zero is the default; extra slots require non-empty text.
static func choice_enabled(rows: PackedStringArray, index: int) -> bool:
	return index >= 0 and index < rows.size() and (index == 0 or not rows[index].is_empty())


func next_choice(current: int, direction: int) -> int:
	# 433254 / 433290: skip disabled rows and stop at either end.
	if direction not in [-1, 1]:
		return current
	var target := current + direction
	while target >= 0 and target < active_choices.size():
		if choice_enabled(active_choices, target):
			return target
		target += direction
	return current


func _at_authored_choice_wait() -> bool:
	return waiting_choice and _choice_wait_pc >= 0 and pc == _choice_wait_pc + 2 and active_choices.size() == 4


func _clear_authored_choice_wait() -> void:
	_choice_wait_pc = -1
	_choice_wait_operands.clear()


# Engine-local evidence, never a wire identity. The caller still has to
# bind this wait to the current VM, authored image, supported profile and
# visible input projection. Native save restoration did not execute 0x78.
func authored_choice_wait() -> Dictionary:
	if not _at_authored_choice_wait():
		return {}
	var enabled := 0
	for slot in range(4):
		if choice_enabled(active_choices, slot):
			enabled |= 1 << slot
	return {"epoch": _choice_wait_epoch, "script_id": script_id, "site": _choice_wait_pc,
		"operands": _choice_wait_operands.duplicate(), "enabled_mask": enabled}


func submit_choice(choice_index: int) -> void:
	if not waiting_choice or not choice_enabled(active_choices, choice_index):
		return
	var epoch := _choice_wait_epoch if _at_authored_choice_wait() else 0
	waiting_choice = false
	active_choices = PackedStringArray()
	_clear_authored_choice_wait()
	# 4249F4 only pushes the selected index. 0x2A owns ret_reg.
	stack.append(choice_index)
	if epoch > 0 and choice_wait_consumed.has_connections():
		choice_wait_consumed.emit(epoch, choice_index)


func submit_rhythm_result(final_gauge: int) -> void:
	if not waiting_rhythm:
		return
	waiting_rhythm = false
	pending_song_id = -1
	# 4358BE reads the scene result at snapshot +E884 and 4249F4 only pushes
	# it. The following SR01 instructions choose when to update ret_reg.
	stack.append(clampi(final_gauge, 0, 59))


# 42FAE4 / 42FB00 / 42FB1C: only ten MapUnit buttons for sixteen
# snapshot bytes. An empty projection shows tag zero without rewriting the VM.
func effective_map_mask() -> int:
	var mask := 0
	for tag in range(MAP_TAG_COUNT):
		if map_enabled[tag]:
			mask |= 1 << tag
	return mask if mask != 0 else 1


func submit_map_choice(tag: int) -> bool:
	if not waiting_map or tag < 0 or tag >= MAP_TAG_COUNT or (effective_map_mask() & (1 << tag)) == 0:
		return false
	waiting_map = false
	# 42FEBC -> 42FC48 -> 4249F4: push sender.Tag once, not thumbnail
	# index. The following script assigns ret_reg; the caller owns place_id.
	stack.append(tag)
	return true


func resume_click() -> void:
	# Headless VM callers may fast-forward the current paint barrier too.
	if revealing_text:
		revealing_text = false
	elif waiting_click:
		waiting_click = false
		if click_wait_consumed.has_connections():
			click_wait_consumed.emit(click_wait_epoch)


func tick_wait(delta_ms: int) -> void:
	if wait_timer_ms > 0:
		wait_timer_ms = maxi(0, wait_timer_ms - delta_ms)


func _add_days(delta_days: int) -> void:
	if delta_days == 0 or date_month < 1 or date_month > 12:
		return
	var index := posmod(HyScriptCalendar.day_index(date_month, date_day)
		+ posmod(delta_days, HyScriptCalendar.YEAR_DAYS), HyScriptCalendar.YEAR_DAYS)
	var date := HyScriptCalendar.day_from_index(index)
	date_month = date.x
	date_day = date.y


func _calendar_now() -> Vector4i:
	return Vector4i(date_month,date_day,time_hour,time_minute)


func _at_or_before_calendar_limit() -> bool:
	if not HyScriptCalendar.valid_limit(calendar_limit):
		return true
	return not HyScriptCalendar.later(_calendar_now(), calendar_limit)


func _clamp_calendar_limit() -> void:
	if _at_or_before_calendar_limit():
		return
	date_month = calendar_limit.x
	date_day = calendar_limit.y
	time_hour = calendar_limit.z
	time_minute = calendar_limit.w
	calendar_remainder_ms = 0


func _add_minutes(delta_minutes: int) -> void:
	if delta_minutes == 0 or not _at_or_before_calendar_limit():
		return
	# Split the signed delta before adding it, including INT64 endpoints.
	@warning_ignore("integer_division")
	var carry := delta_minutes / 1440 + time_hour / 24 + time_minute / 1440
	var total := (time_hour % 24) * 60 + time_minute % 1440 + delta_minutes % 1440
	var within_day := posmod(total, 1440)
	@warning_ignore("integer_division")
	carry += (total - within_day) / 1440
	@warning_ignore("integer_division")
	time_hour = within_day / 60
	time_minute = within_day % 60
	if carry != 0:
		_add_days(carry)
	_clamp_calendar_limit()


func _add_script_time(ms: int) -> void:
	# 405708 wraps signed native milliseconds then normalizes minutes.
	if ms == 0 or not _at_or_before_calendar_limit():
		return
	var total := ((ms & 0xffffffff) + calendar_remainder_ms) & 0xffffffff
	if total > 0x7fffffff:
		total -= 0x100000000
	var remainder := posmod(total, HyScriptCalendar.MINUTE_MS)
	@warning_ignore("integer_division")
	var minutes := (total - remainder) / HyScriptCalendar.MINUTE_MS
	var date := _calendar_now()
	if minutes != 0 and HyScriptCalendar.valid_limit(calendar_limit) and HyScriptCalendar.valid_limit(date):
		# The native loop stops on the FIRST disallowed minute, not on
		# the final folded date. Stepping backwards can wrap Nov→Oct;
		# a year ending exactly at the cap has no disallowed minute.
		var current := HyScriptCalendar.cycle_minute(date)
		var ceiling := HyScriptCalendar.cycle_minute(calendar_limit)
		if ceiling < HyScriptCalendar.YEAR_MINUTES - 1 \
				and (minutes > ceiling - current or minutes < -current):
			date_month = calendar_limit.x
			date_day = calendar_limit.y
			time_hour = calendar_limit.z
			time_minute = calendar_limit.w
			calendar_remainder_ms = 0
			return
	calendar_remainder_ms = remainder
	_add_minutes(minutes)


func _script_text_time(index: int) -> int:
	if text_speed <= 0 or index <= 0 or index >= _authored_text_units.size():
		return 0
	@warning_ignore("integer_division")
	return _authored_text_units[index] * (30000 / text_speed)


func set_calendar_time(hour: int, minute: int) -> void:
	# 405524/405638 validate the components independently. The authored
	# dl10 start uses 9030: inherit the hour, explicitly set minute 30.
	if hour >= 0 and hour < 24:
		time_hour = hour
	if minute >= 0 and minute < 60:
		time_minute = minute
	calendar_remainder_ms = 0 # 4057F8 always clears subminute time.


func _stage_set_char(char_id: int, slot: int) -> void:
	## Exact FUN_004276d8 3-slot auto-shift logic (0=Left, 1=Center, 2=Right).
	if slot < 0 or slot >= 3:
		return
	if char_id >= 0:
		if slot == 0 and pending_chars[0] < 0 and pending_chars[1] >= 0 and pending_chars[2] < 0:
			if _char_shift_mode == 0:
				_char_shift_mode = 2
			elif _char_shift_mode == 1:
				_char_shift_mode = 0
			pending_chars[2] = pending_chars[1]
			pending_chars[1] = -1
			pending_chars[0] = char_id
			return
		if slot == 2 and pending_chars[0] < 0 and pending_chars[1] >= 0 and pending_chars[2] < 0:
			if _char_shift_mode == 0:
				_char_shift_mode = 1
			elif _char_shift_mode == 2:
				_char_shift_mode = 0
			pending_chars[0] = pending_chars[1]
			pending_chars[1] = -1
			pending_chars[2] = char_id
			return
		_char_shift_mode = 0
		pending_chars[slot] = char_id
		return

	# A negative ID removes a slot. Only removing an occupied flank
	# from two occupied flanks with an empty center moves its survivor.
	if slot != 1 and pending_chars[0] >= 0 and pending_chars[1] < 0 and pending_chars[2] >= 0:
		var move_mode := 1 if slot == 0 else 2
		if _char_shift_mode == 0:
			_char_shift_mode = move_mode
		elif _char_shift_mode == 3 - move_mode:
			_char_shift_mode = 0
		pending_chars.assign([-1, pending_chars[2 - slot], -1])
		return
	_char_shift_mode = 0
	pending_chars[slot] = -1


func _shift_chars(direction: int) -> void:
	# Shift the pending bank unconditionally, then
	# publish all three slots. A pending background is NOT committed.
	if direction > 0:
		pending_chars.assign([-1, pending_chars[0], pending_chars[1]])
	else:
		pending_chars.assign([pending_chars[1], pending_chars[2], -1])
	active_chars = pending_chars.duplicate()
	stage_command.emit("CHARA_SHIFT", [direction, active_chars.duplicate()])
	_char_shift_mode = 0


func _commit_stage(transition_type: int, move_actor_records: bool = false) -> void:
	active_bg = pending_bg
	active_chars = pending_chars.duplicate()
	event_log.append({"op": "STAGE_DRAW", "bg": active_bg, "chars": active_chars.duplicate(), "trans": transition_type})
	# 4278A8 uses the full stage path and never transfers records across
	# slots. 42792C selects the character-bank path only for 0x65/66
	# operands other than 0/1. The shift word belongs to this commit.
	var move_mode := _char_shift_mode if move_actor_records else 0
	_char_shift_mode = 0
	stage_command.emit("STAGE_DRAW", [active_bg, active_chars.duplicate(), transition_type, move_mode, not move_actor_records])
	_update_rain_audio()


func _commit_actor_opcode_stage(selector: int) -> void:
	# 42792C: operand 0 enters 4278A8 with effect 0, operand 1 with
	# effect 2 (uniform kernel 1); don't remap generic stage effects.
	if selector == 2:
		active_chars = pending_chars.duplicate()
		var move_mode := _char_shift_mode
		_char_shift_mode = 0
		event_log.append({"op": "ACTOR_BANK_DRAW", "chars": active_chars.duplicate(), "mode": move_mode})
		stage_command.emit("ACTOR_BANK_DRAW", [active_chars.duplicate(), move_mode])
	else:
		_commit_stage(2 if selector == 1 else selector, selector != 0 and selector != 1)


func _rain_tier() -> int:
	return clampi(int(rain_intensity / 50), 0, 4) # 405940


func _update_rain_audio() -> void:
	# 427A2C after stage commits and weather writes, NOT on 0x76 alone.
	var next := -1
	if place_id == 2:
		if active_bg < 0 or active_bg % 1000 >= 998:
			# Black/white transitions preserve the bank, not the old tier.
			if rain_audio_id >= 0:
				next = _rain_tier() + (5 if rain_audio_id >= 5 else 0)
		else:
			next = _rain_tier() + (5 if int(active_bg / 1000) == 1 else 0)
	if next != rain_audio_id:
		rain_audio_id = next
		audio_command.emit("RAIN_PAIR", [next])


func _set_weather(value: int) -> void:
	rain_intensity = clampi(value, 0, 255)
	rain_level = _rain_tier()
	stage_command.emit("RAIN_INTENSITY", [rain_intensity, rain_level])
	_update_rain_audio()


func complete_authored_text() -> void:
	# 424A7C/424A9D -> 406024: commit after logical paint releases dispatch,
	# not in the emission callback or in an unhosted analysis auto-click.
	if revealing_text and not _pending_authored_read.is_empty():
		system_data.authored_reads.mark_key(_pending_authored_read)
	_pending_authored_read = ""


func commit_pending_novel_text() -> void:
	if pending_novel_text == null:
		return
	var txt: String = pending_novel_text
	var elapsed := _pending_novel_time_ms
	pending_novel_text = null
	_pending_novel_time_ms = 0
	_append_dialogue(txt,elapsed)


func _append_dialogue(txt: String, calendar_ms: int = 0) -> void:
	# 00406264 appends to this row. A newline is explicit (0x41).
	message_buffer += txt
	message_visible = true # 427324 shows the panel on output
	dialogue_log.append({"speaker": speaker, "text": txt, "voice_id": pending_voice_id})
	trim_backlog()
	# 42613C -> 427324 -> 436178 paints; only 4262C0 requests state 3.
	revealing_text = true
	# 4275E8 charges the authored output once, when committed to the panel.
	_add_script_time(calendar_ms)
	dialogue_emitted.emit(speaker, txt)


func _begin_novel_panel(show: bool) -> void:
	message_visible = show
	pause_phase = Pause.NOVEL_IN if show else Pause.NOVEL_OUT
	pause_ticks = 5


func _instruction_end(at: int) -> int:
	if at < 0 or at > code.size() - 2:
		return -1
	if functions.is_empty():
		return code.size()
	# Functions are strictly ordered and non-overlapping in load_script().
	var lo := 0
	var hi := functions.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if int(functions[mid].entry_pc) <= at:
			lo = mid + 1
		else:
			hi = mid
	if lo == 0:
		return -1
	var fn := functions[lo - 1]
	var end := mini(code.size(), int(fn.entry_pc) + int(fn.code_len))
	return end if at <= end - 2 else -1


func _fault(at: int, reason: String) -> bool:
	pc = at
	halted = true
	vm_halted.emit(reason)
	return false


func step(hosted := false) -> bool:
	if pause_phase != Pause.NONE:
		return false
	if halted or waiting_stage or waiting_media != Media.NONE or revealing_text or waiting_click or waiting_choice or waiting_rhythm or wait_timer_ms > 0:
		return false
	var instruction_end := _instruction_end(pc)
	if instruction_end < 0:
		return _fault(pc, "INVALID_PC")

	visibility_yield = false
	var op := code.decode_u16(pc)
	var imm := 0
	var next_pc := pc + 2
	if op in IMM32_OPCODES:
		if pc > instruction_end - 6:
			return _fault(pc, "TRUNCATED_IMMEDIATE")
		imm = code.decode_s32(pc + 2)
		next_pc = pc + 6

	var cur_pc := pc
	if op in GROWING_STACK_OPS and stack.size() >= HySaveFormat.STACK_LIMIT:
		return _fault(cur_pc, "OPERAND_STACK_LIMIT")
	if op == 0x06 and (call_stack.size() >= HySaveFormat.FRAME_LIMIT \
			or call_frames.size() >= HySaveFormat.FRAME_LIMIT or stack.size() > HySaveFormat.STACK_LIMIT):
		return _fault(cur_pc, "CALL_STACK_LIMIT")
	executed_insns += 1
	pc = next_pc

	match op:
		0x00: pass # NOP
		0x01: stack.append(imm) # PUSH
		0x02: _pop() # POP
		0x03, 0x04, 0x05: # JMP, JZ, JNZ
			if op == 0x03 or (_pop() == 0) == (op == 0x04):
				var target := cur_pc + imm
				if _instruction_end(target) < 0:
					return _fault(cur_pc, "INVALID_JUMP_TARGET")
				pc = target
		0x06:
			var target := cur_pc + imm
			if _instruction_end(target) < 0:
				return _fault(cur_pc, "INVALID_CALL_TARGET")
			call_frames.append(PackedInt32Array([script_id, script_checksum, next_pc, stack_base, stack.size(), ret_reg]))
			call_stack.append(next_pc)
			pc = target # CALL_REL
		0x07:
			if not _call_named(next_pc):
				halted = true
				vm_halted.emit("CALL_EXT_UNRESOLVED")
		0x08:
			if not stack.is_empty(): stack.append(stack.back()) # DUP
		0x09:
			if stack.size() >= 2:
				var a := _pop(); var b := _pop()
				stack.append(a); stack.append(b) # SWAP
		0x0A:
			if stack.size() >= 2: stack.append(stack[stack.size() - 2]) # OVER
		0x0B:
			if stack.size() >= 3:
				var a := _pop(); var b := _pop(); var c := _pop()
				stack.append(b); stack.append(c); stack.append(a) # ROT
		0x0E:
			if call_stack.is_empty():
				halted = true
				vm_halted.emit("RET")
			elif _named_callers.has(call_frames.size()):
				_return_named()
			else:
				pc = call_stack.pop_back()
				if not call_frames.is_empty():
					call_frames.pop_back()
		0x0F:
			halted = true
			vm_halted.emit("HALT")
		# Arithmetic / logic
		0x10: stack.append(1 if _pop() == 0 else 0)
		0x13:
			var b := _pop(); var a := _pop(); stack.append(a * b)
		0x14:
			var b := _pop(); var a := _pop(); stack.append(a / b if b != 0 else 0)
		0x15:
			var b := _pop(); var a := _pop(); stack.append(a % b if b != 0 else 0)
		0x16:
			var b := _pop(); var a := _pop(); stack.append(a + b)
		0x17:
			var b := _pop(); var a := _pop(); stack.append(a - b)
		0x18:
			var b := _pop(); var a := _pop(); stack.append(1 if a < b else 0)
		0x19:
			var b := _pop(); var a := _pop(); stack.append(1 if a <= b else 0)
		0x1A:
			var b := _pop(); var a := _pop(); stack.append(1 if a > b else 0)
		0x1B:
			var b := _pop(); var a := _pop(); stack.append(1 if a >= b else 0)
		0x1C:
			var b := _pop(); var a := _pop(); stack.append(1 if a == b else 0)
		0x1D:
			var b := _pop(); var a := _pop(); stack.append(1 if a != b else 0)
		0x1E:
			var b := _pop(); var a := _pop(); stack.append(1 if (a != 0 and b != 0) else 0)
		0x1F:
			var b := _pop(); var a := _pop(); stack.append(1 if (a != 0 or b != 0) else 0)
		# Flags & Vars
		0x20:
			var val := _pop(); var idx := _pop()
			if idx >= 0 and idx < flags.size(): flags[idx] = val
		0x21:
			var idx := _pop()
			stack.append(flags[idx] if (idx >= 0 and idx < flags.size()) else 0)
		0x22:
			var val := _pop(); var idx := _pop()
			# 425EBC -> 403BB0: the system bank holds 64 booleans, not slot-local integers.
			system_data.set_global_flag(idx, val != 0)
		0x23:
			var idx := _pop()
			stack.append(int(system_data.has_global_flag(idx))) # 425EE8 -> 403BEC
		0x24:
			var val := _pop(); var idx := _pop()
			if idx >= 0 and idx < vars.size(): vars[idx] = val
		0x25:
			var idx := _pop()
			if idx >= 0 and idx < vars.size(): vars[idx] += 1
		0x26:
			var idx := _pop()
			if idx >= 0 and idx < vars.size(): vars[idx] -= 1
		0x27:
			var idx := _pop()
			stack.append(vars[idx] if (idx >= 0 and idx < vars.size()) else 0)
		0x28:
			var sidx := _pop(); var idx := _pop()
			str_vars[idx] = _get_str(sidx)
		0x29:
			var idx := _pop()
			stack.append(idx)
		0x2A: ret_reg = _pop()
		0x2B: stack.append(ret_reg)
		# Scene jump (0x30 pops string index of next scene alias or script)
		0x30:
			var sidx := _pop()
			var sc_name := _get_str(sidx)
			event_log.append({"op": "GOTO_SCENE", "script": sc_name})
			# A synchronous handler may install a new script on this VM.
			halted = true
			scene_requested.emit(sc_name)
			if halted:
				vm_halted.emit("GOTO_SCENE:" + sc_name)
			return false
		# Dialogue & Novel Mode (exact vm_opcodes.c 0x40..0x4A)
		0x40:
			var sidx := _pop()
			var txt := _get_str(sidx)
			# 405D90 latches 404AFC before display, also for deferred Novel
			# output. This is the raw operand, not a log index or voice ID.
			_pending_authored_read = system_data.authored_reads.key_for(authored_image_sha, script_id, sidx) \
				if hosted and sidx > 0 and sidx < strings.size() else ""
			authored_text_was_read = system_data.authored_reads.has_key(_pending_authored_read)
			if hosted and novel_mode and not message_visible:
				# 42613C queues output; 427324 appends only after the panel opens.
				pending_novel_text = txt
				_pending_novel_time_ms = _script_text_time(sidx)
				_begin_novel_panel(true)
			else:
				_append_dialogue(txt,_script_text_time(sidx))
		0x41:
			message_buffer += "\n"
		0x42: # 4261E8 -> 427650 -> 40633C clears without a click wait.
			message_buffer = ""
		0x43, 0x44:
			# 427668/427690 call 4362C0 and yield only on a state change.
			var show_message := op == 0x43
			if message_visible != show_message:
				if hosted and novel_mode:
					_begin_novel_panel(show_message)
				else:
					message_visible = show_message
					visibility_yield = true
		0x49:
			dispatch_override = false # 4262C1 clears before calling 436A48
			click_wait_epoch += 1
			waiting_click = true
		0x45:
			var speed := _pop()
			if speed >= 0 and speed <= 3000:
				text_speed = speed
		0x46:
			var nm := _pop() != 0
			if nm != novel_mode:
				novel_mode = nm
				message_buffer = ""
				mode_switch_advance = false
				if hosted and message_visible:
					pause_ticks = MODE_SWITCH_STEPS
					pause_phase = Pause.MODE_SWITCH
				stage_command.emit("NOVEL_MODE", [novel_mode])
				# 42625A yields even when both panels remain hidden.
				# 436470 starts no fade in this case; resume through the
				# normal next nonzero AVG delivery, not a synthetic wait.
				if hosted and not message_visible:
					pause_phase = Pause.RELEASED
		0x47:
			var row := _pop()
			var column := _pop()
			_position_text(column, row)
		0x48:
			var ms := _pop()
			_add_script_time(ms) # 4262A3: before timer admission, even when skipped.
			wait_timer_ms = maxi(0, ms)
			if hosted:
				# 436944 floors milliseconds to AVG ticks, with a one-tick minimum.
				pause_ticks = maxi(1, int(ms * 30 / 1000))
				pause_phase = Pause.TIMER
		0x4A:
			dispatch_override = _pop() != 0 # 4262E8
		# Audio: the opcode groups follow SR.exe resource routing, not numeric order.
		0x4B:
			pending_voice_id = _pop()
			event_log.append({"op": "VOICE_PLAY", "id": pending_voice_id})
			audio_command.emit("VOICE_PLAY", [pending_voice_id, pending_voice_pair])
			pending_voice_pair = Vector2i.ZERO
		0x4C, 0x50, 0x53, 0x56, 0x5A, 0x83:
			var pct := _pop()
			if pct >= 0 and pct <= 100: # original rejects, rather than clamps
				match op:
					0x4C:
						voice_volume_pct = pct
						audio_command.emit("VOICE_VOLUME", [pct])
					0x50, 0x53:
						bgm_volume_pct = pct
						audio_command.emit("BGM_VOLUME", [pct])
					0x56:
						se_volume_pct = pct
						audio_command.emit("SE_VOLUME", [pct])
					0x5A:
						env_volume_pct = pct
						audio_command.emit("ENV_VOLUME", [pct])
					0x83:
						rain_volume_pct = pct
						audio_command.emit("RAIN_VOLUME", [pct])
		0x4D, 0x57, 0x5B:
			# 00519d10 stores two signed words. The next play consumes the pair.
			# Preserve it for the mixer without guessing a fade duration or pan law.
			var second := _pop()
			var pair := Vector2i(_pop(), second)
			match op:
				0x4D: pending_voice_pair = pair
				0x57: pending_se_pair = pair
				0x5B: pending_env_pair = pair
		0x4E, 0x51, 0x8A, 0x8C:
			# 00436510 takes (track, loop, option). Short forms force option=true.
			var option := true if op == 0x8A or op == 0x8C else _pop() != 0
			var track := _pop()
			var looped := op == 0x4E or op == 0x8A
			looping_bgm_id = track if looped else -1
			event_log.append({"op": "BGM_PLAY", "id": track, "loop": looped})
			audio_command.emit("BGM_PLAY", [track, looped, option])
		0x4F, 0x52, 0x8B, 0x8D:
			var option := true if op == 0x8B or op == 0x8D else _pop() != 0
			looping_bgm_id = -1
			audio_command.emit("BGM_STOP", [option])
		0x54:
			var se_id := _pop()
			event_log.append({"op": "SE_ONCE", "id": se_id})
			audio_command.emit("SE_ONCE", [se_id, pending_se_pair])
			pending_se_pair = Vector2i.ZERO
		0x55:
			audio_command.emit("SE_STOP", [])
		0x58, 0x8E:
			var option := false if op == 0x8E else _pop() != 0
			var env_id := _pop()
			active_env_id = env_id
			active_env_pair = pending_env_pair
			event_log.append({"op": "ENV_PLAY", "id": env_id, "flag": option})
			audio_command.emit("ENV_PLAY", [env_id, option, pending_env_pair])
			pending_env_pair = Vector2i.ZERO
		0x59, 0x8F:
			var option := true if op == 0x8F else _pop() != 0
			active_env_id = -1
			audio_command.emit("ENV_STOP", [option])
		# Stage & FX (exact vm_opcodes.c 0x5C..0x6C)
		0x5C:
			pending_bg = _pop()
			stage_command.emit("BG_SET", [pending_bg])
		0x5D:
			pending_bg = -2
			stage_command.emit("BG_BLACK", [])
		0x5E:
			pending_bg = -3
			stage_command.emit("BG_WHITE", [])
		0x5F:
			var slot := _pop(); var cid := _pop()
			_stage_set_char(cid, slot)
			stage_command.emit("CHARA_SET", [cid, slot])
		0x60:
			var slot := _pop()
			_stage_set_char(-1, slot)
			stage_command.emit("CHARA_CLEAR", [slot])
		0x61:
			var trans := _pop()
			_commit_stage(trans)
		0x62:
			var trans := _pop(); var bg_id := _pop()
			pending_bg = bg_id
			stage_command.emit("BG_SET", [bg_id])
			_commit_stage(trans)
		0x63:
			var trans := _pop()
			pending_bg = -2
			stage_command.emit("BG_BLACK", [])
			_commit_stage(trans)
		0x64:
			var trans := _pop()
			pending_bg = -3
			stage_command.emit("BG_WHITE", [])
			_commit_stage(trans)
		0x65:
			var trans := _pop(); var slot := _pop(); var cid := _pop()
			_stage_set_char(cid, slot)
			stage_command.emit("CHARA_SET", [cid, slot])
			_commit_actor_opcode_stage(trans)
		0x66:
			var trans := _pop(); var slot := _pop()
			_stage_set_char(-1, slot)
			stage_command.emit("CHARA_CLEAR", [slot])
			_commit_actor_opcode_stage(trans)
		0x67, 0x68:
			# SR 0042798c/004279d8 update character banks, not the pending BG.
			_char_shift_mode = 3 if op == 0x67 else 4
			if op == 0x68:
				pending_chars.fill(-1)
			active_chars = pending_chars.duplicate()
			stage_command.emit("CHARA_COMMIT", [_char_shift_mode, active_chars.duplicate()])
			_char_shift_mode = 0
		0x69:
			rain_level = _pop()
			stage_command.emit("RAIN_LEVEL", [rain_level])
		0x6A:
			rain_active = true
			stage_command.emit("RAIN_ON", [rain_level])
		0x6B:
			rain_active = false
			stage_command.emit("RAIN_OFF", [])
		0x6C:
			# 004268d8 always stores the word, regardless of ShowPlaceName.
			place_label_id = _pop()
			stage_command.emit("PLACE_LABEL", [place_label_id])
		# Calendar & Clock (exact vm_opcodes.c 0x6D..0x77)
		0x6D:
			var mmdd := _pop()
			date_month = int(mmdd / 100)
			date_day = mmdd % 100
			stage_command.emit("DATE_SET", [date_month, date_day])
		0x6E: stack.append(date_month * 100 + date_day)
		0x6F: stack.append(date_month)
		0x70: stack.append(date_day)
		0x71: stack.append(get_weekday())
		0x72:
			var hhmm := _pop()
			set_calendar_time(int(hhmm / 100),hhmm % 100)
			stage_command.emit("TIME_SET", [time_hour, time_minute])
		0x73: stack.append(time_hour * 100 + time_minute)
		0x74: stack.append(time_hour)
		0x75: stack.append(time_minute)
		0x76:
			var place := _pop()
			if place >= 0 and place <= 5: # 405904
				place_id = place
				stage_command.emit("PLACE_SET", [place_id])
		0x77:
			stack.append(place_id)
		# 4-Choice SelWin (exact vm_opcodes.c 0x78: pops c3, c2, c1, c0)
		0x78:
			var c3 := _pop()
			var c2 := _pop()
			var c1 := _pop()
			var c0 := _pop()
			var list := PackedStringArray([_get_str(c0), _get_str(c1), _get_str(c2), _get_str(c3)])
			active_choices = list
			waiting_choice = true
			_choice_wait_epoch += 1
			_choice_wait_pc = cur_pc
			_choice_wait_operands = PackedInt64Array([c0, c1, c2, c3])
			event_log.append({"op": "CHOICE", "choices": list})
			choice_presented.emit(list)
		# Extended HyScript Opcodes (exact vm_opcodes.c 0x79..0x98)
		# Resolve the actual media operation rather
		# than guessing the media type from the number of operands.
		0x79:
			waiting_media = Media.OPENING
			event_log.append({"op": "MOVIE", "id": 0})
			movie_triggered.emit(0)
		0x7A:
			var variant := _pop() if not stack.is_empty() else -1
			if variant < 0 or variant >= 4:
				halted = true
				vm_halted.emit("INVALID_ENDING_VARIANT")
				return true
			waiting_media = Media.ENDING
			event_log.append({"op": "ENDING", "id": variant})
			ending_triggered.emit(variant)
		0x7B:
			event_log.append({"op": "RETURN_TO_TITLE"})
			title_return_requested.emit()
			halted = true
			vm_halted.emit("RETURN_TO_TITLE")
		0x7C:
			var sid := _pop()
			waiting_rhythm = true
			pending_song_id = sid
			event_log.append({"op": "MUSICU", "song_id": sid})
			rhythm_triggered.emit(sid)
		0x7D:
			for i in range(map_enabled.size()):
				map_enabled[i] = false
		0x7E:
			for i in range(map_enabled.size()):
				map_enabled[i] = true
		0x7F:
			var enabled_v := _pop()
			var idx := _pop()
			if idx >= 0 and idx < map_enabled.size():
				map_enabled[idx] = (enabled_v != 0)
		0x80:
			waiting_map = true
			event_log.append({"op": "MAP", "mask": effective_map_mask()})
			map_triggered.emit()
		0x81:
			var delta_days := _pop()
			if _at_or_before_calendar_limit():
				_add_days(delta_days)
				_clamp_calendar_limit()
			stage_command.emit("DATE_SET", [date_month, date_day])
		0x82:
			var delta_mins := _pop()
			_add_minutes(delta_mins)
			stage_command.emit("TIME_SET", [time_hour, time_minute])
		0x84, 0x85:
			_shift_chars(1 if op == 0x84 else -1)
		0x86, 0x87, 0x88, 0x89:
			# Consume even a redundant command, but
			# never restart an in-flight panel slide on the same value.
			var immediate := _pop() != 0
			var enabled := op == 0x86 or op == 0x88
			if op <= 0x87 and screen_fx1 != enabled:
				screen_fx1 = enabled
				stage_command.emit("SCREEN_FX1", [enabled, immediate])
			elif op >= 0x88 and screen_fx2 != enabled:
				screen_fx2 = enabled
				stage_command.emit("SCREEN_FX2", [enabled, immediate])
		0x90:
			var track_id := _pop()
			if track_id >= 1 and track_id <= 20:
				event_log.append({"op": "UNLOCK_BGM", "id": track_id})
				bgm_unlocked.emit(track_id)
		0x91:
			_set_weather(_pop())
		0x92:
			stack.append(rain_intensity)
		0x93:
			var tier := _pop()
			if tier >= 0 and tier < 4: # 427117..42712D
				_set_weather(tier * 50)
		0x94:
			stack.append(_rain_tier())
		0x95:
			_set_weather(rain_intensity + _pop())
		0x96:
			_set_weather(rain_intensity - _pop())
		0x97, 0x98:
			# 4271F4 / 427294: delta in intensity units, crossing at least one tier.
			var amount := _pop()
			var tier := _rain_tier()
			if amount >= 0:
				if op == 0x97:
					_set_weather(255 if tier == 4 else maxi(rain_intensity + amount, (tier + 1) * 50))
				else:
					_set_weather(0 if tier == 0 else mini(rain_intensity - amount, tier * 50 - 1))
		_:
			unimplemented_opcodes.append(op)
			push_warning("[HyVM] UNIMPLEMENTED opcode 0x%02X @ pc=%d (script_id=%d)" % [op, cur_pc, script_id])
			return _fault(cur_pc, "UNIMPLEMENTED_OPCODE")
	return true


func run_steps(max_steps: int = 500, auto_click: bool = true, auto_choice: bool = true, hosted := false) -> int:
	var ran := 0
	while ran < max_steps and not halted:
		if pause_phase != Pause.NONE:
			if hosted or not auto_click:
				break
			# The explicit analysis driver may take over after a hosted stage.
			pause_phase = Pause.NONE
			pause_ticks = 0
			commit_pending_novel_text()
		if waiting_media != Media.NONE:
			# Only an unhosted analysis VM can fast-forward a media call.
			if not auto_click or movie_triggered.has_connections() or ending_triggered.has_connections():
				break
			waiting_media = Media.NONE
		if wait_timer_ms > 0:
			if auto_click:
				wait_timer_ms = 0
			else:
				break
		if revealing_text:
			if auto_click:
				revealing_text = false
			else:
				break
		if waiting_click:
			if auto_click:
				waiting_click = false
			else:
				break
		if waiting_choice:
			if auto_choice:
				submit_choice(0)
			else:
				break
		if waiting_rhythm:
			if auto_click:
				submit_rhythm_result(59)
			else:
				break
		if waiting_map:
			if not auto_click:
				break
			# Deterministic headless policy, not a native auto-choice.
			var mask := effective_map_mask()
			for tag in range(MAP_TAG_COUNT):
				if mask & (1 << tag):
					submit_map_choice(tag)
					break
		if not step(hosted):
			break
		ran += 1
		# 424A10 exits this dispatch batch; next batch resumes without input.
		if visibility_yield and not auto_click:
			break
	return ran


func get_weekday() -> int:
	# 0x71: 426970 -> 405414 -> 4052DC.
	if date_month < 1 or date_month > 12 or date_day < 1 or date_day > 31:
		return 0
	return (WEEKDAY_MONTH_OFFSETS[date_month - 1] + date_day + 1) % 7
