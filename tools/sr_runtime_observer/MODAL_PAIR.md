# Private Title modal checks (#51, #53)

Use a dedicated, focused, full-screen 640×480 Xvfb per game, as for
`option_pair.py`. Supply one independently verified neutral Title RGB PNG to
**both** runs. All directories and captures must stay private outside Git.
Start each capture at Title in a disposable profile, not an existing save
directory. No application is launched, reset or seeded by this tool.

| Route in `modal_pair.ROUTES` | Prerequisite | Physical left-click sequence and required observations |
| --- | --- | --- |
| `load_clean` | Empty profile | Data Load over tinted Title → row 7, no selected row and LOAD still disabled → Close → Title |
| `load_seeded` | Independently verified valid first slot, other visible slots empty | Data Load initially unarmed → row 1 alone highlighted and LOAD enabled → Close → Title; repeat in the same process (#53 C04) |
| `album` | No unlocks | Album page 1 (20 outlines) → page 2 (16 outlines) → page 1 (20) → Exit → Title |

The Album check covers #53 A06/A07, not unlock semantics. The last four
**outlines**, not necessarily the underlying logical slots, are absent on
page 2. Load checks never click LOAD or write saves. A slot's text alone
does not establish compatibility; only run the seeded route with a known
good fixture. Missing fixtures remain NOT_RUN.

Example (Bash, from repository root; use a fresh private directory):

```sh
root=$(mktemp -d)
probe=(/usr/bin/python3 -B tools/sr_runtime_observer/modal_pair.py --title "$TITLE_PNG" --root "$root")
"${probe[@]}" capture load_clean original --display "$ORIG_DISPLAY" --window "$ORIG_XID" --depth 16
"${probe[@]}" capture load_clean port --display "$PORT_DISPLAY" --window "$PORT_XID" --depth 24
# Repeat for album, then load_seeded with matching prepared profiles.
"${probe[@]}" compare
```

Only RECORDED means capture completed, **not** a paired pass. Compare
re-reads both manifests, verifies image digests, ordered actions, targets,
time gaps and two observed post-release samples per step. It rechecks
each side independently before comparing their 40×30 RGB grids (allow up
to 8% of cells with any channel differing by more than 30). Wrong or
missing port stages fail even for the same final Title. An absent run is
NOT_RUN; unusable original evidence is ENVIRONMENT_BLOCKED. Exit status
is 1 for any FAIL, 2 for incomplete coverage/environment, 0 only for
three paired PASS results. Use a new root for reruns; partial captures are
retained. Never upload raw captures, profile data, or original art.

These are sampled **endpoints**, not proof of continuous animation,
input-readiness timing, the absence of a one-frame flash, or exact pixels.
No frame similarity can establish that an unobservable no-op reached
the game handler. The positive seeded route checks the selection path.
The observations are specific to the supplied SR profile and may need
recalibration against original evidence if that profile changes.

CI runs synthetic positive and deliberate negative controls only:

```sh
/usr/bin/python3 -B -m unittest discover -s tools/sr_runtime_observer -p test_modal_pair.py -v
```

## Private X11 observations

At 640×480, the supplied SR executable under Wine (16 bit) was compared
with Godot 4.7 standalone (24 bit) in isolated profiles. For the clean
routes, 4d0aaa71 failed on both initial opens: `open.missing_dim_title`
(11/180 and 26/180 matching outer cells) and `open.opaque_slot_1`
(no visible outlines). The same original captures passed against
6778d22 for clean Load and de39c79 for Album. Both sides had 180/180
matching cells on each margin after clicking empty row 7 and zero
highlight pixels on that row. Both Album sequences had 20 → 16 → 20
outlines before returning to Title.

An occupied first slot exposed a different defect: 73b4461 opened with
the row selected and LOAD already enabled. On the original the first
open and the reopen instead had zero highlight pixels and zero blue
LOAD pixels. Only clicking the row produced a selection and enabled the
button (2,921 red row pixels and 763 blue button pixels). The test
fixture was an isolated copy of a slot produced by the original.

With 829560e on 73b4461 the three paired routes passed. The port's
first slot no longer came up armed on either open. Clicking it produced
2,898 red row pixels and 763 blue button pixels; the slot digest was
unchanged. Across the seven clean Load, thirteen seeded Load and nine
Album samples per side, the respective worst grid differences were
16, 16 and 2 cells out of 1,200. These are endpoint observations on
the tested profile, not coverage of other saves or ports.
