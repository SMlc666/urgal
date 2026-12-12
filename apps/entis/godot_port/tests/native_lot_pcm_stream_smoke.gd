# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const SRC := "7f39c37365578cfbb37db8e111367fcfcd02e8ae7f3ffec85a27c95f2945766d"
const PCM := "adfa27e0ff96ba90faf1dc9b600dd29cb4a7cc3ae3d543a2785265fd0be8bb56"
const FRAMES := 11200

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, reason: String) -> bool:
	if not ok:
		printerr(reason)
		quit(1)
	return ok

func _wait_on(object: Object, method: StringName, ticket: int, pending: Variant) -> Dictionary:
	var limit := Time.get_ticks_usec() + 5_000_000
	while ticket > 0 and Time.get_ticks_usec() < limit:
		var value: Dictionary = object.call(method, ticket)
		if value.get("status") != pending:
			return value
		await create_timer(0.001).timeout
	return {}

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() in [1, 2] and ClassDB.class_exists("YzkCodec"), "Pass the exact original SDK LOT clip."):
		return
	var file: String = args[0]
	if not _check(FileAccess.get_sha256(file) == SRC, "Wrong original fixture."):
		return
	var meter: Object = ClassDB.instantiate("YzkCodec")
	var baseline: Dictionary = meter.get_process_media_budget()
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var source := FileAccess.get_file_as_bytes(file)
	var old: Dictionary = codec.decode_mei(source)
	if not _check(not old.get("ok", false) and "prepared native PCM" in str(old.get("error", "")), "Direct legacy LOT audio must fail explicitly."):
		return
	source = PackedByteArray()
	codec = ClassDB.instantiate("YzkCodec")
	var ticket: int
	if args.size() == 2:
		var suffix := str(Time.get_ticks_usec())
		var virtual_path := "res://temporary_codec_test_" + suffix + ".mei"
		var pack_path := "user://temporary_codec_test_" + suffix + ".pck"
		if not _check(DirAccess.copy_absolute(args[1], ProjectSettings.globalize_path(virtual_path)) == OK
				and FileAccess.get_sha256(virtual_path) != SRC, "Stage an independent valid loose control in an isolated project."):
			return
		var pack := PCKPacker.new()
		if not _check(pack.pck_start(ProjectSettings.globalize_path(pack_path)) == OK
				and pack.add_file(virtual_path, file) == OK and pack.flush() == OK
				and ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(pack_path), true)
				and FileAccess.get_sha256(virtual_path) == SRC, "Packed FileAccess wins over a valid loose file."):
			return
		source = FileAccess.get_file_as_bytes(virtual_path)
		var a: Object = ClassDB.instantiate("YzkCodec")
		var b: Object = ClassDB.instantiate("YzkCodec")
		var a_id: int = a.queue_mei_open(file, false)
		var b_id: int = b.queue_mei_open(file, false)
		var before_busy: Dictionary = meter.get_process_media_budget()
		if not _check(a_id > 0 and b_id > 0 and codec.queue_mei_open_bytes(source) == 0
				and meter.get_process_media_budget()["source_bytes"] == before_busy["source_bytes"], "Packed admission refuses without retaining an extra input."):
			return
		a.cancel_mei_background(true)
		b.cancel_mei_background(true)
		a = null
		b = null
		ticket = codec.queue_mei_open_bytes(source)
		source = PackedByteArray() # Native owns the COW hold through retirement.
		if not _check(ticket > 0, "Packed source begins a bounded background open."):
			return
	else:
		if not _check(codec.queue_mei_open(file, true) < 0, "Native playback must reject an aggregate request."):
			return
		ticket = codec.queue_mei_open(file)
	var opened := await _wait_on(codec, &"poll_mei_open", ticket, 2)
	var decoded: Dictionary = opened.get("decoded", {})
	if not _check(opened.get("status") == 1 and decoded.get("video_profile") == "lot"
			and decoded.get("has_audio") and decoded.get("supports_streaming_pcm")
			and decoded.get("audio_data", PackedByteArray()).is_empty(), "LOT player preparation never materializes a whole track."):
		return
	if not _check(not codec.has_method("queue_aggregate_prepared_pcm") and not codec.has_method("aggregate_prepared_pcm"),
			"Native aggregate routes must not emit whole LOT audio."):
		return
	var prepared: Dictionary = codec.create_prepared_pcm_reader()
	if not _check(prepared.get("ok", false), "Open a native reader on the shared encoded source."):
		return
	var reader: Object = prepared["reader"]
	var ready := await _wait_on(reader, &"poll", prepared["request"], "pending")
	if not _check(ready.get("status") == "opened" and ready.get("frames") == FRAMES
			and ready.get("sample_rate") == 32000 and ready.get("channels") == 1, "Native LOT audio metadata."):
		return
	decoded.clear()
	opened.clear()
	prepared.clear()
	codec = null
	if not _check(meter.get_process_media_budget()["source_bytes"] > baseline["source_bytes"],
			"Reader still owns the encoded source after removing the picture owner."):
		return
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var pos := 0
	var first_seek := 0
	while true:
		var packet := await _wait_on(reader, &"poll", reader.queue_read(1, first_seek, false, 257), "pending")
		if not _check(not packet.is_empty() and packet.get("epoch") == 1, "Authoritative current native epoch."):
			return
		if packet["status"] == "seek_progress":
			continue
		first_seek = -1
		if not _check(packet.get("first_frame") == pos, "No skipped or repeated PCM."):
			return
		if packet["status"] == "end":
			break
		if packet["status"] == "progress":
			continue
		var pcm: PackedByteArray = packet.get("pcm", PackedByteArray())
		if not _check(packet["status"] == "samples" and not pcm.is_empty()
				and pcm.size() % 2 == 0 and pcm.size() <= 514 and pos + (pcm.size() >> 1) <= FRAMES, "Bounded mono packet."):
			return
		hash.update(pcm)
		pos += pcm.size() >> 1
	if not _check(pos == FRAMES and hash.finish().hex_encode() == PCM, "Exact complete SDK PCM and EOF."):
		return
	var epoch := 1
	for target in [1599, 1600, 4799, 4800, 7999, 8000, 9600, 11199]:
		epoch += 1
		var seek := await _wait_on(reader, &"poll", reader.queue_read(epoch, target, false, 1), "pending")
		var sample: PackedByteArray = seek.get("pcm", PackedByteArray())
		if not _check(seek.get("status") == "samples" and seek.get("first_frame") == target
				and sample.size() == 2 and sample.decode_s16(0) == (target * 197) % 16384 - 8192, "Exact strict SDK seek at %d." % target):
			return
	reader = null
	var retirement_deadline := Time.get_ticks_usec() + 2_000_000
	while meter.get_process_media_budget()["reserved_bytes"] != baseline["reserved_bytes"] and Time.get_ticks_usec() < retirement_deadline:
		await process_frame
	print(JSON.stringify({"before": baseline, "after": meter.get_process_media_budget(), "hash": FileAccess.get_sha256(file)}))
	if not _check(meter.get_process_media_budget()["reserved_bytes"] == baseline["reserved_bytes"]
			and FileAccess.get_sha256(file) == SRC, "All reservations retired and source untouched."):
		return
	print("PASS 11,200 streamed LOT samples, 8 exact seeks, and no whole-track route")
	quit()
