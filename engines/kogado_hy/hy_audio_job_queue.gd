class_name HyAudioJobQueue
extends Node

## At most one active and one latest queued decode per owner. The worker
## sees only a detached job (never a live player's SceneTree or codec).
## The SceneTree owns the queue until the last cancelled job has drained.

class Job extends RefCounted:
	var work: Callable
	var result: Variant

	func run() -> void:
		result = work.call()

var _task := -1
var _active: Job
var _notify: Callable
var _next_work: Callable
var _next_notify: Callable
var _released := false


static func create(owner: Node) -> HyAudioJobQueue:
	var queue := HyAudioJobQueue.new()
	queue.process_mode = PROCESS_MODE_ALWAYS
	owner.get_tree().root.add_child.call_deferred(queue)
	return queue


func submit(work: Callable, done: Callable) -> void:
	assert(not _released)
	_notify = Callable() # An old result may drain, but may not publish.
	_next_work = work
	_next_notify = done


# A cancelled worker may still drain, but cannot replace the current slot.
func has_publishable_job() -> bool:
	return not _released and (_notify.is_valid() or _next_notify.is_valid())


func cancel() -> void:
	_notify = Callable()
	_next_work = Callable()
	_next_notify = Callable()


func release() -> void:
	cancel()
	_released = true


func _process(_delta: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		# Reap only a COMPLETED task, and synchronize before reading its
		# result. No wait for live decoding in playback or teardown.
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		var result: Variant = _active.result
		_active = null
		var done := _notify
		_notify = Callable()
		if done.is_valid():
			done.call(result)
	if _released:
		queue_free()
		return
	if not _next_work.is_valid():
		return
	_active = Job.new()
	_active.work = _next_work
	_notify = _next_notify
	_next_work = Callable()
	_next_notify = Callable()
	# Bind the detached RefCounted for the life of the task even if the
	# SceneTree is shutting down and the queue node is already gone.
	_task = WorkerThreadPool.add_task(_run_job.bind(_active), false, "Hy audio prepare")
	if _task < 0:
		_active = null
		var failed := _notify
		_notify = Callable()
		if failed.is_valid():
			failed.call(null)


static func _run_job(job: Job) -> void:
	job.run()
