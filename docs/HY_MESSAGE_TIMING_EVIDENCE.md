# Symphonic Rain message panel, reveal and timing

Reference SR.exe `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.

## Typewriter and Config

- `427549` obtains the script speed S; positive S gives `floor(30000/S)`
  interval units. Leading CP932 `81 79` gives zero.
- `4361F6..436224` uses the raw `UserTextSpeed` percentage P as an interval multiplier.
  Protection bypasses this: use the authored interval. Unprotected zero P or
  zero authored interval draws immediately, otherwise use
  `max(1, floor(authored_interval * P / 100))`.
- `4317AC..4317BD` adds 100 units per 30 Hz logical update; `431528` uses
  integer quotients to advance the paint range. Config P=100, script S=100
  is nominally 10 printed cells/s, not the port's previous 160 codepoints/s.
  The same S at P=50 is nominally 20 cells/s. No hardware timing claim.
- `447A70/447A94` store +1 on left and -1 on right in the 0..100 range.
  `447AC8/447AFE` store `100 - track_projection`; paired knob rendering
  projects the same inverse back onto the track.

The port keeps its existing fractional progress/checkpoint contract, not an
assertion of native glyph widths, all CP932/control-character behavior, or
displayed first-glyph times. It samples the effective interval when the text
is appended; previously saved in-progress slots still derive their interval
from saved VM speed/protection and current Config. Raw numeric Config values
are not rewritten by this change. Previous port-generated choices and
imported SR.ini share the same Config key, so old-user intent cannot be
reliably inferred or automatically remapped; the corrected slider may now
appear at the other side for the same stored value.

An actual mouse advance requests the reveal without consuming the next
explicit `0x49`; release is inert. Another gesture can advance. Protective
dispatch ignores the reveal input, and a pending choice is selected only by an
enabled row, not by a general background click. The new synthetic test covers
these, equal elapsed time at known factors, zero and the bracket exception.

## Private port configuration recovery

On normal Option Exit, the private installation profile already publishes
`SRConfig.json` and its `SR.ini` compatibility representation using two
independent atomic file replacements. The valid primary JSON remains
first, including the old literal `auto_delay` key. If it is absent or
unusable, the bounded, usable private `SR.ini` is read with the same native
key parser (including legacy `High`/`OFF` and literal milliseconds). The
source installation's INI is only the last fallback. Recovery never
rewrites either private file or the installation; a malformed local mirror
is not partially applied. Either write failure is returned and reported,
and the surviving valid representation is still usable.

`test_hy_config_recovery.gd` drives ordinary authored Option input, saves
both representations, cold-boots the generated installation with the
various primary/mirror combinations and independently blocks each atomic
destination. It checks the entire effective configuration, source-file
preservation and failure truthfulness. This is a port persistence rule,
not new evidence about the original's error handling.

## Separate native follow-ups

- Manual MesLook: TSubWinUnit DFM `OnClick` -> `431BB8`, registration
  `43496D -> 431170` hands off to `4377F8 -> 4373FC` with the native
  overlay capability gate. Established MesWin hide uses `4312E4` state 3
  and restore `431214` state 2, countdown initialized to 5. Background and
  frame draw paths `4317CC / 43198C` crop around the vertical center using
  the half-height × countdown/5 terms of those states; text/buttons do
  not appear on the in-flight crop. Check native dispatch/shortcut/modal
  ownership and other hideable panels before replacing the port's instant
  manual flag; do not reuse the separate NovelWin tone effect.
- MesAuto DFM: seven atlas blocks, one focus, three selected, one Down,
  one disabled, `AnimeWait=3`, `batRoundtrip`. Generic native `4DC184`
  increments one subcount per animation callback. Port currently advances
  once at a 0.05-second threshold, with early exits on several dispatcher
  phases. This is a difference to measure; not evidence by itself that it
  causes visible stutter. Confirm activation/frame sequence with equal-time
  raw input capture before treating this as a display-clock fix.


The native constructor sets the raw delay percentage to 100 at `406A41`. An
absent INI key keeps it (`406EE3`); invalid and out-of-range input also use 100 (`406EE5`, `406F01`). The
native token parser (`5234C4 -> 52A3CC`) rejects trailing nonnumeric suffixes
and also accepts unsigned hexadecimal `$`, `x`, and `0x` prefixes. The Adventure Standard Settings
button independently asks for 100 at `447A36`. Existing in-range profile
values, including values written by older ports, are kept verbatim. There is
no reliable marker distinguishing old port choices from native imports, so
these are not reinterpreted, reversed, or rewritten on load.

## Click to first glyph at a later voiced letter advance

The opening visual pair stops at the first settled wait (A01 PC134).
It does not cover a later click reported as slow. For this check the port
starts normally, then admits three separate confirmed advances and observes
settled waits at PC174, PC210 and **PC230**. PC228 is the wait opcode,
not the already-settled VM cursor. At PC230 the old text is fully visible,
NovelWait is at (520,72), and no Auto, Skip, or modal owns the input.

The next background down event advances the port; its up event is inert.
The exact script runs two newlines, requests voice 1004 and then enqueues
the 25-glyph S5 at TEXT PC248, leaving the reveal at PC250. The first
software glyph appears in the (60,120) crop, separate from the old book
and stationary control pixels. The nominal delay is five logical ticks
at the default text setting; it is not a universal wall-clock constant.

`tools/measure_hy_letter_next.gd` is an opt-in Urgal-only witness. Use the
approved pinned Japanese original assets, a native codec build and a fresh
runtime profile. It does not execute the original or write changes to the
game directory. For example, from the Urgal root:

```sh
work=$(mktemp -d)
mkdir -p "$work/data" "$work/cache" "$work/config"
XDG_DATA_HOME="$work/data" XDG_CACHE_HOME="$work/cache" XDG_CONFIG_HOME="$work/config" \
  godot --headless --audio-driver Dummy --path . \
  --script res://tools/measure_hy_letter_next.gd -- "--game-dir=/path/to/approved-game"
