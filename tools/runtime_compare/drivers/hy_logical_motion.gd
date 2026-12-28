extends RefCounted
## Independently sample closed product AVG deliveries for each bound facet. Private object
## identities bind the qualified fields but are never serialized.
var _eligible: Callable
var _owner: KogadoHyMainPlayer
var _before := {}
var _pending := {}
var _missed_ticks := {}
var _opened := false
var samples := {}
var observed := false
var delivery_closed := false
var logical_done := false
var done := false
var paint := "unverified"
var _paint_expected := false
var _calendar := {}
var _calendar_pending := {}
var _deferred_clock := false
var _clock_update := {}
var _clock_layer := {}
var _clock_frame := {}
var _prior_clock := {}


func _init(player: KogadoHyMainPlayer, eligible: Callable) -> void:
	_owner = player
	_eligible = eligible
	_paint_expected = not _clock_shape().is_empty()
	if not _paint_expected:
		var envelope := _clock_envelope()
		if not envelope.is_empty() and not envelope.settled:
			_calendar = envelope


# The existing actual visible TimeWin show may not yet have reached its
# settled geometry when the observer is attached to this same WAIT. Only
# the already-bound current positive show is retained: never a hidden,
# disabled, reversed or replaced calendar, or an inferred painted frame.
func _clock_envelope(submitted_state: Variant = null) -> Dictionary:
	if not is_instance_valid(_owner) or not _eligible.call():
		return {}
	var renderer := _owner.surface_renderer
	var fb := _owner.framebuffer
	if renderer == null or fb == null or renderer.is_transition_active():
		return {}
	var sub = renderer._subwin
	var presented: Dictionary = _owner._presented_avg if submitted_state == null else submitted_state
	if sub == null or not sub._calendar_allowed(presented) or not presented.get("time_enabled", false) \
			or int(presented.get("time_hour", -1)) < 0 or int(presented.get("time_minute", -1)) < 0:
		return {}
	var tree = sub.tree
	var win: Dictionary = tree.node("TimeWin")
	var sep: Dictionary = tree.node("TimeSep")
	if win.get("class") != "THyRGBPanel" or sep.get("class") != "THyRGBPanel" \
			or sep.get("parent") != "TimeWin" or sep.get("state", {}).get("blocks") != 1 \
			or not tree.visible("TimeWin"):
		return {}
	var bounds: Rect2i = tree.rect("TimeWin")
	var child: Rect2i = sep.local
	if not bounds.has_area() or not child.has_area() or bounds.size.x > fb.logical_size.x \
			or bounds.size.y > fb.logical_size.y or not Rect2i(Vector2i.ZERO, bounds.size).encloses(child):
		return {}
	var settled: bool = not sub._calendar_slides.has("TimeWin")
	var target := Vector2i(fb.logical_size.x - bounds.size.x, 0)
	if settled:
		if bounds.position != target:
			return {}
	else:
		var slide: Dictionary = sub._calendar_slides.TimeWin
		if slide.get("step") != 1 or bounds.position.x <= target.x or bounds.position.x > fb.logical_size.x \
				or bounds.position.y >= 0 or bounds.position.y < -bounds.size.y:
			return {}
	return {"id":[renderer,sub,tree,tree.input_layout_revision,fb,win.parent,bounds.size,child,sep.state.get("asset")],
		"position":bounds.position,"settled":settled}


func _retire_calendar() -> bool:
	_calendar.clear()
	_calendar_pending.clear()
	if _deferred_clock:
		done = true
		logical_done = true
		return false
	return true


func _retain_calendar(current: Dictionary, submitted := false) -> bool:
	if _calendar.is_empty():
		return true
	if current.is_empty() or current.id != _calendar.id:
		return _retire_calendar()
	if submitted:
		if current.position.x > _calendar.position.x or current.position.y < _calendar.position.y \
				or _calendar.settled and not current.settled:
			return _retire_calendar()
	elif current.position != _calendar.position or current.settled != _calendar.settled:
		return _retire_calendar()
	_calendar = current
	return true


# The real port ticks its calendar AFTER this existing logical observer's
# after callback. Only the actual ordinary CPU submission following that
# closed positive delivery may move the retained pose. An unsubmitted
# drift between observer entries does not qualify.
func _calendar_submitted(projection: int, state: Dictionary) -> void:
	if _calendar_pending.is_empty():
		return
	var pending := _calendar_pending
	_calendar_pending = {}
	if done or not is_instance_valid(_owner) or not _eligible.call():
		_retire_calendar()
		return
	var fb := _owner.framebuffer
	if fb == null or projection <= pending.projection \
			or projection != fb.submitted_input_projection or fb.perf_submit_sequence != pending.sequence + 1:
		_retire_calendar()
		return
	_retain_calendar(_clock_envelope(state), true)


