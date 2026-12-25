# Windows x86 code-page canary

Run `./tools/runtime_compare/windows_codepage/run.ps1` on the Windows
runner. It builds an asset-free x86 executable without an embedded
manifest, then copies the identical bytes to two fresh paths. Only
the second path gets an external `ja-JP` Fusion manifest. The probe
reports the Windows ANSI code page, DBCS system metric, CP_ACP lead
byte table entries, and a generated CP932 character conversion. It then
compares ANSI and Unicode GDI ink using the same DIB and a verified
Japanese font. The Unicode reference must be nonblank and differ from
a question mark, a noncharacter, and the font's default character.
`gdi_available=0 gdi_match=0` means the native drawing control was
unavailable, not that ANSI text matched.

The Windows contract verifies receipt format, not that the compatibility
manifest works. The sufficient result for these specific API checks is
`acp=932 dbcs=1 cpinfo=1 max_char_size=2 lead82=1 leade0=1 fixture=1`.
A valid successful GDI control additionally reports
`gdi_available=1 gdi_match=1`. Neither result establishes that the
original game initializes Delphi or selects fonts the same way.
The gameplay job is unchanged. The canary uses fonts already installed on the runner and does not
change system settings, install fonts, or access game files.

References: [Fusion application manifest](https://learn.microsoft.com/en-us/windows/win32/sbscs/application-manifests#activecodepage),
[DBCS system metric](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getsystemmetrics),
and [GetCPInfo](https://learn.microsoft.com/en-us/windows/win32/api/winnls/nf-winnls-getcpinfo).

## Opt-in owned-runtime experiment, not a stock baseline

Select `hy-sr-next-ja-jp-compatibility` explicitly in the owner-dispatched
Windows workflow. This profile uses the unchanged, archive-pinned
`SR.exe` and the Windows loader's disposable `SR.exe.manifest` sidecar
with `activeCodePage=ja-JP`. Stock Hy modes do not stage the sidecar
and refuse a fixture that contains it.

Win32 canary run 50129495241 observed process ACP 932, Japanese lead
bytes, the generated CP932 decode and a Japanese-font GDI A/W match
with the sidecar, but system metric 42 remained zero. The compatibility
adapter runs only in this profile on the owned x86 process. It validates
the path, image shape and exact bytes. The owning Python launcher checks
the EXE and INI hashes and exact sidecar before spawning. Delphi's
`push 42` at `0x526e43` precedes the CALL at `0x526e45` to the
`GetSystemMetrics` thunk `0x57c030`; the return address is
`0x526e4a`, not a byte inside that CALL. Other arguments and callers
are untouched. The hook installs before resuming the child; API exports
are resolved only after the first authentic call returns. Direct checks require ACP 932, exact CP_ACP lead ranges,
generated valid fixture decode and invalid trail rejection. A genuine
nonzero return is untouched. A zero return is adapted only for that
verified call; a later Delphi reinitialization runs the same guard.
This does not change the executable file, operating-system locale,
security settings, or audio implementation.

The wire adapter ID, normalized profile and timing report key are
different from stock; the harness still requires the read-only native
DBCS flag, exact stored lead-byte table and nonempty final message span.
A successful run is compatibility evidence, not stock-render or
physical display parity. Generated unit tests cover the gates; actual
Frida installation and qualification require a separate real Windows run.

### Later voiced letter route

`hy-sr-voiced-ja-jp-compatibility` is a separate opt-in profile using
the same compatibility layer, original generic VM observation, and port
`hy.wait.presented` event. It starts from the title and reaches the five
A01 settled waits at **134, 174, 210, 230, 272** with one advance per
preceding observed wait. The matching WAIT_CLICK opcodes are 132, 172,
208, 228, and 270. Exact checkpoint identities distinguish adjacent Novel
waits so a skipped or repeated wait is not accepted. The nonempty Mes span
is required only at the ordinary PC174 checkpoint.

Pinned A01 bytecode shows the PC230 advance executes two newlines,
VOICE_PLAY 1004 at PC240, and TEXT PC248 (25 glyphs) at authored speed 60.
PC250 is the first reveal cursor, not a click wait. Two further authored
TEXT runs (PC258, PC268) reach the actual next settled wait at PC272
without another gesture. This profile reports navigation and UI state,
not audible output, first-ink timing, display parity, or Android validation.

The paired CLI can optionally add `--measure-voiced-ink` to this
voiced route. It sets a port-only witness flag; ordinary routes and the
default voiced route do not sample pixels. This is **offscreen CPU first
ink**, not Windows SendInput, presentation, scanout, or handset timing.
It stamps immediately before submitting the port mouse-down, checks
a passive voice 1004 request and a successfully decoded stream, then
brackets the first newly inked letter ROI between the last blank sample
and first positive sample. The control ROI must be unchanged and the
positive ROI must correspond to the first logical character and persist
on the next observation. An ambiguous or missed first glyph, changed
control, or failed voice decode cannot produce a receipt or retry the
gesture. The optional numeric `port_voiced_offscreen_cpu_ink_us` pair is
reported only after the existing complete route passes, with no bitmap,
text, or raw logs. Unavailability is not a route failure.

The hosted voiced experiment reports the optional boundaries independently.
`HY_COMPATIBILITY_FIRST_MASK_INK` is host monotonic time from its authenticated
pre-`SendInput` grant to the original's first verified timed offscreen
text-mask write receipt. The port result `port_voiced_offscreen_cpu_ink_us`
brackets the first actual changed glyph crop, from a timestamp immediately
before the authenticated Godot mouse-down injection. These are not scanout,
screen frame time, matched input transport, original audio, or Android
measurements. An unavailable boundary is not a route failure and must not
be replaced by the time when the next whole wait settles.

## Optional generated DirectInput input-clock receipt

On a disposable interactive Windows runner only, explicitly add
`-FirstLBufferedFixture` to the command above. This builds a separate
asset-free x86 executable; the ordinary ABI/code-page canary stays
no-input. The fixture calls system DirectInput's legacy 16-byte foreground
keyboard ABI on its own window. It fails closed if it cannot establish an
interactive desktop, own focus, an empty device buffer, or a complete
owned poll/receipt. It does not change focus, event timestamps or any game
state. The default process keeps the system's timer settings and requests
one ordinary L scan-code pair.

The fixture's Win32 messages carry a local marker; DirectInput does not
carry it. Require the marked window pair and independently the expected
ordered buffered pair with a closing empty poll. Only then classify the
old WinMM/precise preflight bracket and receipt clock relations,
without logging times, IDs, event records or the marker. The same fixture
now also samples WinMM and GetTickCount immediately after the clean empty
poll. Both timestamp spans report the first edge outside the existing
0..64 ms sanity window (before-empty, beyond-span, or ambiguous half-wrap),
or within, only after the full independently closed two-channel proof.
Thus a coarse-clock discrepancy can be distinguished from the original
observer's timestamp refusal without adjusting acceptance or executing
a game. An equal time
is not an identity join. This host receipt is not stock gameplay proof,
nor authority to loosen the production gate. No-input, partial, wrong
owner, duplicate/foreign events or a single verified channel cannot
produce the two-channel receipt.

The same opt-in test now launches one separate generated process with
`--highres-phase`. It requests a 1ms WinMM period and pairs the timer
request with restoration, seeks (without input, up to 500ms) an early
coarse-tick bucket where WinMM has advanced by 2–6ms, then confirms a
fresh empty buffered poll in that same phase and sends at most one marked
L pair under the same ownership and 8ms QPC submission bounds. No input
if the period/phase is unavailable; no retry after sending. Only after
both independently ordered channels and the closing empty poll does
`HY_WINDOWS_FIRST_L_PHASE` report whether the coarse bucket stayed stable
through submission and both DI ticks equal the predecessor coarse tick,
alongside the unchanged WinMM and GetTickCount span categories. Matching
DI and marked Win32 pair timestamps in a stable coarse bucket, with both
DI ticks equal to the empty coarse tick yet before the WinMM predecessor,
would falsify that WinMM lower bound **in this generated fixture**.
A changed bucket, unavailable phase, or lack of a negative example does
not prove the original timing assumption. No production acceptance
window is changed.

## Creator-thread dispatch canary

Native runtime PR CI runs the generated-only x86 canary with:

```powershell
./tools/runtime_compare/windows_codepage/run.ps1 -CreatorDispatchFixture
```

It can also be built directly, without the code-page fixtures:

```powershell
cmake -S tools/runtime_compare/windows_codepage -B build/owned-creator -A Win32
cmake --build build/owned-creator --config Release --target owned_creator_dispatch_fixture
./build/owned-creator/Release/owned_creator_dispatch_fixture.exe
```

Three hidden windows prove actual queued dispatch on the selected creator,
the other HWND on that creator, and another creator in the same process.
A layout notification verifies the direct-message control independently.
A fixed same-process, thread-only observer is compared with that baseline.
Both `queued_hook_observed` and `dispatch_only_sent_control_observed` are
successful measurements, not product acceptance. A missing baseline,
ambiguous result, failed hook or failed cleanup does not pass. No game,
input, address disclosure, or stock diagnostic is involved.
