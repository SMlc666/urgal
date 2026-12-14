# Masked WeatherBack during a rule transition

Native reference: SR.exe SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
These are static and bounded instruction-level findings, not a live
original-display comparison.

- Full-stage setup `42B074` uses retained geometry under Normal with a
  nonzero draw selector. When the stage art or weather selector changes,
  `429F2D..429F6C` copies the current WeatherBack state to the old bank,
  prepares the current bank, and sets the keep word to 1. The same
  art/selector path does not copy it.
- `42CA28` does not advance weather for a zero delta or Simple Display.
  Otherwise it visits bank 0, then bank 1 only with keep word 1 and old
  WeatherBack enabled. Type 5 at `42C5C2` has a separate counter and
  particles per bank, but shares the generator. Reaching two ticks
  generates one field, resets the counter to zero and invalidates that
  bank's panel (`42C618 → 4293B4`). A bounded x86 fixture covered 1,440
  scheduler cases with RNG and invalidation calls observed at their
  boundaries but not executed.
- The named panel callbacks `WeatherBackDraw` (`42E340`) and
  `WeatherBack2Draw` (`42E6B0`) use bank 0 and the retained keep word,
  respectively. Both call `42D9D8`; its Type 5 path at `42DCF4` uses the
  bank's alpha mask with `40CB3C`. The two stage surfaces passed to the
  full blend at `42B37D..42B38E` are independently painted; kernel 14
  (`412488`) presents them using the rule operator at `4116AC`.

The port updates old Type 5 pixels only on a changed, full, kernel-14
rule transition with the effective mask eligible. The new phase
restores only the union of affected old and new streak spans before
replaying the upper layers within those spans. Normal wet→dry and
wet→wet synthetic production opcodes therefore change the old-only
region; the incoming-only pixels match with old rendering on or off at
the first regenerated phase. An exhaustive RGBA comparison with a
fresh full draw checks the clipped repair including a partially
transparent actor, eye and feather frames, and stage masks. The
synthetic test does not measure handset or native display cadence.
Unmasked and script-driven rain, stateful transitions, actor-only
commits, and old actor motion remain out of scope.
