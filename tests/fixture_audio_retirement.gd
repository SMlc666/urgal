extends RefCounted

## Observe real AudioServer playback retirement without holding the transport alive.
const DEADLINE_MS := 1000
var _watched: Dictionary[int, Dictionary] = {}


func watch(player: AudioStreamPlayer) -> bool:
	if not is_instance_valid(player) or not player.has_stream_playback():
		return false
	var playback := player.get_stream_playback()
	if playback == null:
		return false
	_watched[playback.get_instance_id()] = {"ref": weakref(playback), "name": String(player.name)}
	return true


func detach_streams(owner: Node) -> int:
	var observed := 0
	for child in owner.get_children():
		var player := child as AudioStreamPlayer
		if player == null:
			continue
		if watch(player):
			observed += 1
		player.stop()
		player.stream = null
	return observed


func _pending_labels() -> PackedStringArray:
	var labels := PackedStringArray()
	for id: int in _watched:
		var observation := _watched[id]
		if observation["ref"].get_ref() != null:
			labels.append("%s (%d)" % [observation["name"], id])
	return labels


func wait_for_all(tree: SceneTree) -> bool:
	var deadline := Time.get_ticks_msec() + DEADLINE_MS
	var pending := _pending_labels()
	while not pending.is_empty() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
		pending = _pending_labels()
	if not pending.is_empty():
		push_error("Fixture audio playback did not retire: " + ", ".join(pending))
		return false
	_watched.clear()
	return true