# Current actual authored/fallback panel, already-cached drawable backing
# and complete unclipped destination. Do not perform an observer-only load.
func _clock_shape() -> Dictionary:
	if not _eligible.call():
		return {}
	var renderer := _owner.surface_renderer
	var fb := _owner.framebuffer
	if renderer == null or fb == null or renderer.is_transition_active():
		return {}
	var sub = renderer._subwin
	if sub == null or not sub.tree.visible("TimeWin") or sub._calendar_slides.has("TimeWin"):
		return {}
	var separator: Dictionary = sub.tree.node("TimeSep")
	if separator.get("parent") != "TimeWin" or separator.get("class") != "THyRGBPanel" \
			or separator.get("state", {}).get("blocks") != 1:
		return {}
	var roi: Rect2i = sub.tree.rect("TimeSep")
	var time: Rect2i = sub.tree.rect("TimeWin")
	if not roi.has_area() or roi.size.x > 64 or roi.size.y > 64 or time.intersection(roi) != roi \
			or Rect2i(Vector2i.ZERO, fb.logical_size).intersection(roi) != roi:
		return {}
	var art: UrgalSurface = renderer._surface_cache.get(separator.state.get("asset", ""))
	if art == null or not art.is_valid() or art.image.get_size() != roi.size \
			or art.image.get_format() != Image.FORMAT_RGBA8:
		return {}
	var ink := false
	var rgba := art.image.get_data()
	for i in range(3, rgba.size(), 4):
		if rgba[i] != 0:
			ink = true
			break
	if not ink:
		return {}
	return {"id": [sub, fb, time, roi, art], "roi": roi, "sub": sub}


func _crop(image: Image, roi: Rect2i) -> PackedByteArray:
	if image == null or image.get_format() != Image.FORMAT_RGBA8 \
			or Rect2i(Vector2i.ZERO, image.get_size()).intersection(roi) != roi:
		return PackedByteArray()
	return image.get_region(roi).get_data()


# Exact existing draw_calendar branch, not the logical visibility flag or
# an independently redrawn test surface. Only the tiny dynamic ROI stays
# in process memory, and later framebuffer submission must preserve it.
func observe_clock_paint(phase: String, sub: RefCounted, dst: UrgalSurface, state: Dictionary) -> void:
	if done or not _paint_expected or not _eligible.call():
		_clock_layer.clear()
		return
	var shape := _clock_shape()
	var visible: Variant = state.get("time_separator_visible")
	if shape.is_empty() or shape.sub != sub or dst != _owner.framebuffer.surface \
			or _clock_update.is_empty() or typeof(visible) != TYPE_BOOL \
			or _clock_update.values != [sub._separator_phase, int(visible)]:
		_clock_layer.clear()
		return
	var pixels := _crop(dst.image, shape.roi)
	if pixels.is_empty():
		_clock_layer.clear()
		return
	if phase == "before":
		_clock_layer = {"id": shape.id, "roi": shape.roi, "visible": visible, "before": pixels,
			"state": state, "sequence": _owner.framebuffer.perf_submit_sequence}
	elif phase == "after" and not _clock_layer.is_empty() and not _clock_layer.has("after") \
			and _clock_layer.id == shape.id and _clock_layer.visible == visible and _clock_layer.state == state:
		_clock_layer.after = pixels
	else:
		_clock_layer.clear()


func submitted_canvas(sequence: int, _t_us: int, image: Image) -> void:
	_clock_frame.clear()
	if done or not _eligible.call() or not _clock_layer.has("after"):
		_clock_layer.clear()
		return
	var fb := _owner.framebuffer
	if sequence != _clock_layer.sequence + 1 or sequence != fb.perf_submit_sequence \
			or image != fb.surface.image or fb.submitted_input_projection <= 0 \
			or _crop(image, _clock_layer.roi) != _clock_layer.after:
		_clock_layer.clear()
		return # A later overlay, unrelated submission or incomplete frame.
	_clock_frame = _clock_layer.duplicate()
	_clock_frame.sequence = sequence
	_clock_frame.projection = fb.submitted_input_projection
	_clock_layer.clear()


func submitted_avg(projection: int, state: Dictionary) -> void:
	_calendar_submitted(projection, state)
	if _clock_frame.is_empty():
		return
	var frame := _clock_frame
	_clock_frame = {}
	if done or not _eligible.call() or frame.projection != projection or frame.state != state \
			or _owner.framebuffer.submitted_input_projection != projection or _clock_shape().get("id") != frame.id:
		return
	if paint == "unverified" and not _prior_clock.is_empty() and _prior_clock.id == frame.id \
			and _prior_clock.sequence < frame.sequence and _prior_clock.before == frame.before \
			and _prior_clock.visible != frame.visible:
		paint = "stationary" if _prior_clock.after == frame.after else "changed"
		done = logical_done
	_prior_clock = frame


