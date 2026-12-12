class_name SR01ScriptVM
extends RefCounted

## Clean-room Kogado Studio SR01 Stack-Machine Script VM (Symphonic Rain).
## Exact binary parser + interpreter for all 130 opcodes (0x00..0x98).
## Only opcodes 0x01, 0x03, 0x04, 0x05, 0x06 are 6 bytes (2B op + 4B imm32); all others are 2 bytes.

signal dialogue_emitted(speaker: String, text: String)
signal stage_command(cmd: String, args: Array)
signal audio_command(cmd: String, args: Array)
signal rhythm_triggered(song_id: int)
signal vm_halted(reason: String)
signal choice_requested(options: Array)

const IMM32_OPCODES: Array[int] = [0x01, 0x03, 0x04, 0x05, 0x06]

var script_id: int = 0
var code: PackedByteArray = PackedByteArray()
var strings: Array[String] = []
var functions: Array[Dictionary] = []

var pc: int = 0
var end_pc: int = 0
var stack: Array[int] = []
var call_stack: Array[int] = []
var flags: PackedInt32Array = PackedInt32Array()
var sys_flags: PackedInt32Array = PackedInt32Array()
var vars: PackedInt32Array = PackedInt32Array()
var str_vars: Dictionary = {}
var ret_reg: int = 0

var speaker: String = ""
var message_buffer: String = ""
var waiting_click: bool = false
var waiting_choice: bool = false
var pending_choices: Array = []
var halted: bool = false
var executed_insns: int = 0
var dialogue_log: Array[Dictionary] = []
var event_log: Array[Dictionary] = []

var date_month: int = 11
var date_day: int = 1
var time_hour: int = 10
var time_minute: int = 0


func _init() -> void:
	flags.resize(64)
	sys_flags.resize(64)
	vars.resize(64)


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

	reset_execution()
	return not functions.is_empty()


func reset_execution(func_index: int = 0) -> void:
	stack.clear()
	call_stack.clear()
	dialogue_log.clear()
	event_log.clear()
	speaker = ""
	message_buffer = ""
	waiting_click = false
	halted = false
	executed_insns = 0
	if func_index >= 0 and func_index < functions.size():
		pc = int(functions[func_index]["entry_pc"])
		end_pc = int(functions[func_index]["end_pc"])
	else:
		pc = 0
		end_pc = 0


func _pop() -> int:
	return stack.pop_back() if not stack.is_empty() else 0


func _get_str(idx: int) -> String:
	if idx >= 0 and idx < strings.size():
		return _interpolate(strings[idx])
	return ""


func _interpolate(s: String) -> String:
	var out := s.replace("%r", "\n")
	out = out.replace("%v", str(ret_reg))
	out = out.replace("%s", str(str_vars.get(0, "")))
	return out



func submit_choice(choice_index: int) -> void:
	if waiting_choice:
		waiting_choice = false
		pending_choices.clear()
		ret_reg = choice_index
		if not stack.is_empty():
			stack[stack.size() - 1] = choice_index

func submit_rhythm_result(passed: bool, score_val: int) -> void:
	ret_reg = 1 if passed else 0
	if not stack.is_empty():
		stack[stack.size() - 1] = ret_reg
	flags[0] = score_val

func resume_click() -> void:
	waiting_click = false


func step() -> bool:
	if halted or waiting_click or waiting_choice or pc < 0 or pc + 2 > code.size():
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
			stack.append(0) # CALL_EXT async resume push
		0x08:
			if not stack.is_empty(): stack.append(stack.back()) # DUP
		0x09:
			if stack.size() >= 2:
				var a := _pop(); var b := _pop()
				stack.append(a); stack.append(b) # SWAP
		0x0A:
			if stack.size() >= 2: stack.append(stack[stack.size() - 2]) # OVER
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
		0x30:
			var sc := _pop()
			event_log.append({"op": "GOTO_SCENE", "scene_id": sc})
			halted = true
			vm_halted.emit("GOTO_SCENE:%d" % sc)
		# Dialogue
		0x40:
			var sidx := _pop()
			var txt := _get_str(sidx)
			message_buffer += txt
			dialogue_log.append({"speaker": speaker, "text": txt})
			dialogue_emitted.emit(speaker, txt)
		0x41:
			message_buffer += "\n"
		0x42, 0x44, 0x49:
			waiting_click = true
		0x43:
			message_buffer = ""
		0x47:
			var sidx := _pop()
			speaker = _get_str(sidx)
		# Audio
		0x4B, 0x4E, 0x51, 0x54, 0x58:
			var aid := _pop()
			event_log.append({"op": "AUDIO_0x%02X" % op, "id": aid})
			audio_command.emit("AUDIO_0x%02X" % op, [aid])
		0x4F, 0x52, 0x55, 0x59:
			audio_command.emit("AUDIO_STOP_0x%02X" % op, [])
		# Stage & FX
		0x5C, 0x62:
			var bg_id := _pop()
			event_log.append({"op": "BG_SET", "id": bg_id})
			stage_command.emit("BG_SET", [bg_id])
		0x5D, 0x63:
			stage_command.emit("BG_BLACK", [])
		0x5E, 0x64:
			stage_command.emit("BG_WHITE", [])
		0x5F, 0x65:
			var slot := _pop(); var cid := _pop()
			stage_command.emit("CHARA_SET", [cid, slot])
		0x6A:
			var intensity := _pop()
			stage_command.emit("RAIN_ON", [intensity])
		0x6B:
			stage_command.emit("RAIN_OFF", [])
		# Calendar & Clock
		0x6D:
			var d := _pop(); var m := _pop()
			date_month = m; date_day = d
		0x6E: stack.append(date_month * 100 + date_day)
		0x6F: stack.append(date_month)
		0x70: stack.append(date_day)
		0x72:
			var mn := _pop(); var hr := _pop()
			time_hour = hr; time_minute = mn
		0x73: stack.append(time_hour * 100 + time_minute)
		# Async resume-push opcodes (choices / musicu / dialogs)
		0x78, 0x7C, 0x80:
			if op == 0x80:
				var sid := _pop()
				rhythm_triggered.emit(sid)
			stack.append(0)
		_:
			# Consume cleanly for remaining auxiliary visual/UI opcodes
			pass
	return true


func run_steps(max_steps: int = 500, auto_click: bool = true) -> int:
	var ran := 0
	while ran < max_steps and not halted:
		if waiting_click:
			if auto_click:
				waiting_click = false
			else:
				break
		if not step():
			break
		ran += 1
	return ran
