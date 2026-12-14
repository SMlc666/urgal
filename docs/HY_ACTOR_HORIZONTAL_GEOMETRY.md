# AVG actor horizontal placement

Native reference: SR.exe SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
At actor image initialization, `42AA74..42AAB0` (also
`42A89A..42A8D6`) computes the X slot center `160 * (slot + 1)` and
subtracts the integer half of the positive panel width. The resting reset
at `42C068..42C08E` uses the same expression. The DFM identifies the
three actor panels under BGPanel; its design-time Left fields are not
the runtime coordinates. `4D4F7C` stores the signed offset without a
fit-to-canvas clamp. The alpha paint path `4CDC68` uses `4C8B08`:
clipping the left edge advances source and destination by the same
amount, while clipping the right only shortens the span. The renderer
must keep the original X origin for both the actor and its eye/feather
patches.

The generated real-AVG test uses 0x65 to commit each actor. For width 25,
the three starts are 148, 308 and 468. For width 401, the left starts at
−40 and retains columns 40 through 400; the right starts at 280 and
retains columns 0 through 359. The oracle verifies opaque, transparent
and half-alpha edge pixels, RGB8 rounding tolerance, authored eye and
feather placement, independent masked rain behind the actor, and an
unchanged even-width pose. Neither the renderer nor the test advances a
VM wait. Synthetic clipping is not an original RGB565 blend or live
screenshot comparison. Native vertical centering and moving transition
geometry are separate follow-ups and are deliberately not changed here.

## Survivor recenter after a slot clear

Static analysis of the same pinned SR.exe: opcode `0x60` (`42673C`)
stages a clear without committing it. `0x66` (`426830`) stages the clear
then commits; `0x65` (`4267F0`) uses the same setter and commit, including
when its actor operand is negative.

For a valid slot, the negative-ID branch of `4276D8` uses these rules.
Left and right must both have nonnegative IDs and the center must be
negative for either recenter branch to apply.

| Cleared slot | Pending result (left, center, right) | Pending move mode |
| --- | --- | --- |
| Left, with both flanks occupied and center empty (`4277C3`) | `[-1, former right, -1]` | 0 becomes 1; 2 cancels to 0; otherwise unchanged |
| Right, with both flanks occupied and center empty (`42782D`) | `[-1, former left, -1]` | 0 becomes 2; 1 cancels to 0; otherwise unchanged |
| Other valid clear (`427895`) | Only the requested slot becomes `-1` | Reset to 0 |

An invalid slot leaves the pending cells and move mode unchanged. In
the immediate commit (`42792C`), selectors 0 and 1 take the full stage
path (`4278A8`); other selectors take the actor-bank path (`42794F`).
The actor-bank path publishes only the actor slots in the original and
can move the matching survivor's whole animation record before
consuming the pending mode. Bounded x86 emulation of just the setter
agreed with the port on 15,000 generated states, including 7,500 negative
IDs. The synthetic AVG test verifies the recenter, both eye and feather phase transfers at selector 2, and
non-transfer on full-stage commits. It does not verify background/rain
side effects, live native frames, or moving transition geometry.
