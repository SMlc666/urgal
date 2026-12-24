# Opening-only manual Actions reference

The existing #107 workflow already offers public synthetic rehearsal; this is a separate, reviewable wrapper for the first actual opening only. It is manual-only and includes no source IDs, credentials, game files or reference images.

- GitHub can dispatch only a workflow that exists on the default branch. Review this exact source and the #51 opening driver together before publishing. Only the owner may manually select the fixed main-branch checkout. Rehearse is the default, runs generated ZIP tests, and does not read secrets or open Wine.
- Before a real run, the owner would use a dedicated GitHub **environment** on the same public repository, restricted to trusted main and the normal owner approval. Do not use pull_request, pull_request_target, arbitrary source/ref inputs, repository-wide secrets, plaintext screenshot artifacts, or capture caches. Environment rules help admission; GitHub public logs remain public. Do not configure or presume any rule automatically.
- Existing owner-authorized original Drive file ID goes in SR_OPENING_DRIVE_FILE_ID, not chat or code. In the pre-approved reference package mode, the visual checker separately requires independent private references, via SR_OPENING_REFS_DRIVE_FILE_ID only after approval. An optional native calibration mode below uses only the authorized original input instead. Neither mode may substitute synthetic pixels for an actual original comparison. Each value is only a Drive file ID stored as a GitHub environment secret. Do not make a currently confidential Drive file public to make gdown work; an ID is not authentication. Access failure is NOT_RUN. The pinned gdown client starts on Drive's explicit download view of that same ID; it does not try another source after a retrieval refusal. The transfer has a single six-minute budget per approved input. The identical download may be attempted once more only on a typed transport timeout, connection failure, or interrupted body after writing file data. It restarts the same owned staging file from byte zero, with no cookies or resume. Retrieval errors (which may have different causes), TLS/proxy errors, unknown/local I/O errors, a worker deadline, and checksum failures are not retried. Only fixed statuses are published. An ordinary permitted nonpublic download mechanism would need its own separately reviewed source adapter.
- After the owner supplies independently verified digest pins, add checked-in tools/sr_runtime_observer/hosted_opening_pins.json with exactly original_zip_sha256 and references_zip_sha256 as full SHA-256 strings in pre-approved reference package mode, or exactly original_zip_sha256 (SHA-256) and reference_mode (native-calibration) in calibration mode. The checked-in file selects native calibration and contains only the verified original ZIP checksum; it does not contain an access token or source locator. Neither hash is accepted as a dispatch input. The original ZIP's root must contain SR.exe directly or under one wrapper folder. Only the reviewed, exact original checksum allows two wrappers, after the bytes have matched the pin. Game resources are extracted only from that root; other executable and installer extensions are skipped. The small approved reference ZIP contains exactly title.png, pause.png, wait.png and wait_atlas.png, optionally under a single wrapper folder. Links, traversal, duplicates, oversized entries and modified archive bytes are rejected.
- The wrapper reuses #107's authenticated ephemeral Xvfb/Wine setup (16-bit original, 24-bit port, one role cleaned before the next) and #51 opening_first_route.py for capture and comparison. It does not duplicate the driver or add a custom sandbox. Native source ownership and raw X focus are checked; the driver's checkpoint guards decide when one Start click is appropriate. The wrapper accepts only the visual comparator’s bounded structured result and emits an allowlisted status/cursor label, including the first recognized mismatch; mismatched exit status or missing/invalid result is NOT_RUN. It never forwards raw comparator output; worker stderr/stdout are discarded and plaintext captures never leave private runner temp. Fetch secrets are removed from child environments before Wine/Godot. No installer is run from the ZIP; the only original program launched is the separately pinned SR.exe. The private PulseAudio null sink is for Wine DirectSound startup only; it does not establish audio parity.
- Before opening any private captures, the real job refreshes the runner's signed Ubuntu indexes (90-second cap), then acquires the existing package set with a 30-second apt transfer timeout and up to two 180-second download-only attempts. Retries reuse the same apt cache and never bypass signatures or hashes. Only successful acquisition permits the unchanged package install from cached archives, with network downloads disabled. Neither acquisition timer targets the install. Package failure stops the job before any game launch.
- A normal cleanup removes scratch on successful/failed completion; an uncatchable kill/runner failure is not proven graceful, but no plaintext captures or raw logs are published, archived, or cached. Verify run/cleanup on a no-media rehearsal first. MinGW is not needed to run the actual original; Wine i386 is. Gate actual material separately and leave actual result NOT_RUN until action admission and package access are confirmed.

