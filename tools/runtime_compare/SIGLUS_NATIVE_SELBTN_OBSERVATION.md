# Native Siglus pointer selection observations

The existing first optional INPUT_OBSERVATION_V1 tail and hard KEYLIST scopes
are unchanged. A separately versioned second tail adds a bounded partial
SELBTN catalog: original numeric result slots, native half-open hit boxes,
current held primary pointer, last native **delivered** selection and last
synchronous VM **consumed** selection. The tail is absent on both legacy
base-only cores and old first-tail cores. Neither absence nor a zero scope
is game termination. No label, filename, scene ID, raw picture or audio is
returned by the observer.

Delivered means the actual native release called the ordinary selector
consumer and placed its integer in the waiting runtime. Consumed is
stronger: a one-shot ticket follows the direct selector's normal same-step
SCRIPT poll, its owning call frame's delayed integer return, and the actual
integer stack push. It is not inferred from a coordinate, stopped animation
or pending integer. Other input, intervening ordinary poll/tick, callback
owner replacement, save restoration or ambiguous continuation invalidates
proof. A selection synchronized after intervening frames can deliver without
a same-step consumed proof. Do not label that action consumed.

The existing owned generated explorer binds select_choice_N from live
native offer slots (bounded wire vocabulary 0 through 15; always
incomplete). Shared typed scene evidence projects those slots as a 16-bit
integer choice_mask; each bit retains the raw original slot, and a hard
wait or unknown scope has mask zero. This does not expand the shared event
token grammar. The owned driver derives its point from the native rectangle
through the inverse aspect-preserving viewport and normal
Godot input bridge, qualifies the actual held ticket, and requires both
matched delivery and synchronous consumption. The next fresh admitted selector or hard wait,
independently submitted CPU frame and closed contiguous software mixer
window must also settle. Selector and hard-wait generations are separate
domains, not cross-engine synchronization identifiers. The generated
fixture has two identical labels with raw slots 0 and 2, an OFF hole and a
READ-disabled visible row. The actual script tests the exact integer; a
mutant requiring compressed index 1 refuses the successor even though
native delivery/consumption of slot 2 was genuine. The late-close fixture
retains delivery without same-step consumption. The continuous authored fixture verifies every original integer across two
adjacent selectors, a hard wait, a third selector and another hard wait.
A one-live-offer variant lets the shared left-led explorer retain both
independently owned sessions over all five real actions. The multi-offer
control also refuses a previously offered slot when the next generation
does not offer it, and an old choice callback when the same slot is offered
again. The callback holds the typed selector generation and owned action
step; a fresh binding from the new offer can still act. The final unknown
scope is not terminal. These are
public-generated native scenarios only, not publisher or complete
cross-engine parity.

The ordinary Siglus CI jobs use the same test-fixtures build for the fork
tests (with its virtual clock), the C++ input observer checks and the
existing Godot owned driver. The new generated selector Python module has
its own bounded invocation; previous media/hard-wait partitions and raster
VFS test remain mandatory. Direct local generated run:

    URGAL_SIGLUS_EXPLORE_GODOT=/path/to/godot \
    URGAL_SIGLUS_EXPLORE_FIXTURE_GEN=/path/to/siglus_fixture_gen \
    python3 -B -m unittest discover -s tools/runtime_compare -p test_siglus_selbtn_frontier.py

Without both paths, only pure typed protocol checks are run.
