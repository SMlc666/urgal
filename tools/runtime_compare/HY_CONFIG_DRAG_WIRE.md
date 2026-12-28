# Hy Config track input: native gesture contract

Static review of only the pinned SR.exe (2,248,704 bytes, SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`).
Addresses are VAs for this exact PE32. The only resource interpreted
was the TCONFIGMENU DFM's published component names/classes and method
references; no game media, scripts or original process execution. These
facts establish an implementation target, not original gesture parity.

## Discover a component, not a named action

The existing [owned UI pump](HY_UI_PUMP_WIRE.md) already validates
Hypatia, the current typed front form, live field/receiver identity,
published methods, actual parent membership, and clipped current hit
route. TConfigMenu VMT `58BB64` is size `168h`, front root `+50h`; the
THyRGBPanel VMT `5C9D20` has instance size `148h`. The existing ordinary
button catalog only admits THyRGBBtn and its Click TMethod. A track is
not that class and cannot borrow its proof.

The exact compiled TCONFIGMENU DFM contains nine THyRGBPanel controls,
each parent ConfigPanel, with a paired published OnMouseDown /
OnMouseMove declaration and **no OnMouseUp declaration**. All nine
published RTTI field types match THyRGBPanel. The following is static
evidence, not an action-name registry:

| Field | Receiver field offset | MouseDown | MouseMove | Shared setter | Raw storage | Readback Tag write | Range |
|---|---:|---:|---:|---:|---|---:|---:|
| BGMVSlider | 60 | 44776C | 44778C | 446E1C | Hypatia+4A8 | 446DFE | 0..100 |
| VoiceVSlider | 70 | 447808 | 447828 | 446E70 | Hypatia+4B0 | 446E52 | 0..100 |
| SEVSlider | 80 | 4478A4 | 4478C4 | 446ECC | Hypatia+4B8 | 446EA9 | 0..100 |
| RearVSlider | 90 | 447940 | 447960 | 446F28 | Hypatia+4C8 | 446F05 | 0..100 |
| SpeedSlider | B8 | 447AB8 | 447ADC | 44701C | 5FD10C | 44700E (inverse) | 0..100 |
| MesBoxSlider | C8 | 447C10 | 447C30 | 44707C | 5FD104 | 447041 | 0..100 |
| ASkipSlider | D8 | 447CD0 | 447CF0 | 4470C4 | 5FD110 | 4470A1 | 0..5000 ms |
| MainVSlider | FC | 447E28 | 447E48 | 4471A4 | 5FD118 | 447181 | 0..100 |
| KeyVSlider | 10C | 447EC4 | 447EE4 | 4471EC | 5FD11C | 4471C9 | 0..100 |

The first four setters use the same bound Hypatia global `5DC740`;
their actual stored integers are written at `4172F1`, `417B0A`,
`4180E5`, and `4191B5`. Their getter returns are `41739C`,
`417B90`, `418190`, and `419278`. Other setters write the listed
32-bit global directly and then refresh: the Speed/MesBox/ASkip/Main/Key
getters are `447028`, `447088`, `4470D0`, `4471B0`, `4471F8`.
Each proven callback pair reads local x, calls a common projection,
and feeds the same setter; the MouseMove path additionally checks the
held-key bit `08h`. The setter's refresh then reads actual stored
state and writes that specific field's Sender.Tag (+0Ch), invalidating
the panel with `4D63A4`. Speed writes `100 - stored` to Tag.
Do not infer a field's meaning from the callback name; require a typed
current field and the exact verified native pair, matching receiver and
storage/readback projection. The method binding can describe range,
orientation, and independent raw-value reader; the component catalog
still discovers identity dynamically as form.class/component field.

## Ordinary down, motion, and up

The common UI worker selects three actual pointer dispatches:

- MouseDown: `416D89 → 4D8408`. The ordinary leaf sets left-button
  pressed byte +51h when DL=0 (`4D87B4`), calls `4D7884` at
  `4D87C8` before the VMT+48h call at `4D87E0`. That capture routine
  climbs to the root and `4D789C` sets +54h at `4D78D6`, recursively
  stamping the same captured Sender pointer throughout the tree
  (`4D7B2D`). The Panel's VMT+48h is `4D4BF0`, returned directly
  to `4D87E3`. It calls OnMouseDown through Code/Data at +E0h/+E4h
  with EAX=receiver, EDX=Sender, CL=button, [ESP+4]=local y,
  [ESP+8]=local x, [ESP+0Ch]=shift. At the bridge entry EAX=Sender,
  DL=button, CL=shift, [ESP+4]=local y, [ESP+8]=local x.
- MouseMove: `416D68 → 4D82E4`. The +54h gate at `4D830C` selects
  held capture, with coordinate transforms `4D834E/4D835C` to that
  actual owner. The captured leaf calls VMT+44h at `4D8330`;
  Panel's slot is `4D4BC0`, direct return `4D8333`.
  Its OnMouseMove Code/Data pair is +D8h/+DCh. Bridge entry EAX=Sender,
  DL=shift, ECX=local x, [ESP+4]=local y; callback EAX=receiver,
  EDX=Sender, CL=shift, [ESP+4]=local y, [ESP+8]=local x. The
  idle-hover branch also calls the same slot at `4D83F5`, return
  `4D83F8`, **not** a held move receipt. All nine move wrappers
  independently require shift bit 08h before applying their values.
- MouseUp: `416DAA → 4D8800`. The held leaf restores +51h=0 at
  `4D8850` and clears the capture tree via `4D7884` at `4D8857`.
  It calls VMT+4Ch at `4D8899`, direct return `4D889C`.
  Panel's slot is `4D4C28`; Code/Data at +E8h/+ECh, corresponding
  argument layout to down. None of the nine DFM tracks binds an
  OnMouseUp method. The bridge invocation/return on the captured
  release route and independently cleared +54h/+51h are the terminal
  proof; do not manufacture a MouseUp method or substitute a Click.
  The ordinary click check at `4D88D0` is separate.

Retain the selected live binding and exact geometry across the
ordinary same-owner press, held motion and up. The pre-press idle hit
must identify that actual leaf. A captured move cannot use an idle
catalog walk (which correctly refuses nonzero capture), but the
verified typed binding/ancestry and capture Sender must still be
current. The held callback must join the same ordinary root `416D68 →
4D82E4` move: validate the selected root point, exact captured Sender and
prior stored value at root entry, leaf callback and actual root return.
An isolated leaf MouseMove cannot substitute; the actual value is read
back without interpreting the requested coordinate as acceptance. On
release, require the expected captured path return,
cleared capture/pressed state and a fresh closed owner pump. A pending
ordinary queue record at terminal close cannot alone erase a proven
release: this exception requires the same actual root Up at the exact
endpoint, the selected leaf bridge nested inside it, both genuine returns,
cleared capture/pressed state and unchanged stored value. An earlier or
unreturned root event, unrelated leaf, duplicate input or pending record
alone proves nothing. Down/Move still need a closed idle pump and the
next public successor independently needs a fresh idle view. The
existing bounded failure receipt identifies only its first finite native
drag gate (`drag_refusal`); no new hook, raw values, coordinates, addresses
or arbitrary provider text. The Move entry scope now preserves its
existing first-failure order but distinguishes the pinned idle-hover
caller, another caller, thread, watch, deadline, an earlier active or
returned code-owned Down/Move/Up bridge, Sender, and stack validity.
For the idle caller or an earlier selected Up bridge, the existing
same-root join distinguishes a still-active leaf, a returned leaf inside
the root Up, a genuinely consumed root with its nested leaf returned,
and an unqualified/duplicated root. The existing Sender comparison marks
an additional `other_sender` suffix for those terminal categories. No
new target read is required. These are refusal categories only; neither
an extra callback nor a prior code-owned proof becomes a new receipt.

The original expanded run #741 reported all nine slider failures as
`pump_unclosed/consumed/flat/consumed/not_applicable` with the aggregate
`move_entry_scope`. The owned input driver only reads that detailed
receipt after its genuine closed pressed and moved gates and successful
release submission. The root Up in the receipt was consumed. Thus the
first held Move had already closed; the missing evidence is an auxiliary
Move callback in the terminal phase. A generated exact Up with a later
idle-hover or held-bridge entry reproduces the same old aggregate,
whether it occurs inside the root Up or after its return. This does not
identify the stock caller by itself. The following real expanded run
#753 (exact `44eda14f563f4faad30f218e81b10d16f7ce713e`) did: each of
the nine actual failures was `move_entry_hover_after_leaf_up` with no
other-Sender suffix. The selected idle bridge ran after the selected
leaf Up had returned while the same independently observed ordinary
root Up was still entered.

That exact supplemental callback is not another drag. The optional
three-byte idle virtual call at `4D83F5` must be a direct
`call [reg+44h]` returning at `4D83F8`; its actual pinned Panel slot
is the existing `4D4BC0` hook. The shape check does not guess a
particular base register and does not veto the older drag paths.
After a returned Up leaf, qualify exactly one same-Sender, same owned
root/thread/point and generation, idle-shift callback at the selected
endpoint. The typed live binding, fully cleared capture and pressed
byte, and independently stored value must remain the exact closed
Move/Up value at both callback entry and ordinary return. It may not
replace the existing Up proof, advance the gesture, or consume audio
a second time. The enclosing original root Up must then independently
return consumed, with that same returned leaf and completed supplemental
callback, even if no FIFO records remain. The subsequent successor
still needs its own fresh closed idle view. A callback before the
leaf returns, after the root returns, from a sibling, foreign owner,
different caller or held shift, unreturned/duplicated root or callback,
or a transient binding/capture/value change stays refused. All nine
generated root/leaf+idle traces reproduced the stock failure category
before the fix and close with actual independent readback afterwards;
a fresh stock rerun remains required.

All nine generated exact nested root/leaf releases reproduce the old pending-queue failure class; that class alone
does not establish the cause of any individual stock failure. No
callback/address invocation, code patching, arbitrary method calls,
or direct setting write is necessary.

## Compare what was stored

`44740C` returns floor(clamp(local_x - 4, 0, 108) * 100 / 108);
`447438` is the same projection with multiplier 5000. The native
projection's travel is the fixed 108 pixels of its 117-wide track and
9-pixel knob; do not assume arbitrary designer stubs use that travel.
`44754C` at `44756C` reads Tag and draws at floor(Tag * 108 / 100),
and `447614` at `447634` uses floor(Tag * 108 / 5000).
Speed's `447AC8/447AFE` stores inverse 100 - projection and its
`44700E` render Tag converts back. For each admitted native binding,
independently check that the post-callback readback Tag matches
the actual stored integer (or its verified inverse), not the
requested x-coordinate. Logical gain is not proof of emitted audio.

The port already routes ordinary THyRGBPanel tracks through
HyConfigBinding's paired OnMouseDown/OnMouseMove callback join,
component capture, `slider_set` command, actual configured value,
and normal CPU redraw. Its value projection is based on its
independently bound current track width (width-9). A generic paired
gesture can choose quarter-to-three-quarter of each validated local
knob travel, with x centered on the knob (native x=31 then 85) and
an interior y determined from the live clip; both sides use their
own live geometry. That is the implemented repeatable gesture, not an
observed native result. The post-down and post-held-move **actual** values,
range, orientation and release terminal form typed comparison
events in the existing shared explorer; different quantization or
application must remain a difference, unknown bindings/capture/values
incomplete. A partial catalog cannot imply other panels are sliders.

Generated port regressions in test_hy_config_drag.gd exercise all
nine real track ownership paths, endpoint values, off-row held
motion, release over another control, invalid/unpaired input,
relocated geometry and the actual painted knob. The optional
`--control-identities --control-drags` catalog uses this same product
path, not a special per-field setting mutation. A closed gesture
projects `hy.control.drag` with current identity, independently stored
before/down/held-motion values, maximum and inverse orientation.
The same opt-in profile also projects the **nine numeric Config track
values** at a closed Config entry and immediately before/after every
actual Config action, including ordinary arrow and Reset buttons.
These are the closed native storage/Tag readbacks and the independently
painted port's actual current config_state; no per-button action map,
requested coordinate, guessed default or peer value is involved.
Each eligible field's exact raw identity, value, maximum and inverse
orientation are compared at the corresponding before/after phase.
Missing, unbound or renamed identities remain explicitly unverified
through the existing aligned payload-coverage rule; other independently
observed differences still count. Leaving Config supplies before values
only; entering supplies after values only. The vector does not attest
other toggle settings, sound output, persistence, or animation.

Ordinary clicks and semantic manual WAIT outside Config keep their
existing events. Generated independent native-wire and actual Godot
sessions exercise all nine bindings, ordinary +/-/Reset, and explicit
differing readback even with unknown remaining fields, without running
the original executable. Actual stock drag/value parity remains
unverified; the ordinary default raw workflow stays unchanged. The
existing owner-only private-Release expanded lane opts into the combined
profile without adding a new workflow. If optional drag hooks cannot all
attach and flush, typed track storage may still be observed but those
tracks expose no executable gesture or fallback Click lease.

The same raw catalog can opt into START-only audio observation using
`--control-identities-audio --control-drags`. A single captured track down
or ordinary button release, native action receipt and fresh successor
are shared by the independent Config storage and audio START projections.
Only fully observed matching audio channels are compared; scoped
unverified audio alone does not erase a verified Config difference or
permit a pass. Conversely, unknown Config fields cannot erase a verified
missing/extra audio START. See [native audio evidence](HY_AUDIO_TRANSPORT_WIRE.md).
This is source and generated evidence, not stock validation.
