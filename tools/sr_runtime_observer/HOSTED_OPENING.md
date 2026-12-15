# Opening-only manual Actions reference

The existing #107 workflow already offers public synthetic rehearsal; this is a separate, reviewable wrapper for the first actual opening only. It is manual-only and includes no source IDs, credentials, game files or reference images.

- GitHub can dispatch only a workflow that exists on the default branch. Review this exact source and the #51 opening driver together before publishing. Only the owner may manually select the fixed main-branch checkout. Rehearse is the default, runs generated ZIP tests, and does not read secrets or open Wine.
- Before a real run, the owner would use a dedicated GitHub **environment** on the same public repository, restricted to trusted main and the normal owner approval. Do not use pull_request, pull_request_target, arbitrary source/ref inputs, repository-wide secrets, action artifacts or caches. Environment rules help admission; GitHub public logs remain public. Do not configure or presume any rule automatically.
- Existing owner-authorized original Drive file ID goes in SR_OPENING_DRIVE_FILE_ID, not chat or code. In the pre-approved reference package mode, the visual checker separately requires independent private references, via SR_OPENING_REFS_DRIVE_FILE_ID only after approval. An optional native calibration mode below uses only the authorized original input instead. Neither mode may substitute synthetic pixels for an actual original comparison. Each value is only a Drive file ID stored as a GitHub environment secret. Do not make a currently confidential Drive file public to make gdown work; an ID is not authentication. Access failure is NOT_RUN. The pinned client starts with gdown by file ID. A pre-byte link-resolution failure may try Google's fixed official download endpoint for that same ID. Refusals, throttling, redirects and HTML are classified; no response body or URL is reported. The optional manual `drive_source` setting selects `primary` (default) or `alternate` for the original ZIP. The alternate ID and fingerprint are read from their matching environment secrets; an unset alternate never falls back to primary. Both use the same pinned archive checksum, and the job fetches one source. The optional environment secret SR_OPENING_EXPECTED_DRIVE_ID_SHA256 verifies the exact configured original file ID without publishing its value. The transfer has a single six-minute budget per approved input. The identical download may be attempted once more only on a typed transport timeout, connection failure, or interrupted body after writing file data. It restarts the same owned staging file from byte zero, with no cookies or resume. Retrieval errors (which may have different causes), TLS/proxy errors, unknown/local I/O errors, a worker deadline, and checksum failures are not retried. Only fixed statuses are published. An ordinary permitted nonpublic download mechanism would need its own separately reviewed source adapter.
- After the owner supplies independently verified digest pins, add checked-in tools/sr_runtime_observer/hosted_opening_pins.json with exactly original_zip_sha256 and references_zip_sha256 as full SHA-256 strings in pre-approved reference package mode, or exactly original_zip_sha256 (SHA-256) and reference_mode (native-calibration) in calibration mode. The checked-in file selects native calibration and contains only the verified original ZIP checksum; it does not contain an access token or source locator. Neither hash is accepted as a dispatch input. The original ZIP's root must contain SR.exe directly or under one wrapper folder. Only the reviewed, exact original checksum allows two wrappers, after the bytes have matched the pin. Game resources are extracted only from that root; other executable and installer extensions are skipped. The small approved reference ZIP contains exactly title.png, pause.png, wait.png and wait_atlas.png, optionally under a single wrapper folder. Links, traversal, duplicates, oversized entries and modified archive bytes are rejected.
- The wrapper reuses #107's authenticated ephemeral Xvfb/Wine setup (16-bit original, 24-bit port, one role cleaned before the next) and #51 opening_first_route.py for capture and comparison. It does not duplicate the driver or add a custom sandbox. Native source ownership and raw X focus are checked; the driver's checkpoint guards decide when one Start click is appropriate. The wrapper accepts only the visual comparator’s bounded structured result and emits an allowlisted status/cursor label, including the first recognized mismatch; mismatched exit status or missing/invalid result is NOT_RUN. It never forwards raw comparator output; worker stderr/stdout are discarded and captures never leave private runner temp. Fetch secrets are removed from child environments before Wine/Godot. No installer is run from the ZIP; the only original program launched is the separately pinned SR.exe. The private PulseAudio null sink is for Wine DirectSound startup only; it does not establish audio parity.
- Before opening any private captures, the real job refreshes the runner's signed Ubuntu indexes (90-second cap), then acquires the existing package set with a 30-second apt transfer timeout and up to two 180-second download-only attempts. Retries reuse the same apt cache and never bypass signatures or hashes. Only successful acquisition permits the unchanged package install from cached archives, with network downloads disabled. Neither acquisition timer targets the install. Package failure stops the job before any game launch.
- A normal cleanup removes scratch on successful/failed completion; an uncatchable kill/runner failure is not proven graceful, but there are no real captures or logs published, archived, or cached. Verify run/cleanup on a no-media rehearsal first. MinGW is not needed to run the actual original; Wine i386 is. Gate actual material separately and leave actual result NOT_RUN until action admission and package access are confirmed.

