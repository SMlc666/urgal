@abstract
extends RefCounted

## Profile-owned whole-page presentation. The controller owns only the
## prepare/activate boundary; this page owns the art, blend and heartbeat.
@abstract func bind_atlas(renderer: HySurfaceRenderer) -> bool
@abstract func capture_source(renderer: HySurfaceRenderer, codec: Object) -> void
@abstract func advance(delta: float) -> bool
@abstract func fading() -> bool
@abstract func depart(dst: UrgalSurface) -> void
@abstract func paint(dst: UrgalSurface) -> bool
