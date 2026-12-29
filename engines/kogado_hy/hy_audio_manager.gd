class_name HyAudioManager
extends Node

## Kogado Hy Audio Subsystem (BGM, SE, Voice, Env, Rain + 8-voice Keysound Pool).
## Decodes OKI MSM6258 (ADP1), Linear PCM RIFF WAVE (0x0001), and Microsoft ADPCM
## RIFF WAVE (0x0002) directly into Godot AudioStreamWAV.
## Title-specific SE/Voice archive naming is delegated to HyTitleProfile.

# Source coordinates are DirectSound coordinates, not a Godot listener transform.
# Zero requests an ordinary buffer. Keep the raw pair too: SR.exe 417C7C,
# 41827C and 4186C0 compare it before clamping when considering buffer reuse.
class SourcePlacement:
	var raw: Vector2i
	var native_position: Vector3
	var spatial: bool
	var rear: bool

	func _init(pair: Vector2i = Vector2i.ZERO) -> void:
		raw = pair
		spatial = pair != Vector2i.ZERO
		rear = pair.y > 0
		native_position = Vector3(_axis(pair.x), 0, _axis(pair.y))

	static func _axis(n: int) -> float:
		# 417248: only nonzero magnitudes below 12 move outward.
		return float(signi(n) * maxi(12, absi(n))) * 0.01


signal placement_changed
# Playback submission, not a decode request, waveform or mixer/output receipt.
# Source is local to the engine; the owned profile projects a bounded ID.
signal playback_submitted(channel: String, source: String)
# Role-only normal Play submission. Never publishes a voice/SE ID or path.
signal role_playback_submitted(channel: String)

var voice_placement := SourcePlacement.new()
var se_placement := SourcePlacement.new()
var env_placement := SourcePlacement.new()

const MS_ADPCM_COEF1: PackedInt32Array = [256, 512, 0, 192, 240, 460, 392]
const MS_ADPCM_COEF2: PackedInt32Array = [0, -256, 0, 64, 0, -208, -232]
const MS_ADPCM_ADAPT_TABLE: PackedInt32Array = [
	230, 230, 230, 230, 307, 409, 512, 614,
	768, 614, 512, 409, 307, 230, 230, 230,
]

var codec: Object = null
var vfs: UrgalVFS = null
var profile: HyTitleProfile = null

var bgm_player: AudioStreamPlayer = null
var voice_player: AudioStreamPlayer = null
var se_player: AudioStreamPlayer = null
var ui_se_player: AudioStreamPlayer = null
var _ui_se_cache: Dictionary = {}
const MAX_UI_SE_CACHE := 12
var env_player: AudioStreamPlayer = null
var _env_gain := 100
var _env_target := 100
var _env_ticks := 0.0
var _env_stopping := false
var rain_player: AudioStreamPlayer = null
var rain_id := -1
var _rain_gain := 100
var _rain_target := 100
var _rain_ticks := 0.0
var _rain_stopping := false
# Enough for all ten original pairs, including their compressed source bytes.
const MAX_RAIN_CACHE_BYTES := 12 * 1024 * 1024
var _rain_cache := {}
var _rain_cache_bytes := 0
var video_player: AudioStreamPlayer = null
const PcmSink = preload("res://addons/urgal_core/audio/urgal_pcm_generator_sink.gd")
var _video_sink := PcmSink.new()
var _video_lease := 0
var keysound_pool: Array[AudioStreamPlayer] = []
var _pool_cursor: int = 0
var _keysound_ids := PackedStringArray() # Canonical names, indexed by player slot.
var _keysound_cache: Dictionary = {} # keysound_name_lower -> AudioStreamWAV

var last_bgm_path: String = ""
var last_se_id: int = -1
var last_env_id: int = -1
var last_voice_id: int = -1

const MAX_STREAM_CACHE := 8
var _stream_cache: Dictionary = {} # key -> AudioStreamWAV
var _stream_cache_order: Array[String] = []
var _bgm_jobs: HyAudioJobQueue
var _stream_cache_bytes := 0
const MAX_AUDIO_PCM_BYTES := 128 * 1024 * 1024
const MAX_AUDIO_FILE_BYTES := MAX_AUDIO_PCM_BYTES + 1024 * 1024
const MAX_WAVE_CHUNKS := 65536
const MAX_AUDIO_RATE := 384000
const MAX_MS_ADPCM_DELTA := 12009599006321322 # INT64_MAX / max adaptation factor (768).
var _async_generation: int = 0
var _vm_bgm := false # Native gain/ramp slot, shared by script and authored title loop.
var _title_bgm_path := ""
var _title_bgm_generation := -1
var _bgm_master := 100
var _bgm_gain := 100
var _bgm_target := 100
var _bgm_ticks := 0.0
var _ordinary_bgm_linear := 1.0
var _fading_bgm: AudioStreamPlayer
var _fading_gain := 0


func _ensure_players() -> void:
	if bgm_player != null:
		return
	bgm_player = AudioStreamPlayer.new()
	bgm_player.name = "BGMPlayer"
	add_child(bgm_player)
	_fading_bgm = AudioStreamPlayer.new()
	_fading_bgm.name = "BGMPlayerB"
	add_child(_fading_bgm)

	voice_player = AudioStreamPlayer.new()
	voice_player.name = "VoicePlayer"
	add_child(voice_player)

	se_player = AudioStreamPlayer.new()
	se_player.name = "SEPlayer"
	add_child(se_player)

	# SR 00419280 owns one named system SE slot, independent of VM SE.
	ui_se_player = AudioStreamPlayer.new()
	ui_se_player.name = "SystemSEPlayer"
	add_child(ui_se_player)

	env_player = AudioStreamPlayer.new()
	env_player.name = "EnvPlayer"
	add_child(env_player)

	rain_player = AudioStreamPlayer.new()
	rain_player.name = "RainPlayer"
	add_child(rain_player)

	video_player = AudioStreamPlayer.new()
	video_player.name = "VideoAudioPlayer"
	add_child(video_player)

	for i in range(8):
		var kp := AudioStreamPlayer.new()
		kp.name = "KeysoundVoice_%d" % i
		add_child(kp)
		keysound_pool.append(kp)
		_keysound_ids.append("")


