# Manual MesWin X collapse (Symphonic Rain)

Reference SR.exe SHA-256 `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.

- DFM `MesLook` fires on click. `431BB8`, registered through `43496D -> 431170`,
  invokes `4377F8 -> 4373FC`. `4352D4` enables the manual overlay at native
  wait-click/choice (3/8). Otherwise the release follows the existing advance
  path; the protected reveal branch does not complete or advance.
- Plain MesWin hide `4312E4` enters state 3 with count 5; plain restore
  `431214` enters state 2 with count 5. `431680` decrements once per call.
  The zero-count geometry and following handoff are different calls. No
  timer budget is transferred into the script VM while this manual overlay
  owns the wait (`435360 / 435E1A`). The original also manipulates other
  panels: this reproduces the MesWin chrome and gesture boundary, not all
  independent calendar/choice animation.
- Only settled hidden AVG (+91 = 2) admits MenuWin via Esc
  (`435127 -> 4372EC`) or right click (`4377A8`). Canceling MenuWin clears
  its own modal state, preserving hidden MesWin and the script wait. Neither
  in-flight crop admits MenuWin. `43741B` clears held Ctrl (+84) at hide start
  without touching the independent skip toggle. While the crop/modal owns input,
  new Ctrl downs are rejected and physical releases still use the global route.
- MenuWin Save and Load (`435DB6` / `435DC4` to `437DEC`) share a picker
  layer (+A2) above the settled hidden owner (+91). Cancel clears +A2
  (`4380E0`); with no selected result `43816C` returns without loading
  or saving. The port suspends the hidden owner only for the same AVG VM
  resuming from this picker. A completed Load, scene change, stale VM or
  abandoned picker cannot inherit it. This does not assert parity for
  the separate Config or exit dialogs.
- `4317CC`: the back keeps its central source rows at their original positions.
  `43198C`: the top and bottom frame edge strips move inward. The renderer
  uses one half-height integer crop, no opacity fader or NovelWin tone.
  Text, wait cursor, toolbar and choice content do not overlay the moving chrome.

`test_hy_meswin_x_crop.gd` exercises actual input, paired and canceled releases,
all normal offscreen phases and the settle call, same-frame redraw, delayed
updates, VM ownership through restore, protected/unprotected reveal fallback,
choice input and scene re-entry. Viewport input additionally checks MenuWin
stacked on a hidden MesWin, Ctrl lifetimes through hide/restore, actual
Save/Load picker cancellation and the boundary on a completed Load. Its baseline is intentionally red without
the crop. These offscreen results do not claim native Windows scanout, exact
RGB565 rounding or a UI-wide performance fix.

The Auto button is separate: the original DFM declares seven tiles, three
selected, AnimeWait=3, batRoundtrip. On the port, offscreen capture with actual
DFM/art produced idle/focus/down/selected 0/1/5/2. Feeding regular 30 Hz deltas
and injecting a 150 ms host delta produced different selected-frame timelines.
This measures the current scheduler and composition, not native WM_TIMER or
hardware refresh. No Auto pacing has been changed here.

The authored `test_hy_meswin_story_x.gd` visits the room scene at A01
PC 1796 using normal input. It freezes unrelated room motion with the
authored Simple setting, then verifies six distinct CPU-submitted close
frames, six mirrored reopen frames, stable pixels outside the window, and
the same script wait until a separate advance. Repeating a hide drawing
without changing its phase counter and skipping just one reopen submission
each fail independently. The opt-in `hy-sr-port-authored-smoke` profile
requires the 6+6 receipt, not just exit status or a final hidden state.
Any actual scanout cadence or Android stutter remains unmeasured.

The port's input-owner lifecycle also retires incomplete pointer gestures
on host application/SceneTree suspension (even without focus-out). The
same existing owner cancellation used by focus loss is applied after
clearing the held Ctrl latch, with no synthetic Up or change to an
already-owned script wait. `test_hy_pointer_suspend.gd` exercises ordinary
generated launcher title/Config/Free Play/dialogue X with Window mouse and
actual Godot touch emulation through its production mobile overlay pause;
stale release/drag and lost Up cannot dispatch after resume, while fresh
gestures still work. This is host input ownership, not a claim about
native original or Android device timing.