```

The witness records synchronous input-dispatch and voice-handler work,
then bounds the first changed glyph crop between the last blank sample
and the first positive sample after a texture submission. It verifies
that the original voice entry decoded. For a negative control, select a
separate disposable copy with only the voice archive omitted and pass
`--voice-omitted`; it is not accepted as voiced playback. Alternatively,
`--injected` adds a test-only 250 ms wait at the voice handler while
using the real file. Do not compare these controls as independent
physical timing. Failure to observe the exact wait, first glyph, or
control pixels does not produce a latency result.

The output is an in-process Godot measurement on that test host, not
original output timing, display scanout, or Android SAF/provider
performance. A long synchronous voice handler can delay the first
letter glyph even if frame advancement later spends multiple reveal
ticks together. A slow phone still needs its own input/storage/render
trace before assigning the cause.

On Linux with Godot 4.7 and this pinned asset set, repeated independent
port boots with the voice present spent 4.6–5.1 ms in the voice handler.
The containing range for input to first glyph over those trials was
about 150–184 ms. With the test-only +250 ms wait, the containing range
was about 266–306 ms. Omitted-voice controls around 150–184 ms did not
reproduce the stall. This distinguishes a possible blocking path from
the nominal delay without changing the script, reveal speed, or audio
sequencing and does not identify the Android bottleneck.

## Reusing an already drawn MesText panel

Room weather, clock and the wait icon can make the panel redraw while
its message is fully visible. The software path retains one settled
MesText region, with the exact RGBA8 pixels before and after ink. It
reuses the result only for the same bounds, text, font object and font
revision, when every underlying byte matches. Changes in alpha, sprites
or font fallback can therefore invalidate reuse. A transient glyph-atlas
miss never enters this cache. The normal reveal, novel text and wait
icon paths remain independent.

The generated software test compared 70 cached/uncached full frames
including translucent glyphs, changing underlay alpha, font revision and
the moving wait atlas. All RGBA bytes were identical and the hot path
visited no glyphs. On the measured Linux run the isolated text draw
median was 5.52 ms cold versus 0.153 ms hot (p95 7.011 vs 0.387 ms).
This measures the text workload alone; neither Android frame pacing nor
time from tapping to the next character was measured here.
