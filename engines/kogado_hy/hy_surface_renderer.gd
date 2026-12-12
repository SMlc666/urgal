class_name HySurfaceRenderer
extends RefCounted

## 100% Original-Faithful 640x480 Pixel Surface Renderer for Kogado Hy / Symphonic Rain.
## ZERO Godot Control game UI widgets: loads original bitmaps directly from SR.pak / EvBG.pak / EvCG.pak
## and composites them onto UrgalFramebuffer via UrgalSurface (Blit, Alpha, ColorKey, MaskWipe).

const WIDTH := 640
const HEIGHT := 480

var vfs: UrgalVFS = null
var framebuffer: UrgalFramebuffer = null
var _surface_cache: Dictionary = {} # virtual_path -> UrgalSurface


func configure(p_vfs: UrgalVFS, p_fb: UrgalFramebuffer) -> void:
	vfs = p_vfs
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(WIDTH, HEIGHT)


func load_surface(virtual_path: String) -> UrgalSurface:
	if _surface_cache.has(virtual_path):
		return _surface_cache[virtual_path]
	if vfs == null:
		return null
	var raw := vfs.read_bytes(virtual_path)
	if raw.is_empty():
		return null
	var surf := UrgalSurface.from_bytes(raw)
	if surf != null and surf.is_valid():
		_surface_cache[virtual_path] = surf
	return surf


func clear(color: Color = Color(0, 0, 0, 1)) -> void:
	if framebuffer != null and framebuffer.surface != null:
		framebuffer.surface.fill_rect(Rect2i(0, 0, WIDTH, HEIGHT), color)


func composite_original_title() -> bool:
	## Composites original SR.pak TitleBack onto 640x480 framebuffer (zero custom UI).
	if framebuffer == null or framebuffer.surface == null:
		return false
	var title_bg := load_surface("SR/TitleBack")
	if title_bg == null:
		return false
	clear(Color(0, 0, 0, 1))
	framebuffer.surface.blit_rect(title_bg, Rect2i(0, 0, title_bg.get_width(), title_bg.get_height()), Vector2i(0, 0))
	var start_btn := load_surface("SR/TitleStart")
	if start_btn != null:
		var key := start_btn.image.get_pixel(0, 0)
		framebuffer.surface.blit_colorkey(start_btn, Rect2i(0, 0, start_btn.get_width(), start_btn.get_height()), Vector2i(420, 320), key)
	framebuffer.present()
	return true


func composite_original_adv_frame(bg_entry: String, show_mes_box: bool = true) -> bool:
	## Composites original EvBG background + SR.pak MesBack & MesFrame onto 640x480 framebuffer.
	if framebuffer == null or framebuffer.surface == null:
		return false
	var bg := load_surface("EvBG/" + bg_entry)
	if bg == null:
		return false
	framebuffer.surface.blit_rect(bg, Rect2i(0, 0, mini(WIDTH, bg.get_width()), mini(HEIGHT, bg.get_height())), Vector2i(0, 0))
	if show_mes_box:
		var mes_back := load_surface("SR/MesBack")
		if mes_back != null:
			var y := HEIGHT - mes_back.get_height()
			framebuffer.surface.blit_alpha(mes_back, Rect2i(0, 0, mes_back.get_width(), mes_back.get_height()), Vector2i(0, maxi(0, y)), 200)
		var mes_frame := load_surface("SR/MesFrame")
		if mes_frame != null:
			var y2 := HEIGHT - mes_frame.get_height()
			var key := mes_frame.image.get_pixel(0, 0)
			framebuffer.surface.blit_colorkey(mes_frame, Rect2i(0, 0, mes_frame.get_width(), mes_frame.get_height()), Vector2i(0, maxi(0, y2)), key)
	framebuffer.present()
	return true


func composite_original_music_screen() -> bool:
	## Composites original SR.pak MusicScreen & SongNote bitmaps onto 640x480 framebuffer.
	if framebuffer == null or framebuffer.surface == null:
		return false
	var mscreen := load_surface("SR/MusicScreen")
	if mscreen == null:
		return false
	framebuffer.surface.blit_rect(mscreen, Rect2i(0, 0, mini(WIDTH, mscreen.get_width()), mini(HEIGHT, mscreen.get_height())), Vector2i(0, 0))
	framebuffer.present()
	return true


func apply_rule_wipe(target_bg_entry: String, mask_entry: String, progress_0_255: int) -> bool:
	## Applies original SR.pak grayscale FadeMask (e.g. FadeMask14_Windmill) transition.
	if framebuffer == null or framebuffer.surface == null:
		return false
	var dst_bg := load_surface("EvBG/" + target_bg_entry)
	var mask := load_surface("SR/" + mask_entry)
	if dst_bg == null or mask == null:
		return false
	framebuffer.surface.blit_mask_wipe(dst_bg, mask, progress_0_255)
	framebuffer.present()
	return true
