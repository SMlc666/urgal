# Hy native audio transport and composed-frame boundaries

Scope: static executable logic independently checked against the original
SR.exe SHA-256 `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
No music, sound, script or other original asset was opened. The source below is a passive primitive joined to the existing optional
owned action window. The existing owner-only private-Release expanded
workflow opts into this scope; the default is unchanged. Stock-original
acceptance is still unverified; this is not an equality verdict.

## Requests versus playback

The sole ordinary `TGameForm+4D4h` manager is typed `TDSound` (VMT
`5C33A4`, size `60h`). Its common buffer constructor `4B0C84` stores the
checked manager in the buffer's `+38h` field at `4B0CD2`. Four concrete
buffer classes share two transport implementations:

| VMT (instance bytes) | Play (+3Ch) | Stop (+40h) |
|---|---|---|
| `TDSoundBuffer 5C3618` (`70h`), `TDSoundBuffer3D 5C36BC` (`78h`) | `4B1D6C` | `4B1DF8` |
| `TDSoundStream 5C34D0` (`250h`), `TDSoundStream3D 5C3574` (`258h`) | `4B2D24` | `4B2E80` |

All four verified wrappers use their actual DirectSound buffer at
`+3Ch`. The Play COM vtable slot `+30h` is called at `4B1D99`, `4B1DE7`,
`4B2E21`; Stop slot `+48h` at `4B1E1A`, `4B1E3A`, `4B2EF0`. Signed
HRESULT failure is tested immediately; the pinned wrappers' AL=1
ordinary return follows accepted COM playback/stop, not merely a named
request, a decoded stream, a focus tag, or a logical game value. The
stream Play routine always uses the looping device ring even when its
logical loop byte at `+228h` is false. Do not derive authored looping
from the DirectSound flag. Internal Stop calls at `4B1DB5` and `4B2D4C`
are restart assembly inside the same receiver's Play and are not a
second independent semantic stop.

Independent role ownership, not a list of specific menu callbacks:
`TGameForm+41Ch` owns the dedicated system UI SE, `+3A4h/+3A8h` the
current/outgoing BGM pair (`+3BCh` current index), `+3C8h` voice,
`+3D8h` numbered SE, `+3E8h` environment, and `+400h/+404h/+408h`
weather buffers. `+3A0h` is a separate special control buffer used
while releasing these channels and is not a UI cue or BGM start.
Multiple/absent role bindings are incomplete, not a known source.
The form, actual manager, class, receiver and COM identity are all
checked at entry and ordinary return.

The generic system-SE request `419280` has 63 direct callers in the
pinned executable, across multiple native GUI types. It may return
success without a sound manager and publishes a name even after failed
Play. Only the `41932F` (reuse) / `4193C6` (new) actual Play returns
inside its own request bracket establish source. The request's Delphi
AnsiString is read **only as bounded symbolic system-SE metadata** and
normalized to a `sysse…` identifier, never as a path or audio content.
The actual title enter literal normalizes to `sysserain02`; the generated
fixture uses an unrelated synthetic identifier. Unrecognized metadata
is `unverified`, not a presumed different sound. This is compatible with
`hy.audio.started`'s `ui_se` channel/source, with independently aligned
before/after action phase supplied by the existing action window.

BGM request `417670` can also succeed without playback, including an
unchanged logical request. Its one common loader `4173B4` receives form
EAX, slot index EDX and numeric track ECX; `417491` publishes the actual
wrapper before the `4174DC` virtual Play whose return is `4174DF`. Only
that exact nested Play success binds `trackNN` to the typed current or
outgoing slot. The higher request commits logical track at `4177CB`.
No named BGM file, music bytes or playback samples are read. Other known
channels retain role observations but the source identity stays
unverified, pending actual counterpart evidence. The primitive does
not falsely map game/rhythm-specific or unowned buffers to a role.

## Fresh BGM slot observation without causing playback

Stock `4B1438` queries DirectSound GetStatus (`COM+24h`, call `4B144B`).
Only the successful HRESULT at `4B144E` and actual output DWORD on its
own stack before the wrapper collapses it are useful: bit 1 is playing
and bit 2 is buffer lost. AL=0 alone conflates query failure, stopped,
and absent/invalid buffer. Never call GetStatus or another game method
from instrumentation. An accepted native Play is not proof that a
one-shot buffer is still playing at a later snapshot.

The passive primitive can record only naturally executed successful
status queries, scoped to the same BGM slot/receiver/manager/COM object.
Its internal increasing revision allows the existing owned action window
to require a fresh query after an independently established boundary.
`bgmSlot(phase, thread, afterRevision)` gives `{phase, source}` only for
a genuinely fresh playing status joined to the committed logical track,
a genuinely fresh stopped status, or a verified null current slot with
zero logical track. `none` describes the **current slot**, not speaker
silence or a faded outgoing slot. Missing/failed/lost/ambiguous status,
source/scope replacement or stale revision returns null (not_run).
A window cannot invent a status by invoking GetStatus or use a stale
Play receipt as one. Stop or a new Play invalidates the old slot witness.

The optional raw-control `--control-bgm-current` domain uses only this
current-slot playing bit, not track identity. It requires the same actual
front menu's typed owner, thread, root membership and selection before the
ordinary action arm. The most recent actual closed menu snapshot establishes
a private bounded revision/identity. It can be parked before the host asks
for the action: a naturally returned HRESULT/status during that exact
same closed view (including its revalidated action arm) may qualify the
current slot/manager/COM association. A refresh establishes a new private
boundary even if the public observed generation is unchanged. A query
that entered before a refresh cannot close through the new boundary;
a discarded view cannot contribute a new status. A query rejected for
the same receiver supersedes any earlier retained status, as does Play or
Stop. If a new original query never occurs, the slot is unknown, except
for a verified unallocated current slot with zero track. The independent
START and role domains remain unaffected by unavailable status hooks.

The ordinary port independently samples its owned `AudioStreamPlayer`
current slot before the actual viewport gesture, not the outgoing fade
player. No pending publishable decode, ownership change, detached/paused
player or inconsistent active playback can supply an observed stopped or
playing value. The common fresh action/successor seal retains only this
boolean; non-menu prior states are explicitly not applicable. The wire
uses one untimed `hy.audio.bgm_current` value and independent
`hy.audio.bgm_current_coverage`: `playing`/`stopped`/`not_applicable`, or
unverified coverage with no value. This is not whole-game audio, source
identity, waveform, mixer output, or audible playback parity, and is not
enabled in historical START-only profiles. Only the existing owner-expanded
private-Release raw-control invocation enables this extra slot witness;
there is no new workflow input or runtime route. Generated ordinary launcher
controls detect a missing retained synthetic loop even with the same START
cues, while unknown BGM cannot mask an independent known missing cue.

The module emits bounded, symbolic transport rows to the caller's
existing code-owned sink (`play`, `stop`, or `unverified`). No raw target
addresses, strings, paths, PCM, file contents or stream identifiers are
returned. A transport event establishes the accepted playback API, not
nonzero mixed PCM, timed audible output, device calibration or physical
speaker delivery. An unverified source or failed operation leaves the audio domain unknown
only when the independent native action ownership and settlement have
closed. Unqualified owner/action scope remains incomplete. Neither an
unknown domain nor missing peer observation becomes parity.
An independently accepted native `play` can become the port-compatible
`hy.audio.started` only within the existing ordinary-input/semantic
receipt/settlement bracket, with verified channel/source and aligned
before/after phase. Do not concatenate pre-existing or later events.
An independently selected role domain (`--control-audio-roles`, requiring
`--control-identities-audio`) projects only successful common Play returns
from the uniquely owned `+3C8h` voice and `+3D8h` numbered-SE slots into
ordered channel/phase rows. These are observed ordinary playback API
submissions, not proof of a particular voice, effect, audible waveform,
or output timing. The port observes its ordinary in-tree
`AudioStreamPlayer.play` submission and current playing stream, using a
role-only signal; it exports no voice/SE ID, text, pathname, or PCM.

The existing action closure authorizes independent role and symbolic
UI/BGM coverage markers. A failed or ambiguous role binding, wrong
owner/manager, refused Play, or unclosed media call cannot become
observed silence. A nonnull role slot must still be an independently
typed wrapper belonging to the same manager at both boundaries; a null
slot isn't an unsupported wrapper. A binding torn across two domains
invalidates both, while same-domain tears invalidate only that domain.
The port also checks the same manager and exact two owned in-tree
players at arm, submission and close; owner detachment/replacement
cannot be mistaken for empty coverage. Unknown symbolic sources don't erase separately
qualified role success (nor vice versa). The role-source identity
coverage is explicitly unverified whenever a role starts, even when
both role sequences match; it is observed empty only for an independently
closed empty role window. This allows real missing/extra role submissions
to differ without claiming source or audible parity. No extra hook or
engine-wide observer is installed; the opt-in is not enabled in the
existing workflow until separately verified on real story progression.

The new typed Stop evidence needs a corresponding port observation before
comparison. The standalone source does not buffer or install itself and
never starts a stock process; generated tests exercise the production
callbacks against synthetic heap/register/results only.

## Final CPU composition: ordinary dirty, full repaint, delegated render

The maintained `hy_sr_canvas.js` dirty-render witness already validates
normal worker `4168EF → 419EAC`, live scratch (`form+31Ch`), real driver
`form+4D0h`, target (`TDDraw+5Ch` equal to `+58h`), complete dirty-copy
batch `41AB0B → 4CD314`, live target lock and `41AB53 → 4ABDA8`, and
same-target `41AC9F → 4AEA48`. It samples only its proven rhythm ROI.
The actual executable has additional common presentation paths:

- Full repaint `419880` is called by 11 code sites; where the separate
  scratch is present, it copies the full 640x480 at `419DA7 → 4CD314`.
  The helper locks its source at `4CD42F`, destination in the nested
  converter `4C9EDC` at `4CA0E2`, completes the row copy before the
  destination unlock `4CA216` (`4ABDA8`, return `4CA219`), then returns
  to the full repaint and calls the full handoff `419DD0 → 4AE91C`.
  A generalized sample can reuse the existing live lock/stride/format
  validation, but must bracket this exact full copy and verified result,
  then the same owning full handoff. Locking source or reading the
  previously unlocked target's stale pointer is not a final sample.
- The separate delegated renderer `41B480` calls a registered callback
  pair `form+498h/+49Ch` at `41B557` with the actual `TDDraw+5Ch`
  target, then `41B581 → 4AE91C`. Callback registration at `4197A0`
  writes both fields. It is not a dirty-copy batch; a frame or animation
  may not be inferred from that handoff without its particular final
  write/lock bracket. The same is true of direct drawing without scratch.
- Both `4AEA48` and `4AE91C` use the actual `TDDraw+58h` input in the
  verified windowed software branch, before DirectDraw copies/flips.
  The additional `4AC84A → 4AE91C` call remains unclassified for this
  witness. This is a shared CPU handoff boundary, not WGC, an OS screenshot,
  rendered GPU presentation, or a physical scanout.

The existing pointer-role/lock/pitch checks should be reused rather than
another rendering framework. Whole-frame comparison to port
`hy.frame.cpu` requires actual matched pixel format and layer: the native
scratch/handoff includes its custom mouse cursor, whereas the port may
use a platform cursor and RGBA8; RGB565/555 and BGR/BGRx native formats
are not equivalent raw-byte digests. Do not label a whole-frame digest
comparable until a same-layer cursor treatment and exact format
normalization are separately established; unproven paths remain not_run.
Likewise, a changed handoff digest is motion only, not proof of a
particular effect. Passive animation checks should use an independently
closed semantic state on both owned processes and a bounded window of
actual compositor submissions, with stable cursor/layer and separately
observed transition ownership; no hand-written scene route or forced
repaint. This source candidate deliberately does not change the existing
rhythm capture or assert new frame coverage before that proof.

## Optional original-led action integration

`hy_title_explore.py --control-identities-audio` is an explicit independent
evidence scope on the *same* `compare.explore` and retained mixed Hy catalog.
Default raw `--control-identities`, legacy `--control-catalog`, full port-only media, and old sealed-reader/natural measurement modes are unchanged.
The loader passes the boolean explicitly across Frida's trailing-data
RPC convention. No new workflow or input route is introduced here.

The action boundary is the current generation's ordinary watched native
control (before pointer motion) through the validated TMethod click,
captured track down or manual AVG release plus dispatcher consumption,
and the independently closed successor generation. `hySrControlCatalog` opens the bounded
source before gesture, changes phase at the real native callback entry,
at the real captured track down for a drag, and seals only after the
common successor closes. It returns a single-use typed packet tied to
both generations. Source request/Play operations already in flight at the
watch, closed native arm or successor boundary, unknown source,
overflow or failed Play yield a bounded audio-coverage marker only when
the independent actual action and fresh successor are proved. An
unqualified owner, consume or successor invalidates the whole packet and
preserves cleanup. No stale continuation after an incomplete packet. The fixed
scope uses at most 96 START rows and a 60-second window. This is scoped
playback-submission evidence, not timing or physical-host attribution.

The port starts from the current raw DFM identity or the independently
observed semantic manual WAIT, with the same actual viewport action
receiver and closed CPU successor. System buttons use the same
`system_field_release_received` owner, track gestures the actual captured
down receiver; title/selector/Album use the ordinary release receipt and
WAIT uses the actual consumed epoch. No
fixed semantic action table or coordinate route is added. It projects only `hy.audio.started` for the
common `ui_se/sysse*` and `bgm/trackNN` families, in independent before/after
consume order. No PCM or music data is read by the observation layer. It uses the existing real
successful playback-submission signal. Both sides send the same untimed row schema with zero timestamps (no
declared timing tolerance), followed by exactly one `hy.audio.coverage`
marker whose status is `observed` or `unverified`. The port's rhythm
`song_srNN` is an unverified family for this START scope, never a verified
empty result. A verified empty sequence is permitted only in a completed
action window. Unknown coverage carries no STARTs, is not a pass, and
does not hide independently known setting differences. Incomplete,
mismatched or malformed action receipts fail closed. Neither side invents a BGM slot, audio
STOP, frame digest, text, transition or audible output. Those domains are
not compared in this profile even when their independent observations
are available. Same-layer rendering normalization remains prerequisite
for the CPU digest. Generated tests exercise the actual native callback implementations
with typed heap/call fixtures and real Godot raw-identity action windows:
matching cue, the missing/extra activation cue, unverified native packet,
raw Config and semantic WAIT consumption, actual numeric BGM START on a
second WAIT with a generated non-musical tone present or absent, unsupported song-family coverage, and owner/save cleanup. The additional
combined invocation `--control-identities-audio --control-drags` uses one
ordinary gesture and one successor to project independent Config values
and audio START evidence. Generated actual Godot tests catch a known
Config value difference despite unknown audio and a known missing audio
START despite unknown Config values. No independence is inferred from an
unclosed owner/gesture. A corresponding stock original action remains
unverified until the existing actual owner/main run proves it.

The complete START domain opts into the existing comparator's independent
ordered symbolic sequence contract: both coverage markers must attest
observed fully known rows before a repeated identity sequence can prove
a discrepancy. No relative clock/occurrence alignment is inferred.
The action START packet closes exactly at the actual successor; a later
idle playback cannot be added to that action's already closed receipt.
A retained empty Perform can continue pumping while its closed audio packet
is collected. Only the same independently closed generation with the exact
passive entry owner can yield the already sealed observed/unverified packet;
new refreshes, failed or foreign visits, incomplete receipts and ordinary
input scopes cannot. This read does not use or certify the in-flight paint.
The optional source is enabled only after every exact hook attaches and
flushes. Strict START installs only the two verified request and two Play
hooks; a separate Stop/Status anchor is not an admission requirement.
A failed optional attach leaves the ordinary control lease and Config
readbacks usable, with audio explicitly unverified. The same actual typed
TDSound manager must remain bound at the closed arm and fresh successor,
and each intervening qualified request/Play must agree with that manager.
A missing, replaced or unverified manager cannot certify silence or even
an observed empty START window. This is symbolic submission, not PCM.
