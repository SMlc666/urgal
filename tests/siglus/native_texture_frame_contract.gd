extends RefCounted

## Generated flat frames have the same alias shape as RealLive/AVG32; no game files.
const EngineScript := preload("res://engines/siglus/siglus_engine.gd")
const ReferenceRenderer := preload("res://tests/siglus/siglus_reference_renderer.gd")
const TextureCapture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const TexturePacket := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const ProductionRenderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")

class FrameSource:
	extends RefCounted
	var rows: Array = []
	var reads := 0

	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(i: int) -> String: return "img_" + String(rows[i].hash)
	func get_render_ir_texture_hash(i: int) -> String: return rows[i].hash
	func get_render_ir_texture_width(_i: int) -> int: return 8
	func get_render_ir_texture_height(_i: int) -> int: return 4
	func get_render_ir_texture_rgba8(i: int) -> PackedByteArray:
		reads += 1
		return rows[i].pixels


class IndexedFrameSource extends FrameSource:
	var frame_index := 1
	var drift_on_read := false
	func get_frame_index() -> int: return frame_index
	func get_render_ir_texture_width(i: int) -> int: return int(rows[i].get("width", 8))
	func get_render_ir_texture_height(i: int) -> int: return int(rows[i].get("height", 4))
	func get_render_ir_texture_rgba8(i: int) -> PackedByteArray:
		var pixels := super.get_render_ir_texture_rgba8(i)
		if drift_on_read: frame_index += 1
		return pixels


class UntypedFrameSource:
	extends RefCounted
	var count: Variant = 1
	var width: Variant = 1
	var pixels: Variant = PackedByteArray([1,2,3,255])
	var reads := 0
	func get_render_ir_texture_count() -> Variant: return count
	func get_render_ir_texture_key(_i: int) -> String: return "img_typed_fixture"
	func get_render_ir_texture_width(_i: int) -> Variant: return width
	func get_render_ir_texture_height(_i: int) -> int: return 1
	func get_render_ir_texture_rgba8(_i: int) -> Variant:
		reads += 1
		return pixels


class RetirementRecorder:
	extends RefCounted
	var retired := 0
	func invalidate_texture(_id: Variant) -> void: retired += 1
	func is_ready() -> bool: return false


static func _row(n: int) -> Dictionary:
	var img := Image.create_empty(8, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color8(n * 3 + 7, n * 2 + 11, n + 19, 255))
	return {"hash": "%016x" % n, "pixels": img.get_data()}


static func _plan(keys: Array, hash_hex: String) -> Dictionary:
	var commands: Array = []
	for key: String in keys:
		commands.append({"kind": "sprite_2d", "pass_name": "main", "render_target": "swapchain",
			"blend_state": {"blend": "Normal"}, "depth_state": {}, "uniforms": {},
			"texture_keys": {"image_hash": hash_hex, "tex0": key},
			"transform": {"fit": "FullScreen"}})
	return {"schema_version": 1, "logical_size": [8, 4],
		"passes": [{"name": "main", "render_target": "swapchain", "commands": commands}]}