func _ready() -> void:
	_ensure_players()


func _exit_tree() -> void:
	_cancel_bgm_decode()
	if is_instance_valid(_bgm_jobs):
		_bgm_jobs.release()
	_bgm_jobs = null


func _cancel_bgm_decode() -> void:
	_async_generation += 1
	if is_instance_valid(_bgm_jobs):
		_bgm_jobs.cancel()


func _cache_put(key: String, wav: AudioStreamWAV) -> void:
	if wav == null:
		return
	var size := wav.data.size()
	if size > MAX_AUDIO_PCM_BYTES:
		return
	if _stream_cache.has(key):
		var previous: AudioStreamWAV = _stream_cache[key]
		_stream_cache_bytes -= previous.data.size()
		_stream_cache_order.erase(key)
	while not _stream_cache_order.is_empty() and (_stream_cache_order.size() >= MAX_STREAM_CACHE \
			or _stream_cache_bytes > MAX_AUDIO_PCM_BYTES - size):
		var oldest: String = _stream_cache_order.pop_front()
		var evicted: AudioStreamWAV = _stream_cache[oldest]
		_stream_cache_bytes -= evicted.data.size()
		_stream_cache.erase(oldest)
	_stream_cache[key] = wav
	_stream_cache_bytes += size
	_stream_cache_order.append(key)


# A read-only current-slot playback witness, not stream identity, PCM or
# the audibility of the outgoing fade slot. A pending publishable decode,
# detached player, paused or internally unsettled playback stays unknown.
func current_bgm_presence() -> Variant:
	if not is_inside_tree() or is_queued_for_deletion() or not is_instance_valid(bgm_player) \
			or bgm_player == _fading_bgm or bgm_player.get_parent() != self \
			or not bgm_player.is_inside_tree() or bgm_player.is_queued_for_deletion() \
			or bgm_player.stream_paused \
			or (is_instance_valid(_bgm_jobs) and _bgm_jobs.has_publishable_job()):
		return null
	var playing := bgm_player.playing
	var playback := bgm_player.has_stream_playback()
	if playing and playback and bgm_player.stream != null:
		return true
	if not playing and not playback:
		return false
	return null


func get_bgm_duration_sec() -> float:
	if bgm_player == null or bgm_player.stream == null:
		return 0.0
	var wav := bgm_player.stream as AudioStreamWAV
	if wav == null or wav.mix_rate <= 0:
		return 0.0
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var ch := 2 if wav.stereo else 1
	return float(wav.data.size()) / float(wav.mix_rate * ch * bytes_per_sample)


func configure(p_codec: Object, p_vfs: UrgalVFS, p_profile: HyTitleProfile = null) -> void:
	if ui_se_player != null:
		ui_se_player.stop()
		ui_se_player.stream = null
	_ui_se_cache.clear()
	stop_rain()
	if rain_player != null:
		rain_player.stream = null
	_rain_cache.clear()
	_rain_cache_bytes = 0
	_cancel_bgm_decode()
	_stream_cache.clear()
	_stream_cache_order.clear()
	_stream_cache_bytes = 0
	codec = p_codec
	vfs = p_vfs
	profile = p_profile


func decode_audio_bytes(raw: PackedByteArray, loop: bool = false) -> AudioStreamWAV:
	if raw.size() < 16 or raw.size() > MAX_AUDIO_FILE_BYTES:
		return null
	var magic := raw.slice(0, 4).get_string_from_ascii()
	if magic == "ADP1":
		return decode_adp1_to_wav(raw, loop)
	elif magic == "RIFF":
		return decode_riff_wav(raw, loop)
	return null


func decode_adp1_to_wav(adp_bytes: PackedByteArray, loop: bool = false) -> AudioStreamWAV:
	if codec == null or adp_bytes.size() < 16 or adp_bytes.size() - 16 > (MAX_AUDIO_PCM_BYTES >> 2):
		return null
	if adp_bytes.slice(0, 4).get_string_from_ascii() != "ADP1":
		return null
	var sample_rate := adp_bytes.decode_u32(8)
	var channels := adp_bytes.decode_u32(12)
	if not _valid_audio_format(sample_rate, channels):
		return null
	var pcm: PackedByteArray = codec.call("decode_adp1_pcm", adp_bytes)
	if pcm.size() > MAX_AUDIO_PCM_BYTES or pcm.size() % (channels * 2) != 0:
		return null
	var wav := UrgalMediaDecoder.decode_pcm_to_wav(pcm, sample_rate, channels)
	if wav != null and loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_end = int(pcm.size() / maxi(1, channels * 2))
	return wav


static func _valid_audio_format(sample_rate: int, channels: int) -> bool:
	return sample_rate > 0 and sample_rate <= MAX_AUDIO_RATE and channels in [1, 2]


static func read_audio_file(path: String, max_bytes: int = -1) -> PackedByteArray:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var length := f.get_length()
	var read_len := length if max_bytes <= 0 else mini(length, max_bytes)
	if read_len < 16 or read_len > MAX_AUDIO_FILE_BYTES:
		f.close()
		return PackedByteArray()
	var raw := f.get_buffer(read_len)
	f.close()
	return raw if raw.size() == read_len else PackedByteArray()


