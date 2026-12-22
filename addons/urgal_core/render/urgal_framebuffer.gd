class_name UrgalFramebuffer
extends TextureRect

## Fixed-resolution Virtual Framebuffer Display HAL (e.g. 640x480 or 1280x800).
## Presents a single UrgalSurface pixel buffer with aspect-preserving scaling and
## exact screen-to-logical pixel coordinate mapping for original engine hit-testing.

## Opt-in observer of the CPU image passed to the texture submission, not
## GPU presentation. The image is borrowed; copy only needed pixels here.
signal canvas_submitted(sequence: int, t_us: int, image: Image)

var logical_size: Vector2i = Vector2i(640, 480)
var surface: UrgalSurface = null
var _texture: ImageTexture = null
var _rd_texture: Texture2DRD = null
var perf_sample := false
var perf_submit_begin := -1
var perf_submit_end := -1
var perf_submit_sequence := 0


func _init() -> void:
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	set_anchors_preset(Control.PRESET_FULL_RECT)


func configure(width: int, height: int) -> void:
	logical_size = Vector2i(maxi(1, width), maxi(1, height))
	surface = UrgalSurface.new(logical_size.x, logical_size.y, Color(0, 0, 0, 1))
	present()


func present() -> void:
	if surface == null or not surface.is_valid():
		return
	var image := surface.image
	if perf_sample:
		perf_submit_begin = Time.get_ticks_usec()
	if _texture == null or _texture.get_width() != logical_size.x or _texture.get_height() != logical_size.y:
		_texture = ImageTexture.create_from_image(image)
		texture = _texture
	else:
		_texture.update(image)
	var observed := canvas_submitted.has_connections()
	if perf_sample or observed:
		perf_submit_end = Time.get_ticks_usec()
		perf_submit_sequence += 1
	if observed:
		canvas_submitted.emit(perf_submit_sequence, perf_submit_end, image)


func present_rd_texture(rd_tex_rid: RID, width: int, height: int) -> void:
	## Zero-copy GPU presentation for a texture owned by Godot's main RenderingDevice.
	if not rd_tex_rid.is_valid():
		return
	logical_size = Vector2i(maxi(1, width), maxi(1, height))
	if _rd_texture == null:
		_rd_texture = Texture2DRD.new()
	if _rd_texture.texture_rd_rid != rd_tex_rid:
		_rd_texture.texture_rd_rid = rd_tex_rid
	if texture != _rd_texture:
		texture = _rd_texture


func screen_to_logical(screen_pos: Vector2) -> Vector2i:
	## Maps window/viewport coordinates into exact [0..logical_size-1] original game pixels.
	var rect := get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return Vector2i(-1, -1)
	var scale_x := rect.size.x / float(logical_size.x)
	var scale_y := rect.size.y / float(logical_size.y)
	var s := minf(scale_x, scale_y)
	var draw_w := float(logical_size.x) * s
	var draw_h := float(logical_size.y) * s
	var off_x := rect.position.x + (rect.size.x - draw_w) * 0.5
	var off_y := rect.position.y + (rect.size.y - draw_h) * 0.5
	var lx := int(floor((screen_pos.x - off_x) / s))
	var ly := int(floor((screen_pos.y - off_y) / s))
	if lx < 0 or lx >= logical_size.x or ly < 0 or ly >= logical_size.y:
		return Vector2i(-1, -1)
	return Vector2i(lx, ly)


func clear_rd_texture() -> void:
	if _rd_texture != null:
		_rd_texture.texture_rd_rid = RID()
	if texture == _rd_texture:
		texture = _texture
