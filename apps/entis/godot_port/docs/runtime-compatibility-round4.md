# Round 4: Story UI ownership and native SystemObject import

## Projected input and visuals

The real Story Config/Voice Details case starts in `00_Z000`, enters
`ConfigWindow::run`, and opens the actual `ID_PAGE_VOICE_DETAILS` form.
The parent Config sprite disables its descendants via the shared HostSprite
input eligibility check. The popup is an independent root and remains
interactive; the parent may stay visible. Existing explicit SetBackColor
is preserved, but an implicit rectangular backing color is not rendered
under an authored form texture. Both prepared original ERI forms have
transparent corner pixels.

Form appearance does not stand in for state. The original form's contiguous
`group` declarations and script-initialized checks define the toggle/radio
semantics. A singleton check toggles; a multi-button active group picks one;
ordinary command buttons remain momentary. A checked button retains its own
glyph under hover and is highlighted without swapping that glyph. A command
must be accepted before the projected click can change state. The real
regression presses all nine controls through the viewport and verifies each
result was committed by the CSX before the parent controls reactivate.

Voice Details polls original InputFilter index 5; the supplied input file
maps Q there. Escape is supported as a port shortcut at that exact script
frame, not claimed as the original physical binding. The scoped press cannot
be mistaken for Story advance, leak to the parent, or displace the original
Q behavior. Integration caught and rejected a broader mask interpretation
that broke the title's Q exit. The final change preserves existing indices.

## Story menu path and frame work

In supported active Story, Config, Save, Load, and History requests go through the
original HostWindow menu. A temporarily unavailable original control does
not make a second project-owned overlay appear. The genuine asset test
checks routing ownership, repeat suppression and absence of an overlay for
all four entries. History needs recorded dialogue; verification advanced several
real opening messages, opened the genuine 724×504 page through Page Up,
and dismissed it with Escape. Fallback remains for startup or content
without the verified native Story entrypoints.

Story now projects its final HostWindow tree once per frame callback, not
before and after the CSX batch. An earlier isolated open test on the actual
form (three paired runs) saw duplicate projection ticks 41/41 versus 0/46;
projection CPU median per run 3.874→3.104 ms. Whole-callback median did not
consistently improve, and CPU measurements are not desktop FPS or GPU proof.

On original assets with Escape enabled, the previous runtime started the
300 ms closing activation and detached the sprite in the same frame, at 0 ms
elapsed. Only the verified owned Voice Details detach is now deferred until
that one-shot closing fade completes. Both outgoing and parent controls
remain non-interactive until detach; the parent then resumes normally.
The real regression exercises three open/close cycles, monotonically
decreasing projected opacity, one projection per callback, and no surviving
detached wrapper. This verifies projected Control opacity, not native GPU
pixel equality or physical keyboard behavior. A matched three-cycle run that
changed only projection scheduling measured close-callback CPU median
2.777→1.463 ms and p95 8.617→5.050 ms.

## Save routes remain separate

Read-only parsing and an opt-in importer accept the prepared original
SystemObject and verify all converted state after reopening. They do not
write the original format. See [native save interoperability](native-save-interoperability.md).
Current Story save/read still uses the project's format; it has a separate
cross-process save and cold-restore regression on the real Story input.
