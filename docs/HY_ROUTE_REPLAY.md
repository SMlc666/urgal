# Opt-in Hy route regression

This is a test of the **port**, not a recording or a native parity certificate.
It starts with an empty temporary save directory, recreates the player for
each run, and uses the previous run's serialized system data. No slot, flag,
score, scene jump or program counter may be supplied as an input.

Use a headless imported project with its native extension built. Set
`URGAL_SR_DIR` to the private game directory and `URGAL_HY_ROUTE_PLAN` to an
independent, frozen JSON fixture outside the checkout. Unset `KOGADO_SR_DIR`
to avoid autoboot. Run:

    godot --headless --audio-driver Dummy --path . --script tools/replay_hy_routes.gd

Require exit 0, no script errors, and the final `PASS port route matrix:`
line. Missing fixtures are failure, not a skip. The ordinary asset-free gate
only exercises the synthetic contract in `test_hy_route_contract.gd`.

## Private manifest

The array contains nine rows in playback order. Each row has exactly:

- `side`: `dacapo` or `alfine`. Start must actually offer the requested side.
- `decisions`: one digit per choice index or enabled map tag, including
  single-option prompts. Disabled options and surplus inputs fail.
- `performances`: one letter per chart. `H` schedules matching keys at their
  chart timestamps, `M` withholds input until the chart ends. Both use the
  production judgment engine and submit its result through the player.
- `media`: ordered opening markers (`O`) and single-digit credit variants.
- `ending`: the one newly expected Album bit, as a decimal integer.
- `bank`: the complete expected array of set global bit indices after reload,
  including non-Album bits. Neither this nor `ending` is applied to the game.
- `scenes`, `lines`: expected scene entries (including the initial one) and
  dialogue emission count, not unique lines of text.
- `digest`: lowercase SHA-256 of the UTF-8 event list joined with LF, no
  trailing newline. In order: `scene:<requested alias>` for script-directed
  transitions, `chart:<song code>:<final gauge>` for completed performances,
  `media:<single marker>` for each opening or credits handoff.

Use independent reviewed expectations. A fixture frozen from a previous
port run detects regressions, not differences from the original. Keep
private route inputs, logs, save files, and original assets out of source control.

The runner accelerates waits and text, uses semantic title/choice/map actions,
suppresses ordinary stage drawing and story audio, and skips media after
checking the handoff. It checks control flow, chart judgment, exactly one
title return, persistence and Album counts. It does **not** measure frame
timing, decoder EOF, key device delivery, visual or audio equivalence, or all
possible branches. Those require separate tests.

If the title loading controller is present, the replay advances it through
ordinary host ticks and requires it to reach AVG before replaying the branch.
It never calls internal scene activation to bypass the loading handoff.

The stabilized private regression ran on the corrected side-selector/media
implementation using Godot 4.7 and original resources: nine cold profiles
finished six Good and three Bad routes (427 scene entries, 118,835 dialogue
emissions, 80 judged chart sessions). The manifest and results are kept
private. This was accelerated port replay with intentionally exercised
misses, not nine real-time native playthroughs.
