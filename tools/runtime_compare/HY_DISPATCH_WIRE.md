# Hy dispatcher state wire

The pinned original SR.exe has one VM dispatch-one boundary. Its fixed
observer, `native/hy_sr_dispatch.js`, reports metadata at entry and normal
return of that function for the active AVG VM. It emits dispatch barriers
(yield, wait, pending or halt), not every opcode. It does not test a scene,
PC, wait type, text status, or game route before emitting. It does not call
game code or expose an address parameter. Adding a different script
checkpoint on this build is a profile change, not a new hook.

The launcher must verify the exact executable SHA-256 before creating its
own child and supplying the fixed script to the existing inline lifecycle.
The script also verifies the mapped path, PE32 x86 module base and size,
unpatched entry prefix, direct caller, and active AVG receiver. It never
uses an externally supplied PID. It reads only short fixed state fields,
not text, memory blocks, pixels, saves, or media. The VM receiver is read
from Delphi's EAX argument, retained only for that invocation, and checked
against AVG before and after. Unknown controls are distinguishable from
known, hidden controls. An unreadable or malformed runtime field
produces a fixed unavailable reason, not a guessed milestone.

The non-privileged `decode_message` validates the fixed payload and
returns `{event: "hy.vm.dispatch", t_us, fields}`. Fields contain the
before/after script alias, script ID, checksum, signed PC, raw wait kind,
halt/pending flags, AVG modes, yield, text completion, and typed visibility
status. The host's callback clock is not presentation timing. Different
game profiles select and normalize these typed rows outside the child.
On A01, the first-letter rule is simply one such selection: PC 132→134
with normal wait and settled visible Novel controls. No first-letter rule
is in the observer. See the pinned dispatch and show analysis for the
distinction between opcode-handler return and actual PC commit.

The generated test executes the exact producer JS on fake memory and two
distinct script paths, then validates the flat source rows in Python.
It does not start the original game or test relocation/timing.

## Godot side and comparison

The Godot observation is `hy.wait.presented`: only a settled wait with
the authored Novel panel, text and wait control visible qualifies. It
contains the script alias, ID, image digest, checksum, PC, and presentation
kind, never the rendered text. The player does not know which PC the test
is asking for. Repainting one wait produces one observation; entering a
different settled wait produces another.

Bind an already verified port tree with `bind_hy_letter_profile.py`. Apply
the Hy profile to each complete observation stream with
`normalize_observation.py PROFILE SIDE RAW.jsonl`, then compare the two
normalized traces using `compare.py PROFILE LEFT.jsonl RIGHT.jsonl`.
Projection rejects the wrong adapter/build, missing terminator, or
nonmonotonic clock. Logical equality here says nothing about visual
or input latency. Game data, audio, text, pixels and original copies are
not part of the profile or receipts.

The second authored wait can already be an ordinary message panel rather
than a Novel panel. The same dispatch hook in observation wire version 2
adds the typed Message controls. In the pinned TSubWinUnit published
field table, MesWin is +0x78, MesBack +0x50, MesText +0x58 and MesWait
+0x5c. The authored tree places MesText under MesBack under MesWin; the
marker is a separate sibling. A wrong parent is not a ready message wait.
Godot emits both presentation kinds at the same settled-frame boundary.

The two-wait route reports the observer-clock interval between the
verified letter and the following settled message. This diagnostic
includes the ordinary advance and reveal; it does not measure input
delivery, the first visible glyph, audio, or display completion. It is
not a pass/fail timing tolerance.

The same dispatcher reports the retained ordinary-message interval from
`TSubWin+0x1f0` and the game's text delay percentage. A retained interval
of zero is meaningful; `-1` means absent or invalid. Native Mes setup at
`0x43136c` stores zero if the parent MesWin is hidden at entry; this is
one possible cause, not something a later observation of the skip flag can
establish. Pacing values are diagnostic only and do not change route matching.

The retained native cell span is the difference between the end and
previous endpoint of the appended ordinary-message run
(`TSubWin+0x1ec` minus `+0x1e8`). It counts logical cells, not visible
ink or paint calls. Logs include only the numeric diagnostic receipt.

A selected native text wait is usable only if the resident Delphi runtime
has double-byte classification enabled and its complete lead-byte table
matches CP932. This is measured in the verified original process, not from
the runner's console encoding. The table is built from `GetCPInfo(CP_ACP)`
behind `GetSystemMetrics(SM_DBCSENABLED)` at `0x526e43..0x526e94`, and
both Novel and Mes input use its classifier (`0x5269ec`). Missing or wrong
qualification refuses before a follow-up advance or timing comparison.
A passing qualification shows the classifier's setup, not glyph pixels:
the original uses `TextOutA` on the paint path, which must be verified
separately from code-page setup before asserting visible-text parity.

The first reproducible two-wait measurements on hosted Windows
([run 41](https://github.com/SMlc666/urgal/actions/runs/50126985060)) are
logical navigation results only. The native retained span was zero even
though the verified authored message contains 23 CP932 character pairs
and an ordinary wait does not reset the message endpoints. Do not use
those intervals as timing evidence. The two-wait route now also refuses
a missing or empty span for its explicitly nonempty final message.
