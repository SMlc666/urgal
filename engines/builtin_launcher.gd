extends UrgalLauncher

## Application composition root. Shared launcher/model code has no concrete
## engine dependencies. New engines register here, not in launcher control flow.
func _register_engines() -> void:
	registry.register_engine("kogado_hy", func() -> UrgalEngine: return UrgalKogadoHyEngine.new())
	registry.register_engine("entis_gls", func() -> UrgalEngine: return UrgalEntisGlsEngine.new())
	registry.register_engine("siglus", func() -> UrgalEngine: return UrgalSiglusEngine.new())
	registry.register_engine("ethornell", func() -> UrgalEngine: return UrgalEthornellEngine.new())


func _create_folder_grants() -> UrgalAndroidTreeGrant:
	# Keep the URI and grant already persisted by existing unified APKs.
	return UrgalAndroidTreeGrant.new("user://entis-source.cfg")
