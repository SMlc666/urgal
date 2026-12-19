extends RefCounted

## SR TMusicUnit initializer data, distinct from the TMusicSelMenu jukebox.
## SR.exe 438CC9..4394FF supplies these assets rather than DFM Text.
const ASSETS := {
	"SheetP": "SR/SongSheet", "ScoreFrameP": "SR/SongScoreFrame",
	"FrameBottom": "SR/SongFrameBottom", "HitLamp": "SR/SongHitLamp",
	"GClef": "SR/SongGclef", "FrameLeft": "SR/SongFrameLeft",
	"FrameRight": "SR/SongFrameRight", "FrameTop": "SR/SongFrameTop",
}
const KEYS := {
	"FrameBottom": Color.GREEN,
	"FrameLeft": Color.MAGENTA, "FrameRight": Color.MAGENTA, "FrameTop": Color.MAGENTA,
}
const SERIES := {
	"Score": [9, "SR/SongScore"], "PopBig": [5, "SR/SongPopLarge"],
	"PopSmall": [10, "SR/SongPopSmall"],
}


# One slot per keyed panel, owned by that form's blit callable. The five
# decorative sheets never hold chart, song or playback objects. Keep just
# the last source bytes and its binary-alpha mask (at most 512 KiB/slot).
class KeyedPanel:
	const MAX_PIXELS := 65536
	var source := PackedByteArray()
	var mask: UrgalSurface
	var color: Color


static func initialize(tree: RefCounted, renderer: HySurfaceRenderer) -> void:
	for id: String in ASSETS:
		tree.set_state(id, {"asset": ASSETS[id]})
		if KEYS.has(id):
			tree.set_state(id, {"blit": _keyed.bind(renderer, KEYS[id], KeyedPanel.new())})
	for prefix: String in SERIES:
		for i in range(SERIES[prefix][0]):
			tree.set_state(prefix + "%02d" % i, {"asset": SERIES[prefix][1]})
	# 438C43..438C95 shares Curtain00's strip and sets y = i << 4.
	tree.set_state("TitleP", {"asset": "@curtain", "visible": false})
	for i in range(19):
		var id := "Curtain%02d" % i
		var panel: Dictionary = tree.node(id)
		if panel.is_empty():
			continue
		var bounds: Rect2i = panel.local
		if not panel.props.has("OffsetY"):
			bounds.position.y = i << 4
			tree.set_rect(id, bounds)
		tree.set_state(id, {"asset": "SR/SongCurtain", "visible": false})


static func _keyed(image: Image, tile: Rect2i, pos: Vector2i, renderer: HySurfaceRenderer,
		key: Color, cache: KeyedPanel) -> void:
	var dst := renderer.framebuffer.surface
	var size := image.get_size()
	if image.get_format() != Image.FORMAT_RGBA8 or image.has_mipmaps() or size.x * size.y > KeyedPanel.MAX_PIXELS:
		var raw := UrgalSurface.new()
		raw.image = image
		dst.blit_colorkey(raw, tile, pos, key, 0.05)
		return
	# A byte snapshot catches in-place asset refreshes, not just replacements.
	# Apply the original tolerance once. Never cache a composited destination:
	# visible notes and the moving curtain behind these holes change every tick.
	var pixels := image.get_data()
	if cache.mask == null or cache.mask.image.get_size() != size or cache.color != key or cache.source != pixels:
		var src := UrgalSurface.new()
		src.image = image
		cache.mask = UrgalSurface.new(size.x, size.y, Color.TRANSPARENT)
		cache.mask.blit_colorkey(src, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO, key, 0.05)
		cache.source = pixels
		cache.color = key
	dst.image.blit_rect_mask(cache.mask.image, cache.mask.image, tile, pos)
