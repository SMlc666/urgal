# Kogado Hy Engine vs. Symphonic Rain Title Layer — Primary Evidence Dossier

> **Methodology**: Strictly **evidence-driven**. Every class, offset, opcode, and rule below is extracted directly from Ghidra decompilation of `SR.exe` (`analysis_out/decomp/*.c`), embedded PE `.data` / `TPF0` DFM resources, `Script.pak/Scene`, and live Wine WoW64 + 32-bit `ddraw.dll` IAT dynamic instrumentation. Items not yet fully ported are explicitly tagged `EVIDENCED_PENDING_PORT` rather than approximated.

---

## 1. Architectural Boundary: Generic Kogado Hy Engine Core vs. Title Layer

### A. Generic Kogado Hy Engine Core (Reusable Across HyPack / HyScript Titles)
Directly evidenced by the 11 engine units and 20 `THy*` Delphi RTTI classes in `SR.exe`:

| Engine Subsystem | Original `SR.exe` Units / Classes | Verification Status |
|---|---|---|
| Archive & Compression | `THyPack`, `THyCompStream`, `hypack.c`, `hymariel.c`, `hycocotte.c`, `TRangeEncode`/`TRangeDecode` (`0x004bf4a4`–`0x004bfd40`) | **VERIFIED & PORTED (Bit-Exact)** |
| Audio Codecs & Mixer | `THyAcm`, `msm6258.c` (ADP1), `hydsound_acm.c` (RIFF/MS-ADPCM) | **VERIFIED & PORTED** |
| 2D Surface & Blitter | `hyddraw.c`, `THyRGB`, `THyRGBBits`, `THyRGBDib`, `THyRGBtoPixel`, `THyAlpha`, `THyAlphaDib`, `hyrgbeffect_png.c` (FadeMask + ColorKey `#FF00FF`/`#00FF00`) | **VERIFIED & PORTED** |
| Generic UI Primitives & DFM Loader | `THyRGBPanel`, `THyRGBBtn`, `THyRGBNum`, `THyRGBParts`, `THyRGBText`, `THyRect`, `THyRectSet`, `THyTimer` (`hyrgbpanel_gny_timer.c`) + Borland `TPF0` DFM parser (`HyDfmLoader`) | **VERIFIED & PORTED** (parses all 19 `TPF0` forms from any Hy executable; incremental migration of remaining static rect tables in `engines/kogado_hy/profiles/sr_original_layout.gd` ongoing) |
| Tabular / Utility | `THyCsvRead`, `THyHushTable`, `THyCriticalSection`, `hycsvread_mem.c` | **VERIFIED (CSV)** / **EVIDENCED** |
| HyScript Stack VM Core | `script_engine.c`, `vm_opcodes.c` (`0x00`–`0x2B` stack/arith/branch/call/vars) + binary `Script/Scene` index table (`[u32 data_size][u32 count]` + 32-byte entries) | **VERIFIED & PORTED** |
| MPEG-1 / MP2 Video | `SROP.mpg` PS/MPEG-1/MP2 native Highway SIMD decoder | **VERIFIED & PORTED** |

### B. Title Layer (`Symphonic Rain` Specific — Must Live in `SrTitleProfile`, Never Engine Core)
Evidenced by the 7 SR title units (`srdata.c`, `srfunc_sreffect.c`, `vm_opcodes.c` `0x40–0x98`, `gamef_maint.c`, `mapu_subwin_avgu.c`, `menus_ending.c`, `musicu_movieu.c`) and 19 embedded `TPF0` DFM forms:
- **19 DFM Forms**: `TAlbumMenu`, `TAvgUnit`, `TConfigMenu`, `TEndingUnit`, `TExitUnit`, `TGameForm`, `TInternetRankMenu`, `TMapUnit`, `TMovieUnit`, `TMusicSelMenu`, `TMusicUnit`, `TNameEntryMenu`, `TSaveMenu`, `TSongRankingMenu`, `TSongSelectMenu`, `TSplashForm`, `TStageUnit`, `TSubWinUnit`, `TTitleMenu`.
- **Entry Routes (`gamef_maint.c` `FUN_004206e4` / `FUN_00420814`, `menus_ending.c` `FUN_00442df4`)**:
  - `Da Capo` (`&DAT_00583ead`) -> scene alias **`"a01"`** (resolves via `Script/Scene` to `script_id=1`, `start_pc=0x16`, date `11/27 18:00`).
  - `Al Fine` (`&DAT_00583eb1`) -> scene alias **`"t01"`** (resolves via `Script/Scene` to `script_id=109` (`scr0109`, date `12/15 14:30`), `start_pc=0x16`).
  - `Al Fine` / Side panel visibility is gated on `SRSys.sav` global flag **`0x3c` (60)** (`FUN_00403bec(&DAT_005dcb84, 0x3c)`).
- **Song Directory Mapping (`gamef_maint.c` @ `DAT_005ee874`)**:
  - Opcode `0x7C` stores `DAT_005ee874 = pop()`.
  - `TMainThread` `case 1` decodes: `song_num = DAT_005ee874 % 100`, `mode = DAT_005ee874 / 100`.
  - Real `Song/` folders: `SR01`..`SR10`, `SR12`..`SR18` (no `SR11`). Never silently fall back to `SR01`.

---

## 2. HyScript VM Extended Opcodes (`0x76`–`0x98`, from `vm_opcodes.c`)

