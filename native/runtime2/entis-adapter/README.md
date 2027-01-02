# Entis native core groundwork (#927 P4)

This standalone, dependency-free Rust crate ports the current Entis CSX image
admission contract at Urgal `fd9e1f030dd5c5da1c039ee32e2a0d0ee1a9b2ac`,
`apps/entis/godot_port/scripts/csx_bytecode.gd` (_index_only_). It has no
Godot, renderer, archive/media decoding, platform access, or host calls.
A future native VM must execute only the admitted immutable image, borrowing
the verified instruction boundaries and conststr reference list from the
same byte slice. The separate code-container slice below qualifies function/prologue admission;
epilogues remain inactive and runtime stepping is a later stage. No VM, gameplay or original parity is claimed.

The slice covers all 15 opcode operand layouts, all seven immediate types,
strings/constants, exception/relative branch targets, and authored bounds:
64 MiB image, 10M instructions, 10K instruction batches, 65,536 UTF-16 units
and 4,096 arguments. It preserves validation order, source truncation/error
precedence, and the source's signed PackedInt32Array branch-target receipt.
It checks UTF-16 spans without materializing text, just like the legacy index
lane, leaving the later typed string resolver to enforce its own contract.
The error enum is typed; localized text belongs to the presentation layer.

Run the normal native tests without downloading any crates:

```sh
cd native/runtime2/entis-adapter
cargo +1.101.0 test --locked --offline --all-targets
python3 -B tests/container_oracle/run.py --runtime-storage
python3 -B tests/container_oracle/run.py --startup
cargo +1.101.0 fmt --all -- --check
```

Six integration test groups adapt the existing generated
`apps/entis/godot_port/tests/vm_safety_smoke.gd` fixtures (33 fixed forms and
truncations, Japanese UTF-16/f64, conststr references, batch crossing, branch
into operand), plus variable forms, limits and error ordering. An optional
test-only source differential compares the exact unchanged old parser and
new Rust code on the same bounded deterministic 8,206 vectors, including
5,000 random short inputs, without loading a game:

```sh
python3 -B tests/oracle/run.py
```

Requires an existing Godot executable (override with GODOT) and Rust 1.101.0.
The differential rejects changed legacy source, incomplete or duplicate
receipts, and any mismatch in valid instruction boundaries/conststr order
or invalid localized diagnostic. It is not production Godot glue and is not
yet admitted to the shared CI job. Local Godot 4.8/Rust 1.101.0 observed
8,206/8,206 exact, 155 valid and 8,051 rejected; initial four overflow
diagnostic differences corrected and retained in native tests. This is
migration of the existing project semantics, not stock runtime equivalence.

## Code container admission

`admit_code` borrows the full immutable CSX source and admits only header,
declared section spans, ordered function records, constant-string table,
image validation, and function/prologue entry boundaries. It follows the
first image/conststr and unique function-section behavior of the current
legacy loader, including ignored valid trailing bytes/function-section
tail, fixed limits and literal unresolved function-name reference
placeholders. Epilogues are exposed as **unvalidated** addresses, because
legacy load_csx does not check or execute them. No function lookup map or
case-folding semantics is invented. Valid UTF-16 (including BOM and
embedded NUL termination) is qualified; malformed surrogates that the
legacy runtime cannot represent as a normal Rust String are refused
explicitly and are outside the accepted parity scope.

The code-only API leaves global/data storage content unadmitted even if
malformed, preserving its original narrowly defined contract. The separate
pure-storage program admission path below qualifies initialization; neither
path is full VM execution. Other opaque sections remain opaque.

Five new Rust integration groups include the existing hosted main/prologue
fixture and generated constant table, plus precise source errors and
metadata boundaries. The optional test-only source differential directly
executes unchanged legacy `CsxVM.load_csx` with no global/data storage on
240 generated full CSX files and compares section spans, ordered functions,
prologues, raw epilogues, constant strings, instruction boundaries and error
strings. It copies only tracked public source and existing CP932/staging
dependencies to a temporary project; no game files or save data.

```sh
cargo +1.101.0 test --locked --offline --all-targets
python3 -B tests/container_oracle/run.py --runtime-storage
python3 -B tests/container_oracle/run.py --startup
python3 -B tests/container_oracle/run.py
```

Local proof: 240/240 exact (30 accepted, 210 rejected) with Godot 4.8 and
Rust 1.101.0. The earlier 8,206-case image differential remains separate.
Unsupported malformed UTF-16 and storage objects are separately tested as
explicitly unadmitted, not counted in the full legacy differential.

## Pure global/data storage initialization

`admit_program` admits code and parses every global/data descriptor in
physical section order, before image/function/prologue checks just as the
legacy index does. The earlier `admit_code` API deliberately remains
storage-blind. Descriptors preserve repeat sections, high-bit single-value
markers, unresolved string reference placeholders and ignored section tails.

