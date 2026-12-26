# Native Siglus decide-wait observations

This is a production port observation interface, not a reference adapter,
game automation, or a complete Siglus action catalog. It covers native
`KEYLIST.WAIT` and `KEYLIST.WAIT_FORCE` (scope 1), and the distinct
`MESSAGE_KEY_WAIT` (scope 2) only after the real `MESSAGE_WAIT` reveal
procedure pops. The ordinary R/PP/PAGE blocker is not interpreted as a
KEYLIST hard wait or available during reveal, auto-advance or skip.
Modal/edit/selection/skip or otherwise unsupported scopes do not expose
those offers. The message scope currently admits Enter only; ordinary
MWND pointer controls are not guessed. A primary-click offer
requires a separately bounded, control-free viewport context. No pixels,
scene labels, paths, script values, raw key codes, key histories, or
screenshots are returned.
The existing owned explorer consumes these scoped offers and native receipt
events through the ordinary Siglus adapter, independently from any
original-side profile.

## Boundaries

- The wait sequence is captured when a hard wait is created or the actual
  message reveal promotes to the key-wait procedure, not when an unrelated
  modal joins it. The monotonically issued sequence is
  local to the current VM instance, is not serialized, does not rewind
  on restore, and stops issuing IDs at exhaustion.
- A receipt requires an ordinary fresh down and matching up in the same
  admissible wait, not just a gameplay down/up stock flag. Repeat-only,
  duplicate held down across waits, and invalid/out-of-scope pointer
  coordinates cannot qualify. The raw and mapped points must both lie
  inside the same bounded viewport context; resize or observed scope loss
  clears the proof. The observation ledger does not change how gameplay
  handles any of these inputs.
- Enter and primary-pointer receipts originate at the ordinary release's
  actual hard-wait consumption branch, after stock down/up validation and
  after modal, editbox, skip, movie and button handlers have had priority.
  A message receipt additionally requires the exact previously offered
  generation to have genuinely left MESSAGE_KEY_WAIT at the existing
  message advance branch. An action that merely finishes reveal,
  an automatic release or an older generation cannot produce that receipt.
- The port exposes only the last successful step; a queued-but-unstepped
  input makes the previous observation unavailable. A step without a new
  consumed release carries no old receipt. Each observational call leaves
  runtime state alone.
- Input observations do not attest either the pixels submitted or the
  audible effect. The existing independently observed software-frame
  and audio channels still supply those facts.

Older cores and callers retain the unchanged `UrgalCoreApiV1` prefix,
size rules and exported entry point. The optional first tail is usable
only after base size, tail version and callback validation. The C ABI
and `UrgalCoreHost.observe_input_json()` expose only bounded numeric
signals. The empty string represents unavailable capability/evidence,
and scope zero represents no admitted wait, **not** termination. Scope 2 adds no fields to the existing ABI and supplies no pointer offer.

## Generated controls

This changes the audited vendor source and Urgal independently. The vendor
delta must be present before compiling the Urgal consumer. Do not publish
a gitlink that has not yet been made available. The existing source-only
jobs mandatorily run the generated C ABI check (using the normal no-feature
core and a small legacy mock) and the Godot numeric bridge probe. For
local reproduction, build a feature-free core and the separate fixture
generator per the Siglus CI instructions; retain an old real core or build
the existing legacy mock for the compatibility case.

```sh
"$FIXTURE_GEN" --engine siglus_observe_inputs --out "$TMP_DIR/full"
"$FIXTURE_GEN" --engine siglus_observe_inputs_short --out "$TMP_DIR/short"
g++ -std=c++20 -Wall -Wextra -Werror -I native/include \
    native/src/urgal_core_loader.cpp native/tests/test_siglus_input_observation.cpp \
    -ldl -pthread -o "$TMP_DIR/test-siglus-input-observation"
"$TMP_DIR/test-siglus-input-observation" "$NEW_CORE" "$OLD_CORE" \
    "$TMP_DIR/full" "$TMP_DIR/short"
```

The admitted long route changes from Enter and pointer to pointer only
through a real script-side disabled Enter, while the short route leaves
the admitted wait scope. The fixture holds the entire CPU framebuffer
constant across these native changes. A separate vendor control tests a
real engine modal's dismissal without crediting the still-live hard wait.
The actual VM restore test returns to the same authored wait in the same
instance and verifies a later identity. The C ABI controls check that
ordinary repeat after a fresh down still qualifies, while repeat-only,
stale down from the previous wait, duplicate down, raw/mapped pointer
outside the viewport, non-finite input, and resize do not yield receipts
even when the existing gameplay release advances.
The ordinary owned comparator additionally runs independently generated
async PRINT→R→PAGE→KEYLIST waits at authored 800×600 geometry. Two
normal launcher processes independently discover two repeated message-key
offers, preserve the distinct last hard wait, and reject a stale callback
for the same action name. Native tests cover release-only, a held input
across reveal promotion, auto-advance and restored occurrence rejection.
These are generated, production-runtime evidence only. No original or
matched cross-engine behavior was measured.
