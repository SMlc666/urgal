# Original X11 presentation diagnostic (not a comparison)

`opening_x11_diagnostic.probe(window, expected_black=None)` is for a
separate bounded worker on the already owned original fixture. It accepts
the verified direct-root client or verified Wine desktop/client lineage.
It checks stacking and samples root → app → root over one authenticated
X11 connection. The short server grab prevents other clients from changing
stacking between these queries; a caller must run this serially under a
worker timeout and never during timed evidence capture.

Use the explicit `surface-virtual-desktop` mode on the existing owner-only
manual opening workflow. It starts only the owned native fixture, checks
Start and sends one guarded click, then probes at most eight black samples
at the PE/cursor-proven first wait plus at most four at other positions.
No screenshot, identifier, digest or authority leaves the probe. Fixed
counts are logged as `OPENING_SURFACE=<phase>:<result>:<count>,…`.
The exit and status are deliberately `ORIGINAL_PAIR=NOT_RUN`; this is not
connected to the comparison or scoring path.

- `root_changed`: the root bracket disagreed, or did not reproduce the
  separately observed black sample.
- `cover_possible`: both root samples were fully black and a mapped
  overlapping InputOutput window was present above an ancestor or beneath
  the app. It may be shaped/transparent; that is not proof of an occluder,
  and app pixels are untrusted and deliberately not read in this case.
- `both_flat_uncovered`: both black root samples and the queried app
  drawable were black, with no candidate overlapping window seen. This
  does not identify the source of the black presentation.
- `root_flat_app_nonflat`: both root samples were black but the queried
  app drawable was not. This does not authorize swapping the comparator's
  evidence source.
- `not_flat` and `unknown`: no all-black bracket or unverifiable X11
  geometry/binding/read.

A separate live Xvfb test should contrast a visible non-black control,
a deliberate app black fill, and an overlapping opaque black sibling
mapped while the original app retains exact focus. If the bracket is
healthy but all surfaces are black, inspect presentation timing separately.

For the one-variable Wine control, run `surface-virtual-gdi` with the same
archive and virtual desktop. It requests `WINE_D3D_CONFIG=renderer=gdi` only
for the original diagnostic process and still cannot emit a comparison
verdict. The default mode uses the ordinary Wine renderer. Both modes
also report the number of PE-bracketed exact-wait images, how many of
those were fully black, and whether the existing visual pause predicate
held for at least four same-art observations over at least 500 ms.
Zero black frames without reaching a stable visible wait do not validate
the alternative renderer.

After a repro under both Wine renderers, `surface-virtual-windowed` uses
the same virtual desktop and ordinary renderer, changing only the
game's own `WindowMode=OFF` to `ON` in the checkout of the pinned original
archive on the throwaway runner. It checks the exact authored INI digest
before changing it, keeping all other bytes intact. This is not a
scoring mode. A geometry, title or native wait failure in this mode is
inconclusive; do not construe zero black frames as success unless the
known first wait was reached and the original actually rendered.
