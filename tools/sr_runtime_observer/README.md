# Symphonic Rain runtime evidence kit

This opt-in kit observes a privately supplied original SR.exe without modifying
it or playing on behalf of the script VM. Keep the original, saves, any private
screen captures and run directories outside Git. It is not part of the player
build and ships no original resources. Each evidence channel has a different
scope:

| Channel | What it can establish | What it cannot establish |
|---|---|---|
| i686 Win32 observer DLL, explicitly loaded by its own host | PID, visibility, focus, client geometry, dimensions, cursor and RGB565 frame hash from an explicitly selected game window | Code running inside SR.exe, its script state, or the final audio mix |
| Wine trace channels | Real API entry counts for drawing, surface access, sound and input, from Wine itself | API success unless a return is captured, or equivalent game behavior |
| Game-specific paused GDB profile | Selected execution sites and numeric VM memory in the verified binary | Native payloads from another build, unobserved points, or unperturbed wall-clock timing |
| Standalone slot decoder | Canonical SR10 snapshot fields or inner SR10 in URHY | Producer identity or a successfully restored chart |

## Build and smoke

On Linux with i686 MinGW GCC and Wine available, run
`sh observer/build.sh`. The DLL is an ordinary import of `sr_observer.exe`;
keep both beside each other in a diagnostics directory, not with the game.
With a disposable 32-bit Wine prefix and a display,
`wine observer/build/sr_observer.exe --self-test` must emit `dll_loaded`
and a passing synthetic-frame hash. The smoke fixture, if built, is a separate
synthetic window and must never be copied to the game tree.

## Run original and compare

Use a separate, already prepared, save-free 32-bit test prefix, not a player's
personal prefix. The unattended runner uses a disposable clone, an isolated
Xvfb display, bounded output, a pinned original image and a fresh output dir.
Use `640x480x16` if the original rejects the display mode. A headless machine
without a working audio server can also fail DirectSound initialization.
Pass `--null-audio` to start a private PCM sink just for that run.
For example, with Python 3, Pillow, Wine, Xvfb and xdotool:

```sh
python3 sr_accept.py run --game /private/SR --prefix /private/wine-test32 \
    --out /private/baseline --screen 640x480x16 --null-audio --timeout 60
python3 sr_accept.py run --game /private/SR --prefix /private/wine-test32 \
    --out /private/observed --screen 640x480x16 --null-audio --timeout 60 \
    --observer "$PWD/observer/build/sr_observer.exe"
python3 sr_accept.py compare /private/baseline /private/observed
```

Optional `--mix-summary` uses `parec` on the private sink's monitor.
It writes only 100 ms block hashes and level summaries, never raw audio.
This is the Wine mix, not native Windows audio or direct per-channel evidence.

Use optional `--pointer` only to test one guarded genuine Start gesture. It
requires observed title and hover frames. A 640×480 candidate, a splash, a
Windows error dialog, mouse injection success at the X11 layer, or a nonzero
frame are not a pass on their own. The checker reports the first absent
boundary rather than inferring click dispatch, a scenario change, or any
kind of save from emitted timestamps.

See [VM profiles and save decoder](vm/README.md) for animation updates,
loading, rhythm handoff and save-write/reload evidence. Test with and without
debugging before interpreting timing. The full mix and gameplay cadence require
additional independent captures. No native kind-4 save roundtrip is claimed.

## Aligned evidence

`python3 joined_trace.py /private/joined.json` checks a private capture of a
single test run: pinned original and VM process, ordered Start/a01 evidence,
and timestamped frame hashes and non-silent private mix blocks after the
verified loader return. This is a consistency check of observations from a
controlled launcher, not proof that an arbitrary JSON file came from Wine.
The timestamps are observation times on the same host clock, not calibrated
speaker or display time. A co-capture does not imply a first dialogue wait,
a scored chart, or a successfully reloaded native slot.

For an already aligned background ROI, `rgb565_tone_probe.py observed.png
undimmed-base.png --roi LEFT TOP RIGHT BOTTOM` checks whether each RGB565
component is halved with a floor. A zero delta identifies the pixel
transform in that region, but does not by itself identify the compositor
branch, ordering, or enabling flag. Do not turn this hypothesis into a
screen-wide mask to make the parity report pass.


Use an installed Japanese UTF-8 locale for this SR build. The runner sets
both `LANG` and `LC_ALL` only on its private children: an inherited
`LC_CTYPE=C.UTF-8` otherwise gave Wine ANSI code page 1252 even when its
thread locale was Japanese. A standard Win32 probe distinguished that
case from ACP 932, where Shift-JIS lead bytes are recognized. A run with
the wrong code page is not a text-rendering parity baseline.
