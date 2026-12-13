# SR private VM evidence

This is a companion to the external window observer, **not** an injected
module. It is optional, reads an explicitly selected test instance, never
attaches, never launches, never changes game data, and never writes a process
instruction. It is restricted to one 32-bit SR.exe SHA-256. Keep captures
outside source control and the original directory. GDB stops distort time;
use a separate run without any debugger for frame timing.

## Two independent entry points

* For offline save inspection: `./build_range.sh /path/to/urgal` followed by
  `python3 save_view.py /private/test-copy/SR00.sav`. The pinned Urgal C++
  range codec decodes one numbered slot, checks exact decoded size and
  requires a canonical re-encode. Both snapshots are reduced to numbers;
  no text, raw data, or player identifiers are printed. A URHY v1 outer
  digest is checked but **not** the serialized presentation-state schema or
  its inner digest. The underlying SR10 data may belong to a legacy
  Urgal file; its magic alone cannot prove a Windows producer. Failing the
  canonical check is inconclusive for other versions. `match_save` only
  correlates a return with selected metadata: require a fresh file captured in
  the same run and independently verify a reload before claiming persistence.
  Type 4 never implies a completed chart.
* For a private, deliberately paused SR.exe in a **Python-enabled GDB with
  hardware execution breakpoint support**, set the environment before GDB starts:
  `SR_VM_EXE` = path to the pinned SR.exe, `SR_VM_PROFILE` = one profile below,
  `SR_VM_LOG` = a new unshared JSONL file. From GDB, source the absolute
  path to `sr_vm_gdb.py`. The local file hash and the target's resident PE
  header and entire mapped code section at the preferred base are checked.
  Rebased, altered, unsupported and unreadable targets must be treated as
  unverified. The tool requests only four hardware execution sites. Resume
  the test explicitly. If the debugger transport cannot arm them, do not
  fall back to software breakpoints; mark the capture unavailable. An
  unhit breakpoint, an absent or empty file, or a stopped clock is not a
  successful observation. Use a private timed runner to cap total duration.
  In the tested Wine 9 run, GDB's default stop on `SIGUSR1` ended the batch
  prematurely after valid early records. For that verified environment, use
  `handle SIGUSR1 nostop noprint pass` before continuing so the signal still
  reaches Wine. Treat any other unexpected debugger stop as incomplete
  evidence rather than suppressing it or interpreting later absent hits.
  A capture stops the debugger at 600 animation records or 2048 other records;
  end that run rather than mixing multiple profiles or sessions. Check GDB's
  reported inferior PID against its own session; do **not** equate Wine's
  Windows PID, a Unix PID, and a debugger PID without proving the mapping.
  `host_monotonic_ns` uses the debugger host clock, not the game's timer.

## Evidence profiles

All observations refer to the state **before** the listed instruction.
Addresses are for the pinned image, not portable offsets to try on other builds.
Time-critical events from repeated runs must not be concatenated as one run.

| Profile | Observations and limits |
|---|---|
| opening | `442EA8` Start callback, `420744` call to create the a01 AVG, `435453` actual loader return AL, `424ABD` completed instruction batch. Only a successful return, alias a01, script 1 and matching checksum allow `scene_loaded`. `first_wait` additionally requires post-WAIT PC 134, kind 1 and no halt or pending answer. This does not prove a presented dialogue frame. A SideWin branch may not request a01. |
| loading | `43544E` scene load request, `4241C8` signed alias lookup index in ESI, `42420F` script-loader return AL (not called on a cache hit), `435453` scene-loader return AL. Caller discards this last status; a failed return and an unobserved call are distinct. |
| animation | `435A62/6E/AA/B6` call stage, message, MenuWin, and map update respectively. EDX is the supplied tick increment and CL is an input/advance flag. Calls are not proof of a resulting frame, visibility or one tick per render. |
| chart | `426CCE` kind 4 and pending set after 7C but **before** writing the post-instruction PC, possibly stale gauge. `421D33` scenario gauge reset to zero, `421D67` chart-open return AL, `421EA2` joined outcome (scenario path only if ESI zero). A failed open can skip the result path. |
| result | `421E82` gauge copied, `421E98` override 59 committed, `421E9C` **intent** to write zero (not yet written), `4358C7` result supplied in EDX. The same numeric zero may have several causes. |
| handoff | `4358C7/CC` call and join. A successful delivery requires corresponding kind-4 pending to clear, one additional stack word equal to the original EDX/gauge, same script/PC/song. The join is also reachable by non-rhythm routes. `424A4C` dispatch reset and `424ABD` batch end distinguish progress from a pending answer. |
| transfer | `426CCE/421D33/4358C7/4358CC` correlate stale → reset → supplied → pushed in one run. Do not assign the exact result writer without a separate result-profile observation. |
| save | `438194` numbered save entry (EAX slot 0–99, EDX Snapshot A, ECX B), `409AC3` payload call ECX length, `438199` caller's return AL, `420D9B` scenario disk-read return AL. A successful triple only yields `save_write` with `disk_verified=false`. The original writer does not check the write byte count. Decoder and independent reload remain required. |