Evidence scope: the no-assets tests exercise generated ZIPs and windows. A standard hosted trial on the pinned original reached an authenticated original title, sent Start, and observed the scene change, but did not verify the first simultaneous VM wait and stable letter frame. No original/port comparison was credited. GitHub workflow dispatch documentation: https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_dispatch.

The real visual verdict does not attest logical VM pause, audio, or frames the observer missed. The no-assets rehearsal imports the exact depth-16 capture path and runs the generated all-stage visual/negative tests, not merely the extraction tests.

## Optional port-only early opening diagnostic

For an already authorized private game directory with the pinned A01 script,
a local checkout with the normal Godot import and runtime extension can run:

```sh
timeout 60s env URGAL_SR_DIR=/path/to/owned/game godot --headless --audio-driver Dummy \
  --path . --script tools/sr_runtime_observer/probe_port_opening_checkpoints.gd
```

For the pinned cold A01 port path, the probe now requires PC 56 and a rain
request before Wait departure advances. When the rain assets are available,
it verifies that AVG promotion keeps the same mixer playback. It does not
record audible onset, supply an original reference, or change the hosted gate.


This opt-in diagnostic does not provision or download a game. It drives the
port viewport's Start down/up and keeps five checkpoints at 30, 60 and 120 Hz
simulated host delivery: settled Wait, departure origin, departure step 31,
first AVG presentation, and the first changing logical AVG delivery. It
checks authored VM ownership (script entry versus first Stage hold) and
reports only numeric region counts and state in synthetic software draws.
For AVG checkpoints it reports DateWin/TimeWin bounds, the control's visible
flag and the area of its bounds inside the viewport. An empty intersection is
not the same as a disabled flag, and a nonempty intersection does not prove
visible glyph ink. These calendar bounds are observations, not accepted
goldens or a gate that requires the current port geometry.
Its Stage asset presence flag is only a VFS lookup, not successful art decode.
A partial game directory can show effect-only pixels; those are not evidence
of original backdrop art or a complete game. There are no PNGs or captures.

`PORT_OPENING_STATUS` is a **port-only** result. Missing/unmatched source
returns `NOT_RUN`; neither observable host callback count nor synthetic
elapsed delta is native Windows wall time or physical presentation. This
does not run either native role, supply a reference to the comparator, or
change the hosted phase/readiness gate. Do not count it as a paired result.

## First fresh native calibration

The fixed checkout pins may select `{"original_zip_sha256":"<owner-reviewed SHA-256>","reference_mode":"native-calibration"}`. It uses the existing original source input, not an unapproved reference download, and does not set or relax any Drive, environment, or workflow permissions. Absence of the original or failure of the approved private access path remains NOT_RUN. The default separate, approved reference archive path is unchanged.

