extends SceneTree
## Asset-free submissions through the real UrgalFramebuffer ImageTexture path.
## No authored route or physical input is needed to exercise the recorder.

const CanvasWindow = preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const SAMPLE_GAP := 1_000_000
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await _complete_window()
	_phase_window()
	_missing_and_stale_endpoints()
	_lost_submission()
	_uncovered_time()
	_bounded_capture_and_unreadable_sample()
	print("Owned CPU canvas submit windows: ", "PASS" if _failures == 0 else "FAIL")
	quit(0 if _failures == 0 else 1)


func _framebuffer() -> UrgalFramebuffer:
	var fb := UrgalFramebuffer.new()
	root.add_child(fb)
	return fb


func _identity(image: Image) -> int:
	# Exact scalar for this generated pixel witness, not a whole-frame hash.
	return image.get_pixel(1, 1).to_rgba32()


func _complete_window() -> void:
	var fb := _framebuffer()
	var window := CanvasWindow.new()
	_need(window.attach(fb, _identity, 8, SAMPLE_GAP), "connects to the owned submit signal")
	fb.configure(8, 8)
	_need(fb.texture is ImageTexture, "the baseline actually creates a texture")
	var updates := {"count": 0}
	var on_update := func() -> void: updates.count += 1
	fb.texture.changed.connect(on_update)
	var black := _identity(fb.surface.image)
	# This is a fixture-local callback boundary, not a claim of user input.
	_need(window.mark_accepted(), "anchors only after a captured baseline")
	fb.present()
	await process_frame
	fb.surface.image.set_pixel(1, 1, Color.PURPLE)
	var purple := _identity(fb.surface.image)
	fb.present()
	fb.present()
	fb.surface.image.set_pixel(1, 1, Color.BLACK)
	fb.present()
	var observed := window.finish_settled(fb.perf_submit_sequence)
	_need(updates.count == 4, "four real updates including equal-content submissions")
	_need(observed.status == "observed" and observed.boundary == "cpu_canvas_submit"
		and observed.get("width") == 8 and observed.get("height") == 8, "closes at fresh stable submit")
	var samples: Array = observed.get("samples", [])
	_need(samples.size() == 5, "baseline + all four submits; no merging repeated identities")
	if samples.size() == 5:
		var seen: Array[int] = []
		for i in range(samples.size()):
			var sample: Dictionary = samples[i]
			_need(sample.keys().size() == 4 and sample.sequence == i, "bounded scalar and independent sequence")
			seen.append(sample.identity)
			if i + 1 < samples.size():
				_need(sample.to_next_submit_us == samples[i + 1].elapsed_us - sample.elapsed_us
					and sample.to_next_submit_us >= 0, "adjacent actual CPU submit intervals only")
		_need(seen == [black, black, purple, purple, black], "different intermediate state despite matching endpoints")
		_need(samples[0].elapsed_us <= 0 and samples[1].elapsed_us >= 0
			and samples[4].elapsed_us <= observed.settled_us and samples[4].to_next_submit_us == null,
			"both boundaries, and no fabricated duration for the final sample")
	_need(not fb.canvas_submitted.has_connections(), "always disconnects after finish")
	_need(window.finish_settled(fb.perf_submit_sequence).get("reason") == "capture_closed", "cannot reuse stale data")
	fb.texture.changed.disconnect(on_update)
	fb.free()


func _missing_and_stale_endpoints() -> void:
	for kind: String in ["acceptance_unverified", "baseline_missing", "no_post_action_sample", "settled_frame_unverified"]:
		var fb := _framebuffer()
		var window := CanvasWindow.new()
		if kind == "baseline_missing":
			fb.configure(8, 8) # Late attachment cannot reuse a resident old texture.
		_need(window.attach(fb, _identity, 8, SAMPLE_GAP), kind + ": attaches")
		if kind != "baseline_missing":
			fb.configure(8, 8)
		if kind != "acceptance_unverified":
			_need(window.mark_accepted() == (kind != "baseline_missing"), kind + ": acceptance control")
		var seq := fb.perf_submit_sequence
		if kind == "settled_frame_unverified":
			# The prior generation may not be used to seal this action.
			fb.present()
		_expect_incomplete(window.finish_settled(seq), kind)
		_need(not fb.canvas_submitted.has_connections(), kind + ": no attached observer after close")
		fb.free()