func decode_riff_wav(raw: PackedByteArray, loop: bool = false) -> AudioStreamWAV:
	if raw.size() < 44 or raw.size() > MAX_AUDIO_FILE_BYTES or raw.decode_u32(0) != 0x46464952 \
			or raw.decode_u32(8) != 0x45564157: # RIFF / WAVE
		return null
	var container_end := raw.decode_u32(4) + 8
	if container_end < 44 or container_end > raw.size():
		return null
	var pos := 12
	var fmt_tag := 0
	var channels := 0
	var sample_rate := 0
	var block_align := 0
	var bits := 0
	var coef1 := MS_ADPCM_COEF1
	var coef2 := MS_ADPCM_COEF2
	var fmt_found := false
	var data_offset := -1
	var data_size := 0
	var chunks := 0

	while pos <= container_end - 8:
		if chunks >= MAX_WAVE_CHUNKS:
			return null
		chunks += 1
		var cid := raw.decode_u32(pos)
		var csize := raw.decode_u32(pos + 4)
		pos += 8
		if csize > container_end - pos:
			return null
		if cid == 0x20746d66: # fmt
			if fmt_found or csize < 16:
				return null
			fmt_found = true
			fmt_tag = raw.decode_u16(pos)
			channels = raw.decode_u16(pos + 2)
			sample_rate = raw.decode_u32(pos + 4)
			block_align = raw.decode_u16(pos + 12)
			bits = raw.decode_u16(pos + 14)
			if fmt_tag == 2 and csize >= 22:
				var num_coef := raw.decode_u16(pos + 20)
				if num_coef > 256 or num_coef > ((csize - 22) >> 2):
					return null
				if num_coef > 0:
					coef1 = PackedInt32Array()
					coef2 = PackedInt32Array()
					for ci in num_coef:
						coef1.append(raw.decode_s16(pos + 22 + ci * 4))
						coef2.append(raw.decode_s16(pos + 24 + ci * 4))
		elif cid == 0x61746164: # data
			if data_offset >= 0:
				return null
			data_offset = pos
			data_size = csize
		if fmt_found and data_offset >= 0:
			break
		pos += csize + (csize & 1)

	if not fmt_found or data_offset < 0 or data_size == 0 or not _valid_audio_format(sample_rate, channels):
		return null
	var out_bits := bits
	if fmt_tag == 1:
		if bits not in [8, 16] or block_align != channels * (bits >> 3) \
				or data_size > MAX_AUDIO_PCM_BYTES or data_size % block_align != 0:
			return null
	elif fmt_tag == 2:
		var expected := _ms_pcm_bytes(data_size, block_align, channels)
		if bits != 4 or expected == 0 or expected > MAX_AUDIO_PCM_BYTES:
			return null
		out_bits = 16
	else:
		return null

	var pcm := raw.slice(data_offset, data_offset + data_size)
	if fmt_tag == 2:
		pcm = _decode_ms_adpcm_mono(pcm, block_align, coef1, coef2) if channels == 1 \
			else _decode_ms_adpcm_stereo(pcm, block_align, coef1, coef2)
	if pcm.is_empty():
		return null
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS if out_bits == 16 else AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = sample_rate
	wav.stereo = channels == 2
	wav.data = pcm
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		@warning_ignore("integer_division")
		wav.loop_end = pcm.size() / (channels * (out_bits >> 3))
	return wav


static func _ms_pcm_bytes(data_size: int, block_align: int, channels: int) -> int:
	if channels not in [1, 2]:
		return 0
	var header := channels * 7
	if block_align < header or block_align > 65535 or data_size < header or data_size > (MAX_AUDIO_PCM_BYTES >> 2):
		return 0
	@warning_ignore("integer_division")
	var complete := data_size / block_align
	var tail := data_size % block_align
	# A block delivers two seeds per channel, then two samples per byte.
	return complete * (channels * 4 + (block_align - header) * 4) \
		+ (channels * 4 + (tail - header) * 4 if tail >= header else 0)


func _native_ms_adpcm(data: PackedByteArray, block_align: int, channels: int, coef1: PackedInt32Array, coef2: PackedInt32Array) -> PackedByteArray:
	# Keep custom predictors and older extensions on the compatibility path.
	if codec == null or coef1 != MS_ADPCM_COEF1 or coef2 != MS_ADPCM_COEF2:
		return PackedByteArray()
	if codec.has_method("decode_ms_adpcm"):
		return codec.call("decode_ms_adpcm", data, block_align, channels)
	if channels == 1 and codec.has_method("decode_ms_adpcm_mono"):
		return codec.call("decode_ms_adpcm_mono", data, block_align)
	return PackedByteArray()


