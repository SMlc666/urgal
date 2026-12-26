# Hy SR01 original composed canvas

This profile observes an original **game-owned presentation source**, not
a desktop image, submitted draw list, or a physical present. The first scope
is windowed SR01 Free Play on the pinned PE32 build SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
The existing host verifies the original executable, authored SR01 chart
and fresh session. This is a Hy profile, not an Entis callback or profile.

## Why this is the game canvas

| Verified static edge in the pinned executable | Role |
| --- | --- |
| `4168D7 → 41B5F8`, then `4168EF → 419EAC` | The normal game worker finishes the update and enters its separately bracketed dirty render. The first call is not a rendering signal. |
| `41A21E → 4DB194`, followed by cursor work through `41A7C2` | Dirty panel composition can write a different scratch surface (form +31Ch). This is not the handoff. |
| `41A805`, then `41AB0B → 4CD314` | The engine locks the actual `TDDraw+5Ch` surface and copies each dirty rectangle from the completed scratch, including the cursor. The caller does not check the copy result; the observer does. |
| `41AB53 → 4ABDA8` | Last unlock of this batch on `TDSurface` (`5C2480`). The original `4ABC88` lock stored the actual pointer (+48h) and pitch (+4Ch); the original unlock clears +43h/+44h but can leave the stale address. Copy only while that existing lock and depth one are live, before unlock. |
| `41AC9F → 4AEA48`, then `4AEB51/4AEB94` | In windowed double-buffer software mode, the actual presentation input is `TDDraw+58h`, equal to +5Ch per `4AD244–4AD265`. Require the same draw/target before publishing a capture. This happens before DirectDraw Blt/Flip execution, so no compositor or scanout claim follows. |

Ignore full repaint (`419880`), the separate transition delegate,
other game modes and post-composition sprite overlays. A bad or missing
copy in an otherwise attributed handoff yields a frame **without** a
usable crop. A fresh crop means a new read of that handoff's canvas, not
necessarily a new write within the ROI: dirty writes beside it legitimately
retain the earlier pixels. Invalidating a panel, synchronously drawing the staff
(`43F17C`), updating the score or preparing an offscreen surface do
not qualify by themselves. The fixed half-open staff ROI is
`(190, 345, 118, 82)` (x=190, y=345, width=118, height=82).
The native pixel-format byte and bytes per pixel are validated together.
Read rows with their original pitch and pack only the ROI; RGB565, RGB555
and BGR/BGRx retain their channel layout. There is no forced paint,
extra surface lock, screenshot, or graphics API substitution.

## Transport and current limits

Use `hy_observe_final_canvas=true` only on the existing owner-dispatched
main workflow with `hy-sr-rhythm-natural` and source `cache`. Its exact
cache rules already apply, and the passive key-window and WGC controls
are mutually exclusive with this option. The underlying local Windows
`capture_hy_rhythm_natural.py --observe-final-canvas` uses the same owned
stock route and no rhythm input. Default invocations do not install the
additional observer.
The existing protected canvas lane builds the optional in-process reference
bridge and passes it through `--canvas-reference-reader`; compiling Urgal
normally does not build the bridge. The Python reader checks the stock
`SR.pak` pin, decodes only `SongAlphabet.bmp`, `SongNote.bmp` and
`SongSheet.bmp` through the maintained HyPack library, and verifies the
three decoded asset pins. No decoded image is written to disk.

The first note's authored clock is 869395. Native `441308` and `441681`
divide the two clocks by 441 separately; `44181C` commits the cursor.
This supplies only the expected horizontal origin, not a Y coordinate or
visibility. The local matcher requires both the authored L glyph
(27×23 at atlas 162,0) and its distinct stem (pattern 6), with discriminating
support and transparent cells matching the authored staff. It rejects
duplicate marks, missing strokes, covered or changed staff, incompatible
formats, and stale pixels not at the bound chart X. The crop admits full
cells from Y345 through Y361; a lower top coordinate, larger shift, or
clipping is unknown, never flat. A changed pixel, game row state, or
a score never stands in for optical recognition.

The printed result contains only scalar handoff, valid crop and identified
frame counts. The in-memory packet includes monotonic time/sequence,
independent judgment anchors and a `note_dy` on uniquely matched frames
only. No raw colors, buffered crop, chart cursor, or reference images enter
the packet or the logs. The optional judgment adapter also understands a
verified buffered keyboard judgment; the stock CLI above does not send L.
A bounded interval ends at a fresh handoff timestamp at least 200 ms after
the validated score operation. Missing frames, unreadable crops, or a
buffer overrun are not evidence of a stationary note.

Generated tests exercise the one-frame asymmetric red/blue/red marker,
retained pixels under an adjacent dirty write, pitch, encoding, ownership
and drops. Separate optical controls cover RGB565, RGB555, BGR24 and BGRx32,
including a partial letter, lost stem, duplicate marks, and changed staff.
Do not modify a frame in the original just to test the marker. Later
verified keyed observations are recorded below; the original timing cost
of the bounded ROI copy remains unmeasured. The WGC title prerequisite is
not used by this profile.