| Opcode | `SR.exe` VA | Verified Semantics | Status |
|---|---|---|---|
| `0x76` / `0x77` | `0x00426a00` / `0x00426a1c` | `SET_PLACE_ID(0..5)` / `GET_PLACE_ID()` | **PORTED** |
| `0x79` | `0x00426c50` | `PLAY_OPENING_MOVIE()` (`0x0043715c` → supervisor event 2 → MovieUnit) | **PORTED** |
| `0x7A` | `0x00426c68` | `PLAY_ENDING(variant)` (`DAT_005ee874 = pop(); 0x00437170` → supervisor event 3) | **PORTED** |
| `0x7B` | `0x00426c94` | `RETURN_TO_TITLE` (`DAT_005e0da4 = 1`) | **PORTED** |
| `0x7C` | `0x00426c9c` | `MUSICU_START(val)` (`song = val % 100`, `mode = val / 100`, wait mode 4) | **PORTED** |
| `0x7D` / `0x7E` / `0x7F` | `0x00426cd4`–`0x00426cfc` | `MAP_DISABLE_ALL` / `MAP_ENABLE_ALL` / `MAP_SET(idx, bool)` (`DAT_005ee864[0..15]`) | **PORTED** |
| `0x81` / `0x82` | `0x00426d54` / `0x00426d7c` | `ADD_DAYS(n)` / `ADD_MINUTES(n)` + HUD refresh | **PORTED** |
| `0x83` | `0x00426da4` | `SET_RAIN_VOL_PCT(0..100)` (`DAT_005ee860`) | **Dedicated stereo rain pair; no 3D listener emulation** |
| `0x84` / `0x85` | `0x00426dcc` / `0x00426e30` | `CHARA_SHIFT_RIGHT` / `CHARA_SHIFT_LEFT` (3-slot animated shift) | **PORTED** |
| `0x86`–`0x89` | `0x00426e9c`–`0x00426f38` | `SCREEN_FX1_ON/OFF` (`DAT_005e13d6`) / `SCREEN_FX2_ON/OFF` (`DAT_005e13d7`) | **PORTED (State + Signal)** |
| `0x8A`–`0x8F` | `0x00426f6c`–`0x00427080` | `BGM_LOOP` / `BGM_STOP` / `BGM_ONCE` / `BGM_STOP` / `ENV_PLAY` / `ENV_STOP` | **Channel routing, BGM outgoing slot and ENV gain transitions** |
| `0x90` | `0x0042709c` | `UNLOCK_BGM(1..20)` (`SRSys.sav[0x3458 + id] = 1`) | **PORTED** |
| `0x91`–`0x98` | `0x004270b8`–`0x00427294` | Rain intensity (`0..255`) & 5 tiers (read `0..4`; direct tier write `0..3` × `50`) | **PORTED** |

---

### SRSys global flags and Album ending counters

The first eight decoded bytes are one 64-bit bank, not eight route-clear
booleans. SR.exe handlers 0x22 (0x425EBC) and 0x23 (0x425EE8) access this
bank via 0x403BB0 and 0x403BEC. Values are normalized to boolean, and
indices outside 0..63 are ignored on write and read as zero. A numbered
slot restore must retain the active profile's bank.

Album initialization (0x45290E..0x4529DD) counts 0x3C/3B/3A/38/36/34 for
GoodEndNum (+0xBC) and 0x39/37/35 for BadEndNum (+0xC4). Music visibility
and one Good End share 0x3C. SideWin's 0x3D is not counted. 0x7A
(0x426C68 → 0x437170) supplies a credits presentation variant, not a
route-completion flag; showing or skipping credits does not add one.
See the [opening movie ownership evidence](../tools/sr_runtime_observer/OPENING_MOVIE_FRONTIER.md)
for the separate 0x79 event.
No inferred legacy flag is removed: previously introduced bits cannot
be distinguished from authored progress based on the bitfield alone.

`test_hy_srsys_flags.gd` exercises isolated single-bit SR10 fixtures,
clear/re-save, and VM writes. With private resources it also runs ten
original assignment fragments (nine endings plus SideWin) and reloads
their merged profile. This is not a full route or credits timing test.

### Title Music visibility (verified against SR.exe and the default Wine title)

Title entry at `0x00442DF4` clears the root focused index to `-1` and passes SRSys
global bit `0x3C` to `THyRGBPanel::SetVisible` for the member at `this+0x64`.
The title's button table construction at `0x00442C6C` places that member at
index 3; the published DFM's Tag 3 is `BtnMusic`. The default Wine title's
Music rectangle matches unmodified title background, not the button atlas.
The runtime therefore suppresses drawing, hit-testing, and focus enumeration
for Music when the flag is clear. This evidence does not establish the
separate Al Fine or Start/SideWin unlock semantics.

### Title Start and SideWin route selection

`TTitleMenu::BtnStartClick` at `0x00442EA8` tests SRSys bit `0x3D`;
`0x0041EEC0` posts event 0 when clear and event 3 when set. In the original
title loop (`0x0041FD18`), event 3 shows SideWin and waits for input,
whereas event 0 leaves the title loop. The main dispatcher table at
`0x0041FC14` sends event 0 to the call at `0x0041FC42`; `0x004206E4`
starts the AVG unit with ASCII alias `a01` at `0x00583EAD`
(`scr0001` in the original game data). Thus a fresh title goes directly to Da
Capo without requiring another click. Both entry paths are covered by a
synthetic host test and a private original-asset Slice A regression.
A fresh Wine run left the title without displaying SideWin, but did not
successfully reach AVG. The port does not claim parity with native transition
duration, or change the separate existing Al Fine selection guard.

### Root title DFM layout

The `TTitleMenu` resource at SR.exe file offset `0x20FD7C` declares
`TitleMenuPanel → TitleMenu` through runtime `Parent` references, and nine
buttons parented to `TitleMenu`. The port uses those offsets, artwork names,
state frames and emitted component order for rendering, pointer hits and
keyboard focus, rather than the Delphi design-time `Left/Top`. The title
buttons are 8×8 designer placeholders; real sprites (for example TitleStart,
147×72 with three vertical states) provide the on-screen dimensions. Explicit
`AutoSize=false` retains the authored dimensions. Missing or incomplete DFM
uses the complete legacy layout instead of mixing authored and legacy positions.

Native `BtnRankingClick@0x004430D8` and `BtnNetRankingClick@0x00443140` post events
6 and 7. The local Ranking now follows the authored TSongRankingMenu,
native SRSys score banks and supervisor route (see [local Ranking evidence](HY_LOCAL_RANKING.md)).
Internet Ranking still retains its title label, hover, focus and hit ID
without implementing the remote menu or contacting a remote service.
The authored-hidden `ExeTimeText` and `ScrTimeText` are not rendered; no normal
title witness shows them. The original-asset Slice A compares all framebuffer
bytes between the authored and fallback title paths under both Music flag
values. It is not an exact original-executable pixel-parity claim.

### Title ↔ Option star wipe (#53 A01)

The Title Config callback `4431A8` posts event 9. The supervisor uses selector
`0x18` in both directions (`41FF03`, `41FF5C`); the selector enters the Star
rule branch at `41F6F0` and selects kernel 14. `41F908` prepares the outgoing
and incoming surfaces before `41C16E` resets GameTimer (`419644`).
The reverse path persists settings before preparing its wipe
(`41FF31 → 4080B8`).
The timer callback `4195A0` advances at callback indices 6/13/20 for a 5 ms
period, or 3/6/10 for the 10 ms fallback. These are nominal tick boundaries,
not measured wall-clock receipt or presentation; the running timer mode must
be witnessed. The native terminal flag is checked on a later dispatch
(`41B6B9`), with the distinct nonzero-tick gate for 30fps at `416894`.

