# Round 3: runtime evidence and compatibility boundaries

Test base: Round 2 `ee26c531b58a3edadde7c840fe49fea1bf13f9e9`; Godot 4.7 stable Linux x86_64. Links below distinguish immutable original inputs, project behavior, and static findings. This is not a claim of complete original-engine equivalence.

## Ghidra and original bytecode

Ghidra 12.1.2 PUBLIC was downloaded from the official release and checked against its published SHA-256. Headless analysis ran the game executable as **input data only**, not as executable code. The input was the supplied top-level `yosuga.exe` PE32/i386, SHA-256 `dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf`. Ghidra identified 8,208 functions and found data table references for `Open`, `Seek`, `WriteText`, `Refresh`, `UpdateRect`, `UpdateWindow`, and `FlushCommandQueue`. Imports such as Win32 `WriteFile`, `SetFilePointer`, and `InvalidateRect` are additional landmarks; neither these nor the registration names prove an exact native implementation.

A separately instrumented copy of the project ran four real-resource workloads with unmodified input hashes. Trace captured names, API kind and mode/argument count, not dialogue or file payloads:

| Workload | Global UpdateWindow | Window Refresh | Window FlushCommandQueue | File Open mode 5 |
| --- | ---: | ---: | ---: | ---: |
| Title | 5 | 0 | 13 | 3 |
| Story configuration | 1 | 1 | 3 | 2 |
| Story selection | 9 | 23 | 101 | 3 |
| Adv sprite/compositor | 0 | 1 | 0 | 2 |

Normal runs above did not exercise novel logging or `UpdateRect`. The original CSX `OutputLogText` function demonstrably tries open mode 4, falls back to mode 5, then calls `Seek(0,2)`, `WriteText(text)`, and close. A separate direct call to that original function fails on the base at unimplemented `HostFile.Seek`. Current code supports that observed append sequence for safe log basenames within the project save directory only. The real regression checks two appends, CRLF preservation, and rejection of an invalid outside path. The port encodes UTF-8; original native text encoding/modes/returns elsewhere are not asserted. No change to original executable or script.

Window redraw requests now invalidate the relevant scheduled Godot projection. A global UpdateWindow, an active Window request, and an unrelated Window request have separate tests. The project does not perform a reentrant render from within bytecode, nor claim native synchronous or dirty-rectangle semantics. Flush is left unchanged until physical-reference evidence exists.

## Engineering deltas

- **A10:** the Host boundary only treats exact `-1` as the current-scope sentinel. Other negative tokens can no longer bypass scope checks.
- **A15:** nested synchronous calls share their root instruction deadline, with independent depth limiting. Failure after a nested constructor mutates shared state is reported as possibly effectful even when the outer local successful-step count is zero. Continuation state is restored; intentional object/Host mutations are not transactional. This is not a wall-clock limit on a single Host call.
- **A06/A17:** a regular unchanged Story sprite no longer repeats simple view writes; topology, focus and viewport still checked, complex effects intentionally take the full path. Measured on actual first Story wait (23 wrappers, pinned CPU, 9 runs ×700 projection calls): median 201.063→119.054 ms, not an FPS claim. An attached/detached Story bustup now reconciles ownership in the same pass and releases the losing layer's texture.
- **A07:** ancestor clipping, mesh warp, raster scroll, and wave distortion no longer provide false proof that an opaque source image covers the whole viewport. In-place attached texture changes also invalidate the opacity cache, preferring the exact CPU image when the renderer readback is stale.
- **A08:** Godot pointer hit tests can use source alpha for explicitly shape-aware buttons; untagged native controls and the original CSX rectangle helper stay rectangular. Parent visibility/opacity and transformed geometry are checked independently of keyboard activation.
- **A09:** disabled or hidden logical focus no longer leaves a different HostWindow button keyboard-active; native slider focus stays in sync with HostWindow when reprojected.
- **A11:** message fade-in follows the HostSprite reveal clock, not the lifetime of the projected Godot label. The regression exercises redraw/recreation without a fade restart. Neither font shaping nor original screenshots are claimed.
- **A20:** verify bounded complete PNG framing and successful decode, including when the manifest hash matches; reject truncated/corrupt-content false positives. A maximum permitted 4096×1024 RGBA fixture decodes to 16 MiB pixels; this is not a worst-case proof about ancillary libpng allocations.
- **A02/A18:** in bounded paired profiles, an unattached scene itself retained ~7.31 MB of static memory over baseline, while loading and releasing bytecode alone returned near baseline. Real Story first drain was ~74.13 MB, ~41.72 MB above the scene-only final; the activation delta is unassigned, not a measured leak. In each of three processes the first-to-third drained static increase was 17,484 bytes and object/resource/node counts were stable. GUI close and native/GPU allocation attribution remain open.

No result here proves all original behavior, a production global memory cap, or normal close in a real desktop window.
