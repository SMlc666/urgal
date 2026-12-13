extends SceneTree

const Provider = preload("res://engines/kogado_hy/hypack_provider.gd")
const Surface = preload("res://addons/urgal_core/render/urgal_surface.gd")


func _initialize() -> void:
	var pak := OS.get_environment("SR_OPENING_WAIT_PAK")
	var output := OS.get_environment("SR_OPENING_WAIT_OUTPUT")
	var archive := Provider.new()
	if pak.get_file() != "SR.pak" or output.is_empty() or FileAccess.file_exists(output) or not archive.open(pak):
		quit(2)
		return
	var matches := 0
	for entry in archive.list_entries():
		if entry.to_lower() == "wait":
			matches += 1
	if matches != 1:
		quit(2)
		return
	# Decode only raw original SR.pak's authored Wait; don't start or sample
	# an Urgal game, construct a scene, or use a rendered port frame here.
	var surface := Surface.from_bytes(archive.read_entry("Wait"))
	if surface == null or not surface.is_valid() or surface.image.get_size() != Vector2i(240, 352):
		quit(2)
		return
	quit(0 if surface.image.save_png(output) == OK else 2)
