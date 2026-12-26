# Symphonic Rain system UI sounds

Scope: original SR.exe SHA-256 `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
Before this change, the port routed the visual gesture and semantic action but
did not route the named system SE which the original callbacks emit. This is
not title BGM, weather rain, chart keysounds or a numbered script EvSE.

| Input | Native callback evidence | Named SR.pak member |
|---|---|---|
| Title root/SideWin pointer enter | DFM `OnMouseEnter`, `442E30` / `44381C`; leaves reset focus without sound | `SysSERain02.adp` |
| Root Start/Load/Album/Music/Free Play/local Ranking/Option, or eligible side choice | DFM `OnClick`; `442EA8..443210`, `4432C0`, `443330` | `SysSERain03.adp` |
| Title Quit opens confirmation; No or intentional right/Escape dismiss | `443210`, `4433B0`, `443444`, `443730`, `4437A4`; Yes only sends event at `4433A4` | `SysSEPage.adp` |
| AVG MenuWin | DFM `MenuMouseEnter` / `MenuBtnClick`; `433EBC` / Ready-gated `433DF4`; right-close has no call | `SysSERain02.adp` enter, `SysSERain01.adp` activation |
| Save/Load | DFM SaveData OnMouseDown `444578` plays before row validation; OnClick Save/Load/Close `44470C`, `444780`, `4447F4` | `SysSEClick04.adp` raw row, `SysSEClick05.adp` eligible action/close |
| Config | `447484` reset/exit sample; `4474E4` FPS, effect, place, auto, rank, word, animation and timing click sample | `SysSEClick06.adp` reset/exit, `SysSEClick03.adp` named discrete buttons |
| Free Play | `4490F8`, `4491A8`, `44924C`, `4492EC` | `SysSEPage.adp` Back/Next, `SysSERain03.adp` Play, `SysSERain04.adp` Exit |
| Local Ranking | 4504E4, 450560, 4505D8, 450654, 4506D4; 45074C Exit | `SysSEPage.adp` only on eligible rank/page change, `SysSEClick05.adp` Exit |
| Album/Music Exit | `452F90`, `451E40`; Album page `452F50` / `452F64` calls visual `452D28` without system SE | `SysSERain04.adp` Exit |

The generic action hooks ask the active profile for a qualified asset.
The SR profile maps only observed live controls. Existing capture/hit logic
decides eligibility. Raw slot down is intentionally distinct from the disabled
Load action; missing cues and unimplemented Internet Ranking activations stay silent.
Native `419280` retains one named buffer at +41C and reads +4B8/`VolumeSE`
(`41CFB7` / `41CFCB`); `40E4B8` maps it to hundredths of a dB. The port
uses one nonlooping flat UI player and cached WAV from the existing decoder,
not the VM's SE multiplier or spatial/rear state. 41813B..418157 updates
the current +41C player when VolumeSE changes: 0 is -100 dB, 1–99 use
(master - 100) × 0.4 dB, and 100 or greater is 0 dB. Config applies this
gain without replacing or replaying the source, even at mute. Game-screen
handoffs do not truncate the cue that submitted them; new archive
configuration clears it.

All nine exact named entries in the authorized SR.pak were inspected and
independently decoded in memory as 44.1 kHz ADP1. Their PCM was nonzero
and each digest was distinct. No private asset is included.

Not claimed: every Hy window, keyboard-generated mouse movement, display-mode
changes, volume preview, unconfirmed shortcut/transport callbacks, or native
device timing/mixing. The synthetic fixture checks routing and real port RIFF
decoding without original files; device-level audio, Windows/Android, and
native runtime comparison remain separate. The test checks unchanged active
playback objects across a quiet Config step, mute and unmute; it does not
claim a calibrated playback-position measurement on the Dummy audio driver.
