extends RefCounted
## Bounded transport for an already owned player, independent of its engine.
## Neither owner identities, positions, nor bookmarks cross this wire.
const CONTINUATION_ACTIONS := 8
const MAX_DYNAMIC_CANDIDATES := 96
const EXTENDED_CONTINUATION_ACTIONS := 16
const EXTENDED_CONTINUATION_FLAG := "--owned-extended-continuation"
const ACCEPTANCE_TIMING_FLAG := "--owned-acceptance-timing"
const MAX_ACCEPTANCE_DURATION_US := 60_000_000
const INCOMPLETE_MEDIA := ["capture_gap", "source_unavailable", "unverified"]


static func is_nonce(nonce: String) -> bool:
	if nonce.length() != 32:
		return false
	for byte: int in nonce.to_utf8_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			return false
	return true


# Godot 4.7's Win32 stdin may pad reads beyond their actual byte count.
# The same one-byte parser handles both old nonce-only and retained nonce:step wires.
static func read_code(reader: Callable, request_prefix: String) -> String:
	for expected: int in request_prefix.to_ascii_buffer():
		var byte: PackedByteArray = reader.call(1)
		if byte.size() != 1 or byte[0] != expected:
			return ""
	var opcode: PackedByteArray = reader.call(1)
	return opcode.get_string_from_ascii() if opcode.size() == 1 else ""


# The ordinal is scoped to the current canonical sorted offer, not a
# stable opcode or a callback supplied by the parent.
static func read_dynamic_index(reader: Callable, count: int) -> int:
	var tens: PackedByteArray = reader.call(1)
	var ones: PackedByteArray = reader.call(1)
	if tens.size() != 1 or ones.size() != 1 or tens[0] < 48 or tens[0] > 57 or ones[0] < 48 or ones[0] > 57:
		return -1
	var index := (int(tens[0]) - 48) * 10 + int(ones[0]) - 48
	return index if index < count and count <= MAX_DYNAMIC_CANDIDATES else -1


static func valid_dynamic_name(name: String) -> bool:
	if name.is_empty() or name.length() > 64:
		return false
	var bytes := name.to_utf8_buffer()
	if bytes.size() != name.length():
		return false
	for i in bytes.size():
		var c: int = bytes[i]
		if not (c >= 97 and c <= 122 or i > 0 and (c >= 48 and c <= 57 or c in [45, 46, 95])):
			return false
	return true


static func read_single_request(reader: Callable, nonce: String, codes: Dictionary) -> String:
	var code := read_code(reader, nonce + ":")
	if code.is_empty():
		return ""
	var extra: PackedByteArray = reader.call(1)
	return code if extra.is_empty() and (code == "X" or codes.has(code)) else ""


# An optional test-only visual projection is one finite scalar witness,
# never a frame packet, raw pixels, playfield geometry or arbitrary events.
static func _visual(row: Dictionary) -> Dictionary:
	if row.size() == 2 and row.get("status") == "incomplete" and row.get("reason") in INCOMPLETE_MEDIA:
		return {"status": "incomplete", "reason": row.reason}
	var end: Variant = row.get("settled_us")
	var mixed: Variant = row.get("mixed_us")
	if row.get("status") != "observed" or row.size() != 3 or typeof(end) != TYPE_INT \
			or end < 0 or end > 5_000_000 or not row.has("mixed_us") \
			or (mixed != null and (typeof(mixed) != TYPE_INT or mixed < 0 or mixed > end)):
		return {"status": "incomplete"}
	return {"status": "observed", "settled_us": end, "mixed_us": mixed}


# Audio defaults to one cue bit or an allowed incomplete condition.
# An explicit generated level profile can add one finite scalar category;
# no waveform, peak, mixer timestamp or asset identity crosses either wire.
static func _audio(row: Dictionary, level_bands := false) -> Dictionary:
	if level_bands and row.size() == 3 and row.get("status") == "observed" and typeof(row.get("cue")) == TYPE_BOOL:
		var band: Variant = row.get("level_band")
		if typeof(band) == TYPE_STRING and ((row.cue and band in ["nominal", "louder"]) or (not row.cue and band == "quiet")):
			return {"status": "observed", "cue": row.cue, "level_band": band}
	if not level_bands and row.size() == 2 and row.get("status") == "observed" and typeof(row.get("cue")) == TYPE_BOOL:
		return {"status": "observed", "cue": row.cue}
	if row.size() == 2 and row.get("status") == "incomplete" \
			and row.get("reason") in INCOMPLETE_MEDIA:
		return {"status": "incomplete", "reason": row.reason}
	return {"status": "incomplete", "reason": "unverified"}


static func mark_failure(diagnostic: Dictionary, step: int, phase: String) -> void:
	if diagnostic.has("phase"):
		diagnostic.step = step
		diagnostic.phase = phase


