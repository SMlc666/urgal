# Asset-free motion coverage

These checks are software presentation and input checks, not original-game
captures, native Windows timing, real audio-clock accuracy, or physical FPS.
The standard asset-free runner checks the prerequisites and currently
implemented behavior, and prints named OPEN results for specific missing
parity. OPEN is not a pass for that behavior.

| Scenario | Observed in the shipped port | Control |
| --- | --- | --- |
| MesWin Auto | Real Window down/up, selected atlas pixels and texture submissions at supplied 30/60/120 Hz and a deterministic jitter sequence | Freeze selected atlas pixels without changing its phase or its endpoints |
| AVG actor | Real 0x65 pose, eye and wing pixels independently at the same VM wait, clipping/guard pixels and pose replacement | Remove only the eye atlas, remove only the wing atlas, or alias only the second pose image |
| Config to live effects | Actual Config click closes back to AVG; Simple freezes visible actor cells and Normal resumes the feather and eye phase | Verify the downstream raster and scheduler, not just the stored flag |
| Stage soft rule | Real 0x61 stage barrier, old/soft/bright/dark/guard raster at measured ticks, native selector 4 in both caller color directions | Remove sampled interior states while preserving both endpoints |
| Story and Free Play Musicu | Same generated chart decoded through real HyPack; real 0x7c mode 217 and Free Play Window PLAY; actual D key and two judgment tiers, BG and score guard values | Distinct Event2/Song fixture pixels, paired chart/song identity, actual emitted key result and cross-role lyrics |
| Config to live Musicu | Click Timer and lyrics Normal/OFF; same timed lyric record in both roles, visible lyric ink only in the enabled role | Test-created glyph bitmap to avoid host fonts |

The default asset-free runner requires all three Musicu checks to pass and
verifies the final completion marker. Auto long-frame debt remains **OPEN**:
the first command below is expected to fail on this baseline. The second
reproduces the passing Musicu CI gate with generated data only.

```sh
godot --headless --audio-driver Dummy --path . \
  --script res://tests/kogado_hy/test_hy_motion_matrix.gd -- --require-no-auto-debt
godot --headless --audio-driver Dummy --path . \
  --script res://tests/kogado_hy/test_hy_musicu_visual_gaps.gd -- --require-native-visuals
```

- **Auto long-frame debt:** 150 ms followed by two updates with zero elapsed
  time can publish two more images, and changes the selected color during
  zero elapsed time. Three ordinary 50 ms updates show the reference phase.
  The strict check rejects debt drained by zero-time frames; it deliberately
  does not choose whether the original would coalesce or skip elapsed cells.
- **Musicu:** The strict checks detect SR17 story using the same background as
  Free Play, a successful hit disappearing rather than traversing local
  bounce offsets, and unchanged clef after real GREAT/BAD input. Individual
  gates are `--require-story-bg`, `--require-note-bounce`, and
  `--require-clef-motion`. Timing is the port's configured logical timer.
  Motion does not stand in for native chart timing, a sound clock or audible
  output. `MusicAnime` has no runtime reader on the tested baseline; do not
  invent which visual layers it should gate without native evidence.

Use the normal clean asset-free runner to create the pinned native codec.
Both fixture directories are generated in temporary storage; there are no
checked-in game assets or user saves. The guarded async startup wait only
establishes readiness, not a performance budget. Counts for the Auto checks
are production framebuffer texture submissions, not a count of displayed
video frames.
