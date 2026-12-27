extends RefCounted
## TStageUnit's optional actor patches. Their clocks are separate from VM, text,
## calendar and voice. Loading art and drawing a frame never advance those clocks.

const ARCHIVE := "EvCG/"
const EYE_TABLE := ARCHIVE + "EyeAnime.csv"
const FEATHER_TABLE := ARCHIVE + "FeaAnime.csv"
const TICKS_PER_SECOND := 30.0
const EYE_FRAMES := [0, 1, 2, 1, 0, 1, 2, 1]
const SLOT_MARKS := [2, 1, 3]
const DRAW_ORDER := [2, 0, 1]
const MOTION_END := 8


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
	# Unknown placement is conservative until a live resting paint.
	var eye_outside := false
	var feather_outside := false
	var resting_paint_seen := false # actual live resting painter established the clip


var _slots: Array[Slot] = [Slot.new(), Slot.new(), Slot.new()]
var _eyes := {}
var _feathers := {}
var _tables_loaded := false
var _fraction := 0.0
var _rng := RandomNumberGenerator.new()
var _outgoing: Array[Slot] = [null, null, null]
var _entry_cut: Array[Slot] = []
var _incoming_marks := PackedInt32Array([0, 0, 0])
var _phase := MOTION_END
var _moving_art := false


func clear_assets() -> void:
	_eyes.clear()
	_feathers.clear()
	_tables_loaded = false
	reset()


func reset() -> void:
	for i in _slots.size():
		_slots[i] = Slot.new()
	_fraction = 0.0
	_end_motion()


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
	_end_motion()
	_commit(chars, vfs, load_surface, move_mode)


func _commit(chars: Array, vfs: UrgalVFS, load_surface: Callable, move_mode: int) -> void:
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
		_forget_rest_clip(_slots[lead])
		_slots[1] = Slot.new()
	if _slots[tail].actor_id >= 0 and _slots[tail].actor_id == int(chars[1]):
		_slots[1] = _slots[tail]
		_forget_rest_clip(_slots[1])
		_slots[tail] = Slot.new()


static func _forget_rest_clip(slot: Slot) -> void:
	slot.eye_outside = false
	slot.feather_outside = false
	slot.resting_paint_seen = false


func motion_active() -> bool:
	return _phase < MOTION_END


func _end_motion() -> void:
	_phase = MOTION_END
	_outgoing.fill(null)
	_entry_cut.clear()
	_incoming_marks.fill(0)
	_moving_art = false


func begin_motion(chars: Array, vfs: UrgalVFS, load_surface: Callable, mode: int,
		cut_on_entry: bool) -> void:
	_end_motion()
	if chars.size() != _slots.size():
		return
	# 436C4C applies the full cut before 42BA54 applies mode 1/2 to
	# that new bank. Retain the cut's entry presentation, then let the
	# first positive delivery choose a terminal or transient phase.
	# Unrelated full-draw side effects are outside the actor layer.
	if cut_on_entry:
		_commit(chars, vfs, load_surface, 0)
		if mode == 1 or mode == 2:
			_entry_cut.assign(_slots)
	if mode == 1 or mode == 2:
		var lead := 0 if mode == 1 else 2
		var tail := 2 - lead
		if _slots[lead].actor_id >= 0:
			_outgoing[lead] = _slots[lead]
		_commit(chars, vfs, load_surface, mode)
		var mark: int = SLOT_MARKS[tail]
		for i in _slots.size():
			# Native lead + center test the zero actor ID before marking;
			# an absent actor has no panel to paint even if marked.
			if (_slots[i].actor_id >= 0 if i == tail else _slots[i].actor_id != 0):
				_incoming_marks[i] = mark
	elif not cut_on_entry:
		# 42BA54 mode 0 only retires unequal same-slot records.
		for i in _slots.size():
			if _slots[i].actor_id == int(chars[i]):
				continue
			if _slots[i].actor_id >= 0:
				_outgoing[i] = _slots[i]
			if int(chars[i]) >= 0:
				_incoming_marks[i] = SLOT_MARKS[i]
		_commit(chars, vfs, load_surface, 0)
	_phase = 0 # Even an equal or empty bank owns the eight deliveries.
	for i in _slots.size():
		_moving_art = _moving_art or _outgoing[i] != null \
			or (_incoming_marks[i] != 0 and _slots[i].actor_id >= 0)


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


