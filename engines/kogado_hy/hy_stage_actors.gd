extends RefCounted
## TStageUnit's optional actor patches. Their clocks are separate from VM, text,
## calendar and voice. Loading art and drawing a frame never advance those clocks.

const ARCHIVE := "EvCG/"
const EYE_TABLE := ARCHIVE + "EyeAnime.csv"
const FEATHER_TABLE := ARCHIVE + "FeaAnime.csv"
const TICKS_PER_SECOND := 30.0
const EYE_FRAMES := [0, 1, 2, 1, 0, 1, 2, 1]


class Atlas:
	var surface: UrgalSurface
	var origin: Vector2i
	var cell: Vector2i
	var alpha: bool


class Slot:
	var actor_id := -1
	var eye: Atlas
	var feather: Atlas
	var blink_counter := 0
	var eye_frame := 0
	var feather_tick := 0
	var feather_frame := 0


var _slots: Array[Slot] = [Slot.new(), Slot.new(), Slot.new()]
var _eyes := {}
var _feathers := {}
var _tables_loaded := false
var _fraction := 0.0
var _rng := RandomNumberGenerator.new()


func clear_assets() -> void:
	_eyes.clear()
	_feathers.clear()
	_tables_loaded = false
	reset()


func reset() -> void:
	for i in _slots.size():
		_slots[i] = Slot.new()
	_fraction = 0.0


# 4283AC / 4284CB: the source uses THyCSV's record marker and three
# integer fields. Skip the header / comment / sentinel records. 42AB00
# and 42AD9E take the first matching actor, not the last duplicate.
static func _read_table(data: PackedByteArray) -> Dictionary:
	var rows := {}
	for line in data.get_string_from_ascii().split("\n", false):
		var f := line.strip_edges().split(",")
		if f.size() < 4 or f[0] != "#":
			continue
		var id := f[1].strip_edges()
		var x := f[2].strip_edges()
		var y := f[3].strip_edges()
		if not id.is_valid_int() or not x.is_valid_int() or not y.is_valid_int():
			continue
		var key := id.to_int()
		if key >= 0 and not rows.has(key):
			rows[key] = Vector2i(x.to_int(), y.to_int())
	return rows


func commit(chars: Array, vfs: UrgalVFS, load_surface: Callable, move_mode: int = 0) -> void:
	if chars.size() != _slots.size():
		return
	# The VFS exists before archives are mounted. Lookup on first actor bind.
	if not _tables_loaded and vfs != null and chars.any(func(cid): return int(cid) >= 0):
		_eyes = _read_table(vfs.read_bytes(EYE_TABLE))
		_feathers = _read_table(vfs.read_bytes(FEATHER_TABLE))
		_tables_loaded = true
	if move_mode == 1 or move_mode == 2:
		_transfer_bank(chars, 0 if move_mode == 1 else 2)
	for i in _slots.size():
		var aid := int(chars[i])
		if _slots[i].actor_id == aid:
			continue
		var slot := Slot.new()
		slot.actor_id = aid
		if aid >= 0:
			slot.eye = _bind(_eyes, "sreye", aid, load_surface)
			slot.feather = _bind(_feathers, "srfea", aid, load_surface)
		_slots[i] = slot


func _transfer_bank(chars: Array, lead: int) -> void:
	# 42BC5E..42BD17 (mode 1) and 42BDB9..42BE75 (mode 2): the
	# lead side first exits to the transition bank. Then consume the
	# center -> lead and trailing side -> center donors in this order,
	# but only when the incoming ID in that exact destination matches.
	# 4296B0 copies the whole 0x44-byte actor record, including both
	# layer clocks, so a donor cannot also supply its old slot.
	var tail := 2 - lead
	_slots[lead] = Slot.new()
	if _slots[1].actor_id >= 0 and _slots[1].actor_id == int(chars[lead]):
		_slots[lead] = _slots[1]
		_slots[1] = Slot.new()
	if _slots[tail].actor_id >= 0 and _slots[tail].actor_id == int(chars[1]):
		_slots[1] = _slots[tail]
		_slots[tail] = Slot.new()