# Direct contract for the neutral device bindings, independent of any engine
# compiler, shader, texture generator, or actual renderer device.
static func _test_shared_bindings(check: Callable) -> void:
	var a := Bindings.new()
	var b := Bindings.new()
	var dropped_a: Array[int] = []
	var dropped_b: Array[int] = []
	var retire_a := func(id: int) -> void: dropped_a.append(id)
	var retire_b := func(id: int) -> void: dropped_b.append(id)
	var a_table: Dictionary = a.render_entries()
	var b_table: Dictionary = b.render_entries()
	var auxiliary := a.create_auxiliary_table()
	var source := PackedByteArray([10, 20, 30, 255])
	check.call(a.register_texture("main", 1, 1, source, "alias", retire_a).ok
		and b.register_texture("main", 1, 1, source, "", retire_b).ok,
		"Shared device bindings admit ordinary independent renderer registrations")
	var a_initial: Dictionary = a_table.main
	var b_initial: Dictionary = b_table.main
	source[0] = 90
	check.call(a_initial.id == b_initial.id and not is_same(a_initial, b_initial)
		and is_same(a_initial, a_table.alias) and a_initial.refs == 2 and b_initial.refs == 1
		and a_initial.rgba8[0] == 10 and b_initial.rgba8[0] == 10,
		"Device-local numeric IDs are independent, ordinary aliases share one detached local entry")
	check.call(a.bind_owned_entry(auxiliary, "history", a_initial, retire_a)
		and a.register_texture("main", 1, 1, source, "", retire_a).ok
		and a.bind_owned_entry(a_table, "alias", {}, retire_a)
		and a_initial.refs == 1 and dropped_a.is_empty() and dropped_b.is_empty(),
		"Departing ordinary names cannot retire an entry still borrowed by auxiliary renderer history")
	var held_main: Dictionary = a_table.main
	check.call(not a.bind_owned_entry(auxiliary, "history", b_initial, retire_a)
		and not b.bind_owned_entry(b_table, "foreign", a_initial, retire_b)
		and not a.bind_owned_entry(b_table, "foreign_table", a_initial, retire_a)
		and not a.bind_owned_entry({}, "unowned_table", a_initial, retire_a)
		and not b.bind_owned_entry(auxiliary, "history", {}, retire_b)
		and not a.register_texture("main", 1, 1, PackedByteArray([1]), "", retire_a).ok
		and is_same(auxiliary.history, a_initial) and is_same(a_table.main, held_main)
		and a_initial.refs == 1 and b_initial.refs == 1 and dropped_a.is_empty() and dropped_b.is_empty(),
		"Foreign device source/destination entries and malformed ordinary registrations cannot mutate or retire bindings")
	check.call(a.bind_owned_entry(auxiliary, "history", {}, retire_a)
		and a_initial.refs == 0 and dropped_a == [a_initial.id] and dropped_b.is_empty()
		and b_table.main.refs == 1,
		"Only the last actual borrower retires the exact owning device entry")
	# Full native packets keep one immutable source payload but separate device
	# entries and independently retire native names, not manual registrations.
	var host := IndexedFrameSource.new()
	var row := _row(3)
	var key: String = "img_" + row.hash
	host.rows = [row]
	var capture := TextureCapture.new()
	var first := capture.capture(host, {row.hash: PackedStringArray(["native_alias"])}, 1)
	check.call(first.ok and a.bind_native_texture_stream(capture.source())
		and b.bind_native_texture_stream(capture.source())
		and a.apply_native_texture_packet(first.packet, retire_a).ok
		and b.apply_native_texture_packet(first.packet, retire_b).ok,
		"Complete native packets can enter independent neutral binding owners")
	if not first.ok or not a_table.has(key) or not b_table.has(key): return
	var a_native: Dictionary = a_table[key]
	var b_native: Dictionary = b_table[key]
	check.call(host.reads == 1 and is_same(a.current_packet(), b.current_packet())
		and not is_same(a_native, b_native) and is_same(a_native.packet_record, b_native.packet_record)
		and is_same(a_native, a_table.native_alias) and is_same(b_native, b_table.native_alias)
		and a_native.refs == 2 and b_native.refs == 2,
		"One immutable native backing feeds separate local bindings and aliased names without another source transfer")
	var other := TextureCapture.new()
	var foreign := other.capture(host, {}, 1)
	check.call(not a.apply_native_texture_packet(first.packet, retire_a).ok
		and foreign.ok and not a.apply_native_texture_packet(foreign.packet, retire_a).ok
		and not a.bind_native_texture_stream(other.source())
		and is_same(a.current_packet(), first.packet) and a_native.refs == 2 and b_native.refs == 2
		and dropped_a == [a_initial.id] and dropped_b.is_empty(),
		"Stale or foreign source packets cannot replace a device's current complete frame")
	host.rows = []
	host.frame_index = 2
	var empty := capture.capture(host, {}, 2)
	check.call(empty.ok and a.apply_native_texture_packet(empty.packet, retire_a).ok
		and a_table.keys() == ["main"] and is_same(a_table.main, held_main)
		and a_native.refs == 0 and dropped_a == [a_initial.id, a_native.id]
		and b_native.refs == 2 and b_table.has("native_alias") and dropped_b.is_empty(),
		"Empty native frame retires only its device's native allocation after both aliases depart")
	# A full device reset retires all its actual device resources as a group,
	# rather than double-invoking callbacks; stale held entries cannot be rebound.
	var borrowed := a.bind_owned_entry(auxiliary, "kept_history", held_main, retire_a)
	a.reset_device_bindings()
	check.call(borrowed and is_same(a_table, a.render_entries()) and a_table.is_empty() and auxiliary.is_empty()
		and a.current_packet() == null and not a.apply_native_texture_packet(first.packet, retire_a).ok
		and not a.bind_owned_entry(a_table, "stale", held_main, retire_a)
		and not a.bind_owned_entry(a_table, "stale_native", a_native, retire_a)
		and a.register_texture("fresh", 1, 1, source, "", retire_a).ok
		and a_table.fresh.id > a_native.id
		and a.bind_owned_entry(auxiliary, "new_history", a_table.fresh, retire_a)
		and dropped_a == [a_initial.id, a_native.id]
		and b_table.has(key) and dropped_b.is_empty(),
		"Whole-device reset keeps the borrowed table, invalidates held entries/stream and never reuses numeric IDs")


