extends "res://engines/kogado_hy/hy_page_wipe.gd"

## Drive the same production wipe without depending on host speed or sleeps.
var usec := 1000000


func now_usec() -> int:
	return usec


func advance(player: KogadoHyMainPlayer, delta: float, wall_usec: int = -1) -> void:
	usec += wall_usec if wall_usec >= 0 else ceili(maxf(0.0, delta) * 1000000.0)
	player._process(delta)