static func serve(session: Variant, nonce: String, prefix: String, codes: Dictionary, map_state: Callable,
		map_visual := Callable(), map_audio := Callable(), media_actions := PackedStringArray(),
		action_limit := 2, diagnostic := {}, acceptance_timing := false, project_timing := Callable(),
		project_post_action := Callable(), audio_level_bands := false, prepare_action := Callable(),
		dynamic_catalog := false, settlement_incomplete_close := false) -> int:
	if not is_nonce(nonce) or action_limit < 1 \
			or (action_limit > CONTINUATION_ACTIONS and action_limit != EXTENDED_CONTINUATION_ACTIONS):
		return -1
	var receipt := {}
	for step in range(action_limit + 1):
		mark_failure(diagnostic, step, "port_offer" if step == 0 else "port_settlement")
		var view: Dictionary = session.observe()
		if view.is_empty() or view.catalog_complete or (step > 0 and view.state != receipt.state):
			return -1
		var ready: Dictionary = map_state.call(view.state)
		if ready.is_empty():
			return -1
		if dynamic_catalog:
			if not codes.is_empty() or view.candidates.size() > MAX_DYNAMIC_CANDIDATES:
				return -1
			var previous := ""
			for name: String in view.candidates:
				if not valid_dynamic_name(name) or (not previous.is_empty() and previous >= name):
					return -1
				previous = name
		else:
			for name: String in view.candidates:
				if name not in codes.values():
					return -1
		var row := {"nonce": nonce, "step": step, "kind": "offer" if step == 0 else "action",
			"state": ready, "enabled": Array(view.candidates)}
		if step > 0:
			row["accepted"] = receipt.accepted
			if project_post_action.is_valid():
				var sidecar: Variant = project_post_action.call(receipt, view)
				if typeof(sidecar) != TYPE_DICTIONARY:
					return -1 # A malformed expected window is not an ordinary receipt.
				if not sidecar.is_empty():
					row["post_action"] = sidecar
			if acceptance_timing:
				# One bounded engine-local span, never a timestamp or trace event.
				var duration: Variant = receipt.get("acceptance_duration_us")
				row["acceptance_timing"] = {"status": "observed", "duration_us": duration} \
					if typeof(duration) == TYPE_INT and duration > 0 and duration <= MAX_ACCEPTANCE_DURATION_US \
					else {"status": "unobserved"}
				if project_timing.is_valid() and row.acceptance_timing.status == "observed":
					row.acceptance_timing.merge(project_timing.call(receipt, view))
			if media_actions.is_empty() or media_actions.has(receipt.accepted):
				if map_visual.is_valid():
					row["visual"] = _visual(map_visual.call(receipt))
				if map_audio.is_valid():
					row["audio"] = _audio(map_audio.call(receipt), audio_level_bands)
		print(prefix + JSON.stringify(row))
		# No engine step can replace this offer while the owned pipe is parked.
		# The parent supplies a deadline and kills only its own failed child.
		mark_failure(diagnostic, step + 1, "port_dispatch")
		var code := read_code(OS.read_buffer_from_stdin, "%s:%d:" % [nonce, step])
		if code == "X":
			mark_failure(diagnostic, step, "port_close")
			return step if OS.read_buffer_from_stdin(1).is_empty() else -1
		if step >= action_limit:
			return -1
		var action := ""
		if dynamic_catalog:
			if code != "@":
				return -1
			var index := read_dynamic_index(OS.read_buffer_from_stdin, view.candidates.size())
			if index < 0:
				return -1
			action = view.candidates[index]
		elif codes.has(code):
			action = codes[code]
		if action.is_empty() or not view.candidates.has(action):
			return -1
		# Optional trusted-local lifecycle binding for this exact offered
		# action; no request/recording can add a callback or choose an opcode.
		if prepare_action.is_valid() and not prepare_action.call(nonce, step + 1, action):
			return -1
		receipt = await session.submit(view.ticket, action)
		if receipt.get("kind") != "action" or receipt.get("accepted") != action:
			if receipt.get("kind") == "incomplete" and receipt.get("accepted") == action \
					and receipt.get("reason") == "successor_unobserved":
				mark_failure(diagnostic, step + 1, "port_settlement")
				# A trusted opted-in adapter proved real consumption but cannot
				# attest a successor. Never emit a successful action/state row or
				# authorize another gesture; only the exact normal X may close.
				if settlement_incomplete_close and receipt.size() == 3:
					print(prefix + JSON.stringify({"nonce": nonce, "step": step + 1,
						"kind": "incomplete", "accepted": action, "reason": "successor_unobserved"}))
					mark_failure(diagnostic, step + 1, "port_close")
					var close_code := read_code(OS.read_buffer_from_stdin, "%s:%d:" % [nonce, step + 1])
					return step + 1 if close_code == "X" and OS.read_buffer_from_stdin(1).is_empty() else -1
			return -1
	return -1


static func finish(tree: SceneTree, prefix: String, nonce: String, step: int, clean: bool, catalog_reason := "") -> void:
	if step < 0 or not clean:
		tree.quit(2)
		return
	var closed := {"nonce": nonce, "step": step, "kind": "closed"}
	if not catalog_reason.is_empty():
		closed["catalog_reason"] = catalog_reason
	print(prefix + JSON.stringify(closed))
	tree.quit(0)
