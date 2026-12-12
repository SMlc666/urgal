# Native projection CPU and lifetime baseline

This is an isolated comparison of `a66e652` and the projection/lifetime patch
`0f9f3dc` before stacking it with the other rendering changes. It is not a
whole-game or Android performance result.

## Method

* Official Godot 4.7 stable on Linux x86-64, headless, Dummy audio driver, same
  native codec binary on both sides. The original read-only resource manifest
  verified unchanged after the runs.
* Two authored states: Title command wait (8 projected HostSprites) and the
  first Story `00_Z000` input wait (23). All samples reached and stayed in the
  requested authored screen. The profile runs the production runtime entry; it
  does not substitute a mock window or resources.
* Three alternating fresh-process pairs per scene, pinned to one logical CPU.
  Each run sampled 1,000 direct projection calls against a stable scene, then
  1,000 full runtime callbacks using 16,667 μs script ticks. Times are medians
  of the three run quantiles, not pooled samples or display frame intervals.
* RSS high-water and PSS are sampled from Linux `/proc` every 250 ms. Each
  process used an independent user-data directory and guarded test save root.
  Shared-page attribution can shift PSS with concurrent processes, so the
  sampled PSS values are diagnostic, not a regression gate.

Run the profile locally with the native extension installed:

```sh
profile_root="$(mktemp -d)"
export XDG_DATA_HOME="$profile_root/data"
export XDG_CONFIG_HOME="$profile_root/config"
export XDG_CACHE_HOME="$profile_root/cache"
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
godot --headless --audio-driver Dummy --path godot_port \
  --script res://tests/profile_native_projection.gd -- "$GAME_DIR" title
# Repeat in a fresh isolated directory with "story" for Story.
```

## Results

| Authored state / timed path | Before p50 / p95 / p99 (µs) | D patch p50 / p95 / p99 (µs) |
| --- | ---: | ---: |
| Title / projection | 126 / 227 / 332 | 71 / 98 / 149 |
| Title / runtime callback | 645 / 1959 / 2124 | 414 / 1343 / 1889 |
| Story / projection | 236 / 389 / 642 | 219 / 342 / 402 |
| Story / runtime callback | 266 / 433 / 488 | 247 / 355 / 473 |

Title projection's median improved in every pair (123→72, 135→71, 126→71 µs).
Story was mixed across individual pairs; its median shift is smaller. Runtime
callback percentiles include scheduling variance and should not be converted
into an FPS claim. There is no measured CPU-compositor bottleneck in this
profile that justifies a C++ rewrite; measure active affine transitions and
save capture separately before deciding.

| Scene | RSS high-water, before → D (MiB) | Sampled peak PSS, before → D (MiB) |
| --- | ---: | ---: |
| Title | 358.5 → 357.5 | 312.9 → 355.8 |
| Story | 261.2 → 259.7 | 206.1 → 210.6 |

Each process returned to one scene-tree node after player shutdown. These
short sessions do not establish repeated-modal or mobile GPU memory
behavior. No GPU memory number is provided by this headless run.

## Why the cache remains correct

The renderer validates sibling identity, depth and attachment order before
using cached paint indices. It stores only numbers, so it cannot acquire
ownership of a sprite or its texture. Equal depths still use reverse source
attachment order, calculated by the compositor's shared comparator.
Traversal is retained to detect direct HostSprite edits, reparenting, input
scope and redraw requests. Stable simple Title and Gallery elements now
skip redundant property application just like Story; dynamic scroll, CG tone,
group masks and animated effects retain their live paths.

The projection smoke verifies direct depth mutation, in-place sibling array
reorder, unchanged Title and Gallery views, direct MessageSprite origin
updates, and MeshWarp deactivate/reactivate. On deactivation the live mesh,
texture and cached mesh key are dropped, while the view slot can be reused.
A separate positive real Shading budget test matched five reference levels
and released the 9,600,000-byte logical cache reservation back to zero.
Those assertions are distinct from a GPU-memory or whole-runtime leak claim.

## Cumulative stack rerun

The same 12-run protocol compared the reviewed C runtime at `ffda2b1` with
D layered on it at `1c233f6` (before the documentation-only commit). Both
sides used the same extension, resource inputs, and script. Median quantiles:

| Authored state / timed path | C p50 / p95 / p99 (µs) | C+D p50 / p95 / p99 (µs) |
| --- | ---: | ---: |
| Title / projection | 136 / 322 / 717 | 72 / 121 / 177 |
| Title / runtime callback | 1289 / 1709 / 2176 | 852 / 1680 / 2472 |
| Story / projection | 219 / 302 / 414 | 221 / 339 / 446 |
| Story / runtime callback | 254 / 338 / 415 | 261 / 375 / 464 |

Title's local projection improvement held in each pair, with 136→73,
193→72, and 129→71 µs p50. It did not improve the Title callback p99.
Cumulative Story does not show a speedup; median projection shifted by only
2 µs and callback tails varied. The stable result is the local cost reduction
on Title, not blanket frame-time improvement.

Cumulative RSS HWM median was 359.7→359.8 MiB for Title and 260.8→261.0 MiB for
Story. Sampled peak PSS medians were 327.9→324.8 MiB and 259.8→260.1 MiB,
respectively. Every child process drained back to one scene-tree node.
