extends SceneTree

## Evidence-driven architectural verification test for Generic Kogado Hy Engine Core:
## 1. Generic HyPack v3 probe without SR.pak
## 2. Script/Scene binary table (228 entries: "a01" -> scr0001, "t01" -> scr0109)
## 3. Da Capo / Al Fine routing uses the side selector, independently of Music
## 4. Rhythm 0x7C decoding (val % 100 / val / 100) + ZERO silent fallback on missing SR11
## 5. HyScript VM extended opcodes 0x76..0x98 + explicit unknown opcode tracking
## 6. Corrupt save slot rejected cleanly (bool(parsed.get("ok", false)))
## 7. Generic TPF0 DFM form loader (HyDfmLoader) parsing all 19 SR.exe forms & THyRGB* rects
## 8. Sreffect exact rain particle loop (HyRainEffect) 2-layer additive 0x202020 & (tier*64+64)/5
## 9. TEndingUnit data-driven timeline (HyEndingTimeline) 6060+32 ticks, scroll_y, bg_alpha, 256/480 particles

var _failures: int = 0


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		push_error("FAIL: " + msg)
		print("FAIL: " + msg)
		_failures += 1
	else:
		print("PASS: " + msg)


func _build_synthetic_sr01(code_bytes: PackedByteArray) -> PackedByteArray:
	var fname := "main".to_ascii_buffer(); fname.append(0)
	var func_total := 12 + fname.size() + code_bytes.size()
	var code_sec := PackedByteArray()
	code_sec.resize(12)
	code_sec.encode_u32(0, func_total)
	code_sec.encode_u16(4, fname.size())
	code_sec.encode_u32(8, code_bytes.size())
	code_sec.append_array(fname)
	code_sec.append_array(code_bytes)

	var hdr := PackedByteArray()
	hdr.resize(52)
	hdr.fill(0)
	var magic := "SR01".to_ascii_buffer()
	for i in range(4):
		hdr[i] = magic[i]
	hdr.encode_u32(8, 999)
	hdr.encode_u32(28, 52)
	hdr.encode_u32(32, code_sec.size())
	hdr.encode_u32(36, 1)
	hdr.encode_u32(40, 52 + code_sec.size())
	hdr.encode_u32(44, 0)
	hdr.encode_u32(48, 0)
	hdr.append_array(code_sec)
	return hdr


func _push_imm(buf: PackedByteArray, val: int) -> void:
	var p := buf.size()
	buf.resize(p + 6)
	buf.encode_u16(p, 0x01)
	buf.encode_s32(p + 2, val)


func _emit_op(buf: PackedByteArray, op: int) -> void:
	var p := buf.size()
	buf.resize(p + 2)
	buf.encode_u16(p, op)