## Same-host natural-miss comparison (explicit Windows launch)

Use a separate exact-cache staged original with no previous saves, a
clean Git checkout of the desired port revision, the Godot 4.7 Windows
console executable and its sibling from the already-pinned official
installation, and both x64 Release CMake targets
(`urgal_native` and `urgal_hy_first_l_refs`) from that checkout:

```powershell
py -3.12 -B tools/runtime_compare/run_hy_paired_natural.py <staged-game> <Godot_v4.7-stable_win64_console.exe> <urgal_native.dll> <urgal_hy_first_l_refs.dll>
```

The launcher does not download or install Godot. When changing the
Windows Godot ZIP pin in `native-runtime-profile.yml`, also extract that
verified ZIP once and update the lengths and SHA-256 of both executables
in `GODOT_BINARIES`, plus the version check if the version changed.

The launcher exports the checked-in port into a writable temporary runtime
and stages only its needed game files, separate from the original's working
directory and config. The Godot child is headless to keep focus on the
original. Both take the regular title and Free Play paths; neither clicks
Play until both report their own verified selector. This matters because
the stock opening movie can otherwise outlast the entire Godot test. Both
performances run without pressing the first note. The coordinator owns the
launches, starts work only after assigning its Windows job, and cleans up
on failure or timeout instead of killing game processes by name.

Child output is private and bounded. Only the strict scalar trace packets
are compared; no trace records, paths, raw frames or PCM are printed by the
coordinator. Host receipt overlap measures when the two collectors signal
open/closed around actual submissions on this host; it does not assert
exact cross-clock or display-frame simultaneity. Disjoint or unverified
collector windows are not a simultaneous result. Natural score agreement
with insufficient optical coverage is distinct from visual PASS. Both
actors' monotonic trace anchors remain independent.

On reviewed main, the existing owner-dispatched **Native runtime profile**
workflow can select `hy-sr-paired-natural` with `hy_rhythm_source=cache`
and all three Hy observer switches off. It requires the existing exact
portable ciphertext; no Drive, legacy relay, cache creation, or extra
credentials are enabled for this selection. Original-only `hy-sr-rhythm-natural`
and its explicitly chosen observation modes are unchanged. The protected
job reuses the pinned Godot install and builds its existing x64 codec and
the paired reference reader in one CMake build.

Paired exit 0 means no resolved difference in a qualified visual window,
not overall parity. Exit 1 means an observed difference. Exit 2 means the
paired run or verification was unavailable or inconclusive (including
invalid traces and non-overlapping observations). Exit 3 means both
authenticated natural judgments scored 0 and the pair completed, but its
visual evidence is unverified. This remains a non-green parity result; the
protected job records that precise diagnosis in its summary. Generated
stand-ins prove the launcher contract, not Windows graphics, audio, or
stock behavior.


A completed original keyed observation can deliberately exit 2 because
request attribution remains unverified. Only a fully validated source
packet and closed worker permit the same already-owned Godot peer to
finish inside the existing pair deadline. Its ordinary exit, verified EOF,
closed markers and +35 receipt/trace are independent. The primary
`not_run` remains unchanged; `godot_observation` reports only a verified
peer trace or a fixed refusal, never strict input acceptance or parity.
A peer that has merely produced a packet and is then killed is not closed.
If both traces were independently closed and owned cleanup succeeded,
`keyed_motion_observation` reports the existing fixed motion and
bracket labels, and optionally the original's bounded completed-Perform
tick and row-state observations described in HY_FIRST_L_FRAME_TRACE.md.
These are observations around each side's own judgment, not evidence of
shared input attribution, corresponding row paint or synchronized physical
timing. A missing optical sample remains inconclusive; no raw packet or
absolute clock is printed. The primary result is still `not_run` (exit 2).

For failed pairs, HY_PAIRED_PHASE reports fixed coordinator milestones
only after the relevant checks. The terminal HY_PAIRED_NATURAL record
can give a fixed failure reason and cause, and the last safe child phase
seen on each side. Only allowlisted labels are recognized; no exception
text, paths, free-form child logs, or packet data are copied into them. If owned cleanup cannot be
verified, the coordinator returns code 2 and reports cleanup_unverified.
A validated comparison already received appears separately as
observation; it is never a successful cleanup or parity result. If no
comparison was received, prior_failure preserves the known refusal
without claiming a score.

When diagnosing hosted runs, distinguish this Python receipt from the
outer PowerShell/Actions step exit. A wrapper's reported exit alone does
not establish the underlying launcher failure or authenticate evidence.