Pure initialized values retain scalar types (including unsigned stored DWORD
as legacy positive i64 and exact f64 bits), nested arrays, null references,
empty hashes, ordered group tags, and the exact Point/Size/Rect/Time/SpriteParam
defaults and field order. Constructor-free custom instances are empty as in
legacy. Global/data slot lists retain duplicates; exact name lookup borrows
the last original slot instead of creating a separate cloned value. Group
duplicate tags replace the first ordered entry. Object mutation/aliasing
during execution isn't qualified yet.

Host-backed classes and classes with an exact declared script constructor are
explicitly refused with scope/class identity; no constructor is executed or
fake host object substituted. Recursion deeper than the native bounded domain
(256 descriptor levels) and malformed UTF-16 are explicit unqualified
inputs, not claimed legacy behavior. Initialization is pure and does not
expose a partially accepted executable state.

```sh
cargo +1.101.0 test --locked --offline --all-targets
python3 -B tests/container_oracle/run.py --runtime-storage
python3 -B tests/container_oracle/run.py --startup
python3 -B tests/container_oracle/run.py --storage
```

The existing actual legacy load_csx test harness is reused for a separate
100-case generated storage corpus. Local Rust 1.101/Godot 4.8 proof:
100/100 exact (67 accepted, 33 rejected), comparing typed initialized
slot/order/name-lookup values and exact legacy parse diagnostics. Unsupported
host/script/depth cases are covered by explicit negative Rust tests, not
counted in the parity corpus. Five storage test groups plus prior 11 pass;
no commercial data, media, renderer or new production Godot glue.

## Host-free pure native execution

`PureVm` executes the first actual pure CSX opcode family directly from an
admitted immutable ProgramAdmission: free; scalar immediate load; global/data
references by validated index or exact name; scalar store; jump/cjump; named
script calls, scalar local declarations, local reference reads/writes,
frame/block enter/leave and return; local script exception continuation;
initialized/immediate/local arrays, hashes and constructor-free objects
with typed element reference access;
operate, unary and compare. Each step updates actual IP, stack, instruction
count and return state; it is not an image inspector. It preserves the
legacy duplicate-name reference behavior, missing-name null, signed immediate
read, constant string resolution, stack/target admission, source underflow
and source default selectors. Conditional jumps preserve the source's taken-only
boolean re-push; backward jumps have no host idle side effects in this
host-free domain.

All numeric selectors are supported for qualified null/integer/real operands,
including signed wrapping arithmetic, division by zero type, integer/floating
comparison distinctions, and exact signed float zero. Strings are admitted as
text; concatenation with null/int/string and ordinal textual comparison are
qualified. Numeric string coercion is bounded to ASCII signed decimal integers
(i64 for integer conversion; at most ten ASCII digits excluding the optional sign,
within i32, for real conversion with signed zero). Long leading-zero decimal
strings can produce a different or non-finite real in the source parser despite
a valid integer conversion; they remain qualified for integer conversion only. All
other string numeric coercions remain explicitly unsupported. Real-to-text
uses the bounded source-qualified formatting below, not Rust Display. Nonfinite/out-of-range float-to-int conversion,
shift counts outside 0..63 and signed division/remainder overflow are also
unqualified rather than assuming one platform's behavior.

Scalar store replaces its left stack item with the assigned result. Direct
assignment uses selector 255; other selectors apply the verified arithmetic
family to the live named entry. Non-reference scalar targets instead coerce
to the left value's type regardless of selector. Global and data names each
use their own mutable ordered dictionary; retained name references observe
writes, duplicates resolve to the same name, and new names are not new
descriptor indices. A full dictionary still permits existing-name updates
but refuses new names after consuming the RHS. Other unqualified compound target values and host-mediated mutations remain outside this slice.

Script-call mode 3/5 dispatch uses the admitted function table, exact spelling
before source simple Unicode lowercase fallback (last exact duplicate and last colliding name win, respectively).
Compiled function entry is not implicitly executed: call records the next IP
and transfers raw arguments; enter binds scalar/default formal values,
preserving source ref formals as references. Named and indexed local loads
produce references to the frame dictionary, or forward a reference formal.
Local references retain their owner after frame exit. Inner anonymous blocks
record previous local count; leave erases names exactly (including shadowing,
not restoring earlier duplicates). Function return resolves the top item,
pops the frame, restores the saved IP and pushes only a non-void result; kind1
preserves the pre-existing eval stack. Source depth/locals/block limits and
ordinary missing-frame/index/call-arity errors are enforced. Host-free cases
with absent function, unsupported host/member call, unqualified raw/scalar
this-bearing frame,
unsupported object/host defaults stop explicitly. Raw local reference chains remain
unsupported: ordinary reference-formal loads forward the existing reference,
new/block declarations store default values, and assignment resolves once; no
qualified authored operation has been established that constructs a nested raw
local reference. No recursive dereference or synthetic reference is invented.

