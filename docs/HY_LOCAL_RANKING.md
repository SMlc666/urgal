# Hy / Symphonic Rain local Ranking

Scope: native SR.exe SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`,
2,248,704 bytes. This evidence is executable logic and published Delphi
metadata, not a dump of installed art, songs, scripts, saves or game data.
The implementation loads the user's installed assets through the existing
Hy resource provider. Internet Ranking and native score-name entry are
separate features and are not implemented here.

## Supervisor and input ownership

- `TTitleMenu.BtnRankingClick` 4430D8 plays `SysSERain03.adp` and
  posts event 6 (443126). 41FC14[6] → 41FC6D → 4227C8 creates the
  `TSongRankingMenu` instance (VMT 58FE7C, size 0x1E8). 42280F calls
  44F9A0 for its resources. 422823 retains/restarts title track 14 (loop);
  422837 initializes Ranking from the configured native rank byte
  at 5FD120. 422852 passes supervisor selector 23, kernel 14
  (41F6B5…41F6E9, mask `FadeMask10_StripesN.bmp` at 583A36).
  422869 attaches the prepared child; 422870 runs its ordinary modal
  update loop and 42288E removes it.
- `BtnHardClick` 4504E4, `BtnNormalClick` 450560 and `BtnEasyClick`
  4505D8 compare the current rank before playing `SysSEPage.adp`
  and invoking 44F3F0 with page zero; the same tab is a no-op. Back
  4506D4 and Fwd 450654 have non-wrapping bounds checks and the same
  page cue. Exit 45074C plays `SysSEClick05.adp`, posts event zero
  at 45079C. The parent dispatch loops 41FC9D → 41FBFA → 41FD18
  (41FD31 Wait type zero, 41FD36 heartbeat); 41FE8F retains/restarts
  track 14 and 41FEA3 uses selector 29 (`FadeMask16_Noise.bmp`).
  The port therefore uses the ordinary title return coordinator,
  not a direct alternate title painter.
- The source DFM resource is at file offset 0x20471C, length 7,109.
  Required root `SongRankingPanel` (+50), buttons `BtnEasy/Normal/Hard`
  (+54/+58/+5C), ten `NumScore` (+60…+84), ten `PanelName`
  (+88…+AC), `BtnBack/Fwd` (+B0/+B4), `NumCurPg/MaxPg` (+B8/+BC),
  ten `PanelBase` (+C0…+E4), ten `PanelSong` (+E8…+10C), `BtnExit`
  (+110). The asset-authored OffsetX/Y, AutoSize, tile counts and
  callbacks determine the ordinary `HyComponentTree` geometry and
  pointer ownership. No hard-coded screen coordinates for these widgets.
  The port rejects missing/malformed required forms, consumes an owned
  left-button release only, and leaves unsupported shortcuts unclaimed.

## Local records and page behavior

- API difficulty order in the port is Easy/Normal/Hard; native ranking
  callback values are 2/0/1 (450630/4505B7/45053C). This mapping is
  explicit at the SRSys boundary rather than changing config/rhythm
  rank values. Native song table at +18 (four bytes per code, at most
  256 active slots) and rank record at +418 + rank*1000 + slot*16
  (403C80, 4043D4, 404494, 40455C). In each record, the first
  32-bit word is the signed score; the following eight bytes remain
  opaque; the last four are the displayed native initials. Native
  insertion sorts code entries (403D80…403E92, 40EE38); the menu
  walks that table, not descending score.
- 403CE5…403D23 initializes a new record with zero score/auxiliary
  bytes and four ASCII spaces (57DF36). For each occupied native record,
  the port now preserves all 12 non-score bytes across ordinary saves
  and score updates. The raw score word also survives a read/write
  even when nonpositive as signed i32. Positive signed values alone
  are eligible. Existing files written by old Urgal versions used
  the same untagged SR10/URS1 record layout but wrote scores in port
  rank order. There is no reliable on-disk discriminator; interpreting
  them in native order may change which tab displays an old score.
  No speculative migration, rewriting or relabeling of existing
  bytes is performed. The auxiliary eight bytes are not interpreted
  or generated for native online submission. New entries use spaces
  until a separately supported name-entry feature supplies initials.
- The native table can hold 256 unique four-byte song codes. No native
  full-table eviction policy has been recovered. The port therefore
  admits new scores through slot 256, permits an existing code to improve
  at capacity, and refuses new identities at capacity rather than silently
  losing an existing save record. The encoder independently rejects an
  oversized dictionary before writing any file. This is a preservation
  rule, not an assertion of the unknown original overflow behavior.
- 44F240 counts eligible entries then computes (N+9)/10;
  44F2AC selects the corresponding ten sorted codes.
  40E78C (AL=0) requires the installed `Song/<code>/Song.pak`, not
  Event.pak, and checks `SONG.ID`: at least eight logical rows
  (40E9FF), first row seven bytes with major digit at position 4 and
  minor digits at positions 6–7 (40E678, allowed 100–102 at
  40EA45/4E), second row exact comparison with the uppercased
  four-byte stored code (40EA57…40EAA3; 53F938 → 52326C →
  CharUpperBuffA IAT 606C2C). The port supports ordinary safe ASCII
  song codes and bounded metadata, ignores other rows, and does not
  use BGM/Free Play unlock state as a substitute for this check.
- 44F740 stores initial rank's page count at +11C and evaluates tab
  eligibility with 44F80C. Rank changes reset to page zero without
  recomputing +11C. 44F659…44F71C uses that stored count: when zero,
  both counters stay zero and both arrow buttons remain disabled,
  even if another enabled rank displays rows; otherwise current
  counter is one-based and Back/Fwd disable at the ends. The port
  preserves this unusual behavior rather than inventing a different
  pager. Empty or unavailable rows are hidden; no stale row pixels
  are reused on a failed asset load (native 44F538 only enables the
  four row components after successful card loading).

## Original-led native scene projection

The exact read-only PE data word at slot **5DC778 is 58FA44**; 4227E9…4227EE
assign the new TSongRankingMenu instance through that bound global. The native
projector checks the same independently typed front panel and owned live
RTTI receiver as other native forms (VMT 58FE7C, instance size 1E8 and root
+50). It reads current rank byte +1E0, stored page count +11C and current
zero-based page +1C0 rather than deriving them from the last clicked label.
44F666 writes the current page when count is positive; 44F6E4 explicitly
writes zero, followed by zero counters and disabled Back/Fwd at
44F6EA…44F717. A count above 26 is impossible for 256 four-byte code slots
and ten rows per page; a page outside that count is invalid, including nonzero
page when count is zero. Native 0/1/2 maps to API rank 1/2/0 respectively.
The semantic state is `scene=ranking` and
`selection=rank_<API rank>_page_<zero-based page>_of_<opening count>`.
The ordinary native tree walker still discovers independently bound enabled
field identities; this state mapping asserts neither all possible buttons
nor a fabricated callback. Generated native-memory tests independently
verify the front form, bank mapping, zero-page branch, bounds, and semantic
lease revocation; a stock-runtime comparison is not inferred.

The actual Godot Ranking owner now records the submitted CPU projection
of its ordinary component tree, difficulty, page and opening count,
including the existing entry wipe terminal. The same raw DFM profile
offers enabled ordinary Ranking controls by current `class.field` identity,
not aliases or a second list of callback names. A real matched release
and accepted product command must precede the new CPU projection; Exit
requires the shared title-return terminal. A selected tab's silent no-op
is outside this command scope, and a disabled arrow cannot be offered.
Generated tests cover a fresh empty-ranking Entry/Exit through the
shared explorer, and seven actual owned gestures with synthetic positive
records across Normal/Easy/Hard and both page directions. The ordinary
comparison child still uses a fresh disposable save; no existing saved
scores or names are read by these tests.

## Native asset binding

44F9A0 replaces designer placeholders with `RankBase.png`,
`RankAlphabet.png` and `RankNum.png`; 44F51D uses exact member
`songname.png` from installed Song.pak, not the Free Play songtitle
card. 40EEB0 → 40B060 → 4D4EC0 assigns the loaded surface and
AutoSize. The shown initials are the four bytes fetched at 40455C,
then copied at 44F584–44F5B9. 44F0C4 uses 17×34 glyphs and table
58F774: A–Z, - # . : / ! ?, 0–9, * + (unsupported characters have
no admitted glyph). 44FB50…44FBE3 crops digits 33–42 from that
alphabet. Numbers use the actual DFM nine-column score and one-column
page controls; 4DC839…4DC848 stops drawing higher places once the
remaining number is zero. No leading zeros or unrelated fonts.
The menu reuses the common software framebuffer/tree renderer,
with bounded named song PNG data and dimensions; missing required
static resources refuse the page, not a synthetic lookalike.

## Verification boundary

The asset-free `test_hy_local_ranking.gd` test creates genuine HyPack
v0x0300 archives (21-byte stem + 3-byte extension), generated DFM
control descriptors at deliberately altered positions, distinct generated
art, and an independently authored native SRSys containing three
difficulties and opaque records. It drives ordinary Window input and
checks actual framebuffer pixels, title Supervisor entry/return, native
bank/metadata roundtrip, page/empty/disabled/tab rules, rejected
metadata, missing art and captured-release cancellation. No original
assets are required in CI. This establishes the local production route,
not an actual commercial original double-process frame comparison,
native sound playback timing, online ranking or native name-entry flow.

`test_hy_ranking_capacity.gd` cold-boots a generated full native score
file, drives actual Free Play as a new song and as an existing song,
checks natural results and local Ranking card/score pixels, and compares
all 256 code/score/auxiliary records. The full-table new identity is
refused without changing the existing file; the existing score changes
only its four-byte score word. Both measures use a generated single-note
chart and silent PCM. No stock parity or eviction behavior is inferred.
