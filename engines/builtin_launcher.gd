extends UrgalLauncher

## Application composition root. Shared launcher/model code has no concrete
## engine dependencies. Register only install metadata until an adapter
## is selected. Engine scripts still ship in the normal all-resources export.
const HyProbe := preload("res://engines/kogado_hy/installation_probe.gd")
const EntisProbe := preload("res://engines/entis_gls/installation_probe.gd")
const SiglusProbe := preload("res://engines/siglus/installation_probe.gd")
const EthornellProbe := preload("res://engines/ethornell/installation_probe.gd")


func _register_engines() -> void:
	_register_builtin("kogado_hy", "res://engines/kogado_hy/hy_engine.gd", HyProbe.probe_game_dir)
	_register_builtin("entis_gls", "res://engines/entis_gls/entis_engine.gd", EntisProbe.probe_game_dir)
	_register_builtin("siglus", "res://engines/siglus/siglus_engine.gd", SiglusProbe.probe_game_dir)
	_register_builtin("ethornell", "res://engines/ethornell/ethornell_engine.gd", EthornellProbe.probe_game_dir)


func _register_builtin(id: String, script_path: String, probe: Callable) -> void:
	var factory := func() -> UrgalEngine:
		var implementation := load(script_path) as Script
		return implementation.new() as UrgalEngine if implementation != null and implementation.can_instantiate() else null
	registry.register_engine(id, factory, probe)


func _create_folder_grants() -> UrgalAndroidTreeGrant:
	# Keep the URI and grant already persisted by existing unified APKs.
	return UrgalAndroidTreeGrant.new("user://entis-source.cfg")
