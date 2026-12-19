extends RefCounted
## Explicit diagnostic export + per-session library opt-in. No pixel data,
## text, identity, paths, log files, network, or persistent settings.
const NONE := -1
const A01_SHA := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const IDLE_US := 3_000_000
const TAP_US := 3_000_000
const LIMIT := 512
var arm := false
var owner := false
var android_arm64 := false
var native_alpha := false
var idle := ""
var tap := ""
var _idle_since := NONE
var _last_delivery := NONE
var _last_submit := NONE
var _tick_count := 0
var _submit_count := 0
var _delivery := PackedInt64Array()
var _submits := PackedInt64Array()
var _compose := PackedInt64Array()
var _update := PackedInt64Array()
var _route := NONE
var _in_route := false
var _vm_owner := 0
var _accept := NONE
var _text := NONE
var _logical := NONE
var _prefix := NONE
var _dispatch := NONE
var _first_submit := NONE
var _first_update := NONE
var _switch := Button.new()
var _copy := Button.new()


func install(library: Variant) -> void:
	library._button(_switch, false, _toggle)
	library._button(_copy, false, copy_result)
	_refresh()


func _toggle() -> void:
	arm = not arm
	idle = ""
	tap = ""
	break_capture()
	_refresh()


func copy_result() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD) or (idle.is_empty() and tap.is_empty()):
		return
	DisplayServer.clipboard_set("HyPerf1 arm64=%d native_alpha_api=%d %s | %s" % [
		int(android_arm64), int(native_alpha), idle if not idle.is_empty() else "idle=NOT_RUN",
		tap if not tap.is_empty() else "tap=NOT_RUN"])
	idle = ""
	tap = ""
	_refresh()


func _refresh() -> void:
	_switch.text = "取消下次性能取样" if arm else "下次启动测一次性能"
	_copy.text = "复制性能结果"
	_copy.visible = not idle.is_empty() or not tap.is_empty()


func bind_player(p: KogadoHyMainPlayer) -> void:
	owner = arm
	arm = false
	_refresh()
	if not owner:
		return
	p.perf_probe = self
	p.framebuffer.perf_sample = true
	android_arm64 = OS.has_feature("android") and OS.has_feature("arm64")
	var codec := p.surface_renderer.blend_codec
	native_alpha = codec != null and codec.has_method("partial_alpha_rgba")


func returned() -> void:
	if owner:
		if idle.is_empty():
			idle = "idle=NOT_RUN_TARGET"
		if tap.is_empty():
			tap = "tap=NOT_RUN_TARGET"
	break_capture()
	owner = false
	_refresh()


func break_capture() -> void:
	_reset_idle()
	_reset_tap()


func _now(us: int) -> int:
	return Time.get_ticks_usec() if us == NONE else us


func _avg(p: KogadoHyMainPlayer) -> bool:
	return p.app_state == p.AppState.AVG and p.engine.vm != null and p._forms._focused \
		and not p.avg_menu_open and not p.avg_auto_mode and not p.avg_skip_mode and p.avg_mes_visible \
		and not p.manual_mes_owns_input() and not p._page_wipe.active() and not p.surface_renderer.is_transition_active()


func _room(p: KogadoHyMainPlayer) -> bool:
	if not _avg(p):
		return false
	var vm := p.engine.vm
	return vm.script_id == 2 and vm.date_month == 11 and vm.date_day == 28 and vm.time_hour == 9 \
		and vm.time_minute == 0 and not vm.novel_mode and vm.waiting_click and vm.message_visible \
		and not vm.waiting_choice and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE \
		and p.avg_visible_chars == float(vm.message_buffer.length())


func delivery(p: KogadoHyMainPlayer, us: int = NONE) -> void:
	if not owner:
		return
	var now := _now(us)
	if _accept >= 0 and (not _avg(p) or not _same_vm(p) or now - _accept >= TAP_US):
		tap = "tap=NOT_RUN_INTERFERENCE"
		_reset_tap()
	if not idle.is_empty():
		return
	if not _room(p):
		_reset_idle()
		return
	if _idle_since < 0:
		_idle_since = now
	_tick_count += 1
	if _last_delivery >= 0 and _delivery.size() < LIMIT:
		_delivery.append(now - _last_delivery)
	_last_delivery = now
	if now - _idle_since >= IDLE_US:
		idle = "idle ticks=%d submit=%d tick_p95=%d tick_max=%d submit_p95=%d submit_max=%d compose_p95=%d update_call_p95=%d" % [
			_tick_count, _submit_count, _p95(_delivery) if _tick_count <= LIMIT + 1 else NONE,
			_maximum(_delivery) if _tick_count <= LIMIT + 1 else NONE,
			_p95(_submits) if _submit_count <= LIMIT else NONE, _maximum(_submits) if _submit_count <= LIMIT else NONE,
			_p95(_compose) if _submit_count <= LIMIT else NONE, _p95(_update) if _submit_count <= LIMIT else NONE]
		_reset_idle()