Scalar local declarations (new mode1, reference/integer/real/string defaults)
append the source's ordered local index and overwrite the exact dictionary
entry, including duplicates. Each frame records the pending declaration name
and stack depth; a one-RHS declaration initializer clears the latch, performs
selector255 assignment or qualified arithmetic, and consumes the RHS without
pushing a result. Intermediate scalar-coercion stores preserve the latch only
at the exact source stack height; ordinary reference stores clear it. Local
references and reference formals mutate the actual caller/retained dictionary,
not a snapshot, even after the source frame has returned. A named-only write
does not create an indexed local; declaration-list capacity and dictionary
capacity are distinct, and existing-name updates remain legal. Source
anonymous-block leave erases names (not restoring shadows); the declaration
latch may survive block leave and initialize a new named-only entry.

Arrays are the first live compound family. Admitted immutable storage array
values materialize into VM-only shared owners (separate from descriptor slots);
immediate load, local declaration and missing array formals create fresh owners.
Assignment, arguments, returns and element references share the actual owner:
by-value array parameters still retain identity, and an escaped element
reference still owns the old array after its variable is replaced. Opcodes
10/11 accept direct/indirect signed integer and qualified decimal-string or
finite real keys; the reference retains its raw typed key while actual array
access uses direct Godot int(key) conversion. Negative/out-of-range
reads yield null, valid writes grow with null holes up to index65535, invalid
new indices fail after consuming the RHS while retaining the reference on
the stack. Existing initialized entries beyond the growth limit remain
indexable. Scalar arithmetic updates of array elements use the existing
source arithmetic family. Nested array values can be shared; cycles are
explicitly unqualified rather than creating reference-count leaks.

Live hashes use the same owner/reference model, separate from immutable
admitted descriptors. A grouped-data field list materializes as an ordered
dictionary; duplicate names replace the existing slot without moving it.
Immediate load, local declaration and absent hash formals create fresh owners.
Direct/indirect integer, string, real and null keys are distinct typed values
(including empty/Unicode strings and signed integers). The actual Godot hash
key equality canonicalizes signed real zero and all NaN sign/payloads,
retaining the first inserted raw real key bits and ordinal on replacement;
integer zero/one stay distinct from real zero/one. Missing keys read null; assignment
and scalar update selectors preserve insertion order, refuse new keys at
65,536 entries after consuming RHS, and still update existing keys.
Assignments/calls/returns and retained references share the original owner.
Mixed nested hash/array aliases are supported; cycle detection traverses both
owner types and refuses a back-edge before modifying the established graph.

The source's array Add creates a fresh shallow-copy outer owner, appends an
array's elements or a single qualified value, and preserves nested owner
identity. The 65,536 result cap is checked before copying. On overflow the
source both returns a fresh empty array and reports an ordinary step error:
operate pushes that empty result; reference updates replace their target
and declaration initializers consume RHS and clear the pending latch before
the error. Ordinary step continuation remains possible. Existing compound
numeric/default conversions use source 0/0.0, so binary arithmetic, bitwise,
logical and unary selectors preserve type and signed zero through the same
scalar engine. Array/hash truthiness follows nonempty state, including cjump
and logical-not. Cross-type equality/inequality and unknown comparison
selectors are qualified without stringification. Same-compound equality now
follows the source Variant semantics: same owner is equal even with NaN;
distinct owners compare recursively with strict nested types (integer1
differs from real1.0), scalar real equality including signed zero/NaN, array
order, and hash typed keys independent of insertion order. The comparison
stops explicitly outside the verified acyclic depth32 / 1,048,576 value-pair
budget, not pretending to implement the source recursion-limit fallback.

Compound formatting supports null/int/string and qualified real leaves and nested array/hash
owners in the verified depth32 / 1,048,576 UTF-8 byte domain. The exact
source representation uses <null> inside collections, quoted escaped strings
(including apostrophe and C escapes), ordered hash entries with spaces and
comma delimiters. This format is used by source string concatenation,
nonreference text stores and lexicographic comparison when qualified;
real leaf and raw real hash-key formatting admits exact finite multiples of
1/256 within ±2^20 and source-observed inf/-inf/nan. Integer-valued reals
retain .0, signed zero renders 0.0, fractional trailing zeroes are removed.
A generated Godot 4.8 probe compared 196,609 dyadic values (exhaustive
-256..256 grid and deterministically sampled full range), plus endpoints
and special values, against the exact integer decimal decomposition.
Arbitrary other finite floats remain explicitly unsupported. Control and line-separator strings in the
oracle use UTF-8 hex receipts to preserve exact bytes through JSON framing.