static func _test_packet_abi_budget(check: Callable) -> void:
	var stream := TextureCapture.new()
	var source := UntypedFrameSource.new()
	var missing := stream.capture(RefCounted.new(), {})
	source.count = "0"
	var count_type := stream.capture(source, {})
	source.count = TexturePacket.MAX_TEXTURE_DESCRIPTORS + 1
	var count_limit := stream.capture(source, {})
	source.count = 1
	source.width = "1"
	var dimension_type := stream.capture(source, {})
	@warning_ignore("integer_division")
	source.width = TexturePacket.MAX_FRAME_RGBA_BYTES / 4 + 1
	var byte_limit := stream.capture(source, {})
	check.call(not missing.ok and not count_type.ok and not count_limit.ok and not dimension_type.ok
		and not byte_limit.ok and source.reads == 0,
		"Missing, malformed or over-limit ABI descriptors cannot manufacture an empty packet or read backing bytes")
	source.width = 1
	source.pixels = "not bytes"
	check.call(not stream.capture(source, {}).ok and source.reads == 1,
		"Malformed source payload cannot publish a packet even when descriptor shape fits")
	var duplicate_host := IndexedFrameSource.new()
	var duplicate := {"hash": "repeat", "width": 512, "height": 512, "pixels": PackedByteArray()}
	duplicate.pixels.resize(1024 * 1024)
	duplicate_host.rows.resize(129)
	duplicate_host.rows.fill(duplicate)
	var duplicate_stream := TextureCapture.new()
	var over := duplicate_stream.capture(duplicate_host, {}, 1)
	duplicate_host.rows.resize(128)
	var allowed := duplicate_stream.capture(duplicate_host, {}, 1)
	check.call(not over.ok and allowed.ok and allowed.uploaded == 1 and duplicate_host.reads == 2
		and allowed.packet.names().size() == 1,
		"ABI total byte limit counts even duplicate descriptors, while a legal complete packet reads their shared content once")


