extends RefCounted
## Capture bounded integer microsecond measurements without logging each frame.
## Nearest-rank quantiles are evaluated only at the end of a measurement.

const MAX_SAMPLES := 400_000

var samples := PackedInt64Array()
var sample_limit_exceeded := false


func record(elapsed_us: int) -> void:
	if samples.size() >= MAX_SAMPLES:
		sample_limit_exceeded = true
		return
	samples.append(maxi(elapsed_us, 0))


func summary() -> Dictionary:
	var ordered := samples.duplicate()
	ordered.sort()
	if ordered.is_empty():
		return {"samples": 0, "truncated": sample_limit_exceeded}
	return {
		"samples": ordered.size(),
		"truncated": sample_limit_exceeded,
		"p50_us": _percentile(ordered, 0.50),
		"p95_us": _percentile(ordered, 0.95),
		"p99_us": _percentile(ordered, 0.99),
		"max_us": ordered[-1],
	}


func _percentile(ordered: PackedInt64Array, fraction: float) -> int:
	return ordered[clampi(ceili(fraction * ordered.size()) - 1, 0, ordered.size() - 1)]
