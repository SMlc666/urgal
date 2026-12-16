extends SceneTree

## Read-only offline adapter through Urgal's existing codec and scene decoder.
## Only aggregate metadata leaves the tool; never mounts or launches the engine.
const Inventory = preload("res://tools/sr_runtime_observer/sr01_checkpoint_inventory.gd")
const Batch = preload("res://tools/sr_runtime_observer/sr01_ordinary_wait_batch.gd")
const PIN := "30eee69612687ca0a649660f2ed9521bc682fce2c156c97c380b2784ae945871"
var _archive: HyPackVFSProvider
var _scene: HySceneTable


func _resolve(alias: String) -> Dictionary:
	var rec := _scene.resolve(alias)
	if rec.is_empty():
		return {}
	var sid: int = rec.script_id
	# Resolution stays in security-reviewed archive index, not filesystem names.
	if sid < 1 or sid > 9999:
		return {}
	var vm := Inventory.decode(_archive.read_entry_bounded("scr%04d" % sid, Inventory.MAX_IMAGE), sid)
	if vm == null:
		return {}
	var pc: int = rec.start_pc
	if pc == 0:
		pc = int(vm.functions[0].entry_pc)
	return {"vm": vm, "pc": pc}


func _failed(code: String) -> void:
	printerr("SR01_CHECKPOINT_INVENTORY=NOT_RUN ", code)
	quit(2)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var actor_tail := args.size() == 2 and args[1] == "--a01-actor-tail"
	var ordinary_detail := args.size() == 2 and args[1] == "--a01-ordinary-batch-detail"
	var ordinary_batch := ordinary_detail or (args.size() == 2 and args[1] == "--a01-ordinary-batch")
	if (args.size() != 1 and not actor_tail and not ordinary_batch) or args[0].get_file() != "Script.pak" or not args[0].is_absolute_path():
		_failed("args")
		return
	var file := FileAccess.open(args[0], FileAccess.READ)
	if file == null or file.get_length() > 8 * 1024 * 1024 or FileAccess.get_sha256(args[0]) != PIN:
		_failed("archive_pin")
		return
	file.close()
	_archive = HyPackVFSProvider.new()
	if not _archive.open(args[0]) or _archive.get_entry_count() != 186:
		_failed("archive_index")
		return
	var raw := _archive.read_entry_bounded("Scene", 16 * 1024)
	_scene = HySceneTable.new()
	if raw.size() < 8 or raw.decode_u32(0) != raw.size() - 8 \
			or raw.decode_u32(4) * 32 != raw.size() - 8 or not _scene.parse_bytes(raw) \
			or _scene.entries_ordered.size() != raw.decode_u32(4) or _scene.size() != _scene.entries_ordered.size():
		_failed("scene_index")
		return
	for i in range(_scene.size()):
		if raw.decode_u16(8 + i * 32) != 32:
			_failed("scene_shape")
			return
	if ordinary_batch:
		var a01 := _resolve("a01")
		if a01.is_empty() or a01.vm.script_id != 1 or FileAccess.get_sha256(args[0]) != PIN:
			_failed("ordinary_batch_seed")
			return
		var batch := Batch.pinned_a01_plan(a01.vm, true)
		if FileAccess.get_sha256(args[0]) != PIN:
			_failed("archive_changed")
			return
		print("SR01_ORDINARY_BATCH=", JSON.stringify(batch if ordinary_detail else Batch.public_summary(batch)))
		quit()
		return
	if actor_tail:
		var a01 := _resolve("a01")
		if a01.is_empty() or a01.vm.script_id != 1 or FileAccess.get_sha256(args[0]) != PIN:
			_failed("actor_tail_seed")
			return
		print("SR01_ROUTE_SKELETON=", JSON.stringify(Inventory.route_skeleton(a01.vm, 1162)))
		quit()
		return
	var reviews: Array = []
	for alias in ["a01", "a02", "a03"]:
		var start := _resolve(alias)
		if start.is_empty():
			_failed("fixed_scene_seed")
			return
		var plan := Inventory.walk(start.vm, start.pc, _resolve)
		var scripts := {}
		scripts[start.vm.script_id] = true
		scripts[plan.frontier.script] = true
		for row in plan.opportunities:
			scripts[row.script] = true
		var summary := Inventory.summarize(plan.opportunities)
		summary["seed_script"] = start.vm.script_id
		summary["seed_pc"] = start.pc
		summary["seed_role"] = "opening" if alias == "a01" else "independent_index_seed"
		summary["statically_visited_script_count"] = scripts.size()
		summary["frontier"] = plan.frontier
		reviews.append(summary)
	if FileAccess.get_sha256(args[0]) != PIN:
		_failed("archive_changed")
		return
	print("SR01_CHECKPOINT_INVENTORY=", JSON.stringify(
		{"coverage": "UNKNOWN", "coverage_credit": "NONE", "evidence": "OFFLINE_OPPORTUNITIES_ONLY", "seeds": reviews}))
	quit()
