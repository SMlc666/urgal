class_name UrgalPostFilterHost
extends Control

## Engine-agnostic host screen output layer for UrgalLauncher.
## - Empty filter chain (or no compilable enabled nodes): zero-overhead direct
##   pass-through; engine player mounts directly under UrgalLauncher with no
##   SubViewport allocated.
## - Active filter chain: pre-creates the SubViewportContainer + SubViewport +
##   mount Control BEFORE eng.start_hosted() so the player is mounted once from
##   birth with ZERO reparent() and ZERO spurious _exit_tree() shutdowns.
## - Provides transform_host_input() to map root-viewport pointer/touch events
##   into source-viewport local coordinates for engines using host_input().

const Chain := preload("res://addons/urgal_core/render/filters/post_filter_chain.gd")

var _engine: UrgalEngine = null
var _player: Control = null
var _bounds := Rect2(Vector2.ZERO, Vector2(1280, 720))
var _chain_config: Array[Dictionary] = []

var _container: SubViewportContainer = null
var _source_vp: SubViewport = null
var _player_mount: Control = null
var _chain: Chain = null
var _output_rect: TextureRect = null
var _last_status: Dictionary = {
	"active_nodes": PackedStringArray(),
	"skipped_nodes": [],
	"pass_count": 0,
	"output_size": Vector2i.ZERO,
	"used_vram_bytes": 0,
	"vram_budget_bytes": Chain.DEFAULT_VRAM_BUDGET_BYTES,
	"has_active_filters": false,
	"bypassed": true,
}


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	visible = false
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)


func is_bypassed() -> bool:
	return _container == null


func get_status() -> Dictionary:
	return _last_status.duplicate(true)


## Must be called BEFORE eng.start_hosted() so the engine mounts its player
## directly into the final render container without ever calling reparent().
func prepare_mount_parent(chain_config: Array, bounds: Rect2, fallback_parent: Control) -> Control:
	detach()
	_bounds = _sanitize_bounds(bounds)
	_chain_config.clear()
	for item: Variant in chain_config:
		if item is Dictionary:
			_chain_config.append((item as Dictionary).duplicate(true))

	if not Chain.has_enabled_nodes(_chain_config) or not Chain.can_compile_any(_chain_config):
		_last_status = {
			"active_nodes": PackedStringArray(),
			"skipped_nodes": [],
			"pass_count": 0,
			"output_size": Vector2i(int(_bounds.size.x), int(_bounds.size.y)),
			"used_vram_bytes": 0,
			"vram_budget_bytes": Chain.DEFAULT_VRAM_BUDGET_BYTES,
			"has_active_filters": false,
			"bypassed": true,
		}
		return fallback_parent

	_ensure_pipeline()
	var sz := _bounds_pixel_size(_bounds)
	_container.position = _bounds.position
	_container.size = _bounds.size
	_source_vp.size = sz
	_player_mount.position = Vector2.ZERO
	_player_mount.size = Vector2(sz)
	_output_rect.position = _bounds.position
	_output_rect.size = _bounds.size
	_output_rect.hide()
	return _player_mount


## Called immediately after eng.start_hosted() succeeds to bind the multi-pass
## filter chain to the already-mounted player's SubViewport. Never reparents.
func activate_mounted(engine: UrgalEngine, player: Control, bounds: Rect2) -> Dictionary:
	_engine = engine
	_player = player
	_bounds = _sanitize_bounds(bounds)

	if is_bypassed() or _engine == null or not is_instance_valid(_player):
		if _engine != null and is_instance_valid(_player):
			_engine.layout_mobile_player(_bounds)
		return get_status()

	var sz := _bounds_pixel_size(_bounds)
	var disp_sz := _display_pixel_size(_bounds)
	_container.position = _bounds.position
	_container.size = _bounds.size
	_source_vp.size = sz
	_player_mount.size = Vector2(sz)
	_output_rect.position = _bounds.position
	_output_rect.size = _bounds.size
	_engine.layout_mobile_player(Rect2(Vector2.ZERO, Vector2(sz)))

	var status := _chain.configure(_chain_config, _source_vp.get_texture(), sz, disp_sz)
	return _sync_output_from_chain(status)


func layout_bounds(bounds: Rect2) -> void:
	_bounds = _sanitize_bounds(bounds)
	if _engine == null or not is_instance_valid(_player):
		return
	if is_bypassed():
		_engine.layout_mobile_player(_bounds)
		return
	var sz := _bounds_pixel_size(_bounds)
	var disp_sz := _display_pixel_size(_bounds)
	_container.position = _bounds.position
	_container.size = _bounds.size
	_source_vp.size = sz
	_player_mount.size = Vector2(sz)
	_output_rect.position = _bounds.position
	_output_rect.size = _bounds.size
	_engine.layout_mobile_player(Rect2(Vector2.ZERO, Vector2(sz)))
	if _chain != null:
		_chain.set_input(_source_vp.get_texture(), sz, disp_sz)
		_sync_output_from_chain(_chain.get_status())


func _on_chain_output_changed(status: Dictionary) -> void:
	_sync_output_from_chain(status)