On the port, 36 authored-menu Window input trials held and released Option
and Return at three logical delivery rates, two holds and all three configured
frame modes. The first oversized pre-release-contaminated delta was
bounded by preparation; the released source differed from the pressed tile,
the first sampled changing rule step was 8, and the page became visually
complete before the terminal dispatch and input unlock. A down at the
terminal composite did not arm a release after unlock; a fresh later
gesture was accepted. These are headless software observations. In a
second CPU pass, restoring the released Config frame dominated close
preparation (median about 12 ms of 16 ms); local save/apply overhead
was below 1 ms. The repaint is required to avoid retaining the pressed tile.

The X11 shape comparator aligns observed coverage, not receiver timestamps.
Its post-mouseup-command timestamp does not prove app receipt, and a stable
target is not proof of input ownership. Physical onset and paired live
ownership remain **NOT_RUN in these controls**. Do not adjust the timer
from the earlier unpaired latency residual.

A separate foreground long-frame test starts *after* the first composite,
so it does not reclassify preparation time as animation. The original
periodic callback (`4DE846 → 4DE708 → 4DEAA0 → 4195A0`) counts in
states 1–7, and `416886..4168B5` consumes the accumulated ticks. In
the migrated runtime, an actual injected 180 ms main-loop delay gave
a shorter engine delta; all 12 full-resource software viewport trials
across direction, rate and first/repeated use lagged the nominal rule
step. The scoped recovery catches up only for consecutive, foreground,
visible, unscaled deliveries near the engine frame cap, within one
extra timer cycle. Focus, pause and visibility changes break continuity.
The narrowed port recovered the nominal step in the same 12 software
trials. This is not a Native Windows presentation or suspension-timing
claim, and the first dispatch and 30fps terminal rules remain separate.


### Title → Free Play selector Windmill (#51)

Title's `443070` callback plays the UI sound and posts event 4. The ordinary
fresh SRSys enables only SR01 (`403B51..403B6B`); `448196..448318` filters the
installed packs before selector indexing. Supervisor event 4 calls the
Free Play branch `41FC5D → 4220D4`. The Title loop already starts via
`41FE8F`; `4221E2` requests looped Track14 after performance. `4176BF..4176EC`
keeps the current track when its index and loop match; do not restart an
already-owned loop merely to open the selector.

`42214D..422152 → 41F908` snapshots the outgoing front and the prepared
`TSongSelectMenu`. The similar later branch at `422560` is ranking-name entry,
not the initial selector. **Supervisor selector 27** selects `FadeMask14_Windmill.bmp` at
`41F7A1`, kernel 14; **Stage selector 26** is a different namespace.
The mode-7 path at `41C13D..41C176` presents the source before progressing;
there is no separate Wait page here. `412488..41250A` uses logical step
`8p` on the interior and copies the complete target at p32. The draw sets
the terminal flag; its later consumption at `41B6B9..41B6D9` returns to
mode 1 and signals the wait entered at `41F863`. Only afterward does
`422168` attach the selector before entering the ordinary UI loop.

The port reuses the released-page wipe compositor and its Full/NoSync vs
30fps terminal delivery rules. The selector is composed offscreen, then the
released cursor-free Title is submitted before interior Windmill phases;
p32 submits even when the mask has already converged. Early inputs are not
transferred into the selector. Invalid or missing mask art falls back to the
existing direct selection, and an empty selection stays at Title. A direct
selector reopen, retry, or return is not a Title Free Play activation. In
particular, PLAY's Wait → supervisor 20 Swirl → Musicu Curtain is unchanged.

`test_hy_freeplay_windmill.gd` uses Window mouse/key input, an independent
scalar mask sample, early/late input probes, malformed and early-saturation
controls, and a controlled game timer. Its optional locally supplied SR
resources also check the real DFM, Windmill pixels and unchanged ownership
of Track14. These are software/dummy-mixer checks, not original executable
display, audio output or physical frame cadence measurements.

### AVG MenuWin DFM descriptors and native stagger

`TSubWinUnit` names `MenuWin` and nine child buttons with Tags 0–8.
`0x00430120` constructs the button array, and `0x00430594` gives zero-based
row `i` Y = `100+32*i`. The controller replaces the DFM's placeholder X:
settled X = `190+10*i` (`0x004339AC`), with offsets supplied by
`0x00433CD8`. Opening starts at `-180`. For ticks `t=1..12`, add
`min(0,100*(t-4-i))` (open) or `min(0,100*(8-t-i))` (close) to settled
X and clamp at `-180`. The next tick changes state. Mouse hits/selection
are gated during motion, and the existing action dispatch waits for the
close to finish as in `0x004359B8`. The positive shared update sends a
possibly batched count to the registered AVG callback once
(`4168B5..4168D7 → 41B6A5 → 4359C2/435AAA`).
The unrelated per-count loop at `41B657..41B66B` precedes this callback.
`433D07` and `433D86` advance the opening and closing positions once;
neither multiplies the advance by the delivered count. After phase 12,
the next update marks the menu ready or hides it on close
(`433CFB` / `433D70`).

The port uses its existing 30 Hz AVG clock, with one opening or closing
phase per eligible delivery even when it spans more than one logical
tick. It retains sub-tick time without replaying coalesced whole ticks.
The READY hover clock, map overlay, and Option transition are unchanged.
In a private port probe driven through Window Start and Escape at A01's
first letter, a five-tick delivery after phase 3 used to submit phase 8,
omitting 4–7 in both directions. Software-submission results are not
physical scanout, original PC frame pacing, or Android behavior.

Original Menu01–09 art is `180×120`, five stacked `180×24` frames.
`THyRGBBtn::ChangeState` / `CallOnAnime` treat Pat* as counts: normal is
frame 0, focus cycles frames 1–3 every four ticks after focus, disabled is
frame 4. The DFM passes sizes, art, and counts into one draw/hit projection;
the no-EXE fallback keeps the same native coordinate rules. Existing action
routes and dimming are preserved. The native controller's additional
state-dependent enable masks at `0x004371A0`, full MenuWin keyboard
navigation, and native rendered-pixel parity are not claimed here.
Explicit DFM-disabled/hidden entries are honored.

### Escape menu backdrop reuse (#53 A15)

MenuWin startup captures the last neutral AVG picture only while its owner
and presentation state are still valid. A live, stable Novel click wait
may advance its counter without changing the authored `NovelWait` tile:
`AnimeWait` is read from the active component tree, and similar elapsed
values are equivalent only within the same complete tile interval. Changes
to any other render field, a different tile, dirty state, manual/animated
panel ownership, or lost capture retain the normal redraw path.

