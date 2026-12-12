# Original application entry and UI ownership

A normal launch (`play.sh` or `--title`) starts the CSX application after loading
its prologues. It does not look at a Title return integer or independently
interpret a title button ID. `main` is the script's process entry. On the
reference fixture, `main` invokes its own initialization, the `Starting`
loop, then postprocessing. `Starting` invokes Logo/Title, creates or
resumes a ScenarioLoop, enters Appreciation, and handles an accepted exit.
These are script calls, not a routing table in the adapter.

The frontend's Story/menu render modes observe live frames; they must never
change the authored continuation, synthesize a return value, or consume a
native menu command. A developer-requested standalone scenario is a separate
entry point, not the normal title workflow. Its explicit return to the
application starts the original continuation in the already initialized VM.

The original startup logos and gallery no longer depend on a minimum numeric
depth or a scene-name exception for visibility: the source sprite's visibility
and generic sibling paint order are authoritative.

## Verification boundaries

- Normal gameplay should prove Title Start and Continue move to ScenarioLoop
  while the authored dispatcher remains on the stack.
- Exit should show the original AskGameExit confirmation, not quit directly
  upon reading a button ID.
- Appreciation must accept its own tab/close controls and return via CSX,
  with no duplicate Godot page, input alias, or auto-restart fallback.
- Synthetic tests may explicitly replace the VM entry to verify stale
  asynchronous work is invalidated, but cannot certify the above behaviors.
- The sample fixtures are isolated; do not put logs, embeds, or saves
  containing original game resources in distributable artifacts.