Script exception continuation uses the source's count-minus-one enter
handler record, independent of the marker spelling. Each try owns the catch
IP, lexical block depth, local count and evaluation-stack watermark.
Ordinary leave removes only its matching handler. Call mode0 reads its
unsigned16 exception code, consumes arguments in source order, accepts
@CATCH with zero/one message, and selects the nearest live handler across
call frames. It truncates frames, stack, locals and block scopes to the
record, preserving source declaration latch and existing references. The
pending code/message bind to the two authored catch parameter names
regardless of declared type. Bad throw form, missing/corrupt stack, invalid
catch arity and scope limit, or uncaught exceptions are ordinary source
errors, preserving preceding side effects rather than a fake host exception.
Throw message conversion uses the qualified source text domain (null is
<null>, zero args is empty); real formatting uses the same bounded domain.

Pure script object instances materialize the existing source-qualified
constructor-free descriptor defaults and preserve live owner identity.
Immediate/local object creation uses the same Point, Size, Rect, Time,
SpriteParam and custom no-constructor definitions; host classes stop explicitly.
Authored runtime constructors execute as described below. New mode0 pure
creation/discard executes construction effects and discards the value.
Typed direct/indirect fields use the real indexed name order and field
dictionary: missing or negative/out-of-range reads give null, indexed
writes permit 0..65535 and grow ordered placeholder names without inserting
missing dictionary fields. Later named insertion of such a placeholder
appends a duplicate ordered name as in the source. Named instance references
ignore the set_field capacity refusal (expression result retained, dictionary
unchanged), unlike indexed writes. Object aliases survive variable replacement
and mixed array/hash/object nesting; a source reference formal to an object
resolves its RefCounted owner, so formal rebinding does not replace the caller's
variable. Source object equality is owner identity, truthiness true, integer
conversion default0. Recursive float conversion now follows source `x`
field first if present (even null), then `value`, then zero; nested pure
object fields share the qualified scalar/array/hash numeric rules, bounded to
32 recursive links. Dynamic object textual identity remains unqualified.
Left `Vector2D` operands on Add/Sub/Mul/Div recurse x then y into a fresh
plain Vector2D instance, bypassing any authored constructor; matching-class
right vectors supply corresponding fields, other right values broadcast.
Missing fields are null, recursive array/string/integer/real behavior is
unchanged, and compound assignment replaces the owner while existing raw
field references keep their previous owner. A recursive array concat limit
still evaluates the other field and returns the vector result before the
source ordinary error. A right-only vector enters ordinary x/value float
coercion. Division checks the converted denominator before the numerator,
including zero guard without evaluating an unqualified numerator. Recursive
vector expansion uses one depth32/65,536-node budget plus cumulative
64 MiB accounted allocation and 1,048,576 result elements, including cloned
array leaf string bytes and conservative text formatting growth, checked
before clone/allocation. Shared DAG operands are borrowed, not cloned during
recursive field lookup. The source ordinary single-array cap error remains
checked before its result budget. These are conservative result-accounting
limits, not a claim about allocator RSS. Unqualified real-to-text/object identity formatting
remains explicitly outside the qualified domain.

Pure script member dispatch uses explicit mode2 receiver resolution and
class::method lookup with the existing exact/simple Unicode lowercase fallback.
The pending raw argument list preserves original argument references but
prepends the resolved pure receiver owner. Current-this mode5 checks an
exact class method only, then ordinary global fallback, matching the
source distinction. Frame this owner is independent of local this rebinding
and inherited by nested frames without an explicit owner. Member load mode2
returns that owner or null, or creates a typed field reference. No-owner
field references read null and refuse store after RHS consumption. New mode2
pure field declarations use source checked set_field capacity (unlike the
ordinary named reference store), no-owner pure declaration is a no-op.
GetType mode2 resolves qualified null/scalar/array/hash/object type names
without host dispatch. Ordinary missing receiver/method errors consume
source arguments. Raw-reference/scalar this-bearing frames and host-special
member paths (hitret, GetCursorPos/GetRectangle) remain explicit refusals.

