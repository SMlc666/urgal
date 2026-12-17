# Port-side runtime trace hooks

The test runner can set `URGAL_RUNTIME_TRACE_DIR` to a fresh, private
absolute local directory and `URGAL_RUNTIME_TRACE_BUILD` to its verified
40-digit lowercase Git tree ID. The player does not verify that ID itself.
Leave the variables unset for normal play. Use one game launch per directory;
the writer will not append to or replace an existing `runtime.jsonl`.
An interrupted run without the final record is not complete.

The shared writer emits a v1 header, then ordered semantic events stamped in
monotonic microseconds relative to the first event, and `{"end":true}` on
player teardown. Paths, text, memory addresses and pixels are not events.
The writer does not know a game's route or decide matching tolerances.

| Adapter | First `scene.ready` with `scene: "title"` |
| --- | --- |
| `hy_port_v1` | Hy's title submission succeeds and its existing game/VM readiness test passes. |
| `entis_port_v1` | The authored `Title` / `GetCommand` continuation has a projected, input-ready native HostWindow. Startup logos and generic title mode do not qualify. |

These are separate title semantics, not one shared profile. Register source
builds, original executable fingerprints, milestones and rules independently
for each game. The Entis hook is in the maintained Urgal-hosted wrapper;
`tools/prepare_entis_player.py` stages it without patching the standalone
Entis project or changing CSX execution.

`tests/test_runtime_trace.gd` exercises both real hosted producer paths
with tiny generated packs and bytecode. It does not prove an original memory
adapter, compare either original game, or measure display/audio latency.

The Entis Yosuga new-game waypoint additionally checks the actual
`ScenarioLoop` frame, authored new-game branch and `00_Z000` argument.
It is recorded only after the title waypoint and does not claim first
dialogue or rendering readiness. For a real menu input route, load the
verified Linux YzkCodec with `tools/prepare_entis_player.py --linux-codec`
or the equivalent platform build. An extension-free run can report the
logical Title poll while the compressed skin failed to provide buttons.
