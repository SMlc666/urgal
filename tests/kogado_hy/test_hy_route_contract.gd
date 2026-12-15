extends SceneTree
## Synthetic oracle controls only. No route script, chart or manifest required.
const Replay := preload("res://tools/replay_hy_routes.gd")


func _initialize() -> void:
	var trace := PackedStringArray(["scene:sample", "chart:fixture:2", "media:0"])
	var rows := []
	var bank := []
	for bit in range(52, 61):
		bank.append(bit)
		rows.append({"side": "dacapo", "decisions": "0", "performances": "H", "media": "0",
			"scenes": 2, "lines": 3, "digest": "\n".join(trace).sha256_text(),
			"ending": bit, "bank": bank.duplicate()})
	var flags := {52: true}
	if not Replay._valid(rows) or not Replay._matches(rows[0], 2, 3, trace, flags):
		push_error("Valid control rejected")
		quit(1)
		return
	for mutation in [{"ending": 53}, {"bank": [52, 53]}, {"bank": [52, 52]}, {"decisions": "?"}, {"performances": "59"}, {"media": "X"}, {"digest": ""}, {"score": 59}]:
		var changed := rows.duplicate(true)
		changed[0].merge(mutation, true)
		if Replay._valid(changed):
			push_error("Invalid manifest accepted: " + str(mutation))
			quit(1)
			return
	var reversed := trace.duplicate()
	reversed.reverse()
	if Replay._valid([]) or Replay._valid(rows.slice(0, 8)) \
			or Replay._matches(rows[0], 2, 3, reversed, flags) \
			or Replay._matches(rows[0], 2, 3, trace.slice(0, 2), flags) \
			or Replay._matches(rows[0], 1, 3, trace, flags) \
			or Replay._matches(rows[0], 2, 2, trace, flags) \
			or Replay._matches(rows[0], 2, 3, trace, {53: true}) \
			or Replay._matches(rows[0], 2, 3, trace, {52: true, 53: true}):
		push_error("Missing, reordered or extra evidence accepted")
		quit(1)
		return
	print("PASS synthetic Hy route contract: positive and 16 negative controls")
	quit(0)