Runtime authored pure constructors use exact class::class lookup (builtin
class defaults take precedence), last exact duplicate address, and a separate
synchronous continuation with the created owner as the single pending argument.
The caller stack, frames, IP, pending return/arguments and return value are restored;
object/global/data writes and cumulative executed instruction count survive.
Constructor return is discarded. Nested scopes share the source 1,000,000-step
budget and 32-scope cap; ordinary failures retain side effects and wrap the
source error with the observed possible-effects flag. Unqualified host/opcode
behavior stops the machine explicitly, rather than fabricating a source failure.
The separate `admit_program` immutable descriptor lane still refuses authored
constructors: it does not execute code. `PureVm::load_pure` is the fresh runtime
initialization lane. It validates code and all descriptors first, then constructs
each global, each data value, and ordered group fields using the same pure
constructor machinery. Only committed original slots are indexed during a
constructor; named writes can create a future key before its authored slot is
inserted, and those later insertions replace the name without changing the
original ordered slot values. Compound slots and name maps share the live owner;
arrays preserve nested lexical order and unfinished arrays/groups are never
committed. On ordinary constructor failure prior effects and prior slots remain
visible in the typed failed-load receipt, with the exact global/data/group scope
and constructor error. The failed machine cannot run an entry. Host/unqualified
construction is explicit unsupported, never represented as a source ordinary
error. Ready load does not execute prologues or any ordinary main instruction.
A caller can explicitly step the existing pure entry at image offset zero.
The pure source startup lane also exposes `execute_prologues`, `start_entry`
and `call_function_sync`. Prologues run in authored address order, restoring
the caller continuation between entries, and stop at the first error with the
prior completion count. Named entry replacement uses exact/simple Unicode lowercase lookup,
retains initialized storage and cumulative count, discards previous stack/frames/
pending arguments/return and clears the completed-entry name. A top-level
ordinary return records the actual authored frame name, not the lookup alias.
Synchronous named calls reuse the same scope mechanism as constructors, including
source argument/budget limits and the minimum ancestor deadline, preserve live
caller stack/frames and return typed result/step/effect/IP evidence. No source
host suspensions, resource handles, callbacks, host teardown, UI interactions
or commercial game startup parity are claimed. These APIs execute only the
qualified host-independent VM domain. Raw epilogue addresses remain inactive.

Pure Array member methods now execute the actual source GetLength, IsEmpty
(array or slot), Find, Push, Pop, Insert, Remove/RemoveAll (arity-sensitive),
Swap and Clear behavior. Insert clamps its ordinal; Remove and Swap validate
the source index domain, and range removal handles negative or zero counts.
Push/Insert enforce the source 65,536 limit before mutation and consume the
call operands on ordinary limit failure. Aliases and retained source references
continue to observe the live owner and index. Find is direct Variant equality,
not CSX compare coercion: qualified scalar numeric mixing and null are distinct
from same-compound strict structural equality; nonnumeric mismatched direct
operators are explicitly unqualified rather than inventing a Godot script-error
continuation. Member index conversions require qualified int/finite real/decimal
string direct `int(Variant)` behavior, not the VM's null/compound numeric default.
Array cycle insertion and host IsButtonChecked remain explicit refusals.
Hash member methods GetLength, GetTagName, IsEmpty, Remove, RemoveAll/Clear
preserve all qualified scalar key types, insertion order and alias owners.
Missing tag ordinal yields an empty string, null tag text is `<null>`, and
removal shifts later ordinals while retaining distinct original key types.
Other real tag/string formatting remains unqualified. Both array and hash dispatchers
retain source zero result for ordinary unknown method names; this is not a host
fallback. Compound key identity/hashing remains outside the qualified domain.

Pure String member methods implement source GetLength, Find, Replace, Middle,
Left, Right and Char by Unicode codepoint, including supplementary scalars and
combining marks as separate units. Empty Find returns -1; empty Replace target
is unchanged; Middle negative start/invalid count returns empty and -1 count
means the suffix. Negative Left/Right counts exclude units from the opposite
edge; out-of-range Char returns zero as the source does (Godot's incidental
engine error log is not synthesized). Direct `str(null)` search/replacement
argument is `<null>`, unlike CSX concatenate's empty null conversion. Qualified
argument casts and compound formatting are reused; unqualified real/object text and
oversized input/output or index domains remain explicit unsupported (1 MiB
UTF-8 input/output; absolute index bounded to that same numeric value).
Source MakeUpper/MakeLower use simple one-codepoint mapping, not full Unicode
locale/context expansion. Pinned Rust 1.101 mapping with 27 upper/one lower
corrections was independently exhaustively verified against actual Godot 4.8
for all 1,112,063 nonzero valid Unicode scalars; 3,029 nonidentity mapping
records SHA-256 `ca836843c4e023df4cb2b55720703f69303270c5331953cd3a1b4bcc30ab1c1a`.
Case conversion writes through the raw resolved scalar reference when present,
without store's declaration-latch changes, and reports source ordinal write
failure before pushing a result. String.Call uses exact/folded function lookup
and transfers **resolved** actual values, unlike ordinary script reference
arguments. Unknown ordinary string methods retain source zero default.
Pure String.IsMatchUsage implements the exact tracked `csx_usage_matcher.gd`
supported grammar, not arbitrary native regex or guessed ECSString extensions:
anchored prefix matching, escaped single codepoints, quoted literal spans
with escapes, source unclosed-quote fallback, greedy ASCII digit captures
`(<0-9>*)`, and lazy `%s` dot-star (only LF excluded under the actual
Godot profile). Ordered backtracking retains the source first matching capture
path, including empty/zero-padded strings; success clears and repopulates the
same live capture Array, while failure returns `!` without mutation. Trailing
unpaired escape is the source ordinary nonmatch. Bound usage to 4096 UTF-8
bytes, 256 tokens, input to 65,536 codepoints and 100,000 ordered match work
units; out-of-domain cases stop explicitly rather than inventing source PCRE
match-limit behavior. Generated differential pins the actual matcher script
hash in addition to the existing legacy VM/index/image scripts.