In a Linux headless A01 run using the pinned original script, MenuWin DFM
and nine authored menu tiles, the warm Escape handler median dropped from
3.41 to 0.19 ms. The 112 software submissions matched byte for byte;
sampled first ink, full rows and readiness stayed at their independent
logical landmarks. Some room backgrounds were generated because the full
original event pack was unavailable. The observation is CPU work after
delivery, not a measurement of physical keyboard, screen or Android
latency. It neither changes MenuWin's authored motion nor addresses the
letter advance after an already visible wait icon.

## 3. Ported & Remaining Evidenced Subsystems (Tracked Explicitly, Zero Pretense)

1. **`SR%02d.sav` Full `0xE888` × 2 Snapshot Interop (`srdata.c` `FUN_00404d4c`/`FUN_00404de8`, `script_engine.c` `FUN_00424498`/`FUN_0042432c`/`FUN_00424580`)**:
   - **PORTED & BINARY-VERIFIED**: Native snapshot loading checks two fields that can reject a saved game: `+0xDB0` (`DAT_005e0da4`) is the `halted` flag (`if (DAT_005e0da4 != 0) return 0;`), and `+0xDA8` (`DAT_005e0d9c`) is the 4-byte `scr%04d` header `+12` checksum (`0x306B85E3` for `scr0001`).
   - `HySaveFormat.build_slot()` populates active `+0x0000=1`, `+0x095C` scene alias, `+0x0DA8` header `+12` checksum, `+0x0DB0=0`, `+0x13B8` stage/char sentinels, `+0xE830..+0xE884` audio channels, and a **0 / 59,528 byte-diff** `SnapshotB` matching real `SR00.sav`.
   - **Bare slot text import only (Snapshot A)**: 406088/406198 and 43561A→436354 replay active CP932 rows at +0x14F1 (16 × 53 bytes, inclusive current index +0x1844). +0x13EC is pending reveal, not visible text. 405D90/405E58 use +0x14EC/+0x14F0 for the line ID/read marker; importing does not mark reads.
   - 404D06, 4064AC/4064D0/4065FC and 4066E4/4067A0 establish the separate 1000 × 53-byte history at +0x184C (+0x1881 is physical row 1), inclusive head/tail +0xE754/+0xE758 modulo 1000. Reject bad bounds, unterminated or undecodable referenced rows. An initialized single empty cell adds no backlog entry. Imported rows precede live dialogue in the existing scroll UI and survive authored scene transitions until a fresh start; only a subsequent explicit Urgal save persists them in the Urgal resume state, never in native row bytes.
   - **Remaining**: no proof of per-row speaker/voice IDs (426300→43654C consumes a transient voice ID; +0xE838 is volume). No voice replay, mid-reveal reconstruction, native text export or native 17-row layout parity. Tests use fabricated records and reconstructed post-MAP records with real scripts, not a Wine-produced save roundtrip.
2. **Generic `TPF0` DFM Form Loader (`HyDfmLoader`, 19 `TPF0` forms in `SR.exe`)**:
   - **VERIFIED & PORTED**: Generic Borland Delphi `TPF0` binary stream parser (`scripts/hy_dfm_loader.gd`) integrated into `UrgalKogadoHyEngine.boot()`. Scans any `*.exe` in the game directory and extracts all 19 `SR.exe` forms (`TAlbumMenu`..`TTitleMenu`) with full `THyRGBPanel` / `THyRGBBtn` / `THyRGBNum` / `THyRGBText` component trees and absolute `Rect2i` coordinates.
   - **Remaining**: Incrementally migrate remaining static rect tables in `engines/kogado_hy/profiles/sr_original_layout.gd` to query `engine.get_dfm_component_rect()` directly at runtime.
3. **`TEndingUnit` Data-Driven Timeline & Particle Renderer (`HyEndingTimeline`, `menus_ending.c` `FUN_004455e4`–`FUN_00445e4c`, PE `.data` `VA 0x0058b09c..0x0058b0ac`)**:
   - **VERIFIED & PORTED**: Line-by-line port (`engines/kogado_hy/profiles/sr_ending_timeline.gd`) wired into `HyExtraUiRenderer` and `KogadoHyMainPlayer`. Implements Step 0 init, Step 1 `6060`-tick (`0x17AC`) continuous `9,120px` (`0x23A0 = 19 × 480`) scroll of `ED_Credit01..18` + `ED_Logo`, linear `bg_alpha` fade (`0x2140..0x21C0` -> `128..0`), 256 star specks (`#5FAEF7`), 480 golden trail sparks (`#7D6E37`, 8/tick, `r < 30`, life 60), `ED_Phorni` 4-frame ping-pong trajectory with exact PE `.data` constants (`98, 181, 236`), and Step 2 `32`-tick closing hold. Replaces the old fixed 90s slideshow placeholder.
4. **`Sreffect` Original Rain Particle Loop (`HyRainEffect`, `script_engine.c` `FUN_0042c57c`/`FUN_0042d9d8`/`FUN_0042e0a0`)**:
   - **VERIFIED & PORTED**: Line-by-line port (`scripts/hy_rain_effect.gd`) wired into `HySurfaceRenderer`. Implements 128 raindrops (`x ∈ [0,639]`, `y ∈ [-120,359]`), 2-tick re-randomization, exact `(tier * 64 + 64) / 5` per-layer drop count (`12, 25, 38, 51, 64`), 2-layer depth splitting (indices `0..count-1` behind characters, `64..64+count-1` in front), and `240px` (`0xF0`) vertical streaks with saturated RGB add `0x202020` (`+32` per channel). Replaces the old procedural rain approximation.

### SR01 audio dispatch correction

The dispatch table and downstream filename construction establish channel ownership:
`0x4B` calls `0043654c` (voice pack + six-digit WAV), `0x54` calls `0043670c`
(SE), and `0x58/8E` call `00436804` (environment). The latter two use
`srse%03d.wav` on separate channels. `0x4E/51/8A/8C` call `00436510` →
`00417670` → `004173b4` (`Track%02d.bgm`); their loop option is independent
of the other boolean argument. `0x50/53` control the same BGM gain. `0x83`
instead reaches `00418b60`; the scaled field is consumed at `00418dcd`
for `rain%02dL.adp` / `rain%02dR.adp`. `0x45` sets a text timing parameter
used at `00427549`, not the voice ID. Pending signed pairs from `0x4D/57/5B`
are passed through once. This does **not** establish spatial mixing, transition
timing or voice skip policy.

### Source placement (native request, not a speaker simulation)