func _state(player: KogadoHyMainPlayer) -> Dictionary:
	var renderer := player.surface_renderer
	if renderer == null or renderer.is_transition_active() or not _eligible.call():
		return {}
	var state := {}
	var sub = renderer._subwin
	if sub != null and sub.tree.visible("TimeWin") and not sub._calendar_slides.has("TimeWin"):
		state.clock = {"id": [sub, sub.tree.rect("TimeWin")],
			"values": [sub._separator_phase, int(sub.time_separator_visible())],
			"fraction": sub._separator_fraction}
	if player.config_state.effect_mode != 0:
		return state
	var stage := player._last_committed_stage_state
	var presented := player._presented_avg
	if presented.get("masked_window_rain", false) and presented.get("stage_asset") == stage.get("stage_asset") 			and stage.get("stage_asset") == renderer._window_weather_asset and renderer._retained_weather == null 			and renderer._window_weather != null and renderer._window_weather_source != null 			and (renderer._window_weather_mask != null or (renderer._window_weather_unmasked and renderer._window_weather_unmasked_ink)):
		state.rain5 = {"id": [renderer._window_weather, renderer._window_weather_source, renderer._window_weather_mask],
			"values": [renderer._window_weather.tick_counter],
			"fraction": renderer._window_weather_fraction}
	var actors := renderer.stage_actors
	var chars = stage.get("chars", [])
	if actors.motion_active() or chars.size() != 3 or chars != player.engine.vm.active_chars or chars != presented.get("chars"):
		return state
	for i in 3:
		var slot = actors._slots[i]
		if slot.actor_id < 0 or slot.actor_id != chars[i] or not slot.resting_paint_seen:
			continue
		if slot.eye != null and slot.eye.surface != null and slot.eye.surface.is_valid() and not slot.eye_outside:
			state["eye%d" % i] = {"id": [actors, slot, slot.eye, slot.eye.surface],
				"values": [slot.blink_counter, slot.eye_frame], "fraction": actors._fraction}
		if slot.feather != null and slot.feather.surface != null and slot.feather.surface.is_valid() and not slot.feather_outside:
			state["feather%d" % i] = {"id": [actors, slot, slot.feather, slot.feather.surface],
				"values": [slot.feather_tick, slot.feather_frame], "fraction": actors._fraction}
	return state


# Independent actual normal scheduler delivery, supplied at the outer
# AVG call rather than inside the individual update helper. Bound to
# short finite ordinary frame deltas; an unobserved or torn call is not
# evidence of an absent update.
func _ordinary_delta(delivery: Dictionary) -> float:
	var value: Variant = delivery.get("delta")
	return value if typeof(value) == TYPE_FLOAT and is_finite(value) and value >= 0.000001 and value <= 0.25 else 0.0


func _missing_delivery(facet: String, before: Dictionary, after: Dictionary, delta: float) -> bool:
	# For the exact qualified bindings below, all three production
	# helpers consume this same positive delta using their independent
	# 30Hz fraction. Replaced/dormant/disabled/masked-out facets never
	# reach here. Check actual state AND actual fraction, not a guessed
	# elapsed tick count. Only a proved missing step enlarges the bound.
	var a: Variant = before.get("fraction")
	var b: Variant = after.get("fraction")
	if delta <= 0.0 or typeof(a) != TYPE_FLOAT or typeof(b) != TYPE_FLOAT \
			or not is_finite(a) or not is_finite(b) or a < -0.00001 or a >= 1.00001 \
			or b < -0.00001 or b >= 1.00001 or before.values != after.values:
		_missed_ticks.erase(facet)
		return false
	var due := float(a) + delta * 30.0
	var expected := floori(due + 0.000001)
	var remaining := due - expected
	if facet.begins_with("eye") or facet.begins_with("feather"):
		remaining = maxf(0.0, remaining)
	# If the normal accumulator would change and it did not, its actual
	# scheduler step is absent. Even integral-tick deltas can prove
	# absence from invariant logical counters: normal clock/actor steps
	# must change; two-or-more type-5 rain ticks with counter zero may
	# regenerate and legitimately retain zero, so that case is unknown.
	var no_accumulation: bool = a == b and absf(remaining - a) > 0.00001
	var no_expected_update: bool = expected > 0 and \
		(facet != "rain5" or expected == 1 or before.values[0] == 1)
	if not (no_accumulation or no_expected_update):
		_missed_ticks.erase(facet)
		return false
	_missed_ticks[facet] = float(_missed_ticks.get(facet, 0.0)) + delta * 30.0
	# Avoid a fractional/rounding edge or a single missing callback;
	# consecutive qualified closed ordinary deliveries must span two
	# tick periods, with no actual consumed-tick receipt or state change.
	return _missed_ticks[facet] >= 2.0


