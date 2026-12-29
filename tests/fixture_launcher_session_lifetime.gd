extends RefCounted
## Real Siglus adapter + generated native test core. The original player's
## visibility_changed is synchronous during retirement; no fake shutdown.
const Host := preload("res://scenes/urgal_main.tscn")
const CHAIN := [{"id": "cas", "enabled": true}]
const BOUNDS := Rect2(2, 3, 64, 48)

class SwitchingTick extends UrgalSiglusEngine:
	var on_tick: Callable
	var outgoing_result: Dictionary
	func host_tick(delta: float) -> Dictionary:
		if not on_tick.is_valid():
			return super.host_tick(delta)
		var action := on_tick
		on_tick = Callable()
		action.call()
		return outgoing_result

var _host: UrgalLauncher
var _tree: SceneTree
var _audio: RefCounted
var _dir: String
var _mock := ProjectSettings.globalize_path("res://native/build/liburgal_mock_core.so")
var _expected_bypass: Dictionary
var _checks := 0
var _faults := PackedStringArray()

func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_faults.append(label)

func _ordinary() -> UrgalEngine:
	var engine := UrgalSiglusEngine.new()
	engine.core_library_override = _mock
	return engine

func _switching_tick() -> UrgalEngine:
	var engine := SwitchingTick.new()
	engine.core_library_override = _mock
	return engine

func _boot(id: String, filtered := false) -> Dictionary:
	var res := _host.boot_game_dir(_dir.path_join(id), "", {}, CHAIN if filtered else [], BOUNDS)
	if res.ok:
		_audio.watch((_host.active_engine as UrgalSiglusEngine)._audio_player)
	return res

func _boot_when_old_player_is_hidden(id: String, filtered := false) -> Dictionary:
	var observed := {}
	_host.active_player.visibility_changed.connect(func() -> void:
		observed.assign(_boot(id, filtered))
		if observed.ok:
			observed["engine"] = _host.active_engine, CONNECT_ONE_SHOT)
	return observed

func _external_stop_then_boot() -> void:
	_check(_boot("a").ok, "A boots through the native ABI")
	var old_compositor := _host.compositor
	var observed := _boot_when_old_player_is_hidden("c", true)
	_host.stop_game()
	_check(bool(observed.get("ok")), "A separate stop can launch C from its retiring player's signal")
	var c := _host.active_engine as UrgalSiglusEngine
	var p := _host.active_player
	var filter := _host.post_filter_host
	var alive := is_instance_valid(p) and p.is_inside_tree() and filter != null and not filter.is_bypassed()
	_check(alive, "Retiring A cannot remove C's player or filter")
	_check(c != null and _host.compositor == c.compositor and _host.compositor != old_compositor
		and old_compositor.is_queued_for_deletion() and old_compositor.get_parent() == null,
		"Retiring A cannot clear C's separately committed compositor")
	if not alive:
		_host.stop_game() # Tidy the legacy red run before its detached player is freed.
	await _tree.process_frame
	await _tree.process_frame
	_check(_host.active_engine == c and c != null and c.get_runtime_status().core_active
		and is_instance_valid(p) and p.is_inside_tree() and _host.post_filter_host == filter,
		"C survives deferred deletion with its active core and filter")
	_host.stop_game()
	_check(_host.vfs == null and _host.input_bus == null and _host.audio_clock == null and _host.save_sandbox == null
		and _host.active_player == null and _host.active_patches.is_empty() and _host.get_post_filter_status() == _expected_bypass,
		"Stop retires all queries together; no old save or input service remains")

func _failed_candidate() -> void:
	_check(_boot("c", true).ok, "Start an independently filtered C")
	var c := _host.active_engine
	var p := _host.active_player
	var filter := _host.post_filter_host
	var compositor := _host.compositor
	var compositor_count := _host.get_children().filter(func(child): return child is UrgalLayerCompositor).size()
	_host.registry.register_engine("siglus", func() -> UrgalEngine:
		var missing := _ordinary() as UrgalSiglusEngine
		missing.core_library_override += ".missing"
		return missing)
	_check(not _boot("b", true).ok and _host.active_engine == c and p.is_inside_tree()
		and _host.post_filter_host == filter and not filter.is_bypassed(), "Failed candidate retires only its own filter")
	_check(_host.compositor == compositor and c.compositor == compositor and not compositor.is_queued_for_deletion()
		and _host.get_children().filter(func(child): return child is UrgalLayerCompositor).size() == compositor_count,
		"Failed candidate cannot retire the current compositor or leak its own")
	_host.registry.register_engine("siglus", _ordinary)
	_host.stop_game()