A paired failure at the original Free Play selector may also report
original_selector alongside the generic child failure. It preserves the
original's refusal category received after the paired Play release across
later cleanup and terminal summaries. Foreground and client geometry are pre-input checks;
hover categories describe native admission; same_window_recheck means
admission succeeded but the final client/target check refused before a
down; mouse_down and mouse_up_or_focus are dispatch-side categories. They
do not establish a more specific underlying Windows cause. For hover
refusals only, an optional witness records fixed cursor, route, and queue
buckets. Only completely drained, bounded output can qualify. Conflicting
receipts, unknown text, other phases, or data from the Godot child cannot
become original selector evidence. This is diagnostic
only and does not retry or relax input admission.


The protected paired profile offers separate two-day ciphertext downloads
after either a completed comparison or a failed capture. The existing
evidence passphrase is passed only to the sealing step, never to either
child. Public packaging output lists category states (ready, absent or
failed), not evidence bytes. The existing authenticated AES256 ZIP
sealing path verifies a round trip before a category becomes uploadable;
only the exact .zip.gpg file for each ready category is uploaded.

- **Logs** has bounded stdout and stderr for both workers and for the
  port overlay/editor import, the phase timeline, the preparation and
  worker exit codes, and the original comparison result. Per-stream
  readers retain up to 128 KiB, preserving both the beginning and the
  end of an oversized stream. The manifest identifies the split,
  omitted byte count, and whether EOF was verified. Scalar trace protocol lines are routed out
  of those logs and accounted for in the manifest, not duplicated there.
  If no workers started, this category can still contain coordinator
  phases and the failed outcome. The workflow's existing preflight/build
  log is unchanged.
  The opted-in paired original records one schema-1
  `HY_PAIR_ORIGINAL_OPTICS=` JSON line in **original stderr** after a
  complete natural packet. `last_pre` means the last handoff strictly
  before native judgment, or `no_pre_frame`. `post` contains sparse positive
  counts at or after judgment, summing to `post_total` (1–256).
  The fixed categories are `no_crop`, `no_cursor`, `left_of_aperture`,
  `right_of_aperture`, `unmatched_clef_envelope`,
  `unmatched_outside_clef_envelope`, `matched_zero`, and
  `matched_displaced`. The GClef split uses only the authored maximum
  bounding envelope; it does not infer actual drawn pixels or a cause.
  No canvas data, cursor, coordinates, or sample timestamps are in the
  marker. The ordinary natural stdout, comparison, and score are unchanged;
  the sealed reader accepts only one complete marker in verified,
  untruncated original stderr. An absent or invalid natural marker is unresolved.
  Separately, an admitted keyed trace can carry one categorical witness for
  the first unidentified sample, on the existing routed internal stdout
  protocol (not in stream logs). Only the coordinator's allowlisted
  `original_first_unknown_optics` scalar is public. It classifies no crop
  or cursor, outside aperture, ambiguous or unmatched pose, changed
  transparent underlay, or a recognized pose at another x. The latter two
  are not proof of clef pixels or a stale cursor. Neither changes the match,
  attribution, or comparison.
  A separately pinned SongGclef bitmap can augment only the authenticated
  +35 original observation. Without that member pin or valid bitmap, the
  original three references still operate normally. The bounded in-process
  fourth-member reader checks the exact v3 member, length and CRC; Python
  independently verifies its raw digest and shape after the archive is
  reopened. On completed, matching anchors and a strict zero→displacement
  precursor, the deferred pass can fill a still-unrecognized sample only
  with a unique exact quantized clef composite and independent visible
  evidence for both the L glyph and stem. It never bridges an unresolved
  sample, emits an attribution, or changes natural and strict captures.
- **Traces** contains only the independently validated scalar
  final-canvas packets that actually arrived; one side on its own is not
  a paired result. Missing or invalid packets are not archived as a
  substitute trace.
- **Screenshots** is absent for this profile: it does not acquire desktop
  screenshots or retain raw frame pixels for export.

Download only the category you need and authenticate/decrypt its
ZIP ciphertext with GnuPG before opening it. Do not pass the evidence
passphrase as a command-line argument or place the decrypted material in
the repository. A packaging or upload failure does not change the
capture's earlier score, diagnosis or typed exit.

The raw clef SHA-256 pin is from the authenticated Windows port-only smoke [run 316](https://github.com/SMlc666/urgal/actions/runs/50662371581). It validates reference identity, not original-game frame recognition.

The first verified original +35 excursion and return was [Windows run 318](https://github.com/SMlc666/urgal/actions/runs/50664298072). The [same-run sealed readback](https://github.com/SMlc666/urgal/actions/runs/50665240702) verified independent +35 scalar records from both clients without absent samples. Observed frame counts do not measure elapsed time. The keyed readback can compare visible displacement samples and the first-change and return brackets relative to each game's own judgment; a category describes what the traces resolve, not request attribution, physical latency, or general parity.