Evidence scope: the no-assets tests exercise generated ZIPs and windows. A standard hosted trial on the pinned original reached an authenticated original title, sent Start, and observed the scene change, but did not verify the first simultaneous VM wait and stable letter frame. No original/port comparison was credited. GitHub workflow dispatch documentation: https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_dispatch.

The real visual verdict does not attest logical VM pause, audio, or frames the observer missed. The no-assets rehearsal imports the exact depth-16 capture path and runs the generated all-stage visual/negative tests, not merely the extraction tests.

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

After an untouched, independent matched NoSync pair passes, an in-memory replay
freezes only the port rain-motion detector's tiles at their first observed rain
sample. It leaves HUD, phase order, timestamps, original frames, and both stored
capture manifests untouched. `OPENING_RAIN_REPLAY` separately reports whether
the comparator finds `rain.static` (including the bracket of the first rain
sample), misses it, or cannot verify the replay. The replay is a sensitivity
control on authenticated captured footage, not a changed game binary, new
observed parity, or measurement of a physical display. It is not scored on a
failed baseline and cannot promote one to a pass.

### Idle title sound (matched NoSync)

`title-mix-virtual` requires both `cache_only=true` and
`diagnostic_nosync=true` on the existing owner/main protected workflow.
It never downloads the game or reference bundle, saves the cache, or
publishes frames or PCM. Original and Urgal start independently on fresh
copies under the same monitor profile; the pointer is placed outside the
menu and the driver sends no clicks. The original’s neutral title is
verified before and throughout capture, and the port’s independently
captured title must keep matching that reference at periodic samples.
The role-owned mixer, receiver and gains are checked at bounded intervals;
only bytes covered by those checks are scored. A muted or attenuated
monitor never qualifies as quiet. The recorder rejects sample holes
rather than treating them as silence.

`OPENING_TITLE_MIX` reports whether both sampled windows contain
sustained audio, the verified port window is all-zero while original
has signal, or the evidence is insufficient. An all-zero window does
not establish that a title track never starts. The worker never prints
audio bytes, identifiers, or stream metadata. This does not identify a
song, prove exact onset, align PCM clocks, or validate any physical
speaker. The separate `ORIGINAL_PAIR` remains `NOT_RUN`: this mode
never presses Start or scores the visual game opening.

### Escape panel at the first settled letter

`escape-panel-virtual` also requires both cache-only and NoSync explicitly on
the existing owner/main protected job. Each role first completes and seals the
ordinary opening capture. The active role must still show the first letter’s
qualified visual wait; the original also passes a fresh pinned VM wait
bracket. Only then can its private X server route the one fixed Escape
press/release. The driver confirms the receiver and releases on the same
display even if focus is lost. X RECORD is evidence of server routing,
not app-handler consumption by itself.

The default original cache is unchanged. Only the cache-only NoSync Esc pair
may explicitly select dispatch input `esc_original_cache: portable` to read
the existing exact cross-OS Hy ciphertext. This does not fall back to the
legacy cache, fetch from Drive, reseed, or save an archive. The workflow
requires a successful exact restore receipt before provisioning, then the
existing authenticated ZIP reader verifies the common archive pin before
either role runs. `PORTABLE_UNVERIFIED` does not establish that the cache is
absent.