# Both independent renderer instances consume a complete owner-thread capture,
# not a host/lease object. The old packet is held while the actual source
# changes, and every failed capture/application preserves the previous view.
static func _test_immutable_packet(check: Callable, vulkan: bool) -> void:
	var host := IndexedFrameSource.new()
	var stream := TextureCapture.new()
	var red := _row(10)
	var green := _row(11)
	var red_key: String = "img_" + red.hash
	var green_key: String = "img_" + green.hash
	var aliases := {red.hash: PackedStringArray(["current", "old_alias"])}
	host.rows = [red, red] # duplicate compatible descriptor must read just once
	var first := stream.capture(host, aliases, 1)
	check.call(first.ok and first.uploaded == 1 and host.reads == 1,
		"Owner texture packet deduplicates complete same-key descriptors before transfer")
	if not first.ok: return
	var one: UrgalRenderTexturePacket = first.packet
	var original: PackedByteArray = red.pixels.duplicate()
	var pixels: PackedByteArray = one.copy_rgba8(red_key)
	pixels[0] = (int(pixels[0]) + 1) % 256
	red.pixels[0] = (int(red.pixels[0]) + 2) % 256 # adversarial source buffer reuse
	check.call(one.native_frame_index() == 1 and one.sequence() == 1 and one.entry(red_key).is_read_only()
		and is_same(one.entry(red_key), one.entry("current")) and not one.entry(red_key).has("rgba8")
		and one.copy_rgba8(red_key) == original and one.copy_rgba8("current") == original,
		"Packet owns detached immutable pixels; neither host reuse nor inspection copy can change its aliases")
	red.pixels = original
	var a: UrgalSiglusGodotRenderer = ProductionRenderer.new() if vulkan else ReferenceRenderer.new()
	var b: UrgalSiglusGodotRenderer = ProductionRenderer.new() if vulkan else ReferenceRenderer.new()
	if vulkan:
		if not a.set_backend_mode("rd_vulkan").ok or not b.set_backend_mode("rd_vulkan").ok:
			check.call(false, "Independent packet consumers initialized their real local devices")
			a.dispose_rd(); b.dispose_rd(); return
	check.call(a.bind_native_texture_stream(stream.source()) and b.bind_native_texture_stream(stream.source())
		and a.apply_native_texture_packet(one).ok and b.apply_native_texture_packet(one).ok,
		"Two independent renderer consumers apply one complete packet")
	check.call(is_same(a._textures[red_key], a._textures["current"])
		and is_same(b._textures[red_key], b._textures["current"])
		and not is_same(a._textures[red_key], b._textures[red_key])
		and is_same(a._textures[red_key].packet_record, b._textures[red_key].packet_record)
		and host.reads == 1,
		"Consumers share no renderer bindings but do share the exact immutable native payload")
	# A later packet retains the same immutable backing without another host
	# transfer, while names and each renderer's local lease evolve separately.
	host.frame_index = 2
	var retained := stream.capture(host, {red.hash: PackedStringArray(["current"])}, 2)
	check.call(retained.ok and retained.uploaded == 0 and is_same(retained.packet.entry(red_key), one.entry(red_key))
		and a.apply_native_texture_packet(retained.packet).ok and not a._textures.has("old_alias")
		and b._textures.has("old_alias"), "Same content and different aliases create no transfer or shared binding mutation")
	var before := host.reads
	var thread := Thread.new()
	var started := thread.start(func() -> Dictionary: return stream.capture(host, {}, 2))
	var denied: Dictionary = thread.wait_to_finish() if started == OK else {"ok": true}
	check.call(not denied.ok and host.reads == before, "Foreign thread cannot sample the native owner host")
	# Bind neither stale nor foreign owner data; a fresh local source cannot
	# impersonate the already-active packet stream.
	var other := TextureCapture.new()
	var foreign := other.capture(host, {}, 2)
	check.call(foreign.ok and not a.apply_native_texture_packet(foreign.packet).ok
		and not a.apply_native_texture_packet(one).ok and not a.bind_native_texture_stream(other.source())
		and not a.replace_native_texture_frame(host, {}).ok,
		"Stale, foreign or implicitly replaced stream cannot mutate an active consumer")
	host.frame_index = 3
	host.rows = [green]
	var second := stream.capture(host, {green.hash: PackedStringArray(["current"])}, 3)
	check.call(second.ok and second.uploaded == 1 and a.apply_native_texture_packet(second.packet).ok
		and not a._textures.has(red_key) and b._textures.has(red_key),
		"Fresh owner frame updates one consumer without changing the still-retained other frame")
	if second.ok:
		var old := b.execute_draw_plan(_plan(["current"], red.hash))
		var now := a.execute_draw_plan(_plan(["current"], green.hash))
		check.call(old.ok and old.rgba8 == red.pixels and now.ok and now.rgba8 == green.pixels,
			"Both independent renderers consume their exact held frame after source advancement")
		if vulkan and now.ok:
			var previous_capture := a.get_last_frame_capture()
			var previous_backend := a.get_last_execution_backend()
			var foreign_plan := _plan(["current"], green.hash)
			var wrong_thread := Thread.new()
			var wrong_started := wrong_thread.start(func() -> bool:
				return (not a.execute_draw_plan(foreign_plan).ok
					and not a.register_texture("foreign_thread", 1, 1, PackedByteArray([1,2,3,255])).ok))
			var wrong_denied: bool = wrong_thread.wait_to_finish() if wrong_started == OK else false
			check.call(wrong_denied and is_same(a.get_last_frame_capture(), previous_capture)
				and a.get_last_execution_backend() == previous_backend
				and not a._textures.has("foreign_thread"),
				"Real local renderer rejects foreign-thread draw before altering the accepted capture or device bindings")
	# Truly independent second-thread CPU consumer can consume the same packet
	# after source advancement, even when the original stream denies host access.
	var delivery := Thread.new()
	var source_token := stream.source()
	var delivery_started := delivery.start(func() -> Dictionary:
		var consumer := ReferenceRenderer.new()
		if not consumer.bind_native_texture_stream(source_token) or not consumer.apply_native_texture_packet(one).ok:
			return {"ok": false}
		return consumer.execute_draw_plan(_plan(["current"], red.hash)))
	var across: Dictionary = delivery.wait_to_finish() if delivery_started == OK else {"ok": false}
	check.call(across.ok and across.get("rgba8") == red.pixels,
		"Cross-thread consumer receives immutable held pixels without invoking the original host")
	# Failure after partial data and ambiguous aliases must not publish even
	# the valid part or advance the packet sequence. Host frame changes before
	# or within capture are rejected rather than mislabeled as that generation.
	var known: Dictionary = a._textures.duplicate()
	var replacement_host := IndexedFrameSource.new()
	replacement_host.frame_index = 4
	replacement_host.rows = [green]
	check.call(not stream.capture(replacement_host, {}, 4).ok and replacement_host.reads == 0,
		"An existing capture epoch cannot silently switch to another native host")
	host.frame_index = 2
	check.call(not stream.capture(host, {}, 2).ok and not stream.capture(host, {}, -1).ok,
		"Known native owner generation cannot roll back or become unlabeled in the same stream")
	var invalid := _row(12)
	invalid.pixels = PackedByteArray([1])
	host.rows = [_row(13), invalid]
	host.frame_index = 4
	var bad := stream.capture(host, {}, 4)
	host.rows = [red, green]
	var ambiguous := stream.capture(host, {red.hash: PackedStringArray(["same"]), green.hash: PackedStringArray(["same"])}, 4)
	var wrong_dim := green.duplicate()
	wrong_dim.width = 4
	host.rows = [wrong_dim]
	var dimensions := stream.capture(host, {}, 4)
	host.rows = [red]
	var before_drift := host.reads
	var stale_frame := stream.capture(host, {}, 3)
	host.drift_on_read = true
	var drifting := stream.capture(host, {}, 4)
	host.drift_on_read = false
	check.call(not bad.ok and not ambiguous.ok and not dimensions.ok and not stale_frame.ok
		and not drifting.ok and host.reads == before_drift + 1 and a._textures == known,
		"Partial, ambiguous, mismatched and generation-torn captures publish no packet or bindings")
	# Empty is a complete new frame; it retires only native bindings. Clear
	# explicitly replaces the capture epoch and rejects an old packet.
	a.register_solid_texture("ordinary", 1, 1, Color.WHITE)
	host.rows = []
	var empty := stream.capture(host, {}, host.frame_index)
	check.call(empty.ok and empty.packet.sequence() == 4 and a.apply_native_texture_packet(empty.packet).ok
		and a._textures.keys() == ["ordinary"], "Only successful captures advance and empty packet retires native names alone")
	a.clear_textures()
	check.call(not a.apply_native_texture_packet(one).ok and a._textures.is_empty()
		and a.bind_native_texture_stream(other.source()) and a.apply_native_texture_packet(foreign.packet).ok,
		"Clear ends the stream epoch; only an explicitly rebound owner can publish again")
	a.dispose_rd(); b.dispose_rd()