1. This job's pinned decoder reads **only** the unique authored `Wait` raster from the exact original archive's `SR.pak`, checks 240×352, and builds the immutable in-job black Wait calibration from its top 72 rows at (384,392). The decoder does not start a port game or use a port render. Missing or moved/incorrect Wait does not pass the eventual visual comparator.
2. In a fresh 16-bit owned native calibration display, check two neutral title images against the existing exact `sr_accept.classify` RGB565 anchors; then require the existing exact Start hover witness before sending one guarded Start down/up with the native observer's 350 ms hold. A missing hover within the bound is `native_start_hover_unverified` and sends no button input. The worker that itself launched the original owns the read-only native snapshot access; it uses the pinned original and exact mapped PE header/code check from the #51 VM witness, does not attach/stop/write via GDB, and checks A01 script 1, PC 134, kind 1, exact CRC and no halt/pending both before and after each candidate frame. Independently require multiple (at least four) sampled visible pause frames across at least 500 ms with message/inline-book structure and stable art. A denied snapshot read, unchanged/misclassified endpoint, or missing book does not produce a pause reference. Observed scene changes without both stop conditions remain `NOT_RUN`, not labelled first dialogue or parity. Fixed diagnostic outcomes distinguish the VM reader, the expected logical cursor, visual classification and stable joint evidence without exposing addresses, arbitrary errors or game content. When at least one exact visual/VM sample qualifies but the stability gate never completes, report the most specific later observation: both brackets reported a later PC, a bracket was lost, exact wait persisted across a frame that did not meet the visual recognizer, or qualified scene art left the current tolerance. The ordinary unstable status means none of those interruptions was observed; the sample count or time span was insufficient. These outcomes do not identify a cause or credit comparison. An exact-wait visual gap can further identify the failing bright-pixel threshold in the left/right dialogue bands, inline book crop, either calendar/HUD crop, scene contrast/warmth controls, or mixed components across the observed samples. The codes do not prove missing artwork or animation, carry no pixel values, and do not change acceptance. The runtime's inline NovelWait/MesWait art is distinct from the title-loading Wait atlas. Its exact original DFM specifies seven 20×20 idle tiles with three eligible updates per tile. The authenticated source atlas has more than 140 opaque bright pixels in every tile when aligned, so a normal tile change alone does not explain failing the threshold of 40 in the fixed book ROI. Following a book-only gap, bounded read-only checks on repeated exact-wait captures can refine it to fixed geometry values: the checked active/visible flags were off, or the original marker's bounds were aligned, partially overlapping, or outside the fixed ROI. Both native snapshots must agree around the same failed frame. This is object state, not proof of drawn pixels; no geometry, image or native values are published and the pause gate is unchanged.

   If the exact VM wait never appears, the strongest bounded observation is
   reported as one of `native_a01_alias_not_observed`,
   `native_a01_identity_not_confirmed`, `native_a01_earlier_pc_observed`,
   `native_a01_later_pc_observed` or `native_wait_state_mismatch`. These are
   sample-based reasons, not a failed native dispatch or skip claim. In particular,
   a later same-script PC does not tell whether the exact wait was passed,
   missed between samples, or represented differently. No other alias, PC,
   flag, raw sample, or process identifier is published.

   Only if all timed samples missed A01 and the owned view changed, a bounded
   read-only probe checks the pinned AVG object's type and ready state at the
   deadline. Its only outcomes are `native_a01_avg_absent`,
   `native_a01_avg_not_ready`, `native_a01_avg_ready`, and
   `native_a01_avg_uncertain`. Absence is at the deadline only: AVG might never
   have been entered, or might already have exited. Readiness without A01 does
   not establish which loader or route ran. Unreadable, unstable, untyped, or
   late-arriving A01 observations are uncertain. None produces a reference or
   changes the VM or visual requirements.

3. Save only `title.png`, `pause.png`, `wait.png` and `wait_atlas.png` within the mode-0700 in-job directory. The calibration role provides no measurement manifest. Terminate it and re-extract the same pinned ZIP before the independently started native measurement, and again before the independently started Godot measurement so prior writable game files cannot contaminate later roles. One same-endpoint calibration trace never validates itself. The paired stages, existing anti-replay and invalid/missing phase checks are unchanged.

The calibration and subsequent measurements are distinct. Even when the native calibration uses a logical snapshot to establish reference selection, the paired verdict is still visual only; it neither asserts a matching port logical wait nor claims complete motion or audio timing. No raw game, sources, links, credentials, title/audio/pause frames, or unfiltered logs leave the ephemeral job. A successful real calibration and an independent capture pair are still needed. Local observer tests use generated bytes, statuses and windows only.

### Real pair on an owned Wine virtual desktop

The explicit owner-approved `real-virtual-desktop` mode uses separate fresh
named Wine desktops for the pinned original calibration and original capture.
The port remains direct. Original resources are re-extracted unchanged at the
same boundaries. The independent native grab cannot use the desktop XID as its
receiver: the child rechecks the supplied binding, exact native PID/focus and
geometry, and the parent chain before moving/pressing, at the first check after
release, and before sealing evidence. Mouse-up cleans up an already-issued
button-down on the private display even after focus loss; a failed following
guard aborts before accepting a frame. The original capture's mapped executable
is checked against the pinned PE. The diagnostic Wine trace is not enabled.

