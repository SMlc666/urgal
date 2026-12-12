class_name SR01ScriptVM
extends RefCounted

## Kogado Hy / Symphonic Rain SR01 Stack Virtual Machine (100% vm_opcodes.c-faithful).
## Matches exact SR.exe stack pop counts, FUN_004276d8 3-slot character auto-shift,
## 4-choice SelWin (0x78), Novel mode (0x46), packed Date/Time (0x6D/0x72),
## BGM/SE/Voice/Env audio channels (0x4B..0x5B), and pending/commit stage transitions.

signal dialogue_emitted(speaker: String, text: String)
signal choice_presented(choices: PackedStringArray)
signal stage_command(cmd: String, args: Array)
signal audio_command(cmd: String, args: Array)
signal scene_requested(script_name: String)
signal rhythm_triggered(song_id: int)
signal map_triggered()
signal ending_triggered(ending_id: int)
signal vm_halted(reason: String)

const IMM32_OPCODES: Array[int] = [0x01, 0x03, 0x04, 0x05, 0x06]

var script_id: int = 0
var code: PackedByteArray = PackedByteArray()
var strings: PackedStringArray = PackedStringArray()
var functions: Array[Dictionary] = []

var pc: int = 0
var stack: Array[int] = []
var call_stack: Array[int] = []
var ret_reg: int = 0

var flags: PackedInt32Array = PackedInt32Array()
var sys_flags: PackedInt32Array = PackedInt32Array()
var vars: PackedInt32Array = PackedInt32Array()
var str_vars: Dictionary = {}

# Runtime AVG state (mirrors SR.exe globals DAT_005e13b4..DAT_005e183c)
var halted: bool = false
var waiting_click: bool = false
var waiting_choice: bool = false
var waiting_rhythm: bool = false
var waiting_map: bool = false
var pending_song_id: int = -1
var wait_timer_ms: int = 0
var active_choices: PackedStringArray = PackedStringArray()
var novel_mode: bool = false
var speaker: String = ""
var message_buffer: String = ""
var pending_voice_id: int = -1

# Pending & committed stage state (exact FUN_004276d0 / FUN_004276d8)
var pending_bg: int = -1          # -1=none, -2=black, -3=white, >=0=srbg###
var pending_chars: Array[int] = [-1, -1, -1] # [Left=0, Center=1, Right=2]
var active_bg: int = -1
var active_chars: Array[int] = [-1, -1, -1]
var _char_shift_mode: int = 0     # DAT_005e13d0
var rain_active: bool = false
var rain_level: int = 0

var date_month: int = 0
var date_day: int = 0
var time_hour: int = 0
var time_minute: int = 0

var executed_insns: int = 0
var dialogue_log: Array[Dictionary] = []
var event_log: Array[Dictionary] = []


func _init() -> void:
	flags.resize(512)
	sys_flags.resize(512)
	vars.resize(512)


func load_script(data: PackedByteArray) -> bool:
	if data.size() < 52:
		return false
	if data.slice(0, 4).get_string_from_ascii() != "SR01":
		return false

	script_id = data.decode_u32(8)
	var code_off := data.decode_u32(28)
	var code_size := data.decode_u32(32)
	var func_cnt := data.decode_u32(36)
	var str_off := data.decode_u32(40)
	var str_size := data.decode_u32(44)
	var str_cnt := data.decode_u32(48)

	code = data.slice(code_off, code_off + code_size)

	# Parse 1-based Shift-JIS string table via UrgalCp932Decoder
	strings.clear()
	strings.append("")
	if str_size > 0 and str_off + str_size <= data.size():
		var pos := str_off
		for _i in range(str_cnt):
			if pos + 2 > str_off + str_size:
				break
			var slen := data.decode_u16(pos)
			var raw_s := data.slice(pos + 2, pos + slen)
			var nul := raw_s.find(0)
			if nul >= 0:
				raw_s = raw_s.slice(0, nul)
			strings.append(UrgalCp932Decoder.decode(raw_s))
			pos += slen

	# Parse function headers inside code section
	functions.clear()
	var fpos := 0
	for _i in range(func_cnt):
		if fpos + 12 > code.size():
			break
		var ftotal := code.decode_u32(fpos)
		var fnlen := code.decode_u16(fpos + 4)
		var fcodelen := code.decode_u32(fpos + 8)
		var raw_fn := code.slice(fpos + 12, fpos + 12 + fnlen)
		var nul := raw_fn.find(0)
		if nul >= 0:
			raw_fn = raw_fn.slice(0, nul)
		var fname := UrgalCp932Decoder.decode(raw_fn)
		functions.append({
			"name": fname,
			"header_pc": fpos,
			"entry_pc": fpos + 12 + fnlen,
			"end_pc": fpos + ftotal,
			"code_len": fcodelen,
		})
		fpos += ftotal

	reset_execution(0)
	return not functions.is_empty()


