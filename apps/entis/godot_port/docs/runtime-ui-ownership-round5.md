# Round 5: original Story UI ownership

This round changes UI runtime and test coverage, not the project save
schema or the native SystemObject import/export boundary.

## One input owner

`native_ui_modal.gd` connects verified CSX continuation names to their
original form pages, their original filter button index for cancel, and
whether a known authored exit needs a bounded wait. The active CSX frame,
not Godot Z order or a list of buttons, chooses the foreground. This
currently covers Config, Voice Details, History, Save/Load, and the
nested original Confirm form. Some forms are embedded inside an unmarked
HostSprite root; recurse to the registered form instead of guessing from
window dimensions or button captions. Enable inheritance starts at the
registered foreground form, for example when a second Title Continue
encounters a stale disabled layout wrapper above the locally enabled
Load form. Disable inside the form, an outgoing ancestor guard, and
an independent Godot modal still block input.

Godot masks pointer, focus, and control signals outside the active form
while leaving the original HostSprite Enable state intact. A modal may
not advance or skip the underlying Story. Validate an attributed window
command again when CSX dequeues it: UI work queued before the modal began
does not belong to the modal. Unattributed host/system commands retain
their existing behavior. Restore a weak bookmark from the prior scope
only if the script has not supplied an eligible active focus. Scope an
Escape or right-click tap to the exact owning continuation and
`InputFilter` index 5; the original physical input mapping remains intact.
Do not globally reinterpret input indexes as bit masks.

## One exit lifecycle

A deferred animated detach is an owned, bounded request with weak
window/sprite/frame references and attachment and animation generations.
It masks only the exiting root and removes commands originating in that
subtree. Replacement/reparenting and entry restart cannot detach a new
owner by mistake. The normal synchronous path stays immediate. Only the
observed Voice Details immediate-detach sequence is opted in; this is
not a global delay added to native `DetachSprite` calls. Raw original CSX
already calls `WaitUntilSpriteActive` on animated Config, History,
Save/Load, and Confirm exit paths. They keep those authored waits.

## Compatibility UI

The verified original Story path allocates no Godot fallback Config,
Voice Details, History, or Save/Load panels or their skins. A separate
compatibility path creates the requested panel lazily and reuses it only
if an applicable original entry is unavailable. Host-owned confirmations
and CG/appreciation features that are not duplicate menus are preserved.

Confirmed Story Return to Title completes the original `ScenarioLoop`
cleanup normally. The VM reports completion provenance independently
of errors and synchronous calls. Godot resumes native `Title` on that
return, rather than leaving a halted black Story view. Original
`Starting` similarly returns to Title after ScenarioLoop, with an
intervening Logo phase; this port still does not replay that logo here.

## Reproduction

Use the asset-free CI suite for state/queue/focus and lifecycle tests.
With independently supplied original resources outside the repository and
the pinned codec/Godot build, run the full original UI matrix:

    bash godot_port/tests/run_native_real_resource_smokes.sh --ui-matrix /absolute/original-game

It takes the same read-only staging and source-manifest path as regular
real-material tests and initializes the built codec registry in that
staged copy even from a fresh source checkout. Story menu tests use viewport key taps to check
correct Escape close; no game data is needed in CI. Frame tests measure
headless projected alpha, not desktop GPU output or physical device input.
