# Urgal architecture

Standalone Entis uses AdvPlayer and its authored CSX and media implementation.
The shared Android platform helpers and CP932 table are staged with
`python3 tools/prepare_entis.py`; the project does not duplicate the Urgal
runtime or register a second engine adapter.

The unified application composes the Entis adapter in
`engines/entis_gls/entis_engine.gd`. Its hosted shell delegates rendering and
scheduling to the same AdvPlayer. Title-specific resource naming and trace
observations are isolated in `engines/entis_gls/profiles`.

`tests/test_entis_hosted_player.gd` uses a true synthetic Cotopha source file
to exercise the unified launcher, VM entry, viewport commands, saving and
return to the launcher. Standalone import is covered by
`tests/android_import_smoke.gd` in this project.
