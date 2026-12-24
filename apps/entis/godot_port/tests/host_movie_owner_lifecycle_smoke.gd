extends "res://tests/smoke_test_base.gd"

const Adv = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")


class PlayerHarness extends Adv:
	var events: Array[Array] = []
	var refuse_open := false

	func _ready() -> void:
		set_process(false)
		_setup_audio()
		_build_mei_player()
		host = Host.new()
		host.movie_stop_requested.connect(func() -> void: _record("stop"))
		host.movie_stop_requested.connect(_on_movie_stop_requested)
		host.movie_close_requested.connect(func() -> void: _record("close"))
		host.movie_close_requested.connect(_on_movie_close_requested)
		host.movie_open_requested.connect(_fixture_open)

	func _record(kind: String) -> void:
		events.append([kind, host.movie_resource_request_instance_id, host.movie_owner_instance_id,
			host.is_movie_playing, host.movie_opened])

	func _fixture_open(path: String) -> void:
		_record("open")
		if refuse_open:
			return
		# Actual Godot picture/resource publication; no decoder, audio or game files.
		host.movie_opened = true
		host.movie_total_frames = 18
		host.movie_stored_frame_count = 12
		host.movie_total_time_ms = 600
		mei_movie_open_path = path
		mei_movie_codec = RefCounted.new()
		mei_movie_frames = [{"picture_type": "I"}]
		_show_mei_frame(PackedByteArray([17, 81, 213, 255]), 1, 1, 0)

	func mark_playing(owner: Host.HostSprite) -> void:
		host.active_movie_instance_id = owner.get_instance_id()
		host.is_movie_playing = true
		mei_movie_active = true
		mei_video_rect.visible = true
		mei_video_backdrop.visible = true


func _initialize() -> void:
	_run.call_deferred()


func _closed(player: PlayerHarness) -> bool:
	var host: Host = player.host
	return (not host.movie_opened and not host.is_movie_playing
		and host.movie_owner_instance_id == -1 and host.movie_owner_ref == null
		and host.active_movie_instance_id == -1 and host.movie_current_frame == -1
		and host.movie_decoder_cursor == -1 and host.movie_total_frames == 0
		and host.movie_stored_frame_count == 0 and host.movie_total_time_ms == 0
		and player.mei_movie_codec == null and player.mei_movie_open_path.is_empty()
		and player.mei_movie_texture == null and player.mei_movie_image == null
		and player.mei_video_rect.texture == null and not player.mei_video_rect.visible
		and not player.mei_video_backdrop.visible and player.mei_movie_frames.is_empty())