# The engine's three accumulators can deliver on different frames. Bind
# candidates only at the first actual closed delivery, then retain each
# independent first qualified observation. A changed/missing owner is
# retired unresolved, never replaced by a newly appearing layer.
func _close_logical(after: Dictionary, delivery: Dictionary) -> bool:
	var delta := _ordinary_delta(delivery)
	# A completely unqualified first closed update may precede the
	# already-bound calendar settling. Do not overwrite any positive first
	# observation or admit other newly appearing late facets.
	if not observed and _before.is_empty() and not _calendar.is_empty():
		_deferred_clock = true
	if _deferred_clock:
		if _calendar.is_empty() or not _calendar.settled or not _before.has("clock") or not after.has("clock"):
			return false
		_before = {"clock":_before.clock}
		after = {"clock":after.clock}
		_deferred_clock = false
		_paint_expected = not _clock_shape().is_empty()
	_calendar.clear()
	_calendar_pending.clear()
	if not observed:
		for facet: String in _before:
			_pending[facet] = _before[facet].id
		observed = true
	for facet: String in _pending.keys():
		if not _before.has(facet) or not after.has(facet) \
				or _before[facet].id != _pending[facet] or after[facet].id != _pending[facet]:
			_pending.erase(facet)
			_missed_ticks.erase(facet)
			continue
		var ticks: int = delivery.clock if facet == "clock" else delivery.rain if facet == "rain5" else delivery.actor
		if ticks > 0:
			samples[facet] = {"ticks": ticks, "before": _before[facet].values,
				"after": after[facet].values}
			_pending.erase(facet)
			_missed_ticks.erase(facet)
		elif _missing_delivery(facet, _before[facet], after[facet], delta):
			# No fabricated consumed ticks or synthetic before/after row.
			samples[facet] = {"delivery": "omitted"}
			_pending.erase(facet)
			_missed_ticks.erase(facet)
	return _pending.is_empty()


func observe(phase: String, player: KogadoHyMainPlayer, delivery: Dictionary) -> void:
	if done:
		return
	if player != _owner or not _eligible.call():
		# Do not combine samples across a replaced/lost WAIT lifetime.
		_before.clear()
		_clock_update.clear()
		_prior_clock.clear()
		_clock_layer.clear()
		_clock_frame.clear()
		paint = "unverified"
		_pending.clear()
		_missed_ticks.clear()
		_calendar.clear()
		_calendar_pending.clear()
		_deferred_clock = false
		samples.clear()
		observed = false
		delivery_closed = false
		done = true
		_opened = false
		return
	if phase == "before":
		# No actual CPU submission may have followed the last closed
		# delivery. In that case its previous pose must remain unchanged.
		_calendar_pending.clear()
		if _opened:
			if not _retire_calendar():
				return
			# The previous visit never closed; do not reuse its budget.
			_missed_ticks.clear()
			_clock_update.clear()
			_prior_clock.clear()
		if not _calendar.is_empty() and not _retain_calendar(_clock_envelope()):
			return
		_before = _state(player)
		_opened = true
		return
	if phase != "after" or not _opened:
		_retire_calendar()
		_before.clear()
		_missed_ticks.clear()
		_clock_update.clear()
		_prior_clock.clear()
		_opened = false
		return
	_opened = false
	if not _calendar.is_empty() and not _retain_calendar(_clock_envelope()):
		return
	if not (_ordinary_delta(delivery) > 0.0 or delivery.clock > 0 or delivery.actor > 0 or delivery.rain > 0):
		_before.clear()
		_missed_ticks.clear()
		return
	delivery_closed = true
	var after := _state(player)
	if delivery.clock > 0:
		_clock_update.clear()
		if _before.has("clock") and after.has("clock") and _before.clock.id == after.clock.id:
			var next: int = (_before.clock.values[0] + delivery.clock) % 30
			if after.clock.values == [next, int(next < 15)]:
				_clock_update = after.clock
	logical_done = _close_logical(after, delivery)
	if _deferred_clock and not _calendar.is_empty() and _ordinary_delta(delivery) > 0.0:
		var fb := _owner.framebuffer
		_calendar_pending = {"sequence":fb.perf_submit_sequence,"projection":fb.submitted_input_projection}
	_before.clear()
	done = logical_done and (not _paint_expected or paint != "unverified")