func reset_execution(func_index: int = 0) -> void:
	pc = int(functions[func_index]["entry_pc"]) if (func_index >= 0 and func_index < functions.size()) else 0
	stack.clear()
	call_stack.clear()
	ret_reg = 0
	halted = false
	waiting_click = false
	waiting_choice = false
	waiting_rhythm = false
	waiting_map = false
	pending_song_id = -1
	wait_timer_ms = 0
	active_choices = PackedStringArray()
	novel_mode = false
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
	executed_insns = 0
	dialogue_log.clear()
	event_log.clear()


func _pop() -> int:
	if stack.is_empty():
		return 0
	return stack.pop_back()


func _get_str(idx: int) -> String:
	if idx < 0 or idx >= strings.size():
		return ""
	return _interpolate(strings[idx])


func _interpolate(s: String) -> String:
	if not s.contains("$"):
		return s
	var out := s
	for k in str_vars.keys():
		out = out.replace("$s%d" % int(k), String(str_vars[k]))
	return out


func submit_choice(choice_index: int) -> void:
	if not waiting_choice:
		return
	waiting_choice = false
	active_choices = PackedStringArray()
	ret_reg = choice_index
	stack.append(choice_index)


func submit_rhythm_result(passed: bool, score_val: int) -> void:
	waiting_rhythm = false
	pending_song_id = -1
	ret_reg = 1 if passed else 0
	stack.append(ret_reg)
	flags[0] = score_val


func submit_map_choice(place_id: int) -> void:
	waiting_map = false
	ret_reg = place_id
	stack.append(place_id)


func resume_click() -> void:
	waiting_click = false


func tick_wait(delta_ms: int) -> void:
	if wait_timer_ms > 0:
		wait_timer_ms = maxi(0, wait_timer_ms - delta_ms)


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


func _commit_stage(transition_type: int) -> void:
	active_bg = pending_bg
	active_chars = pending_chars.duplicate()
	event_log.append({"op": "STAGE_DRAW", "bg": active_bg, "chars": active_chars.duplicate(), "trans": transition_type})
	stage_command.emit("STAGE_DRAW", [active_bg, active_chars.duplicate(), transition_type])


