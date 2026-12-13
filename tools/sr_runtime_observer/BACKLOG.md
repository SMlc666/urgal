# Backlog interaction, from a prepared checkpoint only

The observer starts at an ordinary, stable, lower-right-book dialogue wait.
It does not create history, drive the preceding story, restore a save or prove
that a scene boundary was crossed. **History generation remains NOT_RUN** even
if this interaction passes. In particular, the port VM's fast-forward count
is not an original-game oracle.

## Private setup

1. Use a separate preparatory run of the original. Prefer a natural transition
   into a new scene with the prior scene still in history. Keep an independent
   private record of the preceding route, transition and inputs. Disable
   automatic advance and skip. Choose two successive waits with clearly
   different line extents and enough history to scroll. Park the pointer
   clear of the dialogue and scrollbar. Observe that Up opens the latest
   page, a drag to the top reveals older text, pressing a blank margin closes
   without advancing, and confirming once changes the latest history.
2. From this **independent original** record, keep five 640×480 RGB PNGs:
   `before.png` (initial wait), `latest.png` (initial backlog),
   `oldest.png` (dragged to top), `after.png` (next stable wait), and
   `updated.png` (latest page on reopening). These are settled frames, not
   animation samples. Store them outside both Git and the capture directory.
   If the reference itself cannot exhibit the sequence or the two pages
   cannot be distinguished, do not substitute a port-generated reference.
3. Prepare each client independently at the same wait with matching preceding
   history. Use two disposable isolated profiles and focused 640×480 Xvfb
   displays. Keep the same fontconfig environment for the port and probe.
   Store all private screenshots, traces, hashes and manifests outside Git.
   Without independently prepared matched checkpoints, leave this NOT_RUN.

```bash
kit=tools/sr_runtime_observer
run=$(mktemp -d)
probe=(python3 -B "$kit/backlog_pair.py" --root "$run" --native-refs "$REFERENCE_DIR")
"${probe[@]}" capture original --display "$WINE_DISPLAY" --window "$WINE_XID" --depth 16
"${probe[@]}" capture port --display "$PORT_DISPLAY" --window "$PORT_XID" --depth 24 --project "$PORT_PROJECT"
"${probe[@]}" compare
```

## Recorded contract

The probe uses the same guarded X11 sampler as [cold LOAD](COLD_LOAD.md).
Each step is sampled twice, at least 350 ms apart. Only opening, advancing and
reopening allow bounded settling before the first sample. It never retries an
input. A failed observation stops the sequence, records the partial manifest
and releases any held button on the dedicated display.

* Up opens the current latest page. Press near the bottom of BacklogBar,
  drag above and to its left while held, then release. The thumb and text
  must move to the old end and remain there. The bottom thumb check is
  suppressed only under the pressed cursor.
* Press the blank margin to close. The original dialogue must be visible
  before release and stay put on delayed release and another idle interval.
* One ordinary click must reach the next wait. Up must show the updated
  latest page, not the old page or a duplicated visible line of different
  extent.

Replay verifies event order, timestamps, hashes, role, reference identity and
port preflight. It compares scene grids, endpoint crops, book presence and
coarse foreground coverage within the history and dialogue regions. Within
one process it also checks fine ink stability across repeated observations.
This is not OCR: similarly shaped text, offscreen duplicates, transient
flashes, exact scroll index, VM state and audio are not established. Font or
layout differences can require investigation of a failed visual comparison.

Capture exit 0 means RECORDED only. Comparison yields PASS (0) for the narrow
sampled route; FAIL (1) for a port mismatch after a valid control and matching
starting frame; NOT_RUN (2) for missing references or a missing side;
ENVIRONMENT_BLOCKED (2) for invalid evidence, references, original route,
preflight or initial checkpoint. Compare partial records after a capture
stops. Matrix callers use `backlog_pair.compare_prepared(root, native_refs)`;
the returned scope is `prepared_backlog_interaction` and `history_generation`
is always `NOT_RUN`. Asset-free tests only validate the observer.
