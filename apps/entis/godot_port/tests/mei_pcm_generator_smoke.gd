extends SceneTree
const Sink = preload("res://scripts/mei_pcm_generator.gd")


func _initialize() -> void:
	_run.call_deferred()


func _samples(count: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(count * 2)
	for i in count:
		pcm.encode_s16(i * 2, 10000 if i % 128 < 64 else -10000)
	return pcm


func _fail(message: String) -> void:
	printerr(message)
	quit(1)


func _run() -> void:
	var node := AudioStreamPlayer.new()
	root.add_child(node)
	var output := Sink.new()
	if not output.configure(node, 1, 8000, 1, 0, 4000):
		_fail("Generator configuration failed: " + output.failure)
		return
	if output.submit_s16le(1, 0, _samples(1024)) != Sink.Submit.ACCEPTED or not output.start_or_resume():
		_fail("Could not start from an already primed ring: " + output.failure)
		return
	var deadline := Time.get_ticks_msec() + 2500
	while output.state == Sink.State.PLAYING and Time.get_ticks_msec() < deadline:
		await create_timer(0.001).timeout
		output.update()
	if output.state != Sink.State.STARVED or output.underruns == 0 or output.consumed_until != 1024:
		_fail("Ring underflow was not separated from actual samples and decoder errors")
		return
	while not output._ready_to_run() and output.submitted_until < output.end_exclusive:
		var refill := mini(Sink.MAX_TRANSFER_FRAMES, output.end_exclusive - output.submitted_until)
		if output.submit_s16le(1, output.submitted_until, _samples(refill)) != Sink.Submit.ACCEPTED:
			_fail("Adaptive recovery could not stage contiguous audio")
			return
	if not output.start_or_resume():
		_fail("Could not resume a recovered ring")
		return
	if not output.configure(node, 2, 8000, 1, 99000, 100000):
		_fail("Could not prime a new seek generation")
		return
	if output.submit_s16le(1, 2048, _samples(64)) != Sink.Submit.STALE:
		_fail("Stale generation was not rejected")
		return
	if output.submit_s16le(2, 99000, _samples(1000)) != Sink.Submit.ACCEPTED or not output.start_or_resume():
		_fail("Could not start replacement seek generation")
		return
	deadline = Time.get_ticks_msec() + 2500
	while output.state == Sink.State.PLAYING and Time.get_ticks_msec() < deadline:
		await create_timer(0.001).timeout
		output.update()
	if output.state != Sink.State.ENDED or output.consumed_until != 100000 or output.underruns != 0:
		_fail("Declared end was not the exact final sample or was confused with starvation")
		return
	output.close()
	node.queue_free()
	await create_timer(0.1).timeout
	print("PASS primed Godot sink, real-frame cursor, starvation/rebuffer, stale seek and exact EOS")
	quit(0)
