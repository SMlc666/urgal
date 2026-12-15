# Cold, single-slot LOAD and one confirmation

This opt-in route extends, not replaces, [the modal endpoint checks](MODAL_PAIR.md).
It deliberately tests the post-performance **ordinary kind-1** SR10 classroom
slot, not a type-4 performance checkpoint or a port-specific save.

Use two newly launched processes on independent focused 640×480 Xvfb displays.
Give each an isolated empty profile and **a copy** of the same privately verified
native SR00.sav. Never point this tool at a personal save directory. Keep an
independent copy as the fixture. No other numbered slot or numbered companion
may be present. The tool does not create profiles or prove cold startup itself:
record the launch, actual profile path and game version privately. The slot
argument must be the real profile copy for that process. The observer checks
both files before and after. Passing the fixture itself or a hard-linked slot
is rejected before input. A replaced or rewritten slot invalidates the run
even when its final bytes match. These checks do not establish which path
the game actually read internally. The Python capture API requires the
independent source via `fixture=`; the CLI uses the existing `--fixture`.

Use three independently recorded original RGB PNGs: neutral title, the loaded
classroom pause before the character appears, and the following pause after a
single confirmation with the character visible. Both pauses must show Japanese
text and a lower-right book. Keep the fixture, frames, hashes and manifests
outside Git. Use the same font configuration for the Godot process and probe.

```bash
kit=tools/sr_runtime_observer
run=$(mktemp -d)
sh "$kit/vm/build_range.sh" "$PWD" "$run/sr_range"
probe=(python3 -B "$kit/cold_load_pair.py" --title "$TITLE" --loaded "$LOADED" --following "$FOLLOWING"
       --fixture "$REFERENCE_SLOT" --decoder "$run/sr_range" --root "$run")
"${probe[@]}" capture original --slot "$WINE_SLOT" --display "$WINE_DISPLAY" --window "$WINE_XID" --depth 16
"${probe[@]}" capture port --slot "$PORT_SLOT" --project "$PORT_PROJECT" --display "$PORT_DISPLAY" --window "$PORT_XID" --depth 24
"${probe[@]}" compare
```

The gesture sequence is Title → Data Load → occupied row 1 → press LOAD →
drag off and release (dialog must stay selected) → press and release LOAD
inside → observe the loaded wait twice → one real mouse-down into the next
wait → delayed release → hold that same next line. Each step requires two
observations at least 350 ms apart. Opening and the two wait arrivals allow
bounded polling, never repeated inputs. No title jump, VM state write or
forced advance is used. A control that fails mid-gesture retains its partial
manifest; compare it against the valid original before classifying the failure.

Replay verifies gesture order, frame digests and references, then measures
scene layout, discriminating character cells, approximate line coverage and
the book separately. Same-process dialogue ink must stay stable across release.
This is not OCR or continuous video. Short flashes, byte-level save fidelity,
exact live PC, exact text, audio and instrumentation-level causality remain
unproved. The file decoder checks only the supplied fixture. A valid-looking
picture alone never establishes the interpreter state.

Exit 0 on capture means RECORDED only. On comparison, 0 = sampled route PASS,
1 = observed port divergence, 2 = missing run / unusable control / invalid
evidence. An unseeded or mismatched profile cannot substitute for this test;
use `modal_pair.py` for the clean negative. Synthetic CI uses no game files.