static func run(check: Callable, vulkan: bool) -> void:
	_test_shared_bindings(check)
	_test_packet_abi_budget(check)
	_test_immutable_packet(check, vulkan)
	var host := FrameSource.new()
	var engine := EngineScript.new()
	engine.core_host = host
	if not vulkan:
		engine.renderer = ReferenceRenderer.new()
	else:
		var ready := engine.renderer.set_backend_mode("rd_vulkan")
		check.call(bool(ready.ok), "Siglus texture residency test initialized the real RD backend")
		if not ready.ok:
			return
	var equal_frames := 0
	var residency_ok := true
	var max_bindings := 0
	var max_rd_buffers := 0
	var stale_reads := 0
	for i in 33:
		# Return to an evicted image in the final iteration. 'current' deliberately
		# keeps a stable NAME when the content ID changes.
		var row := _row(i % 32)
		var h := String(row.hash)
		var keys := ["img_" + h, "reallive_" + h, "avg32_" + h, "current"]
		host.rows = [row]
		var res := engine._sync_render_ir_textures(_plan(keys, h))
		if not res.ok:
			residency_ok = false
			break
		residency_ok = residency_ok and int(res.uploaded) == 1
		var bindings: Dictionary = engine.renderer._textures
		max_bindings = maxi(max_bindings, bindings.size())
		residency_ok = residency_ok and bindings.size() == keys.size()
		for key: String in keys:
			residency_ok = residency_ok and is_same(bindings.get(key), bindings.get(keys[0]))
			var frame := engine.renderer.execute_draw_plan(_plan([key], h))
			if frame.get("ok", false) and frame.rgba8 == row.pixels:
				equal_frames += 1
		var before := host.reads
		engine._sync_render_ir_textures(_plan(keys, h))
		stale_reads += host.reads - before
		if vulkan:
			max_rd_buffers = maxi(max_rd_buffers, engine.renderer._rd_backend._tex_rids.size())
	check.call(equal_frames == 33 * 4, "Every alias renders the current native pixels, including after a revisit")
	check.call(residency_ok and (not vulkan or max_rd_buffers == 1),
		"Only this frame's logical names, one shared CPU payload and one physical GPU buffer stay live")
	check.call(host.reads == 33 and stale_reads == 0, "Unchanged frames transfer nothing; a retired image is reacquired")

	# Same physical content; names appear, rotate and disappear independently.
	var hf := String(host.rows[0].hash)
	var canonical := "img_" + hf
	var churn_ok := true
	var base_reads := host.reads
	for aliases: Array in [["A"], ["B"], [], ["A", "B"], ["B"], ["A"], []]:
		var transfer := engine._sync_render_ir_textures(_plan(aliases, hf))
		churn_ok = churn_ok and transfer.ok and engine.renderer._textures.size() == 1 + aliases.size()
		for alias: String in ["A", "B"]:
			churn_ok = churn_ok and engine.renderer._textures.has(alias) == aliases.has(alias)
	check.call(churn_ok and host.reads == base_reads, "Alias churn on a retained backing drops spent names without reacquiring pixels")
	engine._sync_render_ir_textures(_plan(["replacement"], hf))
	var old_entry: Dictionary = engine.renderer._textures[canonical]
	var before_rid: RID
	var recorder := RetirementRecorder.new()
	if not vulkan:
		engine.renderer._rd_backend = recorder
	else:
		before_rid = engine.renderer._rd_backend._ensure_tex_rid(canonical, engine.renderer._textures)
	engine.renderer.register_texture("replacement", 8, 4, _row(7).pixels)
	var kept := engine.renderer.execute_draw_plan(_plan([canonical], hf))
	var replaced := engine.renderer.execute_draw_plan(_plan(["replacement"], hf))
	var keeps_rid: bool = (before_rid == engine.renderer._rd_backend._ensure_tex_rid(canonical, engine.renderer._textures)
		if vulkan else recorder.retired == 0)
	if not vulkan:
		engine.renderer._rd_backend = null
	check.call(is_same(old_entry, engine.renderer._textures[canonical]) and keeps_rid
		and kept.get("rgba8") == host.rows[0].pixels and replaced.get("rgba8") == _row(7).pixels,
		"Replacing one name preserves the original backing, RID and pixels under its other names")
	# Reclaim replacement as native so the empty-frame check leaves only 'ordinary'.
	engine._sync_render_ir_textures(_plan(["replacement"], hf))
	# A malformed replacement must not partially install its good first view.
	var known: Dictionary = engine.renderer._textures.duplicate()
	var bad := _row(35)
	bad.pixels = PackedByteArray([0])
	host.rows = [_row(34), bad]
	var failed := engine._sync_render_ir_textures(_plan([], ""))
	check.call(not failed.ok and known == engine.renderer._textures, "Rejected lease leaves all previous bindings intact")
	engine.renderer.register_texture("ordinary", 8, 4, _row(2).pixels)
	host.rows = []
	var empty := engine._sync_render_ir_textures(_plan([], ""))
	check.call(empty.ok and engine.renderer._textures.keys() == ["ordinary"], "Empty frame retires native images only")
	if vulkan:
		check.call(engine.renderer._rd_backend._tex_rids.is_empty(), "Empty frame released the final native RID")
	engine.renderer.clear_textures()
	host.rows = [_row(0)]
	var reload := engine._sync_render_ir_textures(_plan(["current"], _row(0).hash))
	check.call(reload.ok and engine.renderer._textures.has("current"), "Renderer clear followed by the same lease reloads it")
	_test_emote_feedback(check, engine, host, vulkan)
	_test_emote_missing_materials(check, vulkan)
	_test_projected_clip(check, vulkan)
	engine.renderer.dispose_rd()
	print("[Siglus texture residency] frames=%d/132 peak_bindings=%d peak_RD_buffers=%s transfer_reads=%d" % [
		equal_frames, max_bindings, str(max_rd_buffers) if vulkan else "not_run", host.reads])

