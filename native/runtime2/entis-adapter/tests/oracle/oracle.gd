extends SceneTree
const Bytecode = preload("res://csx_bytecode.gd")
func _initialize() -> void:
	var parser = Bytecode.new()
	var file = FileAccess.open("res://cases.tsv", FileAccess.READ)
	var i := 0
	while not file.eof_reached():
		var line := file.get_line()
		if line.is_empty():
			continue
		var fields := line.split("\t", true)
		var bytes := fields[1].hex_decode()
		var result: Dictionary = parser.validate_image(bytes, int(fields[0]))
		if result.get("ok", false):
			print("CSXCASE\t%d\t%s\t%s" % [i, JSON.stringify(Array(result["instruction_starts"])), JSON.stringify(result["conststr_references"])])
		else:
			print("CSXCASE\t%d\t%s" % [i, result["error"]])
		i += 1
	quit()