Pure Integer member methods execute the source ShiftLeft/ShiftRight signed
dword conversion and five-bit mask (distinct from opcode shifts), require
exactly one argument, and mutate the raw scalar reference when present.
TestBit/SetBit/ResetBit use the source 64-bit range, returning zero for invalid
TestBit and ordinary exact errors for mutation outside the range. RotateLeft/
RotateRight preserve the authored signed 64-bit expression without imposing
an invented 32-bit rotate result mask. Integer Abs wraps MIN; Format is
exact decimal text. Integer Char narrows to a codepoint-sized uint32 and
returns U+FFFD for zero/invalid scalars as Godot does. Method reference writes
preserve scalar declaration latch and source ordinal error ordering.
Pure Real member methods execute Abs/Sqrt/Sin/Cos/Tan/ASin/ACos/ATan, Round/Floor,
Log/Power/Pi with source clamps and defaults. The canonical existing CI
Godot 4.7 core oracle's `absf` clears the sign of negative quiet/signaling NaN
while preserving their payload and signaling bits. Godot 4.8 instead
preserves the negative NaN sign; this is an explicit source-version
difference, not an alternate native mode.
Sqrt/Log apply source nonpositive/NaN guards, ASin/ACos clamp to [-1,1].
Round/Floor are admitted only within finite signed i64 conversion domain;
nonfinite/out-of-range conversion remains explicit unsupported. Power uses
the existing bounded CSX numeric coercion. The official Godot 4.7/Rust 1.101
Linux generated raw floating bits match, including nonfinite/NaN/negative
zero; cross-platform libm last-bit equivalence is not claimed. Ordinary
unknown numeric methods retain source zero (integer vs real type distinct).

Pure global fallback dispatch covers the actual host-independent source
branches `IsHitRect` and `InitRandom` only after authored global/class function
lookup. IsHitRect reads the four named fields of a pure instance, casts them
and x/y with the source direct float(Variant) conversion domain, and compares
half-open bounds (left/top inclusive, right/bottom exclusive). Missing/null
receiver and fewer than three arguments yield zero; y is not converted when
x misses. Invalid direct casts are unqualified rather than silently applying
CSX _to_float null/compound defaults. The tracked source InitRandom is an
explicit integer-zero no-op, not a native RNG implementation. Host time,
sprite hit, media, wait, save/file, confirmation, debug and logging services
remain explicitly unqualified. Actual generated differential pins the tracked
`csx_host.gd` source, not just the script VM.
The pure null receiver fallback now supports GetLength/IsEmpty/Find/Char/Clear
and empty-string Middle/Left/Right/Replace/MakeUpper/MakeLower/Trim, preserving
source result types and no raw reference write. Null-host-specific dummy
resource/media/window cases are not synthesized. Other ordinary unknown null
methods are source errors, not fake zero results.

Direct element key type codes 1..3 without payload use the actual source
null key. Pure null owners yield a live null-container reference (read null,
write ordinary failure). Null instance key maps to named `<null>`; local,
global and data nonpayload load variants use that same named sentinel, while
mode2 type1 retains its current-this meaning. Scalar raw array key conversion
is qualified only for deterministic integer/finite-real/decimal-string casts;
invalid null/compound/string conversions remain explicit refusals. Real instance
key text, source operand variants with unused immediate payload, compound keys
and raw reference chains are not guessed. The differential preserves raw array
key type receipts and raw real hash key bits.

The native VM supports explicit caller-owned redraw requests for exactly the
ordinary global mode3/5 source names UpdateWindow and Window::UpdateWindow.
Authored exact/Unicode fallback functions and implicit exact current-this
members retain precedence; arguments are consumed/resolved first and the
source ignores their values. An attached WindowUpdates capability increments
its signed revision, calling the typed RedrawRequest sink once for each
increment; after retirement both names still return integer zero but neither
increment nor call the sink. Plain pure construction has no capability and
refuses the host call. The capability can be installed at fresh load, before
storage constructors, and persists across prologues, ordinary entry replacement
and synchronous calls. This is redraw ingress only, not a render completion,
full host shutdown, window creation, drawing or physical GPU evidence.
The separate --window-updates oracle runs actual legacy VM host methods and
shutdown_runtime in generated fixtures and compares each revision/VM state;
the native callback count and ordering are asserted independently.