func _lost_submission() -> void:
	var fb := _framebuffer()
	var window := CanvasWindow.new()
	_need(window.attach(fb, _identity, 8, SAMPLE_GAP), "gap attaches")
	fb.configure(8, 8)
	_need(window.mark_accepted(), "gap anchors")
	var subscription := Callable(window, "_on_submit")
	# Intentional observer loss around a real texture update, not an invented row.
	fb.perf_sample = true
	fb.canvas_submitted.disconnect(subscription)
	fb.present()
	fb.canvas_submitted.connect(subscription)
	fb.present()
	_expect_incomplete(window.finish_settled(fb.perf_submit_sequence), "producer_sequence_gap")
	fb.free()


func _uncovered_time() -> void:
	var fb := _framebuffer()
	var window := CanvasWindow.new()
	_need(window.attach(fb, _identity, 8, 200_000), "sample-coverage control attaches")
	fb.configure(8, 8)
	_need(window.mark_accepted(), "sample-coverage control anchors")
	OS.delay_msec(225) # Generated no-observation interval, never a game timing claim.
	fb.present()
	_expect_incomplete(window.finish_settled(fb.perf_submit_sequence), "sample_coverage_gap")
	fb.free()


func _bounded_capture_and_unreadable_sample() -> void:
	for kind: String in ["capture_budget", "sample_unreadable", "canvas_changed"]:
		var fb := _framebuffer()
		var window := CanvasWindow.new()
		var source := {"readable": true}
		var sample := func(image: Image) -> int:
			return _identity(image) if source.readable else -1
		_need(window.attach(fb, sample, 2, SAMPLE_GAP), kind + ": small coverage budget attaches")
		fb.configure(8, 8)
		_need(window.mark_accepted(), kind + ": anchors")
		match kind:
			"capture_budget":
				fb.present()
				fb.present()
			"sample_unreadable":
				source.readable = false
				fb.present()
			"canvas_changed":
				fb.configure(16, 8)
		_expect_incomplete(window.finish_settled(fb.perf_submit_sequence), kind)
		fb.free()


func _expect_incomplete(report: Dictionary, reason: String) -> void:
	_need(report == {"status": "incomplete", "boundary": "cpu_canvas_submit", "reason": reason},
		reason + ": explicitly incomplete, with no comparable prefix")


func _need(ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL: ", detail)


func _phase_window() -> void:
	var fb := _framebuffer()
	var window := CanvasWindow.new()
	_need(window.attach(fb, _identity), "phase observation attaches")
	fb.configure(8, 8)
	var open := _identity(fb.surface.image)
	_need(window.mark_accepted(), "phase observation anchors at owned boundary")
	fb.surface.image.set_pixel(1, 1, Color.PURPLE)
	var closed := _identity(fb.surface.image)
	fb.present()
	fb.present() # Intentional repeated submission must not be removed by transport.
	fb.surface.image.set_pixel(1, 1, Color.BLACK)
	fb.present()
	var table := {open: ["open", "still"], closed: ["closed", "still"]}
	var report := window.finish_phases(fb.perf_submit_sequence, "fixture", PackedStringArray(["near", "far"]), table)
	_need(report.status == "observed" and report.scope == "fixture" and report.channels == ["near", "far"] and not report.has("identity")
		and report.samples.size() == 4, "closed phase report keeps every submitted ordinal, without raw IDs")
	if report.get("samples", []).size() == 4:
		for i in 4:
			var phase := "open" if i in [0, 3] else "closed"
			_need(report.samples[i][0] == i and report.samples[i][3] == [phase, "still"],
				"named profile phases preserve an interior change and same endpoints")
		_need(report.samples[3][2] == null, "terminal duration remains unknown")
	_need(window.finish_phases(fb.perf_submit_sequence, "fixture", PackedStringArray(["near", "far"]), table).reason == "capture_closed",
		"previous closed phase observation can't be claimed twice")
	window = CanvasWindow.new()
	_need(window.attach(fb, _identity) and not window.mark_accepted(), "missing baseline still fails")
	_need(window.finish_phases(fb.perf_submit_sequence, "fixture", PackedStringArray(["near", "far"]), table).reason == "baseline_missing",
		"unknown phase window yields no comparable ordered prefix")
	window = CanvasWindow.new()
	_need(window.attach(fb, _identity), "unreadable phase fixture attached")
	fb.present()
	_need(window.mark_accepted(), "unreadable phase fixture anchors")
	fb.surface.image.set_pixel(1, 1, Color.GREEN)
	fb.present()
	_need(window.finish_phases(fb.perf_submit_sequence, "fixture", PackedStringArray(["near", "far"]), table).reason == "unverified_phase_scope",
		"unsupported submission identity is not a missing phase")
	fb.free()
