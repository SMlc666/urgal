# Symphonic Rain — read-only Skip button and saved read history

The Skip button is a read-only latch and clears at the next unread authored
dialogue. It is distinct from holding Ctrl, which can finish unread text.
Auto, manual late button input, modal/choice/protected waits, the native save
format, and portable numbered slot encoding are unchanged.

Original SR.exe retains the opcode 0x40 raw operand and script ID in
405D90 / 404AFC. 4361AC checks the pre-display latch before the new
output, and 424A7C / 424A9D call 406024 at the output dispatch boundary.
Urgal marks on logical reveal completion, not in the emission callback,
not on entering the following click wait, and not from an offline VM
running with auto-click. A newly marked line does not switch the current
encounter's pre-display latch back on. This does not claim display hardware
timing.

## Profile-local sidecar

`SRAuthoredRead-v1.dat` is a separate versioned record set. The exact loaded
script image SHA-256 namespaces the native (script ID, text operand) pair;
changes of package/version/translation do not inherit the old script's
read keys simply because its name or visible string matches. Missing or
invalid data is not treated as read. The untagged native-shaped SRSys
interval table can contain either native authored IDs or old Urgal event
ordinals. We preserve that table and do not automatically reinterpret
it. System records still use the stock SR10 representation when every
interval endpoint fits in an unsigned 16-bit value. A port record with
any larger endpoint uses an explicit URS1 format with unsigned 32-bit
pairs. Urgal can read either version; the stock game cannot read URS1.
Read history updates alone never write SRSys.sav. Loading a partial
reveal that lacks a proven authored operand doesn't guess the ID, even if
that reveal later completes. Visiting the authored opcode again earns it.

On successful numbered Save, return to Title or normal teardown, a
profile-bound writer holds an exclusive adjacent lock directory, validates
the authoritative file, unions its keys with only pending completed reads
and publishes via rename (no truncate fallback). A stale cooperating
writer cannot lose another writer's accepted keys. A seen file disappearing,
non-monotonic replacement, malformed file or lock contention fail closed;
the caller retains pending reads for retry, and a malformed file initially
loaded isn't silently replaced. A pre-rename byte check can notice an
out-of-protocol update before publication. This is advisory coordination
between Urgal writers on supported local filesystems, not an atomic
compare-and-swap against an external editor, and not a power-loss durability
claim. A crash may leave the lock directory: only remove it when all
instances using that profile have exited; do not remove the sidecar to
clear a lock.

Before a same-profile launcher switch, the old Hy session flushes outstanding
reads and the already-booted successor refreshes. If that handoff can't
safely finish, the old active session stays open.
