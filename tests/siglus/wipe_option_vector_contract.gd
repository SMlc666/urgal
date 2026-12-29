extends SceneTree

const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")

func _initialize() -> void:
	var failures := []
	var raw := {"option": [5, 1], "random_seed": 1234567}
	var ordinary := Renderer._pack_wipe_option_vectors(200, raw)
	if not ordinary.ok or ordinary.values != PackedFloat32Array([5, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]):
		failures.append("ordinary options were contaminated by mask seed")
	var effect := [0.125, 0.75, 0.25, 0.5]
	var with_effect := {"option": range(16), "effect_option3": effect}
	for kind: int in [220, 221, 230, 231, 240, 241, 242, 243, 901]:
		var native := Renderer._pack_wipe_option_vectors(kind, with_effect)
		if (not native.ok or native.values.slice(0, 12) != PackedFloat32Array(range(12))
				or native.values.slice(12) != PackedFloat32Array(effect)):
			failures.append("native WIPE option vectors changed for type %d" % kind)
		if Renderer._pack_wipe_option_vectors(kind, raw).ok:
			failures.append("missing native constant vector was accepted for type %d" % kind)
	for bad: Array in [[1.0, 0.0], [1.0, 0.0, "0", 0.0], [INF, 0.0, 0.0, 0.0], [1e100, 0.0, 0.0, 0.0]]:
		if Renderer._pack_wipe_option_vectors(242, {"option": [], "effect_option3": bad}).ok:
			failures.append("malformed native effect was accepted")
	if Renderer._pack_wipe_option_vectors(230, {"option": [], "effect_option3": [0.0, 0.0, 1.0, 0.0]}).ok:
		failures.append("degenerate mosaic cell was accepted")
	if Renderer._pack_wipe_option_vectors(40, with_effect).ok:
		failures.append("mask generator was given a compositor-only parameter vector")
	for message: String in failures:
		push_error(message)
	if failures.is_empty():
		print("[OK] native Siglus WIPE constants remain typed, finite, owner-supplied and limited to the intended families")
	quit(failures.size())