static func _bind(table: Dictionary, stem: String, aid: int, load_surface: Callable) -> Atlas:
	if not table.has(aid):
		return null
	var path := ARCHIVE + "%s%03d" % [stem, aid]
	# 42AB3F/42AC4E and 42ADDD/42AEEC: prefer an explicit PNG when
	# present, not a bare-stem match. Alpha strips have all three cells;
	# the BMP strips carry only cells 1/2 (cell 0 uses the base art).
	var art: UrgalSurface = load_surface.call(path + ".png")
	var alpha := art != null
	if not alpha:
		art = load_surface.call(path + ".bmp")
	var cells := 3 if alpha else 2
	if art == null or not art.is_valid() or art.get_height() < cells or art.get_height() % cells != 0:
		return null
	var atlas := Atlas.new()
	atlas.surface = art
	atlas.origin = table[aid]
	atlas.cell = Vector2i(art.get_width(), art.get_height() / cells)
	atlas.alpha = alpha
	return atlas


func advance(delta: float, enabled: bool) -> bool:
	if not enabled or not is_finite(delta) or delta <= 0.0:
		return false
	_fraction += delta * TICKS_PER_SECOND
	var elapsed := floori(_fraction + 0.000001)
	if elapsed <= 0:
		return false
	_fraction = maxf(0.0, _fraction - elapsed)
	var changed := false
	# 4359B8 -> 42CA28 checks elapsed ticks != 0; 42C844 and 42C9A4
	# each step once per Stage update, even when the elapsed delta is > 1.
	for slot in _slots:
		if slot.eye != null and _tick_eye(slot):
			changed = true
		if slot.feather != null:
			slot.feather_tick = (slot.feather_tick + 1) % 8
			if slot.feather_tick % 2 == 0:
				var frame := slot.feather_tick / 2
				slot.feather_frame = 1 if frame == 3 else frame
				changed = true
	return changed


# 42C844..42C998: a double blink, a pause, then a single blink.
# The two lead-ins have independent 0..59 tick jitter. Keep thresholds and frame decisions, not the process-wide PRNG
# seed shared by other native effects (whose order this layer can't own).
func _tick_eye(slot: Slot) -> bool:
	var count := slot.blink_counter
	if count < 1000:
		slot.blink_counter = 1014 + _rng.randi_range(0, 59) if count == 0 else count - 1
		return false
	if count < 2000:
		if count == 1000:
			slot.blink_counter = 2090
			return false
		slot.blink_counter -= 1
		if slot.blink_counter > 1014:
			return false
	elif count < 3000:
		slot.blink_counter = 3014 + _rng.randi_range(0, 59) if count == 2000 else count - 1
		return false
	elif count == 3000:
		slot.blink_counter = 90
		return false
	else:
		slot.blink_counter -= 1
		if slot.blink_counter > 3006:
			return false
	if slot.blink_counter % 2 != 0:
		return false
	var old := slot.eye_frame
	slot.eye_frame = EYE_FRAMES[(slot.blink_counter % 1000) / 2]
	return old != slot.eye_frame


func paint(target: UrgalSurface, slot_index: int, aid: int, actor_origin: Vector2i) -> void:
	var slot := _slots[slot_index]
	if slot.actor_id != aid:
		return
	# 42D550: base actor first, then eye, then feather. Draw each actor's
	# patches before the subsequent slot so occlusion matches the base order.
	_paint_atlas(target, slot.eye, slot.eye_frame, actor_origin)
	_paint_atlas(target, slot.feather, slot.feather_frame, actor_origin)


static func _paint_atlas(target: UrgalSurface, atlas: Atlas, frame: int, origin: Vector2i) -> void:
	if atlas == null or (frame == 0 and not atlas.alpha):
		return
	var src_y := (frame if atlas.alpha else frame - 1) * atlas.cell.y
	var rect := Rect2i(Vector2i(0, src_y), atlas.cell)
	if atlas.alpha:
		target.blit_alpha(atlas.surface, rect, origin + atlas.origin)
	else:
		# 42D2C1 and 42D471 use opaque CopyRect (not color key / alpha).
		target.blit_rect(atlas.surface, rect, origin + atlas.origin)