func _init() -> void:
	# Distinguish the two single-bit profiles, not only fresh and all-unlocked.
	var side_profile := SrTitleProfile.new()
	for bits in [{}, {0x3C: true}, {0x3D: true}, {0x3C: true, 0x3D: true}]:
		_assert(side_profile.is_side_unlocked("dacapo", bits), "Da Capo remains available")
		_assert(side_profile.should_show_title_side_selector(bits) == bits.has(0x3D)
			and side_profile.is_side_unlocked("alfine", bits) == bits.has(0x3D),
			"Al Fine follows the side selector, not Music: %s" % str(bits))
		_assert(side_profile.is_title_music_visible(bits) == bits.has(0x3C), "Music is independent of SideWin")
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir.is_empty():
		sr_dir = OS.get_environment("URGAL_SR_DIR")

	# 1. Generic HyPack v3 detection WITHOUT SR.pak
	var tmp_dir := OS.get_cache_dir().path_join("hy_generic_probe_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var f := FileAccess.open(tmp_dir + "/CustomGame.pak", FileAccess.WRITE)
	var hdr_b := "HyPack".to_ascii_buffer(); hdr_b.append_array(PackedByteArray([0, 0, 3, 0, 0, 0])); f.store_buffer(hdr_b)
	f.close()

	var eng := UrgalKogadoHyEngine.new()
	var probe_generic := eng.probe_game_dir(tmp_dir)
	_assert(bool(probe_generic.get("matched", false)), "Generic HyPack dir matched without SR.pak")
	_assert(String(probe_generic.get("game_id", "")) == "generic_kogado_hy", "Generic dir uses generic_kogado_hy profile")
	_assert(absf(float(probe_generic.get("confidence", 0.0)) - 0.75) < 0.01, "Generic HyPack dir confidence == 0.75")
	DirAccess.remove_absolute(tmp_dir + "/CustomGame.pak")
	DirAccess.remove_absolute(tmp_dir)

	# 2. SrTitleProfile rhythm trigger decoding
	var prof := SrTitleProfile.new()
	var r101 := prof.decode_rhythm_trigger(101)
	_assert(String(r101.get("song_code", "")) == "SR01" and int(r101.get("mode", -1)) == 1, "decode_rhythm_trigger(101) -> SR01, mode=1")
	var r12 := prof.decode_rhythm_trigger(12)
	_assert(String(r12.get("song_code", "")) == "SR12" and int(r12.get("mode", -1)) == 0, "decode_rhythm_trigger(12) -> SR12, mode=0")

	# 3. VM Extended Opcodes 0x76..0x98 + unknown opcode warning
	var code := PackedByteArray()
	_push_imm(code, 5); _emit_op(code, 0x76)          # highest valid place, 405904
	_push_imm(code, 7); _emit_op(code, 0x76)          # out of range: ignored
	_emit_op(code, 0x77)                               # GET_PLACE_ID() -> 5
	_emit_op(code, 0x7D)                               # MAP_DISABLE_ALL
	_push_imm(code, 3); _push_imm(code, 1); _emit_op(code, 0x7F) # MAP_SET(3, true)
	_push_imm(code, 1130); _emit_op(code, 0x6D)        # DATE 11/30
	_push_imm(code, 2); _emit_op(code, 0x81)           # ADD_DAYS(2) -> 12/02
	_push_imm(code, 2330); _emit_op(code, 0x72)        # TIME 23:30
	_push_imm(code, 45); _emit_op(code, 0x82)          # ADD_MINUTES(45) -> 12/03 00:15
	_push_imm(code, 65); _emit_op(code, 0x83)          # SET_RAIN_VOL_PCT(65)
	_push_imm(code, 120); _emit_op(code, 0x91)         # RAIN_SET_INTENSITY(120)
	_push_imm(code, 30); _emit_op(code, 0x95)          # RAIN_ADD(30) -> 150 (tier 3)
	_emit_op(code, 0x92)                               # RAIN_GET_INTENSITY() -> 150
	_emit_op(code, 0x94)                               # RAIN_GET_TIER() -> 3
	_emit_op(code, 0xFF)                               # Unknown opcode -> tracked
	_emit_op(code, 0x0F)                               # HALT

	var vm := SR01ScriptVM.new()
	_assert(vm.load_script(_build_synthetic_sr01(code)), "Synthetic SR01 script loaded")
	vm.run_steps(200, true, true)
	_assert(vm.place_id == 5, "0x76 rejects ID 7 and retains 5")
	_assert(not vm.map_enabled[0] and vm.map_enabled[3], "0x7D/0x7F map_enabled[0]=false, [3]=true")
	_assert(vm.date_month == 12 and vm.date_day == 3 and vm.time_hour == 0 and vm.time_minute == 15, "0x81/0x82 calendar rollover 11/30 23:30 +2d +45m -> 12/03 00:15")
	_assert(vm.rain_volume_pct == 65 and vm.bgm_volume_pct == 100, "0x83 changes rain gain, not BGM")
	_assert(vm.rain_intensity == 150 and vm.rain_level == 3, "0x91/0x95 rain_intensity=150, tier=3")
	_assert(vm.stack.size() == 3 and vm.stack[0] == 5 and vm.stack[1] == 150 and vm.stack[2] == 3, "0x77/0x92/0x94 stack pushes exact [5, 150, 3]")
	_assert(vm.unimplemented_opcodes.has(0xFF), "Unknown opcode 0xFF explicitly tracked")
	_assert(vm.halted and vm.code.decode_u16(vm.pc) == 0xFF and not vm.step(),
		"Unsupported code halts at the fault and never consumes its following opcode")

	var loaded_pc := vm.pc
	var loaded_code := vm.code.duplicate()
	var loaded_image := vm._image()
	var loaded_stack := vm.stack.duplicate()
	var candidate_bytes := _build_synthetic_sr01(PackedByteArray([0x0F, 0]))
	candidate_bytes.encode_u32(8, 1000)
	candidate_bytes.encode_u32(12, 0xf51a3421)
	var candidate := SR01ScriptVM.parse_script_image(candidate_bytes)
	_assert(candidate.id == 1000 and candidate.checksum == 0xf51a3421
		and candidate.authored_image_sha == HySaveFormat.slot_digest(candidate_bytes)
		and candidate.functions.size() == 1 and candidate.code.decode_u16(candidate.functions[0].entry_pc) == 0x0F
		and candidate.strings == PackedStringArray([""]) and candidate.text_units == PackedInt32Array([0]),
		"Pure parsed script image preserves the authored fields without executing")
	_assert(vm._image() == loaded_image and vm.pc == loaded_pc and vm.stack == loaded_stack and vm.halted,
		"Parsing another image leaves the live halted VM and operand stack untouched")
	var restored := SR01ScriptVM.new()
	_assert(restored.load_script(candidate_bytes) and restored._image() == candidate
		and restored.pc == candidate.functions[0].entry_pc and not restored.halted and restored.stack.is_empty(),
		"Execution binds exactly the same parsed image and resets only the receiver")
	for row in [[36, 65537], [52, 0], [60, 0xffffff], [48, 1]]:
		var invalid := _build_synthetic_sr01(PackedByteArray([0x0F, 0]))
		invalid.encode_u32(row[0], row[1])
		_assert(SR01ScriptVM.parse_script_image(invalid).is_empty() and not vm.load_script(invalid)
			and vm.pc == loaded_pc and vm.code == loaded_code and vm._image() == loaded_image and vm.stack == loaded_stack,
			"Bad function or string metadata keeps the previous script intact: %s" % str(row))
	var runaway := SR01ScriptVM.new()
	var recursive := _build_synthetic_sr01(PackedByteArray([0x06, 0, 0, 0, 0, 0, 0x0F, 0]))
	_assert(runaway.load_script(recursive), "Load bounded call fixture")
	var reasons: Array[String] = []
	runaway.vm_halted.connect(func(reason: String): reasons.append(reason))
	_assert(runaway.run_steps(100, false, false) == HySaveFormat.FRAME_LIMIT
		and runaway.call_frames.size() == HySaveFormat.FRAME_LIMIT
		and runaway.call_stack.size() == HySaveFormat.FRAME_LIMIT and reasons == ["CALL_STACK_LIMIT"],
		"Relative calls halt at the same frame limit as portable saves")
	var text_vm := SR01ScriptVM.new()
	text_vm.str_vars = {1: "$s12", 12: "literal", 0: "zero"}
	_assert(text_vm._interpolate("$s1+$s12/$s123($s0)$s001") == "$s12+literal/$s123(zero)$s001",
		"Interpolate exact source tokens once, without interpreting inserted values")

	# 4. Sreffect Exact Rain Particle Loop (HyRainEffect)
	var expected_counts := [12, 25, 38, 51, 64]
	for t in range(5):
		_assert(HyRainEffect.get_drop_count(t) == expected_counts[t], "HyRainEffect tier %d drop count == %d" % [t, expected_counts[t]])
	var rain := HyRainEffect.new(0x12345678)
	var x0_before := rain.x[0]
	var changed_1 := rain.advance_ticks(1)
	_assert(not changed_1 and rain.x[0] == x0_before, "HyRainEffect does not re-randomize on tick 1")
	var changed_2 := rain.advance_ticks(1)
	_assert(changed_2, "HyRainEffect re-randomizes on tick 2 (exact FUN_0042c57c case 1)")
	var rain_surf := UrgalSurface.new()
	rain_surf.create(640, 480, Color(0, 0, 0, 1))
	rain.render_layer(rain_surf, 2, false)
	var drop_px := rain.x[0]
	var drop_py := clampi(maxi(0, rain.y[0]), 0, 479)
	var c_after := rain_surf.image.get_pixel(drop_px, drop_py)
	_assert(absi(int(round(c_after.r * 255.0)) - 32) <= 1 and absi(int(round(c_after.g * 255.0)) - 32) <= 1, "HyRainEffect adds exact +0x20 (+32) per channel")

	# 5. TEndingUnit Data-Driven Timeline (HyEndingTimeline)
	var ed := HyEndingTimeline.new(0x454E4431)
	for i in range(4):
		ed.reset(i)
		var lead := [2280, 810, 2100, 2400][i] as int
		ed.step_seconds((lead - 1) / 30.0)
		_assert(ed.step_index == HyEndingTimeline.STEP_INIT and ed.step_tick == lead - 1 and ed.get_scroll_y() == 0, "variant %d prelude" % i)
		ed.step_seconds(1.0 / 30.0)
		_assert(ed.step_index == HyEndingTimeline.STEP_CREDITS_ROLL and ed.step_tick == 0, "variant %d roll starts" % i)
	_assert(ed.step_index == HyEndingTimeline.STEP_CREDITS_ROLL and ed.get_scroll_y() == 0 and ed.get_bg_alpha() == 128, "HyEndingTimeline starts at Step 1, scroll_y=0, bg_alpha=128")
	ed.advance_ticks(3000)
	_assert(ed.get_scroll_y() == 4560 and ed.get_bg_alpha() == 128, "HyEndingTimeline tick 3000 -> scroll_y=4560, bg_alpha=128")
	ed.advance_ticks(2620) # tick 5620 -> scroll_y = 5620 * 9120 / 6000 = 8542 (in fade range 8512..8640)
	var sy_fade := ed.get_scroll_y()
	_assert(sy_fade > 8512 and sy_fade < 8640 and ed.get_bg_alpha() == (8640 - sy_fade), "HyEndingTimeline linear bg_alpha fade in [0x2140..0x21C0]")
	ed.advance_ticks(441) # crosses STEP1_END_TICK (6060) -> Step 2 (closing hold)
	_assert(ed.step_index == HyEndingTimeline.STEP_CLOSING_HOLD and ed.get_scroll_y() == 9120 and ed.get_bg_alpha() == 0, "HyEndingTimeline transitions to Step 2 after 6060 ticks with scroll_y=9120, bg_alpha=0")
	ed.advance_ticks(32)
	_assert(ed.is_finished and ed.step_index == HyEndingTimeline.STEP_DONE, "HyEndingTimeline finishes after Step 2 (32 ticks)")

	# 6. Live Symphonic Rain asset tests (when KOGADO_SR_DIR is set)
	if not sr_dir.is_empty() and DirAccess.dir_exists_absolute(sr_dir):
		var player := KogadoHyMainPlayer.new()
		if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
			quit(1)
			return
		var err := player.boot_game(sr_dir)
		_assert(err == OK, "Live SR boot_game OK")
		_assert(player.engine.profile.get_game_id() == "symphonic_rain", "Live SR matched SrTitleProfile")
		_assert(player.engine.scene_table.size() == 228, "HySceneTable parsed all 228 Script/Scene entries")
		var a01 := player.engine.scene_table.resolve("a01")
		var t01 := player.engine.scene_table.resolve("t01")
		_assert(String(a01.get("script_file", "")) == "scr0001" and int(a01.get("start_pc", 0)) == 0x16, "Scene 'a01' -> scr0001 @ 0x16")
		_assert(String(t01.get("script_file", "")) == "scr0109" and int(t01.get("start_pc", 0)) == 0x16, "Scene 't01' -> scr0109 @ 0x16")

		# Generic TPF0 DFM Form Loader against real SR.exe
		_assert(player.engine.dfm_forms.size() == 19, "HyDfmLoader parsed all 19 TPF0 forms from SR.exe (got %d)" % player.engine.dfm_forms.size())
		var title_rects := player.engine.get_dfm_component_rects("TTitleMenu")
		_assert(title_rects.size() >= 15, "TTitleMenu DFM extracted %d named components" % title_rects.size())
		var has_hy_btn := false
		for comp_v in title_rects.values():
			if String(comp_v.get("class", "")) == "THyRGBBtn":
				has_hy_btn = true
				break
		_assert(has_hy_btn, "TTitleMenu DFM contains generic THyRGBBtn components")
		_assert(player.engine.dfm_forms.has("TSaveMenu") and player.engine.dfm_forms.has("TConfigMenu") and player.engine.dfm_forms.has("TEndingUnit"), "DFM forms include TSaveMenu, TConfigMenu, TEndingUnit")

		# Da Capo vs Al Fine gating
		player.system_data.reset()
		_assert(player.start_side("dacapo") and player.avg_current_script == "scr0001", "Da Capo -> scr0001")
		_assert(not player.start_side("alfine"), "Al Fine blocked before SideWin unlock")
		player.system_data.set_global_flag(0x3D, true)
		_assert(player.start_side("alfine") and player.avg_current_script == "scr0109", "Al Fine -> scr0109 on a SideWin-only profile")

		# SRSys.sav 64-bit flag round-trip
		var packed_sys := HySaveFormat.build_srsys(player.engine.codec, [], {0x3C: true})
		var parsed_sys := HySaveFormat.parse_srsys(player.engine.codec, packed_sys)
		_assert(bool(parsed_sys.get("sys_global_flags", {}).get(0x3C, false)), "SRSys.sav bit 0x3C round-trips bit-exact")

		# Missing song SR11 refuses silent fallback to SR01
		player.enter_title()
		player._on_vm_rhythm(11)
		_assert(player.app_state == KogadoHyMainPlayer.AppState.TITLE, "Missing song param=11 (SR11) refuses silent fallback to SR01")

		# SR%02d.sav 0xE888 x 2 snapshot structure (FUN_00424498 / FUN_00404d4c)
		player.start_side("dacapo")
		_assert(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(player), "Da Capo presents the 5 s and 3 s script waits before the letter")
		if player.engine.vm.dispatch_override and player.engine.vm.revealing_text:
			player._process(10.0) # first line ignores early advances
		for _ci in range(3):
			player.advance_or_confirm()
		player.save_slot(2)
		var slot2_blob := player.saves.read_bytes("SR02.sav")
		var slot2_parsed := HySaveFormat.parse_slot(player.engine.codec, slot2_blob)
		_assert(bool(slot2_parsed.get("ok", false)), "SR02.sav parses cleanly")
		_assert(int(slot2_parsed.get("script_checksum", 0)) == 0x306B85E3, "SR02.sav +0xDA8 checksum == 0x306B85E3 (scr0001 header +12)")
		_assert(not bool(slot2_parsed.get("halted", true)), "SR02.sav SnapshotA +0xDB0 halted == false")
		_assert(String(slot2_parsed.get("scene_alias", "")) == "a01", "SR02.sav +0x95C scene_alias == 'a01'")
		_assert(int(slot2_parsed.get("bg_id", -1)) == 1585, "SR02.sav +0x13BC active_bg == 1585")
		var slot2_raw: PackedByteArray = player.engine.codec.call("range_decode", HySaveFormat.unpack_checkpoint(slot2_blob).native_slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
		_assert(slot2_raw[0] == 1 and slot2_raw[0xE888 + 0xDB0] == 1 and slot2_raw.decode_s32(0xE888 + 0x13BC) == 999, "SR02.sav SnapshotA active=1 and SnapshotB default sentinels exact")

		# Corrupt save slot rejected cleanly
		player.saves.write_bytes_atomic("SR99.sav", "JUNK".to_ascii_buffer())
		player.refresh_save_slots_meta()
		_assert(not bool(player.save_slots_meta[99].get("exists", true)), "Corrupt save slot SR99.sav not marked as exists")

		player.queue_free()

	print("=== Generic Hy Architecture Test Done: failures=%d ===" % _failures)
	quit(1 if _failures > 0 else 0)
