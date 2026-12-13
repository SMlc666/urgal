# Prepared map interaction: visible pins, cancellation and a positive branch

This is a proposed sequence, **not** an assertion about how the original
routes a press. The control must actually exhibit it before the port can
be driven. A prepared checkpoint pass does not imply a natural story route;
`story_origin` is always `NOT_RUN`. Port VM traces, masks, scripted answers
and constructed saves do not supply the original reference.

## Independent reference

Prepare separate private test profiles with a matched original and port
at the same stable map (the first a03 map is a useful candidate). First
record a separate original calibration privately: how it was reached,
the neutral view with pointer clear of the pins, each available pin's
settled hover preview, menu rows on the map, and the distinctive stable
destination of a normal selection. Identify the intended destination
independently, not just by disappearance of the map. If several pins share
the same picture, the destination must still be independently recognizable.
Do not use an ambiguous or animated interim screen as the branch endpoint.

Use a private reference directory separate from the run. It contains
640×480 RGB PNGs `map.png`, `menu.png`, `branch.png`, `hoverN.png` for
each visible index N, and a `layout.json` object with **only** these keys:

- `pins`: ten distinct [x, y] integer centers for all candidate sites in
  an agreed order, including inactive sites. Verify actual run-time geometry,
  not designer coordinates. Each point must be at least 14 px from the edge.
- `neutral`: [x, y] away from all sites, where preview returns to neutral.
- `previews`: one [index, x, y, width, height] for each available pin,
  in observation order. Index is zero-based into `pins`, not an inferred
  interpreter tag. Use textured, cursor-free regions that visibly change.
- `target`: one of the available indices for the held and final selection.
- `menu` and `branch`: [x, y, width, height] rectangles identifying
  respectively the actual menu rows and the destination-specific artwork.
  Each must distinguish that endpoint from all other reference frames.

All coordinates are pixels on a 640×480 client; no commands, keystrokes,
filenames or executable expressions are taken from metadata. Any geometry
change invalidates old captures. Keep references, layout, original route
records and raw evidence outside Git. In the acceptance matrix, use
`refs/map/` and `map_prepared/` for the reference and run respectively.

## Capture

Use separate, already focused dedicated Xvfb displays. Match the fontconfig
environment of the port. No game launch, profile preparation or VM input is
performed by this probe.

```bash
kit=tools/sr_runtime_observer
run=$(mktemp -d)
probe=(python3 -B "$kit/map_pair.py" --root "$run" --native-refs "$REFERENCE_DIR")
"${probe[@]}" capture original --display "$WINE_DISPLAY" --window "$WINE_XID" --depth 16
"${probe[@]}" capture port --display "$PORT_DISPLAY" --window "$PORT_XID" --depth 24 --project "$PORT_PROJECT"
"${probe[@]}" compare
```

The probe checks all ten pin neighborhoods on the neutral map, hovers
each listed site and moves back to neutral. It hovers the target again,
holds left down, tries Escape to show the menu, then Escape to cancel while
still held. It samples the returned map before release, after the stale
release and during another idle interval. Moving away must restore the
neutral map, then re-hover and one normal click must reach the calibrated
branch. It uses the [same bounded sampler](COLD_LOAD.md) with two frames
per step. Settling polls never repeat the input.

If the reference branch is already visible on the first held press, capture
stops and releases the button without sending Escape. Comparison reports
`arm.branch_visible_on_press` and NOT_RUN for this cancellation route, not a
port failure. This is a sampled observation, not exact native dispatch timing.
If a transition or another state prevents matching the held map, inspect the
partial control; do not conclude a press activated the pin without evidence.

Capture exit 0 means RECORDED only. Port capture first replays the positive
original record against the independent references. Comparison exit 0 means
PASS for the sampled interaction; 1 means port FAIL after a valid control;
2 means missing references, missing run, unsupported control sequence (NOT_RUN)
or invalid evidence / unmatched initial view (ENVIRONMENT_BLOCKED). Replay
even after an interrupted capture. The page grid is supplemented by pin,
preview, menu and branch regions; a small retained menu may be invisible to
the global tolerance. These checks are not OCR or VM proof. They cannot
verify exact enabled flags, identical invisible states, an internal tag,
or frames between samples. Synthetic tests establish observer behavior only.
