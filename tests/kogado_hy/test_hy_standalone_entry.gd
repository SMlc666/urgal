extends SceneTree

## No commercial assets or environment variables required.
const Entry = preload("res://apps/kogado_hy/standalone.gd")
const Scene = preload("res://scenes/main.tscn")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := PackedStringArray(["--unused", "--game-dir=/a game/SR=1"])
	if Entry.resolve_game_dir(args, "wrong", "wrong") != "/a game/SR=1" \
			or Entry.resolve_game_dir([], "first", "second") != "first" \
			or Entry.resolve_game_dir([], "", "fallback") != "fallback" \
			or Entry.resolve_game_dir([], "", "") != "":
		push_error("Standalone CLI/environment precedence changed")
		quit(1)
		return
	var player := Scene.instantiate() as KogadoHyMainPlayer
	if player == null:
		push_error("Standalone scene must use the shared KogadoHyMainPlayer")
		quit(1)
		return
	root.add_child(player)
	var ok := player.engine.vfs == player.vfs and player.engine.input_bus == player.input_bus \
		and player.engine.audio_clock == player.clock and player.engine.save_sandbox == player.saves \
		and player.framebuffer.logical_size == Entry.VIEWPORT_SIZE \
		and player.framebuffer.surface.get_width() == 640 and player.framebuffer.surface.get_height() == 480 \
		and not player.engine.is_booted and player.get_child_count() == 3
	player.free()
	if not ok:
		push_error("Standalone scene must own one bound player without booting from ambient test state")
		quit(1)
		return
	print("[PASS] Kogado Hy standalone: CLI precedence, shared player, services and 640x480 framebuffer")
	quit(0)
