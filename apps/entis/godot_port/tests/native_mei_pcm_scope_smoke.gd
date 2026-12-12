# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const START := 1840
const END := 1900
const ORIGINAL_MEI_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"

class Harness extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		_build_mei_player()
		set_process(false)
		host = CsxHostClass.new(game_dir)
		vm = CsxVMReader.new(host)
		host.movie_background_open_provider = _begin_background_movie_open
		host.movie_background_seek_provider = _begin_authored_movie_seek
		host.movie_background_transport_provider = _begin_authored_movie_transport
		host.movie_requested.connect(_on_movie_requested)
		host.movie_stop_requested.connect(_on_movie_stop_requested)
		host.movie_close_requested.connect(_on_movie_close_requested)

var last_tick := 0
var peak_tick := 0
var fail_reason := ""

func _initialize() -> void:
	_run.call_deferred()

func _tick(player: Harness, advancing: bool) -> void:
	var now := Time.get_ticks_usec()
	var delta := float(now - last_tick) / 1000000.0 if advancing and last_tick > 0 else 0.0
	last_tick = now
	player._run_runtime_frame(delta, now)
	peak_tick = maxi(peak_tick, Time.get_ticks_usec() - now)
	if player.mei_audio_player.stream is AudioStreamWAV or not player.mei_movie_decoded.get("audio_data", PackedByteArray()).is_empty():
		fail_reason = "streaming control materialized a full track or installed WAV"

func _member(vm: VM, owner: Host.HostSprite, name: String, args: Array) -> void:
	var method := name.to_utf16_buffer()
	var image := PackedByteArray([8, 2])
	image.resize(10)
	image.encode_s32(2, args.size() + 1)
	@warning_ignore("integer_division")
	image.encode_s32(6, method.size() / 2)
	image.append_array(method)
	image.append_array(PackedByteArray([9, 0]))
	vm.functions["Retire"] = image.size()
	image.append_array(PackedByteArray([9, 1]))
	vm.image = image
	vm.ip = 0
	vm.eval_stack = [owner]
	vm.eval_stack.append_array(args)
	vm.is_halted = false

func _pending(vm: VM) -> RefCounted:
	if vm._pending_movie_open != null:
		return vm._pending_movie_open
	if vm._pending_movie_seek != null:
		return vm._pending_movie_seek
	return vm._pending_movie_transport

func _command(player: Harness, owner: Host.HostSprite, name: String, args: Array, expected := 0) -> Dictionary:
	_member(player.vm, owner, name, args)
	var start := Time.get_ticks_usec()
	peak_tick = 0
	if not player.vm.step():
		return {}
	var dispatch := Time.get_ticks_usec() - start
	var ticket := _pending(player.vm)
	var pending_ip := player.vm.ip
	var held_picture := player.mei_movie_displayed_index
	if ticket == null or not player.vm.eval_stack.is_empty() or not player.vm.cooperative_yield_requested:
		return {}
	while not ticket.resolved and Time.get_ticks_usec() - start < 8_000_000:
		_tick(player, false)
		if not ticket.resolved and (not player.vm.step() or player.vm.ip != pending_ip or not player.vm.eval_stack.is_empty() or player.mei_movie_displayed_index != held_picture):
			return {}
		await process_frame
	if not ticket.resolved or not player.vm.step() or not player.vm.is_halted or player.vm.last_return_value != expected:
		return {}
	return {"dispatch_us": dispatch, "main_frame_peak_us": peak_tick, "async_completion_us": Time.get_ticks_usec() - start}

func _fail(player: Harness, reason: String) -> void:
	printerr(reason + ": " + fail_reason)
	player._shutdown_runtime_session()
	player.queue_free()
	quit(1)