func _sync_output_from_chain(status: Dictionary) -> Dictionary:
	if _output_rect == null or _chain == null:
		return get_status()
	var st := status.duplicate(true)
	if not bool(st.get("has_active_filters", false)):
		# All nodes failed/degraded at runtime (e.g. VRAM budget or size limit):
		# hide filter output overlay and let SubViewportContainer render the
		# raw source SubViewport directly — zero reparent(), zero black screen.
		_output_rect.texture = null
		_output_rect.hide()
		st["bypassed"] = false
		st["degraded_passthrough"] = true
	else:
		_output_rect.texture = _chain.output_texture
		_output_rect.show()
		st["bypassed"] = false
		st["degraded_passthrough"] = false
	_last_status = st
	return get_status()


## Translates root-viewport pointer/touch coordinates into the wrapped
## SubViewport's local coordinate space so host_input() engines align accurately
## under safe-area offsets and display scaling.
func transform_host_input(event: InputEvent) -> InputEvent:
	if is_bypassed() or _source_vp == null or event == null:
		return event
	var scale_ratio := Vector2(
		float(_source_vp.size.x) / maxf(1.0, _bounds.size.x),
		float(_source_vp.size.y) / maxf(1.0, _bounds.size.y)
	)
	if event is InputEventMouse:
		var ev := event.duplicate() as InputEventMouse
		var local_pos := (ev.position - _bounds.position) * scale_ratio
		ev.position = local_pos
		ev.global_position = local_pos
		return ev
	if event is InputEventScreenTouch:
		var ev := event.duplicate() as InputEventScreenTouch
		ev.position = (ev.position - _bounds.position) * scale_ratio
		return ev
	if event is InputEventScreenDrag:
		var ev := event.duplicate() as InputEventScreenDrag
		ev.position = (ev.position - _bounds.position) * scale_ratio
		return ev
	return event


## Tears down the filter pipeline cleanly. Call AFTER engine.shutdown() (or on
## failed boot rollback) so the engine retires its player without reparenting.
func detach() -> void:
	visible = false
	mouse_filter = MOUSE_FILTER_IGNORE
	if _chain != null:
		_chain.clear()
		if _chain.get_parent() != null:
			_chain.get_parent().remove_child(_chain)
		_chain.queue_free()
		_chain = null
	if _output_rect != null:
		if _output_rect.get_parent() != null:
			_output_rect.get_parent().remove_child(_output_rect)
		_output_rect.queue_free()
		_output_rect = null
	if _container != null:
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
		_container = null
		_source_vp = null
		_player_mount = null
	_engine = null
	_player = null
	_chain_config.clear()
	_last_status = {
		"active_nodes": PackedStringArray(),
		"skipped_nodes": [],
		"pass_count": 0,
		"output_size": Vector2i.ZERO,
		"used_vram_bytes": 0,
		"vram_budget_bytes": Chain.DEFAULT_VRAM_BUDGET_BYTES,
		"has_active_filters": false,
		"bypassed": true,
	}


func _ensure_pipeline() -> void:
	visible = true
	mouse_filter = MOUSE_FILTER_PASS
	if _container != null:
		return
	_container = SubViewportContainer.new()
	_container.name = "FilterSourceContainer"
	_container.stretch = false
	_container.mouse_filter = MOUSE_FILTER_PASS
	add_child(_container)

	_source_vp = SubViewport.new()
	_source_vp.name = "FilterSourceViewport"
	_source_vp.disable_3d = true
	_source_vp.transparent_bg = false
	_source_vp.handle_input_locally = false
	_source_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_container.add_child(_source_vp)

	_player_mount = Control.new()
	_player_mount.name = "FilterPlayerMount"
	_player_mount.mouse_filter = MOUSE_FILTER_PASS
	_player_mount.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_source_vp.add_child(_player_mount)

	_chain = Chain.new()
	_chain.name = "FilterPassChain"
	_chain.output_changed.connect(_on_chain_output_changed)
	add_child(_chain)

	_output_rect = TextureRect.new()
	_output_rect.name = "FilterOutputRect"
	_output_rect.mouse_filter = MOUSE_FILTER_IGNORE
	_output_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_output_rect.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_output_rect)


func _display_pixel_size(bounds: Rect2) -> Vector2i:
	var scale := Vector2.ONE
	if is_inside_tree() and get_viewport() != null:
		var xf_scale := get_viewport().get_final_transform().get_scale()
		if xf_scale.x > 0.01 and xf_scale.y > 0.01:
			scale = xf_scale
	return Vector2i(
		maxi(1, int(round(bounds.size.x * scale.x))),
		maxi(1, int(round(bounds.size.y * scale.y)))
	)


static func _bounds_pixel_size(bounds: Rect2) -> Vector2i:
	return Vector2i(maxi(1, int(round(bounds.size.x))), maxi(1, int(round(bounds.size.y))))


static func _sanitize_bounds(bounds: Rect2) -> Rect2:
	return Rect2(bounds.position, Vector2(maxf(1.0, bounds.size.x), maxf(1.0, bounds.size.y)))
