class_name HyStageController
extends RefCounted

## Kogado Hy Stageu Controller (640x480 logical viewport).
## Manages EvBG/EvCG BMP loading via UrgalVFS, AlbumTbl metadata, Rain/Ripple/Halo FX state,
## and drives UrgalLayerCompositor.

const STAGE_WIDTH: int = 640
const STAGE_HEIGHT: int = 480
const HALO_POSITIONS: Array[int] = [240, 84, 366, 160, 292]
const HALO_ALPHAS: Array[int] = [0, 32, 43, 64, 128]

var vfs: UrgalVFS = null
var compositor: UrgalLayerCompositor = null
var rain_intensity: int = 0
var rain_enabled: bool = false
var current_bg: String = ""
var active_charas: Dictionary = {}


func configure(p_vfs: UrgalVFS, p_compositor: UrgalLayerCompositor) -> void:
	vfs = p_vfs
	compositor = p_compositor
	if compositor != null:
		compositor.configure_resolution(STAGE_WIDTH, STAGE_HEIGHT)


func load_bmp_from_vfs(virtual_path: String) -> Image:
	if vfs == null:
		return null
	var raw := vfs.read_bytes(virtual_path)
	if raw.size() < 54 or raw[0] != 0x42 or raw[1] != 0x4D: # "BM"
		return null
	var img := Image.new()
	var err := img.load_bmp_from_buffer(raw)
	if err != OK:
		return null
	return img


func show_background(entry_name: String) -> bool:
	var img := load_bmp_from_vfs("EvBG/" + entry_name)
	if img == null:
		img = load_bmp_from_vfs("EvCG/" + entry_name)
	if img == null:
		return false
	current_bg = entry_name
	if compositor != null:
		compositor.set_layer_image("bg", img, 0, Vector2.ZERO, 1.0)
	return true


func set_rain(enabled: bool, intensity: int = 100) -> int:
	rain_enabled = enabled
	rain_intensity = clampi(intensity, 0, 255) if enabled else 0
	return get_rain_drop_count()


func get_rain_drop_count() -> int:
	# Exact SR.exe Sreffect formula: (intensity * 64 + 64) // 5
	if not rain_enabled:
		return 0
	return (rain_intensity * 64 + 64) / 5
