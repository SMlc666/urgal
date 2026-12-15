# Option close: release to first sampled wipe frame

Run separately from the Option roundtrip or acceptance matrix. This is a
private visual witness for the Exit button in **Config → Title**, not a general
animation/latency test. Compare the original and port at the same display
preset, unscaled 640×480, using independently acquired captures and input.
Keep the capture directories, original game files, and raw screenshots outside
the checkout.

```sh
python3 tools/sr_runtime_observer/option_source_witness.py \
  --original /private/original-capture --port /private/port-capture
```

Each directory contains still PNGs and a `frames.json` capture manifest:

```json
{"hover":0,"before":[1,2,3],"release_command_ms":[0,0.3],
 "frames":[["f000.png",-186,-184],["f001.png",-30,-29],
           ["f002.png",-20,-19],["f003.png",-9,-8],
           ["f004.png",1,2],["f005.png",25,26]]}
```

Capture a stable hovered Exit control, then three stable held frames. Enqueue
one mouse release while keeping the pointer over Exit, then sample continuously
with no other input. All intervals use one monotonic clock relative to the
start of the release command; the command bracket only describes
enqueue/flush, not when the game actually receives it or starts dispatching.
Include the still source frame after release and before the onset. Gaps around
release or through the first transition sample greater than 75 ms, absent
control evidence or inconsistent samples block the comparison.

The witness derives distinguishing button pixels independently from each
runner's hover and held controls inside the Exit ROI. It checks that the
post-release sample just before onset and the first sampled frame with
more than 2,000 changed pixels outside that ROI both match that runner's
hover control. This catches a pressed sprite frozen into the wipe source
without demanding exact cross-runner colors. The normal Option roundtrip
checks the motion and direction separately. It does not measure input
readiness, native event timing, the physical first presented frame, or
pixel parity of the whole animation. No conclusion is drawn when the original
does not establish the intended baseline, and supplied manifests are not a
trusted attestation against a party able to fabricate pixels or timestamps.

Exit code: 0 = PASS, 1 = observed port mismatch, 2 = ENVIRONMENT_BLOCKED.
Do not commit capture data or include it in public artifacts.
