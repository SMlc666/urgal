extends RefCounted
## Temporary page-local CPU decode. Workers own their output Images and do
## not access the game tree, Godot textures, host caches, or archive handles.

const Eri = preload("res://scripts/eri_decoder.gd")
const Erisan = preload("res://scripts/erisan_decoder.gd")

const MAX_JOBS := 24
const MAX_WORKERS := 4
const MAX_ENTRY_BYTES := 2 * 1024 * 1024
const MAX_INPUT_BYTES := 4 * 1024 * 1024
const MAX_PIXELS_PER_JOB := 1024 * 1024

class Candidate extends RefCounted:
	var key: String
	var stored: Dictionary
	var result: Dictionary = {}

	func _init(cache_key: String, validated_payload: Dictionary) -> void:
		key = cache_key
		stored = validated_payload

	func decode() -> void:
		var image_input: PackedByteArray = stored.data
		if stored.encoding == 0x80000010:
			var decoded := Erisan.decode_in_process(image_input, stored.unpacked_size)
			if not decoded.get("ok", false):
				return
			image_input = decoded.data
		result = Eri.decode(image_input, MAX_PIXELS_PER_JOB)


var _jobs: Array[Candidate] = []
var _input_bytes := 0


func maybe_add(key: String, stored: Dictionary) -> void:
	if not stored.get("ok", false) or _jobs.size() >= MAX_JOBS:
		return
	var bytes := int(stored.data.size())
	if bytes <= 0 or bytes > MAX_INPUT_BYTES - _input_bytes:
		return
	_jobs.append(Candidate.new(key, stored))
	_input_bytes += bytes


func _run_one(index: int) -> void:
	# The array is immutable from submission to join; each index owns a
	# separate decoder state and result. Publication is only after the join.
	_jobs[index].decode()


func run() -> Dictionary:
	if _jobs.size() < 2:
		return {}
	var task := WorkerThreadPool.add_group_task(_run_one, _jobs.size(), mini(MAX_WORKERS, _jobs.size()), true, "Entis form image decode")
	if task < 0:
		return {}
	WorkerThreadPool.wait_for_group_task_completion(task)
	var prepared := {}
	for job: Candidate in _jobs:
		if job.result.get("ok", false):
			prepared[job.key] = job.result
	return prepared