A separate native retained-scene capability hosts real CSX Window and
Sprite/SuperSprite/MessageSprite/MovieSprite handles (the latter three are
source aliases of Sprite). Fresh hosted load admits these source classes in
storage and ordinary new/load; ordinary host-free admission still refuses them.
Source Window.AddSprite roots and parent/root backlinks are weak, sprite
children are strong, and the ownership registry is weak. Reparent, remove,
detach-all, z/attachment order, self/ancestral no-op, visibility and clamped
transparency preserve the qualified ordinary no-form/no-input graph semantics.
Window.UpdateWindow/Refresh advance a separate per-window revision and call
the caller's typed WindowRedrawRequest sink; global redraw remains distinct.
Host object identity is retained through by-reference formal binding, stores
and returns. Direct and nested foreign hosted argument handles are refused
by both public named-entry and synchronous-call preflight, including attempts
to pass them into a host-free VM. Traversal is shared across the entire argument
list, bounded to 1,048,576 inspected entries, without cloning heap strings.
A refused preflight does not retire or execute the caller continuation. Bounded
graph depth and live handle counts refuse
a larger domain explicitly. No fake command queue, form/item IDs, focus,
activation, decoded bitmap, input, general renderer, media or WndSpriteCmd is implemented.
The separate --host-scene oracle executes actual legacy host methods, compares
ordered weak/live graph snapshots and VM state; its integer-only host identity
receipts do not accidentally keep weak-root objects alive. No claim of a
rendered frame or complete host retirement is made. WindowUpdates.shutdown
only retires redraw ingress, not the retained scene's whole lifecycle.

Native blank geometry is admitted for source CreateSprite, SetBackColor,
MovePosition/SetPos/SetPosition, CreateDisplay and ChangeDisplaySize commands.
CreateSprite's source 1px minimum, actual source Image.MAX_WIDTH/MAX_HEIGHT
(16,777,216 in the 4.8 probe), ordinary oversized failure and prior-owner
preservation are distinct from an explicit 16,384 edge / 8,388,608 pixel
native symbolic blank limit. The blank bitmap is transparent by definition:
no repeated CPU image or frame allocation is necessary. SetBackColor sets
the authored override bit, masks packed RGB to 24 bits and independently
controls enablement. Position is admitted as Vector2i-range integers.
A logical Window may have an empty authored extent (CreateDisplay succeeds);
ChangeDisplaySize rejects nonpositive dimensions. No physical surface is
created by either method in this slice.

The source-specific BlankWindowProjection is generated only for the current
live WindowRedrawRequest revision. It preserves descending z / reverse
insertion tie order, parent fill then children, inherited integer translation,
global surface clipping (not parent clipping), hidden subtree suppression and
source compositor node/depth/layer/surface limits. Opaque, hidden and qualified partial-opacity sprites are admitted. Effective
source opacity is multiplied through the ancestor tree in f64, then
narrowed to the exact source Color.a f32 bits. The measured domain is exact
dyadic values on the 1/65,536 grid (single/two-level ordinary transparency,
or deeper products exactly on that grid). Other deeper/subnormal products
and unrelated feature domains remain explicit projection refusals. It emits clipped authored solid regions,
not CPU pixels, not a forced common engine IR and not a presentation receipt.
The native bitmap command FillRect is separate from the authored backdrop:
after a successful CreateSprite, FillRect overwrites only the clipped source
rectangle (or the full image for a null/nonpositive-area Rect), while a
successful replacement CreateSprite resets all cells. Opaque (trans <= 0),
partial (1..255) and transparent-clear (trans == 256) writes are represented
by a bounded disjoint constant-color cell set, not CPU pixels. The source
Image.fill_rect stores alpha as round((256-trans)*255/256); inherited opacity
multiplies the stored byte-as-f32/255 in f64 before narrowing, not the original
unquantized dyadic alpha. An absent bitmap is the source no-op. Values >256
and raw hidden RGB reads are not admitted, nor are large partial-opacity
bitmap projections that can select the source native codec blend path. Runtime-object Rect fields
must be in the exact Vector2i domain; at most 32 disjoint cells per bitmap
and 32,768 projected cells are admitted. Explicit refusal leaves previous
bitmap ownership and cell contents intact. This does not implement
external image decoding or arbitrary image-texture sampling.
Transparent blank layers still consume source layer-work budget. The
--host-geometry oracle executes actual legacy Window.readback_bitmap, pins
source geometry/bitmap/compositor scripts, and compares every complete RGBA8
pixel against a test-only projection raster. Production code never uses that
CPU test raster.