func _decode_ms_adpcm_mono(data: PackedByteArray, block_align: int, coef1: PackedInt32Array, coef2: PackedInt32Array) -> PackedByteArray:
	var size := _ms_pcm_bytes(data.size(), block_align, 1)
	if size == 0 or size > MAX_AUDIO_PCM_BYTES or coef1.is_empty() or coef1.size() != coef2.size():
		return PackedByteArray()
	var native := _native_ms_adpcm(data, block_align, 1, coef1, coef2)
	if not native.is_empty():
		return native if native.size() == size else PackedByteArray()
	# If the extension declines, use the bounded compatibility decoder.
	@warning_ignore("integer_division")
	var num_blocks := (data.size() + block_align - 1) / block_align
	var out := PackedByteArray()
	if out.resize(size) != OK:
		return PackedByteArray()
	var out_pos := 0

	for b in range(num_blocks):
		var bstart := b * block_align
		var bend := mini(data.size(), bstart + block_align)
		if bend - bstart < 7:
			break
		var pred_idx := clampi(data[bstart], 0, coef1.size() - 1)
		var c1 := coef1[pred_idx]
		var c2 := coef2[pred_idx]
		var delta := data.decode_s16(bstart + 1)
		var samp1 := data.decode_s16(bstart + 3)
		var samp2 := data.decode_s16(bstart + 5)

		out.encode_s16(out_pos, samp2)
		out_pos += 2
		out.encode_s16(out_pos, samp1)
		out_pos += 2

		for p in range(bstart + 7, bend):
			var byte_val := data[p]
			for shift: int in [4, 0]:
				var nib := (byte_val >> shift) & 0x0F
				var signed_nib := nib - 16 if nib >= 8 else nib
				if delta > MAX_MS_ADPCM_DELTA:
					return PackedByteArray()
				var pred := ((samp1 * c1 + samp2 * c2) >> 8) + signed_nib * delta
				pred = clampi(pred, -32768, 32767)
				samp2 = samp1
				samp1 = pred
				delta = maxi(16, (MS_ADPCM_ADAPT_TABLE[nib] * delta) >> 8)
				if out_pos + 2 <= out.size():
					out.encode_s16(out_pos, samp1)
					out_pos += 2

	if out_pos < out.size():
		out.resize(out_pos)
	return out


func _decode_ms_adpcm_stereo(data: PackedByteArray, block_align: int, coef1: PackedInt32Array, coef2: PackedInt32Array) -> PackedByteArray:
	var size := _ms_pcm_bytes(data.size(), block_align, 2)
	if size == 0 or size > MAX_AUDIO_PCM_BYTES or coef1.is_empty() or coef1.size() != coef2.size():
		return PackedByteArray()
	var native := _native_ms_adpcm(data, block_align, 2, coef1, coef2)
	if not native.is_empty():
		return native if native.size() == size else PackedByteArray()
	@warning_ignore("integer_division")
	var num_blocks := (data.size() + block_align - 1) / block_align
	var out := PackedByteArray()
	if out.resize(size) != OK:
		return PackedByteArray()
	var out_pos := 0

	for b in range(num_blocks):
		var bstart := b * block_align
		var bend := mini(data.size(), bstart + block_align)
		if bend - bstart < 14:
			break
		var p0 := clampi(data[bstart], 0, coef1.size() - 1)
		var p1 := clampi(data[bstart + 1], 0, coef1.size() - 1)
		var d0 := data.decode_s16(bstart + 2)
		var d1 := data.decode_s16(bstart + 4)
		var s10 := data.decode_s16(bstart + 6)
		var s11 := data.decode_s16(bstart + 8)
		var s20 := data.decode_s16(bstart + 10)
		var s21 := data.decode_s16(bstart + 12)

		out.encode_s16(out_pos, s20); out_pos += 2
		out.encode_s16(out_pos, s21); out_pos += 2
		out.encode_s16(out_pos, s10); out_pos += 2
		out.encode_s16(out_pos, s11); out_pos += 2

		for p in range(bstart + 14, bend):
			if maxi(d0, d1) > MAX_MS_ADPCM_DELTA:
				return PackedByteArray()
			var bv := data[p]
			var n0 := (bv >> 4) & 0x0F
			var sn0 := n0 - 16 if n0 >= 8 else n0
			var pr0 := clampi(((s10 * coef1[p0] + s20 * coef2[p0]) >> 8) + sn0 * d0, -32768, 32767)
			s20 = s10; s10 = pr0
			d0 = maxi(16, (MS_ADPCM_ADAPT_TABLE[n0] * d0) >> 8)

			var n1 := bv & 0x0F
			var sn1 := n1 - 16 if n1 >= 8 else n1
			var pr1 := clampi(((s11 * coef1[p1] + s21 * coef2[p1]) >> 8) + sn1 * d1, -32768, 32767)
			s21 = s11; s11 = pr1
			d1 = maxi(16, (MS_ADPCM_ADAPT_TABLE[n1] * d1) >> 8)

			if out_pos + 4 <= out.size():
				out.encode_s16(out_pos, s10); out_pos += 2
				out.encode_s16(out_pos, s11); out_pos += 2

	if out_pos < out.size():
		out.resize(out_pos)
	return out


func set_bgm_gain(master: int, pct: int) -> void:
	# 4173A4 updates only the target. Non-script playback retains its linear mix.
	_bgm_master = clampi(master, 0, 100)
	_bgm_target = clampi(int(master * pct / 100), 0, 100)
	_ordinary_bgm_linear = clampf(float(master * pct) / 10000.0, 0.0, 1.0)
	if not _vm_bgm and bgm_player != null:
		bgm_player.volume_linear = _ordinary_bgm_linear


func owns_title_bgm() -> bool:
	return not _title_bgm_path.is_empty() and _title_bgm_generation == _async_generation


func play_title_bgm(path: String) -> void:
	if path.is_empty() or (owns_title_bgm() and path == _title_bgm_path):
		return
	stop_title_bgm(true)
	if not FileAccess.file_exists(path):
		return
	_title_bgm_path = path
	# Both cache hit and worker requests advance the same generation once.
	# Mark ownership before calling because cache hits complete synchronously.
	_title_bgm_generation = _async_generation + 1
	if not play_bgm_file_async(path, true, _title_bgm_ready, true):
		_title_bgm_path = ""


func _title_bgm_ready(wav: AudioStreamWAV) -> void:
	if wav == null:
		_title_bgm_path = ""