# Uses the real shared media ledger and the ordinary renderer pre-readback
# admission, but no actual texture or array is allocated for this hold.
func _reserve_pressure(monitor: Object) -> Dictionary:
	var snapshot: Dictionary = monitor.call("get_process_media_budget")
	var free := int(snapshot.limit_bytes) - int(snapshot.reserved_bytes)
	const WIDTH := 2048
	const ROW_COST := WIDTH * 12
	const ROWS_PER_QUOTE := WIDTH * 32
	@warning_ignore("integer_division")
	var height := mini(8192, (free - ROW_COST - 65536) / ROWS_PER_QUOTE)
	if height < 3:
		return {}
	return monitor.call("begin_shading_levels", WIDTH, height)


func _retired_engine_owners_gone(stream: WeakRef, mixer: WeakRef, controller: WeakRef) -> bool:
	# Do not hold an object returned by get_ref() in the suspended loop
	# which is itself waiting for that object to disappear.
	return stream.get_ref() == null and mixer.get_ref() == null and controller.get_ref() == null


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.get_sha256(args[0]) != ORIGINAL_MEI_SHA:
		printerr("Pass the exact read-only original Opening MEI")
		quit(2)
		return
	var player := Harness.new()
	player.game_dir = args[0].get_base_dir()
	var monitor: Object = ClassDB.instantiate("YzkCodec")
	if monitor == null or not monitor.has_method("begin_shading_levels"):
		_fail(player, "canonical native codec and shared renderer lease required")
		return
	var baseline: Dictionary = monitor.call("get_process_media_budget")
	root.add_child(player)
	var owner := Host.HostSprite.new(19, player.host)
	var pre: Dictionary = await _command(player, owner, "OpenMovie", [args[0].get_file()])
	var play: Dictionary = await _command(player, owner, "PlayMovie", [player.MEI_PLAY_FLAG_LOOP | player.MEI_PLAY_FLAG_NO_SKIP_FRAME | player.MEI_PLAY_FLAG_NO_LOOP_FILTER])
	var range_witness: Dictionary = await _command(player, owner, "SetRewindingPortion", [START, END, 1])
	var initial_seek: Dictionary = await _command(player, owner, "SeekFrame", [START])
	if pre.is_empty() or play.is_empty() or range_witness.is_empty() or initial_seek.is_empty() or player.mei_movie_displayed_index != START or not player.mei_movie_no_skip_frame:
		_fail(player, "could not establish exact scoped real loop")
		return
	var original_audio := player._mei_stream_audio
	var original_sink = original_audio.sink
	var original_player_stream := player.mei_audio_player.stream
	var original_playback := player.mei_audio_player.get_stream_playback()
	var original_generation: int = original_sink.generation
	var deadline := Time.get_ticks_usec() + 8_000_000
	var observed_pre_upload := false
	while Time.get_ticks_usec() < deadline:
		_tick(player, true)
		var pending = player._mei_pcm_loop_splice
		if pending != null and pending.next_audio != null and not pending.uploaded:
			observed_pre_upload = true
			break
		await process_frame
	if not observed_pre_upload:
		_fail(player, "did not observe a valid physically unqueued successor to supersede")
		return

	var before_scope := player.host.current_command_scope()
	var held_picture := player.mei_movie_displayed_index
	var held_transport: int = original_sink.transport_consumed
	player.runtime_kernel.reset_interaction(player.host, "witness:replace-unpublished-loop")
	player._advance_mei_pcm_loop_splice()
	if player.host.current_command_scope() == before_scope or player._mei_pcm_loop_splice != null or player._mei_stream_audio != original_audio 			or original_sink.generation != original_generation or original_sink.transport_consumed != held_transport 			or player.mei_movie_displayed_index != held_picture or player.mei_audio_player.stream != original_player_stream:
		_fail(player, "old engine stream changed while only an unqueued scope was retired")
		return
	deadline = Time.get_ticks_usec() + 1_000_000
	while player._mei_retiring_transport_pcm != null and Time.get_ticks_usec() < deadline:
		player._reap_mei_stream()
		# Service old audio without allowing a fresh speculative successor
		# until the independently held renderer budget is installed.
		player._process_mei_movie(0.0)
		await process_frame
	if player._mei_retiring_transport_pcm != null:
		_fail(player, "retired speculative native reader must settle")
		return

	var lease := _reserve_pressure(monitor)
	if not lease.get("ok", false):
		_fail(player, "could not obtain actual shared renderer admission for pressure control")
		return
	var pressure_before: Dictionary = monitor.call("get_process_media_budget")
	# This is a valid same-source native reader request under actual shared
	# pressure, then the real app branch receives its own corresponding busy.
	var surely_busy: Dictionary = player.mei_movie_codec.call("create_prepared_pcm_reader")
	if not surely_busy.get("busy", false):
		_fail(player, "real process pressure did not refuse another prepared reader")
		return
	player._advance_mei_pcm_loop_splice()
	var denied = player._mei_pcm_loop_splice
	var pressure_after: Dictionary = monitor.call("get_process_media_budget")
	if denied == null or denied.uploaded or denied.next_audio != null or pressure_after.refusals < pressure_before.refusals + 2 			or player.mei_audio_player.stream != original_player_stream or original_sink.generation != original_generation:
		_fail(player, "app refusal treated an unadmitted valid successor as current playback")
		return
	denied = null
	lease = {}
	surely_busy = {}
	# Same scope can now admit a fresh native reader. Wait touching neither
	# owner nor compiled input until bytes really upload but are not audible.
	deadline = Time.get_ticks_usec() + 8_000_000
	var observed_uploaded := false
	var waiting_iteration := -1
	while Time.get_ticks_usec() < deadline:
		_tick(player, true)
		var next = player._mei_pcm_loop_splice
		if next != null and next.uploaded and original_sink.audible_loop_index < next.audible_index:
			observed_uploaded = true
			waiting_iteration = next.audible_index
			break
		await process_frame
	if not observed_uploaded or player.mei_audio_player.stream != original_player_stream or player.mei_audio_player.get_stream_playback() != original_playback:
		_fail(player, "could not witness app's upload-before-audibility interval on same live mixer")
		return

	var valid_buffered_audio := player._mei_stream_audio
	var buffered_generation: int = original_sink.generation
	var before_canceled_seek := player.mei_movie_displayed_index
	const CANCEL_TARGET := START + 14
	_member(player.vm, owner, "SeekFrame", [CANCEL_TARGET])
	if not player.vm.step() or player.vm._pending_movie_seek == null or original_sink.audible_loop_index >= waiting_iteration:
		_fail(player, "could not dispatch/pause real replacement SeekFrame before successor became audible")
		return
	var cancelled_ticket := player.vm._pending_movie_seek
	deadline = Time.get_ticks_usec() + 1_000_000
	while Time.get_ticks_usec() < deadline:
		player._reap_mei_stream()
		player._advance_mei_pcm_transport()
		var pending = player._mei_pcm_transport
		if pending != null and pending.audio != null:
			break
		if cancelled_ticket.resolved:
			break
		await process_frame
	if player._mei_pcm_transport == null or player._mei_pcm_transport.audio == null or cancelled_ticket.resolved or player.mei_movie_displayed_index != before_canceled_seek:
		_fail(player, "new native seek was not staged behind its actual CSX continuation")
		return
	player.runtime_kernel.reset_interaction(player.host, "witness:replace-staged-seek")
	player._advance_mei_pcm_transport()
	if not cancelled_ticket.resolved or cancelled_ticket.status != 1 or not player.vm.step() or not player.vm.is_halted or player.vm.last_return_value != 1 			or player._mei_stream_audio != valid_buffered_audio or player.mei_audio_player.stream != original_player_stream 			or player.mei_movie_displayed_index != before_canceled_seek or original_sink.generation != buffered_generation:
		_fail(player, "stale seek escaped its original status, old owner, or held presentation frame")
		return
	var resume_transport: int = original_sink.transport_consumed
	var old_loop_count := player.mei_pcm_loop_splices
	deadline = Time.get_ticks_usec() + 4_000_000
	var wrapped_unchanged := false
	while Time.get_ticks_usec() < deadline:
		_tick(player, true)
		if player.mei_movie_displayed_index == CANCEL_TARGET or player.mei_audio_player.stream != original_player_stream:
			_fail(player, "late cancelled pixels or stale mixer appeared before valid buffered wrap")
			return
		if original_sink.audible_loop_index >= waiting_iteration and player.mei_pcm_loop_splices > old_loop_count and player.mei_movie_displayed_index == START:
			wrapped_unchanged = true
			break
		await process_frame
	if not wrapped_unchanged or original_sink.transport_consumed <= resume_transport or original_sink.underruns != 0:
		_fail(player, "old valid buffered epoch did not resume, advance, and wrap under original identity")
		return

	# A persistent BUSY must end the original authored operation, not
	# hang indefinitely or replace the live ring with a failed candidate.
	var timeout_lease := _reserve_pressure(monitor)
	var frame_before_timeout := player.mei_movie_displayed_index
	if not timeout_lease.get("ok", false):
		_fail(player, "could not independently hold the shared native budget")
		return
	var timed_out: Dictionary = await _command(player, owner, "SeekFrame", [START + 41], 1)
	timeout_lease.clear()
	if timed_out.is_empty() or int(timed_out.async_completion_us) < 5_900_000 \
			or player.mei_audio_player.stream != original_player_stream or player.mei_movie_displayed_index != frame_before_timeout:
		_fail(player, "persistent BUSY did not retire on the original deadline without replacing playback")
		return

	var retired_stream: WeakRef = weakref(original_player_stream)
	var retired_mixer: WeakRef = weakref(original_playback)
	var retired_controller: WeakRef = weakref(valid_buffered_audio)
	var replacement_target := START + 26
	var replacement: Dictionary = await _command(player, owner, "SeekFrame", [replacement_target])
	if replacement.is_empty() or player.mei_movie_displayed_index != replacement_target or player.host.movie_decoder_cursor != replacement_target 			or player._mei_stream_audio == valid_buffered_audio or player.mei_audio_player.stream == original_player_stream or not fail_reason.is_empty():
		_fail(player, "live newer command could not replace old scope with selected real frame")
		return
	original_audio = null
	original_sink = null
	original_player_stream = null
	original_playback = null
	valid_buffered_audio = null
	deadline = Time.get_ticks_usec() + 1_500_000
	while Time.get_ticks_usec() < deadline:
		_tick(player, true)
		if player._mei_retiring_transport_pcm == null and player._mei_retiring_stream == null and _retired_engine_owners_gone(retired_stream, retired_mixer, retired_controller):
			break
		await process_frame
	if player._mei_retiring_transport_pcm != null or player._mei_retiring_stream != null or not _retired_engine_owners_gone(retired_stream, retired_mixer, retired_controller):
		print(JSON.stringify({"old_audio":retired_controller.get_ref()!=null,
			"old_playback":retired_mixer.get_ref()!=null,"old_stream":retired_stream.get_ref()!=null,
			"pending_retiring_pcm":player._mei_retiring_transport_pcm!=null,"pending_retiring_audio":player._mei_retiring_stream!=null,
			"pending_speculation":player._mei_pcm_loop_splice!=null,"budget":monitor.call("get_process_media_budget")}))
		_fail(player, "retired engine stream/readers stayed live after new owner published")
		return
	owner.close_movie()
	player._shutdown_runtime_session()
	player.queue_free()
	await create_timer(0.12).timeout
	var final_budget: Dictionary = monitor.call("get_process_media_budget")
	if final_budget.reserved_bytes != baseline.reserved_bytes or FileAccess.get_sha256(args[0]) != ORIGINAL_MEI_SHA:
		printerr("real scope/pressure witness changed read-only input or retained a media lease: ", final_budget)
		quit(1)
		return
	print(JSON.stringify({"scope_before_upload_preserved":true,"pressure_refusals":pressure_after.refusals - pressure_before.refusals,
		"cancelled_seek_native_status":cancelled_ticket.status,"old_buffered_same_mixer_wrapped":true,"new_frame":replacement_target,
		"replacement":replacement,"persistent_busy":timed_out,"leases_returned":true,"source_unchanged":true}))
	quit()
