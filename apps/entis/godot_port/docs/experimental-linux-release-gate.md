# Experimental Linux release gate

The experimental build is a Linux-first source distribution. No original
game, resource archive, game screenshot, or user save is part of it. Use a
Godot 4.7-stable Linux executable and a rebuilt in-process codec.

```sh
bash godot_port/tools/build_codec_extension.sh
YOSUGA_GAME_DIR=/absolute/original-assets godot --path godot_port -- --title
```

Use a disposable user profile while testing. Native slot export and merge
still require fresh destination directories and do not change that profile.

## Required acceptance

1. Run the pinned asset-free and native-codec smoke suites.
2. Run `run_native_real_resource_smokes.sh --ui-matrix` against the supplied
   same-version resource fixture. Check modal input, settings, Story menus,
   animation/transition surfaces and deterministic replay. Guard original
   content and filesystem metadata.
3. Run the ordinary JSON cross-process save smoke, then the separate route
   gate with `run_story_save_cross_process_smoke.sh --release-route`. Start
   through authored Title/Start, save a later Story cursor, exit, restart
   through authored Continue/Confirm, and reach a normal authored return
   to Title after continuing. A bounded probe that stops partway must not
   be counted as an ending. A phase-1 checkpoint or a green asset-free CI
   does not certify a whole route. The release route has a separate bounded
   wall-clock allowance (45 minutes per child by default, at most 60).
   A watchdog exit is incomplete, even when the last scene was progressing.
4. In a Linux graphics session run the normal scene. Advance actual
   Story input and ask the window manager to close the live window,
   without SIGTERM or killing the process. Record clean shutdown separately
   from opening, graphical performance or early-initialization close.

The route automation uses Dummy audio and a deterministic test frame clock.
It selects the first authored choice through the native control, never
switches scenario by hand, and compares the serialized and restored
cursor. Audio hardware, physical input and every remaining route/game
version are distinct compatibility work. Do not ship a public tag or merge
as a passing experimental release if a required gate remains unverified.

## Regression found by the route audit

The original PlaySe script around image offset 0x243D1 polls Resource.IsPlaying
and briefly sleeps before retrying. The project previously returned a
start-flag, not the live resource's playback state. The first observed
stall was at image offset 0x24493 in scene 00_Z007, with no Story wait and
no VM error. The host now tracks the Resource owner of the playback lane;
natural completion and same-name replacement cannot leave that old object
claiming active playback. Causes/specifying phases must stay separate
from evidence about unrelated audio compatibility.
