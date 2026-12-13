extends SceneTree
func _initialize() -> void:
	var p := UrgalKogadoHyEngine.new()
	p.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	if p.boot(OS.get_environment("URGAL_SR_DIR")) != OK:
		quit(2)
		return
	var longest := 0
	var over := 0
	for x in p.scene_table.entries_ordered:
		var n := String(x.alias).to_ascii_buffer().size()
		longest = maxi(n, longest)
		if n >= 16:
			over += 1
	print("aliases=",p.scene_table.size()," max=",longest," over=",over)
	quit(0 if p.scene_table.size() > 0 else 1)
