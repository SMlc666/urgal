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
Unmasked retained weather and script-driven rain, stateful transitions,
actor-only commits, and old actor motion remain out of scope.

## Unmasked current WeatherBack (bank 0)

In Type 5, the native current panel checks its cover's allocation
flag at `42DD52`. With a cover it uses `40CB3C`; with no cover it
uses `40C118`. The latter adds 32 to each RGB byte with saturation
and preserves the fourth byte. The 25/51/76/102/128 vertical lines
include both endpoints (`y` through `y+240`). It is a background
panel, not the separate script-driven foreground effect.

`429B54` and `40ACEC` resolve the background format; BMP and JPEG
decode without allocating the separate PNG cover. An opaque or
transparent PNG is not evidence that no cover was allocated.
For ordinary Place 2 Type 5, packed background quotient 1 drops
that selector if the cover is absent (`42A59B..42A5BD`); quotient
0 keeps it. The same-art/type check (`429F2D`) happens earlier, so
an already initialized field survives at the same resolved art.

The port's new eligibility is limited to successfully decoded
full-size ordinary BMP or JPEG backgrounds in that branch. Simple
Display retains the last field instead of advancing it. Unmasked
old snapshots stay frozen; this does not change retained masked
weather. All-white source images never schedule a weather-only
presentation. Missing/corrupt assets and PNGs never enter the new
no-cover path. A bounded x86 RGB32 test checked the actual color
arithmetic and branch dispatches using generated canvases; it does
not establish original live rendering or Android timing.
