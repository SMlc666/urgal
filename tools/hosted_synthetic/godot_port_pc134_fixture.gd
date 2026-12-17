extends "res://start.gd"

## Fixture-only writer: inherits the same actual-start receiver and report.
const CASES := ["pass","typed_only","stale","foreign"]
var _case := ""
var _projection_nonce := ""
var _dir: DirAccess
var _scene := TextureRect.new()
var _pause: ImageTexture
var _staged_draw := false
var _seq := 0
var _last_ns := 0


func _initialize() -> void:
	_case = OS.get_environment("URGAL_SYNTHETIC_PC134_CASE")
	_projection_nonce = OS.get_environment("URGAL_SYNTHETIC_PC134_NONCE")
	var path := OS.get_environment("URGAL_SYNTHETIC_PC134_PATH")
	var folder := path.get_base_dir()
	if _case not in CASES or _projection_nonce.length()!=32 \
			or not path.is_absolute_path() or path != path.simplify_path() \
			or path.get_file() != "letter-state" or folder.get_file() != "port" \
			or not folder.get_base_dir().get_file().begins_with("urgal-generated-pc134-") \
			or FileAccess.get_unix_permissions(folder) != 448:
		quit(2)
		return
	for letter in _projection_nonce:
		if not "0123456789abcdef".contains(letter):
			quit(2)
			return
	_dir = DirAccess.open(folder)
	if _dir == null or not _free("letter-state") or not _free("letter-state.next"):
		quit(2)
		return
	var title := Image.load_from_file("res://title.png")
	var pause := Image.load_from_file("res://pause.png")
	if title == null or pause == null or title.get_size() != Vector2i(640,480) \
			or pause.get_size() != Vector2i(640,480):
		quit(2)
		return
	_pause = ImageTexture.create_from_image(pause)
	_scene.texture = ImageTexture.create_from_image(title)
	_scene.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_scene.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scene.size = Vector2(640,480)
	super._initialize()
	root.add_child(_scene)
	process_frame.connect(_request_draw)
	RenderingServer.frame_post_draw.connect(_write_after_draw)


func _free(file: String) -> bool:
	return not _dir.is_link(file) and not _dir.file_exists(file) and not _dir.dir_exists(file)


func _request_draw() -> void:
	if _xid > 1 and _sink.trace == "DU" and not _sink.invalid:
		_scene.queue_redraw()


func _write_after_draw() -> void:
	if _xid <= 1 or _sink.trace != "DU" or _sink.invalid:
		return
	if not _staged_draw:
		_scene.texture = _pause
		_staged_draw = true
		return # Require a separate draw after setting the texture.
	if _case == "stale" and _seq != 0:
		return
	var now := Time.get_ticks_msec()
	if _seq > 0 and now - _last_ns < 38:
		return
	if _xid != DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE) \
			or root.size != Vector2i(640,480) or root.position != Vector2i.ZERO \
			or _seq >= 256 or not _free("letter-state.next") \
			or _dir.is_link("letter-state") or _dir.dir_exists("letter-state"):
		quit(2)
		return
	var path := _dir.get_current_dir().path_join("letter-state.next")
	var sink := FileAccess.open(path, FileAccess.WRITE)
	if sink == null:
		quit(2)
		return
	_seq += 1
	var nonce := _projection_nonce
	if _case == "foreign":
		nonce = ("1" if nonce[0]=="0" else "0") + nonce.substr(1)
	var stored := sink.store_string("%s %d wait 134 520 240" % [nonce,_seq])
	sink.flush()
	var status := sink.get_error()
	sink.close()
	if not stored or status != OK or FileAccess.set_unix_permissions(path,384) != OK \
			or _dir.rename("letter-state.next","letter-state") != OK:
		quit(2)
		return
	_last_ns = now
