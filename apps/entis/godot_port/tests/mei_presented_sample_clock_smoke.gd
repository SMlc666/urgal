# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Clock = preload("res://scripts/mei_presented_sample_clock.gd")
const RATE := 44100
const OPENING_START := 4055568

func _initialize() -> void:
	_run.call_deferred()

func _check(value: bool, reason: String) -> bool:
	if value:
		return true
	printerr("FAIL consumed PCM clock: ", reason)
	quit(1)
	return false

func _run() -> void:
	var clock := Clock.new()
	if not _check(clock.bind(2, RATE, 0, 999999), "bind valid linear transport"):
		return
	var prior := 0
	for observed in [0, 0, 4096, 4096, 8192, 8192, 8192, 12288]:
		if not _check(clock.observe(2, observed, Clock.Flow.RUNNING) and clock.presented_transport_samples == observed and clock.source_cursor == observed and clock.source_cursor >= prior, "true 4096-sample bursts, no invented in-between sample"):
			return
		prior = observed
	await create_timer(0.05).timeout # Real wall time with no additional mixer input.
	if not _check(clock.observe(2, prior, Clock.Flow.RUNNING) and clock.source_cursor == prior, "wall time itself cannot advance"):
		return
	if not _check(clock.observe(2, 12301, Clock.Flow.STARVED) and clock.mixed_transport_samples == 12301 and clock.source_cursor == prior, "record actual mixed tail without publishing starvation"):
		return
	if not _check(clock.observe(2, 12301, Clock.Flow.PAUSED) and clock.observe(2, 12301, Clock.Flow.RUNNING) and clock.source_cursor == prior, "paused/resumed same count has no data credit"):
		return
	if not _check(clock.observe(2, 12302, Clock.Flow.RUNNING) and clock.source_cursor == 12302, "first genuine recovery sample resumes the exact cursor"):
		return
	if not _check(not clock.observe(2, 12301, Clock.Flow.RUNNING) and not clock.observe(7, 17777, Clock.Flow.RUNNING) and clock.source_cursor == 12302, "stale or regressed mixer callback has no mutation"):
		return

	if not _check(clock.bind(7, RATE, OPENING_START - 1, OPENING_START + 2205), "scope can bind a different committed mixer"):
		return
	if not _check(clock.picture_index(2521, 126000) == 1839 and clock.observe(7, 1, Clock.Flow.RUNNING) and clock.picture_index(2521, 126000) == 1840, "original exact integer frame threshold at hot seek origin"):
		return
	if not _check(not clock.observe(2, 999888, Clock.Flow.RUNNING) and clock.bind(7, RATE, OPENING_START - 1, OPENING_START + 2205) and clock.source_cursor == OPENING_START, "idempotent bind and no stale pre-seek samples"):
		return

	if not _check(clock.bind(9, RATE, 1000, 1100, 1000) and clock.delay_samples == 45, "reported device delay rounded toward safe holdback"):
		return
	if not _check(clock.observe(9, 40, Clock.Flow.RUNNING) and clock.source_cursor == 1000 and clock.observe(9, 91, Clock.Flow.RUNNING) and clock.source_cursor == 1046, "device shaping only subtracts confirmed samples"):
		return
	if not _check(not clock.observe(9, 99, Clock.Flow.SOURCE_EOF) and clock.observe(9, 100, Clock.Flow.SOURCE_EOF) and clock.is_source_eof and not clock.is_device_drained and clock.source_cursor == 1055, "source EOF never pretends downstream device is drained"):
		return
	if not _check(not clock.observe(9, 100, Clock.Flow.RUNNING) and clock.observe(9, 100, Clock.Flow.DEVICE_DRAINED) and clock.source_cursor == 1100 and clock.is_device_drained, "explicit exact device completion only"):
		return

	if not _check(clock.bind(11, RATE, 80, 119) and clock.observe(11, 38, Clock.Flow.RUNNING, 100), "repeated interval can begin after current start"):
		return
	if not _check(clock.observe(11, 39, Clock.Flow.RUNNING, 100) and clock.source_cursor == 119 and clock.loop_index == 0, "completed old interval alone does not claim next period"):
		return
	if not _check(clock.observe(11, 40, Clock.Flow.RUNNING, 100) and clock.source_cursor == 101 and clock.loop_index == 1, "first real wrapped counted frame opens new presentation iteration"):
		return
	if not _check(clock.observe(11, 58, Clock.Flow.RUNNING, 100) and clock.source_cursor == 119 and clock.loop_index == 1 and not clock.observe(11, 58, Clock.Flow.SOURCE_EOF, 100), "cycle end is not terminal and cannot fabricate new audible epoch"):
		return
	if not _check(clock.observe(11, 58 + 19 * 590 + 8, Clock.Flow.RUNNING, 100) and clock.source_cursor == 108 and clock.loop_index == 592, "many loops and non-dividing intervals have exact O(1) phase"):
		return
	if not _check(clock.bind(-17, RATE, 0, 10) and clock.observe(-17, 1, Clock.Flow.RUNNING)
		and clock.source_cursor == 1, "RefCounted playback identity may use the signed top bit"):
		return
	clock.clear()
	if not _check(not clock.observe(11, 99999, Clock.Flow.RUNNING, 100) and clock.source_cursor == 0, "clear prevents retired owner events"):
		return
	print("PASS observed PCM clock: pause, starvation, delayed EOF, hot seek, exact repeat seams")
	quit(0)
