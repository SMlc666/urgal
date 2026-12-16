extends RefCounted
## Optional preview ONLY. One accepted Godot touch-emulated press, not OS timestamps.
## No raw pixels persist: compare two tiny in-memory regions via local digests.
const IMAGE := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const GLYPH := Rect2i(60,120,20,24)
const CONTROL := Rect2i(602,265,20,24)
var line := ""
var armed := false
var pending := false
var marks := {}
var _copied := false
var _owner := 0
var _prefix := -1
var _baseline := PackedInt64Array()
var _button := Button.new()


func install(library: Variant) -> void:
	library._button(_button, false, _toggle)
	_refresh()


func _toggle() -> void:
	if _copied:
		_copied = false
		line = ""
		armed = true
		_refresh()
		return
	if not line.is_empty():
		if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
			DisplayServer.clipboard_set(line)
			_copied = true
			_button.text = "已复制 · 再测一次"
		else:
			_button.text = line
		return
	armed = not armed
	_refresh()


func _refresh() -> void:
	_button.text = "取消书信计时" if armed else "测一次书信翻页"
	if not line.is_empty():
		_button.text = "复制书信计时" if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD) else "此设备不能复制"


func interrupt(reason := "interrupted") -> void:
	if pending:
		_refuse(reason)


func _refuse(reason: String) -> void:
	match reason:
		"interrupted", "wait_guard", "input_repeat", "dispatch", "ink_gap", "ink_guard", "sample_clock":
			line = "A01 NOT_RUN stage=" + reason
		_:
			line = "A01 NOT_RUN"
	_finish()


func _finish() -> void:
	armed = false
	pending = false
	_baseline.clear()
	marks.clear()
	_refresh()


func _regions(p: Variant) -> PackedInt64Array:
	var image: Image = p.framebuffer.surface.image
	return PackedInt64Array([hash(image.get_region(GLYPH).get_data()), hash(image.get_region(CONTROL).get_data())])


func route(p: Variant, event: InputEvent) -> void:
	if not armed or not event is InputEventMouseButton or not event.pressed:
		return
	if pending:
		interrupt("input_repeat")
		return
	var vm: Variant = p.engine.vm
	if vm == null or vm.script_id != 1 or vm.pc != 230 or not vm.waiting_click:
		return
	if event.canceled or event.button_index != MOUSE_BUTTON_LEFT or event.device != InputEvent.DEVICE_ID_EMULATION:
		return
	var start := Time.get_ticks_usec()
	if vm.authored_image_sha.hex_encode() != IMAGE or vm.script_checksum != 0x306b85e3 \
			or not vm.novel_mode or vm.revealing_text or p.avg_skip_mode or p.avg_auto_mode \
			or p.avg_menu_open or vm.pause_phase != 0 or not p.avg_mes_visible \
			or p.avg_visible_chars != vm.message_buffer.length() or vm.text_speed != 60 \
			or p.config_state.text_speed != 100 or not p.surface_renderer._avg_panels().tree.visible("NovelWait"):
		_refuse("wait_guard")
		return
	_owner = vm.get_instance_id()
	pending = true
	marks = {"input": start}
	_baseline = _regions(p)


func mark(key: String) -> void:
	if not pending:
		return
	if marks.has(key):
		interrupt("sample_clock")
		return
	marks[key] = Time.get_ticks_usec()


func text(p: Variant) -> void:
	if pending:
		mark("text")
		_prefix = int(p.avg_visible_chars)


func _same(p: Variant) -> bool:
	var vm: Variant = p.engine.vm
	return vm != null and vm.get_instance_id() == _owner and vm.pc == 250 \
		and vm.revealing_text and not vm.waiting_click and not p.avg_menu_open \
		and not p.avg_auto_mode and not p.avg_skip_mode and vm.novel_mode


func after_input(p: Variant) -> void:
	if pending and not marks.has("dispatch"):
		if not marks.has("accepted") or not marks.has("text") or not _same(p) or _regions(p) != _baseline:
			interrupt("dispatch")
			return
		mark("dispatch")


func paint(p: Variant) -> void:
	if not pending or not marks.has("dispatch"):
		return
	var finish := Time.get_ticks_usec()
	if not _same(p) or finish - int(marks.input) > 5_000_000:
		interrupt("ink_gap")
		return
	var current := _regions(p)
	if int(p.avg_visible_chars) == _prefix and current == _baseline:
		return
	if int(p.avg_visible_chars) != _prefix + 1 or current[0] == _baseline[0] or current[1] != _baseline[1]:
		interrupt("ink_guard")
		return
	marks["ink"] = finish
	line = receipt(marks)
	_finish()


static func receipt(m: Dictionary) -> String:
	var names := ["input", "accepted", "resolve", "read", "decode", "play", "text", "dispatch", "credit", "ink"]
	var prev := 0
	for key in names:
		if typeof(m.get(key)) != TYPE_INT or m[key] < prev:
			return "A01 NOT_RUN"
		prev = m[key]
	if m.size() != names.size() or m.ink - m.input > 5_000_000:
		return "A01 NOT_RUN"
	return "A01 us route=%d resolve=%d read=%d decode=%d text_at=%d dispatch_at=%d credit_at=%d ink_at=%d" % [
		m.accepted-m.input, m.read-m.resolve, m.decode-m.read, m.play-m.decode,
		m.text-m.input, m.dispatch-m.input, m.credit-m.input, m.ink-m.input]