func stop_title_bgm(fade: bool) -> void:
	if not owns_title_bgm():
		return
	_title_bgm_path = ""
	_title_bgm_generation = -1
	stop_vm_bgm(fade)


func retire_bgm_for_title() -> void:
	if owns_title_bgm():
		return # Album / song list retain the current stream and decode generation.
	if _vm_bgm:
		stop_vm_bgm(true) # A script loop is the outgoing native slot.
	elif _fading_gain == 0 or bgm_player.playing:
		stop_bgm() # Ordinary media/transport or a pending non-title request.
	else:
		_cancel_bgm_decode() # Invalidate pending transport, leave the visual-transition tail.

func _native_bgm_target() -> int:
	return _bgm_master if owns_title_bgm() else _bgm_target


func _begin_bgm_gain(vm_owned: bool) -> void:
	if not vm_owned:
		_release_fading_bgm()
	if _fading_gain == 0:
		_bgm_ticks = 0.0
	if vm_owned:
		_bgm_gain = _native_bgm_target() # 417670: new streams start at target, no fade-in.
		bgm_player.volume_db = _native_gain_db(_bgm_gain)
	else:
		# A performance may have overridden the same physical player.
		bgm_player.volume_linear = _ordinary_bgm_linear
	_vm_bgm = vm_owned


static func _native_gain_db(gain: int) -> float:
	# 40E4B8: hundredths of a decibel, not a linear percentage.
	return -100.0 if gain <= 0 else (gain - 100) * 0.4


func _release_fading_bgm() -> void:
	if _fading_gain > 0:
		_fading_bgm.stop()
		_fading_bgm.stream = null
		_fading_gain = 0


func stop_vm_bgm(fade: bool) -> void:
	# 41782C: an empty current slot leaves the outgoing channel alone.
	_cancel_bgm_decode()
	if not _vm_bgm:
		return
	_release_fading_bgm()
	if fade and _bgm_gain > 0 and bgm_player.playing:
		# Swap actual players, not streams: no restart or seek on the old loop.
		var spare := _fading_bgm
		_fading_bgm = bgm_player
		bgm_player = spare
		_fading_gain = _bgm_gain
	else:
		bgm_player.stop()
		bgm_player.stream = null
	_vm_bgm = false
	bgm_player.volume_linear = _ordinary_bgm_linear


func play_vm_bgm(path: String, loop: bool, fade: bool) -> bool:
	# 417670: SR resolves track n to TrackNN.bgm. Repeating the same
	# track and loop flag leaves playback and any existing tail untouched.
	if _vm_bgm and not owns_title_bgm() and path == last_bgm_path and bgm_player.stream is AudioStreamWAV:
		if (bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD) == loop:
			return true
	stop_vm_bgm(fade)
	return play_bgm_file_async(path, loop, Callable(), true)


# BGM request admission is distinct (sync invalidation or an admitted worker
# generation); both install the same current playback and gain owner.
func _install_bgm(path: String, wav: AudioStreamWAV, vm_owned: bool) -> void:
	if wav == null or bgm_player == null:
		return
	last_bgm_path = path
	_begin_bgm_gain(vm_owned)
	_play_stream(bgm_player, wav)
	if playback_submitted.has_connections() and bgm_player.playing and bgm_player.stream == wav:
		playback_submitted.emit("bgm", path)


static func _play_stream(player: AudioStreamPlayer, wav: AudioStreamWAV) -> void:
	player.stream = wav
	if player.is_inside_tree():
		player.play()


func play_bgm_file(path: String, loop: bool = true, max_bytes: int = -1, vm_owned: bool = false) -> AudioStreamWAV:
	_ensure_players()
	if not FileAccess.file_exists(path):
		return null
	var cache_key := "%s|%d|%d" % [path, 1 if loop else 0, max_bytes]
	var wav: AudioStreamWAV = _stream_cache.get(cache_key, null)
	if wav == null:
		wav = decode_audio_bytes(read_audio_file(path, max_bytes), loop)
		if wav != null:
			_cache_put(cache_key, wav)
	if wav != null and bgm_player != null:
		_cancel_bgm_decode() # Invalidate a late completion on synchronous replacement.
		_install_bgm(path, wav, vm_owned)
	return wav


func play_bgm_file_async(path: String, loop: bool = true, on_ready: Callable = Callable(), vm_owned: bool = false) -> bool:
	_ensure_players()
	if not FileAccess.file_exists(path):
		return false
	var cache_key := "%s|%d|-1" % [path, 1 if loop else 0]
	# Asset-free headless tools have deterministic synchronous playback;
	# graphical desktop and Android queue unfinished decodes.
	if _stream_cache.has(cache_key) or not is_inside_tree() or DisplayServer.get_name() == "headless":
		var wav := play_bgm_file(path, loop, -1, vm_owned)
		if on_ready.is_valid():
			on_ready.call(wav)
		return wav != null
	_queue_bgm_file(path, loop, cache_key, on_ready, vm_owned)
	return true


func _queue_bgm_file(path: String, loop: bool, cache_key: String, on_ready: Callable, vm_owned: bool) -> void:
	_async_generation += 1
	if not is_instance_valid(_bgm_jobs):
		_bgm_jobs = HyAudioJobQueue.create(self)
	_bgm_jobs.submit(_decode_bgm_file.bind(path, loop, codec != null),
		_bgm_job_finished.bind(path, cache_key, _async_generation, on_ready, vm_owned))


static func _decode_bgm_file(path: String, loop: bool, native_codec: bool) -> AudioStreamWAV:
	var decoder := HyAudioManager.new()
	# The worker owns its codec and only detached audio resources. Never
	# invoke methods on the main player's codec instance from this worker.
	if native_codec and ClassDB.class_exists("UrgalHyCodec"):
		decoder.codec = ClassDB.instantiate("UrgalHyCodec")
	var wav := decoder.decode_audio_bytes(read_audio_file(path), loop)
	decoder.free()
	return wav


