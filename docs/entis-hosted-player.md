# Entis player inside Urgal (Linux prototype)

The canonical runtime remains under `apps/entis/godot_port`. It is a separate
Godot project, hidden from the root editor by `apps/entis/.gdignore`. From the
monorepo root, prepare the hosted player before importing Urgal:

```sh
python3 tools/prepare_entis_player.py
python3 tools/prepare_entis_player.py --check
# Start with a clean root checkout; import before building the Urgal extension.
godot --headless --editor --path . --quit
bash native/build_linux.sh
godot --headless --path . --script res://tests/test_entis_hosted_player.gd
```

This builds **one ignored overlay** in `engines/entis_gls/generated/`: the
dependencies reachable from AdvPlayer, its shaders, font and notices, Android
icon, and a small hosted subclass. It does not copy the standalone adapter,
game files or test tree. The script remaps literal resource paths for the
overlay; all changes go in the original sources and require restaging and
reimporting. Generated files with local edits are not overwritten. Run with
the editor closed. The shared CP932 table stays at its normal root path.

Retained positioned MessageSprite runs use the same confirmed font profile
revision as the current glyph surface. Closing the actual Title font chooser
therefore reapplies the selected local face to old text immediately, without
changing authored contents or cursor positions. The retained group and each
label remember the revision, so a cancelled chooser or later unchanged append
does not retheme or reshape existing glyph layouts. The real-codec generated
Title regression uses the existing geometric two-face TTC fixture and actual
FontSettings selection, covered/uncovered glyphs, and label identity. This
verifies projected local glyph ownership and metrics, not handset scanout or
stock Windows font metrics.

An explicitly loaded Resource owns one private mutable base image, also
used by its frame zero; other frames and independently loaded Resources
do not share this mutable ownership. Sprite animation and restoration reuse
that Resource's existing texture only when displaying its exact base image.
An authored Sprite.FillRect or DrawImage into that same explicitly attached
base updates the Resource texture and its attached readers, while unrelated
sprites and animation frames retain their independent texture publication.
The generated real-codec test uses actual CSX pixel arrays, GetPixelRect /
SetPixelRect, default/explicit and rotated DrawImage, two attached readers,
and a real saved/restored shared Resource/Sprite graph. It checks logical
pixels, texture identities and newly created texture readback, not display
scanout or preservation of mutable resource bytes in save documents.

An authored Sprite.Release retires its old image source descriptor along with
the texture, attachment and animation state. Saving and restoring a released
sprite therefore cannot reload the former image, and a subsequent SetVisible
does not reconstruct it. SetVisible(0) alone retains the live source, and a
fresh LoadImage after Release can resolve a different mounted archive.
The generated real-codec fixture checks direct/attached, repeated and fresh
Release, actual File.SaveObject/LoadObject, hide/show, and later new source
load. It does not change Resource.Release or claim stock executable parity.

Sprite.SetAlphaImage may require a different base canvas (e.g. a wipe mask
with other dimensions). When the canvas actually changes, it uses the same
successful transparent-black bitmap creation and retires the superseded
decoded source and animation. An old animation cannot then overwrite the
newly painted transition canvas or reappear through a save/restore. Matching
dimensions, bypassed masks and missing masks retain the existing base/clock;
clearing a mask leaves its base alone. The real-codec fixture checks ordinary
CSX SetAlphaImage, FillRect, projected shader binding and saved mask canvas
with independent generated Gray8 resources, without claiming dynamic paint
serialization or stock executable parity.

A loaded mutable Resource used as an alpha image now publishes the texture
of its exact private frame-zero image, not a separate stale grayscale copy.
Leaf and group mask shaders only sample the red channel, as does CPU subtree
composition. An authored SetPixelRect or explicitly attached Sprite paint
therefore keeps both consumers on the same image/texture owner. A Resource
reload does not silently rebind a previously attached mask, while a fresh
SetAlphaImage does. Manually supplied images without proven loaded frame-zero
identity retain the old grayscale conversion fallback, including rejection
of an unrelated supplied texture. Generated ordinary CSX coverage checks
CPU DrawImage alpha values, leaf/group shader binding identity, independent
decoded readers and explicit reload/reattach/clear. It does not infer actual
display pixels or timing from the headless texture backend.