func advance(delta: float, enabled: bool, force_motion: bool = false, delivery: Variant = null) -> bool:
	if (not enabled and not motion_active()) or not is_finite(delta) or delta <= 0.0:
		return false
	_fraction += delta * TICKS_PER_SECOND
	var elapsed := floori(_fraction + 0.000001)
	if elapsed <= 0:
		return false
	_fraction = maxf(0.0, _fraction - elapsed)
	if delivery != null and delivery.has("actor"):
		delivery.actor = elapsed
	var changed := false
	# 4359B8 -> 42CA28 checks elapsed ticks != 0; 42C844 and 42C9A4
	# each step once per Stage update, even when the elapsed delta is > 1.
	if enabled:
		for slot in _slots:
			if slot.eye != null and _tick_eye(slot) and not slot.eye_outside:
				changed = true
			if slot.feather != null:
				slot.feather_tick = (slot.feather_tick + 1) % 8
				if slot.feather_tick % 2 == 0:
					var frame := slot.feather_tick / 2
					slot.feather_frame = 1 if frame == 3 else frame
					changed = changed or not slot.feather_outside
	if motion_active():
		_entry_cut.clear()
		changed = changed or _moving_art
		_phase += 1
		if force_motion or _phase == MOTION_END:
			_end_motion()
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


func paint(target: UrgalSurface, slot_index: int, aid: int, actor_origin: Vector2i,
		live: bool) -> void:
	var slot := _slots[slot_index]
	if slot.actor_id != aid:
		return
	# Clipping only controls actor-only redraw requests, not advance()'s
	# clocks. Never learn placement from a retained snapshot or moving pose.
	if live:
		var canvas := Rect2i(Vector2i.ZERO, target.image.get_size())
		slot.eye_outside = _outside(slot.eye, actor_origin, canvas)
		slot.feather_outside = _outside(slot.feather, actor_origin, canvas)
		slot.resting_paint_seen = true
	# 42D550: base actor first, then eye, then feather. Draw each actor's
	# patches before the subsequent slot so occlusion matches the base order.
	_paint_slot(target, slot, actor_origin, 128)


static func _outside(atlas: Atlas, origin: Vector2i, canvas: Rect2i) -> bool:
	return atlas != null and not canvas.intersects(Rect2i(origin + atlas.origin, atlas.cell))


static func _paint_slot(target: UrgalSurface, slot: Slot, origin: Vector2i, weight: int) -> void:
	_paint_atlas(target, slot.eye, slot.eye_frame, origin, weight)
	_paint_atlas(target, slot.feather, slot.feather_frame, origin, weight)


static func _paint_atlas(target: UrgalSurface, atlas: Atlas, frame: int, origin: Vector2i, weight: int) -> void:
	if atlas == null or (frame == 0 and not atlas.alpha):
		return
	var src_y := (frame if atlas.alpha else frame - 1) * atlas.cell.y
	var rect := Rect2i(Vector2i(0, src_y), atlas.cell)
	_blit_actor(target, atlas.surface, rect, origin + atlas.origin, weight, not atlas.alpha)


static func origin_for(slot: int, size: Vector2i, height: int) -> Vector2i:
	# Rest origin for base, overlays, snapshots and both motion banks.
	return Vector2i(160 * (slot + 1) - (size.x >> 1), int((height - size.y) / 2.0))