func _overlapping_launch() -> void:
	_check(_boot("a").ok, "Start A for candidate replacement")
	var old_compositor := _host.compositor
	var nested := _boot_when_old_player_is_hidden("c")
	_check(_boot("b").ok and not bool(nested.get("ok", true)) and nested.get("error") == ERR_BUSY,
		"Only the outer launch commits; overlapping launch returns busy")
	_check(_host.active_engine != null and _host.active_engine.game_dir == _dir.path_join("b")
		and _host.active_player.is_inside_tree() and _host.vfs == _host.active_engine.vfs
		and _host.save_sandbox == _host.active_engine.save_sandbox and _host.compositor == _host.active_engine.compositor
		and _host.compositor != old_compositor and old_compositor.is_queued_for_deletion(),
		"All live services and the player belong to B")
	if nested.get("engine") != null:
		nested.engine.shutdown() # Tidy the orphan in a legacy red run.
	_host.stop_game()

func _late_results() -> void:
	for stale: Dictionary in [{"quit": true}, {"error": "old error"}]:
		_host.registry.register_engine("siglus", _switching_tick)
		_check(_boot("a").ok, "Start A with an observable tick")
		var ticked := _host.active_engine as SwitchingTick
		var next := {}
		ticked.outgoing_result = stale
		ticked.on_tick = func() -> void:
			_host.registry.register_engine("siglus", _ordinary)
			next.assign(_boot("b"))
		_host._process(0.016)
		_check(next.get("ok", false) and _host.active_engine != null and _host.active_engine.game_dir == _dir.path_join("b")
			and _host.active_player.is_inside_tree() and _host.status_label.text != "old error",
			"The old tick cannot retire or report against its successor: " + str(stale.keys()))
		_host.stop_game()

	# A -> error -> stop may launch B during the stop itself, after A's tick.
	_host.registry.register_engine("siglus", _switching_tick)
	_check(_boot("a").ok, "Start the outgoing error fixture")
	var failing := _host.active_engine as SwitchingTick
	failing.on_tick = func() -> void: pass
	failing.outgoing_result = {"error": "outgoing failure"}
	_host.registry.register_engine("siglus", _ordinary)
	var next := _boot_when_old_player_is_hidden("b")
	_host._process(0.016)
	_check(next.ok and _host.active_engine != null and _host.active_engine.game_dir == _dir.path_join("b")
		and _host.status_label.text != "outgoing failure", "A replacement started during error cleanup owns the status")
	_host.stop_game()

func _host_lifetime() -> void:
	_check(_boot("c", true).ok, "Start a filtered session before host retirement")
	var retained := _host.active_engine as UrgalSiglusEngine
	var old_compositor := _host.compositor
	_tree.root.remove_child(_host)
	_check(_host.active_engine == null and not retained.is_booted and retained.core_host == null
		and retained.compositor == null and old_compositor.is_queued_for_deletion() and old_compositor.get_parent() == null,
		"Leaving the tree retires the native core and its compositor even while an outside reference exists")
	if _host.active_engine != null:
		_host.stop_game() # Tidy a legacy red run before freeing its player.
	_tree.root.add_child(_host)
	_check(_boot("b").ok and _host.active_player.is_inside_tree(), "A reattached idle host can start fresh")
	retained = _host.active_engine as UrgalSiglusEngine
	var final_compositor := _host.compositor
	_host.queue_free()
	await _tree.process_frame
	await _tree.process_frame
	_check(not retained.is_booted and retained.core_host == null and retained.compositor == null
		and not is_instance_valid(final_compositor), "Freeing the host never leaves a live native instance or compositor")

func run(tree: SceneTree, tmp: String, audio: RefCounted) -> bool:
	_tree = tree
	_dir = tmp.path_join("lifetime")
	_audio = audio
	_host = Host.instantiate()
	_host.save_root = _dir.path_join("saves")
	_tree.root.add_child(_host)
	_host.registry.register_engine("siglus", _ordinary)
	for id: String in ["a", "b", "c"]:
		var path := _dir.path_join(id)
		DirAccess.make_dir_recursive_absolute(path)
		var marker := FileAccess.open(path.path_join("Scene.pck"), FileAccess.WRITE)
		marker.store_string("generated")
		marker.close()
	var no_filters := UrgalPostFilterHost.new()
	_expected_bypass = no_filters.get_status()
	no_filters.free()
	_check(_host.get_post_filter_status() == _expected_bypass, "Idle status preserves all bypass fields")
	_check(_host.post_filter_host == null and _host.vfs == null and _host.save_sandbox == null,
		"Idle launcher has no presentation or writable previous installation")
	await _external_stop_then_boot()
	_failed_candidate()
	_overlapping_launch()
	_late_results()
	await _host_lifetime()
	for problem: String in _faults:
		push_error(problem)
	print("Launcher session ownership: %d checks; failures=%d" % [_checks, _faults.size()])
	return _faults.is_empty()