HostResource.LoadSound also commits its source name, stream and channel only
after a successful decode. A missing or corrupt requested sound leaves the
previous owned loop, paused playback state and persistable source intact.
The ordinary script can still adjust/stop/restart its own prior playback;
it cannot stop a different Resource that replaced the same-name lane.
Fresh rejection retains an unbound empty source, and successful later load
and playback preserve the prior native return conventions and channel logic.
The real-codec fixture uses only generated audio and actual CSX calls, including
SaveObject/LoadObject and live Dummy-player ownership.

Ordinary form backgrounds and nonbutton image items retain their existing
skin filename/archive/crop descriptor after successful CreateFormPage or
SetSpriteImage. The same mounted-resource resolver used for button skin
restoration reconstructs these visible bitmaps in a saved Sprite graph. A
failed SetSpriteImage leaves the old art intact; an actual other bitmap
source adoption or Release retires the former form art descriptor. Empty
descriptors are omitted from non-form saves. Strict saved-form restoration
rejects malformed, missing or conflicting recorded source descriptors
before committing the staged graph; a later valid restore still works.
The generated fixture covers page/background and cropped child replacements,
the existing button skin control (including an authored button image override
that does not acquire a separate ordinary source receipt), source retirement
and failed restore into a live target. This reconstructs authored bitmap art, not mutable paint bytes
or a previously held ResourceManager object.

Successfully loaded ordinary direct Sprite images and Resource images/sounds
retain an optional decoded `media_kind` (`eri` or `mio`) in the existing save
object schema. Its authored raw filename/name remains intact, including bare,
dotted and misleading suffixes. Restore uses this verified kind with the
existing typed mounted-resource loader; attachment remains the image owner's
explicit role, not an unrelated audio guess. Failed decoding retains the
previous source receipt; Release clears it, and direct movie or other image
source transitions do not retain a stale receipt. Legacy explicit-extension
saves still work without the optional field. Strict restore refuses malformed,
missing or conflicting typed sources before replacing a live target. The
ordinary generated fixture exercises actual CSX image, sound and attachment
loads, save/load, released bare names, prior live targets and later recovery.

For Linux media and native save support, build and verify the Entis codec first
using [the standalone instructions](../apps/entis/README.md). Then add
`--linux-codec` to **both** preparation commands before the clean root import.
This stages the checksum-verified Linux YzkCodec, not the UrgalEntisCodec
metadata probe. The latter alone cannot decode ERI/MIO/MEI. The asset-free
test does not require the native Entis codec.

Strict restore first validates and hydrates an isolated saved object graph.
If a nested sprite image or alpha resource is missing or malformed, hydration
stops before later typed fields or runtime registrations. The existing primary
and backup selection remains unchanged: a valid backup can recover the
saved state, otherwise the live destination is untouched. The real-codec
generated recovery test creates its own authored File.SaveObject documents,
varies only their generated media descriptor and verifies ordinary
File.LoadObject refusal, valid backup, and later successful restore without
Godot script exceptions.

After preparation, run `godot --path .` and use **Open game folder…** to
choose the desktop game directory. Canceling or picking an unrecognized folder
leaves the launcher available for another attempt. To launch directly:

```sh
godot --path . -- --game-dir=/absolute/path/to/your/game
```

Successful LoadImage and AttachImage replace the displayed bitmap and
invalidate the previous animation frame index, including when both files
reuse that numeric index. Existing loop timing is retained; the next tick
selects its frame in the current source, and inherited BeginAnimation
sequence indices are normalized to that source's sequence. A failed load
does not change the live animation. Generated colored ERI sessions save
in the same authored slice as a replacement, before another tick, and
verify that actual File.LoadObject restores exactly the visible frame.
These checks do not assert original-game timing semantics.

