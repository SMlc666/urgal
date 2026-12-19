# Audit #463: acceptance and evidence

This matrix follows the issue's numbering. Record the commit, platform, command
or run link, and actual result when signing off. A source review, generated
fixture, hosted runner and physical device are distinct forms of evidence.
"Not run" is not a pass. Real game data, screenshots, and audio are not inputs
to the public CI matrix.

| Item | Contract to verify | Evidence to attach |
| --- | --- | --- |
| 1 | The VM stays on its owner thread; audio uses independent synchronized state. Acquired views remain live until their matching release. | Default-release Rust tests, native C++ dynamic-load test and lease/error receipts. |
| 2 | Default distribution contains no test fixture modules, synthetic click audio, placeholder UK2 frames, or Linux ALSA linkage. | Default no-feature build inspection, separate test-feature build and real generated script-to-audio test with a no-audio control. UK2 remains explicitly unsupported. |
| 3 | C++ bindings validate types, resize results, function pointers and numeric conversions. Exceptions do not escape the ABI. | Real Godot binding tests and native sanitizer results. A sanitizer run outside of Godot must be labeled separately. |
| 4 | Failed writes leave the old bytes untouched. Native and portable slots reject incomplete input and preserve full-width history. | Linux runtime and native tests; hosted Windows denial and successful replacement receipts; old-format roundtrip. |
| 5 | Local and SAF reads use the mounted root and validated paths, and reject symlink/reparse traversal. | Shared path/manifest tests plus native local-file tests. State what was exercised on a real SAF device; path checking is not a guarantee against a simultaneous filesystem replacement. |
| 6 | Entis, MPEG and Hy readers/decoders enforce time, size and conversion bounds; local seek is 64-bit. | Native CTest and sanitizer suites, real sparse-file receipts independently on Linux and Windows, and a generated MPEG visual/software-audio run. |
| 7 | Generic core and launcher depend on engine contracts, not game names. Optional mobile presentation and game-specific data belong to adapters/profiles. | Shared source gate, launcher lifecycle and Android grant handoff fixture, Entis staged-source check and independent engine profile tests. |
| 8 | Siglus, RealLive and AVG32 use provider-scoped open/step and saves; AVG32 handles press/release; finished audio handles retire; failed render IR is reported. | Provider-only generated boots and VFS/ABI receipts; renderer negative and input/audio controls. Unsupported virtual media or transaction capabilities must report failure explicitly. |
| 9 | Malformed VM metadata cannot become live state; normal VM progression and pause are preserved. Background decode does not block render; launcher lifecycle and save roots are independent. | VM, calendar, audio route/sample clock and launcher tests, plus a normal authored opening when the maintainer can run one. No frame-time or handset inference from headless tests. |
| 10 | In-game controls come from authored forms. Missing forms fail explicitly; SR and Entis game-specific tables belong in separate profiles. | Missing-form negatives and generated form/atlas positives that test actual geometry, input, presentation, and saves. |
| 11 | External Actions use immutable commit pins and least privilege. Optional publisher archives require an independently trusted SHA-256 and bounded extraction. Asset-free and MPEG checks must not turn skips into successes. | Workflow validation, both asset-guard entrypoints, valid plus silent/missing MPEG fixtures, and manual publisher replay only with an authorized authenticated archive. |
| 12 | Keep native bindings in class-specific units, use the canonical build, enforce large-file growth limits and consolidate CI. Retain or archive older tools with documented entrypoints. | Source-layout guard, previous-to-current job coverage map, actual platform actions, docs and legacy call-site check. The [V1 loader lifetime contract](core-module-lifetime.md) explains bounded module residency. Do not delete history solely because a filename has no text references. |

For the three long-term gates, see [CI architecture](../CI.md): check dependency direction,
production fixture isolation, and workflow/tool/oversized-file growth independently.
