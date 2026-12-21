extends RefCounted

## SR's initializer supplies positions for 8x8 design stubs. DFM owns hierarchy,
## state patterns, events and explicit geometry; never overlay a second hit map.
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
const ProfileLayout = preload("res://engines/kogado_hy/profiles/sr_config_layout.gd")
const BUTTONS := ProfileLayout.BUTTONS
const TRACKS := ProfileLayout.TRACKS

var tree := ComponentTree.new()
var uses_authored_form := false
var _ids := {}
var _commands := {}
var _tracks := {}
var _readouts := {}


func set_form(form: Dictionary) -> void:
	tree = ComponentTree.new()
	_ids.clear()
	_commands.clear()
	_tracks.clear()
	_readouts.clear()
	uses_authored_form = form.get("class") == "TConfigMenu" and tree.build(form, "ConfigPanel", "SR/")
	if not uses_authored_form:
		return
	var callbacks := {}
	for name in tree.order:
		var kind: String = tree.node(name)["class"]
		if kind == "THyRGBBtn":
			callbacks[tree.event_name(name, "OnClick")] = name
		elif kind == "THyRGBPanel":
			callbacks[tree.event_name(name, "OnMouseDown")] = name
	# The preview is an auto-sized sprite, not another interactive control.
	# 4465DB..446602: 58B6F0 supplies only the offset, sprite is 92x20.
	var preview := Vector2i(164, 320)
	_place("MesBoxSample", Rect2i(preview, Vector2i(92, 20)))
	for b in HyOriginalLayout.CFG_BUTTONS:
		var spec: Array = BUTTONS[b.id]
		var pos := Vector2i(spec[1], spec[2])
		var tile := Rect2i(b.col * 69, b.half * 112, 69, 28)
		_bind(callbacks.get(spec[0] + "Click", ""), b.id, Rect2i(pos, tile.size), tile,
			{"type": "button", "id": b.id, "group": b.group, "val": b.val})
	for slider in HyOriginalLayout.CFG_SLIDERS:
		_bind_track(slider, callbacks)


func _bind_track(slider: Dictionary, callbacks: Dictionary) -> void:
	var sid: String = slider.id
	var spec: Array = TRACKS[sid]
	var prefix: String = spec[0]
	var pos := Vector2i(spec[1], spec[2])
	var track := Rect2i(pos, Vector2i(117, 15))
	var name: String = callbacks.get(prefix + "SliderMouseDown", "")
	if tree.event_name(name, "OnMouseMove") == prefix + "SliderMouseMove":
		_bind(name, sid, track, Rect2i(491, 112, 9, 15), {"type": "slider_set", "id": sid})
		# The native slider draw uses the single knob extracted from atlas
		# entry 16 (58B524 / 58B6DC), not a state strip; 44754C / 447614
		# position that surface by value, even while the track is captured.
		tree.set_state(name, {"blocks": 1, "frame": 0})
		_tracks[sid] = slider
	for right in [false, true]:
		var arrow := callbacks.get(prefix + ("BtnRClick" if right else "BtnLClick"), "") as String
		var step := 1 if sid.ends_with("_vol") or sid in ["mes_alpha", "text_speed"] else 5
		if sid == "text_speed":
			step = -step # 447A70 / 447A94: the left arrow increases the stored delay.
		var key := sid + ("_r" if right else "_l")
		var origin := pos + Vector2i(118 if right else -12, 1)
		_bind(arrow, key, Rect2i(origin, Vector2i(11, 12)), Rect2i(511 if right else 500, 112, 11, 12),
			{"type": "slider_step", "id": sid, "delta": step if right else -step, "hover": key})
	var num := prefix + "Num"
	if tree.node(num).get("class") == "THyRGBNum":
		_readouts[sid] = num
		var number_pos := pos + Vector2i(131, 2)
		_place(num, Rect2i(number_pos, Vector2i(8 * int(tree.node(num).props.get("Column", 1)), 10)))
		tree.set_state(num, {"asset": "SR/CfgParts", "tile": Rect2i(483, 112, 8, 10), "blocks": 10})


func _place(name: String, bounds: Rect2i) -> void:
	var n := tree.node(name)
	if n.is_empty() or n.local.size != Vector2i(8, 8):
		return
	if n.props.has("OffsetX"):
		bounds.position.x = n.props.OffsetX
	if n.props.has("OffsetY"):
		bounds.position.y = n.props.OffsetY
	tree.set_rect(name, bounds)


func _bind(name: String, key: String, bounds: Rect2i, tile: Rect2i, command: Dictionary) -> void:
	if name.is_empty():
		return
	_ids[key] = name
	_commands[name] = command
	_place(name, bounds)
	tree.set_state(name, {"asset": "SR/CfgParts", "tile": tile, "blocks": 4})


func rect(key: String) -> Rect2i:
	return tree.rect(_ids.get(key, ""))


func _command(name: String, x: int) -> Dictionary:
	var result: Dictionary = _commands.get(name, {"type": "none"}).duplicate()
	if result.type == "slider_set":
		result.value = value_at(result.id, x)
	return result


func hit_test(pos: Vector2i) -> Dictionary:
	return _command(tree.hit_test(pos), pos.x)


func press(pos: Vector2i) -> Dictionary:
	var result := _command(tree.press(pos), pos.x)
	if result.type == "none" and not _commands.has(tree.capture):
		cancel_press()
	return result


func release(pos: Vector2i) -> Dictionary:
	return _command(tree.release(pos), pos.x)


func cancel_press() -> void:
	tree.cancel_press()


func has_capture() -> bool:
	return not tree.capture.is_empty()


func captured_slider() -> String:
	var command: Dictionary = _commands.get(tree.capture, {})
	return command.id if command.get("type") == "slider_set" else ""


func hover_may_change_frame(id: String) -> bool:
	# A track has a single fixed knob frame; only its value moves it.
	return not id.is_empty() and not _tracks.has(id)


func value_at(sid: String, x: int) -> int:
	var track := rect(sid)
	if not track.has_area() or not _tracks.has(sid) or not tree.interactive(_ids[sid]):
		return -1
	var slider: Dictionary = _tracks[sid]
	var local := x - track.position.x
	# 44740C / 447438: cursor relative to the center of a 9px knob.
	var travel := maxi(1, track.size.x - 9)
	var projected := maxi(slider.min, int(clampi(local - 4, 0, travel) * int(slider.max) / travel))
	# 447AC8/447AFE store 100 - the track projection for SpeedSlider.
	return int(slider.max) - projected if sid == "text_speed" else projected


func paint(dst: UrgalSurface, load_surface: Callable, cfg: HyConfigState, hover: String) -> void:
	for key: String in _ids:
		var name: String = _ids[key]
		var command: Dictionary = _commands[name]
		var state := {"hovered": key == hover}
		if command.type == "button" and command.group != "action":
			state.selected = cfg.get_group_value(command.group) == int(command.val)
		elif command.type == "slider_set":
			var slider: Dictionary = _tracks[key]
			var value := cfg.get_slider_value(key)
			if key == "text_speed":
				value = int(slider.max) - value
			var width := rect(key).size.x
			var offset := int(value * maxi(0, width - 9) / int(slider.max))
			state.offset = Vector2i(offset, 0)
		tree.set_state(name, state)
	for key: String in _readouts:
		tree.set_state(_readouts[key], {"number": cfg.get_slider_value(key)})
	tree.set_state("MesBoxSample", {"alpha": cfg.message_box_alpha()})
	tree.paint(dst, load_surface)
