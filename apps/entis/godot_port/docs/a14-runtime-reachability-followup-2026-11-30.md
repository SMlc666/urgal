# A14 bounded real-resource reachability follow-up — 2026-11-30

## Result and scope

This follow-up extends the earlier bounded trace in [`a14-runtime-reachability-2026-11-28.md`](a14-runtime-reachability-2026-11-28.md) with two existing real-resource Story smoke paths: `native_story_config_smoke.gd` and `native_story_selection_smoke.gd`. Both ran against an isolated, read-only staged copy of the game assets through the project-owned GDScript VM and Godot 4.7 with the Dummy audio driver. Each was a single bounded process, with a 180-second or 300-second timeout respectively; no lifecycle or memory stress test was run.

Both application runs printed their smoke `PASS` marker, and the parent shell recorded process exit status 0 for each. The config path entered `MessageFrame::output` once under `ScenarioLoop > sc00_Z000 > Hitret > AdvScreen::hitret`. The selection path entered it 100 times under `ScenarioLoop > sc00_Z005 > Hitret > AdvScreen::hitret`, and completed the original `AdvScreen::startSelect` / `HostWindow ID_SELECT` / `selectResult=1` flow.

Neither trace entered `OutputLogText` or observed the A14 `File.Open(4)` / fallback `Open(5)` → `Seek(0, 2)` → `WriteText` → `Close` sequence. Among the instrumented File methods, only `Open` was observed, and every observed call used mode 5 on the project save paths: two during config initialization (`SaveSystemData` and `SaveConfigData`) and three during selection (`SaveSystemData`, `SaveConfigData`, and `OnGameClear` → `SaveSystemData`). These are distinct from the statically identified A14 output path.

This is project-self-runtime reachability evidence for these two flows only. It shows that `MessageFrame::output` itself is dynamically entered, but does **not** establish that the `OutputLogText` branch is unreachable in all sessions or other paths. It does not establish Native Cotopha `File` semantics or official-runtime parity. A14 remains an unresolved P1 candidate; no behavior was changed.

## Method and isolation

A temporary trace-only patch was applied to a copy of `godot_port/scripts/csx_vm.gd` under `$RUN_ROOT/project`; the repository VM was not modified. For this run `$RUN_ROOT` was `/home/yzk-a14-config-trace.siVoxd`. The instrumentation printed function-entry names for `MessageFrame::output` and `OutputLogText`, and logged `Open`, `Close`, `Seek`, `WriteText`, and `OutputLogText` dispatches with the VM stack and instruction pointer. It logged only argument count and the `Open` mode, not text payloads.

The staged game copy at `$RUN_ROOT/game` was the resource path passed to Godot. Tests ran as unprivileged user `nobody`; the staged game files were not writable by that user. After both runs, the source game directory and the staged copy each matched all 11 entries in [`original-assets-readonly-manifest-2026-11-29.tsv`](original-assets-readonly-manifest-2026-11-29.tsv), including sizes and SHA-256 hashes. The game source directory was not passed to the runtime. The disposable staging tree, including its project/game copies and raw logs, was removed after the independent review. Raw temporary logs are not committed because Godot's normal dialogue output includes game text; this document records only the redacted trace summary and result.

The first config invocation emitted `Couldn't return to previous working directory` from the privilege-drop wrapper after the smoke had printed PASS. It was rerun from the accessible staging directory; the clean rerun recorded exit status 0 and no Godot error. Only the clean rerun is counted above.

## Reproduction notes

Use an external on-disk staging directory (not a tmpfs for the multi-gigabyte game copy), copy both the project and game directory, and make the staged game read-only to the test user. Apply the following temporary instrumentation only to the staged VM copy.

After `call_stack.append(frame)` in the VM function-entry path:

```gdscript
if func_name.contains("MessageFrame::output") or func_name.contains("OutputLogText"):
    var trace_frame_names: PackedStringArray = []
    for trace_frame in call_stack:
        trace_frame_names.append(trace_frame.name)
    print("[A14_TRACE] ENTRY name=%s ip=0x%X stack=%s" % [func_name, ip, " > ".join(trace_frame_names)])
```

At the start of `_dispatch_file_method` in that same staged copy:

```gdscript
if method in ["Open", "Close", "Seek", "WriteText", "OutputLogText"]:
    var trace_frame_names: PackedStringArray = []
    for trace_frame in call_stack:
        trace_frame_names.append(trace_frame.name)
    var details := "argc=%d" % args.size()
    if method == "Open" and args.size() > 1:
        details += " mode=%s" % str(args[1])
    print("[A14_TRACE] File.%s %s ip=0x%X stack=%s" % [method, details, ip, " > ".join(trace_frame_names)])
```

Run each test in its own process, from the staging directory so the unprivileged process can return to its working directory:

```sh
chown nobody "$RUN_ROOT"
chmod 700 "$RUN_ROOT"
mkdir -p "$RUN_ROOT/home"
chown nobody "$RUN_ROOT/home"
chmod 700 "$RUN_ROOT/home"
cd "$RUN_ROOT"
timeout --signal=TERM --kill-after=10s 180s runuser -u nobody -- env \
  HOME="$RUN_ROOT/home" XDG_CONFIG_HOME="$RUN_ROOT/home/.config" \
  XDG_CACHE_HOME="$RUN_ROOT/home/.cache" XDG_DATA_HOME="$RUN_ROOT/home/.local/share" \
  /usr/local/bin/godot --headless --audio-driver Dummy \
  --path "$RUN_ROOT/project" \
  --script res://tests/native_story_config_smoke.gd -- "$RUN_ROOT/game"

timeout --signal=TERM --kill-after=10s 300s runuser -u nobody -- env \
  HOME="$RUN_ROOT/home" XDG_CONFIG_HOME="$RUN_ROOT/home/.config" \
  XDG_CACHE_HOME="$RUN_ROOT/home/.cache" XDG_DATA_HOME="$RUN_ROOT/home/.local/share" \
  /usr/local/bin/godot --headless --audio-driver Dummy \
  --path "$RUN_ROOT/project" \
  --script res://tests/native_story_selection_smoke.gd -- "$RUN_ROOT/game"
```

Capture each command's exit status in the parent shell, inspect the smoke `PASS` marker and `[A14_TRACE]` records, then re-check the staged and source assets against the manifest. Do not infer official-runtime behavior from these runs or turn this bounded trace into a lifecycle/memory stress test.
