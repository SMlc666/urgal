extends RichTextEffect

var bbcode := "native_fade"
var _source_ref: WeakRef


func follow_host_message(sprite: RefCounted) -> void:
	if _source_ref == null or _source_ref.get_ref() != sprite:
		_source_ref = weakref(sprite)


func _process_custom_fx(char_fx: CharFXTransform) -> bool:
	var fade_ms := maxf(0.0, float(char_fx.env.get("fade_ms", 0.0)))
	if fade_ms <= 0.0:
		return true
	var interval_ms := maxf(0.0, float(char_fx.env.get("interval_ms", 0.0)))
	var char_start_ms := float(char_fx.relative_index) * interval_ms
	# Labels can be rebuilt mid-message; use the HostSprite's reveal
	# timeline while it still exists, without retaining the source sprite.
	var source: Variant = _source_ref.get_ref() if _source_ref != null else null
	var elapsed_ms := float(source.message_elapsed_ms) if source != null else char_fx.elapsed_time * 1000.0
	var char_elapsed_ms := elapsed_ms - char_start_ms
	char_fx.color.a *= clampf(char_elapsed_ms / fade_ms, 0.0, 1.0)
	return true