# Native E-mote normally composes to an offscreen texture, then the main pass
# draws it. Its previous-frame input is tex0:null, not a newly leased source.
static func _emote_command(right: float, keys: Dictionary, feedback: bool) -> Dictionary:
	var vertices: Array = []
	for point: Vector2 in [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1),
			Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		vertices.append_array([point.x, point.y, point.x, point.y,
			(point.x + 1.0) / 2.0, (1.0 - point.y) / 2.0, 1, 1, 1, 1,
			0, -1, -1, right, 1, 1, 0, 0])
	return {"kind": "emote_sprite", "pass_name": "emote_compose_7", "render_target": "rt_emote_7",
		"blend_state": {"blend": "Normal"}, "depth_state": {}, "texture_keys": keys,
		"uniforms": {"is_feedback": feedback, "vertices": vertices}}


static func _test_emote_feedback(check: Callable, engine: UrgalSiglusEngine, host: FrameSource, vulkan: bool) -> void:
	const TARGET := "rt_emote_7"
	const FEEDBACK := "__emote_feedback_rt_emote_7"
	var a := _row(8)
	var b := _row(28)
	var split: PackedByteArray = b.pixels.duplicate()
	for y in 4:
		for x in 4:
			var offset := (y * 8 + x) * 4
			for ch in 4:
				split[offset + ch] = a.pixels[offset + ch]
	var prev: Dictionary = {}
	for step in 3:
		var cmds: Array = []
		if step < 2:
			var source: Dictionary = a if step == 0 else b
			host.rows = [source]
			cmds.append(_emote_command(1, {"tex0": "material", "image_hash": source.hash}, false))
		else:
			host.rows = [] # Feedback outlives the native material.
		if step > 0:
			cmds.append(_emote_command(0 if step == 1 else 1, {"tex0": null}, true))
		var plan := _plan([TARGET], "")
		plan.passes.push_front({"name": "emote_compose_7", "render_target": TARGET,
			"target_size": [8, 4], "clear_color": [0, 0, 0, 0], "commands": cmds})
		var lease := engine._sync_render_ir_textures(plan)
		var valid: Dictionary = engine.renderer.build_rd_pass_descriptors(plan)
		check.call(lease.get("ok", false) and valid.ok, "Native E-mote material/nullable feedback IR accepted at frame %d" % step)
		if not lease.get("ok", false) or not valid.ok:
			return
		if step > 0:
			var packed: Dictionary = engine.renderer._pack_emote_sprite_rd_params(8, 4, cmds.back(), 0, engine.renderer._textures, TARGET)
			check.call(not packed.get("skip", true) and packed.get("tex_key") == FEEDBACK
				and is_same(prev, engine.renderer._textures.get(FEEDBACK)), "E-mote binds the previous frame after native lease replacement")
		var expected: PackedByteArray = a.pixels if step == 0 else split
		if vulkan:
			var result: Dictionary = engine.renderer.execute_draw_plan(plan)
			check.call(result.get("execution_backend") == "rd_vulkan" and result.get("rgba8") == expected,
				"E-mote Vulkan: A, then left A over B, then feedback-only reproduces the split (%d)" % step)
		else:
			# Validate input packing and ownership on headless; don't simulate GPU draw acceptance.
			engine.renderer.register_texture(TARGET, 8, 4, expected, FEEDBACK)
		var current: Dictionary = engine.renderer._textures.get(TARGET, {})
		check.call(not current.is_empty() and is_same(current, engine.renderer._textures.get(FEEDBACK))
			and current.get("rgba8") == expected and not is_same(current, prev),
			"Composition publishes one new shared target/feedback backing")
		if current.is_empty():
			return
		if vulkan:
			var rd: Object = engine.renderer._rd_backend
			var target_id: RID = rd._ensure_tex_rid(TARGET, engine.renderer._textures)
			check.call(target_id.is_valid() and target_id == rd._ensure_tex_rid(FEEDBACK, engine.renderer._textures)
				and (prev.is_empty() or not rd._tex_rids.has(prev.id)),
				"Composition retires its previous GPU allocation and both current names share one RID")
		prev = current