CreateSprite allocates and checks its new image and texture before
retiring the old loaded source, attachment and animation. A successful
procedural creation no longer permits an old animation to overwrite its
newly painted bitmap; failed creation keeps the existing source and current
animation intact. Positions, visibility and other unrelated sprite state are
retained. The generated real-codec test covers direct and attached sources,
active/stopped/released controls, actual later ticks, ordinary saved source
metadata and a safe invalid-size control. It does not add serialization of
procedurally drawn pixels or claim stock timing parity.

The launcher mounts the actual AdvPlayer, which owns CSX loading, entry
selection, VM time slices, input, audio and shutdown. Successful detection or
loading does not count as VM execution: `get_runtime_status()` reports
`player_attached`, `vm_executed` (instructions since the application entry)
and `running` separately. A failed load must not replace the active player.
A normal return from CSX main restores the Urgal chooser instead of quitting
the shared process. Standalone AdvPlayer still exits on completion.
The standalone Android app keeps its picker and export. The separate
[unified host](android-host.md) owns its grant and prevents a second picker
without replacing the player’s authored input or lifecycle. Synthetic
execution is not evidence of original-game playability or media parity.

## Committed image source descriptors

An ordinary Sprite.LoadImage or Resource.LoadImage only replaces its saved
source name after decoding succeeds. A successful direct sprite load replaces
any previous resource attachment; a lazy AttachImage replaces the descriptor
and attachment only when that resource supplies an image. Rejected requests
preserve the previous live bitmap, animation metadata and source identity, and
do not change the existing native status conventions.

The codec-enabled test uses ordinary generated CSX to load single- and
two-frame ERI entries, attempt absent and malformed resources (including a
lazy resource manager attachment), and execute real File.SaveObject and
File.LoadObject. Direct and attached success controls remain restorable;
rejected loads cannot corrupt the previously committed source. This tests
generated resource descriptor consistency, not original-game parity.

## Projected button physical lifetime

A projected native button accepts commands only from the current authored
button and a real matching release when a physical hold is active. Independent
unheld programmatic/accessibility-style activation is unchanged. Godot's
engine-internal window-focus release can bypass script GUI handling; it
cannot complete an authored command. Existing BaseButton/Control focus and
visibility lifecycle retires the raw touch when application focus, authored
focus, eligibility or visibility changes. This preserves authored focus on
application cancellation, never re-grabs a losing authored Control, and does
not erase a previously completed command.

A matched ordinary GUI release retires the entire gesture at the genuine
native `button_up` event. Late raw, emulated mouse or keyboard components must
not consume a newer touch, even on the same retained button. No synthetic
press or release is introduced. Run
`godot --headless --path . --script tests/test_entis_native_button_lifecycle.gd`
for ordinary generated CSX app/WM, reavailability, authored focus, repeated
same-button and canceled-release regression. The fixture checks native signal
order and actual authored commands in the normal player; it is not a claim
about commercial game media, original-game parity or Android hardware.

When an authored dialog returns and immediately opens another in one native
publication, the incoming dialog inherits the popped surviving scope's weak
focus bookmark, not the just-retired dialog's projected focus. A later close
restores only an eligible surviving control; an explicit authored SetFocus
still takes precedence. Detached or disabled bookmarks cannot steal keyboard
focus. The codec-enabled `tests/test_entis_modal_focus_replacement.gd` uses
file-backed generated forms, actual CSX modal returns and ordinary Return
command receipts, including sequential close, same-frame sibling replacement
and collapse of multiple modal scopes. This is product input evidence, not
commercial-original parity.

## Projected scrollbar range ownership