SR.exe 417C7C, 41827C, 4186C0 distinguish ordinary (0,0) from 3D buffers
and compare both raw coordinates on reuse. 417248 moves each nonzero
magnitude below 12 to 12 without changing sign; 417DEA–417E10 and 4B2504
establish DirectSound (0.01 X, 0, 0.01 Z). The manager retains this request
only after decode succeeds. Positive Z selects GameForm+4C8 (VolumeRear,
41D058/41D06C); otherwise voice uses VolumeVoice and SE/environment use
VolumeSE. There are no observed 5B sites, so environment positioning is
synthetic coverage only. The optional live test needs Script.pak, EvSE.pak
and Voice/srev{004,046,087}.PAK; it steps verified sequences rather than
claiming to have played the corresponding routes.

Godot playback remains non-spatial. Do not use X directly as stereo pan or
assume a Z convention without the native listener and speaker configuration.
Voice and SE retain their linear gain approximation.

### Environment loop transitions

`4265C0/42664C` normalize the explicit start/stop flags; `427008/427080`
force immediate start and deferred stop respectively. `436804 → 4186C0`
always loops. A new buffer starts at zero only with a true fade-in flag;
otherwise it starts at floor(master × ENV percentage / 100). A match on
file and both raw coordinates cancels a stop without restarting playback.
`43587D` requests immediate start on restore; no saved playhead is inferred.
`4189A4` defers release only for a positive gain and true stop flag.
`41B866…41B96C` moves by two points per tick, applies `40E4B8`, and releases
at zero only for a stop, not for a script mute.

The original corpus has 34 occurrences of 8E, 28 of 8F, 35 of 5A, and no
58/59. The private test independently steps scr0001:03C2/0438 and
scr0112:0A0C/0A76 against the original environment loop. Explicit options
and rear placement use generated ADP1, not a claim of observed script use.

### Native save eligibility and resume types

The AVG controller enables the Save/Load items in states 3 (click wait),
8 (selection ready), and 11 (map ready), not during reveal, transitions,
or rhythm playback (`0x4352D4`, `0x4371A0`, `0x437DEC`).

Native snapshot byte +0 is a resume type, not just an occupied-slot flag
(`0x404F20`, `0x435684`). Type 1 resumes the click wait; types 2 and 3
rebuild a choice or a map respectively; type 4 resumes with an already
available rhythm result, not in-song progress. +0xDB1 is a pending
answer flag, cleared when the original submits exactly one answer.

The ordinary native click wait, validated type-2 choice, and validated
type-3 map waits can be reconstructed. Choices preserve original CP932
row indexes. Maps preserve the 16 authored flags, rebuild the enabled
tag set with the original fallback, and restore the caller's stage.
Either wait submits one raw index to the next script instruction.
Inconsistent snapshots and type-4 rhythm snapshots still leave the
active VM unchanged.

Urgal writes type-3 checkpoints only from a trusted, stable map wait.
New Urgal checkpoints keep the familiar `SR%02d.sav` slot name but use a
versioned Urgal container (`URHY`) for the SR10 payload and Urgal-specific
resume state together. Copy this one file to carry the slot to another Urgal
profile with the matching game scripts. Despite the suffix, the container
is not a save that the original executable can read. Shared unlocks and
settings are managed separately; loading the slot does not roll them back.

Existing SR10 slots with digest-matched `.urgal` companions still load;
loading alone rewrites nothing. An explicit Urgal save replaces the slot
with the new single-file checkpoint. Keep both files until then. With a
bare native SR10 slot only the evidenced native fields are importable;
the port does not invent absent Urgal state. A damaged Urgal container
is rejected, never retried as a bare native slot.

An in-progress mouse press is transient and is never restored. Successful
loads restore script-owned BGM and environment loops, not playhead position,
fade progress, or interrupted one-shots.

Asset-free regressions cover map results, map resume, and map save.
The private original-resource tests exercise the authored maps and
the story route through the first rhythm chart. The import tests use
reconstructed native slots rather than slots saved by the original
Windows executable; they do not establish full cross-executable save
compatibility.

### Dedicated rain audio

`427A2C` runs after stage commit (`427920`) and intensity writes, not on
`0x76` alone. Only place 2 selects a pair. `405940` caps intensity / 50 at
4; backgrounds 1000–1997 add 5, while suffixes 998/999 retain the previous
bank only when already selected. `+E868` stores the zero-based ID, -1 off.
`418C4B` adds one for the resource name. Opening scr0001 commits 2360 and
1585, selecting rain03 then rain08 at intensity 100.

All ten SR.pak pairs are ADP1, mono 44100 Hz. `418B70` requires both L and
R, not the unsuffixed stereo sibling. The port interleaves the decoded pair
for synchronized stereo playback, not the original DirectSound 3D positions.
`418DCD` and `41BA54` use VolumeRear × script gain / 100; the update moves
two points per tick toward the target, then `40E4B8` converts to hundredths
of a dB. Tests check the target and tick law, not wall-clock or speaker parity.

### Original script opcode inventory

The private suite checks instruction widths and top-level VM dispatch cases
for every encoded operation in the 185 original scripts. The current resource
set contains 187 functions, 272,022 encoded instructions, and 95 distinct
opcodes, all with dispatch cases. Its bounded runtime smoke executed 138,260
instructions without reaching the unknown-opcode handler. This measures
coverage of the dispatch table, not original-equivalent behavior for every
case. The playthrough and individual behavioral fixtures measure different
things and should not be replaced by this inventory.

### Music menu row selection

`451544/451C54` bound the runtime cursor to 19 rows despite an extra design
placeholder. `45156C` starts on row 0, stopped, with repeat disabled.
`451CA8/451CC8` step the cursor modulo 19. Play (`451CE8 → 4513C0`) stops
the previous track and indexes `59066C`: 29, 1 through 17, 30. The ID feeds
`417670 → 4173B4` and the `Track%02d.bgm` format at `5818B3` directly.
`451D4C` distinguishes a changed selection while playing from idle selection.
Tests exercise all rows with a mixer spy and decode original tracks 04, 05,
30 and 29 through the title entry in private Slice D.

`4513C0` passes loop=false. At end of playback `451D4C` uses the then-current
mode: 0 stops, 1 advances modulo 19 before playing, 2 plays the same row.
Only the Music menu subscribes to the matching playback completion; a stop
or replacement invalidates the request. The private test seeks near the end
of original Track30 and Track29 to exercise actual Godot EOF notifications.
It does not establish list geometry, native polling timing or sample gaps.

### Title loop and audio ownership

`41FE84..41FE8F → 41F20C → 417670 → 4173B4` requests
`BGM/Track14.bgm`, loop=true and fade previous=true, before Supervisor
Noise. Album and Free Play ask for that same loop (`422823`, `42254D`);
`4176BC..4176EC` returns without replay on identical track and loop
flag. Option, Side and the uncommitted Load screen keep the current
source. AVG entry, committed Load and Music menu request a fade
(`4206FF`, `4207AB/42082F`, `451590`), and confirmed Title Quit
stops immediately (`41FC91`). Boot initializes the BGM multiplier to
100 at `4134FF`; AVG teardown resets it at `420B49`.