# Records dispatch routing, never pretends to render pixels. Vulkan CI repeats
# the same absent-color/stencil cases against an actual local RenderingDevice.
class EmoteDispatchRecorder:
	extends RefCounted
	var buffers := {}
	var stages := []
	func initialize() -> Dictionary: return {"ok": true}
	func begin_frame_batch(_aggregate: bool) -> bool: return true
	func finish_frame_batch() -> void: pass
	func get_batch_stats() -> Dictionary: return {}
	func get_device_name() -> String: return "record-only"
	func invalidate_texture(_key: int) -> void: pass
	func create_rt_buffer(data: PackedByteArray) -> RID:
		var id := rid_from_int64(rid_allocate_id())
		buffers[id] = data
		return id
	func create_stencil_buffer(_w: int, _h: int, _ref: int) -> RID: return create_rt_buffer(PackedByteArray())
	func readback_rt_buffer(id: RID) -> PackedByteArray: return buffers[id]
	func free_rt_buffer(id: RID) -> void: buffers.erase(id)
	func dispatch_emote_sprite(_rt: RID, _w: int, _h: int, key: String, _t: Dictionary,
			_verts: PackedFloat32Array, params: PackedFloat32Array, _st: RID = RID()) -> Dictionary:
		stages.append([int(params[6]), int(params[7]), key]); return {"ok": true}


static func _test_emote_missing_materials(check: Callable, vulkan: bool) -> void:
	var renderer := UrgalSiglusGodotRenderer.new()
	var recorder := EmoteDispatchRecorder.new()
	if not vulkan:
		renderer._rd_backend = recorder
	renderer.register_texture("present", 8, 4, _row(9).pixels)
	var feedback := _emote_command(1, {"tex0": null}, true)
	var first := renderer._pack_emote_sprite_rd_params(8, 4, feedback, 0, {}, "fresh_target")
	check.call(first.ok and first.get("skip", false), "Unavailable history on a new E-mote target is a valid empty draw")
	feedback.uniforms.is_feedback = false
	var missing := renderer._pack_emote_sprite_rd_params(8, 4, feedback, 0, {}, "fresh_target")
	check.call(not missing.ok, "A null ordinary E-mote material is not empty target history")
	for absent in [0, 1, 2, -1]: # -1 is the complete positive control.
		recorder.stages.clear()
		var cmd := _emote_command(1, {"tex0": "absent_color" if absent == 0 else "present"}, false)
		cmd.render_target = "swapchain"
		cmd.depth_state = {"stencil_initial_reference": 254, "stencil_final_reference": 255}
		var groups := []
		for phase in [2, 1, 1]:
			groups.append({"phase": phase, "sources": [{"tex0": "absent_mask" if absent == phase else "present",
				"vertices": cmd.uniforms.vertices}]})
		cmd.uniforms.stencil_groups = groups
		var plan := {"schema_version": 1, "logical_size": [8, 4], "passes": [{"name": "emote_compose_7",
			"render_target": "swapchain", "clear_color": [0, 0, 0, 0], "commands": [cmd]}]}
		var result := renderer.execute_draw_plan(plan)
		if absent >= 0:
			check.call(not result.ok and ("absent_color" if absent == 0 else "absent_mask") in result.get("error", "")
				and renderer.get_last_frame_capture().is_empty(), "Missing E-mote layer refuses frame; no fabricated color/stencil at phase %d" % absent)
		else:
			check.call(result.ok and (vulkan or recorder.stages == [[1,254,"present"],[1,255,"present"],
				[2,255,"present"],[3,255,"present"]]), "Complete E-mote inputs preserve two phase references, clamping and final color order")
		check.call(vulkan or recorder.buffers.is_empty(), "E-mote released frame and stencil resources (missing layer %d)" % absent)
	if vulkan:
		renderer.dispose_rd()


