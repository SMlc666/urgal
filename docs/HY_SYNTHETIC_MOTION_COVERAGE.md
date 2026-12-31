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
| Music Action option wiring | Real Config clicks, saved values, opposite Adventure/Free Play autoplay selections, Hard retains E while Normal folds it to D, actual note judgment and independent MainSound/Keyboard software PCM | Both entry paths each run manual and automatic; swapping the field readers or dropping a volume now fails even if the settings file is right |
| Music Action Animation | Real OFF and OFF→ON clicks; Config Exit persists both types of settings file. Repeat each generated static stage with that single setting changed | Staff pixels before and at D, bounce and clef samples, chart and judgment, and actual Dummy key-voice assignment must remain unchanged within each pair |

The default asset-free runner requires the Auto long-frame and all three
Musicu checks to pass, and verifies the final Musicu completion marker.
These commands reproduce the two checks with generated data only.

```sh
godot --headless --audio-driver Dummy --path . \
  --script res://tests/kogado_hy/test_hy_motion_matrix.gd
godot --headless --audio-driver Dummy --path . \
  --script res://tests/kogado_hy/test_hy_musicu_visual_gaps.gd -- --require-native-visuals
```

- **Auto long-frame debt:** The port advances all elapsed 30 Hz ticks and
  draws only a changed final tile. A 150 ms frame matches the phase and
  pixels of the smooth and jittered references at equal elapsed time; two
  ensuing zero-time updates cannot advance it or publish another image.
  A full round trip ending on the original tile needs no upload. Hidden,
  NovelWin, disabled, one-tile, and invalid-atlas cases check that a logical
  update does not pay for nonexistent animation. These tests do not measure
  how the original presented a frame during a native stall.
- **Musicu:** The strict checks detect SR17 story using the same background as
  Free Play, a successful hit disappearing rather than traversing local
  bounce offsets, and unchanged clef after real GREAT/BAD input. Individual
  gates are `--require-story-bg`, `--require-note-bounce`, and
  `--require-clef-motion`. Timing is the port's configured logical timer.
  Motion does not stand in for native chart timing, a sound clock or audible
  output. `MusicAnime` has no runtime reader on the tested baseline.
  The paired check detects miswiring that suppresses staff effects or sound;
  it cannot provide positive wiring coverage for the missing timed CHAR/BG
  consumer. The native phase, tick, and CERR gates are documented in
  [Musicu top-plane choreography](HY_MUSICU_BACKDROP_EVIDENCE.md).
  The pinned stock corpus does not exercise those dynamic layers.
- **Music Action option wiring:** Both generated entry paths take turns using
  the manual and automatic setting. The actual Window key test distinguishes
  Hard from Normal and synthetic ADP playback is captured on separate software
  buses. An automatic note produces a key voice without a manual score. This
  does not measure the device mix, frame rate or the original.

- **Musicu visible range:** Ordinary generated short (256 rows), long (8192
  rows) and dense equal-time charts use the actual launcher/Timer/player and
  compare the query with the independent inclusive linear rule by row identity
  and order. Every ordinary short/long submission is byte-equivalent at the
  same visible prefix, including the real first note hit and pause/resume;
  dense rows still pass through the renderer's unchanged 256-entry cap. The
  parsed chart owns nondecreasing PCM positions, so locating both inclusive viewport
  bounds and returning a shallow ordered slice retains no cursor or position index. Explicit
  array replacements/changed lengths retain the prior linear rule. Local
  `--bench` prints query and complete CPU tick medians; CI has no machine-
  dependent speed threshold. This is not handset timing or native animation
  phase/return evidence for #688.

Use the normal clean asset-free runner to create the pinned native codec.
Both fixture directories are generated in temporary storage; there are no
checked-in game assets or user saves. The guarded async startup wait only
establishes readiness, not a performance budget. Counts for the Auto checks
are production framebuffer texture submissions, not a count of displayed
video frames.