Both sides wait for neutral title readiness outside recording. The capture
then independently hashes and checks its fresh neutral frame before moving
onto Start. The original also requires exact native neutral art on that
frame and exact Start hover art before pressing. Bounded readiness/check
failures publish only `original.not_title` or `port.not_title` for the title
gate. Native calibration and measured original hover failures have distinct
fixed statuses; neither sends a button event without exact verified hover.

The virtual mode explicitly uses a version 2 manifest on both sides. It hashes
the actual neutral and actual pre-press frames and records their own capture
timestamps. Verified original hover can take up to four seconds to observe,
and the separate neutral-to-pre-press interval must be positive and no more
than five seconds. The port records its actual pre-press frame after moving
to the same point; the port hover visual response is not scored. The
500 ms guard covers actual pre-press capture to completed release on both
sides. Each side holds Start 350 ms, with time zero remaining the return
from mouse-up. Both comparison passes require v2 in this mode and recheck
the hashes and exact native neutral/hover art. Post-release sample deadlines
and phase/anti-replay gates are unchanged. The legacy direct `real` mode
retains v1, its 70 ms measured hold and original neutral-to-release guard.
Neither mode claims parity in hover timing, VM, or audio.

### Native input diagnostic (no comparison)

The `input-virtual-desktop` selection repeats only the diagnostic in one new
private Wine prefix, using the Wine Explorer settings for a named 640×480
desktop. It can be compared with a previously verified direct diagnostic
without another direct click. Neither the game executable nor its INI
is changed. The original still launches directly as the owned process;
the desktop itself is never a target. The receiver requires the exact
original PID, exact X focus (no fullscreen root fallback), geometry, and
an app child within the named desktop under the authenticated X root. If
that boundary is not visible, it sends no input and reports NOT_RUN. The
X button witness requires agreement at both levels. The asset-free hosted
test requires the same boundary and independent Win32 receipt plus Wine
trace and X button state in both direct and virtual runs.

The owner-only manual workflow's `input-diagnostic` mode uses the same approved
native archive, pinned executable and owned original display, then performs
only the guarded title/hover/Start gesture. It enables Wine 9's X11, cursor,
and message channels only for that child. A small in-memory collector drains
stderr, discards unrelated rows and all raw data, and accepts only fixed
statuses for unavailable, unverified ingress, ingress only, or paired Wine
dispatch. It requires the exact whole-window mapping and, for child X
windows, Wine's exact whole-to-client link. The X11 carrier's window-local
coordinates are not the root click: the immediately following same-thread
mapping must independently verify the owned X root and root point for each
edge. Fixed failure codes distinguish no recognized left-button handler line,
a handler line without the owned binding, an owned down or up alone
(with or without a separately seen unbound opposite edge), invalid owned
edge order or repetitions, unverified root mapping, and an observed
mismatched root point. An unbound opposite edge is not proof of the same
gesture, a particular Wine capture target, or a Win32 dispatch.
Premature owned release invalidates the witness as before. A separate fixed
`NATIVE_START_XFOCUS=ROOT_FALLBACK` marker is present only if the existing
last pre-down check used its exact-original fullscreen fallback. Neither a
carrier line nor X focus proves the game's Win32 focus or callback.
A fixed `NATIVE_START_XBUTTON` status is independent of Wine's input
trace. A bounded helper queries the exact owned X root and child at the
Start point, before, during the same 350 ms hold, and after the guaranteed
release. Only off/down/off earns `OFF_DOWN_OFF`. Wrong root, child, or point,
or unavailable query, cannot earn it. The helper selects no X events and
makes no requests that change the display. Server state never proves a
Win32 delivery, callback, or paired comparison.
The Wine dispatch criterion
remains a separate exact client-position check. Wine dispatch is not a native
title callback or an A01 observation. This mode does not start the port,
write references, or grant comparison credit; it always returns NOT_RUN.

On a failed real opening, the worker may report one fixed `OPENING_STAGE` for calibration, restoration after calibration/original, original or port capture, or comparison. It requires the exact role receipt before starting the next stage. Missing, invalid, timed-out, signalled, and unexpected child exits are `NOT_RUN`; old well-formed comparison statuses retain their meanings. The worker never forwards exception details or child output. Timing budgets and visual gates are unchanged.
