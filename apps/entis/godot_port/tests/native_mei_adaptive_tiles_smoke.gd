# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

class Player extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, reason: String) -> bool:
	if not ok:
		printerr("FAIL adaptive MEI: ", reason)
		quit(1)
	return ok

func _poll(codec: Object, method: StringName, request: int) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 30000
	while request > 0 and Time.get_ticks_msec() < deadline:
		var result: Dictionary = codec.call(method, request)
		if result.get("status", 2) != 2:
			return result
		await create_timer(0.001).timeout
	return {}

func _seek(player: Player, target: int, adaptive: bool) -> Dictionary:
	player._cancel_mei_background(true)
	player.mei_adaptive_tiles_enabled = adaptive
	var requested := player._queue_mei_background(target)
	var result := await _poll(player.mei_movie_codec, &"poll_mei_background", requested)
	player._mei_background_generation = 0
	return result

func _payload(result: Dictionary) -> Dictionary:
	# Compare all emitted RGBA and reference/anchor bytes, not Godot wrappers.
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var indices: Array[int] = []
	for frame: Dictionary in result["frames"]:
		indices.append(int(frame["index"]))
		hash.update(frame["rgba"])
	hash.update(result["anchor_rgba"])
	return {"indices": indices, "anchor": result["anchor_index"], "sha256": hash.finish().hex_encode()}

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() == 1 and ClassDB.class_exists("YzkCodec"), "pass one original opening.mei"):
		return
	var fixture := args[0]
	var original := FileAccess.get_sha256(fixture)
	if not _check(not original.is_empty(), "read-only fixture accessible"):
		return
	var player := Player.new()
	root.add_child(player)
	var default_gate := player.mei_adaptive_tiles_enabled
	if not _check(not default_gate, "project setting must default off"):
		return
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var opened := await _poll(codec, &"poll_mei_open", int(codec.call("queue_mei_open", fixture, false)))
	if not _check(opened.get("status", -1) == 1, "original opening prepared: %s" % opened.get("error", "")):
		return
	player.mei_movie_codec = codec
	player.mei_movie_decoded = opened["decoded"]
	player.mei_movie_width = opened["decoded"]["width"]
	player.mei_movie_height = opened["decoded"]["height"]
	player.mei_movie_anchor_index = 0
	player.mei_movie_anchor_rgba = opened["decoded"]["first_frame_reference_rgba"]
	var baseline: Dictionary = codec.call("get_mei_tile_stats")
	var scalar := await _seek(player, 11, false)
	if not _check(scalar.get("status", -1) == 1, "serial worker seek"):
		return
	var serial_stats: Dictionary = codec.call("get_mei_tile_stats")
	if not _check(serial_stats["parallel_dispatches"] == baseline["parallel_dispatches"], "default worker does not start helper"):
		return
	var selected := await _seek(player, 11, true)
	if not _check(selected.get("status", -1) == 1 and _payload(scalar) == _payload(selected),
		"selection must keep original frame bytes, anchor and order"):
		return
	var adaptive: Dictionary = codec.call("get_mei_tile_stats")
	var eligible := OS.get_name() == "Linux" and int(adaptive["lane_limit"]) >= 2
	if not _check((int(adaptive["parallel_dispatches"]) > int(serial_stats["parallel_dispatches"])) == eligible,
		"eligible real opening must actually dispatch parallel rows; gated builds stay serial"):
		return

	var scalar_group := await _seek(player, -1, false)
	var adaptive_group := await _seek(player, -1, true)
	if not _check(scalar_group.get("status", -1) == 1 and adaptive_group.get("status", -1) == 1
		and _payload(scalar_group) == _payload(adaptive_group), "next-group prefetch uses the same rows and anchors"):
		return

	var dispatched := player._queue_mei_background(1600)
	if not _check(dispatched > 0, "late real seek queued"):
		return
	player._cancel_mei_background(true)
	var wanted := await _seek(player, 11, true)
	if not _check(wanted.get("status", -1) == 1 and _payload(selected) == _payload(wanted),
		"retired requests do not pollute subsequent helper work"):
		return
	var stats: Dictionary = codec.call("get_mei_tile_stats")
	if not _check(int(stats["helper_starts"]) == (1 if eligible else 0) and int(stats["active_lanes"]) == 0,
		"one shared helper, no native lane still leased"):
		return

	var sync: Dictionary = codec.call("decode_mei_i_frame", PackedByteArray(), 0)
	if not _check(sync.get("ok", false) and codec.call("get_mei_tile_stats")["parallel_dispatches"] == stats["parallel_dispatches"],
		"synchronous decoding has no optional helper dispatch"):
		return
	player._cancel_mei_background(true)
	player.free()
	if not _check(FileAccess.get_sha256(fixture) == original, "no changes to original assets"):
		return
	print("PASS native adaptive MEI eligible=%s result=%s metrics=%s" % [eligible, _payload(selected), stats])
	quit(0)