func paint_motion(target: UrgalSurface, load_actor: Callable, height: int) -> void:
	# Native component order is R,L,C for each bank, old bank first.
	if not _entry_cut.is_empty():
		for i in DRAW_ORDER:
			_paint_motion_panel(target, load_actor, height, _entry_cut[i], i, 0, 0, false)
		return
	for i in DRAW_ORDER:
		if _outgoing[i] != null:
			_paint_motion_panel(target, load_actor, height, _outgoing[i], i,
				SLOT_MARKS[i], _phase, true)
	for i in DRAW_ORDER:
		_paint_motion_panel(target, load_actor, height, _slots[i], i,
			_incoming_marks[i], _phase, false)


static func _paint_motion_panel(target: UrgalSurface, load_actor: Callable, height: int,
		slot: Slot, index: int, mark: int, phase: int, outgoing: bool) -> void:
	if slot.actor_id < 0:
		return
	var weight := 128
	if outgoing:
		weight = (MOTION_END - phase) * 16
	elif mark != 0 and mark == SLOT_MARKS[index]:
		weight = phase * 16
	if weight == 0:
		return
	var art: UrgalSurface = load_actor.call(slot.actor_id)
	if art == null:
		return
	var size := Vector2i(art.get_width(), art.get_height())
	var origin := origin_for(index, size, height)
	var displacement := 20 * (phase if outgoing else MOTION_END - phase)
	if mark == 2:
		origin.x -= displacement
	elif mark == 3:
		origin.x += displacement
	_blit_actor(target, art, Rect2i(Vector2i.ZERO, size), origin, weight, false)
	_paint_slot(target, slot, origin, weight)


static func _blit_actor(target: UrgalSurface, art: UrgalSurface, area: Rect2i, origin: Vector2i,
		weight: int, opaque: bool) -> void:
	if weight == 128:
		if opaque:
			target.blit_rect(art, area, origin)
		else:
			target.blit_alpha(art, area, origin)
		return
	# Clip in local panel coordinates before reading through either surface.
	var clip := Rect2i(Vector2i.ZERO, area.size).intersection(
		Rect2i(-origin, Vector2i(target.get_width(), target.get_height())))
	if not clip.has_area():
		return
	var window := target.image.get_region(Rect2i(origin + clip.position, clip.size))
	var src := art.image.get_region(Rect2i(area.position + clip.position, clip.size)).get_data()
	var dst := window.get_data()
	var codec := target.partial_alpha_codec
	var result := PackedByteArray()
	if codec != null and codec.has_method("actor_alpha_q7_rgba") and clip.get_area() >= 1024:
		result = codec.call("actor_alpha_q7_rgba", dst, src, weight, int(opaque))
	if result.size() != dst.size():
		result = mix_actor_rgba(dst, src, weight, opaque)
	window.set_data(clip.size.x, clip.size.y, false, Image.FORMAT_RGBA8, result)
	target.image.blit_rect(window, Rect2i(Vector2i.ZERO, clip.size), origin + clip.position)


static func mix_actor_rgba(dst: PackedByteArray, src: PackedByteArray, weight: int,
		opaque: bool) -> PackedByteArray:
	# SR RGB8 AlphaScale path 4C5B38 + 4C5B80/4C5C0C. Integer lanes
	# implement floor((D*(128-a)+S*a)/128), preserving destination A.
	const LANES := 0x00ff00ff
	var d := dst.to_int32_array()
	var s := src.to_int32_array()
	for i in d.size():
		var sv := s[i]
		var a := weight if opaque else (((sv >> 24) & 255) * weight) / 255
		if a == 0:
			continue
		var dv := d[i]
		var b := 128 - a
		var rb := ((((dv & LANES) * b + (sv & LANES) * a) >> 7) & LANES)
		var g := (((((dv >> 8) & 255) * b + ((sv >> 8) & 255) * a) >> 7) << 8)
		d[i] = (dv & 0xff000000) | rb | g
	return d.to_byte_array()
