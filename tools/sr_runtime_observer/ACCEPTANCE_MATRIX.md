# Replay a collected private acceptance set

Use one folder outside Git, with independent original and port runs captured
by the existing tools. This command revalidates the retained evidence; it
does not launch either game, fake a missing case, or execute a manifest.

```sh
kit=tools/sr_runtime_observer
python3 -B "$kit/acceptance_matrix.py" "$PRIVATE_MATRIX" --decoder "$TRUSTED_SR_RANGE"
```

Use the decoder built by [the cold-load instructions](COLD_LOAD.md). The
folder layout is:

| Case | Capture folders within the matrix root | Independent references in `refs/` |
|---|---|---|
| `option_wipe` | `option_wipe/{original,port}` | `title.png`, `config.png` |
| `load_clean`, `load_seeded`, `album` | `modal/<case>/{original,port}` | `title.png` |
| `cold_load` | `cold_load/{original,port}` | `title.png`, `loaded.png`, `following.png`, `fixture.sav` |
| `backlog_prepared` | `backlog_prepared/{original,port}` | `backlog/` per [BACKLOG.md](BACKLOG.md) |
| `map_prepared` | `map_prepared/{original,port}` | `map/` per [MAP_PAIR.md](MAP_PAIR.md) |
| `opening_wait` | `opening/{original,port}`; no Esc required | `title.png`, `pause.png`, `wait.png`, `wait_atlas.png` per [OPENING_PAIR.md](OPENING_PAIR.md#separately-observe-the-title-loading-phase-c11) |
| `opening_timing`, `escape_overlay` | `opening/{original,port}`; include both Esc manifests for the latter | `title.png`, `pause.png` |
| `rhythm_visual`, `rhythm_audio` | `<case>/{original,port}/{hit,control}`; use `--visual-l` only for the visual captures | `rhythm/` as documented in [RHYTHM_PAIR.md](RHYTHM_PAIR.md) |

Use the same privately calibrated title reference for applicable routes.
Pass `--case NAME` (repeatable) for focused development; the JSON explicitly
lists unselected cases. CI tests the workflow with synthetic data, not these
private runs. Exit 0 means every selected case passed, exit 1 means at
least one observed failure, and exit 2 means incomplete with no observed
failure. The result includes every selected status, even when another case
fails. Missing captures never make a full pass.

The optional `--case opening_wait` checks only Start → Wait → rain handoff.
It is a separate row in the full roster: a good opening clock does not excuse
a missing Wait, and a good Wait does not excuse a broken clock or Esc overlay.
A missing capture or reference is NOT_RUN, not an implicit pass.

Passing this roster covers only the listed witnesses. For example,
`option_wipe` does not establish exact input readiness; `escape_overlay`
does not establish key-to-display latency; and a visual rhythm hit cannot
substitute for audio-aligned input. Backlog interaction on a prepared screen
does not establish history generation and reports that separately.
The prepared map case cannot establish how the map was reached, or the
internal branch tag. Never publish captures, slot files,
audio or private reference directories.
