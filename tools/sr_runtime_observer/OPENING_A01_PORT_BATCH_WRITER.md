# Port A01 batch projection writer candidate

This private candidate produces only the fixed state packets expected by
the standalone port batch reader. It does not run a game, send input, hook
an existing observer, dispatch a workflow, or change production code.
The legacy `observe_letter_state.gd`, including its 1184-only tail parser
contract, is byte-for-byte unchanged.

A trusted caller would have to transfer **exclusive** writer ownership
of the existing private `letter-state` file after the previous writer
has drained. The new writer adopts only the exact prior nonce, sequence
and unclicked seed packet. It will not silently restart the sequence,
switch files, consume a different wait, or accept a pasted outline.
It loads the pinned Script.pak through the strict Scene/A01 and SR01
decoders and requires independently matching live script image and
settled ownership before minting anything. Each successor comes only
from this immutable bounded authored plan. Source and successor subminute
remainders are authored calendar guards, not waits inserted by the writer.

The trusted caller must still attest the exact player, Window, plan and
private directory, with no previous or competing writer. The writer
checks the bounded existing file, monotonic packet generations, room,
actor, time, actual ordinary settled VM/render state, and adopts neither
a supplied cursor nor a supplied render mark. During reveal or an
unsettled ordinary phase it publishes only `other`. Wrong ownership,
out-of-plan jumps, and passage beyond the terminal stop the writer. It
can refresh the terminal packet while still at that live wait, but emits
no input authority. Its atomic same-directory replacement and permission
checks assume exclusive control; the writer is not a locking or sandbox
mechanism. If exclusive permission disappears it makes no write; the
independent reader must also revoke its binding, rather
than wait for the last prior state to expire.

An explicit `--actor-batch-writer` branch in the existing authored
software test reuses exactly the already modeled five Godot input pairs
and their optical assertions. The extra assertions check actual private
packet generations, non-qualification of partial reveal, refusals for no
authorization, wrong ownership and bad plan/seed, and no terminal input.
No authored text, token or archive locator appears in the test result.
This is port authored software plus candidate file publication; hosted
X11, actual hardware, input delivery, native parity and the old-writer
transfer on a protected route are still NOT_RUN.

```sh
godot --headless --audio-driver Dummy --path . \
  --script tests/kogado_hy/test_hy_opening_story_prefix_live.gd -- --actor-batch-writer
```

Use only the existing authenticated local authored path in `URGAL_SR_DIR`
with an isolated NoSync profile, as for `--actor-batch-projection`. Don't
relax profile or supply different source assets to pass the pins.
