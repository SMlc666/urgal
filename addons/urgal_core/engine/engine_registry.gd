class_name UrgalEngineRegistry
extends RefCounted

## The shelf ID identifies a save namespace, not necessarily the patch family
## or content root. Resolve those through the selected adapter for every UI.
class Installation:
	var detection: Dictionary
	var engine: UrgalEngine
	var root := ""
	var patch_target := ""


var _factories: Dictionary = {}
var _probes: Dictionary = {}


## A light probe supplies the same detection Dictionary as the engine.
## A replacement factory without one gets its own instance-based probe.
func register_engine(engine_id: String, factory: Callable, probe: Callable = Callable()) -> void:
	_factories[engine_id] = factory
	if probe.is_valid():
		_probes[engine_id] = probe
	else:
		_probes.erase(engine_id)

func list_engine_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for k in _factories.keys():
		out.append(str(k))
	out.sort()
	return out

func create_engine(engine_id: String) -> UrgalEngine:
	if not _factories.has(engine_id):
		return null
	var cb: Callable = _factories[engine_id]
	return cb.call() as UrgalEngine

func detect_game(game_dir: String) -> Dictionary:
	var best := {
		"matched": false, "engine_id": "", "confidence": 0.0,
		"game_id": "", "title": "", "details": {}, "candidates": []
	}
	var candidates: Array = []
	for eid in list_engine_ids():
		var eng: UrgalEngine = null
		var res: Dictionary
		if _probes.has(eid):
			var probe: Callable = _probes[eid]
			res = probe.call(game_dir)
		else:
			eng = create_engine(eid)
			if eng == null:
				continue
			res = eng.probe_game_dir(game_dir)
		res["engine_id"] = eid
		candidates.append(res)
		if bool(res.get("matched", false)) and float(res.get("confidence", 0.0)) > float(best["confidence"]):
			best["matched"] = true
			best["engine_id"] = eid
			best["confidence"] = float(res.get("confidence", 0.0))
			best["game_id"] = str(res.get("game_id", eid))
			best["title"] = str(res.get("title", eng.get_engine_name() if eng != null else eid))
			best["details"] = res.get("details", {})
	best["candidates"] = candidates
	return best


func locate_installation(path: String) -> Installation:
	var located := Installation.new()
	located.detection = detect_game(path)
	if located.detection.matched:
		# Use a fresh instance for hosting, independent of the probe instances.
		located.engine = create_engine(located.detection.engine_id)
		if located.engine != null:
			located.root = located.engine.installation_root(path)
			located.patch_target = located.engine.patch_target_id(located.detection)
	return located


## Directory recognition may run on a worker. A direct/main-thread
## inspection verifies runtime admission too; the mobile library defers
## only that final capability check until its worker has joined.
func inspect_mobile_directory(path: String, verify_runtime := true) -> Dictionary:
	var matched: UrgalEngine
	var matched_factory := ""
	for eid: String in list_engine_ids():
		var candidate := create_engine(eid)
		if candidate == null or not candidate.matches_mobile_directory(path):
			continue
		if matched != null:
			return {"ok": false, "reason": "这个文件夹中有多款游戏。请单独选择其中一款游戏的目录。"}
		matched = candidate
		matched_factory = eid
	if matched == null:
		return {"ok": false, "reason": "没有找到可在移动端打开的游戏。请确认文件已解压，并选择游戏的主目录。"}
	var result := matched.validate_mobile_directory(path)
	if bool(result.get("ok", false)):
		if verify_runtime:
			var capability := _check_mobile_runtime(matched)
			if not bool(capability.get("ok", false)):
				return capability
		else:
			# Preserve the registered factory even for custom adapters whose
			# reported engine identity differs from their registry key.
			result["runtime_factory"] = matched_factory
		result["engine_id"] = matched.get_engine_id()
	return result


func _check_mobile_runtime(engine: UrgalEngine) -> Dictionary:
	if OS.get_thread_caller_id() != OS.get_main_thread_id() or engine == null:
		return {"ok": false, "reason": "无法检查此引擎的移动端运行条件。"}
	return engine.mobile_runtime_capability()


func verify_mobile_runtime(factory_id: String) -> Dictionary:
	# Do not load any engine script/native library from a worker, nor
	# instantiate unrelated adapters for a selected runtime capability.
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		return {"ok": false, "reason": "无法检查此引擎的移动端运行条件。"}
	return _check_mobile_runtime(create_engine(factory_id))


func configure_mobile_library(library: Control) -> void:
	for eid: String in list_engine_ids():
		var engine := create_engine(eid)
		if engine != null:
			engine.install_mobile_library_options(library)
