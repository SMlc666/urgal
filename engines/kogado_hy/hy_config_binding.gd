extends RefCounted

## SR's initializer supplies positions for 8x8 design stubs. DFM owns hierarchy,
## state patterns, events and explicit geometry; never overlay a second hit map.
const ComponentTree := preload("res://engines/kogado_hy/hy_component_tree.gd")
# 44624B..446ACE, 58B4E8..58B9C0: (callback stem, runtime x, runtime y).
# The column/half in CFG_BUTTONS selects the corresponding 58B358 atlas entry.
const BUTTONS := {
	"sys_default": ["SysBtnNormalSet", 245, 45],
	"disp_full": ["DispFullBtn", 137, 153], "disp_window": ["DispWindowBtn", 210, 153],
	"fps_nosync": ["FpsNoSyncBtn", 102, 181], "fps_normal": ["FpsFullBtn", 174, 181],
	"fps_30": ["Fps30Btn", 246, 181], "adv_default": ["AdvBtnNormalSet", 245, 257],
	"fx_normal": ["EffectNormal", 138, 399], "fx_simple": ["EffectSimple", 210, 399],
	"place_on": ["PlaceON", 138, 427], "place_off": ["PlaceOFF", 210, 427],
	"music_default": ["MusicBtnNormalSet", 565, 45],
	"auto_adv_on": ["AutoAdvON", 458, 134], "auto_adv_off": ["AutoAdvOFF", 530, 134],
	"auto_free_on": ["AutoFreeON", 458, 162], "auto_free_off": ["AutoFreeOFF", 530, 162],
	"rank_easy": ["RankEasy", 422, 220], "rank_normal": ["RankNormal", 494, 220],
	"rank_hard": ["RankHard", 566, 220], "word_normal": ["WordNormal", 422, 279],
	"word_hiqual": ["WordHiQuality", 494, 279], "word_off": ["WordOFF", 566, 279],
	"anime_on": ["AnimeON", 458, 337], "anime_off": ["AnimeOFF", 530, 337],
	"timing_sound": ["TimingSound", 458, 365], "timing_timer": ["TimingTimer", 530, 365],
	"cfg_exit": ["BtnExit", 564, 424],
}
const TRACKS := {
	"bgm_vol": ["BGMV", 147, 79], "voice_vol": ["VoiceV", 147, 96],
	"se_vol": ["SEV", 147, 113], "rear_vol": ["RearV", 147, 130],
	"text_speed": ["Speed", 147, 290], "mes_alpha": ["MesBox", 147, 346],
	"auto_delay": ["ASkip", 147, 377], "main_vol": ["MainV", 467, 87],
	"key_vol": ["KeyV", 467, 105],
}

var tree := ComponentTree.new()
var uses_authored_form := false
var _ids := {}
var _commands := {}
var _tracks := {}
var _readouts := {}


func _init() -> void:
	set_form({})


func set_form(form: Dictionary) -> void:
	_ids.clear()
	_commands.clear()
	_tracks.clear()
	_readouts.clear()
	uses_authored_form = form.get("class") == "TConfigMenu" and tree.build(form, "ConfigPanel", "SR/")
	if not uses_authored_form:
		tree.build(_fallback_form(), "ConfigPanel", "SR/")
	var callbacks := {}
	for name in tree.order:
		var kind: String = tree.node(name)["class"]
		if kind == "THyRGBBtn":
			callbacks[tree.event_name(name, "OnClick")] = name
		elif kind == "THyRGBPanel":
			callbacks[tree.event_name(name, "OnMouseDown")] = name
	# The preview is an auto-sized sprite, not another interactive control.
	# 4465DB..446602: 58B6F0 supplies only the offset, sprite is 92x20.
	var preview := Vector2i(164, 320) if uses_authored_form else HyOriginalLayout.CFG_MES_BOX_SAMPLE_POS
	_place("MesBoxSample", Rect2i(preview, Vector2i(92, 20)))
	for b in HyOriginalLayout.CFG_BUTTONS:
		var spec: Array = BUTTONS[b.id]
		var pos := Vector2i(spec[1], spec[2]) if uses_authored_form else Vector2i(b.x, b.y)
		var tile := Rect2i(b.col * 69, b.half * 112, 69, 28)
		_bind(callbacks.get(spec[0] + "Click", ""), b.id, Rect2i(pos, tile.size), tile,
			{"type": "button", "id": b.id, "group": b.group, "val": b.val})
	for slider in HyOriginalLayout.CFG_SLIDERS:
		_bind_track(slider, callbacks)


