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

The uniform kernel-0 and kernel-1 paths also read the live retained stage. In Normal
mode, a nonterminal tick repaints both stage surfaces at
`42CB74..42CB8E` before adding the time at `42CB98 → 411E48`.
`42E708 → 42EBB4 → 411E64` then dispatches kernel 0 at `411EC7` (step 4, 32 ticks) or
kernel 1 at `411ED7` (step 8, 16 ticks);
`41204D..412058` hands the two stored surface pointers to the blend at
`410570`. Raw Stage selector 3 uses the ordinary kernel-0 default of
`42B448`, while raw selector 2 explicitly dispatches kernel 1; repainting the old bank is not specific to the rule mask.

The port updates old Type 5 pixels only on a changed, full stage using
kernel-14 rule or kernel-0/1 uniform blending, with an eligible rain field. The new phase
restores only the union of affected old and new streak spans before
replaying the upper layers within those spans. Normal wet→dry and
wet→wet synthetic production opcodes therefore change the old-only
region; the incoming-only pixels match with old rendering on or off at
the first regenerated phase. An exhaustive RGBA comparison with a
fresh full draw checks the clipped repair including a partially
transparent actor, eye and feather frames, and stage masks. The
synthetic test does not measure handset or native display cadence.
With original game data in the port, normal viewport input reaches
`a01` script 1, Stage PC 1626 (raw 18/kernel 14, masked room to dry)
and PC 2420 (raw 3/kernel 0, masked room to dry CG). Direct entry to
authored `a03` also reaches script 8 PC 242 (raw 3, masked to masked)
and `btm05_1` reaches script 21 PC 1068 (raw 2/kernel 1, masked to
masked).
These are port observations, not a measurement of original display
cadence. Script-driven rain, other kernels, actor-only commits, and old
actor motion remain out of scope.

## Simple Display and the other rain families

The shared scheduler gate at `42CA4B..42CA59` loads byte
`005FD114` and branches to `42CADF` when nonzero, before
the call to `42C57C`. That gate is outside the Type 5 dispatch.
Type 1 script rain uses the shared particle updater and the layers
at `42D9D8` / `42E0A0`; the perspective Type 6 stage uses
the background painter at `42DDD7..42DEEC`.

The port retains the existing drawing policy, but no longer charges
script/Type 6 rain time during Simple Display. An authored, asset-free
SR01 regression selects each family independently and reaches the
ordinary Story WAIT. It uses Esc → Option → Simple → Return, delivers
several different frame intervals, then returns to Normal through the
same UI. It compares the clock, fractional time, RNG and particles
against an uninterrupted Normal control, and compares the visible
canvas region independently. Normal resumes from its previous state,
without replaying elapsed time spent in Simple. The existing Type 5
and independent clock-separator delivery checks still apply.

This is a source-gate correction and generated canvas observation.
It is not a claim of measured original Type 1/6 cadence, exact
original Simple layer composition or Android display parity.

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
Display retains the last field instead of advancing it. Retained stages are handled separately below. All-white source images never schedule a weather-only
presentation. Missing/corrupt assets and PNGs never enter the new
no-cover path. A bounded x86 RGB32 test checked the actual color
arithmetic and branch dispatches using generated canvases; it does
not establish original live rendering or Android timing.

## Unmasked retained WeatherBack (bank 1)

A changed full Normal stage draw moves the old weather record into
bank 1 before it allocates fresh bank 0 surfaces. The move includes
the old color and cover objects, selector, countdown, particle arrays
and intensity. It clears the ownership pointers on bank 0, not bank 1.
Thus an unallocated old cover stays unallocated (WeatherBack2Draw uses
the retained keep word to select the same Type 5 painter). The old and
new transition frames are separate 640×480 surfaces, and kernel 14
receives both after its size/validity checks. The original timer steps
bank 0 then bank 1 before checking whether the transition has reached
its terminal frame.

The port applies this to the supported changed full kernel-14 rule and
kernel-0/1 uniform transitions, including the bound unmasked Type 5 record. It
repaints the union of old/new column spans then replays the saved masks,
actor body, eye and feather above them. Unchanged output does not
request an extra repaint, but the old field still spends its share of
the shared weather generator. Wrong-sized or non-RGBA8 destinations do
not receive sparse patches. No weather-only draw is submitted for a
fully saturated white old stage. Actor-only commits, Simple, missing
rule masks and script-driven foreground rain do not opt in. This is
not a wider change to stateful transition types or to other weather
selectors.

With generated x86 buffers, actual record transfer and WeatherBack2Draw
matched byte-exact RGB32 saturation/clipping; independent kernel-14
probes checked both surface pointers, phase values and size refusals.
These tests do not measure live original/Android display cadence.
