# SR window observer (PE32 / Wine)

This is an optional, out-of-process compatibility witness. The MinGW i686
console host imports the DLL normally by its own name, `sr_probe.dll`.
**The observer is not loaded inside the game.** Do not rename it to a system
DLL or install it into the game directory or Wine prefix. Leave the host and
DLL together in their private build directory. No game patches, message
hooks, memory reads, simulated input, or in-game code execution are involved.

## Build and synthetic acceptance

Use a Unix shell and the i686-w64-mingw32 C compiler. GCC 14-posix with the
MinGW-w64 12 headers was used for the initial build.

    sh build.sh
    sh build_fixture.sh

The second command is for synthetic testing only. It generates
`build/fixture/SR.exe` using just fixture.c, with an obvious synthetic
window class and a ten-second lifetime. Its name exercises the same basename
filter as the real test. **Never copy this fixture into an original game
directory** or use it as a game witness. Build it once in a clean, separate
output tree. No fixture or binary is tracked. The smoke test requires a
prepared, disposable 32-bit Wine prefix, a dedicated X11 display at least
640 × 480, and no other SR processes, desktop users, or interactive work.

    export WINEPREFIX=/absolute/path/to/synthetic-only-prefix
    export DISPLAY=:99
    python3 smoke.py

The smoke test requires the linked DLL to return a known RGB565 digest,
reject an empty display and a mismatched PID, identify the synthetic window
in a separate process, capture exact red and green frames, and account for
its frame count. The optional WINE variable is a Wine executable path.
A test-only, no-display known-vector check can also run independently:

    wine build/sr_observer.exe --self-test

## Observation

Use a separate, isolated Wine prefix with exactly one verified original
process. The caller must validate the executable and own the display;
a basename is not proof of executable identity. The launcher can run the
following in the same prefix and display as its private game copy:

    WINEDEBUG=-all wine build/sr_observer.exe --observe 30 100 > private.jsonl

Arguments are seconds (1–300), target sample period in milliseconds
(16–2000), then an optional decimal **Windows** PID, not the Linux PID.
The observer does not launch the game. Prefer a PID if available. Bound
the process externally as well: the observation budget is not a watchdog
for Wine initialization or a blocked output pipe. Keep all traces outside
the repository. Do not record unrelated programs or shared desktops.

* `dll_loaded` identifies the helper, with `scope=observer_only`.
* `window_seen` lists new or changed top-level SR client geometry,
  class, visible flag, target PID, thread and handle. Hidden windows are
  not sampled for pixel data. No titles, keystrokes or text are recorded.
* `window_frame` is a GDI client observation, not a DirectDraw present.
  `frame_hash` is SHA-256 over little-endian top-down row-major RGB565
  without padding, after truncating 8-bit channels to 5/6/5 bits.
  Only hashes leave the helper. Occlusion, blank client surfaces, and
  missing presentation frames are possible. Confirm target geometry and
  known hashes with an independent reference before identifying a scene.
* `tick_ms` uses GetTickCount64, not wall-clock time. `sample_start_ms` and
  `capture_ms` bound the GDI read and hash. The cursor and asynchronous
  left-button sample are null unless inside a focused client. Neither
  button state nor `capture` (mouse capture) proves message dispatch.
  Target-window message delivery requires a separate Wine message trace.
* `capture_failed` never supplies a frame hash. The client limit is
  1920 × 1080 pixels by area, either dimension at most 4096. At most
  32 target windows are tracked. `observer_end` includes sample, window
  match, captured-frame, and error counters; matches count repeated
  observations, not distinct windows.

Exit status 0 means a completed self-test or at least one captured frame.
It does not prove title, gameplay, or native equivalence. 3 means a
cryptographic self-test/provider failure, 4 no matching window, 5 a match
without a captured frame, and 64 invalid arguments. Require a complete,
well-formed stream and independently verify the final scene and target.

## Boundaries

SR's renderer and audio engine may use DirectDraw and DirectSound. The
observer neither calls their game-facing entry points nor recovers audio,
VM state, native input callbacks, or save semantics. To study service-level
behavior use an independent opt-in trace of Wine's own message, graphics and
audio channels with a matching baseline. If those channels omit an event,
a separate debug build of Wine can add source-level trace points to its
own built-in modules. Do not infer those events from window hashes.