The port requests the title loop only at lifecycle boundaries, not repaint
or every input event. It reuses the existing decode worker, WAV cache, native
mixer and outgoing slot. A missing file leaves the title interactive. A private
asset test checks the stored stereo PCM at 44.1 kHz, full loop bounds, and
Album re-entry during the real port's Noise reveal; the test does not measure
native speaker timing or Android output.

### Script-owned BGM gain

`426438 → 436538 → 4173A4` (opcode `0x50`) updates the target gain but
does not immediately set the playback level. `417670` initializes a new
stream at the integer master × script percentage. `41B72F…41B7C7`
moves toward the target by two points per native tick; `40E4B8`
maps 1–99 to (gain − 100) × 0.4 dB and zero to −100 dB. The port
preserves separate title, music-selection, and rhythm playback paths.
The private regression checks both original scr0002 gain sites and
verifies that the same loop is playing through both ramps.

### Outgoing BGM slot

`4263BC/426408/426460/42649C` normalize the popped option to nonzero;
`426F6C/426FA4/426FC0/426FEC` force it on. `417670/41782C` swap the
current and outgoing players only when the current slot is occupied.
An enabled transition retains the old player at its current positive
gain, replacing any older tail. `41B7C7…41B85F` subtracts two points
per tick and releases the outgoing stream at zero. A new track starts at
target gain; an identical track and loop flag do not restart playback.
Tests step original scr0001 (Track13) and scr0106 (Track19) instructions
independently. This does not claim sample-exact output timing, persistence
of fade progress, or that these two scripts execute consecutively.

### Resting and snapshotted actor Y placement

The pinned stage loader at 42AA99..42AAC1 and ordinary placement at
42C093..42C0A6 subtract the loaded panel height from 480, divide the
signed difference by two with truncation toward zero, and pass it to
SetOffsetY (4D4FA4). A 480-pixel panel is unchanged; short poses are
centered and oversized poses keep a negative origin rather than being
bottom-aligned or clamped. Base sprites and eye/feather atlases share
that origin in resting AVG and outgoing stage snapshots. Generated
fixtures test both clipped edges and the unchanged full-height controls.
This does not implement or verify the separate moving-actor compositor.

### Auto-reading delay

The native `AutoSkipWait` field (`5FD110`, `4470C4`) stores milliseconds
as-is, from 0 to 5,000. The ADV default is 2,000 ms. Config arrows
(`447C64`, `447C98`) snap to the preceding or following 100-ms boundary.
On a fresh click wait, `436A94 / 437D95` applies floor(ms × 30 / 1,000)
with a one-tick minimum. The legacy port mixed units and effectively
mapped both 2,000 and 5,000 to 4.5 seconds. Untagged old JSON values
are preserved as literal milliseconds; there is no way to infer whether
a previous build already overwrote an intended value.

In the pinned original AVG update (`435FF7..436031`), the mode-3 Auto
branch checks `418034` before decrementing the counter at AVG `+AC`.
That helper tests the actual voice slot (`Hypatia+3C8`) through
`4B1438` / DirectSound `GetStatus`, not a voice resource name or a
countdown inferred from its duration. Time spent playing in that slot
does not consume the remaining Auto budget. An ordinary input enters
`4369C4`: at zero modal depth in normal wait (3) and reveal (5) modes
it clears persistent Skip (`+82`) and Auto (`+83`), but not held Ctrl
(`+84`). A scheduled release can call `436ACC` from `436039` without
that ordinary-confirm path. This distinction is separate from the exact
native countdown terminal/update boundary.

Generated Godot controls run ordinary mouse and Enter through the
actual viewport, and use silent real playback transports with both
natural completion and explicit stop. They check that an ordinary
confirm retires the modes without crossing the next wait, active voice
holds only the Auto countdown, and independent SE does not. This does
not establish stock playback or absolute timing parity.

### Character-slot full-stage selector (0x65/0x66)

The shared dispatch at 42792C maps operand 0 to the full-stage commit
4278A8 with effect 0 and operand 1 to it with effect 2. The latter uses
kernel 1 (42B448 selector minus one; 411ED7 advances eight of 128 blend
units per tick), so the fade terminates at logical tick 16, not the generic
effect 1/kernel 0 duration of 32 ticks. Existing protected/unprotected skip
ownership is unchanged. These two selectors publish the full staged
background and character bank without transferring actor records across
slots. The other operands take the separate native character-bank path;
this patch does not recreate its compositor. Generic stage opcode operand
1 remains effect 1. The scheduler fixture drives both real opcode sequences
and checks the staged background, donor refusal, midpoint and terminal
dispatch; it does not measure native wall-clock pacing.

### Hosted AVG waits and NovelWin opening (#53 C10)

* Script WAIT (0x48) enters controller state 2. At 436944 the count is
  max(1, floor(ms × 30 / 1000)). At 4359B8 a nonzero update subtracts
  its tick count. Zero still blocks. A negative count selects state 1
  through 4352D4, and a later update dispatches the next instruction.
* A hidden NovelWin queues the 0x40 text (42613C) before 427324 appends
  it to the row. 431D14 starts at five. 4321EC decrements once per
  nonzero update, even for a batch of ticks, then enables the text layer
  on a separate update. 432318 uses RGB gains 128, 116, 103, 90, 77, 64
  in units of 1/128. The hide sequence reverses these gains (431DA0).
* Synthetic coverage lives in test_hy_vm_scheduler.gd and
  test_gdext_hy_codec.gd. The private A01 fixture also checks the two
  authored stage/timer pairs, preserves the positioned prefix through all
  steps, and requires one dialogue entry before the first click wait.

Local X11 observation used opening_pair.py from bec5e92 with independent
640×480 Xvfb displays, Wine virtual desktop at depth 16 and Godot 4.7.1
at depth 24 with Dummy audio. Each row is one fresh title click per side.
Values are port minus original first visible sample, in milliseconds.

| Build | Rain | Bright letter | First wait |
| --- | ---: | ---: | ---: |
| Before C10 | -200 | -400 | -700 |
| C10 run 1 | -200 | -300 | -400 |
| C10 run 2 | -200 | -300 | -400 |
| C10 run 3 | -200 | -200 | -500 |

The observer samples every 100 ms and flags absolute differences above
500 ms. The third first-wait observation spans approximately -596 to
-393 ms when accounting for the adjacent sample gaps. The port still
leads at the first rain frame. No timing offsets were added to the script.