static func _test_projected_clip(check: Callable, vulkan: bool) -> void:
	var renderer := UrgalSiglusGodotRenderer.new()
	var recorder := EmoteDispatchRecorder.new()
	if not vulkan:
		renderer._rd_backend = recorder
	var row := _row(9)
	renderer.register_texture("ink", 8, 4, row.pixels)
	# Deliberately empty model clip: old manual IR must keep its original
	# behavior. The explicit native marker selects the target-pixel clip.
	var cmd := _emote_command(-2.0, {"tex0": "ink"}, false)
	cmd.render_target = "swapchain"
	var scissor := {"left": 2, "top": 1, "right": 6, "bottom": 3}
	cmd["scissor_rect"] = scissor
	var old := renderer._pack_emote_sprite_rd_params(8, 4, cmd, 0, renderer._textures)
	check.call(old.ok and old.params[12] == 0.0, "Legacy E-mote IR still uses its model clip")
	cmd.uniforms["target_clip_projected"] = true
	var projected := renderer._pack_emote_sprite_rd_params(8, 4, cmd, 0, renderer._textures)
	check.call(projected.ok and projected.params.slice(8, 13) == PackedFloat32Array([2, 1, 6, 3, 1]), "Native projected clip packs exact target pixels")
	for bad: Variant in [null, {"left": -1, "top": 0, "right": 6, "bottom": 3}, {"left": 0, "top": 0, "right": 9, "bottom": 4}, {"left": 3, "top": 0, "right": 2, "bottom": 4}, {"left": 4294967296, "top": 0, "right": 4294967300, "bottom": 4}]:
		cmd["scissor_rect"] = bad
		var rejected := renderer._pack_emote_sprite_rd_params(8, 4, cmd, 0, renderer._textures)
		check.call(not rejected.ok, "Malformed or out-of-bounds projected clip refuses: %s" % str(bad))
	cmd["scissor_rect"] = {"left": 0, "top": 0, "right": 0, "bottom": 0}
	var empty := renderer._pack_emote_sprite_rd_params(8, 4, cmd, 0, renderer._textures)
	check.call(empty.ok and empty.skip, "Empty projected clip issues no draw")
	cmd["scissor_rect"] = scissor
	cmd.uniforms["target_clip_projected"] = "true"
	check.call(not renderer._pack_emote_sprite_rd_params(8, 4, cmd, 0, renderer._textures).ok,
		"Projected clip space marker must be bool")
	cmd.uniforms["target_clip_projected"] = true
	var plan := {"schema_version": 1, "logical_size": [8, 4], "passes": [{"name": "emote_compose_7",
		"render_target": "swapchain", "clear_color": [0, 0, 0, 0], "commands": [cmd]}]}
	var result := renderer.execute_draw_plan(plan)
	var expected := PackedByteArray(); expected.resize(8 * 4 * 4)
	for y in range(1, 3):
		for x in range(2, 6):
			for c in 4:
				var off := (y * 8 + x) * 4 + c
				expected[off] = row.pixels[off]
	check.call(result.ok and (result.rgba8 == expected if vulkan else recorder.stages.size() == 1),
		"Projected E-mote color clip matches exact target rectangle")
	cmd.uniforms.erase("target_clip_projected")
	result = renderer.execute_draw_plan(plan)
	if vulkan:
		var zero := PackedByteArray(); zero.resize(8 * 4 * 4)
		check.call(result.ok and result.rgba8 == zero, "Manual E-mote clip is not silently reinterpreted")
	cmd.uniforms["target_clip_projected"] = true
	cmd["scissor_rect"] = {"left": 2, "top": 0, "right": 8, "bottom": 4}
	cmd.depth_state = {"stencil_initial_reference": 1, "stencil_final_reference": 2}
	var inner := {"tex0": "ink", "vertices": cmd.uniforms.vertices,
		"scissor_rect": {"left": 1, "top": 0, "right": 7, "bottom": 4}}
	var outer := {"tex0": "ink", "vertices": cmd.uniforms.vertices,
		"scissor_rect": {"left": 2, "top": 1, "right": 4, "bottom": 3}}
	cmd.uniforms["stencil_groups"] = [{"phase": 1, "sources": [inner]}, {"phase": 2, "sources": [outer]}]
	recorder.stages.clear()
	result = renderer.execute_draw_plan(plan)
	expected.fill(0)
	for y in 4:
		for x in range(2, 7):
			if y >= 1 and y < 3 and x < 4: continue
			for c in 4:
				var off := (y * 8 + x) * 4 + c
				expected[off] = row.pixels[off]
	check.call(result.ok and (result.rgba8 == expected if vulkan else recorder.stages == [[1, 1, "ink"], [2, 2, "ink"], [3, 2, "ink"]]),
		"Projected clip is independent for inner mask, outer mask and destination")
	inner.scissor_rect = {"left": 0, "top": 0, "right": 0, "bottom": 0}
	recorder.stages.clear()
	result = renderer.execute_draw_plan(plan)
	expected.fill(0)
	check.call(result.ok and (result.rgba8 == expected if vulkan else recorder.stages == [[2, 2, "ink"], [3, 2, "ink"]]),
		"Empty stencil source preserves reference progression without issuing a draw")
	outer.erase("scissor_rect")
	result = renderer.execute_draw_plan(plan)
	check.call(not result.ok, "Projected stencil source cannot omit its scissor")
	if vulkan: renderer.dispose_rd()