func _bgm_job_finished(result: Variant, path: String, cache_key: String, gen: int, on_ready: Callable, vm_owned: bool) -> void:
	_finish_async_bgm(path, cache_key, result as AudioStreamWAV, gen, on_ready, vm_owned)


func _finish_async_bgm(path: String, cache_key: String, wav: AudioStreamWAV, gen: int, on_ready: Callable, vm_owned: bool = false) -> void:
	if gen != _async_generation:
		return
	if wav != null:
		_cache_put(cache_key, wav)
	_install_bgm(path, wav, vm_owned)
	if gen == _async_generation and on_ready.is_valid():
		on_ready.call(wav)


func stop_bgm() -> void:
	# A queued completion must not resurrect a stopped track.
	_cancel_bgm_decode()
	if bgm_player != null:
		bgm_player.stop()
		_begin_bgm_gain(false)


func _resolve_se_candidates(se_id: int) -> PackedStringArray:
	if profile != null:
		return profile.resolve_se_vfs_paths(se_id)
	return PackedStringArray([
		"EvSE/%03d" % se_id,
		"EvSE/%04d" % se_id,
		"EvSE/srse%03d" % se_id,
		"EvSE/srse%04d" % se_id,
	])


# EvSE and ENV share the same ordered archive lookup. An empty or rejected
# first existing entry never falls through to a different sample.
func _decode_event_wave(id: int, loop: bool) -> AudioStreamWAV:
	if vfs == null or id <= 0:
		return null
	for path: String in _resolve_se_candidates(id):
		if vfs.exists(path):
			var raw := vfs.read_bytes(path)
			return null if raw.is_empty() else decode_audio_bytes(raw, loop)
	return null


