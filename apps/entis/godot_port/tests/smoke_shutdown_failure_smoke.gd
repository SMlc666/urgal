extends "res://tests/smoke_test_base.gd"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	expect(false, "synthetic runtime shutdown failure")
	finish_success("PASS this marker must never be emitted")