### Uniform Stage selector 3 controller handoff (#53 C10)

The two A01 `0x62` commits (PC 54 and 76, script ID 1) pass selector
3. `42B4DF..42B4E5` falls through to Stage kernel 0. After
`42B38E` binds its buffers, `42B417` selects Stage mode 2.
The ordinary updater checks the fade's completion flag at
`42CB06` before adding the current logical delivery at
`42CB98 → 42EB6C`; `42CD8F → 42E708 → 42EBB4` then paints.
The terminal draw at `412067` marks the fade finished, but Stage
mode remains 2 and AVG state remains 4. The next nonzero AVG
delivery restores normal Stage mode and sets AVG state 1
(`42CB17..42CB63`, `436043..436057`). Only the following
nonzero delivery invokes `435F86 → 424A10`, starting the next
authored timer with its full count. A large terminal delivery
does not consume either later boundary.

The port applies this ordering to Normal selector 3 without
changing the blend, timed draw kernels, or other Stage selectors.
Simple Display and unprotected Skip retain the existing port
paths. This does not establish native window timing or explain
the earlier observed lead before the first rain sample.


### A01 opening ownership and natural NovelWin completion (#53 C10/C11)

* Start's native callback at `4206E4` requests the type-0 transition to
  Wait and then selects Wait mode (5). The uniform kernel uses four
  Q7 units per logical tick and paints the target at tick 32
  (`41F858 → 411DEC/411EC7/412067`). Wait's idle heartbeat advances once
  per nonzero delivery, wrapping at 40 (`41A28B..41A2D3`), not by every
  tick in a batch. Loading performs actual work: `420EC8` creates and
  initializes the AVG and its auxiliary units before `4353F0` loads
  the scene. There is no measured fixed Wait dwell to add to the port.
* The original native preparation is not a script-only load.
  `4353F0 → 435684 → 435931..435964` performs a first `424A10`
  dispatch while Wait owns the display. Then `420984..420989`
  snapshots the prepared AVG panel as the destination of the
  Wait departure. The active AVG tick callback is registered
  afterwards (`4209A4..4209E0`). Before the scoped rain change, a port
  run triggered by Start press/release held the script-entry cursor
  at PC 22 through Wait arrival and the last intermediate departure
  frame, with no Stage wait. The departure target was black. Only
  the terminal delivery activated AVG and dispatched to PC 56 (Stage
  wait); the following positive AVG delivery painted the first
  nonblack scene-body pixels in that probe. The native call order
  proves an ownership divergence, not that the prepared original
  target's displayed pixels are already rain or how long it takes.
* The pinned A01 prefix (script 1, checksum `306b85e3`) uses two
  `0x62` stage commits at PCs 54 and 76, for BG 2360 and 1585,
  each with selector 3. Selector 3 falls to kernel 0 (32 ticks)
  via `42B4DF..42B4E5`, not supervisor kernel 2. The authored
  `0x48` waits at PCs 62 and 84 are 5,000 and 3,000 ms. At PC 92,
  `0x46` changes NovelWin mode; native `42625A` exits the
  current dispatch on a change, even if the panel was hidden.
  Position is set before the first styled text at PC 130; the
  explicit click wait at PC 132 leaves the cursor at PC 134.
* The ordinary native Stage update checks completion before adding
  the current delivery to the uniform effect (`42CB06..42CB98`).
  Painting the target sets the terminal flag (`411E64/412067`);
  a later Stage update sees it and restores normal drawing before
  `436043` releases the VM, still without running the following
  opcode. Before the scoped C10 change, the port dispatched the next
  wait on the terminal update itself. Normal selector 3 now uses the
  separate Stage release described above, independent of the NovelWin
  reveal boundary below.
* `436178 → 431DFC` starts native NovelText, and the ordinary timed
  reveal credits 100 units per delivered logical tick
  (`4322F7..432308`). After the final cell, state 5 checks MesWin
  and NovelWin, sets state 1 and returns (`436061..43608A`).
  A later nonzero AVG update dispatches the next instruction
  (`4359C2/435F86`). The scoped port change preserves this visible
  boundary for a naturally completed paced NovelWin run, reusing the
  logical release gate. `424A7C/424A9D → 406024` commit authored
  reads inside the later dispatcher, not the state-5 completion.
  During the port's release gate the existing save check refuses a
  transient checkpoint and a click cannot consume the next wait.
  User-triggered fill, held skip, zero-delay text and ordinary
  MesWin behavior are outside the change. It does
  not rebase typewriter progress to the supervisor clock or explain
  the previously measured hundreds of milliseconds before first rain.

### Cold A01 rain request while Wait owns presentation

The first stage commit runs the rain selection before the supervisor
takes its destination snapshot: `426797 → 4278A8 → 427920 → 427A2C`, then
`427AAE → 436900 → 436929 → 418B70`. Initial intensity 100, Place 2,
BG 2360 and a previously unset pair select zero-based pair 2, backed by
`rain03L/R`. Native sets initial Rear × script gain and calls the looping
DirectSound Play path for valid buffers before the `420989` snapshot
and AVG callback registration. This is program-order evidence, not a
measurement of audible output or of paired original frames.

The port prepares that exact cold A01 prefix once while Wait still
owns presentation and input. The existing Stage and calendar clocks
remain frozen until AVG, and the same rain playback survives the
promotion. The prior port started the same loop only on the first AVG
frame. Direct launch, unsupported script images, Simple display and Ctrl
held at preparation do not opt in. This does not change Wait's black
target or establish the native destination's pixels. The generated
viewport/mixer regression covers failed audio, cancellation, the input
boundary, and host delivery at 30/60/120 Hz.

### Cold A01 calendar geometry at supervisor handoff

The native supervisor builds a distinct destination: `420979 → 41F908`
captures the outgoing page and synchronously draws the prepared AvgPanel
tree into the target (`4DB168`). The AVG callback is registered only after
the supervisor fade (`42099F..4209D3`). This proves draw ownership, not
the pixels of a preflattened original screenshot.

For cold A01, initialization hides the calendar with BG999
(`404D4C`, `4354C8`); the first authored BG2360/selector 3 prepares a
normal show. DateWin starts at `(-width,-height)` and TimeWin at
`(640,-height)` with count 4 (`4325A4/4327A4`). Their native visibility
flags may be on even though both rectangles are wholly clipped. The
first eligible positive AVG delivery advances one step
(`432C28/432D57`); a delivery containing several ticks does not advance
several steps. This is source-level geometry evidence, not native
window pixels or a physical timing comparison.

