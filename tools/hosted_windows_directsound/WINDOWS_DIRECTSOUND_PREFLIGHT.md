# Windows DirectSound startup preflight (asset-free)

The [native Windows authored-windowed original run](https://github.com/SMlc666/urgal/actions/runs/49602971374)
verified the pinned original's DirectSound initialization error dialog. The
game form was still hidden, and no Start or first-wait frames were measured.
The dialog does not specify which DirectSound API failed.

## Source-backed API gates

The pinned 32-bit executable's FormCreate calls the component setter at
`0x4B3AF8` from `0x415365`, then reads the initialized byte at component
`+0x33` at `0x415373`. The false path shows the synchronous error dialog at
`0x41538D`. Setting `+0x32=1` at `0x413FEE → 0x4B3AE4` enables the
3D branch before initialization. The required component owner refers to its
GameForm; the verified native failure occurred before that form became visible.

The following are the public calls leading to the initialized byte:

| Order | x86 call site | Arguments and original check |
| --- | --- | --- |
| 1 | `0x4B3B9A` | Imported `DirectSoundCreate(NULL, &device, NULL)`; negative HRESULT stops. |
| 2 | `0x4B3BCA` | `IDirectSound::SetCooperativeLevel(GameForm HWND, DSSCL_PRIORITY=2)`; original does **not** branch on HRESULT, but subsequent calls can fail. |
| 3 | `0x4B3C1F` | `CreateSoundBuffer` on slot 3, `DSBUFFERDESC.dwSize=36`, `dwFlags=0x91` (PRIMARYBUFFER, CTRL3D, CTRLVOLUME), bytes/reserved 0, format NULL, algorithm **GUID_NULL**, outer NULL. Negative HRESULT stops. |
| 4 | `0x4B18AB` | Primary `GetFormat` on slot 5, capacity 18 (packed x86 WAVEFORMATEX), size-out NULL. Negative HRESULT stops. |
| 5 | `0x4B1908` | Primary `GetCaps` on slot 3, `DSBCAPS.dwSize=20`. Negative HRESULT stops. |
| 6 | `0x4B3CE9` | Primary `QueryInterface(IID_IDirectSound3DListener)`, GUID `279afa84-4981-11ce-a521-0020af0be560`. Negative HRESULT stops. |

Before step 6, the original attempts primary `SetFormat` from
`0x4B3CC5 → 0x4B3F34 → 0x4B1C1A`, with PCM 44.1 kHz stereo 16-bit.
That status is not a gate: `0x4B1C1D` returns the wrapper's own flag and
the caller immediately continues. This preflight deliberately **does not**
set endpoint format, listener parameters, volume, buffer contents, or
playback. The flags do not request position notifications. The later
startup path before `0x4B3D85` sets listener parameters and invokes the
buffer wrapper; it is outside the preflight. In this exact sense the probe
replays the observed checked API gate prefix, not every audio side effect of
the executable.

## Running and interpreting the preflight

The independent workflow runs in the inbox SysWOW64 PowerShell on an x64
Windows Server 2025 and Windows Server 2022 hosted runners. It checks the WOW64 ABI, allocates its own hidden
top-level window, probes those six APIs without playing any sound, and
releases its COM objects and destroys its fixture in reverse order. After
releasing DirectSound it queries Core Audio's default render endpoint by
console and multimedia roles, reporting only HRESULTs. No endpoint names,
IDs, formats, application state, or timing samples are emitted. This does
not use the original archive, inputs, secret, or cache.

The check's green status means the fixture gathered a result, **not** that
all APIs passed. Each field is a fixed hexadecimal HRESULT or `not_run`,
and the first checked failure is labeled. Cooperative-level failure is
visible separately but does not itself stop the probe, as in the original.
The fake-HRESULT controls exercise each stopping gate, the ignored
cooperative HRESULT, nonnegative success, descriptor/format sizes and exact
hex formatting. `HARNESS_UNVERIFIED` means no trustworthy execution result.
The job is time-bounded and never touches another window, display setting,
service, registry value, driver, or actual game. `ORIGINAL_PAIR=NOT_RUN`.

If `DirectSoundCreate` fails and both Core Audio default-render endpoint
requests additionally show `E_NOTFOUND`, that supports investigating the
runner's absent default render endpoint before any other original rerun.
It is not authorization to install a virtual driver or change Services.
If all probed gates pass, do not assume the original was fixed: application
ownership, skipped Format/listener operations, and runtime differences remain.

References: [IDirectSound::CreateSoundBuffer](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/mt708943(v=vs.85)),
[IMMDeviceEnumerator::GetDefaultAudioEndpoint](https://learn.microsoft.com/en-us/windows/win32/api/mmdeviceapi/nf-mmdeviceapi-immdeviceenumerator-getdefaultaudioendpoint).

## First hosted receipt and image control

The [first Windows Server 2025 preflight](https://github.com/SMlc666/urgal/actions/runs/49606964986)
returned `0x88780078` (`DSERR_NODRIVER`) from DirectSoundCreate and
`0x80070490` from both default render endpoint roles. No primary buffer
or listener stage ran. Compare the same asset-free probe on Windows Server
2022 before considering a different original-game runner. Neither image's
result proves what a user's Windows installation will do. The asset-backed
original diagnostic keeps its existing image and approval rules.

References: [Windows SDK DirectSound definitions](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/dsound.h)
and [Core Audio default endpoint error semantics](https://learn.microsoft.com/en-us/windows/desktop/api/Mmdeviceapi/nf-mmdeviceapi-immdeviceenumerator-getdefaultaudioendpoint).