An authored SetHorz/VertScrollRange or SetHorz/VertScrollPos changes the
logical form model, not the physical tracking command stream. Before a
range shrinks, the existing Godot Slider silently bounds its previous view
value so the Range setter cannot emit a synthetic tracking command and
overwrite the script's selected position. Ordinary Range changes and real
keyboard, pointer or touch tracking remain admitted by the existing owner.
The codec-enabled `tests/test_entis_scroll_range_projection.gd` covers both
authored axes, explicit positions after shrink, zero range, expansion, unchanged
range, real typed command consumption and retained projected thumb geometry
using a generated ordinary Config form.

Pending physical tracking updates coalesce by live scrollbar identity and
axis within the existing window and command scope, not by the authored
leaf name. Two forms may independently expose the same item name. The
codec-enabled `tests/test_entis_scroll_command_owner.gd` drives both actual
projected sliders by keyboard, checks their latest-event ordering and typed
CSX consumption, and detaches/reattaches one form without losing the other
owner's updates. This does not change the authored command identifier or
notification fields, nor establish original executable behavior.

## Authored InputFilter ownership

Physical and sampled platform input belongs to the current effective
InputFilter. A newly opened different filter retires its predecessor's
pending input, including a directly polled loaded filter. Reopening the same
effective filter or merely polling a different inactive filter does not
discard the explicitly opened owner's queued or sampled press. LoadInputFilter and
DeleteInputFilter retire the previous mapping's input even when the same
filter object is reused. The asset-free `tests/test_entis_input_filter_lifecycle.gd`
runner checks actual file-backed authored owner/mapping transitions and two
ordinary new Story waits; no original game input behavior is inferred.

The scoped modal input lease also belongs to an exact live mapping. Loading,
deleting, or closing that filter retires its queued scoped request before
another authored poll, even when the same InputFilter object is reused. A
mutation of an unrelated filter leaves the current modal's request intact.
`tests/test_entis_scoped_filter_lifecycle.gd` enters the normal generated
Story and Config, queues actual Escape, runs the authored reload/close and
verifies that a fresh matching Escape still returns to the actual Story.

The standard numeric Windows virtual-key domain is shared with Urgal's
native input bridge. The ordinary XML reader now accepts unambiguous keypad
digits and operators, F13–F24, and supported named system keys, preserving
the existing named, ASCII, decimal/hexadecimal and mouse mappings. Native
VK_RETURN expands to both actual Godot Enter sources; the existing physical
ledger emits a single logical edge and retains the hold until both sources
are released. Unknown layout-dependent OEM keys, side-specific input codes
and the ambiguous keypad separator remain unbound. The existing hosted
native bridge Meta output remains unchanged. Source references:
[Win32 virtual-key codes](https://learn.microsoft.com/en-us/windows/win32/inputdev/virtual-key-codes)
and [Godot global Key enumeration](https://docs.godotengine.org/en/stable/classes/class_@globalscope.html).
`tests/test_entis_standard_virtual_keys.gd` uses ordinary generated CSX,
actual file-backed XML, viewport key/mouse events and authored held/push
polls, including unsupported cases and overlapping Return sources.
The actual hosted native Siglus mock-core test also compares received VK
press/release data; Ethornell consumes the same shared bridge.

## Decoded bitmap ownership

Shared ERI decode cache entries and batched form decodes are read-only sources.
Ordinary sprite loads share their CPU images and published textures until a
sprite paints into its own bitmap. FillRect and DrawImage detach at the
first paint, updating only that sprite's frame references and texture; later
writes reuse its owned image. A fully transparent DrawImage remains a no-op.
The ownership marker remains attached to live images even after cache eviction. Explicit Resource.LoadImage
still creates private images, preserving its existing AttachImage semantics.

The codec co-load gate runs generated file-backed CSX Title sessions with
independent sprite loads, actual FillRect and opaque/blended/rotated DrawImage,
transparent no-op, cache eviction, regular-cache-disabled page-local form
decodes, and a real File.SaveObject/LoadObject cycle of an authored
two-frame animation. The test checks both logical pixel
readback and projected texture identity; it does not assert display capture,
mutable pixel persistence across saves or original-game parity.