func play_se_id(se_id: int, loop: bool = false, pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
	_ensure_players()
	var wav := _decode_event_wave(se_id, loop)
	if wav != null and se_player != null:
		last_se_id = se_id
		se_placement = SourcePlacement.new(pair)
		placement_changed.emit()
		_play_stream(se_player, wav)
		if role_playback_submitted.has_connections() and se_player.is_inside_tree() and se_player.playing and se_player.stream == wav:
			role_playback_submitted.emit("se")
	return wav


## 419280: one flat system sample at a time, master VolumeSE only.
## Not EvSE, not a spatial source, and not multiplied by the VM SE gain.
func play_ui_se(path: String, master: int) -> AudioStreamWAV:
	if path.is_empty() or vfs == null:
		return null
	var wav: AudioStreamWAV = _ui_se_cache.get(path)
	if wav == null:
		wav = decode_audio_bytes(vfs.read_bytes(path), false)
		if wav == null:
			return null
		if _ui_se_cache.size() >= MAX_UI_SE_CACHE:
			_ui_se_cache.erase(_ui_se_cache.keys()[0])
		_ui_se_cache[path] = wav
	_ensure_players()
	ui_se_player.stop()
	ui_se_player.stream = wav
	set_ui_se_gain(master)
	if ui_se_player.is_inside_tree():
		ui_se_player.play()
		if playback_submitted.has_connections() and ui_se_player.playing and ui_se_player.stream == wav:
			playback_submitted.emit("ui_se", path)
	return wav


func set_ui_se_gain(master: int) -> void:
	# 41813B..418157 updates the existing +41C system stream for VolumeSE.
	# No transport, decoded cache, VM SE/rear mix or BGM state is touched.
	if ui_se_player != null:
		ui_se_player.volume_db = _native_gain_db(clampi(master, 0, 100))


func stop_se() -> void:
	if se_player != null:
		se_player.stop()


func set_env_gain(master: int, pct: int) -> void:
	_env_target = clampi(int(master * pct / 100), 0, 100)
	if env_player != null and not env_player.playing:
		env_player.volume_db = _native_gain_db(_env_target)


func play_env_id(env_id: int, loop: bool = true, pair: Vector2i = Vector2i.ZERO, fade_in: bool = false) -> AudioStreamWAV:
	_ensure_players()
	# 4186C0 compares the file and both raw coordinates, not the clamped position.
	if loop and env_player.playing and env_id == last_env_id and pair == env_placement.raw:
		if env_player.stream is AudioStreamWAV and env_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD:
			_env_stopping = false
			return env_player.stream
	stop_env()
	var wav := _decode_event_wave(env_id, loop)
	if wav != null and env_player != null:
		last_env_id = env_id
		env_placement = SourcePlacement.new(pair)
		placement_changed.emit()
		_env_gain = 0 if fade_in else _env_target
		env_player.volume_db = _native_gain_db(_env_gain)
		_play_stream(env_player, wav)
	return wav


func stop_env(fade: bool = false) -> void:
	# 4189A4: only positive gain can defer release.
	if fade and _env_gain > 0 and env_player != null and env_player.playing:
		_env_stopping = true
		return
	_env_stopping = false
	_env_ticks = 0.0
	if env_player != null:
		env_player.stop()
		env_player.stream = null


func _tick_env(delta: float) -> void:
	if env_player == null or not env_player.playing:
		return
	# 41B866..41B96C: muting the target is distinct from stopping the buffer.
	_env_ticks += delta * 30.0
	var ticks := int(_env_ticks)
	_env_ticks -= ticks
	var target := 0 if _env_stopping else _env_target
	if ticks > 0 and target != _env_gain:
		_env_gain = int(move_toward(_env_gain, target, ticks * 2))
		if _env_stopping and _env_gain == 0:
			stop_env()
		else:
			env_player.volume_db = _native_gain_db(_env_gain)


func play_voice_id(voice_id: int, game_dir: String, script_id: int = 1, p_profile: HyTitleProfile = null, pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
	_ensure_players()
	if codec == null or voice_id <= 0 or game_dir.is_empty():
		return null
	var active_profile := p_profile if p_profile != null else profile
	if active_profile == null:
		push_warning("[HyAudioManager] No HyTitleProfile configured to resolve voice_id=%d" % voice_id)
		return null
	var pak_path := active_profile.resolve_voice_pak_path(game_dir, voice_id, script_id)
	if pak_path.is_empty() or not FileAccess.file_exists(pak_path):
		return null
	var pak_num := int(voice_id / 1000) if voice_id >= 1000 else maxi(1, script_id)
	var stem := "%06d" % voice_id if voice_id >= 1000 else "%03d%03d" % [pak_num, voice_id]
	var qualified := stem + ".wav"
	var raw := PackedByteArray()
	if codec.has_method("hypack_read_first_nonempty"):
		raw = codec.call("hypack_read_first_nonempty", pak_path, stem, qualified)
	else:
		# Older codec builds retain the ordered fallback. A nonempty entry
		# stays selected even if the audio decoder later refuses its format.
		for entry in [stem, qualified]:
			raw = codec.call("hypack_read_entry", pak_path, entry)
			if not raw.is_empty():
				break
	if raw.is_empty():
		return null
	var wav := decode_audio_bytes(raw, false)
	if wav != null and voice_player != null:
		last_voice_id = voice_id
		voice_placement = SourcePlacement.new(pair)
		placement_changed.emit()
		_play_stream(voice_player, wav)
		if role_playback_submitted.has_connections() and voice_player.is_inside_tree() and voice_player.playing and voice_player.stream == wav:
			role_playback_submitted.emit("voice")
	return wav


func stop_voice() -> void:
	if voice_player != null:
		voice_player.stop()


func set_rain_gain(master: int, pct: int) -> void:
	_rain_target = clampi(int(master * pct / 100), 0, 100)


func _apply_rain_gain() -> void:
	rain_player.volume_db = _native_gain_db(_rain_gain)


func _process(delta: float) -> void:
	_tick_env(delta)
	if _vm_bgm or _fading_gain > 0:
		# 41B72F..41B7C7: current channel moves by 2 points per tick.
		_bgm_ticks += delta * 30.0
		var elapsed := int(_bgm_ticks)
		_bgm_ticks -= elapsed
		var target := _native_bgm_target()
		if _vm_bgm and elapsed > 0 and _bgm_gain != target:
			_bgm_gain = int(move_toward(_bgm_gain, target, elapsed * 2))
			bgm_player.volume_db = _native_gain_db(_bgm_gain)
		# 41B7C7..41B85F: one independent outgoing channel, never a fade-in.
		if _fading_gain > 0:
			if not _fading_bgm.playing or _fading_gain <= elapsed * 2:
				_release_fading_bgm()
			else:
				_fading_gain -= elapsed * 2
				_fading_bgm.volume_db = _native_gain_db(_fading_gain)
	if rain_id < 0:
		return
	_rain_ticks += delta * 30.0
	var ticks := int(_rain_ticks)
	_rain_ticks -= ticks
	var target := 0 if _rain_stopping else _rain_target
	# 41BA54..41BB60 moves by two percentage points per engine tick.
	if ticks > 0 and _rain_gain != target:
		_rain_gain = int(move_toward(_rain_gain, target, ticks * 2))
		_apply_rain_gain()
	if _rain_stopping and _rain_gain == 0:
		stop_rain()


func stop_rain() -> void:
	if rain_player != null:
		rain_player.stop()
	rain_id = -1
	_rain_stopping = false
	_rain_ticks = 0.0


func play_rain_pair(id: int) -> void:
	if id < 0:
		_rain_stopping = true
		return
	if id == rain_id and rain_player != null and rain_player.playing:
		_rain_stopping = false
		return
	stop_rain()
	if profile == null or vfs == null or codec == null:
		return
	var paths := profile.resolve_rain_pair(id)
	if paths.size() != 2 or not vfs.exists(paths[0]) or not vfs.exists(paths[1]):
		return
	var wav := _cached_rain_pair(id, vfs.read_bytes(paths[0]), vfs.read_bytes(paths[1]))
	if wav == null:
		return
	_ensure_players()
	rain_id = id
	_rain_gain = _rain_target
	_apply_rain_gain()
	_play_stream(rain_player, wav)


func _cached_rain_pair(id: int, left: PackedByteArray, right: PackedByteArray) -> AudioStreamWAV:
	# A VFS layer may change in place. Compare the compressed pair, not just its name.
	var old: Dictionary = _rain_cache.get(id, {})
	if not old.is_empty():
		if old.left == left and old.right == right:
			return old.wav
		_rain_cache_bytes -= int(old.size_bytes)
		_rain_cache.erase(id)
	var wav := _rain_pair_stream(left, right)
	if wav == null:
		return null
	var size_bytes := left.size() + right.size() + wav.loop_end * 4
	if _rain_cache.size() < 10 and _rain_cache_bytes + size_bytes <= MAX_RAIN_CACHE_BYTES:
		_rain_cache[id] = {"left": left, "right": right, "wav": wav, "size_bytes": size_bytes}
		_rain_cache_bytes += size_bytes
	return wav


func _rain_pair_stream(left: PackedByteArray, right: PackedByteArray) -> AudioStreamWAV:
	# 418B70 requires two mono ADP1 sources. Keep them sample-aligned in
	# one stereo stream; this is not DirectSound 3D listener emulation.
	for raw in [left, right]:
		if raw.size() <= 16 or raw.slice(0, 4).get_string_from_ascii() != "ADP1" or raw.decode_u32(12) != 1:
			return null
		if raw.decode_u32(4) != (raw.size() - 16) * 2 or raw.decode_u32(8) != 44100:
			return null
	var frames := left.decode_u32(4)
	if left.size() != right.size() or frames > (MAX_AUDIO_PCM_BYTES >> 2):
		return null
	var l: PackedByteArray = codec.call("decode_adp1_pcm", left)
	var r: PackedByteArray = codec.call("decode_adp1_pcm", right)
	if l.size() != frames * 2 or r.size() != frames * 2:
		return null
	var pcm := PackedByteArray()
	if pcm.resize(frames * 4) != OK:
		return null
	for i in range(frames):
		pcm.encode_s16(i * 4, l.decode_s16(i * 2))
		pcm.encode_s16(i * 4 + 2, r.decode_s16(i * 2))
	var wav := UrgalMediaDecoder.decode_pcm_to_wav(pcm, 44100, 2)
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = frames
	return wav


func stop_all(keep_bgm: bool = false) -> void:
	# VM/media cleanup at screen handoffs must not truncate the UI cue that
	# submitted the handoff. configure() releases the separately owned slot.
	if not keep_bgm:
		stop_bgm()
	stop_se()
	stop_voice()
	stop_env()
	stop_rain()
	stop_video_audio_stream()


func preload_chart_keysounds(key_pak_path: String, notes: Array[Dictionary]) -> int:
	# Key.pak order is not chart order. Some songs reference over 200
	# distinct entries, others share a bank but use only a handful.
	var required := {}
	for note in notes:
		required[String(note.keysound).to_lower()] = true
	return preload_keysounds_from_pak(key_pak_path, required.size(), required)


func replace_keysound_bank(keys: Dictionary = {}) -> void:
	_keysound_cache = keys
	_keysound_ids.fill("")


func preload_keysounds_from_pak(key_pak_path: String, max_preload: int = 128, required: Dictionary = {}) -> int:
	replace_keysound_bank()
	if max_preload <= 0 or codec == null or not FileAccess.file_exists(key_pak_path):
		return 0
	var manifest: String = codec.call("hypack_list_tsv", key_pak_path)
	var count := 0
	for line in manifest.strip_edges().split("\n"):
		if line.is_empty():
			continue
		var entry_name := line.split("\t")[0]
		var id := entry_name.to_lower()
		if _keysound_cache.has(id) or (not required.is_empty() and not required.has(id)):
			continue
		var raw: PackedByteArray = codec.call("hypack_read_entry", key_pak_path, entry_name)
		var wav := decode_adp1_to_wav(raw, false)
		if wav != null:
			_keysound_cache[id] = wav
			count += 1
			if count >= max_preload:
				break
	return count


func get_keysound_stream(keysound_name: String) -> AudioStreamWAV:
	return _keysound_cache.get(keysound_name.to_lower(), null)


func trigger_keysound(keysound_name: String) -> bool:
	_ensure_players()
	var id := keysound_name.to_lower()
	var wav: AudioStreamWAV = _keysound_cache.get(id, null)
	if wav == null or keysound_pool.is_empty():
		return false
	# Restart the already-playing sample in its own voice instead of layering
	# another copy. A different sample still uses the existing pool rotation.
	for i in range(keysound_pool.size()):
		var active := keysound_pool[i]
		if _keysound_ids[i] == id and active.playing and active.stream == wav:
			active.stop()
			active.play()
			return true
	var slot := _pool_cursor % keysound_pool.size()
	_pool_cursor += 1
	var player := keysound_pool[slot]
	_keysound_ids[slot] = id
	_play_stream(player, wav)
	return true


func start_video_audio_stream(mix_rate: int = 44100, buffer_length: float = 0.25) -> void:
	_ensure_players()
	if video_player == null:
		return
	stop_video_audio_stream()
	_video_sink.reset()
	var gen := PcmSink.create_stream(maxi(8000, mix_rate), buffer_length)
	if gen == null:
		return
	video_player.stream = gen
	if video_player.is_inside_tree():
		video_player.play()
		if video_player.has_stream_playback():
			_video_lease = _video_sink.bind_fresh(video_player.get_stream_playback() as AudioStreamGeneratorPlayback)


func push_video_pcm_bytes(pcm_s16le: PackedByteArray) -> int:
	var total_frames := pcm_s16le.size() >> 2
	if total_frames <= 0 or not is_instance_valid(video_player) or not video_player.has_stream_playback():
		return 0
	var playback := video_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null:
		return 0
	if _video_sink.get_playback(_video_lease) != playback:
		if not video_player.playing:
			return 0
		_video_lease = _video_sink.bind_fresh(playback)
	# Already-owned paused playback still accepts bounded refills. Godot's
	# AudioStreamPlayer.playing becomes false while stream_paused is true.
	var to_push := mini(total_frames, _video_sink.available_frames(_video_lease))
	if to_push <= 0:
		return 0
	# Hy's caller advances by the returned prefix only. The shared ring
	# still commits a single complete prefix or none on backpressure.
	var frames := PcmSink.s16le_to_stereo_frames(pcm_s16le, 2, to_push)
	if frames.size() != to_push:
		return 0
	return maxi(0, _video_sink.push_frames(_video_lease, frames))


func stop_video_audio_stream() -> void:
	_video_sink.detach()
	_video_lease = 0
	if video_player != null:
		video_player.stop()
		video_player.stream = null
