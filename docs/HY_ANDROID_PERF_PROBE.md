# Urgal Hy: local Android timing witness

Default exports do not show a performance control. For a **local diagnostic
debug** export, add the custom feature `urgal_perf_probe` to the existing
Android ARM64 preset in a disposable checkout. Do not change the shipping
preset, signing identity, game directory, settings, or saves. This diagnostic
uses the same runtime renderer and public source as the ordinary build; it
does not start an external capture, request Android permissions, or need
credentials.

In the library, tap **下次启动测一次性能**, then open Symphonic Rain normally.
This choice keeps the exact Japanese A01 image requirement. If A01 was
rewritten by a text patch, explicitly choose **下次测书信（兼容文本补丁）**
instead. A changed image can only be measured when the settled A01 wait
and the next newline/newline/voice/TEXT instruction sequence are intact.
A different route remains unmeasured. The probe accepts these two situations:

- **Letter:** At the pinned Japanese SR01 A01 story wait (PC 230, normal text
  speed, visible book), tap once after the current text finishes. Keep hands
  off until the next line begins. Measured touch arrival is the emulated
  primary pointer event delivered to the game, not touch hardware/Android input queue
  time. The logical mark is the first increase in the new VM text prefix, and
  the submit mark is the end of the first actual framebuffer update with
  that prefix. Neither mark proves physical visibility or display latency;
  a missing glyph cannot be diagnosed by this probe. A very fast complete
  reveal can submit during the input dispatch rather than after it.
  A modified script is labeled `source=modified_a01_edge`, never an exact
  original result. `voice_call` times the one synchronous voice handler
  before TEXT, including any archive read/decode and stream setup it
  performs; it does not measure actual playback. `voice=no_stream` means
  the call returned no decoded stream (not proof of silence or a storage
  cause). `compose` and `update_call` bound the CPU work of the first
  resulting texture submission, not GPU time.
- **Room:** At an ordinary fully revealed dialogue wait on 11/28 at 09:00
  within A02, leave it untouched for at least three seconds. Input, loss of
  focus or other scene/control state changes invalidate the idle window.
  Engine callback spacing and texture submission spacing are separate.
  Composition covers building the render state and CPU redraw up to the
  ImageTexture call; update-call time excludes later renderer/GPU/display
  work. A settled scene may submit no update, not zero display refreshes.

Return to the library to copy the one-line result explicitly. All durations
are microseconds; `-1` means no usable sample (including when the fixed sample budget fills), and `NOT_RUN` is not a pass. The
only environment indicators are Android ARM64 and registered native alpha API
availability; the latter is not proof every panel used that path. There are
no screenshots, glyph or message content, file or device names, timestamp
history, automatic clipboard writes, saved diagnostics, or uploads. This
version does not measure GUI button reaction or Android SAF in isolation.

The packaged APK auditor verifies that the ARM64 library and renderer
scripts are present; this is not a proof of successful load or execution on
a handset. `tests/test_hy_perf_probe.gd` uses generated dialogue/VM data with
the Godot touch bridge and actual framebuffer call in headless Linux.
Separate historical authored CPU reference: `tools/measure_hy_letter_next.gd`
uses the original resources locally and distinguishes a deliberately delayed
voice handler; it cannot establish Android SAF, render-thread or scanout
timings, and it is not part of the APK.
