# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Host = preload("res://scripts/csx_host.gd")

class Player extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		set_process(false)
		host_window_canvas = Control.new()
		add_child(host_window_canvas)

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, reason: String) -> bool:
	if not ok:
		printerr("FAIL native Shading budget: ", reason)
		quit(1)
	return ok

func _snapshot(codec: Object) -> Dictionary:
	return codec.call("get_process_media_budget")

func _reservation_ref(texture: TextureRect) -> WeakRef:
	# Avoid holding a Godot Variant temporary across an await in _run.
	return weakref(texture.get_meta("native_shading_reservation"))


func _hash_levels(levels: Array) -> Array[String]:
	var hashes: Array[String] = []
	for payload: PackedByteArray in levels:
		var sha := HashingContext.new()
		sha.start(HashingContext.HASH_SHA256)
		sha.update(payload)
		hashes.append(sha.finish().hex_encode())
	return hashes

func _check_native_build(codec: Object, rgba: PackedByteArray, width: int, height: int,
		expected: PackedStringArray, base: Dictionary) -> bool:
	var direct: Array = codec.call("build_shading_levels", rgba, width, height)
	var hashes := _hash_levels(direct)
	if not _check(hashes.size() == 5 and PackedStringArray(hashes) == expected,
		"legacy utility matches independent five-level CPU RGBA witnesses: %s" % [hashes]):
		return false
	direct.clear()
	if not _check(_snapshot(codec)["reserved_bytes"] == base["reserved_bytes"], "legacy transient peak released"):
		return false

	var admitted: Dictionary = codec.call("begin_shading_levels", width, height)
	if not _check(admitted.get("ok", false), "owned build admits before image staging"):
		return false
	var phase := _snapshot(codec)
	var scratch := 8 * rgba.size() + width * 4 * (1 if height <= 2 else 3)
	if not _check(phase["scratch_bytes"] - base["scratch_bytes"] == scratch, "all five outputs and CPU working peak admitted"):
		return false
	var token: RefCounted = admitted["reservation"]
	var staged: Array = token.call("build_levels", rgba)
	if not _check(_hash_levels(staged) == hashes and (token.call("build_levels", rgba) as Array).is_empty(),
		"owned build result exact and one-shot"):
		return false
	staged.clear()
	if not _check(token.call("finish_upload") and not token.call("finish_upload"), "one explicit upload handoff"):
		return false
	phase = _snapshot(codec)
	return _check(phase["scratch_bytes"] == base["scratch_bytes"] and phase["frame_bytes"] - base["frame_bytes"] == 5 * rgba.size(),
		"staging peak atomically transitions to logical cache reservation")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() == 7 and ClassDB.class_exists("YzkCodec"),
		"pass real ERI, real PCM16 MEI and five independent level SHA-256 witnesses"):
		return
	var image_path := args[0]
	var movie_path := args[1]
	var expected := args.slice(2)
	var before_image := FileAccess.get_sha256(image_path)
	var before_movie := FileAccess.get_sha256(movie_path)
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var base := _snapshot(codec)
	var decoded: Dictionary = codec.call("decode_eri", FileAccess.get_file_as_bytes(image_path))
	if not _check(decoded.get("ok", false), "original ERI decoded as the shading source"):
		return
	var rgba: PackedByteArray = decoded["data"]
	var width := int(decoded["width"])
	var height := int(decoded["height"])
	if not _check_native_build(codec, rgba, width, height, expected, base):
		return
	if not _check(_snapshot(codec)["reserved_bytes"] == base["reserved_bytes"], "native Array and reservation owners let go"):
		return

	# Valid worker requests reserve the process cap even when their results
	# are ready but have not been published. Never touch the real resources.
	var first: Object = ClassDB.instantiate("YzkCodec")
	var second: Object = ClassDB.instantiate("YzkCodec")
	if not _check(first.call("queue_mei_open", movie_path, false) > 0 and second.call("queue_mei_open", movie_path, false) > 0,
		"valid MEI work provides shared pressure"):
		return
	var full := _snapshot(codec)
	if not _check(full["reserved_bytes"] == full["limit_bytes"], "two valid MEI opens hold the global cap"):
		return
	var player := Player.new()
	root.add_child(player)
	var sprite := Host.HostSprite.new(142, null)
	sprite.is_visible = true
	sprite.image = Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, rgba)
	sprite.texture = ImageTexture.create_from_image(sprite.image)
	sprite.size = Vector2i(width, height)
	sprite.fields["effect_type"] = "ShadingOff"
	sprite.blending = 128
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var texture := wrapper.get_node("NativeTexture") as TextureRect
	if not _check(texture.has_meta("native_shading_retry") and not texture.has_meta("native_shading_key")
		and not texture.has_meta("native_shading_reservation"), "temporary refusal leaves neither a successful key nor an uncharged cache"):
		return
	var refusals := int(_snapshot(codec)["refusals"])
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	if not _check(_snapshot(codec)["refusals"] == refusals, "ordinary projection respects retry backoff"):
		return
	first.call("cancel_mei_background", true)
	second.call("cancel_mei_background", true)
	first = null
	second = null
	var retry_deadline := int(texture.get_meta("native_shading_retry")[1])
	while Time.get_ticks_msec() <= retry_deadline:
		await create_timer(0.01).timeout
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	var levels: Array = texture.get_meta("native_shading_levels", [])
	if not _check(levels.size() == 5 and not texture.has_meta("native_shading_retry")
		and texture.has_meta("native_shading_reservation") and not sprite.image.is_empty()
		and sprite.image.get_data() == rgba, "retry levels=%d retry=%s owned=%s input=%s ledger=%s" % [
			levels.size(), texture.get_meta("native_shading_retry", []), texture.has_meta("native_shading_reservation"),
			sprite.image.get_data() == rgba, _snapshot(codec)]):
		return
	var material := texture.material as ShaderMaterial
	if not _check(material != null and bool(material.get_shader_parameter("shading_levels_ready")),
		"actual effect material binds the admitted levels"):
		return
	var projected := _snapshot(codec)
	if not _check(projected["scratch_bytes"] == base["scratch_bytes"] and projected["frame_bytes"] == base["frame_bytes"] + 5 * rgba.size(),
		"staged CPU arrays dropped; one explicit render owner retains the charge"):
		return
	var token := _reservation_ref(texture)
	sprite.fields["effect_type"] = ""
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	await process_frame
	if not _check(levels.is_empty() and token.get_ref() == null and _snapshot(codec)["reserved_bytes"] == base["reserved_bytes"]
		and not material.get_shader_parameter("shading_levels_ready"), "deactivation unbinds shader, clears levels and releases the owner"):
		return

	sprite.fields["effect_type"] = "ShadingLight"
	player._sync_host_sprite(sprite, player.host_window_canvas, {}, false)
	if not _check(texture.has_meta("native_shading_reservation"), "reactivation gets a new explicit owner"):
		return
	token = _reservation_ref(texture)
	player._shutdown_runtime_session()
	await process_frame
	if not _check(token.get_ref() == null and _snapshot(codec)["reserved_bytes"] == base["reserved_bytes"]
		and FileAccess.get_sha256(image_path) == before_image and FileAccess.get_sha256(movie_path) == before_movie,
		"teardown owner=%s ledger=%s unchanged=%s/%s" % [
			token.get_ref() != null, _snapshot(codec), FileAccess.get_sha256(image_path) == before_image,
			FileAccess.get_sha256(movie_path) == before_movie]):
		return
	player.free()
	print("PASS Shading budget: historical RGBA matches 5/5; transient contention recovers, logical cache=%d, teardown baseline=%d" % [
		5 * rgba.size(), base["reserved_bytes"]])
	quit(0)
