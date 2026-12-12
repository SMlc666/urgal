extends SceneTree

var movie: Object
var surface: TextureRect
var shown_lease: RefCounted


func _initialize() -> void:
	call_deferred("_run")


func _require(ok: bool, explanation: String) -> bool:
	if not ok:
		printerr("LOT GODOT FAIL: ", explanation)
		quit(1)
	return ok


func _poll(method: StringName, ticket: int) -> Dictionary:
	var end := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < end:
		var event: Dictionary = movie.call(method, ticket)
		if event["status"] != 0:
			return event
		await process_frame
	return {"status": -1, "error": "worker timeout"}


func _wait_until(predicate: Callable) -> bool:
	var end := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < end:
		if predicate.call():
			return true
		await process_frame
	return false


func _show(event: Dictionary, meta: Dictionary, target: int) -> String:
	if not _require(event["status"] == 1, "frame publication: " + str(event.get("error"))):
		return ""
	var anchor := target + (1 if target in [1, 3, 5] else 0)
	if not _require(event["index"] == target and event["anchor"] == anchor
			and event["ready_count"] == anchor - target + 1, "stored index / anchor / ready tail"):
		return ""
	var width: int = meta["width"]
	var height: int = meta["height"]
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, event["rgba"])
	if not _require(image != null and not image.is_empty(), "Godot CPU image"):
		return ""
	var next_texture := ImageTexture.create_from_image(image)
	if not _require(next_texture != null, "Godot texture publication"):
		return ""
	surface.texture = next_texture
	shown_lease = event["lease"]
	# Headless still checks transported Godot Image bytes and the actual node
	# texture identity, but its dummy server cannot prove renderer readback.
	var received := next_texture.get_image() if DisplayServer.get_name() != "headless" else image
	if not _require(received != null and received.get_width() == width
			and received.get_height() == height and surface.texture == next_texture,
			"texture receiver and dimensions"):
		return ""
	var data := received.get_data()
	for offset in range(3, data.size(), 4):
		if not _require(data[offset] == 255, "nonopaque official RGB frame"):
			return ""
	received.convert(Image.FORMAT_RGB8)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(received.get_data())
	return hash.finish().hex_encode()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _require(args.size() in [2, 3] and ClassDB.class_exists(&"YzkLotFixtureWitness")
			and not ClassDB.class_exists(&"YzkCodec"), "load only the standalone witness"):
		return
	movie = ClassDB.instantiate(&"YzkLotFixtureWitness")
	surface = TextureRect.new()
	root.add_child(surface)
	var filter := args[1].to_int()
	if args.size() == 3:
		var unapproved := FileAccess.get_file_as_bytes(args[2])
		var rejection: Dictionary = await _poll(&"poll_open", movie.submit_open(unapproved))
		if not _require(rejection["status"] == -1 and rejection.get("error") == "Not a pinned SDK LOT fixture."
				and movie.budget()["total"] == 0, "a valid but unpinned SDK clip must not enter LOT"):
			return
	var encoded := FileAccess.get_file_as_bytes(args[0])
	var opened: int = movie.submit_open(encoded)
	if not _require(opened > 0, "open enqueue"):
		return
	encoded.clear() # Native job owns bytes independently of engine container.
	var meta: Dictionary = await _poll(&"poll_open", opened)
	if not _require(meta["status"] == 1 and meta["stored_frames"] == 7
			and meta["duration_ms"] == 350 and movie.budget()["source"] > 0, "pinned SDK timeline and owner"):
		return
	var baseline: int = movie.budget()["total"]
	var photos := []
	for index in range(7):
		var ticket: int = movie.submit_seek(index, filter, false)
		if not _require(ticket > 0, "queued actual worker seek"):
			return
		var event: Dictionary = await _poll(&"poll_seek", ticket)
		var digest := _show(event, meta, index)
		if digest.is_empty():
			return
		photos.append(digest)
	if not _require(movie.submit_seek(7, filter, false) == 0 and
			movie.submit_seek(2, 17, false) == 0, "exclusive end / filter gate"):
		return
	var held_texture: Texture2D = surface.texture
	var active: int = movie.submit_seek(3, filter, true)
	if not _require(active > 0 and await _wait_until(func(): return movie.seek_cooked(active)),
			"cancel only after real decode completes"):
		return
	var occupied: int = movie.budget()["total"]
	movie.cancel_seek()
	if not _require(occupied > baseline and await _wait_until(func(): return movie.idle())
			and movie.poll_seek(active)["status"] == 0 and surface.texture == held_texture,
			"active cancelled generation never published / replaced view"):
		return
	var superseded: int = movie.submit_seek(1, filter, true)
	if not _require(superseded > 0 and await _wait_until(func(): return movie.seek_cooked(superseded)),
			"supersede a real cooked frame"):
		return
	var replacement: int = movie.submit_seek(5, filter, false)
	if not _require(replacement > superseded, "replacement admission"):
		return
	held_texture = null
	var next: Dictionary = await _poll(&"poll_seek", replacement)
	var result := _show(next, meta, 5)
	next.clear()
	if not _require(not result.is_empty() and movie.poll_seek(superseded)["status"] == 0,
			"only replacement frame published"):
		return
	var closing: int = movie.submit_seek(4, filter, true)
	if not _require(closing > 0 and await _wait_until(func(): return movie.seek_cooked(closing)),
			"close with cooked active generation"):
		return
	movie.close()
	if not _require(await _wait_until(func(): return movie.idle()), "close must retire workers"):
		return
	var retained: Dictionary = movie.budget()
	var peak: int = retained["high_water"]
	if not _require(movie.poll_seek(closing)["status"] == 0 and retained["source"] == 0
			and retained["frame"] > 0 and retained["total"] == retained["frame"]
			and peak <= retained["limit"], "snapshot retired while texture lease survives"):
		return
	surface.texture = null
	shown_lease = null
	if not _require(movie.budget()["total"] == 0, "final witness ledger has no owners"):
		return
	print("LOT_GODOT_RESULT ", JSON.stringify({"filter": filter, "pictures": photos,
		"replacement": result, "width": meta["width"], "height": meta["height"],
		"audio_samples": meta["declared_samples"], "has_audio": meta["has_audio"],
		"active_canceled": 1, "active_superseded": 1, "active_closed": 1,
		"readback": DisplayServer.get_name() != "headless", "high_water": peak}))
	movie = null
	quit()
