class_name UrgalInspector
extends CanvasLayer

## Cross-engine F12 Runtime Inspector overlay for Urgal.
## Displays active engine ID, VFS mount count, audio clock position, and latency offset slider.

var target_engine: UrgalEngine = null
var _panel: PanelContainer = null
var _info_label: Label = null
var _offset_label: Label = null


func _ready() -> void:
	layer = 100
	visible = false
	_build_ui()


func attach_engine(eng: UrgalEngine) -> void:
	target_engine = eng
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_F12:
			visible = not visible
			if visible:
				_refresh()


func _process(_delta: float) -> void:
	if visible:
		_refresh()


func _refresh() -> void:
	if _info_label == null:
		return
	if target_engine == null:
		_info_label.text = "Urgal Inspector | No active engine"
		return
	var st := target_engine.get_runtime_status()
	var mounts := target_engine.vfs.get_mount_count() if target_engine.vfs != null else 0
	var clock_sec := target_engine.audio_clock.get_time_sec() if target_engine.audio_clock != null else 0.0
	_info_label.text = "Engine: %s | Booted: %s\nVFS Mounts: %d | Clock: %.3fs\nGameDir: %s" % [
		str(st.get("engine_id", "none")),
		str(st.get("booted", false)),
		mounts,
		clock_sec,
		str(st.get("game_dir", "")),
	]


func _on_offset_changed(val: float) -> void:
	if target_engine != null and target_engine.audio_clock != null:
		target_engine.audio_clock.calibration_offset_sec = val / 1000.0
	if _offset_label != null:
		_offset_label.text = "Audio Offset: %d ms" % int(round(val))


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.position = Vector2(16, 16)
	_panel.custom_minimum_size = Vector2(460, 150)
	add_child(_panel)

	var vbox := VBoxContainer.new()
	_panel.add_child(vbox)

	var title := Label.new()
	title.text = "Urgal Runtime Inspector (F12)"
	vbox.add_child(title)

	_info_label = Label.new()
	_info_label.text = "Initializing..."
	vbox.add_child(_info_label)

	_offset_label = Label.new()
	_offset_label.text = "Audio Offset: 0 ms"
	vbox.add_child(_offset_label)

	var slider := HSlider.new()
	slider.min_value = -200.0
	slider.max_value = 200.0
	slider.step = 1.0
	slider.value = 0.0
	slider.value_changed.connect(_on_offset_changed)
	vbox.add_child(slider)