Eight neutral generated CSX fixtures and expected RGBA8 bytes are checked
against the actual legacy oracle. The separate native runtime test
entis_blank_gpu consumes those same fixtures, runs the actual native VM and
HostScene callbacks, encodes authored rectangles into the existing owner-local
TargetGate/device/queue, submits and reads back actual wgpu pixels. It is
explicitly invoked on a configured GPU backend with
`cargo test --locked --test entis_blank_gpu -- --ignored --nocapture`
from native/runtime2, and fails if an adapter is unavailable. Untargeted
GPU-less test runs do not select it. For partial opacity, the test GPU consumer uses one compute pass per clipped
authored region to retain byte-quantized GPU-only destination state between
layers, then GPU copies to the owner texture. It does not assume ordinary
premultiplied blending or upload a CPU image. The actual source Color.blend
probe `python3 -B tests/container_oracle/run_opacity_probe.py` checks 98,304
generated byte cases, including 20 differences from exact rational rounding
and known FMA/reciprocal-sensitive ties. It also checks all 257 stored
alpha bytes and 98,304 generated bitmap source-over cases against the source
Image.blend_rect/Color.blend paths, including zero-alpha preservation.
The separate GPU arithmetic test selects both generated families and
the source-anchored scene test selects all eight fixtures. The preceding
opaque-cell increment passed software GL on 98,304 cases and seven
redraws/submissions/406 full RGBA pixels. Backend compilers may reassociate
floating operations: another backend must pass the exact arithmetic and
source-anchored scene witnesses, not infer parity from this GL result.
No Vulkan or physical window/presentation proof is implied.

Other member/host methods, unqualified array/hash/object keys, cyclic graphs, host classes and
unqualified deep/real compound formatting remain outside this slice. Unsupported cases
stop the qualified machine explicitly. No prologue or nonconstructor function is
implicitly executed. Source ordinary stack errors retain consumed operands/IP/count as
observed; no claim is made for resuming unsupported domains.

```sh
cargo +1.101.0 test --locked --offline --all-targets
python3 -B tests/container_oracle/run.py --runtime-storage
python3 -B tests/container_oracle/run.py --startup
python3 -B tests/container_oracle/run.py --execution
```

Twenty-five native execution integration groups cover arithmetic, unary/compare, branch
paths, storage refs, scalar store/update/coercion, frame/argument/reference
ownership, local declaration-latch behavior, direct/byref/dropped-frame writes,
live array/hash aliases, nested ownership/typed keys/index growth/capacity
and cycle refusals, shallow array-add overflow, numeric/boolean/branch semantics,
structural equality, bounded exact compound text formatting, script
exception ownership/unwind/ordinary error and scope limits, pure object
identity/field placeholders and named/indexed capacity distinctions, member
owner inheritance/dispatch/ordinary error and checked field limits,
explicit refusals and source error/stack/dictionary/block limits. The
existing temporary tracked-source-only oracle directly invokes unchanged
legacy `CsxVM.step` and compares each typed stack item/read reference, IP,
instruction count, status, error, return, both ordered name dictionaries,
frame IDs/ordered local indices/maps/block depths/declaration latches,
exception handler ownership/pending catch/current-this owner, pending
arguments and return IP plus recursive array/hash/object-owner identities and typed snapshots
from 5,683 generated full CSX programs (23,353 actual step receipts). Local
Godot 4.8/Rust 1.101.0 proof: 5,593 halted, eighty-nine source errors, one
deliberately bounded loop, all exact.
The corpus excludes unqualified host/compound/platform coercion domains.
No game resources, legacy runtime glue or original parity claim.

### Version-explicit generated source comparison

The native core arithmetic is pinned to the existing official Godot 4.7
(5b4e0cb0f) test-only baseline; the qualified pixel math is pinned to
official Godot 4.8 (6b1d9928d), the source baseline used to qualify
byte-rounded native GPU rendering. This is not a runtime compatibility
switch. Source `absf(val)` in 4.7 clears the sign of negative quiet and
signaling NaNs; 4.8 preserves that sign, so the full 11,204-case execution
differential is exact against 4.7 and the actual 4.8 observation has exactly
two pinned raw receipt discrepancies (cases 8401/8445).

Conversely, 4.7 RGBA8 storage and Color/image blend quantization truncates
where 4.8 rounds. The same 118 generated source geometry programs match
4.8 exactly; the 4.7 observation pins all full old/new typed receipts, the
58 exact mismatching case identities and verifies that only RGBA bytes
differ. The direct byte-observations compare 98,304 OP rows (91,917
differences), 257 stored-alpha rows (128 differences), and 98,304 bitmap
rows (94,593 differences) between the exact official versions; every
source row digest is pinned. Any new discrepancy or changed receipt fails.
Neither version-specific generated observation is commercial-game or
physical GPU parity. The formal gate retains actual 4.7 source execution,
actual 4.8 source geometry/byte math, both cross-version observations, and
explicit Vulkan/GL generated GPU witnesses in the same foundation runner.
