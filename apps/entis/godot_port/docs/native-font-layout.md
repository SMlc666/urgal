# Original font selection and horizontal text layout

## Evidence from the Windows game

The original PE32 style builder (VA 0x4c18b0 in the audited executable)
retains the signed LOGFONT height, reads an authored face list separated by
semicolons, and enumerates named candidates with Windows GDI (0x4c1bbf).
For an existing font tag without a face, its default candidate is
ＭＳ Ｐゴシック. The message style update (0x481900) calls the original font
creator, which passes the LOGFONT to CreateFontIndirectA (0x4b1c00).
This is not simply the desktop's default UI font.

The original renderer selects Unicode glyph/width APIs on NT (0x4b1d8c).
The width loop queries a gray8 glyph outline, uses a monochrome attempt for
outline metrics if needed, and obtains width for each character separately.
The original prohibition set at 0x551940 specifies punctuation and kana that
cannot head a wrapped line. The native message routine positions gray glyphs
using the authored line height and glyph bearing. [Official GLS3 SDK sources](https://www.entis.jp/gls/download.html)
and [GDI LOGFONT semantics](https://learn.microsoft.com/en-us/windows/win32/api/wingdi/ns-wingdi-logfonta)
were cross-checked separately; later SDK font backends are not evidence of the
original executable's GDI behavior.

A read-only census of the three real system.inf files in the frame, option and
title archives found 385 MS Gothic and 13 MS Mincho declarations. The choice
button has six authored states with bold italic MS Mincho height -27.
The choice caption in the checked route is a sibling authored text sprite,
not the button's artwork; it keeps its independent positive size. The title
form uses Mincho for some Start/Continue states, not for every label.

## Port implementation

- Preserve ordered available-family selection and common localized aliases, and
  keep authored per-state button text data separate from its art. A live script
  style can override the authored state. Do not manufacture a replacement UI.
- Map negative height to a positive em magnitude, zero to a bounded default,
  and positive height to a fitting em from the selected face's local cell
  metrics. No negative authored height is clamped to a one-pixel label.
- Use a source-indexed horizontal glyph plan with integer independent
  advances, explicit line breaks, bounded kinsoku backtracking, ASCII
  word handling and authored line steps. The existing RichTextLabel owns the
  scene-node geometry and metadata but no longer shapes or paints the visible
  text. Its child glyph surface, the script caret and Window CPU readback use
  the same planner. Retained runs, partial reveal, color and shadow remain
  distinct from line layout. Clip each route and bound input size.
- Unavailable faces still use the local font mapper. The renderer does not
  fetch or distribute Microsoft font files.

The layout uses local TextServer glyph metrics and coverage. That is not
byte-exact GDI, not a cross-platform font bundle, and not a guarantee of
Windows-identical width when the selected/fallback font differs. The current
horizontal work does not establish original ruby, vertical writing, special
controls/spacing on every entry point, or legacy non-NT codepage parity.

## Evidence and follow-up

Asset-free tests cover authored signed heights, no explicit face, aliases and
candidate order, punctuation wrapping, shared caret/render state, and reveal.
The Mesa framebuffer test directly compares alpha coverage of the GPU run to
CPU readback at a fixed threshold while rejecting text accidentally painted by
the underlying Label. Real-resource tests check the original choice form,
authored Font(36) with a 38px line step, and actual UI/save flows without
editing the resources. These are port self-runtime tests.

On native Windows the optional standard-library probe emits selected face,
cell/ascent/descent metrics, per-character advance and grayscale-mask hashes;
it exports no font files or raw glyph images:

    py godot_port/tools/measure_windows_gdi_font.py --face "MS Mincho" --height -27 --bold --italic

The probe directly requests one selected candidate through the wide creation
API, while the original constructs an ANSI LOGFONT. For an actual parity
claim, capture the original game on an appropriate Windows locale with known
font files/versions, compare metrics with the same face and authored cue,
then verify Linux and Android on those inputs. Missing glyph fallback needs
its own witness; historical on-screen Android startup is not such a witness.

## Default glyph fallback

Coverage is decided independently for each source codepoint: keep a valid
glyph from the authored face; on a miss, try the user's fallback (if
configured), then a usable platform glyph, then **Entis CJK Symbols**.
An uncovered printable codepoint draws a visible square instead of
disappearing. The marker is only a raster glyph, not a substituted character
in CSX, the transcript, or a save. Keep one-em spacing for fullwidth forms
that had to fall back; an available primary glyph keeps its own advance.
Whitespace and format controls do not acquire boxes. CPU bitmap readback and
the drawn label use the same plan as the script's caret; neither reflows it
with a separate font fallback policy.

The bundled face covers typographical symbols (including fullwidth digits,
ASCII and Latin-1, CJK punctuation and kana), **not** all Han characters.
Coverage of Han and other scripts still depends on the selected and platform
fonts. This is neither a Windows font substitute nor a claim of matching
glyph outlines on every platform.

The font and the deliberately limited test face are rebuilt using
`fonttools==4.61.1` from [Noto Sans CJK SC Regular, Sans 2.004](https://github.com/notofonts/noto-cjk/blob/523d033d6cb47f4a80c58a35753646f5c3608a78/Sans/OTF/SimplifiedChinese/NotoSansCJKsc-Regular.otf);
the builder verifies the exact input hash. Renamed derivatives are
distributed under the [SIL OFL 1.1](../assets/fonts/OFL.txt);
[attribution](../assets/fonts/NOTICE.txt) accompanies both.

    python godot_port/tools/build_cjk_fallback_font.py NotoSansCJKsc-Regular.otf godot_port/assets/fonts/EntisCJKSymbols-Regular.otf
    python godot_port/tools/build_cjk_fallback_font.py --test-primary NotoSansCJKsc-Regular.otf godot_port/tests/fixtures/fonts/EntisCJKCoverageFixture-Regular.otf

The asset-free regression runs both reported sentences with a primary face
deliberately missing `２０`, `２４`, `，` and `。`. It checks selected
font RIDs, source indices, advances, partial reveal and CPU pixels, including
a genuinely uncovered character. The Mesa lane additionally compares the
same run with actual framebuffer output. This models the reported breakage
but does not substitute for an Android-device visual check.
