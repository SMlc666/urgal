# First protected Start route: sampled visual witness

Use the existing #51 opening capture and Wait/rain classifier, not another
launcher. This adapter reports the first ordered **sampled visual** result of
a single Start gesture per role: title → Wait on black → rain → bright letter
→ visible first pause. It is neither a VM wait nor audio/timing attestation.
A missing intermediate is a nonzero NOT_RUN, not proved absence between
samples. A verifiably different observation (e.g. static rain) fails
even if both terminal frames agree. Existing environment/clock/visual gates
remain in force. No output contains frame pixels, raw manifests, image hashes,
input coordinates, paths or tool exceptions.

## Preconditions and next actual run

Only a separately approved owner-triggered, fixed reviewed commit may provision
this job. Requires the #51 opening observer source (base `02af115`) alongside
the reviewed pinned Godot port. Do not run on untrusted PRs. Reuse the public
synthetic CI's already demonstrated Wine32 and authenticated Xvfb setup where
appropriate; that run is not a proprietary control. Independently verify the
original SR executable against the known SHA-256 in `sr_accept.EXE_SHA`, pin
the exact port source and Godot build, and use matching game version, settings,
Japanese font and a fresh isolated profile for each role. The operator or
reviewed launcher supplies the actual client XID and operating-system PID; no
windows are discovered by a generic title search or automatically focused.

In a mode-0700 temporary directory **outside any Git checkout**, privately
supply the same calibrated `refs/title.png`, `refs/pause.png`,
`refs/wait.png`, and verified original 240×352 `refs/wait_atlas.png` as
[OPENING_PAIR.md](OPENING_PAIR.md) already defines. They must not be learned
from the candidate. Missing private calibration is NOT_RUN. No acquisition,
archive processing, download, secrets or workflow are implemented here.

Enter each role with its own ready, dedicated, focused 640×480 Xvfb and
owner-only Xauthority. Use the actual game client XID (not a wrapper or
window-manager process) and verify the observed window belongs to the
supplied PID. The existing Title check guards against a click into a different
screen. Stop the first isolated game and Xvfb before setting up the second;
the one-role adapter does not provision, focus, terminate or clean processes.

```sh
# Set in the approved private bootstrap, not expanded into public logs:
# SR_PRIVATE_PAIR_ROOT, DISPLAY, XAUTHORITY, SR_OPENING_WINDOW,
# SR_OPENING_OWNER_PID and, for port, SR_OPENING_PORT_PROJECT.
# XAUTHORITY must be a private regular file, e.g. mode 0600.
# This switch prevents accidental invocation; it does not authorize a job.
export SR_PRIVATE_OPENING_APPROVED=1
python3 -B tools/sr_runtime_observer/opening_first_route.py capture original
# Bring down the original fixture and set the separately verified port
# DISPLAY / XAUTHORITY / SR_OPENING_WINDOW / SR_OPENING_OWNER_PID.
python3 -B tools/sr_runtime_observer/opening_first_route.py capture port
python3 -B tools/sr_runtime_observer/opening_first_route.py compare
```

Single 640×480 Start (80,48) down/up, no retries. Use an external watchdog
and cleanup on success, failure and cancellation; retain the temporary
manifests/PNGs only transiently to compare, outside Git, and do not upload any
captures, media, references, archive locations, auth files, caches or raw
process logs. Public workflow output should be the sanitized report only;
keep runner/tool stderr and process logs private and delete them with the
temporary workspace. If any approved runtime/trigger, input target or
private-reference prerequisite is still missing, don't run or claim a pass.

Exit `0` = recorded role (`RECORDED_PRIVATE_VISUAL`) or combined sampled
witness (`OBSERVED_VISUAL_PASS`); the former is not a comparison. Exit `1` =
`OBSERVED_VISUAL_DIFFERENCE` with a known stage/reason. Exit `2` = `NOT_RUN`
(insufficient observations) or `ENVIRONMENT_BLOCKED` (bad setup/evidence).
Check the status as well as exit code. This only advances the first route,
not a coverage denominator, all transition timing, hardware or original
parity. A later separately authenticated VM/audio witness may be joined; it
is not a precondition of the first visual comparison.
