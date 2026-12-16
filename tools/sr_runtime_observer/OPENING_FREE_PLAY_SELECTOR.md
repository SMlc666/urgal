# #51: private dual Title → Free Play selector witness

The explicit `free-play-selector-virtual` protected worker accepts only an already
authenticated, focused, **fresh** original or port window on its private
640×480 Xvfb. It drives exactly one verified Button1 pair on Title Free
Play `(93,198)` and stops at a read-only SR01 selector witness. The visible
PLAY role is evidence, **never** an allowed actuation target here.
No audio, note, score, handset, or physical frame-timing verdict is produced.

## Independent references, same clean route

The original SRSys initializer `403B51..403B6B` enables only the first of
20 slots. The selector `448196..448318` checks eligibility and installed
packs before selecting from the filtered list. Fresh SR01 is not evidence
that all installed songs are unlocked. A future runner must restore the
verified game and clean role profile separately for **each** role, with no
SRSys.sav, saved configuration or injected unlocks. Never learn the targets
from the role's post-action pixels. A ready-looking SR01 does not prove the
profile was empty; check the runner's start premise separately.

`extract_free_play_selector.gd` checks pinned SR.exe, SR.pak, and the two
song packs, binds authored Title and SongSelect forms, and verifies the
fixed Free Play target and the read-only Play control. It paints the
expected neutral/hovered Title and neutral SR01 card (title, info and enabled
Play), plus separate negative art controls: installed-but-locked SR02, no
card, and disabled Play. Controls are authored reference compositions; they
never select a song via input, alter a save, or unlock SR02. The Windmill rule
is decoded independently from its authored asset. Reference frames are
generated in software using the original sources, not sampled from a live
role, and are not proof of native compositing. Capture and anchors must
stay in disposable private directories: no PNGs, assets or hashes in public
reports, artifacts, caches or git.

```sh
python3 -B -m unittest discover -s tools/sr_runtime_observer \
  -p 'test_opening_free_play*.py'
# Optional private reference generation with existing verified original inputs:
export SR_FREE_PLAY_APPROVED=1 SR_FREE_PLAY_GAME=/absolute/verified/game
export SR_FREE_PLAY_ANCHORS="$(mktemp -d)"
godot --headless --editor --import --quit
godot --headless --audio-driver Dummy \
  --script tools/sr_runtime_observer/extract_free_play_selector.gd
```

## Claims the comparator can make

1. It requires settled neutral Title, then the authored visible Free Play
   hover with independent Title context outside the cursor footprint.
   Immediately before the one fixed down/up pair, recheck role scope and
   that same hover; a stale approval expires before down. The preexisting
   exact X RECORD geometry, Button1 state,
   receiver and owner gates are unchanged; only the exact Free Play point is
   added. A receipt identifies X server delivery, not a native-handler ACK.
2. Native Title Free Play dispatches **supervisor 27**, not Stage selector
   26 or the later PLAY's supervisor 20. At `41F7A1` it uses
   `FadeMask14_Windmill.bmp` with kernel 14. The scorer tests coherent
   ordered p1–31 interiors with retained, mixed and revealed spatial cells
   independently matching one per-pixel rule. Mere frame changes, a
   uniform dissolve, wrong direction/asset, duplicate and out-of-order
   phases, generic black or a cut to the endpoint cannot count.
3. The endpoint requires consecutive neutral SR01 appearances across a
   bounded dwell, using both independent card panels, enabled Play art,
   and surrounding selector context. The terminal may visually converge
   before the engine transfers UI ownership. The route therefore makes
   **no** Play/input-ready claim. If there is no sampled interior, a direct
   terminal cohort can be reported as such, but that does not prove no
   frame was displayed between captures. A sampled interior plus missing
   or unresolved terminal art is reported separately. Capture gaps,
   covered/alternate selector art, or unverified input are never parity.

## Protected hosted opt-in

Select `free-play-selector-virtual` with **both** `cache_only=true` and
`diagnostic_nosync=true` on the owner/main workflow in the approved
environment. No Drive locator, gdown interpreter, audio monitor, asset cache
write, or evidence artifact is enabled for this mode. It fails closed on
cache miss; it must not fetch an original or reference archive. The worker
revalidates the private cache pin and exact authored NoSync profile, refuses
any packaged saves, and uses fresh per-role homes and game state. It derives
the references once, then separately authenticates Wine's virtual desktop
child and the direct exact-focus port. The previous role must cleanly exit
and the worker may not retain a live adopted child before launch of the next
leg. The port game directory is re-extracted from the same pinned ZIP.

Only the fixed `OPENING_FREE_PLAY_SELECTOR` role labels are released.
`OBSERVED` there means both sampled Windmill and the settled SR01 route;
a separate `ORIGINAL_PAIR=NOT_RUN` avoids crediting full opening parity.
Neither result certifies input latency, device timing, or audio. An
ambiguous role, unverified input/capture or missing appearance remains
unobserved; the mode never clicks PLAY, retries or takes another route.
Actual real-run evidence is NOT_RUN until protected execution.
