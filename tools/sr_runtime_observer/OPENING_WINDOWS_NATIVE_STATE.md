# Private Windows original state witness (prototype, #51)

A narrow state witness for the first pinned native Windows VM wait.
[The separate opening diagnostic](OPENING_WINDOWS_DIAGNOSTIC.md) owns
physical-screen and input checks. This module adds no workflow, acquisition,
gameplay comparison, or command-line memory reader.

## Provenance and bounds

- Expect a 64-bit observer on native x64 Windows with the pinned x86
  `SR.exe` under a fresh private fixture in `RUNNER_TEMP`, outside the
  repository. The only launch target is this fixed filename, fixed path
  role, and existing SHA-256; the file handle denies writes/delete while
  it is hashed and used by the exact `CreateProcessW` call. No generic
  PID, executable, or address can be supplied as an observer target.
- A retained original process handle identifies its PID, creation time,
  WOW64 architecture, and executable path. The separate memory handle
  has only query/synchronize and VM-read rights. Verify the actual
  main module's PID, local canonical path, base and image size. A small
  pinned header and three relocation-free code probes corroborate it.
  Accept only reads inside committed readable `MEM_IMAGE` regions of that
  image allocation, with an exact process identity/liveness check on
  each side of the state bracket.
- The cached pinned PE32 declares a preferred image base of `0x400000`
  and no optional-header dynamic-base flag, but has a nonempty HIGHLOW
  relocation directory. Do **not** infer that Windows 2025 necessarily
  mapped it at the preference. Use the verified loaded base plus fixed
  RVAs. The AVG static reference slots have confirmed HIGHLOW fixups;
  both must match their rebased image targets. Probe no heap pointer or
  general memory range. The separate Wine tick-page witness is **not**
  reused; native visual-capture timing must use a separately chosen host
  clock, and cannot be presented as an exact VM timestamp.
- Native A01 script alias, identity, signed PC **134**, and all wait flags
  use the existing Linux witness's exact predicate. Require two coherent
  state samples under the same role for the VM witness. A capture can
  be labeled as state-bracketed only with exact state on both sides; it
  cannot inherit valid visuals, audio, timing or parity from that fact.

## Private driver hookup

Use the native launcher only after the reviewed owner-trigger, private archive
pin, native desktop, and title-role prerequisites are enforced by the driver.
The isolated caller owns the fixture and any broader runner job cleanup.
The launcher retires its read handle and cleans up only its precise retained
direct process; it never searches for or terminates a process by PID.

```python
with launch_owned_original(staged_game_path, role="original") as original:
    # Select the exact owning HWND for original.pid, not a matching title
    # or another process. Verify focus, visibility, window station/input
    # desktop, physical 640x480 bounds and capture role independently.
    vm = original.bind(check_owned_window)
    # Review/verify the native Title→Start release separately.
    private_frame = vm.bracket_exact_frame(capture_verified_owned_window)
```

`check_owned_window(pid)` must return literally `True` only for that same
verified HWND, owner, foreground/focus and geometry. Bind after the window
is verified so loading/relocation has finished, and keep the strict role
checks around the actual screen read. `None` is not a valid exact-wait frame.
For public logs, allowlist `StateError.code` and the existing typed wait
categories only. Do not publish PID, path, handles, pointers, memory bytes,
tracebacks or screenshots. Signal only a diagnostic `NOT_RUN` unless the
separately reviewed full acceptance driver validates both roles.

The witness's generated tests do not assert a live Windows or game result.
Asset-free tests exercise fake rebased images, negative provenance cases,
short/unstable states and frame-bracket loss without launching or reading any
external process.

API references: [PE format](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format),
[ReadProcessMemory](https://learn.microsoft.com/en-us/windows/win32/api/memoryapi/nf-memoryapi-readprocessmemory),
[VirtualQueryEx](https://learn.microsoft.com/en-us/windows/win32/api/memoryapi/nf-memoryapi-virtualqueryex),
and [Toolhelp snapshots](https://learn.microsoft.com/en-us/windows/win32/api/tlhelp32/nf-tlhelp32-createtoolhelp32snapshot).
