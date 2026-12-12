class_name HyAudioManager
extends Node

## Kogado Hy Audio Subsystem (BGM, Voice, SE, and 8-voice Keysound Pool).
## Decodes OKI MSM6258 (ADP1) streams via native UrgalHyCodec into AudioStreamWAV.

var codec: Object = null
var vfs: UrgalVFS = null

var bgm_player: AudioStreamPlayer = null
var voice_player: AudioStreamPlayer = null
var se_player: AudioStreamPlayer = null
var keysound_pool: Array[AudioStreamPlayer] = []
var _pool_cursor: int = 0
var _keysound_cache: Dictionary = {} # keysound_name_lower -> AudioStreamWAV


func _ready() -> void:
	bgm_player = AudioStreamPlayer.new()
	bgm_player.name = "BGMPlayer"
	add_child(bgm_player)

	voice_player = AudioStreamPlayer.new()
	voice_player.name = "VoicePlayer"
	add_child(voice_player)

	se_player = AudioStreamPlayer.new()
	se_player.name = "SEPlayer"
	add_child(se_player)

	for i in range(8):
		var kp := AudioStreamPlayer.new()
		kp.name = "KeysoundVoice_%d" % i
		add_child(kp)
		keysound_pool.append(kp)


func configure(p_codec: Object, p_vfs: UrgalVFS) -> void:
	codec = p_codec
	vfs = p_vfs


func decode_adp1_to_wav(adp_bytes: PackedByteArray, loop: bool = false) -> AudioStreamWAV:
	if codec == null or adp_bytes.size() < 16:
		return null
	if adp_bytes.slice(0, 4).get_string_from_ascii() != "ADP1":
		return null
	var sample_rate := adp_bytes.decode_u32(8)
	var channels := adp_bytes.decode_u32(12)
	var pcm: PackedByteArray = codec.call("decode_adp1_pcm", adp_bytes)
	var wav := UrgalMediaDecoder.decode_pcm_to_wav(pcm, sample_rate, channels)
	if wav != null and loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_end = int(pcm.size() / maxi(1, channels * 2))
	return wav


func play_adp1_bgm(adp_bytes: PackedByteArray, loop: bool = true) -> AudioStreamWAV:
	var wav := decode_adp1_to_wav(adp_bytes, loop)
	if wav != null and bgm_player != null:
		bgm_player.stream = wav
		bgm_player.play()
	return wav


func stop_bgm() -> void:
	if bgm_player != null:
		bgm_player.stop()


func preload_keysounds_from_pak(key_pak_path: String, max_preload: int = 128) -> int:
	_keysound_cache.clear()
	if codec == null or not FileAccess.file_exists(key_pak_path):
		return 0
	var manifest: String = codec.call("hypack_list_tsv", key_pak_path)
	var count := 0
	for line in manifest.strip_edges().split("\n"):
		if line.is_empty():
			continue
		var entry_name := line.split("\t")[0]
		var raw: PackedByteArray = codec.call("hypack_read_entry", key_pak_path, entry_name)
		var wav := decode_adp1_to_wav(raw, false)
		if wav != null:
			_keysound_cache[entry_name.to_lower()] = wav
			count += 1
			if count >= max_preload:
				break
	return count


func get_keysound_stream(keysound_name: String) -> AudioStreamWAV:
	return _keysound_cache.get(keysound_name.to_lower(), null)


func trigger_keysound(keysound_name: String) -> bool:
	var wav: AudioStreamWAV = _keysound_cache.get(keysound_name.to_lower(), null)
	if wav == null or keysound_pool.is_empty():
		return false
	var player := keysound_pool[_pool_cursor % keysound_pool.size()]
	_pool_cursor += 1
	player.stream = wav
	player.play()
	return true
