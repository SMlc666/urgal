# Optional asynchronous MEI macroblock scheduling

The Godot setting **entis/experimental/mei_adaptive_macroblocks** defaults to
false. It enables one shared optional auxiliary lane for native Linux
background MEI prefetch and seek, not movie open/first frame, the synchronous
compatibility path, Windows or Android. It changes neither I/P/B decoding
order nor input, PCM, or video clocks. The serial fallback uses the same
selected SIMD/scalar kernel as the unmodified call.

The codec lazily starts one reusable helper for its loaded lifetime, not one
thread per decoder, movie, frame, or request. Each reconstruction tries to
borrow that lane; it never waits behind a different frame to acquire the
helper. After it dispatches, the video worker joins its own row work before
publishing data or observing cancellation at the next frame boundary.

Eligibility is a scheduling heuristic, not a performance guarantee: at least
8 rows and 1,024 macroblocks (roughly a quarter megapixel), spare native codec
lane capacity and 512 KiB of scratch headroom in both the existing per-session
and global process reservations. The first CPU gate prefers the Linux affinity
mask, leaves capacity for the engine, and stops helping if fewer than 3 logical
CPUs are available; the optional lane ceiling never exceeds 4. That is not a
system CPU quota. Competing native MEI, still-image, MIO, and PCM bridge calls
count while executing. Other processes and engine threads are not tracked.
The scratch lease accounts for active helper work, not the helper's idle
virtual thread stack. Independent rows reconstruct in parallel; entropy,
inter-frame dependencies, and filtering remain under their original rules.

YzkCodec.get_mei_tile_stats() reports the codec-wide lane limit and active lanes,
helper starts, parallel and serial reconstruction dispatches, and refusals of
helper scratch admission. Disabled and CPU/platform-gated calls bypass the
experimental dispatcher. A dispatch counter is not a frame-rate or whole-game
acceleration measurement.

## Verify

Compile and run the focused CPU bridge test (with a native C++17 compiler):

    c++ -std=c++17 -O2 -pthread godot_port/tests/codec_mei_adaptive_bridge_test.cc -o /tmp/mei-adaptive-bridge-test
    /tmp/mei-adaptive-bridge-test

The test witnesses a sufficient row partition, exact scratch reclaim, one
shared helper, and serial behavior under explicit memory and lane pressure,
with a tiny frame, and without session headroom. It uses valid dimensions and
never touches a game resource.

With the extension built and loaded:

    godot --headless --path godot_port --script res://tests/native_mei_adaptive_tiles_smoke.gd -- /path/to/opening.mei

This compares exact RGBA and reference-frame hashes and frame order on the
same original movie with and without the Godot setting. The test checks
actual parallel dispatch when that CPU and fixture qualify, cancellation,
subsequent helper reuse, and synchronous bypass. The original is read-only.
