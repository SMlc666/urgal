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
