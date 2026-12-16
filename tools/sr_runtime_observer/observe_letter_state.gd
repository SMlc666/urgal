extends SceneTree

## Private hosted projection of fixed route states. Runs the normal player
## scene and never synthesizes input, changes timing, or dumps text/pixels.
const MAIN = preload("res://scenes/main.tscn")
const IMAGE_HASH := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const SCRIPT_CRC := 0x306b85e3
const TARGET := Vector2i(370, 270)
const CURSORS := [134, 174, 210, 230]
var output := ""
var last := ""
var p: KogadoHyMainPlayer
var prefix := ""
var clear_pair_nonce := ""
var sequence := 0
var last_write_ms := 0


func _initialize() -> void:
	output = OS.get_environment("SR_OPENING_LETTER_STATE_FILE")
	clear_pair_nonce = OS.get_environment("SR_OPENING_CLEAR_PAIR_NONCE")
	if not clear_pair_nonce.is_empty() and (clear_pair_nonce.length() != 32 or not clear_pair_nonce.is_valid_hex_number()):
		quit(2)
		return
	if not output.is_absolute_path() or output.get_file() != "letter-state" or FileAccess.file_exists(output):
		quit(2)
		return
	call_deferred("_begin")


func _begin() -> void:
	if change_scene_to_packed(MAIN) != OK:
		quit(2)
		return
	await scene_changed
	p = current_scene as KogadoHyMainPlayer
	if p == null:
		quit(2)
		return
	# Sample after the normal scene submits this frame; don't claim the
	# separate X server has already committed the same pixels.
	RenderingServer.frame_post_draw.connect(_observe)


func _write(value: String) -> void:
	var now := Time.get_ticks_msec()
	if value == last and (clear_pair_nonce.is_empty() or value == "other" or now - last_write_ms < 40):
		return
	var encoded := value
	if not clear_pair_nonce.is_empty():
		sequence += 1
		encoded = "%s %d %s" % [clear_pair_nonce, sequence, value]
	var tmp := output + ".next"
	var sink := FileAccess.open(tmp, FileAccess.WRITE)
	if sink == null:
		quit(2)
		return
	sink.store_string(encoded)
	var status := sink.get_error()
	sink.close()
	if status != OK or DirAccess.rename_absolute(tmp, output) != OK:
		quit(2)
		return
	last = value
	last_write_ms = now


func _observe() -> void:
	var vm := p.engine.vm
	if vm == null or p.app_state != p.AppState.AVG or vm.script_id != 1 or vm.script_checksum != SCRIPT_CRC \
			or p.avg_skip_mode or p.avg_auto_mode:
		_write("other")
		return
	var clear_pair := not clear_pair_nonce.is_empty()
	if clear_pair and (p.config_state.fps_mode != 0 or p.config_state.text_speed != 100
			or vm.authored_image_sha.hex_encode() != IMAGE_HASH):
		_write("other")
		return
	if clear_pair and vm.pc in [446, 452, 454, 460, 462] and vm.novel_mode and not vm.waiting_click \
			and vm.text_speed == 60 and vm.pause_phase == vm.Pause.NONE and vm.message_buffer.length() <= 55:
		_write("clear")
		return
	var candidate_wait: bool = vm.pc in CURSORS or (clear_pair and vm.pc in [272, 302, 322, 342, 372, 402, 424, 444])
	if candidate_wait and vm.waiting_click and not vm.revealing_text and vm.pause_phase == vm.Pause.NONE \
			and p.avg_visible_chars == vm.message_buffer.length():
		if vm.authored_image_sha.hex_encode() != IMAGE_HASH:
			_write("other")
			return
		var tree := p.surface_renderer._avg_panels().tree
		if vm.pc == 174:
			if not vm.novel_mode and vm.message_visible and vm.active_bg == 1585 \
					and tree.visible("MesWin") and tree.visible("MesWait") and not tree.visible("NovelWait") \
					and tree.rect("MesWin") == Rect2i(50, 322, 545, 124) \
					and p.surface_renderer.hit_test_avg(TARGET, p.build_avg_render_state()).get("type") == "advance":
				_write("interlude")
			else:
				_write("other")
			return
		var book := tree.rect("NovelWait")
		if not vm.novel_mode or not tree.visible("NovelWait") or book.size != Vector2i(20, 20) \
				or p.surface_renderer.hit_test_avg(TARGET, p.build_avg_render_state()).get("type") != "advance":
			_write("other")
			return
		if vm.pc == 230 or (clear_pair and vm.pc == 444):
			if vm.text_speed != 60 or p.config_state.text_speed != 100:
				_write("other")
				return
			prefix = vm.message_buffer
		_write("wait %d %d %d" % [vm.pc, book.position.x, book.position.y])
		return
	if not clear_pair and vm.pc == 250 and vm.novel_mode and vm.revealing_text and not vm.waiting_click and not prefix.is_empty() \
			and vm.message_buffer.begins_with(prefix) and p.audio_mgr.last_voice_id == 1004:
		var start := vm.message_buffer.length() - 25
		# Exactly the two authored newline cells precede the new 25-cell text.
		if start == prefix.length() + 2:
			var visible := int(p.avg_visible_chars) - start
			if visible >= 0:
				_write("reveal %d" % mini(visible, 2))
				return
	_write("other")
