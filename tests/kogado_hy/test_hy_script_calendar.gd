extends SceneTree
## Asset-free product chronology through the VM and a portable/native save.

class ProbePlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

class ScriptProvider extends RefCounted:
	var image: PackedByteArray
	func has_entry(name: String) -> bool:
		return name == "scr0001"
	func read_entry(_name: String) -> PackedByteArray:
		return image

var failures := 0

func _expect(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ",label)

func _ins(opcode: int, operand: int) -> PackedByteArray:
	var raw := PackedByteArray([1,0,0,0,0,0,opcode,0])
	raw.encode_s32(2,operand)
	return raw

func _script(body: PackedByteArray, authored: PackedByteArray) -> PackedByteArray:
	var raw := PackedByteArray()
	raw.resize(66)
	raw.encode_u32(0,0x31305253)
	raw.encode_u32(8,1)
	raw.encode_u32(12,0x76543210)
	raw.encode_u32(28,52)
	raw.encode_u32(32,body.size()+14)
	raw.encode_u32(36,1)
	raw.encode_u32(40,body.size()+66)
	raw.encode_u32(44,authored.size()+3)
	raw.encode_u32(48,1)
	raw.encode_u32(52,body.size()+14)
	raw.encode_u16(56,2)
	raw.encode_u32(60,body.size())
	raw[64]=0x41
	raw.append_array(body)
	var length := PackedByteArray([0,0])
	length.encode_u16(0,authored.size()+3)
	raw.append_array(length)
	raw.append_array(authored)
	raw.append(0)
	return raw

func _initialize() -> void:
	call_deferred("_run")

## Reference the independently materialized predecessor; unlike the
## production stream this stores the CP932 staging buffer before splitting.
static func _lead(b: int) -> bool:
	return (b >= 0x81 and b <= 0x9f) or (b >= 0xe0 and b <= 0xfc)

static func _materialized_units(raw: PackedByteArray) -> int:
	# 424FC0 strips single-byte ASCII formatting whitespace. 405E58
	# bounds the resulting buffer at 255 bytes without splitting a pair.
	# Native % substitutions depend on the live VM; do not use translated
	# glyph counts as a surrogate for those not-yet-modeled substitutions.
	var normalized := PackedByteArray()
	var i := 0
	while i < raw.size():
		var b := raw[i]
		if b == 0:
			break
		var width := 2 if _lead(b) and i + 1 < raw.size() else 1
		if width == 1 and b in [0x20,0x09,0x0a,0x0d]:
			i += 1
			continue
		if width == 1 and b == 0x25:
			if i + 1 < raw.size() and raw[i + 1] in [0x72,0x76,0x73]:
				return 0
			i += 1
			continue
		if normalized.size() + width > 255:
			break
		normalized.append(b)
		if width == 2:
			normalized.append(raw[i + 1])
		i += width

	# 427324 consumes literal \n/\p first; 427549 makes a segment
	# beginning with CP932 81 79 instant; 4275CE divides bytes by two.
	var start := 0
	var units := 0
	i = 0
	while i < normalized.size():
		var b := normalized[i]
		if b == 0x5c and i + 1 < normalized.size() and normalized[i + 1] in [0x6e,0x70]:
			units += _segment_units(normalized,start,i)
			i += 2
			start = i
		else:
			i += 2 if _lead(b) and i + 1 < normalized.size() else 1
	return units + _segment_units(normalized,start,normalized.size())

static func _segment_units(raw: PackedByteArray, first: int, end: int) -> int:
	if end - first >= 2 and raw[first] == 0x81 and raw[first + 1] == 0x79:
		return 0
	return (end - first) >> 1


func _stream_controls() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x4275e8
	var tokens: Array[PackedByteArray] = [
		PackedByteArray([0x81,0x40]), PackedByteArray([0x83,0x5c]),
		PackedByteArray([0x81,0x79]), PackedByteArray([0x41]),
		PackedByteArray([0x5c,0x6e]), PackedByteArray([0x5c,0x70]),
		PackedByteArray([0x5c,0x20,0x6e]), PackedByteArray([0x5c,0x25,0x6e]),
		PackedByteArray([0x5c,0x5c,0x70]), PackedByteArray([0x6e]),
		PackedByteArray([0x20,0x09,0x0d,0x0a]), PackedByteArray([0x25,0x41]),
	]
	for length in [0,1,2,3,249,250,251,252,253,254,255,256,257,258]:
		for suffix in tokens + [PackedByteArray([0x81]), PackedByteArray([0,0x41]),
				PackedByteArray([0x25,0x76]),PackedByteArray([0x25,0x72]),PackedByteArray([0x25,0x73])]:
			var raw := PackedByteArray()
			raw.resize(length)
			raw.fill(0x41)
			raw.append_array(suffix)
			_expect(HyScriptCalendar.text_units(raw) == _materialized_units(raw),
				"exact byte cap and single-byte/double-byte token boundary")
	for trial in range(900):
		var raw := PackedByteArray()
		for _token in range(rng.randi_range(0,230)):
			raw.append_array(tokens[rng.randi_range(0,tokens.size()-1)])
		if trial % 4 == 0:
			raw.insert(rng.randi_range(0,raw.size()),0)
		_expect(HyScriptCalendar.text_units(raw) == _materialized_units(raw),
			"stream matches materialized source oracle, mixed/odd/instant/escaped rows")


func _pure() -> void:
	_stream_controls()
	var calendar := HyScriptCalendar
	_expect(calendar.text_units(PackedByteArray([0x81,0x40,0x83,0x5c,0x6e])) == 2,
		"CP932 trail 5C is not a literal escape")
	_expect(calendar.text_units(PackedByteArray([0x81,0x79,0x81,0x40,0x5c,0x6e,0x81,0x40])) == 1,
		"8179 instant segment does not cancel the following row")
	_expect(calendar.text_units(" A B\\pD \\nEFG".to_ascii_buffer()) == 2,
		"strip formatting whitespace and round by original segment, not aggregate")
	var full := PackedByteArray([0x81,0x40])
	var over := PackedByteArray()
	for _i in range(130):
		over.append_array(full)
	_expect(calendar.text_units(over) == 127,"bound 255-byte staged buffer on CP932 boundary")
	var vm := SR01ScriptVM.new()
	vm.date_month=12
	vm.date_day=31
	vm.set_calendar_time(23,59)
	vm._add_script_time(59999)
	_expect(vm._calendar_now()==Vector4i(12,31,23,59) and vm.calendar_remainder_ms==59999,
		"subminute wait does not prematurely roll the date")
	vm._add_script_time(1)
	_expect(vm._calendar_now()==Vector4i(1,1,0,0) and vm.calendar_remainder_ms==0,
		"midnight/year rollover")
	vm._add_script_time(-1)
	_expect(vm._calendar_now()==Vector4i(12,31,23,59) and vm.calendar_remainder_ms==59999,
		"signed negative duration carries backwards")
	vm.calendar_limit=Vector4i(1,1,0,0)
	vm._add_script_time(120001)
	_expect(vm._calendar_now()==vm.calendar_limit and vm.calendar_remainder_ms==0,
		"Nov→Oct cap clamps across December→January, clearing remainder")
	vm._add_script_time(59)
	_expect(vm.calendar_remainder_ms==59,"subminute time at the exact cap is still representable")
	vm.code=_ins(0x82,1)
	vm.pc=0
	vm.step()
	vm.step()
	_expect(vm._calendar_now()==vm.calendar_limit and vm.calendar_remainder_ms==0,
		"explicit relative minute uses cap as native")
	vm.code=_ins(0x72,1230)
	vm.calendar_remainder_ms=23999
	vm.pc=0
	vm.step()
	vm.step()
	_expect(vm.time_hour==12 and vm.time_minute==30 and vm.calendar_remainder_ms==0,
		"explicit absolute time clears old fraction")
	vm.code=_ins(0x6d,1101)
	vm.calendar_remainder_ms=1234
	vm.pc=0
	vm.step()
	vm.step()
	_expect(vm.date_month==11 and vm.date_day==1 and vm.calendar_remainder_ms==1234,
		"explicit date leaves time fraction unchanged")
	vm.code=_ins(0x81,90)
	vm.pc=0
	vm.step()
	vm.step()
	_expect(vm._calendar_now()==vm.calendar_limit and vm.calendar_remainder_ms==0,
		"explicit relative day uses native calendar cap")
	# 0x72 and scene admission call the same absolute clock setter.
	# The actual authored dl10 HHMM=9030 inherits hour and sets minute 30.
	vm.set_calendar_time(17,45)
	for row in [[9030,17,30],[1261,12,30],[0,0,0]]:
		vm.code=_ins(0x72,row[0])
		vm.pc=0
		vm.calendar_remainder_ms=4321
		vm.step()
		vm.step()
		_expect(vm._calendar_now()==Vector4i(1,1,row[1],row[2]) and vm.calendar_remainder_ms==0,
			"absolute TIME %d independently applies legal components and does not touch date" % row[0])

	var civil := SR01ScriptVM.new()
	civil.date_month = 11
	civil.date_day = 1
	civil._add_days(HyScriptCalendar.YEAR_DAYS * 1000000000 + 1)
	_expect(civil._calendar_now() == Vector4i(11, 2, 0, 0), "huge day deltas fold in the authored year")
	civil._add_minutes(-HyScriptCalendar.YEAR_MINUTES * 1000000000 - 1)
	_expect(civil._calendar_now() == Vector4i(11, 1, 23, 59), "signed huge minute carry is exact")
	civil.set_calendar_time(0, 0)
	civil.calendar_limit = Vector4i(11, 2, 12, 0)
	civil._add_script_time(-1)
	_expect(civil._calendar_now() == civil.calendar_limit and civil.calendar_remainder_ms == 0,
		"backward November wrap reaches the first forbidden minute and clears the remainder")
	civil.date_month = 10
	civil.date_day = 31
	civil.set_calendar_time(23, 59)
	civil.calendar_limit = Vector4i(10, 31, 23, 59)
	civil._add_script_time(60001)
	_expect(civil._calendar_now() == Vector4i(11, 1, 0, 0) and civil.calendar_remainder_ms == 1,
		"no minute is forbidden at the inclusive cycle-end cap")

	civil.calendar_limit = Vector4i.ZERO
	civil.date_month = 2
	civil.date_day = 28
	civil._add_days(1)
	_expect(civil._calendar_now() == Vector4i(2, 29, 0, 0), "authored February includes leap day")
	civil._add_days(1)
	_expect(civil._calendar_now() == Vector4i(3, 1, 0, 0), "leap day rolls into March")
	civil._add_days(-1)
	_expect(civil._calendar_now() == Vector4i(2, 29, 0, 0), "negative carry restores the leap day")


func _run() -> void:
	_pure()
	var authored := PackedByteArray([0x81,0x40,0x81,0x40,0x81,0x40])
	var code := _ins(0x40,1)
	code.append_array(PackedByteArray([0x49,0]))
	code.append_array(_ins(0x48,59000))
	code.append_array(PackedByteArray([0x49,0,0x00,0]))
	var image := _script(code,authored)
	var vm := SR01ScriptVM.new()
	_expect(vm.load_script(image),"generated script parses")
	vm.strings[1]="这是长度不同的替换译文".repeat(30)
	vm.text_speed=60
	vm.novel_mode=true
	vm.message_visible=false
	vm.date_month=11
	vm.date_day=27
	vm.set_calendar_time(18,0)
	_expect(vm.step(true) and vm.step(true) and vm.pause_phase==vm.Pause.NOVEL_IN
		and vm.pending_novel_text!=null and vm.calendar_remainder_ms==0,
		"hidden Novel queues timed text without charging before panel commitment")
	vm.commit_pending_novel_text()
	_expect(vm.calendar_remainder_ms==1500 and vm.message_buffer==vm.strings[1],
		"commit charges three authored CP932 cells, not changed translation length")
	vm.commit_pending_novel_text()
	vm.complete_authored_text()
	_expect(vm.calendar_remainder_ms==1500,"repeated commit/reveal release cannot double-charge")
	var instant := SR01ScriptVM.new()
	_expect(instant.load_script(image),"instant script parses")
	instant.text_speed=0
	instant.step()
	instant.step()
	_expect(instant.calendar_remainder_ms==0 and instant.revealing_text,"zero native speed never charges text")

	var provider := ScriptProvider.new()
	provider.image=image
	var p:=ProbePlayer.new()
	p.vfs.mount_provider("Script",provider)
	p.saves.configure("calendar_probe_%d" % OS.get_process_id(),"user://regression")
	p.engine.bind_core(p.vfs,p.clock,null,p.input_bus,p.saves)
	p.engine.codec=ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm=SR01ScriptVM.new()
	p._connect_vm_signals()
	_expect(p.start_new_game("scr0001"),"production Player boots generated script")
	vm=p.engine.vm
	_expect(vm.calendar_remainder_ms==900,"initial automatic charge follows script speed, not UI settings")
	vm.date_month=11
	vm.date_day=27
	vm.time_hour=18
	vm.calendar_remainder_ms=1500
	vm.calendar_limit=Vector4i(11,27,18,7)
	_expect(vm.revealing_text and p.save_slot(0)==OK,"portable save during already-committed text")
	var blob:=p.saves.read_bytes("SR00.sav")
	var portable:=HySaveFormat.unpack_checkpoint(blob)
	var decoded:=HySaveFormat.parse_slot(p.engine.codec,portable.native_slot)
	_expect(decoded.calendar_remainder_ms==1500 and decoded.calendar_limit==vm.calendar_limit,
		"roundtrip native SR10 chronology bytes inside portable payload")
	_expect(p.load_slot(0),"production Player loads portable checkpoint")
	vm=p.engine.vm
	_expect(vm.revealing_text and vm.calendar_remainder_ms==1500,
		"load of visible reveal restores an already-charged fraction")
	p._process(1.0)
	_expect(vm.waiting_click and vm.calendar_remainder_ms==1500,
		"continuation of reveal does not reapply timing")
	p.advance_or_confirm()
	_expect(vm.pause_phase==vm.Pause.TIMER and vm.time_minute==1 and vm.calendar_remainder_ms==500,
		"TIMER adds literal 59000 on dispatch, before wallclock delivery")
	p._advance_script_pause(1.0/30.0,true)
	_expect(vm.pause_phase==vm.Pause.RELEASED and vm.time_minute==1 and vm.calendar_remainder_ms==500,
		"fast skip releases the timer without re-adding or removing authored input time")
	p._advance_script_pause(1.0/30.0,false)
	p._step_vm_until_pause()
	_expect(vm.waiting_click and vm.time_minute==1 and vm.calendar_remainder_ms==500,
		"release pickup leaves the logical clock unchanged")
	var wait_pc := vm.pc
	var legacy:=HySaveFormat.build_slot(p.engine.codec,11,27,18,1,100,1,wait_pc,{},
		{"script_checksum":vm.script_checksum,"scene_alias":"scr0001"})
	var legacy_state:=HySaveFormat.parse_slot(p.engine.codec,legacy)
	_expect(legacy_state.calendar_limit==Vector4i.ZERO and legacy_state.calendar_remainder_ms==0,
		"old zero-filled native/Urgal metadata remains readable")
	_expect(p.saves.write_bytes_atomic("SR02.sav",legacy)==OK and p.load_slot(2)
		and p.engine.vm.calendar_remainder_ms==0 and p.engine.vm.calendar_limit==Vector4i.ZERO,
		"legacy bare native wait imports without retrospective accrual")
	var native:=HySaveFormat.build_slot(p.engine.codec,11,27,18,1,100,1,wait_pc,{},
		{"script_checksum":vm.script_checksum,"scene_alias":"scr0001",
		 "calendar_remainder_ms":32100,"calendar_limit":Vector4i(11,27,18,7)})
	_expect(p.saves.write_bytes_atomic("SR03.sav",native)==OK and p.load_slot(3)
		and p.engine.vm.calendar_remainder_ms==32100 and p.engine.vm.calendar_limit==Vector4i(11,27,18,7),
		"bare native import restores existing fractional time and authored cap")
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	if p.audio_mgr.get_parent() == null:
		p.audio_mgr.free()
	p.free()
	print("SCRIPT_CALENDAR failures=",failures)
	quit(1 if failures else 0)
