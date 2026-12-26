extends RefCounted
## Shared admission of actual native wait/selection records on a submitted
## framebuffer. No fixture pixel identities, guessed control ordinals, or raw
## image/text/media data. Both generated and ordinary owned sessions use it.


static func read_input(core: Object, frame: int) -> Dictionary:
	var encoded := String(core.call("observe_input_json"))
	if encoded.is_empty():
		return {}
	var raw: Variant = JSON.parse_string(encoded)
	if not raw is Dictionary or raw.size() != 7:
		return {}
	for key in ["schema", "frame", "scope", "offers", "consumed", "wait_sequence", "consumed_wait_sequence"]:
		var value: Variant = raw.get(key)
		if (typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT) or not is_finite(float(value)) \
				or value < 0 or value > 9007199254740991 or float(int(value)) != float(value):
			return {}
		raw[key] = int(value)
	if raw.schema != 1 or raw.frame != frame or raw.scope not in [0, 1, 2] or raw.offers > 3 or raw.consumed not in [0, 1, 2] \
			or ((raw.consumed == 0) != (raw.consumed_wait_sequence == 0)):
		return {}
	if (raw.scope == 0 and (raw.wait_sequence != 0 or raw.offers != 0)) \
			or (raw.scope != 0 and raw.wait_sequence == 0) \
			or (raw.scope == 2 and (raw.offers & 2) != 0):
		return {}
	return raw


static func read_selection(core: Object, frame: int, size: Vector2i) -> Dictionary:
	if not core.has_method("observe_selbtn_json"):
		return {}
	var encoded := String(core.call("observe_selbtn_json"))
	if encoded.is_empty():
		return {}
	var raw: Variant = JSON.parse_string(encoded)
	if not raw is Dictionary or raw.size() != 10 or not raw.get("choices") is Array:
		return {}
	for key in ["schema", "frame", "scope", "wait_sequence", "held_slot", "delivered_sequence", "delivered_slot", "consumed_sequence", "consumed_slot"]:
		var value: Variant = raw.get(key)
		if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(value)) \
				or value < 0 or value > 9007199254740991 or float(int(value)) != float(value):
			return {}
		raw[key] = int(value)
	if raw.schema != 1 or raw.frame != frame or raw.scope not in [0, 1, 2] \
			or (raw.scope == 0) != (raw.wait_sequence == 0) or raw.choices.size() > 128 \
			or (raw.scope != 1 and not raw.choices.is_empty()) \
			or (raw.scope == 2 and raw.held_slot >= 128) or (raw.scope != 2 and raw.held_slot != 0) \
			or (raw.delivered_sequence == 0 and raw.delivered_slot != 0) or raw.delivered_slot >= 128 \
			or (raw.consumed_sequence == 0 and raw.consumed_slot != 0) \
			or (raw.consumed_sequence != 0 and (raw.consumed_sequence != raw.delivered_sequence or raw.consumed_slot != raw.delivered_slot)):
		return {}
	var previous := -1
	for choice: Variant in raw.choices:
		if not choice is Array or choice.size() != 5:
			return {}
		for i in range(5):
			if typeof(choice[i]) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(choice[i])) \
					or choice[i] < 0 or choice[i] > 16384 or float(int(choice[i])) != float(choice[i]):
				return {}
			choice[i] = int(choice[i])
		if choice[0] <= previous or choice[0] >= 128 or choice[1] >= choice[3] or choice[2] >= choice[4] \
				or choice[3] > size.x or choice[4] > size.y:
			return {}
		previous = choice[0]
	return raw


static func choice_position(fb: UrgalFramebuffer, row: Array) -> Variant:
	var rect := fb.get_global_rect()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return null
	# Native logical row bounds, mapped through the actual letterboxed viewport.
	var center := Vector2i(floori((row[1] + row[3]) * 0.5), floori((row[2] + row[4]) * 0.5))
	var logical := Vector2(fb.logical_size)
	var scale_factor := minf(rect.size.x / logical.x, rect.size.y / logical.y)
	var offset := rect.position + (rect.size - logical * scale_factor) * 0.5
	var position := offset + (Vector2(center) + Vector2(0.5, 0.5)) * scale_factor
	return position if fb.screen_to_logical(position) == center else null