An `OPENING_ESCAPE_PANEL` sidecar is published only after the unchanged
paired baseline passes. Each side either gives bounded sampled intervals
from delivered Escape to first row and stable final rows or a fixed
unobserved stage. A final-frame flash, sparse samples or missing key
evidence never count as settled motion; two unobserved roles never count
as parity. Intervals are not physical key-to-scanout latency.

The same trace now reports intermediate appearance cadence without changing
the first/last-row result. Between the first visible row and the first
settled sample, an adjacent pair whose full acquisition envelope exceeds
25 ms starts a new sequence and counts as a blind interval. Four or more
successive dense grabs within the existing motion-ROI tolerance can
establish a sampled repeat if the gap from the first bracket end to the
last bracket start is at least 75 ms; the settled tail is excluded. A long
sampled repeat and blind intervals elsewhere can coexist. No observed
long repeat with any blind intervals is inconclusive, not smooth. The
allowlisted aggregate is diagnostic: similar sampled crops may come from
real held animation states or repeated presentations, and gaps can miss
arbitrary changes. None counts delivered, displayed or dropped frames,
or proves a performance cause. No raw screens/audio or cache upload is
permitted for this mode. The generated X11 probe holds a known moving row
and reports its cadence result separately. Sparse runner coverage is
explicitly inconclusive without failing the existing delivery/endpoint
checks; deterministic samples enforce the repeat and blind-gap distinction.

### Title Data Load click sound

`title-click-sfx-virtual` uses the owner/main cache-only NoSync gates and
private virtual monitors. It observes three clean arms per role: enabled
click, enabled idle and muted click, all already hovering Data Load before
capture. BGM is disabled in every freshly derived profile. The lead must be
quiet. An already-hovered idle arm sends no events and must stay on the same
hover; each clicked arm demands one owned, focus-checked X RECORD Button 1
press/release and a stable Load modal after that pair. The modal proof
independently matches three separated opaque regions of the authored panel,
excluding the pointer, slots and moving thumb; visually unchanged hover,
an unverified receiver, or a lost modal is not a successful exposure.

`OPENING_TITLE_CLICK` publishes only fixed classifications. The bounded
burst versus quiet test can establish a *click-associated burst* when both
quiet controls pass, not its sample identity, waveform, press-vs-release
trigger, clock alignment, hardware latency or game-wide audio parity. Raw
frames and PCM are never exported. This mode never downloads or saves the
asset cache, generates evidence artifacts, starts a story, loads a save, or
changes overall `ORIGINAL_PAIR` from `NOT_RUN`.

### Title Start hover sound, with controlled background and stimulus

`title-hover-sfx-virtual` requires the same owner/main cache-only gate and
an explicit NoSync choice. In each fresh extraction, derive a temporary
profile from the exact authored Full INI, with BGM disabled on both
sides. Each side has separate enabled-hover, enabled-idle and muted-hover
arms. Only the enabled/muted hover arms move the pointer to Start, once
and without pressing it. Original uses the pinned neutral/hover visuals;
Urgal uses a port-only DFM/atlas anchor that excludes the note cursor.