func _run() -> void:
	var player := PlayerHarness.new()
	root.add_child(player)
	var host: Host = player.host
	var owner := Host.HostSprite.new(1, host)
	var other := Host.HostSprite.new(1, host) # Authored sprite ids are not instance ownership.
	var owner_id := owner.get_instance_id()
	var other_id := other.get_instance_id()
	expect(owner.open_movie("generated.jpg") == 1
		and player.events == [["open", owner_id, -1, false, false]]
		and host.movie_owner_ref.get_ref() == owner and host.movie_owner_instance_id == owner_id
		and owner.get_total_frame() == 18 and owner.get_total_time() == 600,
		"Synchronous publication claims only its actual owner")
	expect(player.mei_movie_image.get_pixel(0, 0).to_rgba32() == Color8(17, 81, 213, 255).to_rgba32(),
		"Exact generated picture reaches the real presentation resource")
	var codec := player.mei_movie_codec
	player.events.clear()
	expect(other.open_movie("foreign.jpg") == 0 and other.stop_movie() == 0 and other.close_movie() == 0
		and player.events.is_empty() and host.movie_owner_instance_id == owner_id
		and other.get_total_frame() == 0 and other.filename == "foreign.jpg"
		and player.mei_movie_codec == codec,
		"Foreign same-authored-id Sprite cannot disturb the decoder")
	player.mark_playing(owner)
	expect(owner.stop_movie() == 0 and player.events == [["stop", owner_id, owner_id, false, true]]
		and host.movie_opened and host.movie_owner_instance_id == owner_id and player.mei_movie_codec == codec
		and not player.mei_video_rect.visible,
		"Stop hides playback but retains the opened owner and decoder")
	codec = null
	player.events.clear()
	player.mark_playing(owner)
	expect(owner.close_movie() == 0
		and player.events == [["stop", owner_id, owner_id, false, true], ["close", owner_id, owner_id, false, true]]
		and _closed(player) and owner.filename.is_empty(),
		"Explicit close preserves Stop-before-Close and retires all projection ownership")
	player.events.clear()
	expect(owner.close_movie() == 0 and player.events.is_empty(), "Repetitive close emits no request")

	# An expired RefCounted owner is retired by the actual AdvPlayer idle path.
	expect(owner.open_movie("expired.jpg") == 1, "Open owner for expiration")
	player.mark_playing(owner)
	player.events.clear()
	owner = null
	expect(host.movie_owner_ref.get_ref() == null, "Host does not pin old owner")
	player._cleanup_abandoned_movie_owner()
	expect(player.events == [["stop", owner_id, owner_id, true, true], ["close", owner_id, owner_id, false, true]]
		and _closed(player), "Idle expiration releases exact owner with old signal chronology")
	player.events.clear()
	player._cleanup_abandoned_movie_owner()
	expect(player.events.is_empty(), "Expired owner retires only once")

	# New Open can also recover a stale weak owner before an idle tick. Old
	# synchronous behavior sends Close only, then Open to the new instance.
	var stale := Host.HostSprite.new(2, host)
	var stale_id := stale.get_instance_id()
	expect(stale.open_movie("stale.jpg") == 1, "Open doomed owner")
	player.mark_playing(stale)
	stale = null
	player.events.clear()
	expect(other.open_movie("replacement.jpg") == 1
		and player.events == [["close", stale_id, stale_id, true, true], ["open", other_id, -1, false, false]]
		and host.movie_owner_ref.get_ref() == other and host.movie_owner_instance_id == other_id
		and player.mei_movie_open_path == "replacement.jpg",
		"Replacement closes stale owner before opening a new instance")
	other.close_movie()

	# Background admission and successful/failed/cancelled ticket publication
	# preserve the original VM continuation ownership and status contract.
	var requests: Array[Host.MovieOpenTicket] = []
	host.movie_background_open_provider = func(ticket: Host.MovieOpenTicket) -> bool:
		requests.append(ticket)
		return true
	var pending := other.begin_background_movie_open("pending.jpg", 27)
	expect(pending != null and pending == requests[0] and pending.resume_ip == 27
		and pending.owner_id == other_id and host.movie_open_pending_owner == other_id
		and host.movie_owner_instance_id == -1 and not host.movie_opened,
		"Deferred Open owns a pending ticket, not premature decoder publication")
	var foreign := Host.HostSprite.new(1, host)
	expect(foreign.begin_background_movie_open("foreign.jpg", 28) == null
		and foreign.finish_background_movie_open(pending) == 0
		and other.finish_background_movie_open(pending) == 0 and not pending.consumed,
		"Foreign and unresolved tickets may not publish")
	pending.resolved = true
	pending.succeeded = true
	expect(other.finish_background_movie_open(pending) == 1
		and pending.consumed and host.movie_open_pending_owner == -1
		and host.movie_owner_instance_id == other_id and host.movie_owner_ref.get_ref() == other
		and other.finish_background_movie_open(pending) == 0,
		"Resolved same owner can publish exactly once")
	other.close_movie()
	var failed := other.begin_background_movie_open("failed.jpg", 29)
	failed.resolved = true
	expect(other.finish_background_movie_open(failed) == 0 and failed.consumed
		and not host.movie_opened and host.movie_owner_instance_id == -1 and host.movie_owner_ref == null,
		"Failed deferred open remains unowned")
	var canceled := other.begin_background_movie_open("cancel.jpg", 30)
	other.cancel_background_movie_open(canceled)
	canceled.resolved = true
	canceled.succeeded = true
	expect(canceled.cancelled and host.movie_open_pending_owner == -1
		and other.finish_background_movie_open(canceled) == 0 and host.movie_owner_instance_id == -1,
		"Cancelled ticket cannot resurrect the owner")
	host.movie_background_open_provider = Callable()
	player.free()
	finish_success("PASS generated Entis movie host ownership, signals, retained/retired picture, tickets")
