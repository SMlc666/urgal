# Passive first-L terminal ambiguity (generated reasoning only)

In actual #158 both independent roles established a crossing and one still
visible beyond-BAD position, then stopped at `passive_l_terminal_clef_support_limited`.
`References.terminal_extent` in the passive reader computes this reason from
reference geometry. It enters that branch if all missing candidate
`(origin, offset)` stencils formerly had at least 16 points per pass before
the seven-cel clef union removed them. It does **not** compare the captured
clef's pixels there. Neither actual phase, occlusion, removal, nor MISS has
been established.

The two note passes are 27px wide. The stock authored drawing coordinates
are tied to SheetP at x154, with a +9px left clip at x163, and x640 is
exclusive. The port uses the same rectangle for both passes
(`hy_musicu_renderer.gd`, `_render_scrolling_notes` and `_blend_clipped`).
At origin x136 or less, even the rightmost possible source column lies
left of x163. At x137 a single column could remain. x163 and a steady
paper crop do not prove clipping or lifetime. Port note rendering and
judgment are independent (`musicu_controller.gd`, `_sync_clock_state`);
native draw offsets and cursor math are separately indexed in
[the first-hit source note](OPENING_FREE_PLAY_FIRST_HIT.md).

There are two distinct future observation opportunities:

1. **Recover support, not existence from invisibility.** Identify the
   actual clef cel independently, using disjoint opaque/keyed evidence
   where *no* candidate note can draw. Sheet x154..162 is a possible
   note-free guard only if DFM/layer order and backdrop confirm that
   exact region; certify contrast for each possible cel and each role,
   including RGB565 and alternate native rounding. Overlap, an ambiguous
   phase, unknown foreground or a missed acquisition must not narrow
   candidate support. Retain both independent note passes and reject
   every other feasible origin, offset or chart row before claiming
   visibility. A fully covered present L and an absent L compose
   **identical** pixels, even with known actual phase. A detected clef
   can only make an absent optical stencil compatible with cover; it
   cannot prove that an undrawable row still exists.
2. **Prove out-of-clip geometry independently.** Use one fresh role-owned
   same-drawable clock witness, or a distinct authored chart row with a
   fully authenticated stencil/position, not the reappearance of L. The
   authored next K is +43 rendered columns (divide each chart position
   by 441 separately). Exact K x179 implies first-L x136; K x180 still
   allows first-L x137 with one source column. This K may itself be
   clef-censored: if so, use a separately admitted later unique chart
   anchor with clean support or explicitly decline. Only after the
   full signed origin interval is outside and the same output provides
   an independently predicted clean composite may a report say
   “geometrically outside.” It still says nothing about controller
   disposal or native MISS. Do not use elapsed capture time instead of
   an independently read/rendered cursor; freezes and missed frames
   defeat it. This is a new diagnostic, not permission to resume the
   stopped first-L track or undo the existing 50ms/12px limit.

The asset-free generated tests demonstrate exact covered/absent equality at
RGB565 and RGB888, visible residual support under a different actual layer,
same-looking neighboring aliases, foreign pixels, the one-column K clock
boundary and why a missed capture cannot bridge to full clipping. No
private chart extraction, live capture, new runtime/profile, or coverage
credit was added by these proofs.