Snapshot A begins at `5DFFF4`, B exactly `E888` bytes later. Only the boolean
'a01' prefix, VM identity and numeric fields are retained. The alias capacity
in the native setter is 64 bytes (40595C), but all 228 tested authored scene
aliases fit in at most eight bytes. No original scene or asset content is included.

## Reproduce the checks

`SR_VM_EXE=/private/SR.exe ./test_vm.sh /path/to/urgal` builds disposable range
helpers, checks the pinned input, uses simulated mapped images, and verifies
strict semantic traces and synthetic slots. Omit the environment variable for
the fully asset-free cases. `alias_check.gd` is an additional private corpus
probe for a built Urgal project with `URGAL_SR_DIR` set. The synthetic tests do
not establish that a GDB transport can install a hardware breakpoint in Wine,
that the original emits type-4 files, or that the original executable accepts
a round-trip save.

## One-run type-4 consistency check (optional)

Use the same safeguards above. Additionally set `SR_VM_RUN` to a fresh random
20-character lowercase hex ID **before** each run. Retain the entire original
JSONL, starting at sequence 1; do not trim, splice or relabel recordings. For a
natural-route claim separately retain the unmodified game/input provenance.
The checker cannot authenticate those facts. A scripted fixture, edited save,
or controlled laboratory stimulus is **not** evidence of a natural route.

* `chart_join`: successful chart open at 421D67 (AL=1, zero gauge), scenario
  outcome at 421EA2 (ESI=0), answer call at 4358C7 and join at 4358CC.
* `story_join`: replace chart open with 435A62 stage snapshots (adjacent
  identical states suppressed). A pending type-4 stage before the outcome is
  useful but does **not** establish successful chart open. A subsequent
  same-script kind-1 PC change is reported separately; it is not a save.
* `save`: separate run, not a fifth hardware breakpoint. Capture a single save
  into a fresh, isolated slot, then reload it. Never use a player's directory.

Run `python3 type4_trace.py /private/run.jsonl`. For `save` append
`--slot /private/SR07.sav --decoder /private/sr_range` (use the actual slot).
The checker accepts only one observed delivery, checking sequence, monotonic
clock, thread, target, executable, script/checksum, song, PC, pending clear,
and the one-word push. This is not proof of future behavior, a particular
result writer, or chart completion. Unobserved is **not** unreachable.

* Exit 0: consistency only, never live certification. Save reports for ordinary
  kind 1 and pending kind 4 are distinct; neither establishes a chart-to-file
  link. Never combine an answer from one process with a save from another.
* Exit 2: partial result-to-answer chain without a prior pending stage, or
  matching physical file metadata without independent I/O. Save AL=1 and
  a canonical file alone do not prove the bytes written or reloaded.
* Exit 1: unverified, missing or inconsistent evidence. A capture at the
  2048-record stop limit is treated as incomplete.

Only if independent I/O instrumentation is available, pass `--io private.jsonl`.
This tool **does not collect** that evidence. Require two records, in order:
`write_complete` (fresh destination, `fresh: true`, after the payload call and
before the save return) then `read_complete` (after that return and before
the successful disk-read return). Both must carry `source: "sr_file_io"`,
`event`, the same `run_id`, `target_pid` (verified mapping), `exe_sha256`,
`host_monotonic_ns` on the same clock, numeric `slot`, and `bytes` and `sha256`
of the **entire observed transfer**, including SR10. Do not substitute
post-hoc file hashes, inferred read events, or the writer's return value.
The retained numbered file must match both transfers, decode canonically
and agree with the sampled VM state. The test runner builds its own fixtures;
its success only exercises this schema and failure controls.
