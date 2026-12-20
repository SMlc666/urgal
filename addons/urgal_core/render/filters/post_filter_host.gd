class_name UrgalPostFilterHost
extends Control

## Engine-agnostic host screen output layer for UrgalLauncher.
## - Empty filter chain (or all nodes disabled / degraded): zero-overhead direct
##   pass-through with no extra SubViewport allocated.
## - Active filter chain: wraps the hosted engine player inside a SubViewportContainer
##   (preserving touch/pointer input forwarding) and renders the multi-pass
##   UrgalPostFilterChain output directly on top of the game bounds.

const Chain := preload("res://addons/urgal_core/render/filters/post_filter_chain.gd")

var _engine: UrgalEngine = null
var _player: Control = null
var _player_home: Node = null
var _bounds := Rect2(Vector2.ZERO, Vector2(1280, 720))
var _chain_config: Array[Dictionary] = []

var _container: SubViewportContainer = null
var _source_vp: SubViewport = null
var _chain: Chain = null
var _output_rect: TextureRect = null
var _last_status: Dictionary = {
	"active_nodes": PackedStringArray(),
	"skipped_nodes": [],
	"pass_count": 0,
	"output_size": Vector2i.ZERO,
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


func attach(engine: UrgalEngine, player: Control, player_home: Node, chain_config: Array, bounds: Rect2) -> Dictionary:
	detach()
	_engine = engine
	_player = player
	_player_home = player_home
	_bounds = _sanitize_bounds(bounds)
	return set_chain(chain_config)


func set_chain(chain_config: Array) -> Dictionary:
	_chain_config.clear()
	var has_enabled := false
	for item: Variant in chain_config:
		if item is Dictionary:
			var copy := (item as Dictionary).duplicate(true)
			_chain_config.append(copy)
			if bool(copy.get("enabled", true)):
				has_enabled = true

	if not has_enabled or _engine == null or not is_instance_valid(_player):
		_teardown_pipeline_and_restore_player()
		_last_status = {
			"active_nodes": PackedStringArray(),
			"skipped_nodes": [],
			"pass_count": 0,
			"output_size": Vector2i(int(_bounds.size.x), int(_bounds.size.y)),
			"has_active_filters": false,
			"bypassed": true,
		}
		if _engine != null and is_instance_valid(_player):
			_engine.layout_mobile_player(_bounds)
		return get_status()

	_ensure_pipeline()
	var sz := Vector2i(maxi(1, int(round(_bounds.size.x))), maxi(1, int(round(_bounds.size.y))))
	_container.position = _bounds.position
	_container.size = _bounds.size
	_source_vp.size = sz
	_output_rect.position = _bounds.position
	_output_rect.size = _bounds.size

	if _player.get_parent() != _source_vp:
		if _player.get_parent() != null:
			_player.reparent(_source_vp, false)
		else:
			_source_vp.add_child(_player)
	_engine.layout_mobile_player(Rect2(Vector2.ZERO, Vector2(sz)))

	var status := _chain.configure(_chain_config, _source_vp.get_texture(), sz)
	if not bool(status.get("has_active_filters", false)):
		# Every configured filter node failed to compile/load: degrade cleanly
		# back to zero-overhead direct pass-through instead of showing a black screen.
		_teardown_pipeline_and_restore_player()
		status["bypassed"] = true
		_last_status = status
		if _engine != null and is_instance_valid(_player):
			_engine.layout_mobile_player(_bounds)
		return get_status()

	_output_rect.texture = _chain.output_texture
	_output_rect.show()
	status["bypassed"] = false
	_last_status = status
	return get_status()


func layout_bounds(bounds: Rect2) -> void:
	_bounds = _sanitize_bounds(bounds)
	if _engine == null or not is_instance_valid(_player):
		return
	if is_bypassed():
		_engine.layout_mobile_player(_bounds)
		return
	var sz := Vector2i(maxi(1, int(round(_bounds.size.x))), maxi(1, int(round(_bounds.size.y))))
	_container.position = _bounds.position
	_container.size = _bounds.size
	_source_vp.size = sz
	_output_rect.position = _bounds.position
	_output_rect.size = _bounds.size
	_engine.layout_mobile_player(Rect2(Vector2.ZERO, Vector2(sz)))
	if _chain != null:
		_chain.set_input(_source_vp.get_texture(), sz)
		_output_rect.texture = _chain.output_texture


func detach() -> void:
	_teardown_pipeline_and_restore_player()
	_engine = null
	_player = null
	_player_home = null
	_chain_config.clear()
	_last_status = {
		"active_nodes": PackedStringArray(),
		"skipped_nodes": [],
		"pass_count": 0,
		"output_size": Vector2i.ZERO,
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
	_container.stretch = true
	_container.mouse_filter = MOUSE_FILTER_PASS
	add_child(_container)

	_source_vp = SubViewport.new()
	_source_vp.name = "FilterSourceViewport"
	_source_vp.disable_3d = true
	_source_vp.transparent_bg = false
	_source_vp.handle_input_locally = false
	_source_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_container.add_child(_source_vp)

	_chain = Chain.new()
	_chain.name = "FilterPassChain"
	add_child(_chain)

	_output_rect = TextureRect.new()
	_output_rect.name = "FilterOutputRect"
	_output_rect.mouse_filter = MOUSE_FILTER_IGNORE
	_output_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_output_rect.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_output_rect)


func _teardown_pipeline_and_restore_player() -> void:
	visible = false
	mouse_filter = MOUSE_FILTER_IGNORE
	if is_instance_valid(_player) and is_instance_valid(_player_home):
		if _player.get_parent() != _player_home:
			if _player.get_parent() != null:
				_player.reparent(_player_home, false)
			else:
				_player_home.add_child(_player)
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


static func _sanitize_bounds(bounds: Rect2) -> Rect2:
	return Rect2(bounds.position, Vector2(maxf(1.0, bounds.size.x), maxf(1.0, bounds.size.y)))
