# A01 opening movie: software stop causes and native evidence boundary

The authored A01 instruction `0x79` at PC2470 suspends at sequential
PC2472; an opening movie return is not A02. The immediate next timer is
PC2506 → parked PC2508 (raw 2000 ms); the first subsequent click wait is
PC2532 → parked PC2534. A01 later parks its final wait at PC3544 and makes
a literal scene request at PC3572 for A02 (script 2, entry 22). These are
source landmarks, not live or visual affirmations.

The port retains ephemeral `OpeningSource`, `OpeningStep`, `OpeningStop`
and `opening_dispatch_owner_matched`. They do not change routing, input,
timeouts, saves or existing playback behavior. They are not public observer
receipts. Asset absence, unavailable codec, open refusal, and unusable first
picture are distinct fallback-source possibilities. An eventual logo timer
is not a film completion. An active MPEG hard deadline, a mouse/key
dismissal, a locally rejected framebuffer/data result, and an untyped
empty decoder result have distinct stop labels. An empty frame **after
previous pictures** still cannot be labelled EOF: the current decoder
collapses clean end, truncated packet, read exhaustion and invalid data
into the same API shape. The public API and runtime behavior are unchanged.
Do not infer A02, audio, successful display, exact film duration, or natural
completion from any of these cause labels.

The port ownership flag requires the same script VM, ID, checksum, parked
cursor and expected media mode captured at the dispatch. A successful script
return and a correct terminal cause are orthogonal. A synthetic generated
decoder fixes the software event source in tests; this does not exercise or
prove media asset decoding, physical frames or authentic input.

For a future **separately authorized** native run, event 2 creates
`TMovieUnit` and replaces AVG ownership; the old AVG and VM are destroyed,
the native snapshot retains PC2472, and AVG is reconstructed on return.
The existing ready-AVG code-identity reader is therefore useful before and
after the film, but cannot be weakened to authenticate a live AVG during
the film. An observer needs verified preceding A01 identity, the exact
scoped movie receiver/render callback, and independently visible changing
movie content. Closing, keyboard/mouse input, a decoder/API failure, or an
immediately empty movie are not equivalent to natural playback. The native
sample Update/CompletionStatus paths explicitly distinguish
[MS_S_ENDOFSTREAM](https://learn.microsoft.com/en-us/windows/win32/directshow/multimedia-streaming-error-and-success-codes)
from pending, success and other return codes; a generic close event alone
conflates lifetime reasons. No new launch, hosted workflow, route inputs, or
EOF detector is provided here.

Generated controls (run without original asset environment):

```sh
godot --headless --audio-driver Dummy --path . --script tests/kogado_hy/test_hy_opening_fallback.gd
godot --headless --audio-driver Dummy --path . --script tests/kogado_hy/test_hy_media_resume.gd
```
