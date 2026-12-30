extends RefCounted

## Retiring a player only detaches its callback. The immutable preparation
## job drains without ever touching the player's renderer or audio manager.
var _queue: HyAudioJobQueue


func enqueue(owner: Node, root: String, code: String, cached: AudioStreamWAV, done: Callable) -> void:
	if not is_instance_valid(_queue):
		_queue = HyAudioJobQueue.create(owner)
		owner.tree_exiting.connect(_shutdown, CONNECT_ONE_SHOT)
	_queue.submit(_decode.bind(root, code, cached), _finished.bind(done))


func cancel() -> void:
	if is_instance_valid(_queue):
		_queue.cancel()


func _shutdown() -> void:
	if is_instance_valid(_queue):
		_queue.release()
	_queue = null


static func _finished(result: Variant, done: Callable) -> void:
	if done.is_valid():
		done.call(result if result is Dictionary else {"error": "Song preparation failed"})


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
	if not visual.load_song_visuals(UrgalResourcePath.child(root, dir + "Song.pak"), engine.codec):
		var anime := visual.anime_error()
		return {"error": "Song image unavailable" if anime.is_empty() else "Song choreography unavailable: " + anime}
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
		wav = decoder.decode_audio_bytes(HyAudioManager.read_audio_file(path))
	decoder.free()
	if wav == null:
		return {"error": "Audio unavailable"}
	return {"chart": engine.musicu, "visual": visual, "keys": keys, "count": count, "wav": wav}