func route_in(p: KogadoHyMainPlayer, event: InputEvent, us: int = NONE) -> void:
	if not owner or not event.is_pressed() or not (event is InputEventMouseButton or event is InputEventKey or event is InputEventScreenTouch):
		return
	_reset_idle()
	# A touch may be delivered adjacent to its emulated mouse event.
	if event is InputEventScreenTouch:
		return
	if _accept >= 0:
		tap = "tap=NOT_RUN_INTERFERENCE"
		_reset_tap()
	if not event is InputEventMouseButton or not tap.is_empty() or event.canceled or event.button_index != MOUSE_BUTTON_LEFT \
			or event.device != InputEvent.DEVICE_ID_EMULATION or not _avg(p):
		return
	var vm := p.engine.vm
	if vm.novel_mode and vm.script_id == 1 and vm.pc == 230 and vm.waiting_click and vm.pause_phase == vm.Pause.NONE \
			and vm.script_checksum == 0x306b85e3 and vm.authored_image_sha.hex_encode() == A01_SHA \
			and vm.message_visible and not vm.revealing_text and p.avg_visible_chars == float(vm.message_buffer.length()) \
			and vm.text_speed == 60 and p.config_state.text_speed == 100 \
			and p.surface_renderer._avg_panels().tree.visible("NovelWait"):
		_route = _now(us)
		_in_route = true
		_vm_owner = vm.get_instance_id()


func accepted(us: int = NONE) -> void:
	if _in_route and _accept < 0:
		_accept = _now(us)


func route_out(us: int = NONE) -> void:
	if not _in_route:
		return
	_in_route = false
	if _accept >= 0:
		_dispatch = _now(us)
		_maybe_tap_receipt()
	else:
		_reset_tap()


func authored_text(p: KogadoHyMainPlayer, prefix: int, us: int = NONE) -> void:
	if _accept < 0:
		return
	var vm := p.engine.vm
	if _text >= 0 or not _same_vm(p) or vm.pc != 250 or not vm.novel_mode:
		tap = "tap=NOT_RUN_ROUTE"
		_reset_tap()
		return
	_text = _now(us)
	_prefix = prefix


func reveal(p: KogadoHyMainPlayer, us: int = NONE) -> void:
	if _text >= 0 and _logical < 0 and _same_vm(p) and int(p.avg_visible_chars) > _prefix:
		_logical = _now(us)


func submitted(p: KogadoHyMainPlayer, compose_start: int, before_sequence: int) -> void:
	var fb := p.framebuffer
	var now := fb.perf_submit_end
	if not owner or fb.perf_submit_sequence != before_sequence + 1 \
			or now < compose_start or fb.perf_submit_begin < compose_start:
		return
	if _idle_since >= 0 and _room(p):
		_submit_count += 1
		if _compose.size() < LIMIT:
			_compose.append(fb.perf_submit_begin - compose_start)
			_update.append(now - fb.perf_submit_begin)
			if _last_submit >= 0:
				_submits.append(now - _last_submit)
		_last_submit = now
	if _first_submit < 0 and _logical >= 0 and _text >= 0 and _avg(p) \
			and _same_vm(p) and p.engine.vm.pc == 250 and int(p.avg_visible_chars) > _prefix and now >= _logical:
		_first_submit = now
		_first_update = now - fb.perf_submit_begin
		_maybe_tap_receipt()


func _maybe_tap_receipt() -> void:
	if _dispatch < 0 or _first_submit < 0:
		return
	tap = "tap route=%d text_at=%d dispatch_at=%d logical_at=%d submit_at=%d update_call=%d" % [
		_accept - _route, _text - _route, _dispatch - _route, _logical - _route, _first_submit - _route,
		_first_update]
	_reset_tap()


func _same_vm(p: KogadoHyMainPlayer) -> bool:
	var vm := p.engine.vm
	return vm != null and vm.get_instance_id() == _vm_owner and vm.script_id == 1


static func _maximum(samples: PackedInt64Array) -> int:
	var value := NONE
	for sample in samples:
		value = maxi(value, sample)
	return value


static func _p95(samples: PackedInt64Array) -> int:
	if samples.is_empty():
		return NONE
	var values := samples.duplicate()
	values.sort()
	return values[clampi(ceili(0.95 * float(values.size())) - 1, 0, values.size() - 1)]


func _reset_idle() -> void:
	_idle_since = NONE
	_last_delivery = NONE
	_last_submit = NONE
	_tick_count = 0
	_submit_count = 0
	_delivery.clear()
	_submits.clear()
	_compose.clear()
	_update.clear()


func _reset_tap() -> void:
	_in_route = false
	_vm_owner = 0
	_route = NONE
	_accept = NONE
	_text = NONE
	_logical = NONE
	_prefix = NONE
	_dispatch = NONE
	_first_submit = NONE
	_first_update = NONE