func _bind_track(slider: Dictionary, callbacks: Dictionary) -> void:
	var sid: String = slider.id
	var spec: Array = TRACKS[sid]
	var prefix: String = spec[0]
	var pos := Vector2i(spec[1], spec[2]) if uses_authored_form else Vector2i(slider.x0, slider.y - 7)
	var track := Rect2i(pos, Vector2i(117, 15) if uses_authored_form else Vector2i(slider.x1 - slider.x0 + 1, 14))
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
		if not uses_authored_form:
			origin = Vector2i(slider.x1 + 4 if right else slider.x0 - 15, slider.y - 6)
		_bind(arrow, key, Rect2i(origin, Vector2i(11, 12)), Rect2i(511 if right else 500, 112, 11, 12),
			{"type": "slider_step", "id": sid, "delta": step if right else -step, "hover": key})
	var num := prefix + "Num"
	if tree.node(num).get("class") == "THyRGBNum":
		_readouts[sid] = num
		var number_pos := pos + Vector2i(131, 2) if uses_authored_form else Vector2i(slider.x1 + 20, slider.y - 5)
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


func value_at(sid: String, x: int) -> int:
	var track := rect(sid)
	if not track.has_area() or not _tracks.has(sid) or not tree.interactive(_ids[sid]):
		return -1
	var slider: Dictionary = _tracks[sid]
	var local := x - track.position.x
	# 44740C / 447438: cursor relative to the center of a 9px knob.
	var projected: int
	if uses_authored_form:
		var travel := maxi(1, track.size.x - 9)
		projected = maxi(slider.min, int(clampi(local - 4, 0, travel) * int(slider.max) / travel))
	else:
		var t := clampf(float(local) / maxi(1, track.size.x - 1), 0, 1)
		projected = roundi(lerpf(float(slider.min), float(slider.max), t))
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
			if not uses_authored_form:
				offset = roundi(float(value - slider.min) * (width - 1) / (slider.max - slider.min)) - 4
			state.offset = Vector2i(offset, 0)
		tree.set_state(name, state)
	for key: String in _readouts:
		tree.set_state(_readouts[key], {"number": cfg.get_slider_value(key)})
	tree.set_state("MesBoxSample", {"alpha": cfg.message_box_alpha()})
	tree.paint(dst, load_surface)


# No executable: synthesize only bindings; use exactly the same runtime.
func _fallback_form() -> Dictionary:
	var children := [{"class": "THyRGBPanel", "name": "ConfigPanel",
		"props": {"SizeX": 640, "SizeY": 480, "Text": "CfgBack.png"}}]
	for key: String in BUTTONS:
		var stem: String = BUTTONS[key][0]
		var action := key.ends_with("_default") or key == "cfg_exit"
		children.append(_stub(stem, "THyRGBBtn", {"OnClick": stem + "Click", "PatFocus": 1,
			"PatDisable": 1, "PatSelected": int(not action), "PatDown": int(action)}))
	for key: String in TRACKS:
		var prefix: String = TRACKS[key][0]
		children.append(_stub(prefix + "Slider", "THyRGBPanel", {"OnMouseDown": prefix + "SliderMouseDown",
			"OnMouseMove": prefix + "SliderMouseMove"}))
		for suffix in ["BtnL", "BtnR"]:
			children.append(_stub(prefix + suffix, "THyRGBBtn", {"OnClick": prefix + suffix + "Click",
				"PatSelected": 1, "PatDown": 1, "PatDisable": 1}))
		if key != "text_speed":
			children.append(_stub(prefix + "Num", "THyRGBNum", {"Column": 4 if key == "auto_delay" else 3}))
	children.append(_stub("MesBoxSample", "THyRGBPanel", {"Text": "CfgMesBox.png"}))
	return {"children": children}


func _stub(name: String, kind: String, props: Dictionary) -> Dictionary:
	return {"name": name, "class": kind, "props": props.merged({"Parent": "ConfigPanel", "SizeX": 8, "SizeY": 8})}
