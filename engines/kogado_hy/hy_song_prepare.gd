extends RefCounted

## One isolated decode at a time. The worker never references the player's
## scene, VFS, mutable song state or audio players, even after an ESC / retry.
var _thread: Thread
var _tree: SceneTree
var _next: Callable
var _done: Callable
var _owner: Node


func enqueue(owner: Node, root: String, code: String, cached: AudioStreamWAV, done: Callable) -> void:
	_owner = owner
	_tree = owner.get_tree()
	_next = _decode.bind(root, code, cached)
	_done = done
	if not _tree.process_frame.is_connected(_poll):
		_tree.process_frame.connect(_poll)
		owner.tree_exiting.connect(_shutdown)


func cancel() -> void:
	_next = Callable()
	_done = Callable()


func _shutdown() -> void:
	cancel()
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	_tree.process_frame.disconnect(_poll)
	_owner.tree_exiting.disconnect(_shutdown)


func _poll() -> void:
	if _thread != null:
		if _thread.is_alive():
			return
		var result: Variant = _thread.wait_to_finish()
		_thread = null
		if not _next.is_valid() and _done.is_valid():
			var callback := _done
			_shutdown()
			callback.call(result if result is Dictionary else {"error": "Song preparation failed"})
			return
	if not _next.is_valid():
		_shutdown()
		return
	# Start on a frame boundary, never finish on the same one. Even cached
	# preparation presents the retained frame before the chart takes over.
	_thread = Thread.new()
	var status := _thread.start(_next)
	_next = Callable()
	if status != OK:
		_thread = null
		var callback := _done
		_shutdown()
		callback.call({"error": "Song preparation unavailable"})


# A different song's bank may share a few names. Check the worker-owned
# samples, never a previous performance's cache or the archive entry count.
static func _bank_complete(notes: Array[Dictionary], keys: Dictionary) -> bool:
	for note in notes:
		var id := String(note.get("keysound", "")).strip_edges().to_lower()
		if id.is_empty():
			continue
		var wav: AudioStreamWAV = keys.get(id)
		if wav == null or wav.get_length() <= 0.0:
			return false
	return true


static func _decode(root: String, code: String, cached: AudioStreamWAV) -> Dictionary:
	var engine := UrgalKogadoHyEngine.new()
	engine.game_dir = root
	engine.codec = ClassDB.instantiate("UrgalHyCodec")
	engine.musicu = HyMusicuController.new()
	if not engine.load_song(code):
		return {"error": "Chart unavailable"}
	var dir := "Song/%s/" % code
	var visual := HyMusicuRenderer.new()
	if not visual.load_song_visuals(UrgalResourcePath.child(root, dir + "Song.pak"), engine.codec, engine.vfs, code):
		return {"error": "Song image unavailable"}
	# Detached decoder only; no Node is added to the tree or shared with it.
	var decoder := HyAudioManager.new()
	decoder.codec = engine.codec
	var count := decoder.preload_chart_keysounds(UrgalResourcePath.child(root, dir + "Key.pak"), engine.musicu.notes)
	if not _bank_complete(engine.musicu.notes, decoder._keysound_cache):
		decoder.free()
		return {"error": "Keysounds unavailable"}
	var keys := decoder._keysound_cache
	var wav := cached
	var path := UrgalResourcePath.child(root, dir + "song.adp")
	if wav == null and FileAccess.file_exists(path):
		wav = decoder.decode_audio_bytes(FileAccess.get_file_as_bytes(path))
	decoder.free()
	if wav == null:
		return {"error": "Audio unavailable"}
	return {"chart": engine.musicu, "visual": visual, "keys": keys, "count": count, "wav": wav}