Pre-input audio must be near quiet on the verified private graph.
A sustained bed, a disconnected/attenuated stream, failed hover visual
or quiet/no-hover controls that are not quiet cannot establish the
hover sound. Only a bounded short burst in the checked prefix qualifies;
the cue result is window-bounded and identifies neither a track nor
onset or sample-clock parity. The run never clicks, exports PCM/captures,
downloads the game, saves cache, or scores visual opening acceptance.
A failed run can distinguish recorder faults such as a positive-length
Pulse monitor hole from a capture timeout, slow polling, or window
ownership loss. The fixed stages never expose PCM or stderr and never
count a failed capture as silence.
The [first exact socket failure](https://github.com/SMlc666/urgal/actions/runs/49732637636)
occurred under a nested title-hover role name. The Linux Unix socket path
length is checked in bytes before starting the daemon. Like the title-mix
worker, hover uses one short role name at a time, with a clean private
directory for each arm. A valid Pulse response cannot stand in for
identity of the actual owned filesystem socket; the daemon and recorder
must agree on that exact path.
The subsequent [first port arm](https://github.com/SMlc666/urgal/actions/runs/49734780298)
reached a different refusal, `hover_pcm_storage_failed`. CPython's default
temporary directory is process-cached: after the original role is removed,
the port can still inherit the obsolete default despite its new `TMPDIR`.
The regression recreates each original arm, removes the old directory,
then checks the port with the stale default still in effect. The capture
now explicitly opens its anonymous file in the current role's owner-only
directory and distinguishes file creation from read failures. This does
not classify any failed arm as silence.

The transition through parked PC174 is an **ordinary** dialogue interlude,
not another letter page. Authored A01 consumes the mode-off input at PC140,
then TEXT at PC170 and WAIT_CLICK at PC172. The port's authorized authored
baseline at PC174 had a visible MesWin/MesWait and hidden NovelWait. An
older observer checked the stale letter book rectangle and falsely refused
this checkpoint ([run 66](https://github.com/SMlc666/urgal/actions/runs/49728223656)).
The checkpoint now requires the exact state plus visible ordinary text and
two separately positioned dialogue controls; it still refuses unknown or
black images. PC230 keeps the existing visible letter book and first-glyph
guards. The native PC174/PC230 route still requires a new qualified run.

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

Both sides wait for neutral title readiness outside recording. On the
independent original, a rejected fresh observation can be sampled again
only within the same eight-second readiness deadline. The accepted fresh
frame must pass the calibrated grid and the strict neutral witness together;
only that frame is hashed into the manifest and used as the measurement
clock origin. The capture proceeds onto Start only after these checks. The original also requires exact native neutral art on that
frame and exact Start hover art before pressing. Bounded readiness/check
failures on the independently launched original report the failed gate:
`original.title_readiness_unverified` (two consecutive neutral frames not
observed), `original.title_reference_mismatch` (fresh frame fails the
calibrated art-grid check), or `original.title_seal_not_neutral` (fresh
frame fails the strict native neutral witness). A fresh frame matching the
strict native neutral witness but failing the calibrated grid reports
`original.title_exact_neutral_reference_mismatch` and still cannot be used.
The port still reports
`port.not_title`. These are fixed failure labels, not visual differences or
proof of what the original rendered. Native calibration and measured
original hover failures remain separate; neither sends a button event
without exact verified hover.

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

### Score the first settled wait, not the later idle tail

The combined Start-to-first-wait verdict stops scoring visual states only
after at least four consecutive matching wait samples span 500 ms or more.
A disappearance before that remains a rejected capture. The rain, letter,
Wait preroll, timestamp, and independent-session checks are unchanged; the
full recorded stream, including its unscored tail, is still read and verified
against frame hashes and timing. The standalone opening/escape comparison
keeps its full-window continuity check.

### Rejected comparison evidence

After both captures, a finite set of rejected manifest, frame, image or
pause-continuity checks can report fixed `compare.original.*` or
`compare.port.*` labels. These labels always mean NOT_RUN. An unknown
failure still stays generic; the workflow emits no exception text,
paths, hashes, or captured media.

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

## Optional encrypted diagnostic captures

For owner-dispatched real pair runs only, configure `SR_OPENING_EVIDENCE_PASSPHRASE`
as an Actions **environment secret** on `first-opening-approved`. Use exactly 16
random base64url characters (16 characters generated from 12 random bytes),
save the value in your own password manager, and do not put it in a dispatch
input, repository file, or log. Reuse the same value to open these artifacts.
Example for generating a new value locally: `openssl rand -base64 12 | tr '+/' '-_'`.

An opted-in run uploads at most one `opening-evidence.tar.gpg` on success or
a failed comparison or calibration, if any eligible frames were collected.
It contains the authenticated original and port opening frames with their
manifests, title/pause references, and up to 16 final calibration frames
plus the title and first VM-bracketed wait frame when available. It does
not include the original game archive, game files, Wine profile, or raw
process logs. Only the archive encrypted with GnuPG AES-256 is uploaded.
No artifact is published without a valid secret or if sealing fails.
Public logs still contain only fixed status values. Artifacts expire after
seven days. A canceled or killed runner may not produce an archive.

After downloading the Actions artifact, unpack its outer ZIP, then run
`gpg --no-symkey-cache --output opening-evidence.tar --decrypt opening-evidence.tar.gpg`.
Enter the password when prompted and unpack the resulting tar locally.
The archive is diagnostic evidence, not a PASS or a measurement of any
unsampled phase.

### Encrypted original ZIP cache

For an existing native-only trace, large-window, or diagnostic-matrix run,
select `cache_only` to prohibit a fresh original-game download. It still
requires the existing owner/main environment and exact archive
authentication and digest. A missing or rejected cache ends the diagnostic
with `ORIGINAL_PAIR=NOT_RUN` and `source_cache_only_unverified` before launching
the original, without fetching or reseeding the original ZIP. The option is
off by default and is not accepted by the rehearsal.

For a matched visual diagnostic, select `real-virtual-desktop` with both
`cache_only` and `diagnostic_nosync`. This requires native calibration from
the pinned original, not external reference downloads. The diagnostic
changes only the exact pinned `[SR] FPSMode=Full` field to `NoSync` and
applies it again after restoring the verified archive between calibration,
original capture and port capture. Cache-only runs never save a new cache
or upload captures, even if an old evidence file exists. Ordinary paired
runs keep their authored configuration. This diagnostic does not establish
parity at the authored Full setting.

The separate `original-fps-matrix` diagnostic requires `cache_only`
and native calibration. It runs the same original-only core trace in
three sequential, clean Wine sessions on one hosted runner: authored
Full, NoSync, then authored Full again. Only the middle extraction is
changed, by the same strict one-field policy. Every arm first verifies
the exact authored Full INI; neither Full arm rewrites it. The next arm requires
verified cleanup of the previous one. Treat failed collection as
unobserved, not black or healthy. A difference in sampled condition
rates on one host is not a physical display measurement, a rendering
cause, or original/port parity.

The owner/main manual job, in the existing `first-opening-approved`
environment, can reuse the pinned original ZIP from GitHub Actions cache.
The sole cached file is `opening-original.zip.gpg`; the exact key is the
cache format version plus `original_zip_sha256`. It is independent of the
Drive mirror and of the opening mode. No cache step runs without a
valid `SR_OPENING_EVIDENCE_PASSPHRASE`. That is the same existing secret
used to seal opening screenshot evidence, but is not provided to either
cache action. Rehearsal and the ordinary PR workflows do not restore it.

A restore must report an exact hit. The observer rejects linked, empty,
oversize and nonprivate cache files. GPG is bounded by ciphertext size,
output size, status bytes and elapsed time. Only a single authenticated
AES256/MDC message with a ZIP matching the exact reviewed SHA-256 is used;
checksum and existing ZIP entry rules are still checked before extracting.
An accepted hit makes no original Drive download. A miss or rejected
ciphertext uses the selected Drive source normally; source authorization
and locator checks are still required. Bad entries are not removed or
overwritten.

On a clean miss, the observer checks the reviewed ZIP hash again after
the worker finishes and writes a single AES256/MDC ciphertext
using a private GPG home and a passphrase pipe. Only the resulting
`cache_sealed=true` receipt allows public Actions to save that filename,
including after an intentional `NOT_RUN` and excluding cancelled jobs.
Plaintext ZIPs, extracted data, screenshot archives, OAuth tokens and raw
logs are never included. An unavailable cache or GPG failure is not a
comparison result. A working entry needs a successful Drive fetch at
least once; GitHub can evict it. If the approved passphrase is rotated,
an authorized cache schema bump is needed to seed an already occupied key
without deleting the old entry.

The third approved mirror is independently selectable as `third`. Its
locator is kept in the protected environment, and the workflow requires
its locator SHA-256 before attempting any data fetch. All three sources
use the **same** pinned original ZIP digest. There is no automatic
switch to another locator. If the anonymous gdown path cannot resolve the
URL before receiving data, query the same file through the official
HTTPS byte endpoint once. Its response, not a gdown message or a
successful short range alone, determines full-transfer status. A
confirmed quota HTML page, HTTP 429, denial, redirect or incorrect ZIP
still fails closed.

### A01 later-letter click to first ink (optional matched NoSync)

`letter-continuation-virtual` is owner/main, verified-cache-only and explicitly
matched diagnostic NoSync. This comparator runs the unmodified Japanese desktop
game script on both sides; it does not exercise the Chinese translation patch
or the reported Android device. It first performs the ordinary paired opening. Once
each role's complete prefix capture authenticates, it continues that same owned
instance through exact naturally settled A01 cursors 134, 174, 210 and 230.
PC228 is the final wait opcode, not the parked cursor. Do not click while the
prior sentence is still appearing, or treat a later cursor as a substitute for
an unobserved stop. A missed, skipped or unverified bracket stops that role.

Native A01 identity uses the existing read-only pinned executable VM witness
and independently checked NovelWait pixels. The port loads its normal scene
through an opt-in narrow state observer with fixed bounded tokens, checking
the pinned script, no Auto/Skip, a safe background target and a settled message.
The observer writes small private state changes after Godot draws; it does not
record text, paths from gameplay, frames or audio. Both roles use a single
guarded left-button pair at each stop, with a distinct down and up delivered to
the expected game drawable. X11's record is routing evidence, not an
application ACK. The asset-free Xvfb canary independently requires the generated
receiver to confirm both events and the expected rendered change.

At the last stop the book is at (520,72). The click runs the two authored
newlines, voice 1004, then the TEXT instruction at PC248. A successful receipt
requires a last unchanged (60,120) cell followed by two independently
observed same-cell acquisitions with first-glyph ink at continuation PC250,
unchanged neighboring glyph cells, and unchanged background controls. The
port role also checks exactly one visible cell of the new segment. The native
role does not infer a glyph counter from PC alone. No row is emitted as
observed solely because the click delivered or the script advanced.

`OPENING_LETTER_CONTINUATION` reports per-role bounded down-to-ink and
release-to-ink acquisition intervals or a fixed refusal. A negative
release-relative interval is possible if the first visible response precedes
release. These are software acquisition intervals, not physical scanout,
Android/provider latency, or audio onset. The port projection's small writes
on state transitions and the capture/observation cadence can perturb the
measured interval; interpret it as instrumented acquisition evidence. The ordinary five-checkpoint verdict
does not depend on optional continuation success. This mode does not fetch,
upload, reseal or save the original, and never publishes raw capture data.

The same non-gating `OPENING_SAMPLED_INTERVAL_ADVISORY` used for Album EXIT
can also report one first-ink candidate when both top-level letter roles
are fully observed and disjoint sampled bounds agree in direction under
the down and release anchors. The release bounds are corroboration for
one event, not another defect. [Historical run 49730745988](https://github.com/SMlc666/urgal/actions/runs/49730745988/job/153196022657)
reported original 214–229 ms vs port 164–180 ms from down, and original
154–169 ms vs port 104–120 ms from release. Both sampled interval
separations are at least 34 ms. The advisory leaves the original opening
verdict unchanged and the continuation/current-build acceptance
`not_run`; it neither measures actual ink onset nor diagnoses the
reported Android Chinese-patch lag.
