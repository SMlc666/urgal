extends SceneTree

## Asset-free actual Musicu canvas/texture submission. No gameplay input.
const FIRST_L := 869395
const NEIGHBOR_K := 888294
const OPEN_PCM := 913752  # Orig x137; source column 26 touches x163.
const CLOSED_PCM := 914193  # Orig x136; complete clip only on this submitted frame.
const INK := Color8(233, 33, 179)
const PAPER := Color8(101, 126, 148)
var failures := 0


class SubmitTap extends UrgalFramebuffer:
	var unit: HyMusicuController
	var epoch := RefCounted.new()
	var _expected: Dictionary
	var _issued: Dictionary
	var _inside := false
	var _last_pcm := -1
	var fault := ""

	func scope() -> Array:
		if unit == null or unit.notes.size() != 2 or not unit.is_playing or unit.is_finished:
			return []
		return [epoch, unit, surface, unit.current_pcm_pos, unit.notes[0], unit.notes[1],
			unit.notes[0].pcm_pos, unit.notes[0].key, unit.notes[1].pcm_pos, unit.notes[1].key]

	func same(a: Array, b: Array) -> bool:
		if a.size() != 10 or b.size() != 10:
			return false
		for i in 10:
			if not is_same(a[i], b[i]):
				return false
		return true

	func arm() -> RefCounted:
		_expected = {}
		_issued = {}
		var before := scope()
		if before.is_empty():
			return null
		var clock: int = before[3]
		if clock < _last_pcm or clock < 0 or clock > 0x7fffffff:
			return null
		if before.slice(6) != [FIRST_L, "l", NEIGHBOR_K, "k"]:
			return null
		var token := RefCounted.new()
		_expected = {"token":token, "scope":before, "seq":perf_submit_sequence}
		return token

	func render_one(renderer: HyMusicuRenderer) -> void:
		if _expected.is_empty() or _inside:
			return
		_inside = true
		var drew := renderer.render_musicu_frame(unit)
		_inside = false
		if not drew or perf_submit_sequence != int(_expected.seq) + 1:
			_issued = {}

	func take(token: RefCounted) -> Dictionary:
		var row := _issued
		_issued = {}
		_expected = {}
		if row.is_empty() or not is_same(row.token, token) or not same(row.scope, scope()) \
				or row.seq != perf_submit_sequence or not is_same(row.texture, texture):
			return {}
		_last_pcm = row.scope[3]
		return row

	func present() -> void:
		if not _inside or _expected.is_empty():
			super.present()
			return
		var before := scope()
		var image: Image = surface.image
		var seq := perf_submit_sequence
		# These controls run inside submission, after the real renderer sampled
		# its clock. They never produce an accepted frame by copying a ticket.
		if fault == "torn_clock":
			unit.set_clock_pcm(unit.current_pcm_pos + 441)
		elif fault == "new_epoch":
			epoch = RefCounted.new()
		elif fault == "equal_foreign_row":
			unit.notes[0] = unit.notes[0].duplicate()
		elif fault == "torn_row_content":
			unit.notes[0].pcm_pos += 1
		super.present()
		if not same(before, _expected.scope) or not same(before, scope()) \
				or seq != _expected.seq or perf_submit_sequence != seq + 1 \
				or not is_same(image, surface.image) or not is_same(texture, _texture) \
				or texture == null or texture.get_size() != Vector2(640, 480) \
				or perf_submit_begin < 0 or perf_submit_end < perf_submit_begin:
			_issued = {}
			return
		_issued = {"token":_expected.token, "scope":before, "seq":perf_submit_sequence,
			"texture":texture, "pixel":image.get_pixel(163, 345)}


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _run() -> void:
	var tap := SubmitTap.new()
	root.add_child(tap)
	var surfaces := HySurfaceRenderer.new()
	surfaces.configure(null, tap)
	surfaces._surface_cache["SR/SongSheet"] = UrgalSurface.new(486, 180, PAPER)
	var notes := UrgalSurface.new(135, 132, Color.GREEN)
	# Generated stencil: only L stem tile (column 1,row 1), last source column.
	notes.image.set_pixel(27 + 26, 66, INK)
	surfaces._surface_cache["SR/SongNote"] = notes
	var renderer := HyMusicuRenderer.new()
	renderer.configure(surfaces)
	renderer.set_musicu_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").musicu())
	var mc := HyMusicuController.new()
	tap.unit = mc
	var chart := "%d,0,g,l\n%d,0,g,k" % [FIRST_L, NEIGHBOR_K]
	if not mc.load_chart_bytes(chart.to_ascii_buffer()):
		quit(1)
		return
	mc.project_chart(1, false)
	mc.start_session()
	tap.perf_sample = true
	var retained: RefCounted
	for pcm in [OPEN_PCM, CLOSED_PCM]:
		mc.set_clock_pcm(pcm)
		var token := tap.arm()
		tap.render_one(renderer)
		var r := tap.take(token)
		_check(not r.is_empty(), "same render and texture submission")
		if not r.is_empty():
			var x := 238 + int(FIRST_L / 441) - int(int(r.scope[3]) / 441)
			# The controller still supplies both rows to the real painter at
			# these two exact bins. The absent pixel is not row disposal.
			_check(r.scope[3] == pcm and mc.get_visible_notes(177282, 44982).size() == 2
				and x == (137 if pcm == OPEN_PCM else 136)
				and r.pixel == (INK if pcm == OPEN_PCM else PAPER), "one-column clip contrast in actual raster")
		_check(tap.take(token).is_empty(), "same ticket cannot be used twice")
		retained = token
	mc.set_clock_pcm(OPEN_PCM)
	_check(tap.arm() == null, "late rewind cannot acquire an old frame")
	# Inject the malformed read only for this negative: set_clock_pcm would
	# finish the chart and let the ordinary stage guard mask this test.
	mc.current_pcm_pos = 0x100000000 + CLOSED_PCM
	_check(mc.is_playing and not mc.is_finished and tap.arm() == null,
		"wrap-sized cursor cannot alias a previous bin")
	mc.set_clock_pcm(CLOSED_PCM)
	var stale := tap.arm()
	tap.present()
	_check(tap.take(stale).is_empty(), "unrelated texture submission cannot satisfy open ticket")
	for fault: String in ["torn_clock", "new_epoch", "equal_foreign_row", "torn_row_content",
			"stale_ticket", "unrelated_after_render"]:
		mc.notes[0].pcm_pos = FIRST_L
		mc.set_clock_pcm(CLOSED_PCM)
		tap.fault = fault
		var token := tap.arm()
		tap.render_one(renderer)
		if fault == "unrelated_after_render":
			tap.present()
		_check(tap.take(retained if fault == "stale_ticket" else token).is_empty(),
			"refuse " + fault)
	tap.free()
	if not failures:
		print("GENERATED_MUSICU_SAME_FRAME_CLOCK=PASS CPU_SUBMIT=OBSERVED CONTROLLER_CLOCK=MODELED PHYSICAL_DRAW=NOT_RUN ORIGINAL=NOT_RUN NATIVE_MISS=NOT_VERIFIED")
	quit(1 if failures else 0)