func step() -> bool:
	if halted or waiting_click or waiting_choice or wait_timer_ms > 0 or pc < 0 or pc + 2 > code.size():
		return false

	var op := code.decode_u16(pc)
	var imm := 0
	var next_pc := pc + 2
	if op in IMM32_OPCODES:
		if pc + 6 > code.size():
			halted = true
			return false
		imm = code.decode_s32(pc + 2)
		next_pc = pc + 6

	executed_insns += 1
	var cur_pc := pc
	pc = next_pc

	match op:
		0x00: pass # NOP
		0x01: stack.append(imm) # PUSH
		0x02: _pop() # POP
		0x03: pc = cur_pc + imm # JMP
		0x04:
			if _pop() == 0:
				pc = cur_pc + imm # JZ
		0x05:
			if _pop() != 0:
				pc = cur_pc + imm # JNZ
		0x06:
			call_stack.append(next_pc)
			pc = cur_pc + imm # CALL_REL
		0x07:
			var _target := _pop()
			stack.append(0) # CALL_EXT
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
			else:
				pc = call_stack.pop_back()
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
			if idx >= 0 and idx < sys_flags.size(): sys_flags[idx] = val
		0x23:
			var idx := _pop()
			stack.append(sys_flags[idx] if (idx >= 0 and idx < sys_flags.size()) else 0)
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
		# Scene jump (0x30 pops string index of next script, e.g. "scr0002")
		0x30:
			var sidx := _pop()
			var sc_name := _get_str(sidx)
			event_log.append({"op": "GOTO_SCENE", "script": sc_name})
			scene_requested.emit(sc_name)
			halted = true
			vm_halted.emit("GOTO_SCENE:" + sc_name)
		# Dialogue & Novel Mode (exact vm_opcodes.c 0x40..0x4A)
		0x40:
			var sidx := _pop()
			var txt := _get_str(sidx)
			if not message_buffer.is_empty() and not message_buffer.ends_with("\n"):
				message_buffer += "\n"
			message_buffer += txt
			dialogue_log.append({"speaker": speaker, "text": txt, "voice_id": pending_voice_id})
			dialogue_emitted.emit(speaker, txt)
			waiting_click = true
		0x41:
			message_buffer += "\n"
		0x42, 0x44, 0x49:
			waiting_click = true
		0x43:
			message_buffer = ""
		0x45:
			var vid := _pop()
			if vid >= 0 and vid <= 3000:
				pending_voice_id = vid
		0x46:
			var nm := _pop() != 0
			if nm != novel_mode:
				novel_mode = nm
				message_buffer = ""
				stage_command.emit("NOVEL_MODE", [novel_mode])
		0x47:
			var _v1 := _pop()
			var _v2 := _pop()
		0x48:
			var ms := _pop()
			wait_timer_ms = maxi(0, ms)
		0x4A:
			var _v := _pop()
		# Audio (exact vm_opcodes.c 0x4B..0x5B)
		0x4B:
			var bgm_id := _pop()
			event_log.append({"op": "BGM_PLAY", "id": bgm_id})
			audio_command.emit("BGM_PLAY", [bgm_id])
		0x4C:
			var fade_ms := _pop()
			audio_command.emit("BGM_STOP", [fade_ms])
		0x4D:
			var _a := _pop(); var _b := _pop()
		0x4E:
			var loop_flag := _pop(); var se_id := _pop()
			event_log.append({"op": "SE_LOOP", "id": se_id, "flag": loop_flag})
			audio_command.emit("SE_LOOP", [se_id, loop_flag != 0])
		0x4F, 0x52:
			var fade_ms := _pop()
			audio_command.emit("SE_STOP", [fade_ms])
		0x50, 0x53, 0x56, 0x5A:
			var _v := _pop()
		0x51:
			var flag := _pop(); var se_id := _pop()
			event_log.append({"op": "SE_ONCE", "id": se_id, "flag": flag})
			audio_command.emit("SE_ONCE", [se_id, flag != 0])
		0x54:
			var voice_id := _pop()
			pending_voice_id = voice_id
			event_log.append({"op": "VOICE_PLAY", "id": voice_id})
			audio_command.emit("VOICE_PLAY", [voice_id])
		0x55:
			audio_command.emit("VOICE_STOP", [])
		0x57, 0x5B:
			var _a := _pop(); var _b := _pop()
		0x58:
			var flag := _pop(); var env_id := _pop()
			event_log.append({"op": "ENV_PLAY", "id": env_id, "flag": flag})
			audio_command.emit("ENV_PLAY", [env_id, flag != 0])
		0x59:
			var fade_ms := _pop()
			audio_command.emit("ENV_STOP", [fade_ms])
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
			_commit_stage(trans)
		0x66:
			var trans := _pop(); var slot := _pop()
			_stage_set_char(-1, slot)
			stage_command.emit("CHARA_CLEAR", [slot])
			_commit_stage(trans)
		0x67, 0x68:
			pass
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
			var _v := _pop()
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
			time_hour = int(hhmm / 100)
			time_minute = hhmm % 100
			stage_command.emit("TIME_SET", [time_hour, time_minute])
		0x73: stack.append(time_hour * 100 + time_minute)
		0x74: stack.append(time_hour)
		0x75: stack.append(time_minute)
		0x76: var _v76 := _pop()
		0x77: stack.append(0)
		# 4-Choice SelWin (exact vm_opcodes.c 0x78: pops c3, c2, c1, c0)
		0x78:
			var s3 := _get_str(_pop())
			var s2 := _get_str(_pop())
			var s1 := _get_str(_pop())
			var s0 := _get_str(_pop())
			var list := PackedStringArray()
			for s in [s0, s1, s2, s3]:
				if not s.is_empty():
					list.append(s)
			active_choices = list
			waiting_choice = true
			event_log.append({"op": "CHOICE", "choices": list})
			choice_presented.emit(list)
		0x7A: var _v7a := _pop()
		0x7C:
			var sid := _pop()
			waiting_rhythm = true
			pending_song_id = sid
			event_log.append({"op": "MUSICU", "song_id": sid})
			rhythm_triggered.emit(sid)
		0x7F:
			var _a := _pop(); var _b := _pop()
		0x80:
			waiting_map = true
			event_log.append({"op": "MAP"})
			map_triggered.emit()
		0x81, 0x82, 0x83, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x8C, 0x8E, 0x90, 0x91, 0x93, 0x95, 0x96, 0x97, 0x98:
			var _v := _pop()
		0x92, 0x94:
			stack.append(0)
		_:
			pass
	return true


func run_steps(max_steps: int = 500, auto_click: bool = true, auto_choice: bool = true) -> int:
	var ran := 0
	while ran < max_steps and not halted:
		if wait_timer_ms > 0:
			if auto_click:
				wait_timer_ms = 0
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
				submit_rhythm_result(true, 0)
			else:
				break
		if waiting_map:
			if auto_click:
				submit_map_choice(0)
			else:
				break
		if not step():
			break
		ran += 1
	return ran


func get_weekday() -> int:
	## Sakamoto's algorithm for Symphonic Rain's Piova calendar (0=Sun..6=Sat).
	if date_month < 1 or date_month > 12 or date_day < 1 or date_day > 31:
		return 0
	var y := 2004
	var m := date_month
	var d := date_day
	const T := [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
	if m < 3:
		y -= 1
	return (y + int(y / 4) - int(y / 100) + int(y / 400) + T[m - 1] + d) % 7