The port formerly entered its first AVG presentation at PC 56 with both
panels already fully visible. It now seeds the clipped entry envelopes
for the proven cold A01 first Stage after the title Wait route, honoring
the two independent calendar enable flags. Direct start, saved/hot
scenes, Simple and initial held Skip retain their existing paths. This
does not move script/Stage dispatch, the supervisor fade or audio.
The source-resource port run checks geometry at 30/60/120 Hz and
continues to the first authored wait. Its partial original resource
set lacks the Stage backdrop asset, so it is not evidence about sky
pixels, rain visibility, or original/port paired display parity.

### Hidden NovelWin mode-switch yield (0x46, #53 C11)

`42621C` treats every nonzero operand as Novel mode. A same-mode
request does not reset text or yield. Any change clears the message
and sets the current dispatcher stop at `42625A`; `436470` also
clears both panel text rasters and cursors. When the script panel is
hidden (`5E13D5=0`), it does not start either panel fade or enter
state 5. Only the next nonzero active AVG delivery can dispatch
(`4359C2 → 435F86`). This includes the first A01 switch (PC 92):
the committed mode is visible to the controller at PC 94, while
voice 1001, text position, and the first line are still pending.

When the panel is already shown, native `4364A6..4364D5` starts
two independent handoffs, or switches immediately if either skip
latch is held. Normal handoffs close one panel and open the other:
five eligible deliveries decrement the counters, the sixth
settles both panels and releases state 5, and the next dispatch
runs the following opcode. An elapsed batch counts as one
delivery for each panel. Simple Display does not disable these
native text panel fades.

The visible port path crops MesBack from the center and moves the
outer MesFrame strips inward (`4317CC/43198C`); both are composed before
the Novel gain (`432318` and parent order `4348CF..43498C`). Date/Time
keep their current positions at mode entry and independently retarget
using their own flags and calendar background gate (`436DCC/436E24`).
A batched update still advances each of these slide positions once;
the existing cold-entry calendar and elapsed-tick separator remain
separate. The generated test drives Window confirmation and checks
actual software framebuffer submissions, including hidden and same-mode
controls. The host-only H-hidden Novel shortcut retains its existing
immediate dispatch instead of waiting for unseen overlay paint.
The entry-time cut uses the raw persistent Skip (+82) or momentary Ctrl
(+84) at `436476–43648A`, even when protected. Both panel helpers set
their ready endpoints (e.g. `4312FF`, `431D55`), so `4364DD–4364F6`
does not enter state 5; the dispatcher still stops at `42625A`.
`4364FB–436508` forwards this immediate choice to both calendar targets.
During moving state 5, background mouse confirm (`437798`) and keyboard
confirm (`435229`) clear persistent Skip/Auto (`436A0E–436A17`) and
latch +81 (`4369B0–4369C3`). Released state 1 clears the modes without
latching. Only the next unprotected nonzero AVG delivery can use +81
(`4359C2–4359FE`); its same cut reaches the moving calendars via
`435A86 → 4329B0` and transitions to state 1 without dispatch
(`436061–43608A`). The same protection and delivery gate applies to a
late +82/+84 cut. In the port a partial Date/Time donor can keep a
fractional tick from an earlier slide; that fraction cannot complete
the cut before the panel releases. The next positive delivery can expose
the authored wait without consuming it. MenuWin retains its frozen preview;
the change does not alter overlay capture, other key policies or clocks.
No native window, handset, or physical timing is verified.

Esc (`43523F`) and the background right-button callback (`4377A8`)
share the MenuWin opener (`4372EC`). Its eligibility latch +9C is set
on entering moving state 5 (`435347`) and retained on entering
released state 1 (`435342`); a modal depth greater than 1 is refused.
Script advance protection is not an opener check. A separate mask
(`4371D2–43721F`) enables MenuWin Tags 1/2 (Skip/Auto) in states
2/3/5, not released state 1. Thus both visible-handoff phases can open
MenuWin, but the released preview has only Title/Exit available. The
port uses the same live eligibility mask for the released MenuWin
rows and its ordinary command shortcuts, without changing the frozen
preview policy, opener, or independent physical Ctrl hold. A generated
Window-input regression covers both routes and mode directions, with and
without script protection, and checks row frames, hover, click ownership,
and the port's actual A shortcut: native released state 1 refuses Auto
just as the disabled MenuWin row does, while moving state 5 still permits
it. This is the port's input-policy consistency, not proof of a stock
keyboard-A binding or original runtime timing.


### Actor-bank draw, raw selector 2 (D07)

For script commands 0x65/0x66, 42792C only goes through a full stage draw
for raw 0/1. Raw 2 follows 436C4C/42BA54: the active background and its
weather/audio choice do not take on the pending background. The actor
bank exits and enters independently, painting old R/L/C before new
R/L/C, with each actor's eye and feather placed over its own moving
body. A matching donor moves its current record; a departing record
retains the patches it last showed.

Stage mode 3 starts at phase zero, and 42CA28/42CBA7 consume one phase
per nonzero delivery, not per unit of elapsed ticks. Ordinary updates
reach clean phase 8 before returning from the Stage wait (436043).
Equal or empty banks still wait. Simple Display stops the actor's
eye/feather clocks but not the motion. Active skip consumes the next
nonzero delivery, not an extra catch-up dispatch inside the VM.

The scoped port path handles raw 2 only. For RGB8 partial actor draws,
4C5B38 makes the per-pixel weight from the PNG alpha byte and the
panel's Q7 weight, and 4C5B80/4C5C0C apply channel-wise signed-floor
interpolation. The port's optional native little-endian RGBA kernel and
script fallback use that same integer operation with independent
layers. Full-weight draws still use the existing renderer. This
doesn't establish packed-display/MMX parity or original window
timing. For unprotected Skip already held on entry, `436C7B` calls
the zero-selector full cut first, but `436CB8` still copies the original
move mode and `436CC0` applies the actor bank. For mode 1 that retires
the post-cut left actor (`42BC1E`) and seeds marks toward the right
(`42BCC1`, `42BD57`); mode 2 mirrors it (`42BD75..42BEB9`).
`42C022` and `42CBA7` use the same +0x150 phase word. After release,
phase 1 offsets a mark-3 incoming actor by +140 px (`42C1CD`) and
the outgoing left actor by -20 px at weight 112 (`42C224..42C36D`).
Held or re-held Skip instead forces phase 8 on the next positive
delivery. The port keeps its entry cut presentation and builds these
transient banks from the cut actors, never from pre-cut donor cells.
Tests verify the post-delivery positions and barrier, not the original
display's intermediate paints. The full-draw helper's unrelated side
effects, other raw selectors, and explicit actor shifts are unchanged.
