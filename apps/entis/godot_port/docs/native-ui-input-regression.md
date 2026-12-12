# Native UI input and retained text acceptance

Original forms and HostSprite own UI commands and scrollbar values. Godot
projects the controls. Direct touches operate projected buttons; engine
touch-to-mouse emulation operates scrollbars.

- Canceled touches could commit an authored button on the pinned Godot 4.7
  build. The runtime now blocks that command while letting the native control
  consume the release. Pause clears stale raw and scoped cancel edges and
  suspends viewport input until resume, without changing another owner's
  input setting.
- Pause or modal transfer drops stale Slider grabs. A fresh drag works after
  resume, while motion from an interrupted gesture cannot change the host.
- Positioned text appends or evicts at the Host's existing retention limit.
  Surviving labels retain identity; resize, replacement restore, and clear
  update geometry/content/style and retire labels at the right boundary.

| Suite | Evidence scope |
| --- | --- |
| `run_native_touch_ci.sh` | Engine touch dispatch on a display-backed Godot process: second finger on same control, canceled taps, transparent/opaque picking, drag, simulated app pause/resume and modal eligibility. Not physical Android. |
| `native_message_rendering_smoke.gd` | Retained label identity across append, eviction and resize; replacement, style and clear; caret/fade. |
| `native_input_cancel_smoke.gd`, `native_sprite_pointer_hit_smoke.gd` | Scoped authored cancel, transparent pointer pass-through, keyboard focus independent of pointer pixels. |
| `native_modal_focus_smoke.gd`, `native_story_history_scroll_smoke.gd`, `native_save_scroll_position_smoke.gd`, `native_scroll_appearance_smoke.gd` | Read-only real resources: Title/Story modal ownership and focus restoration, History rail/wheel/thumb, Save/Load drag and positions, authored art and no exit highlight. |
| `native_authored_font_smoke.gd` | Real `00_B014` 36px/38px style and Host-versus-projected glyph geometry. This does not prove equivalence to original Windows fonts. |

For Android, record APK commit, phone, OS and renderer. On physical input:
tap once, place a second finger over the same button, try transparent/opaque
picks, drag horizontal and vertical scrollbars, dismiss a nested modal, and
background/resume during a drag. The interrupted gesture must not mutate
or queue input after resume; a fresh tap and drag must work. Keep synthetic
touch, separate GPU pixel comparison and physical-device evidence distinct.

For original Windows font comparison, use the same unscaled authored scene
and locale. Record the resolved font file/face, style, line breaks, glyph
advances and line offsets before comparing pixel masks. Antialiasing and
font fallback can differ even when dialogue style and metrics agree.
